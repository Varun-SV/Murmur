import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import 'package:murmur/core/result.dart';

/// Silero v5/v6 at 16 kHz. Each 512-sample window has 64 samples of left
/// context, and the recurrent state lives on the native side between windows.
class VadDetector {
  OrtSession? _session;
  bool get isLoaded => _session != null;

  Future<Result<void>> load(String modelPath) async {
    try {
      final session = await OnnxRuntime().createSession(
        modelPath,
        options: OrtSessionOptions(intraOpNumThreads: 1, interOpNumThreads: 1),
      );
      if (!session.inputNames.toSet().containsAll(['input', 'state', 'sr']) ||
          !session.outputNames.toSet().containsAll(['output', 'stateN'])) {
        await session.close();
        return const Err('Expected a Silero VAD v5/v6 model.');
      }
      _session = session;
      return const Ok(null);
    } catch (error) {
      return Err('Could not load Silero VAD.', cause: error);
    }
  }

  Future<Result<double>> maxSpeechProbability(
    Float32List pcm, {
    double stopAt = 1,
  }) async {
    final session = _session;
    if (session == null) return const Err('VadDetector not loaded');
    const size = 512;
    const context = 64;
    var maximum = 0.0;
    final live = <OrtValue>{};
    try {
      final rate = await OrtValue.fromList(Int64List.fromList([16000]), []);
      live.add(rate);
      var state = await OrtValue.fromList(Float32List(256), [2, 1, 128]);
      live.add(state);
      for (var start = 0; start < pcm.length; start += size) {
        final frame = Float32List(size + context);
        final count = (pcm.length - start).clamp(0, size);
        if (start != 0) frame.setRange(0, context, pcm, start - context);
        frame.setRange(context, context + count, pcm, start);
        final input = await OrtValue.fromList(frame, [1, size + context]);
        live.add(input);
        final output = await session.run({
          'input': input,
          'state': state,
          'sr': rate,
        });
        live.addAll(output.values);
        final score = output['output'];
        final nextState = output['stateN'];
        if (score == null || nextState == null) {
          return const Err('Missing Silero output.');
        }
        final probability = (await score.asFlattenedList()).single as num;
        if (probability > maximum) maximum = probability.toDouble();
        if (maximum >= stopAt) break;
        state = nextState;
        live.removeAll([state, rate]);
        await Future.wait(live.map((value) => value.dispose()));
        live
          ..clear()
          ..addAll([state, rate]);
      }
      return Ok(maximum);
    } catch (error) {
      return Err('VAD inference failed.', cause: error);
    } finally {
      await Future.wait(live.map((value) => value.dispose()));
    }
  }

  Future<void> dispose() async {
    await _session?.close();
    _session = null;
  }
}
