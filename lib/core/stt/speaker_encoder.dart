import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import 'package:murmur/core/audio/mel_extractor.dart';
import 'package:murmur/core/result.dart';

/// ECAPA-TDNN export with one [1, 80, T] log-mel input and 192 output values.
class SpeakerEncoder {
  OrtSession? _session;
  bool get isLoaded => _session != null;

  Future<Result<void>> load(String modelPath) async {
    try {
      final session = await OnnxRuntime().createSession(modelPath);
      if (session.inputNames.length != 1 || session.outputNames.length != 1) {
        await session.close();
        return const Err('Expected a single-input ECAPA model.');
      }
      _session = session;
      return const Ok(null);
    } catch (error) {
      return Err('Could not load speaker encoder.', cause: error);
    }
  }

  Future<Result<Float32List>> embed(Float32List pcm) async {
    final session = _session;
    if (session == null) return const Err('Speaker encoder not loaded.');
    final live = <OrtValue>[];
    try {
      final (mel, bins, frames) = MelExtractor.computeForOnnx(pcm);
      final input = await OrtValue.fromList(mel, [1, bins, frames]);
      live.add(input);
      final output = await session.run({session.inputNames.single: input});
      live.addAll(output.values);
      final vector = (await output.values.single.asFlattenedList()).cast<num>();
      if (vector.length != 192) {
        return const Err('Expected 192 speaker features.');
      }
      final norm = math.sqrt(vector.fold<double>(0, (sum, x) => sum + x * x));
      if (!norm.isFinite || norm < 1e-10) {
        return const Err('Invalid speaker embedding.');
      }
      return Ok(Float32List.fromList(vector.map((x) => x / norm).toList()));
    } catch (error) {
      return Err('Speaker encoding failed.', cause: error);
    } finally {
      await Future.wait(live.map((value) => value.dispose()));
    }
  }

  Future<void> dispose() async {
    await _session?.close();
    _session = null;
  }
}
