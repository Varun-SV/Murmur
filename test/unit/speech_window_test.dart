import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:murmur/core/audio/speech_window.dart';

void main() {
  final quiet = Uint8List(6400);
  final samples = Int16List(3200)..fillRange(0, 3200, 400);
  final voice = samples.buffer.asUint8List();

  test('isolated clicks do not turn into a phrase, real speech does', () {
    final tracker = SpeechWindow();
    tracker.add(voice);
    for (var i = 0; i < 10; i++) {
      tracker.add(quiet);
    }
    expect(tracker.ready, isFalse);
    expect(tracker.hasSound, isFalse);
    tracker.add(voice);
    tracker.add(voice);
    for (var i = 0; i < 6; i++) {
      tracker.add(quiet);
    }
    expect(tracker.ready, isTrue);
    tracker.finish(Int16List(19 * 3200));
    expect(tracker.ready, isFalse);
    expect(tracker.hasSound, isFalse);
  });

  test('long speech is processed even without a gap', () {
    final tracker = SpeechWindow();
    for (var i = 0; i < 60; i++) {
      tracker.add(voice);
    }
    expect(tracker.ready, isTrue);
    expect(tracker.finish(Int16List(60 * 3200)), hasLength(60 * 3200));
  });

  test('signal monitoring accepts odd offsets and resets on a new session', () {
    final tracker = SpeechWindow();
    final bytes = Uint8List(voice.length + 1)..setAll(1, voice);
    tracker.add(quiet);
    expect(tracker.flatSamples, 3200);
    tracker.add(Uint8List.sublistView(bytes, 1));
    expect(tracker.flatSamples, 0);
    expect(tracker.level, greaterThan(0));
    tracker.reset();
    expect(tracker.level, 0);
    expect(tracker.hasSound, isFalse);
  });
}
