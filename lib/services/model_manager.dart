import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:murmur/core/result.dart';

enum ModelType {
  whisper('Whisper', '60 MB'),
  indicConformer('IndicConformer', '138 MB'),
  hinglish('Hinglish', '60 MB', 'hi-en'),
  manglish('Manglish', '190 MB', 'ml-en'),
  whisperHindi('Hindi Whisper', '190 MB', 'hi'),
  whisperMalayalam('Malayalam Whisper', '539 MB', 'ml'),
  vad('Silero VAD', '2.3 MB'),
  speaker('Speaker labels', '42 MB'),
  gemma('Gemma', '555 MB');

  const ModelType(this.label, this.downloadSize, [this.language]);
  final String label;
  final String downloadSize;
  final String? language;
}

final modelManagerProvider = Provider((ref) => ModelManager());

class ModelManager {
  static const _channel = MethodChannel('com.murmur.models');

  Future<Result<void>> openGemmaTerms() async {
    try {
      await _channel.invokeMethod<void>('gemmaTerms');
      return const Ok(null);
    } catch (error) {
      return Err('View the terms at ai.google.dev/gemma/terms', cause: error);
    }
  }

  Future<Result<String?>> downloadModel(
    ModelType model,
    void Function(int) onProgress,
  ) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'progress') onProgress(call.arguments as int);
    });
    try {
      return Ok(await _channel.invokeMethod<String>('download', model.name));
    } on PlatformException catch (error) {
      return Err(error.message ?? 'Model download failed.', cause: error);
    } catch (error) {
      return Err('Model downloads are available on Android.', cause: error);
    } finally {
      _channel.setMethodCallHandler(null);
    }
  }

  Future<Result<void>> cancelDownload() async {
    try {
      await _channel.invokeMethod<void>('cancelDownload');
      return const Ok(null);
    } catch (error) {
      return Err('Could not cancel the download.', cause: error);
    }
  }

  Future<Result<String?>> importModel(ModelType model) async {
    try {
      return Ok(await _channel.invokeMethod<String>('import', model.name));
    } on PlatformException catch (error) {
      return Err(error.message ?? 'Model import failed.', cause: error);
    } catch (error) {
      return Err('The model picker is available on Android.', cause: error);
    }
  }

  Future<bool> available(String path) async {
    try {
      return path.isNotEmpty && await File(path).length() > 0;
    } on FileSystemException {
      return false;
    }
  }
}
