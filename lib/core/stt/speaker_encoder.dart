import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import 'package:murmur/core/audio/mel_extractor.dart';
import 'package:murmur/core/result.dart';

/// The downloadable ECAPA graph includes its own filterbank. Older imports
/// take precomputed [1, 80, T] features. Both return 192 output values.
class SpeakerEncoder {
  OrtSession? _session;
  bool get isLoaded => _session != null;

  Future<Result<void>> load(String modelPath) async {
    try {
      final session = await OnnxRuntime().createSession(
        modelPath,
        options: OrtSessionOptions(intraOpNumThreads: 2, interOpNumThreads: 1),
      );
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
      final OrtValue input;
      if (session.inputNames.single == 'waveform') {
        // Bound peak memory on a phone even if a full 30 s window arrives.
        final count = pcm.length.clamp(0, 16000 * 6);
        final clip = Float32List.sublistView(pcm, 0, count);
        input = await OrtValue.fromList(clip, [1, count]);
      } else {
        final (mel, bins, frames) = MelExtractor.computeForOnnx(pcm);
        input = await OrtValue.fromList(mel, [1, bins, frames]);
      }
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
