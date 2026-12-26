import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:murmur/app.dart';
import 'package:murmur/core/audio/audio_capture_service.dart';
import 'package:murmur/core/result.dart';
import 'package:murmur/core/stt/speech_languages.dart';
import 'package:murmur/core/stt/whisper_service.dart';
import 'package:murmur/data/database/reminder_dao.dart';
import 'package:murmur/data/models/reminder.dart';
import 'package:murmur/features/reminders/reminders_provider.dart';
import 'package:murmur/features/settings/settings_provider.dart';
import 'package:murmur/features/transcript/transcript_provider.dart';
import 'package:murmur/services/model_manager.dart';
import 'package:murmur/services/notification_service.dart';
import 'package:murmur/services/pipeline_orchestrator.dart';
import 'package:murmur/services/scheduler_service.dart';

class _Audio extends AudioCaptureService {
  final chunks = StreamController<Uint8List>.broadcast(sync: true);
  bool denied = false;
  int stops = 0;
  Completer<Result<void>>? stopReply;
  String captureStatus = 'idle';
  bool throwOnStop = false;

  @override
  Future<String> status() async => captureStatus;

  @override
  Stream<Uint8List> get pcmStream => chunks.stream;

  @override
  Future<Result<void>> start({String model = 'Whisper'}) async {
    expect(
      chunks.hasListener,
      isTrue,
      reason: 'Subscribe before starting the mic',
    );
    if (denied) return const Err('Permission denied');
    chunks.add(Uint8List(6400));
    return const Ok(null);
  }

  @override
  Future<Result<void>> stop() async {
    stops++;
    if (throwOnStop) throw StateError('Platform disconnected');
    if (stopReply != null) return stopReply!.future;
    return const Ok(null);
  }
}

class _Models extends ModelManager {
  @override
  Future<bool> available(String path) async => const {
    'whisper.bin',
    'whisper-hi.bin',
    'whisper-ml.bin',
    'indic.onnx',
    'local.task',
  }.contains(path);

  @override
  Future<Result<String?>> importModel(ModelType model) async =>
      const Ok('whisper.bin');
}

class _Speech extends WhisperService {
  Completer<Result<TranscriptResult?>>? waiting;
  TranscriptResult? transcript = sample;
  double? lastThreshold;
  int? samples;
  int calls = 0;
  int disposals = 0;
  bool throwOnDispose = false;
  Completer<void>? closing;
  static const sample = TranscriptResult(
    text:
        'Good morning! Remind me to call the doctor tomorrow. I need to buy milk.',
    language: 'en',
    confidence: 0.92,
  );

  @override
  Future<Result<void>> initialize(
    String modelPath, {
    String language = 'auto',
    bool languagePack = false,
    SpeechEngine engine = SpeechEngine.whisper,
  }) async {
    initializedEngine = engine;
    isPack = languagePack;
    initializedLanguage = language;
    initializedModel = modelPath;
    return const Ok(null);
  }

  String? initializedLanguage;
  SpeechEngine? initializedEngine;
  String? initializedModel;
  bool isPack = false;
  @override
  Future<Result<void>> initVad(String path) async => const Err('No model');
  @override
  Future<Result<TranscriptResult?>> detectAndTranscribe(
    Int16List pcm, {
    double vadThreshold = 0.5,
  }) async {
    calls++;
    samples = pcm.length;
    lastThreshold = vadThreshold;
    return waiting?.future ?? Future.value(Ok<TranscriptResult?>(transcript));
  }

  @override
  Future<void> dispose() async {
    disposals++;
    if (throwOnDispose) throw StateError('Worker already stopped');
    await closing?.future;
  }
}

class _Store extends ReminderDao {
  final sharing = <int, String>{};
  @override
  Future<Result<void>> recordSharing(int id, String result) async {
    sharing[id] = result;
    return const Ok(null);
  }

  final rows = <Reminder>[];
  @override
  Future<Result<int>> insert(Reminder reminder) async {
    if (reminder.id case final int id) {
      rows[id - 1] = reminder;
      return Ok(id);
    }
    rows.add(reminder.copyWith(id: rows.length + 1));
    return Ok(rows.length);
  }

  @override
  Future<Result<List<Reminder>>> queryAll({int limit = 100}) async =>
      Ok(rows.toList());
  @override
  Future<Result<void>> updateStatus(
    int id,
    ReminderStatus status, {
    DateTime? snoozeUntil,
  }) async {
    rows[id - 1] = rows[id - 1].copyWith(
      status: status,
      scheduledAt: snoozeUntil,
    );
    return const Ok(null);
  }
}

class _Scheduler extends SchedulerService {
  final alarms = <int, DateTime>{};
  final ringing = <int>{};
  bool fail = false;
  @override
  Future<Result<void>> scheduleReminder(
    int id,
    String task,
    DateTime when, {
    bool alarm = false,
  }) async {
    if (fail) return const Err('Scheduling failed');
    alarms[id] = when;
    if (alarm) ringing.add(id);
    return const Ok(null);
  }

  @override
  Future<Result<void>> cancel(int id) async {
    alarms.remove(id);
    return const Ok(null);
  }
}

class _Notifications extends NotificationService {
  final shown = <int>{};
  @override
  Future<Result<void>> showImmediate(int id, String task) async {
    shown.add(id);
    return const Ok(null);
  }

