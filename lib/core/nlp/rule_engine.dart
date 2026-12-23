import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import 'package:murmur/core/result.dart';
import 'package:murmur/core/nlp/time_parser.dart';

final _log = Logger('RuleEngine');

class RuleMatch {
  const RuleMatch({
    required this.task,
    this.timeStr,
    required this.matchedPattern,
  });

  final String task;
  final String? timeStr;
  final String matchedPattern;
}

class _PatternEntry {
  const _PatternEntry({
    required this.regex,
    required this.taskGroup,
    this.timeGroup,
  });

  final RegExp regex;
  final int taskGroup;
  final int? timeGroup;
}

class RuleEngine {
  final Map<String, List<_PatternEntry>> _patterns = {};
  bool _loaded = false;

  Future<Result<void>> load(AssetBundle bundle) async {
    try {
      final json = await bundle.loadString(
        'assets/patterns/reminder_patterns.json',
      );
      return loadFromJson(json);
    } catch (e, st) {
      _log.severe('Failed to load patterns asset', e, st);
      return Err('Failed to load reminder patterns: $e', cause: e);
    }
  }

  Result<void> loadFromJson(String json) {
    _loaded = false;
    try {
      final data = jsonDecode(json) as Map<String, dynamic>;
      _patterns.clear();
      for (final entry in data.entries) {
        final lang = entry.key;
        final patternList = entry.value as List<dynamic>;
        _patterns[lang] =
            patternList.map((p) {
              final map = p as Map<String, dynamic>;
              return _PatternEntry(
                regex: RegExp(
                  map['pattern'] as String,
                  caseSensitive: false,
                  multiLine: false,
                  unicode: true,
                ),
                taskGroup: map['taskGroup'] as int,
                timeGroup: map['timeGroup'] as int?,
              );
            }).toList();
      }
      _loaded = true;
      _log.info('Loaded patterns for languages: ${_patterns.keys.join(', ')}');
      return const Ok(null);
    } catch (e, st) {
      _log.severe('Failed to parse patterns JSON', e, st);
      return Err('Failed to parse reminder patterns: $e', cause: e);
    }
  }

  /// Whisper may return several unrelated sentences in a single window.
  Iterable<RuleMatch> matches(String text, String language) sync* {
    final normalized = text
        .replaceAll('’', "'")
        .replaceAllMapped(
          RegExp(r'\b([ap])\.\s*m\.', caseSensitive: false),
          (m) => '${m[1]}m',
        );
    for (final sentence in normalized.split(RegExp(r'[!?.。！？।\n]+'))) {
      final result = match(sentence, language);
      if (result != null) yield result;
    }
  }

  static final _timeStart = RegExp(
    r'\s+(?=(?:in|at|by|on|today|tomorrow|next|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b)',
    caseSensitive: false,
  );

  RuleMatch? match(String text, String language) {
    if (!_loaded) {
      _log.warning('RuleEngine.match() called before load()');
      return null;
    }

    text = text.trim().replaceFirst(RegExp(r'[!?.。！？।]+$'), '');
    final candidates = [
      ...?_patterns[language],
      if (language != 'en') ...?_patterns['en'],
    ];

    for (final entry in candidates) {
      final m = entry.regex.firstMatch(text);
      if (m == null) continue;

      var task = m.group(entry.taskGroup)?.trim() ?? '';
      if (task.isEmpty) continue;
      if (RegExp(
        r"(?:don't|do not|never)\s+$",
        caseSensitive: false,
      ).hasMatch(text.substring(0, m.start))) {
        continue;
      }

      String? timeStr;
      final tg = entry.timeGroup;
      if (tg != null && tg <= m.groupCount) {
        timeStr = m.group(tg)?.trim();
        if (timeStr != null && timeStr.isEmpty) timeStr = null;
      }
      // Only strip a complete, recognized time. Ordinary prepositions in
      // "check in at the hotel" and "buy milk on the way home" stay in the task.
      if (tg == null && _patterns['en']?.contains(entry) == true) {
        for (final start in _timeStart.allMatches(task)) {
          final candidate = task.substring(start.end);
          if (TimeParser.parse(candidate) == null) continue;
          timeStr = candidate;
          task = task
              .substring(0, start.start)
              .trim()
              .replaceFirst(RegExp(r',$'), '');
          break;
        }
      }

      return RuleMatch(
        task: task,
        timeStr: timeStr,
        matchedPattern: entry.regex.pattern,
      );
    }
    return null;
  }
}
