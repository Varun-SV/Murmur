// Local benchmark only. No audio files, app state or Android permissions.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:murmur/core/stt/whisper_ffi.dart';

Future<void> main(List<String> args) => Isolate.run(() => decode(args));

Future<void> decode(List<String> args) async {
  final ffi = WhisperFfi.instance;
  final path = args.first.toNativeUtf8();
  final ctx = ffi.init(path);
  malloc.free(path);
  if (ctx == nullptr) throw StateError('Could not load model');
  final text = calloc<Uint8>(4096).cast<Utf8>();
  final tag = calloc<Uint8>(16).cast<Utf8>();
  final confidence = calloc<Float>();
  try {
    final mode = args[1].toNativeUtf8();
    final rc = ffi.setLanguage(ctx, mode, args[1] == 'mixed' ? 0 : 1);
    malloc.free(mode);
    if (rc != 0) throw StateError('Invalid mode');
    for (final pair in args.skip(2)) {
      final key = pair.split('=').first.toNativeUtf8();
      final file = pair.substring(pair.indexOf('=') + 1).toNativeUtf8();
      final result = ffi.setPack(ctx, key, file);
      malloc.free(key);
      malloc.free(file);
      if (result != 0) throw StateError('Invalid language pack');
    }
    stdout.writeln('@ready');
    // One in-memory PCM16 clip per line. Only text and timing go back.
    await for (final line in stdin
        .transform(utf8.decoder)
        .transform(const LineSplitter())) {
      final bytes = base64Decode(line);
      final samples = Int16List.sublistView(bytes);
      final pcm = malloc<Float>(samples.length);
      try {
        final input = pcm.asTypedList(samples.length);
        for (var i = 0; i < samples.length; i++) {
          input[i] = samples[i] / 32768;
        }
        final timer = Stopwatch()..start();
        final code = ffi.transcribe(
          ctx,
          pcm,
          samples.length,
          text,
          tag,
          confidence,
        );
        timer.stop();
        if (code != 0) throw StateError('Decode failed ($code)');
        final transcript =
            utf8
                .decode(
                  text.cast<Uint8>().asTypedList(text.length),
                  allowMalformed: true,
                )
                .trim();
        final data = jsonEncode({
          'text': transcript,
          'language': tag.toDartString(),
          'confidence': confidence.value,
          'ms': timer.elapsedMicroseconds / 1000,
        });
        stdout.add(utf8.encode('@$data\n'));
        await stdout.flush();
      } finally {
        malloc.free(pcm);
      }
    }
  } finally {
    calloc.free(confidence);
    calloc.free(tag);
    calloc.free(text);
    ffi.free(ctx);
  }
}
