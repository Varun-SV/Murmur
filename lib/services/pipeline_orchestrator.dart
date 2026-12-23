import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:murmur/core/audio/audio_capture_service.dart';
import 'package:murmur/core/audio/ring_buffer.dart';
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
  });
  final bool busy;
  final List<String> unavailable;
  final String? warning;
}

class PipelineError extends PipelineState {
  const PipelineError(this.message);
  final String message;
}

final audioCaptureProvider = Provider((ref) => AudioCaptureService());
final whisperServiceProvider = Provider((ref) => WhisperService());
final pipelineProvider = NotifierProvider<PipelineNotifier, PipelineState>(
  PipelineNotifier.new,
);

class PipelineNotifier extends Notifier<PipelineState> {
  late AudioCaptureService _audio;
  late WhisperService _speech;
  final _ring = RingBuffer();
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
      if (!await models.available(settings.whisperModelPath)) {
        return _stop(
          'Download or import Whisper in Settings before listening.',
        );
      }
      if (!_current(session)) return;
      if (!(await _rules.load(rootBundle)).isOk) {
        return _stop('Could not load reminder rules.');
      }
      if (!_current(session)) return;
      final init = await _speech.initialize(settings.whisperModelPath);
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
        _ring.write,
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
      _timer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => processWindow(),
      );
    } catch (error) {
      _log.warning('Startup failed (${error.runtimeType})');
      if (_current(session)) {
        await _stop(
          'Unable to start listening. Check your models and permissions.',
        );
      }
    }
  }

  Future<void> processWindow() async {
    final current = state;
    if (current is! PipelineRecording || current.busy || _ring.isEmpty) return;
    final session = _session;
    final timestamp = DateTime.now();
    state = PipelineRecording(busy: true, unavailable: current.unavailable);
    String? warning;
    try {
      final result = await _speech.detectAndTranscribe(
        _ring.flush(),
        vadThreshold: _threshold,
      );
      if (!_current(session)) return;
      switch (result) {
        case Err(:final message):
          warning = message;
        case Ok(:final value):
          if (value != null && value.text.trim().isNotEmpty) {
            warning = await _onTranscript(value, timestamp, session);
          }
      }
    } catch (error) {
      _log.warning('Processing failed (${error.runtimeType})');
      warning = 'Could not process the last 30 seconds.';
    } finally {
      if (_current(session)) {
        state = PipelineRecording(
          unavailable: _unavailable.toList(),
          warning: warning,
        );
      }
    }
  }

  Future<String?> _onTranscript(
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
    }
    return warning;
  }

  Future<void> stopPipeline() => _stop(null);

  Future<void> _stop(String? error) async {
    if (_disposed || state is PipelineStopping || state is PipelineIdle) return;
    final session = ++_session;
    state = const PipelineStopping();
    ref.read(speakersProvider.notifier).clear();
    final stopped = await _release();
    if (!_current(session)) return;
    final message = error ?? stopped;
    state = message == null ? const PipelineIdle() : PipelineError(message);
  }

  Future<String?> _release() async {
    _timer?.cancel();
    _timer = null;
    final sub = _subscription;
    _subscription = null;
    final extractor = _extractor;
    _extractor = null;
    _ring.clear();
    _speakers.clear();
    String? error;
    if (sub != null) {
      try {
        await sub.cancel();
      } catch (e) {
        _log.warning('Stream cancellation failed (${e.runtimeType})');
      }
      final result = await _audio.stop();
      if (!result.isOk) {
        error =
            'Check Android’s listening notification to confirm the microphone stopped.';
      }
    }
    await _speech.dispose();
    if (extractor != null) unawaited(extractor.dispose());
    return error;
  }
}
