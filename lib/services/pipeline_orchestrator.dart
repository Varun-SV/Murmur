import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:murmur/core/audio/audio_capture_service.dart';
import 'package:murmur/core/audio/ring_buffer.dart';
import 'package:murmur/core/audio/speech_window.dart';
import 'package:murmur/core/nlp/rule_engine.dart';
import 'package:murmur/core/nlp/time_parser.dart';
import 'package:murmur/core/result.dart';
import 'package:murmur/core/stt/speaker_registry.dart';
import 'package:murmur/core/stt/whisper_service.dart';
import 'package:murmur/data/models/reminder.dart';
import 'package:murmur/features/reminders/reminders_provider.dart';
import 'package:murmur/features/settings/settings_provider.dart';
import 'package:murmur/features/speakers/speakers_provider.dart';
import 'package:murmur/features/transcript/transcript_provider.dart';
import 'package:murmur/services/llm_extractor.dart';
import 'package:murmur/services/model_manager.dart';

final _log = Logger('PipelineOrchestrator');

sealed class PipelineState {
  const PipelineState();
  bool get active =>
      this is PipelineRecording ||
      this is PipelineStarting ||
      this is PipelineStopping;
}

class PipelineIdle extends PipelineState {
  const PipelineIdle();
}

class PipelineStarting extends PipelineState {
  const PipelineStarting();
}

class PipelineStopping extends PipelineState {
  const PipelineStopping();
}

class PipelineRecording extends PipelineState {
  const PipelineRecording({
    this.busy = false,
    this.unavailable = const [],
    this.warning,
    this.feedback,
  });
  final bool busy;
  final List<String> unavailable;
  final String? warning;
  final String? feedback;
}

class PipelineError extends PipelineState {
  const PipelineError(this.message);
  final String message;
}

final audioCaptureProvider = Provider((ref) => AudioCaptureService());
final whisperServiceProvider = Provider((ref) => WhisperService());
final micLevelProvider = StateProvider<double>((ref) => 0);
final pipelineProvider = NotifierProvider<PipelineNotifier, PipelineState>(
  PipelineNotifier.new,
);

class PipelineNotifier extends Notifier<PipelineState> {
  late AudioCaptureService _audio;
  late WhisperService _speech;
  final _ring = RingBuffer();
  final _window = SpeechWindow();
  int _ticksWithoutAudio = 0;
  int _processingSeconds = 0;
  bool _receivedAudio = false;
  final _rules = RuleEngine();
  final _speakers = SpeakerRegistry();
  final _unavailable = <String>{};
  LlmExtractor? _extractor;
  Timer? _timer;
  StreamSubscription<Uint8List>? _subscription;
  int _session = 0;
  bool _disposed = false;
  double _threshold = 0;

