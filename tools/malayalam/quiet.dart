// Count requests made before Silero. No platform channel or microphone.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:murmur/core/audio/ring_buffer.dart';
import 'package:murmur/core/audio/speech_window.dart';

void main() {
  for (final amplitude in [0, 24, 50]) {
    final window = SpeechWindow();
    final ring = RingBuffer();
    final samples = Int16List(3200);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = i.isEven ? amplitude : -amplitude;
    }
    final bytes = Uint8List.view(samples.buffer);
    var sent = 0, frames = 0, flat = 0;
    for (var i = 0; i < 5 * 3600; i++) {
      ring.write(bytes);
      window.add(bytes);
      if (!window.ready) continue;
      final silent =
          window.flatSamples >= ring.count && ring.count >= SpeechWindow.rate;
      final clip = window.finish(ring.flush());
      if (silent) {
        flat++;
        continue;
      }
      sent++;
      frames += (clip.length + 511) ~/ 512;
    }
    stdout.writeln(
      jsonEncode({
        'sampleAmplitude': amplitude,
        'flatSkipped': flat,
        'clipsPerHour': sent,
        'maxVadCallsPerHour': frames,
      }),
    );
  }
}
