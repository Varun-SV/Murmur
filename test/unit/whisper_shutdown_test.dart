import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:murmur/core/result.dart';
import 'package:murmur/core/stt/whisper_service.dart';

void main() {
  test('partial UTF-8 tokens preserve readable Hindi and Malayalam text', () {
    for (final phrase in ['हिन्दी में बात करें।', 'മലയാളം സംസാരിക്കാം.']) {
      expect(decodeWhisperText(utf8.encode(phrase)), phrase);
      final truncated = [...utf8.encode(phrase), 0xe0, 0xb4];
      expect(decodeWhisperText(truncated), startsWith(phrase));
    }
  });

  test(
    'Stop closes pending reply ports even when their listeners remove themselves',
    () async {
      // Exercise the real ReceivePort callbacks without the native speech model.
      final inbox = ReceivePort();
      addTearDown(inbox.close);
      final service = WhisperService.withWorker(inbox.sendPort);
      final requests = [
        service.detectAndTranscribe(Int16List(3200)),
        service.detectAndTranscribe(Int16List(3200)),
      ];
      final stopped = inbox.firstWhere((message) => message == null);
      await service.dispose();
      await stopped.timeout(const Duration(seconds: 1));
      for (final request in requests) {
        expect(await request, isA<Err<TranscriptResult?>>());
      }
      await service.dispose();
    },
  );
}