  @override
  PipelineState build() {
    _audio = ref.watch(audioCaptureProvider);
    _speech = ref.watch(whisperServiceProvider);
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _session++;
      unawaited(_release());
    });
    return const PipelineIdle();
  }

  bool _current(int session) => !_disposed && session == _session;

  Future<void> startPipeline() async {
    if (state.active || ref.read(modelTransferProvider) != null) return;
    state = const PipelineStarting();
    final session = ++_session;
    _unavailable.clear();
    try {
      final settings = await ref.read(settingsProvider.future);
      if (!_current(session)) return;
      final models = ref.read(modelManagerProvider);
      if (!await models.available(settings.activeWhisperPath)) {
        return _stop(
          settings.activeWhisper.language == null
              ? 'Download or import Whisper in Settings before listening.'
              : 'Redownload ${settings.activeWhisper.label} in Settings or switch it off to use Base.',
        );
      }
      if (!_current(session)) return;
      if (!(await _rules.load(rootBundle)).isOk) {
        return _stop('Could not load reminder rules.');
      }
      if (!_current(session)) return;
      final init = await _speech.initialize(
        settings.activeWhisperPath,
        language: settings.speechLanguage,
        languagePack: settings.activeWhisper.language != null,
      );
      if (!_current(session)) {
        await _speech.dispose();
        return;
      }
      if (init case Err(:final message)) return _stop(message);
      _threshold = settings.vadEnabled ? settings.vadThreshold : 0;
      if (settings.vadEnabled &&
          (!(await _speech.initVad(settings.vadModelPath)).isOk)) {
        _unavailable.add('Silero VAD');
      }
      if (!_current(session)) return;
      if (settings.speakerEncoderEnabled &&
          !(await _speech.initSpeakerEncoder(settings.speakerModelPath)).isOk) {
        _unavailable.add('Speaker encoder');
      }
      if (!_current(session)) return;
      if (settings.llmEnabled) {
        final available = await models.available(settings.gemmaModelPath);
        if (!_current(session)) return;
        if (available) {
          _extractor = LlmExtractor(modelPath: settings.gemmaModelPath);
        } else {
          _unavailable.add('Gemma');
        }
      }

      // Subscribe before requesting permission or opening the microphone.
      _subscription = _audio.pcmStream.listen(
        (bytes) {
          if (!_current(session) || bytes.isEmpty || bytes.length.isOdd) return;
          _receivedAudio = true;
          _ring.write(bytes);
          _window.add(bytes);
          ref.read(micLevelProvider.notifier).state = _window.level;
          if (_window.ready) unawaited(processWindow());
        },
        onError: (Object error) {
          if (_current(session)) {
            unawaited(_stop('Microphone interrupted. Try starting again.'));
          }
        },
        onDone: () {
          if (_current(session)) unawaited(stopPipeline());
        },
      );
      final started = await _audio.start();
      if (!_current(session)) return;
      if (started case Err(:final message)) return _stop(message);
      state = PipelineRecording(unavailable: _unavailable.toList());
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!_current(session)) return;
        _ticksWithoutAudio = _receivedAudio ? 0 : _ticksWithoutAudio + 1;
        _receivedAudio = false;
        if (_ticksWithoutAudio >= 4) {
          unawaited(
            _stop(
              'No audio arrived. Check Android microphone access and close other recording apps.',
            ),
          );
          return;
        }
        final current = state;
        if (current is! PipelineRecording) return;
        if (current.busy) {
          _processingSeconds++;
          if (_processingSeconds % 10 == 0) {
            state = PipelineRecording(
              busy: true,
              unavailable: current.unavailable,
              feedback:
                  'Still processing on this device ($_processingSeconds s). Keep listening to receive the result.',
            );
          }
          return;
        }
        if (_window.flatSamples >= 4 * SpeechWindow.rate) {
          if (current.feedback == null) {
            state = PipelineRecording(
              unavailable: current.unavailable,
              feedback: _silentMic,
              warning: current.warning,
            );
          }
        } else if (current.feedback == _silentMic) {
          state = PipelineRecording(
            unavailable: current.unavailable,
            warning: current.warning,
          );
        }
        // A pause may have arrived while the previous inference was busy.
        if (_window.ready) unawaited(processWindow());
      });
    } catch (error) {
      _log.warning('Startup failed (${error.runtimeType})');
      if (_current(session)) {
        await _stop(
          'Unable to start listening. Check your models and permissions.',
        );
      }
    }
  }

  static const _silentMic =
      'The microphone is sending silence. Check Android mic access or disconnect a headset.';

  Future<void> processWindow({bool manual = false}) async {
    final current = state;
    if (current is! PipelineRecording || current.busy) return;
    if (_ring.isEmpty) {
      if (manual) {
        state = PipelineRecording(
          unavailable: current.unavailable,
          feedback: 'Waiting for audio. Speak after the mic level moves.',
        );
      }
      return;
    }
    final session = _session;
    final timestamp = DateTime.now();
    final silent =
        _window.flatSamples >= _ring.count && _ring.count >= SpeechWindow.rate;
    final clip = _window.finish(_ring.flush());
    if (silent) {
      state = PipelineRecording(
        unavailable: current.unavailable,
        warning: current.warning,
        feedback: _silentMic,
      );
      return;
    }
    _processingSeconds = 0;
    state = PipelineRecording(busy: true, unavailable: current.unavailable);
    String? warning;
    String? feedback;
    try {
      final result = await _speech.detectAndTranscribe(
        clip,
        vadThreshold: manual ? 0 : _threshold,
      );
      if (!_current(session)) return;
      switch (result) {
        case Err(:final message):
          warning = message;
        case Ok(:final value):
          if (value != null && value.text.trim().isNotEmpty) {
            final (issue, count) = await _onTranscript(
              value,
              timestamp,
              session,
            );
            warning = issue;
            feedback = switch (count) {
              0 => 'Speech transcribed. No reminder found.',
              1 => 'Reminder saved. See Reminders for the time.',
              _ => '$count reminders saved.',
            };
          } else {
            feedback =
                !manual &&
                        _threshold > 0 &&
                        !_unavailable.contains('Silero VAD')
                    ? 'No speech recognized. Speak again and tap Transcribe now to skip the silence filter.'
                    : 'No words recognized. Speak closer to the microphone.';
          }
      }
    } catch (error) {
      _log.warning('Processing failed (${error.runtimeType})');
      warning = 'Could not process the last phrase. Try again.';
    } finally {
      if (_current(session)) {
        state = PipelineRecording(
          unavailable: _unavailable.toList(),
          warning: warning,
          feedback: feedback,
        );
      }
    }
  }

  Future<(String?, int)> _onTranscript(
    TranscriptResult tr,
    DateTime timestamp,
    int session,
  ) async {
    _unavailable.addAll(tr.unavailable);
    var speakerId = 'unknown';
    final embedding = tr.speakerEmbedding;
    if (embedding != null) {
      final (id, isNew) = _speakers.identify(embedding);
      speakerId = id;
      final speaker = _speakers.speaker(id);
      if (isNew && speaker != null) {
        ref.read(speakersProvider.notifier).add(speaker);
      }
    }
    ref
        .read(transcriptProvider.notifier)
        .add(
          TranscriptEntry(
            text: tr.text,
            language: tr.language,
            confidence: tr.confidence,
            timestamp: timestamp,
            speakerId: speakerId,
          ),
        );

    String? warning;
    var count = 0;
    for (final match in _rules.matches(tr.text, tr.language)) {
      if (!_current(session)) break;
      var task = match.task;
      var time = match.timeStr;
      var confidence = tr.confidence;
      final extractor = _extractor;
      if (extractor != null) {
        final refined = await extractor.refine(tr.text, match);
        if (!_current(session)) break;
        switch (refined) {
          case Ok(:final value):
            task = value.task;
            confidence = value.confidence;
            // Preserve an explicit time if the generated response drops it.
            time ??= value.timeStr;
          case Err():
            _unavailable.add('Gemma');
            _extractor = null;
            unawaited(extractor.dispose());
        }
      }
      final reminder = Reminder(
        task: task,
        timeStr: time,
        scheduledAt:
            time == null ? null : TimeParser.parse(time, now: timestamp),
        speakerId: speakerId,
        language: tr.language,
        confidence: confidence,
        // Never persist unrelated conversation from the same audio window.
        transcriptSnippet: null,
        createdAt: timestamp,
      );
      final saved = await ref.read(remindersProvider.notifier).add(reminder);
      if (saved case Err(:final message)) warning = message;
      if (saved.isOk) count++;
    }
    return (warning, count);
  }

  Future<void> stopPipeline() => _stop(null);

  static const _micUnconfirmed =
      'Could not confirm the microphone stopped. Check Android’s listening notification and tap Stop if it is still visible.';

  Future<void> _stop(String? error) async {
    if (_disposed || state is PipelineStopping || state is PipelineIdle) return;
    // Invalidate callbacks before cancelling the stream. Stop never flushes
    // the buffer or waits for a transcript.
    final session = ++_session;
    state = const PipelineStopping();
    String? message = _micUnconfirmed;
    try {
      message = await _release() ?? error;
    } catch (e) {
      _log.warning('Listening shutdown failed (${e.runtimeType})');
    } finally {
      if (_current(session)) {
        state = message == null ? const PipelineIdle() : PipelineError(message);
      }
    }
  }

  // A lost platform reply does not tell us whether capture is still running.
  // Ask the service directly, but never let either channel block the UI.
  Future<String?> _stopMicrophone() async {
    try {
      final result = await _audio.stop().timeout(const Duration(seconds: 2));
      if (result.isOk) return null;
    } catch (e) {
      _log.warning('Microphone stop failed (${e.runtimeType})');
    }
    try {
      final status = await _audio.status().timeout(const Duration(seconds: 1));
      if (status == 'idle') return null;
    } catch (e) {
      _log.warning('Microphone status unavailable (${e.runtimeType})');
    }
    return _micUnconfirmed;
  }

  Future<void> _cleanup(String name, Future<void> Function() close) async {
    try {
      await close().timeout(const Duration(seconds: 3));
    } catch (e) {
      _log.warning('$name cleanup failed (${e.runtimeType})');
    }
  }

  Future<String?> _release() async {
    _timer?.cancel();
    _timer = null;
    final sub = _subscription;
    _subscription = null;
    final extractor = _extractor;
    _extractor = null;
    // Cancelling detaches the listener synchronously. Issue Android's stop
    // independently of any stream teardown or outstanding native inference.
    if (sub != null) unawaited(_cleanup('Audio stream', sub.cancel));
    final stopped = sub == null ? null : _stopMicrophone();
    unawaited(_cleanup('Speech worker', _speech.dispose));
    if (extractor != null) unawaited(_cleanup('Gemma', extractor.dispose));
    _ring.clear();
    _window.reset();
    _receivedAudio = false;
    _ticksWithoutAudio = 0;
    _speakers.clear();
    if (!_disposed) {
      ref.read(micLevelProvider.notifier).state = 0;
      ref.read(speakersProvider.notifier).clear();
    }
    return await stopped;
  }
}
