import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import 'package:murmur/core/nlp/rule_engine.dart';
import 'package:murmur/core/nlp/time_parser.dart';
import 'package:murmur/core/result.dart';

final _log = Logger('LlmExtractor');

class LlmExtractionResult {
  const LlmExtractionResult({required this.task, this.timeStr});

  final String task;
  final String? timeStr;
}

/// Android's MediaPipe worker owns the lazy model and its 60-second idle timer.
class LlmExtractor {
  LlmExtractor({required this.modelPath});

  static const _channel = MethodChannel('com.murmur.models');
  final String modelPath;

  Future<Result<LlmExtractionResult?>> recover(
    String transcript, {
    String? previous,
  }) async {
    if (transcript.length > 200 || RuleEngine.isNegative(transcript)) {
      return const Ok(null);
    }
    // A small model can rewrite a task or invent dates when asked for JSON.
    // Only accept a yes/no classification. The user's words supply all fields.
    final speech = jsonEncode(transcript);
    final context =
        previous == null || previous.length > 200
            ? ''
            : 'Background only: ${jsonEncode(previous)}\n';
    try {
      final raw = await _channel
          .invokeMethod<String>('refine', {
            'path': modelPath,
            'prompt':
                '''${context}Does the speaker intend to do something in the future? Answer YES or NO. Say NO to observations, questions, hypotheticals and completed actions.
"I should buy some milk after work" -> YES
"The grass is green" -> NO
"I went to the store" -> NO
"We are having dinner with family tomorrow" -> YES
$speech ->''',
          })
          .timeout(const Duration(seconds: 60));
      if (raw == null) return const Err('Empty Gemma response');
      if (!RegExp(r'^yes[.!]?$', caseSensitive: false).hasMatch(raw.trim())) {
        return const Ok(null);
      }
      final time = TimeParser.findIn(transcript);
      final task =
          time == null
              ? transcript
              : transcript
                  .replaceFirst(time, ' ')
                  .replaceAll(RegExp(r'\s+'), ' ')
                  .trim();
      if (task.length < 3) return const Ok(null);
      return Ok(LlmExtractionResult(task: task, timeStr: time));
    } catch (error) {
      // Exception text may include the user's transcript. Never send it to logs.
      return Err('Gemma unavailable. Using reminder rules.', cause: error);
    }
  }

  Future<void> dispose() async {
    try {
      await _channel.invokeMethod<void>('unload');
    } catch (error) {
      _log.warning('Could not unload Gemma (${error.runtimeType})');
    }
  }
}
