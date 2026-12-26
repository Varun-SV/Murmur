import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:murmur/core/result.dart';
import 'package:murmur/data/database/history_store.dart';
import 'package:murmur/core/stt/speech_languages.dart';
import 'package:murmur/services/model_manager.dart';

@immutable
class AppSettings {
  const AppSettings({
    this.vadEnabled = false,
    this.vadThreshold = 0.5,
    this.whisperModelPath = '',
    this.engine = SpeechEngine.whisper,
    this.indicPath = '',
    this.speechLanguage = 'auto',
    this.languagePackPaths = const {},
    this.enabledPacks = const {},
    this.vadModelPath = '',
    this.speakerEncoderEnabled = false,
    this.speakerModelPath = '',
    this.llmEnabled = false,
    this.saveHistory = false,
    this.historyMb = 250,
    this.calendarId,
    this.calendarName = '',
    this.useClock = false,
    this.gemmaModelPath = '',
  });

  final bool vadEnabled;
  final double vadThreshold;
  final String whisperModelPath;
  final SpeechEngine engine;
  final String indicPath;
  bool get useIndic => engine == SpeechEngine.indicConformer;
  ModelType get activeModel =>
      useIndic ? ModelType.indicConformer : activeWhisper;
  String get activeModelPath => path(activeModel);
  final String speechLanguage;
  final Map<ModelType, String> languagePackPaths;
  final Set<ModelType> enabledPacks;
  ModelType? get languagePack =>
      ModelType.values
          .where((type) => type.language == speechLanguage)
          .firstOrNull;
  ModelType get activeWhisper {
    final pack = languagePack;
    return pack != null && enabled(pack) ? pack : ModelType.whisper;
  }

  final String vadModelPath;
  final bool speakerEncoderEnabled;
  final String speakerModelPath;
  final bool llmEnabled;
  final bool saveHistory;
  final int historyMb;
  final int? calendarId;
  final String calendarName;
  final bool useClock;
  final String gemmaModelPath;

  String path(ModelType model) => switch (model) {
    ModelType.whisper => whisperModelPath,
    ModelType.indicConformer => indicPath,
    ModelType.hinglish ||
    ModelType.manglish ||
    ModelType.whisperHindi ||
    ModelType.whisperMalayalam => languagePackPaths[model] ?? '',
    ModelType.vad => vadModelPath,
    ModelType.speaker => speakerModelPath,
    ModelType.gemma => gemmaModelPath,
  };
  bool enabled(ModelType model) => switch (model) {
    ModelType.whisper => true,
    ModelType.indicConformer => useIndic,
    ModelType.hinglish ||
    ModelType.manglish ||
    ModelType.whisperHindi ||
    ModelType.whisperMalayalam =>
      enabledPacks.contains(model) && path(model).isNotEmpty,
    ModelType.vad => vadEnabled,
    ModelType.speaker => speakerEncoderEnabled,
    ModelType.gemma => llmEnabled,
  };
}

class SettingsNotifier extends AsyncNotifier<AppSettings> {
  late SharedPreferences _prefs;
  static const _paths = {
    ModelType.whisper: 'model_path',
    ModelType.indicConformer: 'indic_conformer_path',
    ModelType.hinglish: 'hinglish_path',
    ModelType.manglish: 'manglish_path',
    ModelType.whisperHindi: 'whisper_hi_path',
    ModelType.whisperMalayalam: 'whisper_ml_path',
    ModelType.vad: 'vad_model_path',
    ModelType.speaker: 'speaker_model_path',
    ModelType.gemma: 'gemma_model_path',
  };
  static const _enabled = {
    ModelType.hinglish: 'hinglish_enabled',
    ModelType.manglish: 'manglish_enabled',
    ModelType.whisperHindi: 'whisper_hi_enabled',
    ModelType.whisperMalayalam: 'whisper_ml_enabled',
    ModelType.vad: 'vad_enabled',
    ModelType.speaker: 'speaker_enabled',
    ModelType.gemma: 'llm_enabled',
  };

  @override
  Future<AppSettings> build() async {
    _prefs = await SharedPreferences.getInstance();
    return _read();
  }

  AppSettings _read() => AppSettings(
    vadEnabled: _prefs.getBool('vad_enabled') ?? false,
    vadThreshold: _prefs.getDouble('vad_threshold')?.clamp(0.1, 0.9) ?? 0.5,
    whisperModelPath: _prefs.getString('model_path') ?? '',
    engine:
        _prefs.getString('speech_engine') == SpeechEngine.indicConformer.name
            ? SpeechEngine.indicConformer
            : SpeechEngine.whisper,
    indicPath: _prefs.getString('indic_conformer_path') ?? '',
    speechLanguage: _readLanguage(),
    languagePackPaths: {
      for (final type in ModelType.values)
        if (type.language != null) type: _prefs.getString(_paths[type]!) ?? '',
    },
    enabledPacks: {
      for (final type in ModelType.values)
        if (type.language != null && (_prefs.getBool(_enabled[type]!) ?? false))
          type,
    },
    vadModelPath: _prefs.getString('vad_model_path') ?? '',
    speakerEncoderEnabled: _prefs.getBool('speaker_enabled') ?? false,
    speakerModelPath: _prefs.getString('speaker_model_path') ?? '',
    llmEnabled: _prefs.getBool('llm_enabled') ?? false,
    saveHistory: _prefs.getBool('save_history') ?? false,
    historyMb:
        HistoryStore.limits.contains(_prefs.getInt('history_mb'))
            ? _prefs.getInt('history_mb')!
            : 250,
    calendarId: _prefs.getInt('calendar_id'),
    calendarName: _prefs.getString('calendar_name') ?? '',
    useClock: _prefs.getBool('use_clock') ?? false,
    gemmaModelPath: _prefs.getString('gemma_model_path') ?? '',
  );

