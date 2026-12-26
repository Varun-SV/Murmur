import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import 'package:murmur/core/audio/vad_detector.dart';
import 'package:murmur/core/result.dart';
import 'package:murmur/core/stt/speaker_encoder.dart';
import 'package:murmur/core/stt/indic_recognizer.dart';
import 'package:murmur/core/stt/speech_languages.dart';
import 'package:murmur/core/stt/whisper_ffi.dart';

final _log = Logger('WhisperService');

// A partial UTF-8 token at a segment boundary must not discard the rest of
// a multibyte phrase. Keep the replacement marker rather than joining words.
String decodeWhisperText(List<int> bytes) =>
    utf8.decode(bytes, allowMalformed: true).trim();

class TranscriptResult {
  const TranscriptResult({
    required this.text,
    required this.language,
    required this.confidence,
    this.speakerEmbedding,
    this.unavailable = const [],
  });
  final String text;
  final String language;
  final double confidence;
  final Float32List? speakerEmbedding;
  final List<String> unavailable;
}

Future<Result<TranscriptResult?>> _recognize(
  Pointer<WhisperContext> context,
  Int16List pcm,
  double threshold,
  VadDetector vad,
  SpeakerEncoder speaker,
  IndicRecognizer? indic,
) async {
  if (pcm.isEmpty) return const Ok(null);
  final samples = Float32List(pcm.length);
  for (var i = 0; i < pcm.length; i++) {
    samples[i] = pcm[i] / 32768.0;
  }

  final unavailable = <String>[];
  if (threshold > 0 && vad.isLoaded) {
    final result = await vad.maxSpeechProbability(samples, stopAt: threshold);
    if (result case Ok(:final value)) {
      if (value < threshold) return const Ok(null);
    } else {
      unavailable.add('Silero VAD');
      await vad.dispose();
    }
  }

  final String transcript;
  final String language;
  final double score;
  if (indic != null) {
    final result = await indic.transcribe(samples);
    switch (result) {
      case Err(:final message):
        return Err(message);
      case Ok(:final value):
        transcript = value;
    }
    if (transcript.isEmpty) return const Ok(null);
    language = 'ml-en';
    // This CTC head has no calibrated utterance confidence. Never
    // auto-schedule, correct or cancel on the basis of its guesses.
    score = 0;
  } else {
    final result = _whisper(context, samples);
    switch (result) {
      case Err(:final message):
        return Err(message);
      case Ok(:final value):
        (transcript, language, score) = value;
    }
  }
  Float32List? embedding;
  if (speaker.isLoaded) {
    final result = await speaker.embed(samples);
    if (result case Ok(:final value)) {
      embedding = value;
    } else {
      unavailable.add('Speaker encoder');
      await speaker.dispose();
    }
  }
  return Ok(
    TranscriptResult(
      text: transcript,
      language: language,
      confidence: score,
      speakerEmbedding: embedding,
      unavailable: unavailable,
    ),
  );
}

Result<(String, String, double)> _whisper(
  Pointer<WhisperContext> context,
  Float32List samples,
) {
  final text = calloc<Uint8>(4096).cast<Utf8>();
  final lang = calloc<Uint8>(16).cast<Utf8>();
  final confidence = calloc<Float>();
  final input = malloc<Float>(samples.length);
  try {
    input.asTypedList(samples.length).setAll(0, samples);
    final rc = WhisperFfi.instance.transcribe(
      context,
      input,
      samples.length,
      text,
      lang,
      confidence,
    );
    if (rc != 0) return Err('Whisper transcription failed ($rc).');
    final transcript = decodeWhisperText(
      text.cast<Uint8>().asTypedList(text.length),
    );
    if (transcript.replaceAll('\uFFFD', '').trim().isEmpty) {
      return const Err(
        'Whisper returned no words. Check Speech language in Settings or try another Whisper model.',
      );
    }

    return Ok((transcript, lang.toDartString(), confidence.value));
  } finally {
    calloc.free(text);
    calloc.free(lang);
    calloc.free(confidence);
    malloc.free(input);
  }
}

enum _Operation { vad, speaker, transcribe }

typedef _Request = (_Operation, Object, double, SendPort);

