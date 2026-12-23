import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:murmur/core/result.dart';
import 'package:murmur/services/model_manager.dart';

@immutable
class AppSettings {
  const AppSettings({
    this.vadEnabled = false,
    this.vadThreshold = 0.5,
    this.whisperModelPath = '',
    this.vadModelPath = '',
    this.speakerEncoderEnabled = false,
    this.speakerModelPath = '',
    this.llmEnabled = false,
    this.gemmaModelPath = '',
  });

  final bool vadEnabled;
  final double vadThreshold;
  final String whisperModelPath;
  final String vadModelPath;
  final bool speakerEncoderEnabled;
  final String speakerModelPath;
  final bool llmEnabled;
  final String gemmaModelPath;

  String path(ModelType model) => switch (model) {
    ModelType.whisper => whisperModelPath,
    ModelType.vad => vadModelPath,
    ModelType.speaker => speakerModelPath,
    ModelType.gemma => gemmaModelPath,
  };
  bool enabled(ModelType model) => switch (model) {
    ModelType.whisper => true,
    ModelType.vad => vadEnabled,
    ModelType.speaker => speakerEncoderEnabled,
    ModelType.gemma => llmEnabled,
  };
}

class SettingsNotifier extends AsyncNotifier<AppSettings> {
  late SharedPreferences _prefs;
  static const _paths = {
    ModelType.whisper: 'model_path',
    ModelType.vad: 'vad_model_path',
    ModelType.speaker: 'speaker_model_path',
    ModelType.gemma: 'gemma_model_path',
  };
  static const _enabled = {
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
    vadModelPath: _prefs.getString('vad_model_path') ?? '',
    speakerEncoderEnabled: _prefs.getBool('speaker_enabled') ?? false,
    speakerModelPath: _prefs.getString('speaker_model_path') ?? '',
    llmEnabled: _prefs.getBool('llm_enabled') ?? false,
    gemmaModelPath: _prefs.getString('gemma_model_path') ?? '',
  );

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
          model == ModelType.whisper &&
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
              return 'Whisper is ready. Retry Silero VAD in Settings. $message';
            }
            return message;
          case Ok(:final value):
            if (value == null) return null;
            await ref.read(settingsProvider.notifier).setPath(type, value);
            if (state?.cancelling == true) return null;
        }
      }
      return models.length > 1
          ? 'Whisper and Silero VAD are ready.'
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