  String _readLanguage() {
    final language = _prefs.getString('speech_language');
    return language != null && speechLanguages.containsKey(language)
        ? language
        : 'auto';
  }

  Future<void> setSpeechLanguage(String code) async {
    if (!speechLanguages.containsKey(code)) return;
    await _prefs.setString('speech_language', code);
    state = AsyncData(_read());
  }

  Future<void> setEngine(SpeechEngine engine) async {
    await _prefs.setString('speech_engine', engine.name);
    state = AsyncData(_read());
  }

  Future<void> setHistory(bool value) async {
    await _prefs.setBool('save_history', value);
    state = AsyncData(_read());
  }

  Future<void> setBudget(int mb) async {
    if (!HistoryStore.limits.contains(mb)) return;
    await HistoryStore.limit(mb);
    await _prefs.setInt('history_mb', mb);
    state = AsyncData(_read());
  }

  Future<void> setClock(bool value) async {
    await _prefs.setBool('use_clock', value);
    state = AsyncData(_read());
  }

  Future<void> setCalendar(int? id, String name) async {
    if (id == null) {
      await _prefs.remove('calendar_id');
    } else {
      await _prefs.setInt('calendar_id', id);
    }
    await _prefs.setString('calendar_name', name);
    state = AsyncData(_read());
  }

  Future<void> setEnabled(ModelType type, bool enabled) async {
    final key = _enabled[type];
    if (key == null) return;
    await _prefs.setBool(key, enabled);
    state = AsyncData(_read());
  }

  Future<void> setVadThreshold(double value) async {
    await _prefs.setDouble('vad_threshold', value);
    state = AsyncData(_read());
  }

  Future<void> setPath(ModelType type, String path) async {
    final key = _paths[type];
    if (key == null) return;
    await _prefs.setString(key, path.trim());
    if (type != ModelType.whisper) {
      await setEnabled(type, path.trim().isNotEmpty);
    }
    state = AsyncData(_read());
  }
}

final settingsProvider = AsyncNotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);

@immutable
class ModelTransfer {
  const ModelTransfer(this.model, {this.percent, this.cancelling = false});
  final ModelType model;
  final int? percent;
  final bool cancelling;
  bool get downloading => percent != null;
}

class ModelTransferNotifier extends Notifier<ModelTransfer?> {
  @override
  ModelTransfer? build() => null;

  Future<String?> cancel() async {
    final current = state;
    if (current == null || !current.downloading || current.cancelling) {
      return null;
    }
    final pending = ModelTransfer(
      current.model,
      percent: current.percent,
      cancelling: true,
    );
    state = pending;
    final result = await ref.read(modelManagerProvider).cancelDownload();
    if (result case Err(:final message) when state == pending) {
      state = current;
      return message;
    }
    return null;
  }

  Future<String?> install(
    ModelType model, {
    bool download = false,
    bool includeVad = false,
  }) async {
    if (state != null) return 'Another model transfer is already in progress.';
    final manager = ref.read(modelManagerProvider);
    final models = [
      model,
      if (download &&
          (model == ModelType.whisper || model == ModelType.indicConformer) &&
          includeVad &&
          ref.read(settingsProvider).requireValue.vadModelPath.isEmpty)
        ModelType.vad,
    ];
    try {
      for (final type in models) {
        state = ModelTransfer(type, percent: download ? 0 : null);
        final result =
            download
                ? await manager.downloadModel(type, (percent) {
                  if (state?.cancelling == false) {
                    state = ModelTransfer(type, percent: percent);
                  }
                })
                : await manager.importModel(type);
        switch (result) {
          case Err(:final message):
            if (type != model) {
              return '${model.label} is ready. Retry Silero VAD in Settings. $message';
            }
            return message;
          case Ok(:final value):
            if (value == null) return null;
            await ref.read(settingsProvider.notifier).setPath(type, value);
            if (state?.cancelling == true) return null;
        }
      }
      return models.length > 1
          ? '${model.label} and Silero VAD are ready.'
          : '${model.label} installed.';
    } catch (error) {
      return 'Could not save this model. Please try again.';
    } finally {
      state = null;
    }
  }
}

final modelTransferProvider =
    NotifierProvider<ModelTransferNotifier, ModelTransfer?>(
      ModelTransferNotifier.new,
    );
