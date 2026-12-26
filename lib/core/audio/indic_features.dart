import 'dart:math' as math;
import 'dart:typed_data';

import 'package:murmur/core/audio/mel_extractor.dart';

/// NeMo CTC features for 16 kHz mono samples in [-1, 1]. This model needs
/// Slaney filters and per-band normalization, unlike the speaker encoder.
class IndicFeatures {
  static const bands = 80;
  static const _window = 400;
  static const _hop = 160;
  static const _fft = 512;
  static final _hann = Float64List.fromList(
    List.generate(
      _window,
      (i) => .5 - .5 * math.cos(2 * math.pi * i / _window),
    ),
  );
  static final _filters = _makeFilters();

  // Keep only nonzero bins. Each bin contributes to at most two filters.
  static List<(int, Float64List)> _makeFilters() {
    final step = math.log(6.4) / 27;
    final maxMel = 15 + math.log(8) / step;
    final edges = List.generate(bands + 2, (i) {
      final mel = maxMel * i / (bands + 1);
      return mel < 15 ? mel * (200 / 3) : 1000 * math.exp(step * (mel - 15));
    });
    const binHz = 16000 / _fft;
    return List.generate(bands, (m) {
      final left = edges[m], peak = edges[m + 1], right = edges[m + 2];
      final first = (left / binHz).ceil();
      final weights = Float64List((right / binHz).ceil() - first);
      for (var k = 0; k < weights.length; k++) {
        final hz = (first + k) * binHz;
        weights[k] =
            math.min(
              (hz - left) / (peak - left),
              (right - hz) / (right - peak),
            ) *
            2 /
            (right - left);
      }
      return (first, weights);
    });
  }

  /// Return [1, 80, frames] in contiguous row-major order.
  static Float32List compute(Float32List samples) {
    final frames = (samples.length + _hop ~/ 2) ~/ _hop;
    if (frames < 2) return Float32List(0);
    final result = Float32List(bands * frames);
    final frame = Float64List(_fft);
    final real = Float64List(_fft);
    final imag = Float64List(_fft);
    final power = Float64List(_fft ~/ 2 + 1);
    for (var t = 0; t < frames; t++) {
      final start = t * _hop + (_hop - _window) ~/ 2;
      var previous = 0.0;
      for (var i = 0; i < _window; i++) {
        final pos = start + i;
        // Reflect both edges instead of dropping short syllables.
        final index =
            pos < 0
                ? -pos - 1
                : pos < samples.length
                ? pos
                : 2 * samples.length - 1 - pos;
        final sample = samples[index];
        if (i == 0) previous = sample;
        frame[i] = (sample - .97 * previous) * _hann[i];
        previous = sample;
      }
      MelExtractor.fft(frame, real, imag);
      for (var k = 0; k < power.length; k++) {
        power[k] = real[k] * real[k] + imag[k] * imag[k];
      }
      for (var m = 0; m < bands; m++) {
        final (first, weights) = _filters[m];
        var energy = 0.0;
        for (var k = 0; k < weights.length; k++) {
          energy += weights[k] * power[first + k];
        }
        result[m * frames + t] = math.log(
          math.max(1.1920928955078125e-7, energy),
        );
      }
    }
    for (var m = 0; m < bands; m++) {
      final offset = m * frames;
      var mean = 0.0;
      for (var i = 0; i < frames; i++) {
        mean += result[offset + i];
      }
      mean /= frames;
      var variance = 0.0;
      for (var i = 0; i < frames; i++) {
        final delta = result[offset + i] - mean;
        variance += delta * delta;
      }
      final scale = 1 / (math.sqrt(variance / frames) + 1e-5);
      for (var i = 0; i < frames; i++) {
        result[offset + i] = (result[offset + i] - mean) * scale;
      }
    }
    return result;
  }
}
