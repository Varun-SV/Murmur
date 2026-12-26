import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:murmur/core/audio/indic_features.dart';
import 'package:murmur/core/result.dart';
import 'package:murmur/core/stt/indic_decoder.dart';

/// Used only by the long-lived speech isolate. Keep one CPU thread and one
/// session across phrases. The Android ONNX plugin runs on a background queue.
class IndicRecognizer {
  OrtSession? _session;

  Future<Result<void>> load(String path) async {
    try {
      final session = await OnnxRuntime().createSession(
        path,
        options: OrtSessionOptions(intraOpNumThreads: 1, interOpNumThreads: 1),
      );
      if (!session.inputNames.toSet().containsAll(['audio_signal', 'length']) ||
          !session.outputNames.contains('logprobs')) {
        await session.close();
        return const Err(
          'Expected the Malayalam IndicConformer model. Download it in Settings.',
        );
      }
      _session = session;
      return const Ok(null);
    } catch (error) {
      return Err(
        'Cannot load IndicConformer. Redownload it in Settings.',
        cause: error,
      );
    }
  }

  Future<Result<String>> transcribe(Float32List samples) async {
    final session = _session;
    if (session == null) return const Err('IndicConformer is not loaded.');
    final live = <OrtValue>[];
    try {
      final features = IndicFeatures.compute(samples);
      final frames = features.length ~/ IndicFeatures.bands;
      if (frames < 4) return const Ok('');
      final signal = await OrtValue.fromList(features, [
        1,
        IndicFeatures.bands,
        frames,
      ]);
      live.add(signal);
      final length = await OrtValue.fromList(Int64List.fromList([frames]), [1]);
      live.add(length);
      final output = await session.run({
        'audio_signal': signal,
        'length': length,
      });
      live.addAll(output.values);
      final scores = output['logprobs'];
      if (scores == null ||
          scores.shape.length != 3 ||
          scores.shape[0] != 1 ||
          scores.shape.last != 257) {
        return const Err(
          'Unexpected IndicConformer output. Check the model in Settings.',
        );
      }
      return Ok(decodeIndic(await scores.asFlattenedList()));
    } catch (error) {
      return Err(
        'IndicConformer could not transcribe this phrase. Try again or switch to Whisper.',
        cause: error,
      );
    } finally {
      await Future.wait(live.map((v) => v.dispose()));
    }
  }

  Future<void> dispose() async {
    final session = _session;
    _session = null;
    await session?.close();
  }
}