Future<void> _worker(
  (
    String,
    String,
    bool,
    SpeechEngine,
    Map<String, String>,
    SendPort,
    RootIsolateToken?,
  )
  args,
) async {
  final (path, language, languagePack, engine, packs, ready, token) = args;
  final inbox = ReceivePort();
  final vad = VadDetector();
  final speaker = SpeakerEncoder();
  Pointer<WhisperContext> ctx = nullptr;
  final indic =
      engine == SpeechEngine.indicConformer ? IndicRecognizer() : null;
  try {
    if (token != null) {
      BackgroundIsolateBinaryMessenger.ensureInitialized(token);
    }
    if (indic != null) {
      final result = await indic.load(path);
      if (result case Err(:final message)) {
        ready.send(message);
        return;
      }
    } else {
      final ffi = WhisperFfi.instance;
      final model = path.toNativeUtf8();
      try {
        ctx = ffi.init(model);
      } finally {
        malloc.free(model);
      }
      if (ctx == nullptr) {
        ready.send(
          'Cannot load Whisper. Import a valid GGML model in Settings.',
        );
        return;
      }
      final code = language.toNativeUtf8();
      try {
        final rc = ffi.setLanguage(ctx, code, languagePack ? 1 : 0);
        if (rc != 0) {
          ready.send(
            rc == -2
                ? 'This model only supports English. Download multilingual Whisper in Settings.'
                : 'Unsupported speech language. Choose Auto-detect in Settings.',
          );
          return;
        }
      } finally {
        malloc.free(code);
      }
      for (final pack in packs.entries) {
        final name = pack.key.toNativeUtf8();
        final file = pack.value.toNativeUtf8();
        try {
          ffi.setPack(ctx, name, file);
        } finally {
          malloc.free(name);
          malloc.free(file);
        }
      }
    }
    ready.send(inbox.sendPort);

    // Await one request at a time. A stop sentinel must not free an active
    // context while VAD or the speaker encoder is awaiting a platform reply.
    await for (final message in inbox) {
      if (message == null) break;
      final (operation, data, threshold, reply) = message as _Request;
      try {
        final Result<Object?> result = switch (operation) {
          _Operation.vad => await vad.load(data as String),
          _Operation.speaker => await speaker.load(data as String),
          _Operation.transcribe => await _recognize(
            ctx,
            data as Int16List,
            threshold,
            vad,
            speaker,
            indic,
          ),
        };
        switch (result) {
          case Ok(:final value):
            reply.send(value);
          case Err(:final message):
            reply.send(message);
        }
      } catch (error) {
        reply.send('On-device processing failed (${error.runtimeType}).');
      }
    }
  } catch (error) {
    ready.send('Cannot initialize the speech model (${error.runtimeType}).');
  } finally {
    inbox.close();
    if (ctx != nullptr) WhisperFfi.instance.free(ctx);
    try {
      await Future.wait([
        vad.dispose(),
        speaker.dispose(),
        if (indic != null) indic.dispose(),
      ]);
    } finally {
      // BackgroundIsolateBinaryMessenger keeps a receive port open even
      // after the inbox closes. Exit only after native resources are freed.
      Isolate.exit();
    }
  }
}

class WhisperService {
  WhisperService();
  Map<String, String> automaticModels = const {};

  @visibleForTesting
  WhisperService.withWorker(SendPort worker) : _workerPort = worker;

  SendPort? _workerPort;
  Future<dynamic>? _exit;
  final _pending = <ReceivePort>{};

  void _disconnect() {
    _workerPort = null;
    // Closing a port can complete an outstanding request and run its
    // finally block. Detach the whole batch before closing any of them.
    final pending = _pending.toList();
    _pending.clear();
    for (final reply in pending) {
      reply.close();
    }
  }

  Future<Result<void>> initialize(
    String modelPath, {
    String language = 'auto',
    bool languagePack = false,
    SpeechEngine engine = SpeechEngine.whisper,
  }) async {
    if (_workerPort != null) return const Ok(null);
    final ready = ReceivePort();
    final exit = ReceivePort();
    try {
      final isolate = await Isolate.spawn(
        _worker,
        (
          modelPath,
          language,
          languagePack,
          engine,
          automaticModels,
          ready.sendPort,
          RootIsolateToken.instance,
        ),
        onExit: exit.sendPort,
        debugName: 'Murmur speech',
      );
      final stopped = exit.first;
      _exit = stopped;
      unawaited(
        stopped.then((_) {
          if (_exit == stopped) _disconnect();
        }),
      );
      final response = await ready.first.timeout(
        const Duration(seconds: 60),
        onTimeout: () => null,
      );
      if (response is! SendPort) {
        if (response == null) isolate.kill(priority: Isolate.immediate);
        return Err(
          response as String? ?? 'Speech model initialization timed out.',
        );
      }
      _workerPort = response;
      return const Ok(null);
    } catch (error) {
      exit.close();
      return Err('Cannot start the speech worker.', cause: error);
    } finally {
      ready.close();
    }
  }

  Future<Result<T>> _request<T>(
    _Operation operation,
    Object data, [
    double threshold = 0,
  ]) async {
    final port = _workerPort;
    if (port == null) {
      return const Err('Speech recognition is not initialized.');
    }
    final response = ReceivePort();
    _pending.add(response);
    try {
      port.send((operation, data, threshold, response.sendPort));
      // Inference can outlive a fixed deadline on a busy phone. Keep its
      // reply port open until completion, Stop or worker exit. This also
      // prevents new clips from queuing behind an unfinished native call.
      final value =
          operation == _Operation.transcribe
              ? await response.first
              : await response.first.timeout(const Duration(seconds: 90));
      if (value is String) return Err(value);
      return Ok(value as T);
    } catch (error) {
      return Err('The speech worker stopped. Restart listening.', cause: error);
    } finally {
      _pending.remove(response);
      response.close();
    }
  }

  Future<Result<void>> initVad(String path) =>
      _request<void>(_Operation.vad, path);
  Future<Result<void>> initSpeakerEncoder(String path) =>
      _request<void>(_Operation.speaker, path);

  Future<Result<TranscriptResult?>> detectAndTranscribe(
    Int16List pcm, {
    double vadThreshold = 0.5,
  }) => _request<TranscriptResult?>(_Operation.transcribe, pcm, vadThreshold);

  Future<Result<TranscriptResult>> transcribe(Int16List pcm) async {
    final result = await detectAndTranscribe(pcm, vadThreshold: 0);
    return switch (result) {
      Err(:final message) => Err(message),
      Ok(:final value) =>
        value == null ? const Err('No speech detected.') : Ok(value),
    };
  }

  Future<void> dispose() async {
    _workerPort?.send(null);
    _disconnect();
    final exit = _exit;
    _exit = null;
    // Native inference cannot be interrupted safely. The worker still consumes
    // the sentinel and frees its model if shutdown outlasts the UI wait.
    await exit?.timeout(
      const Duration(seconds: 2),
      onTimeout: () {
        _log.info('Finishing speech worker shutdown in the background.');
      },
    );
  }
}
