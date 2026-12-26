import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:murmur/core/audio/indic_features.dart';
import 'package:murmur/core/stt/indic_decoder.dart';

void main() {
  test(
    'preprocessing matches 80 normalized Slaney bands at the reflected edge',
    () {
      final x = Float32List.fromList(
        List.generate(24037, (i) => ((i * 7993) % 32123 - 16000) / 32768),
      );
      final result = IndicFeatures.compute(x);
      expect(result, hasLength(150 * 80));
      // kaldi-native-fbank 1.24.0, per-feature normalization, NeMo CTC.
      const edge = [
        1.7376481,
        -5.572399,
        -3.6208868,
        -6.2460117,
        -2.1840737,
        -6.207659,
        -1.6381251,
        -3.1008675,
      ];
      for (var band = 0; band < edge.length; band++) {
        expect(result[band * 150], closeTo(edge[band], .003));
      }
      for (var i = 0; i < 80; i++) {
        expect(
          result.sublist(i * 150, (i + 1) * 150).reduce((a, b) => a + b),
          closeTo(0, .001),
        );
      }
    },
  );
  test('tiny clips and constant silence have finite features', () {
    expect(IndicFeatures.compute(Float32List(5)), isEmpty);
    expect(IndicFeatures.compute(Float32List(240)), everyElement(0.0));
    expect(IndicFeatures.compute(Float32List(16000)), everyElement(0.0));
  });
  test('CTC blanks separate repeated tokens and boundaries become spaces', () {
    List<double> logits(List<int> tokens) => [
      for (final token in tokens)
        for (var i = 0; i < 257; i++) i == token ? 0.0 : -10.0,
    ];
    expect(
      decodeIndic(logits([256, 4, 4, 1, 1, 256, 1, 0, 8, 256])),
      'പന്ന് ക',
    );
    expect(decodeIndic(logits([0, 256, 256])), isEmpty);
    expect(() => decodeIndic([1.0]), throwsFormatException);
  });
}
