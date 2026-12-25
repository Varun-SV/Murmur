import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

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
import 'package:murmur/data/database/history_store.dart';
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
  // Preserve pause boundaries even while the previous language is decoding.
  final _waiting = Queue<({Int16List clip, DateTime timestamp, bool manual})>();
  final _reviews = Queue<Future<void> Function()>();
  bool _overflow = false;
  int _ticksWithoutAudio = 0;
  int _processingSeconds = 0;
  bool _receivedAudio = false;
  final _rules = RuleEngine();
  TranscriptEntry? _previous;
  final _recentTasks = <String, DateTime>{};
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
      final packs = <String, String>{};
      if (settings.speechLanguage == 'auto' ||
          settings.speechLanguage == 'mixed') {
        for (final pack in settings.enabledPacks) {
          final code = pack.language;
          if (code != null && await models.available(settings.path(pack))) {
            packs[code] = settings.path(pack);
          }
          if (!_current(session)) return;
        }
      }
      _speech.automaticModels = packs;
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
    if (current is! PipelineRecording || (current.busy && !_window.ready)) {
      return;
    }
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
      if (current.busy) return;
      state = PipelineRecording(
        unavailable: current.unavailable,
        warning: current.warning,
        feedback: _silentMic,
      );
      return;
    }
    if (_waiting.length >= 3) {
      _overflow = true;
      return;
    }
    _waiting.add((clip: clip, timestamp: timestamp, manual: manual));
    if (current.busy) return;
    while (_current(session) && _waiting.isNotEmpty) {
      final next = _waiting.removeFirst();
      await _decode(next.clip, next.timestamp, next.manual, session);
    }
  }

  Future<void> _decode(
    Int16List clip,
    DateTime timestamp,
    bool manual,
    int session,
  ) async {
    _processingSeconds = 0;
    state = PipelineRecording(busy: true, unavailable: _unavailable.toList());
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
              -1 => 'Possible reminder. Check Needs review in Reminders.',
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
        if (_overflow && _waiting.isEmpty) {
          warning =
              'The device fell behind and missed speech. Check Transcripts or use a smaller model.';
          _overflow = false;
        }
        state = PipelineRecording(
          busy: _waiting.isNotEmpty,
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
    final entry = TranscriptEntry(
      text: tr.text,
      language: tr.language,
      confidence: tr.confidence,
      timestamp: timestamp,
      speakerId: speakerId,
    );
    ref.read(transcriptProvider.notifier).add(entry);
    String? warning;
    final options = ref.read(settingsProvider).valueOrNull;
    if (options != null && options.saveHistory) {
      try {
        await HistoryStore.save(entry, options.historyMb);
      } catch (_) {
        warning = 'Transcript history could not be saved. Check free storage.';
      }
      if (!_current(session)) return (null, 0);
    }
    final previous = _previous;
    _previous = entry;
    final context =
        previous != null &&
                previous.speakerId == speakerId &&
                timestamp.difference(previous.timestamp) <
                    const Duration(seconds: 35)
            ? previous.text
            : null;
    var words = tr.text;
    if (context != null &&
        RegExp(
          r"^(?:remind me(?: to)?|don't forget to|मुझे याद दिलाना|എന്നെ ഓർമ്മിപ്പിക്കണം)[.?!। ]*$",
          caseSensitive: false,
        ).hasMatch(context.trim()) &&
        !RuleEngine.isNegative(words)) {
      words = 'Remind me to $words';
    }

    var count = 0;
    var review = false;
    final missed = <String>[];
    final matches = <(RuleMatch, bool)>[];
    for (final sentence in _rules.sentences(words)) {
      final found = _rules.match(sentence, tr.language);
      if (found != null) {
        matches.add((
          found,
          TimeParser.needsReview(
            sentence,
            found.timeStr,
            alarm: found.matchedPattern == 'alarm',
          ),
        ));
      } else if (!RuleEngine.isNegative(sentence) && sentence.length >= 8) {
        missed.add(sentence);
      }
    }
    Future<void> save(
      RuleMatch match,
      double confidence, {
      bool uncertain = false,
    }) async {
      final time = match.timeStr;
      final when = time == null ? null : TimeParser.parse(time, now: timestamp);
      final alarm = match.matchedPattern == 'alarm';
      final needsReview =
          uncertain ||
          confidence < 0.45 ||
          (when == null &&
              (alarm ||
                  time != null ||
                  RegExp(r'\b(?:at|by|in)\s+\d').hasMatch(match.task))) ||
          (when != null && !when.isAfter(timestamp));
      _recentTasks.removeWhere(
        (_, t) => timestamp.difference(t) > const Duration(seconds: 45),
      );
      final key =
          '$speakerId|${match.task.toLowerCase()}|${time?.toLowerCase()}';
      if (_recentTasks.containsKey(key)) return;
      final reminder = Reminder(
        task: match.task,
        timeStr: time,
        scheduledAt: when,
        isAlarm: alarm,
        status: needsReview ? ReminderStatus.review : ReminderStatus.pending,
        speakerId: speakerId,
        language: tr.language,
        confidence: confidence,
        createdAt: timestamp,
      );
      final result = await ref.read(remindersProvider.notifier).add(reminder);
      if (result case Err(:final message)) {
        warning = message;
        return;
      }
      if (!_current(session)) return;
      _recentTasks[key] = timestamp;
      if (needsReview) {
        review = true;
      } else {
        count++;
      }
    }

    for (final (match, uncertain) in matches) {
      if (!_current(session)) break;
      await save(match, tr.confidence, uncertain: uncertain);
    }
    final extractor = _extractor;
    if (_current(session) &&
        extractor != null &&
        missed.isNotEmpty &&
        _reviews.length < 3) {
      final speech = missed.join('. ');
      _reviews.add(() async {
        final result = await extractor.recover(speech, previous: context);
        if (!_current(session)) return;
        if (result case Ok(:final value)) {
          if (value != null) {
            await save(
              RuleMatch(
                task: value.task,
                timeStr: value.timeStr ?? TimeParser.findIn(speech),
                matchedPattern:
                    RegExp(
                          r'\balarm\b|अलार्म|അലാറം',
                          caseSensitive: false,
                        ).hasMatch(speech)
                        ? 'alarm'
                        : 'gemma',
              ),
              value.confidence,
              uncertain: true,
            );
          }
          final current = state;
          if (_current(session) &&
              current is PipelineRecording &&
              !current.busy &&
              review) {
            state = PipelineRecording(
              unavailable: current.unavailable,
              warning: warning ?? current.warning,
              feedback: 'Possible reminder. Check Needs review in Reminders.',
            );
          }
        } else {
          _unavailable.add('Gemma');
          _extractor = null;
          unawaited(extractor.dispose());
        }
      });
      if (_reviews.length == 1) unawaited(_reviewMisses(session));
    }
    return (warning, review && count == 0 ? -1 : count);
  }

  // A slow Gemma call must never stall recognition or the next clear alarm.
  Future<void> _reviewMisses(int session) async {
    while (_current(session) && _extractor != null && _reviews.isNotEmpty) {
      try {
        await _reviews.first();
      } catch (error) {
        _log.warning('Could not review speech with Gemma.');
      }
      if (!_current(session)) return;
      _reviews.removeFirst();
      if (_extractor == null) _reviews.clear();
    }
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
    _waiting.clear();
    _reviews.clear();
    _overflow = false;
    _previous = null;
    _recentTasks.clear();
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