  @override
  Future<void> cancel(int id) async {
    shown.remove(id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const models = MethodChannel('com.murmur.models');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _Audio audio;
  late _Speech speech;
  late _Store db;
  late _Scheduler scheduler;
  late _Notifications notifications;
  late ProviderContainer container;
  late PipelineNotifier pipeline;

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'model_path': 'whisper.bin',
      'vad_enabled': true,
    });
    audio = _Audio();
    speech = _Speech();
    db = _Store();
    scheduler = _Scheduler();
    notifications = _Notifications();
    container = ProviderContainer(
      overrides: [
        audioCaptureProvider.overrideWithValue(audio),
        whisperServiceProvider.overrideWithValue(speech),
        modelManagerProvider.overrideWithValue(_Models()),
        reminderDaoProvider.overrideWithValue(db),
        schedulerServiceProvider.overrideWithValue(scheduler),
        notificationServiceProvider.overrideWithValue(notifications),
      ],
    );
    pipeline = container.read(pipelineProvider.notifier);
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(models, null);
    await pipeline.stopPipeline();
    container.dispose();
    await audio.chunks.close();
  });

  group('conversation', () {
    Future<void> say(
      String words, {
      double confidence = .91,
      int? speaker,
      String language = 'en',
    }) async {
      audio.chunks.add(Uint8List(6400));
      speech.transcript = TranscriptResult(
        text: words,
        language: language,
        confidence: confidence,
        speakerEmbedding:
            speaker == null ? null : (Float32List(192)..[speaker] = 1),
      );
      await pipeline.processWindow(manual: true);
    }

    test(
      'IndicConformer works alone and cannot auto-schedule even a confident result',
      () async {
        SharedPreferences.setMockInitialValues({
          'speech_engine': 'indicConformer',
          'indic_conformer_path': 'indic.onnx',
          'speech_language': 'mixed',
          'manglish_enabled': true,
          'manglish_path': 'whisper-ml.bin',
        });
        await pipeline.startPipeline();
        expect(speech.initializedEngine, SpeechEngine.indicConformer);
        expect(speech.initializedModel, 'indic.onnx');
        expect(speech.automaticModels, isEmpty);
        const phrase = 'നാളെ സിക്സ് പി എം ഡോക്ടറെ വിളിക്കണം';
        await say(phrase, language: 'ml-en', confidence: .98);
        expect(db.rows.single.scheduledAt?.hour, 18);
        expect(db.rows.single.status, ReminderStatus.review);
        expect(container.read(transcriptProvider).single.text, phrase);
        expect(scheduler.alarms, isEmpty);
        await pipeline.stopPipeline();
      },
    );

    test(
      'joined Malayalam date and English clock recover without guessing a lost AM or PM',
      () async {
        await pipeline.startPipeline();
        const photo = 'ഞാൻ നാളെത്രീ പി എം ഫോട്ടോ അയക്കാം';
        await say(photo, language: 'ml-en');
        expect(db.rows.single.scheduledAt?.hour, 15);
        expect(db.rows.single.task, contains('ഫോട്ടോ അയക്കാം'));
        expect(container.read(transcriptProvider).single.text, photo);
        await say(
          'ഞാൻ നാളെ സിക്സ് എം ടിക്കറ്റ് ബുക്ക് ചെയ്യാം',
          language: 'ml-en',
        );
        expect(db.rows, hasLength(2));
        expect(db.rows.last.status, ReminderStatus.review);
        expect(db.rows.last.scheduledAt, isNull);
        expect(scheduler.alarms.keys, [db.rows.first.id]);
        expect(scheduler.alarms.values.single.hour, 15);
      },
    );

    // Offline benchmark only. Replay each synthetic transcript in a fresh
    // session using the same fakes as the regression tests. No device writes.
    if (const bool.fromEnvironment('MURMUR_MODEL_STUDY')) {
      test(
        'replay synthetic model study',
        () async {
          final input = File('build/mlstudy/replay.jsonl');
          final results = <String>[];
          for (final line in await input.readAsLines()) {
            final row = jsonDecode(line) as Map<String, dynamic>;
            final start = db.rows.length;
            final now = DateTime.now();
            final tomorrow = DateTime(now.year, now.month, now.day + 1);
            await pipeline.startPipeline();
            expect(container.read(pipelineProvider), isA<PipelineRecording>());
            await say(
              row['text'] as String,
              language: row['language'] as String,
              // An uncalibrated CTC result must stay review-only.
              confidence: (row['confidence'] as num?)?.toDouble() ?? .4,
            );
            await pipeline.stopPipeline();
            results.add(
              jsonEncode({
                'key': row['key'],
                'items': [
                  for (final item in db.rows.skip(start))
                    {
                      'task': item.task,
                      'phrase': item.timeStr,
                      'at': item.scheduledAt?.difference(tomorrow).inMinutes,
                      'status': item.status.name,
                      'alarm': item.isAlarm,
                    },
                ],
              }),
            );
          }
          expect(results, isNotEmpty);
          await File(
            'build/mlstudy/replayed.jsonl',
          ).writeAsString(results.join('\n'));
        },
        timeout: const Timeout(Duration(minutes: 4)),
      );
    }

    for (final (phrase, hour) in [
      ("Yeah, I'll send the report by 5 pm", 17),
      ("I will send the files by five tomorrow evening", 17),
      ("Let's go ahead and buy the tickets tomorrow at 6 pm", 18),
      ("I'll wake up at seven o'clock tomorrow morning", 7),
      ("Remind me to call someone at nine o’clock tomorrow morning", 9),
      ("मैं report कल शाम 5 बजे भेज दूँगा", 17),
      ("Main kal shaam paanch baje report send kar dunga", 17),
      ("ഞാൻ നാളെ വൈകിട്ട് 5 മണിക്ക് report അയക്കാം", 17),
      ("Njan naale morning 9 manikku report send cheyyam", 9),
      ("I'll email the proposal നാളെ രാവിലെ 9 മണിക്ക്", 9),
    ]) {
      test('clear $phrase', () async {
        await pipeline.startPipeline();
        await say(phrase);
        expect(db.rows.single.status, ReminderStatus.pending);
        expect(scheduler.alarms.values.single.hour, hour);
        expect(db.rows.single.isAlarm, phrase.contains('wake up'));
        expect(notifications.shown, isEmpty);
      });
    }
    test(
      'resolves a request then corrects the existing time and cancels',
      () async {
        await pipeline.startPipeline();
        await say('Can you email me the revised invoice?');
        await say('Yeah, I will send it by 5 pm');
        expect(db.rows.single.task, 'send the revised invoice');
        expect(scheduler.alarms[1]?.hour, 17);
        await say('Actually, tomorrow morning is fine.');
        await say('Okay, tomorrow at 9 then.');
        expect(db.rows.single.task, 'send the revised invoice');
        expect(scheduler.alarms.values.single.hour, 9);
        expect(
          db.rows.single.scheduledAt?.day,
          DateTime.now().add(const Duration(days: 1)).day,
        );
        await say('Cancel that reminder');
        expect(db.rows.single.status, ReminderStatus.dismissed);
        expect(scheduler.alarms, isEmpty);
      },
    );
    test('one clip includes both a request and an acceptance', () async {
      await pipeline.startPipeline();
      await say(
        "Could you send me the proposal? Sure, I'll do that tomorrow at 10 am.",
      );
      expect(db.rows.single.task, 'send the proposal');
      expect(scheduler.alarms.values.single.hour, 10);
    });
    test('no stale context after stop or an ambiguous purchase', () async {
      await pipeline.startPipeline();
      await say('Can you buy the printer?');
      await pipeline.stopPipeline();
      await pipeline.startPipeline();
      await say("Yeah, let's go ahead and buy it tomorrow at 6 pm");
      expect(db.rows.single.status, ReminderStatus.review);
      expect(db.rows.single.task, isNot(contains('printer')));
      expect(scheduler.alarms, isEmpty);
    });
    test('unclear timing, conditional and weak speech stay local', () async {
      await pipeline.startPipeline();
      await say("If I get time, I'll send the report tomorrow at 5 pm");
      await say("I will send it by five o'clock");
      await say("I will send the estimate tomorrow at 5 pm", confidence: .2);
      expect(db.rows.length, greaterThanOrEqualTo(2));
      expect(db.rows.every((r) => r.status == ReminderStatus.review), isTrue);
      expect(scheduler.alarms, isEmpty);
      expect(notifications.shown, isEmpty);
    });
    test('no third-party, negative or already done actions', () async {
      await pipeline.startPipeline();
      await say(
        "He will send the file at 5 pm. I won't call today. I already sent the report. I will not buy the tickets tomorrow at 5 pm.",
      );
      expect(db.rows, isEmpty);
    });
    test('a chosen speaker can accept another speaker’s request', () async {
      await pipeline.startPipeline();
      await say('Hello everyone', speaker: 0);
      container.read(mySpeakerProvider.notifier).state = 'spk_1';
      await say("I'll call you tomorrow at 8 pm", speaker: 1);
      await say("Can you send the application?", speaker: 1);
      await say("I'll send it by 5 pm", speaker: 0);
      await say('Actually tomorrow morning is fine', speaker: 1);
      await say('Okay tomorrow at 9 then', speaker: 0);
      await say('Cancel that reminder', speaker: 1);
      expect(db.rows.single.task, 'send the application');
      expect(scheduler.alarms.values.single.hour, 9);
      await pipeline.stopPipeline();
      expect(container.read(mySpeakerProvider), isNull);
    });
    test(
      'an implicit date without an hour, conditions and competing objects require review',
      () async {
        await pipeline.startPipeline();
        await say("I'll send the application tomorrow");
        await say("I'll try to send the receipts by 4 pm");
        await say("Can you email me the invoice?");
        await say("Can you send the checklist?");
        await say("I'll send it at 5 pm");
        expect(db.rows.length, 3);
        expect(db.rows.every((r) => r.status == ReminderStatus.review), isTrue);
        expect(scheduler.alarms, isEmpty);
      },
    );
    test(
      'bilingual output recognizes local forms even in Latin script',
      () async {
        await pipeline.startPipeline();
        await say(
          "Kal subah nau baje doctor ko phone karna hai",
          language: 'hi-en',
        );
        await say(
          "Njan naale raavile ompathu manikku report send cheyyaam",
          language: 'ml-en',
        );
        expect(db.rows.length, 2);
        expect(scheduler.alarms.values.map((a) => a.hour), [9, 9]);
      },
    );
    test(
      'vague words and conflicting details do not overwrite an alert',
      () async {
        await pipeline.startPipeline();
        await say("I'll send the report at 5 pm");
        await say("Actually at 6");
        await say("Okay tomorrow at 10 am then", confidence: .3);
        await say("I'll do that by 5 pm");
        expect(db.rows.last.status, ReminderStatus.review);
        expect(scheduler.alarms.values.single.hour, 17);
      },
    );
    test(
      'resolves bilingual replies to a recent request without guessing a missing object',
      () async {
        await pipeline.startPipeline();
        await say('Could you send the agenda?');
        await say(
          'Haan, main kal shaam paanch baje bhej doonga.',
          language: 'hi-en',
        );
        expect(db.rows.single.task, 'send the agenda');
        await say('Can you email me the presentation?');
        await say('ഞാൻ നാളെ രാവിലെ 9 മണിക്ക് അയക്കാം', language: 'ml-en');
        expect(db.rows.last.task, 'email the presentation');
        await say('Main kal shaam paanch baje kar doonga', language: 'hi-en');
        expect(db.rows.last.status, ReminderStatus.review);
        expect(scheduler.alarms.length, 2);
      },
    );
    test('misheard or ambiguous clock words stay in review', () async {
      await pipeline.startPipeline();
      await say(
        'നാല് രാവില് ഒമ്പതു മനിക്ക് report send ചെയ്യണം',
        language: 'ml-en',
      );
      await say('I will send the report tomorrow at 5 pm or 6', language: 'en');
      await say('I will pay the bill at 6 pm unless they call first');
      expect(db.rows.length, 3);
      expect(db.rows.every((r) => r.status == ReminderStatus.review), isTrue);
      expect(scheduler.alarms, isEmpty);
      expect(notifications.shown, isEmpty);
    });
    test(
      'a damaged bilingual first-person deadline needs manual review',
      () async {
        await pipeline.startPipeline();
        await say(
          'ഞാൻ നാല് രാവില് ഒമ്പതു മണിക്ക് വിപോധ് ആയകാം',
          language: 'ml-en',
        );
        await say('അവൻ രാവിലെ 9 മണിക്ക് ഓഫീസിൽ ആയിരുന്നു', language: 'ml-en');
        expect(db.rows.single.status, ReminderStatus.review);
        expect(scheduler.alarms, isEmpty);
        expect(notifications.shown, isEmpty);
      },
    );
    test('mixed offers dedicated bilingual models when enabled', () async {
      SharedPreferences.setMockInitialValues({
        'speech_language': 'mixed',
        'model_path': 'whisper.bin',
        'hinglish_path': 'whisper-hi.bin',
        'manglish_path': 'whisper-ml.bin',
        'hinglish_enabled': true,
        'manglish_enabled': true,
      });
      await pipeline.startPipeline();
      expect(speech.automaticModels, {
        'hi-en': 'whisper-hi.bin',
        'ml-en': 'whisper-ml.bin',
      });
    });
  });

  test(
    'language selection survives restart and keeps the original script',
    () async {
      for (final entry
          in {
            'hi': 'यह हिन्दी में एक वाक्य है।',
            'ml': 'ഇത് മലയാളത്തിലുള്ള ഒരു വാക്യമാണ്.',
          }.entries) {
        await container.read(settingsProvider.future);
        await container
            .read(settingsProvider.notifier)
            .setSpeechLanguage(entry.key);
        container.invalidate(settingsProvider);
        speech.transcript = TranscriptResult(
          text: entry.value,
          language: entry.key,
          confidence: 0.9,
        );
        await pipeline.startPipeline();
        expect(speech.initializedLanguage, entry.key);
        await pipeline.processWindow(manual: true);
        final line = container.read(transcriptProvider).first;
        expect(line.language, entry.key);
        expect(line.text, entry.value);
        await pipeline.stopPipeline();
      }
    },
  );

  test('an unknown saved language falls back to detection', () async {
    SharedPreferences.setMockInitialValues({
      'model_path': 'whisper.bin',
      'speech_language': 'not-valid',
    });
    await pipeline.startPipeline();
    expect(speech.initializedLanguage, 'auto');
    expect(speech.initializedModel, 'whisper.bin');
  });

  test(
    'Mixed mode keeps one base and both enabled language paths across restarts',
    () async {
      SharedPreferences.setMockInitialValues({
        'model_path': 'whisper.bin',
        'speech_language': 'mixed',
        'whisper_hi_path': 'whisper-hi.bin',
        'whisper_hi_enabled': true,
        'whisper_ml_path': 'whisper-ml.bin',
        'whisper_ml_enabled': true,
      });
      await pipeline.startPipeline();
      expect(speech.initializedLanguage, 'mixed');
      expect(speech.initializedModel, 'whisper.bin');
      expect(speech.automaticModels, {
        'hi': 'whisper-hi.bin',
        'ml': 'whisper-ml.bin',
      });
    },
  );

  test(
    'Auto-detect offers the worker only installed enabled language models',
    () async {
      SharedPreferences.setMockInitialValues({
        'model_path': 'whisper.bin',
        'speech_language': 'auto',
        'whisper_hi_path': 'whisper-hi.bin',
        'whisper_hi_enabled': true,
        'whisper_ml_path': 'whisper-ml.bin',
        'whisper_ml_enabled': false,
      });
      await pipeline.startPipeline();
      expect(speech.initializedLanguage, 'auto');
      expect(speech.automaticModels, {'hi': 'whisper-hi.bin'});
      await pipeline.stopPipeline();
      await container.read(settingsProvider.notifier).setSpeechLanguage('ml');
      await pipeline.startPipeline();
      expect(speech.automaticModels, isEmpty);
    },
  );

  testWidgets('optional calendar, clock and history controls are visible', (
    tester,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const MurmurApp()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Calendar, alarms & history'), findsOneWidget);
    await tester.tap(find.text('Calendar, alarms & history'));
    await tester.pumpAndSettle();
    expect(find.text('Use Android Clock'), findsOneWidget);
    final list = find.byType(ListView).last;
    await tester.drag(list, const Offset(0, -410));
    await tester.pumpAndSettle();
    expect(find.text('Calendar'), findsOneWidget);
    expect(find.text('Save transcript history'), findsOneWidget);
    expect(
      tester.widgetList<Switch>(find.byType(Switch)).every((s) => !s.value),
      isTrue,
    );
    await tester.tap(find.text('Save transcript history'));
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).requireValue.saveHistory, isTrue);
    expect(container.read(settingsProvider).requireValue.historyMb, 250);
  });

  test(
    'a command and a mixed-language follow-up yield one scheduled reminder',
    () async {
      await pipeline.startPipeline();
      for (final sentence in [
        'Remind me',
        'നാളെ രാവിലെ 9 മണിക്ക് call the doctor',
        'നാളെ രാവിലെ 9 മണിക്ക് call the doctor',
      ]) {
        audio.chunks.add(Uint8List(6400));
        speech.transcript = TranscriptResult(
          text: sentence,
          language: 'en',
          confidence: .88,
        );
        await pipeline.processWindow(manual: true);
      }
      expect(db.rows, hasLength(1));
      final created = db.rows.single.createdAt;
      expect(
        scheduler.alarms[1],
        DateTime(created.year, created.month, created.day + 1, 9),
      );
      expect(db.rows.single.task, contains('doctor'));
    },
  );

  test('separate pauses are preserved while Whisper is still busy', () async {
    await pipeline.startPipeline();
    final pending = Completer<Result<TranscriptResult?>>();
    speech.waiting = pending;
    final first = pipeline.processWindow();
    for (var i = 0; i < 2; i++) {
      audio.chunks.add(Uint8List(16000)..fillRange(0, 16000, 12));
      audio.chunks.add(Uint8List(44000));
    }
    expect(speech.calls, 1);
    speech.waiting = null;
    speech.transcript = null;
    pending.complete(const Ok(null));
    await first;
    await Future<void>.delayed(Duration.zero);
    expect(speech.calls, 3);
    expect(speech.samples, lessThan(16000));
  });

  test(
    'Gemma recovers missed actions for review without blocking the next alarm',
    () async {
      SharedPreferences.setMockInitialValues({
        'model_path': 'whisper.bin',
        'gemma_model_path': 'local.task',
        'llm_enabled': true,
      });
      final response = Completer<void>();
      messenger.setMockMethodCallHandler(models, (call) async {
        if (call.method == 'unload') return null;
        await response.future;
        return 'Yes.\n';
      });
      speech.transcript = const TranscriptResult(
        text: 'Perhaps bring the umbrella tomorrow.',
        language: 'en',
        confidence: .93,
      );
      await pipeline.startPipeline();
      final missed = pipeline.processWindow(manual: true);
      await Future<void>.delayed(Duration.zero);
      speech.transcript = const TranscriptResult(
        text: 'Set an alarm for tomorrow at 9 am',
        language: 'en',
        confidence: .93,
      );
      audio.chunks.add(Uint8List(6400));
      await pipeline.processWindow(manual: true);
      final scheduledBeforeResponse = scheduler.alarms.length;
      response.complete();
      await missed;
      await Future<void>.delayed(Duration.zero);
      expect(scheduledBeforeResponse, 1);
      expect(db.rows.last.status.name, 'review');
      expect(db.rows.last.task, 'Perhaps bring the umbrella');
      expect(db.rows.last.timeStr, 'tomorrow');
      expect(scheduler.alarms, hasLength(1));
      expect(notifications.shown, isEmpty);
    },
  );

  test(
    'Gemma can flag a single phrase and cannot invent a task or time',
    () async {
      SharedPreferences.setMockInitialValues({
        'model_path': 'whisper.bin',
        'gemma_model_path': 'local.task',
        'llm_enabled': true,
      });
      final prompts = <String>[];
      final answers = [
        'NO',
        'YES',
        '{"task":"pay Sam","time_str":"in 1 minute"}',
      ];
      messenger.setMockMethodCallHandler(models, (call) async {
        if (call.method == 'unload') return null;
        prompts.add((call.arguments as Map)['prompt'] as String);
        return answers.removeAt(0);
      });
      await pipeline.startPipeline();
      speech.transcript = const TranscriptResult(
        text:
            'Private conversation. Bring the umbrella tomorrow at 9 am. The park looks green.',
        language: 'en',
        confidence: .92,
      );
      await pipeline.processWindow(manual: true);
      await Future<void>.delayed(Duration.zero);
      expect(prompts, hasLength(3));
      expect(db.rows.single.task, 'Bring the umbrella');
      expect(db.rows.single.status, ReminderStatus.review);
      expect(db.rows.single.timeStr, 'tomorrow at 9 am');
      expect(scheduler.alarms, isEmpty);
      expect(notifications.shown, isEmpty);
    },
  );

  for (final words in [
    'നാളെ ഓഫീസിൽ പോവാം',
    'कल बैंक चलेंगे',
    'Set an alarm for tomorrow',
    'Set an alarm for tomorrow at 7',
    'Remind me to call Sam tomorrow evening',
    'शायद कल सुबह नौ बजे डॉक्टर को फोन करना है',
    'Remind me to call at 9 am or 11 am',
  ]) {
    test('ambiguous action stays in review — $words', () async {
      speech.transcript = TranscriptResult(
        text: words,
        language: 'en',
        confidence: .95,
      );
      await pipeline.startPipeline();
      await pipeline.processWindow(manual: true);
      expect(db.rows.single.status, ReminderStatus.review);
      expect(scheduler.alarms, isEmpty);
      expect(notifications.shown, isEmpty);
    });
  }

  test(
    'schedule clear Hindi and Malayalam tasks and explicit alarms in one session',
    () async {
      await pipeline.startPipeline();
      for (final words in [
        'मुझे कल सुबह नौ बजे डॉक्टर को फ़ोन करना है।',
        'നാളെ രാവിലെ ഒമ്പത് മണിക്ക് ഡോക്ടറെ വിളിക്കണം.',
        'कल सुबह ७.३० बजे अलार्म लगाओ',
        'നാളെ രാവിലെ 7.30 മണിക്ക് അലാറം വെക്കണം',
        'Set an alarm for tomorrow at 7.30am.',
      ]) {
        audio.chunks.add(Uint8List(6400));
        speech.transcript = TranscriptResult(
          text: words,
          language: 'en',
          confidence: .85,
        );
        await pipeline.processWindow(manual: true);
      }
      expect(db.rows, hasLength(5));
      expect(scheduler.alarms.values.map((t) => (t.hour, t.minute)), [
        (9, 0),
        (9, 0),
        (7, 30),
        (7, 30),
        (7, 30),
      ]);
      expect(scheduler.ringing, {3, 4, 5});
      expect(notifications.shown, isEmpty);
    },
  );

  test('weak timed matches do not schedule or export automatically', () async {
    speech.transcript = const TranscriptResult(
      text: 'Set an alarm for tomorrow at 9 am',
      language: 'en',
      confidence: .16,
    );
    await pipeline.startPipeline();
    await pipeline.processWindow(manual: true);
    expect(db.rows.single.status.name, 'review');
    expect(scheduler.alarms, isEmpty);
    expect(notifications.shown, isEmpty);
  });

  test(
    'opted-in actions share only the approved title and time, and uncertain speech stays local',
    () async {
      const plans = MethodChannel('com.murmur.plans');
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(plans, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(plans, null));
      SharedPreferences.setMockInitialValues({
        'model_path': 'whisper.bin',
        'calendar_id': 8,
        'calendar_name': 'Work',
        'use_clock': true,
      });
      await pipeline.startPipeline();
      for (final (phrase, confidence) in [
        ('Private talk. Remind me to check the oven in 10 minutes.', .95),
        ('Set an alarm for tomorrow at 9 AM.', .96),
        ('I must call Pat tomorrow.', .21),
      ]) {
        audio.chunks.add(Uint8List(6400));
        speech.transcript = TranscriptResult(
          text: phrase,
          language: 'en',
          confidence: confidence,
        );
        await pipeline.processWindow(manual: true);
      }
      expect(calls.map((e) => e.method), ['event', 'clock']);
      expect((calls.first.arguments as Map)['title'], 'check the oven');
      expect(calls.first.arguments.toString(), isNot(contains('Private')));
      expect(scheduler.ringing, {2});
      expect(db.sharing, {1: 'event', 2: 'clock'});
      expect(db.rows.last.status, ReminderStatus.review);
    },
  );

  test(
    'downloads activate only for the matching language and preserve Base',
    () async {
      await container.read(settingsProvider.future);
      messenger.setMockMethodCallHandler(
        models,
        (call) async => switch (call.arguments) {
          'whisperHindi' => 'whisper-hi.bin',
          'whisperMalayalam' => 'whisper-ml.bin',
          _ => throw StateError('Unexpected download'),
        },
      );
      final settings = container.read(settingsProvider.notifier);
      for (final pack in [ModelType.whisperHindi, ModelType.whisperMalayalam]) {
        await settings.setSpeechLanguage(pack.language!);
        await container
            .read(modelTransferProvider.notifier)
            .install(pack, download: true);
        expect(
          container.read(settingsProvider).requireValue.activeWhisper,
          pack,
        );
        await settings.setEnabled(pack, false);
        expect(
          container.read(settingsProvider).requireValue.activeModelPath,
          'whisper.bin',
        );
        await settings.setEnabled(pack, true);
      }
      container.invalidate(settingsProvider);
      await container.read(settingsProvider.future);
      for (final code in ['ml', 'en', 'hi', 'auto', 'ml']) {
        await container.read(settingsProvider.notifier).setSpeechLanguage(code);
        final specialized = code == 'ml' || code == 'hi';
        await pipeline.startPipeline();
        expect(
          speech.initializedModel,
          specialized ? 'whisper-$code.bin' : 'whisper.bin',
        );
        expect(speech.initializedLanguage, code);
        expect(speech.isPack, specialized);
        await pipeline.stopPipeline();
      }
    },
  );

  test('a selected language without a usable pack still runs Base', () async {
    SharedPreferences.setMockInitialValues({
      'model_path': 'whisper.bin',
      'speech_language': 'ml',
      'whisper_hi_path': 'whisper-hi.bin',
      'whisper_hi_enabled': true,
      'whisper_ml_enabled': true,
    });
    await pipeline.startPipeline();
    expect(speech.initializedLanguage, 'ml');
    expect(speech.initializedModel, 'whisper.bin');
    expect(speech.isPack, isFalse);
  });

  testWidgets(
    'select Malayalam from the listening panel and change it to Hindi in Settings',
    (tester) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MurmurApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Auto-detect'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Malayalam · മലയാളം'));
      await tester.pumpAndSettle();
      expect(find.text('Download Malayalam Whisper · 539 MB'), findsOneWidget);
      expect(
        find.textContaining('download Malayalam Whisper.'),
        findsOneWidget,
      );
      expect(
        container.read(settingsProvider).requireValue.speechLanguage,
        'ml',
      );
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Speech language'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Hindi');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hindi · हिन्दी'));
      await tester.pumpAndSettle();
      expect(find.text('Hindi Whisper'), findsOneWidget);
      expect(find.text('Malayalam Whisper'), findsNothing);
      expect(
        container.read(settingsProvider).requireValue.speechLanguage,
        'hi',
      );
      expect(audio.chunks.hasListener, isFalse);
    },
  );

  testWidgets(
    'Hinglish and Manglish use distinct downloads and remain selectable after restart',
    (tester) async {
      final requests = <String>[];
      messenger.setMockMethodCallHandler(models, (call) async {
        if (call.method == 'download') {
          requests.add(call.arguments as String);
          return requests.last == 'hinglish'
              ? 'whisper-hi.bin'
              : 'whisper-ml.bin';
        }
        return null;
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MurmurApp(),
        ),
      );
      await tester.pumpAndSettle();
      for (final pack in [ModelType.hinglish, ModelType.manglish]) {
        final choice = find.text(
          pack == ModelType.hinglish
              ? 'Auto-detect'
              : 'Hinglish · Hindi + English',
        );
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), pack.label);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining(pack.label).last);
        await tester.pumpAndSettle();
        final download = find.textContaining('Download ${pack.label} ·');
        await tester.ensureVisible(download);
        await tester.tap(download);
        await tester.pumpAndSettle();
        expect(
          container.read(settingsProvider).requireValue.activeWhisper,
          pack,
        );
      }
      expect(requests, ['hinglish', 'manglish']);
      container.invalidate(settingsProvider);
      final prefs = await container.read(settingsProvider.future);
      expect(
        prefs.enabledPacks,
        containsAll([ModelType.hinglish, ModelType.manglish]),
      );
      expect(audio.chunks.hasListener, isFalse);
    },
  );

  testWidgets(
    'a vague promise can be edited before review and cancelling leaves it local',
    (tester) async {
      await db.insert(
        Reminder(
          task: 'send it',
          status: ReminderStatus.review,
          language: 'en',
          confidence: .9,
          createdAt: DateTime.now(),
        ),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MurmurApp(),
        ),
      );
      await tester.pumpAndSettle();
      final setTime = find.text('Set time');
      await tester.ensureVisible(setTime);
      await tester.tap(setTime);
      await tester.pumpAndSettle();
      expect(find.text('Review task'), findsOneWidget);
      await tester.enterText(
        find.byType(TextFormField),
        'send the signed invoice',
      );
      await tester.tap(find.text('Choose date'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(db.rows.single.task, 'send it');
      expect(db.rows.single.status, ReminderStatus.review);
      expect(scheduler.alarms, isEmpty);
    },
  );

  testWidgets('a pack-only installation can switch back from Auto-detect', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'speech_language': 'auto',
      'whisper_hi_path': 'whisper-hi.bin',
      'whisper_hi_enabled': true,
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const MurmurApp()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Auto-detect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hindi · हिन्दी'));
    await tester.pumpAndSettle();
    expect(find.text('Start listening'), findsOneWidget);
    expect(find.textContaining('Hindi Whisper · Audio'), findsOneWidget);
  });

  test(
    'one audio window saves separate timed and immediate tasks without conversation',
    () async {
      await pipeline.startPipeline();
      expect(container.read(pipelineProvider), isA<PipelineRecording>());
      await pipeline.processWindow();
      expect(speech.samples, 3200);
      final now = DateTime.now();
      final tomorrow = DateTime(now.year, now.month, now.day + 1, 9);
      expect(scheduler.alarms, {1: tomorrow});
      expect(notifications.shown, {2});
      expect(db.rows.map((r) => r.task), ['call the doctor', 'buy milk']);
      expect(db.rows.every((r) => r.transcriptSnippet == null), isTrue);
      expect(
        container.read(transcriptProvider).single.text,
        _Speech.sample.text,
      );
      expect(
        (container.read(pipelineProvider) as PipelineRecording).unavailable,
        ['Silero VAD'],
      );
      await pipeline.processWindow();
      expect(speech.calls, 1);
    },
  );

  test(
    'permission denial cancels the stream and releases the worker, then allows retry',
    () async {
      audio.denied = true;
      await pipeline.startPipeline();
      expect(container.read(pipelineProvider), isA<PipelineError>());
      expect(audio.chunks.hasListener, isFalse);
      expect(speech.disposals, 1);
      audio.denied = false;
      await pipeline.startPipeline();
      expect(container.read(pipelineProvider), isA<PipelineRecording>());
    },
  );

  test(
    'Stop recovers when Android stopped capture but the reply never arrives',
    () async {
      await pipeline.startPipeline();
      audio.stopReply = Completer<Result<void>>();
      final stopping = pipeline.stopPipeline();
      expect(container.read(pipelineProvider), isA<PipelineStopping>());
      await stopping.timeout(const Duration(seconds: 5));
      expect(container.read(pipelineProvider), isA<PipelineIdle>());
      expect(audio.chunks.hasListener, isFalse);
      expect(speech.disposals, 1);
      await pipeline.startPipeline();
      audio.stopReply!.complete(const Ok(null));
      audio.stopReply = null;
      await Future<void>.delayed(Duration.zero);
      expect(container.read(pipelineProvider), isA<PipelineRecording>());
    },
  );

  test(
    'Stop leaves an actionable warning if Android cannot confirm shutdown',
    () async {
      await pipeline.startPipeline();
      audio.throwOnStop = true;
      audio.captureStatus = 'recording';
      await pipeline.stopPipeline();
      expect(container.read(pipelineProvider), isA<PipelineError>());
      expect(speech.disposals, 1);
      expect(audio.chunks.hasListener, isFalse);
      audio.throwOnStop = false;
      audio.captureStatus = 'idle';
      await pipeline.startPipeline();
      expect(container.read(pipelineProvider), isA<PipelineRecording>());
    },
  );

  test(
    'a worker cleanup exception cannot strand the screen on Stopping',
    () async {
      await pipeline.startPipeline();
      speech.throwOnDispose = true;
      await pipeline.stopPipeline();
      expect(container.read(pipelineProvider), isA<PipelineIdle>());
      expect(audio.stops, 1);
      expect(audio.chunks.hasListener, isFalse);
    },
  );

  test('Stop releases the mic without waiting for worker shutdown', () async {
    await pipeline.startPipeline();
    speech.closing = Completer<void>();
    await pipeline.stopPipeline().timeout(const Duration(seconds: 1));
    expect(container.read(pipelineProvider), isA<PipelineIdle>());
    expect(audio.stops, 1);
    expect(speech.calls, 0);
    speech.closing!.complete();
  });

  test(
    'stop invalidates a pending result and clears buffered audio before a restart',
    () async {
      await pipeline.startPipeline();
      final pending = Completer<Result<TranscriptResult?>>();
      speech.waiting = pending;
      final old = pipeline.processWindow();
      audio.chunks.add(Uint8List(6400));
      await pipeline.processWindow();
      expect(speech.calls, 1);
      await pipeline.stopPipeline();
      await pipeline.startPipeline();
      pending.complete(const Ok(_Speech.sample));
      await old;
      expect(db.rows, isEmpty);
      expect(container.read(transcriptProvider), isEmpty);
      speech.waiting = null;
      await pipeline.processWindow();
      expect(db.rows.length, 2);
      expect(speech.calls, 2);
    },
  );

  test(
    'a spoken doctor reminder is transcribed on a pause and scheduled for 9 AM tomorrow',
    () async {
      speech.transcript = const TranscriptResult(
        text: 'Remind me to call the doctor tomorrow at 9 a.m.',
        language: 'en',
        confidence: 0.94,
      );
      await pipeline.startPipeline();
      final quiet = Uint8List(6400);
      final voice = Int16List(3200)..fillRange(0, 3200, 1800);
      for (var i = 0; i < 30; i++) {
        audio.chunks.add(quiet);
      }
      for (var i = 0; i < 17; i++) {
        audio.chunks.add(voice.buffer.asUint8List());
      }
      expect(container.read(micLevelProvider), greaterThan(0));
      for (var i = 0; i < 5; i++) {
        audio.chunks.add(quiet);
      }
      expect(speech.calls, 0);
      audio.chunks.add(quiet);
      await Future<void>.delayed(Duration.zero);
      expect(speech.calls, 1);
      expect(speech.samples, inInclusiveRange(60000, 70000));
      expect(
        container.read(transcriptProvider).single.text,
        speech.transcript!.text,
      );
      final saved = db.rows.single;
      expect(saved.task, 'call the doctor');
      final date = saved.createdAt;
      expect(
        scheduler.alarms[1],
        DateTime(date.year, date.month, date.day + 1, 9),
      );
      expect(
        (container.read(pipelineProvider) as PipelineRecording).feedback,
        contains('saved'),
      );
      await pipeline.stopPipeline();
      expect(container.read(micLevelProvider), 0);
    },
  );

  test(
    'zero input gives feedback without asking Whisper to invent text',
    () async {
      await pipeline.startPipeline();
      for (var i = 0; i < 150; i++) {
        audio.chunks.add(Uint8List(6400));
      }
      expect(speech.calls, 0);
      expect(
        (container.read(pipelineProvider) as PipelineRecording).feedback,
        contains('silence'),
      );
    },
  );

  test('Transcribe now bypasses VAD and reports empty results', () async {
    await pipeline.startPipeline();
    speech.transcript = null;
    await pipeline.processWindow(manual: true);
    expect(speech.lastThreshold, 0);
    expect(
      (container.read(pipelineProvider) as PipelineRecording).feedback,
      contains('No words'),
    );
    expect(db.rows, isEmpty);
  });

  test('a native stop or read failure shuts down listening', () async {
    await pipeline.startPipeline();
    audio.chunks.addError(StateError('Microphone lost'));
    await Future<void>.delayed(Duration.zero);
    expect(container.read(pipelineProvider), isA<PipelineError>());
    expect(audio.chunks.hasListener, isFalse);
    await pipeline.startPipeline();
    await audio.chunks.close();
    await Future<void>.delayed(Duration.zero);
    expect(container.read(pipelineProvider), isA<PipelineIdle>());
    expect(audio.stops, 2);
  });

  test('an unresponsive microphone stops with an actionable warning', () async {
    final stopped = Completer<void>();
    container.listen(pipelineProvider, (_, value) {
      if (value is PipelineError && !stopped.isCompleted) stopped.complete();
    });
    await pipeline.startPipeline();
    await stopped.future.timeout(const Duration(seconds: 8));
    expect(container.read(pipelineProvider), isA<PipelineError>());
    expect(
      (container.read(pipelineProvider) as PipelineError).message,
      contains('No audio'),
    );
    expect(audio.chunks.hasListener, isFalse);
  });

  test(
    'both optional model downloads save only the returned local paths',
    () async {
      await container.read(settingsProvider.future);
      final ids = <String>[];
      messenger.setMockMethodCallHandler(models, (call) async {
        expect(call.method, 'download');
        ids.add(call.arguments as String);
        return call.arguments == 'speaker' ? 'ecapa_tdnn.onnx' : 'gemma.task';
      });
      final transfers = container.read(modelTransferProvider.notifier);
      await transfers.install(ModelType.speaker, download: true);
      await transfers.install(ModelType.gemma, download: true);
      final saved = container.read(settingsProvider).requireValue;
      expect(ids, ['speaker', 'gemma']);
      expect(saved.speakerModelPath, 'ecapa_tdnn.onnx');
      expect(saved.speakerEncoderEnabled, isTrue);
      expect(saved.gemmaModelPath, 'gemma.task');
      expect(saved.llmEnabled, isTrue);
      expect(audio.chunks.hasListener, isFalse);
    },
  );

  test(
    'cancelling a Gemma download does not enable the model or change the path',
    () async {
      final previous = await container.read(settingsProvider.future);
      messenger.setMockMethodCallHandler(models, (call) async => null);
      await container
          .read(modelTransferProvider.notifier)
          .install(ModelType.gemma, download: true);
      final now = container.read(settingsProvider).requireValue;
      expect(now.gemmaModelPath, previous.gemmaModelPath);
      expect(now.llmEnabled, isFalse);
      expect(container.read(modelTransferProvider), isNull);
    },
  );

  test(
    'failed scheduling surfaces a warning, snoozing persists the alarm and finishing cancels it',
    () async {
      await pipeline.startPipeline();
      scheduler.fail = true;
      await pipeline.processWindow();
      expect(
        (container.read(pipelineProvider) as PipelineRecording).warning,
        isNotNull,
      );
      final notifier = container.read(remindersProvider.notifier);
      const duration = Duration(minutes: 15);
      expect((await notifier.snooze(db.rows.last, duration)).isOk, isFalse);
      expect(db.rows.last.status, ReminderStatus.pending);
      scheduler.fail = false;
      await notifier.snooze(db.rows.last, duration);
      expect(db.rows.last.status, ReminderStatus.snoozed);
      expect(db.rows.last.scheduledAt, scheduler.alarms[2]);
      expect(notifications.shown, isEmpty);
      await notifier.finish(2, ReminderStatus.confirmed);
      expect(scheduler.alarms, isEmpty);
      expect(db.rows.last.status, ReminderStatus.confirmed);
    },
  );

  testWidgets(
    'one tap from Transcripts installs both models and keeps the mic off',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final requested = <String>[];
      messenger.setMockMethodCallHandler(models, (call) async {
        expect(call.method, 'download');
        requested.add(call.arguments as String);
        return call.arguments == 'whisper' ? 'whisper.bin' : 'silero_vad.onnx';
      });
      await tester.binding.setSurfaceSize(const Size(320, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MurmurApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Transcripts'));
      await tester.pumpAndSettle();
      expect(requested, isEmpty);
      await tester.tap(find.text('Download models'));
      await tester.pumpAndSettle();
      expect(requested, ['whisper', 'vad']);
      expect(find.text('Start listening'), findsOneWidget);
      expect(audio.chunks.hasListener, isFalse);
      container.invalidate(settingsProvider);
      final settings = await container.read(settingsProvider.future);
      expect(settings.whisperModelPath, 'whisper.bin');
      expect(settings.vadModelPath, 'silero_vad.onnx');
      expect(settings.vadEnabled, isTrue);
    },
  );

  testWidgets(
    'select and download IndicConformer, restore Whisper and keep both paths',
    (tester) async {
      messenger.setMockMethodCallHandler(models, (call) async {
        expect(call.method, 'download');
        expect(call.arguments, 'indicConformer');
        return 'indic.onnx';
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MurmurApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('IndicConformer'));
      await tester.pumpAndSettle();
      expect(find.text('Speech language'), findsNothing);
      final download = find.text('Download · 138 MB');
      await tester.ensureVisible(download);
      await tester.pumpAndSettle();
      await tester.tap(download);
      await tester.pumpAndSettle();
      container.invalidate(settingsProvider);
      await tester.pumpAndSettle();
      final chosen = container.read(settingsProvider).requireValue;
      expect(chosen.engine, SpeechEngine.indicConformer);
      expect(chosen.activeModelPath, 'indic.onnx');
      await tester.drag(find.byType(ListView), const Offset(0, 650));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Whisper models'));
      await tester.pumpAndSettle();
      final back = container.read(settingsProvider).requireValue;
      expect(back.activeModelPath, 'whisper.bin');
      expect(back.indicPath, 'indic.onnx');
      expect(audio.stops, 0);
    },
  );

  testWidgets('Gemma downloads directly from Settings with only the model ID', (
    tester,
  ) async {
    final requests = <MethodCall>[];
    messenger.setMockMethodCallHandler(models, (call) async {
      requests.add(call);
      return 'gemma.task';
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const MurmurApp()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final button = find.text('Download · 555 MB');
    await tester.scrollUntilVisible(
      button,
      250,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(requests.single.method, 'download');
    expect(requests.single.arguments, 'gemma');
    expect(find.text('Installed · gemma.task'), findsOneWidget);
    expect(container.read(settingsProvider).requireValue.llmEnabled, isTrue);
    expect(audio.chunks.hasListener, isFalse);
  });

  testWidgets(
    'cancel a download from Settings without starting the mic or losing the old model',
    (tester) async {
      final download = Completer<String?>();
      messenger.setMockMethodCallHandler(models, (call) async {
        if (call.method == 'cancelDownload') {
          download.complete(null);
          return null;
        }
        expect(call.method, 'download');
        expect(call.arguments, 'whisper');
        return download.future;
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MurmurApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Redownload · 60 MB'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Redownload · 60 MB'));
      await tester.pumpAndSettle();
      await messenger.handlePlatformMessage(
        models.name,
        models.codec.encodeMethodCall(const MethodCall('progress', 45)),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.text('45% of 60 MB'), findsOneWidget);
      await pipeline.startPipeline();
      expect(audio.chunks.hasListener, isFalse);
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(container.read(modelTransferProvider), isNull);
      expect(
        container.read(settingsProvider).requireValue.whisperModelPath,
        'whisper.bin',
      );
      expect(find.text('Redownload · 60 MB'), findsOneWidget);
    },
  );

  test('retry just Silero after a failed second download', () async {
    SharedPreferences.setMockInitialValues({});
    await container.read(settingsProvider.future);
    var fail = true;
    final requested = <String>[];
    messenger.setMockMethodCallHandler(models, (call) async {
      requested.add(call.arguments as String);
      if (call.arguments == 'whisper') return 'whisper.bin';
      if (fail) throw PlatformException(code: 'DOWNLOAD', message: 'Offline');
      return 'silero_vad.onnx';
    });
    final notifier = container.read(modelTransferProvider.notifier);
    final message = await notifier.install(
      ModelType.whisper,
      download: true,
      includeVad: true,
    );
    expect(message, contains('Retry Silero'));
    expect(
      container.read(settingsProvider).requireValue.whisperModelPath,
      'whisper.bin',
    );
    expect(container.read(settingsProvider).requireValue.vadEnabled, isFalse);
    fail = false;
    await notifier.install(ModelType.vad, download: true);
    expect(requested, ['whisper', 'vad', 'vad']);
    expect(container.read(settingsProvider).requireValue.vadEnabled, isTrue);
  });

  testWidgets(
    'Transcripts adds only Silero to an existing Whisper installation',
    (tester) async {
      SharedPreferences.setMockInitialValues({'model_path': 'whisper.bin'});
      final requested = <String>[];
      messenger.setMockMethodCallHandler(models, (call) async {
        expect(call.method, 'download');
        requested.add(call.arguments as String);
        return 'silero_vad.onnx';
      });
      await tester.binding.setSurfaceSize(const Size(320, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MurmurApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Transcripts'));
      await tester.pumpAndSettle();
      expect(find.text('Start listening'), findsOneWidget);
      await tester.tap(find.text('Download Silero'));
      await tester.pumpAndSettle();
      expect(find.text('Download Silero'), findsNothing);
      expect(requested, ['vad']);
      expect(audio.chunks.hasListener, isFalse);
      final settings = container.read(settingsProvider).requireValue;
      expect(settings.whisperModelPath, 'whisper.bin');
      expect(settings.vadEnabled, isTrue);
    },
  );

  testWidgets('first launch imports a model without opening the microphone', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const MurmurApp()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import Whisper'));
    await tester.pumpAndSettle();
    expect(
      container.read(settingsProvider).requireValue.whisperModelPath,
      'whisper.bin',
    );
    expect(find.text('Start listening'), findsOneWidget);
    expect(audio.chunks.hasListener, isFalse);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Whisper'),
      180,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Whisper'), findsOneWidget);
    await tester.tap(find.text('Transcripts'));
    await tester.pumpAndSettle();
    expect(find.text('Download Silero'), findsOneWidget);
    // The extra Silero action wraps onto a second line on narrow phones.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -240));
    await tester.pumpAndSettle();
    expect(find.text('No speech transcribed yet.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
