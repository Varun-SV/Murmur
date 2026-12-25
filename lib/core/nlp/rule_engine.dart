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
  Iterable<String> sentences(String text, {bool keepQuestions = false}) sync* {
    // Whisper writes 7.30am in all three scripts. Protect that separator
    // before splitting on full stops, without turning prices into clocks.
    final normalized = text
        .replaceAll('’', "'")
        .replaceAllMapped(
          RegExp(
            r'([0-9०-९൦-൯]{1,2})\.([0-9०-९൦-൯]{2})(?=\s*(?:[ap]\.?\s*m\b|बजे|മണി|baje\b|manikku\b))',
            caseSensitive: false,
          ),
          (m) => '${m[1]}:${m[2]}',
        )
        .replaceAllMapped(
          RegExp(r'\b(at|by) (\d{1,2})\.(\d{2})\b', caseSensitive: false),
          (m) => '${m[1]} ${m[2]}:${m[3]}',
        )
        .replaceAllMapped(
          RegExp(r'\b([ap])\.\s*m\.', caseSensitive: false),
          (m) => '${m[1]}m',
        );
    for (final span in RegExp(
      r'([^!?.。！？।\n]+)([?？]?)',
    ).allMatches(normalized)) {
      if (!keepQuestions && span[2]!.isNotEmpty) continue;
      final sentence = span[0]!.trim();
      if (sentence.isNotEmpty) yield sentence;
    }
  }

  Iterable<RuleMatch> matches(String text, String language) sync* {
    for (final sentence in sentences(text)) {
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

    final bilingual = language == 'hi-en' || language == 'ml-en';
    if (bilingual) {
      language = language.split('-').first;
    }
    text = text.trim().replaceFirst(RegExp(r'[!?.。！？।]+$'), '');
    if (text.isEmpty || isNegative(text) || isReported(text)) return null;
    final indian = RegExp('[ऀ-ॿഀ-ൿ]').hasMatch(text);
    final spoken = TimeParser.findIn(text);
    final action =
        (spoken == null ? text : text.replaceFirst(spoken, ' '))
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
    final promise = commitment(action, spoken);
    if (promise != null) return promise;
    if (spoken != null &&
        RegExp(r'^remind me to .+', caseSensitive: false).hasMatch(action)) {
      return RuleMatch(
        task: action.substring('remind me to '.length),
        timeStr: spoken,
        matchedPattern: 'remind me',
      );
    }
    if (RegExp(
          r"^(?:(?:please )?(?:set |create )?(?:an? )?alarm(?: for)?(?: |$)|wake me (?:up|at)\b)",
          caseSensitive: false,
        ).hasMatch(action) ||
        RegExp(
          r'(?:अलार्म|अलारम|അലാറം|അലാം|alarm)\s*(?:लगा|सेट|വെ|വയ്|സെറ്റ്|set karo|lagao)',
          caseSensitive: false,
        ).hasMatch(action)) {
      final title =
          action
              .replaceFirst(
                RegExp(
                  r'^(?:please )?(?:set |create )?(?:an? )?alarm(?: for)?(?: to)?\s*',
                  caseSensitive: false,
                ),
                '',
              )
              .trim();
      return RuleMatch(
        task: title.isEmpty ? 'Alarm' : title,
        timeStr: spoken,
        matchedPattern: 'alarm',
      );
    }
    if (spoken != null &&
        RegExp(
          r"^(?:(?:i|we) (?:have|have got|have a|have an)|my|our|there(?:'s| is)) .*(?:meeting|appointment|interview|flight|conference|class|call)\b",
          caseSensitive: false,
        ).hasMatch(action)) {
      return RuleMatch(
        task: action.replaceFirst(
          RegExp(r'\s+(?:is|starts|at)$', caseSensitive: false),
          '',
        ),
        timeStr: spoken,
        matchedPattern: 'event',
      );
    }
    // Future plans and suggestions ("we'll go", "let's meet") can be
    // commitments, but the speaker may still be deciding. Keep them local.
    if (spoken != null &&
        RegExp(
          r'(?:चलेंगे|जाएंगे|जाएँगे|मिलेंगे|करेंगे|करू[ँं]ग[ाी]|लेंगे|भेजेंगे|जाऊ[ँं]ग[ाी]|पहुंचेंगे|പോവാം|പോകാം|വിളിക്കാം|കാണാം|ചെയ്യാം|വാങ്ങാം|എടുക്കാം|കഴിക്കാം|കൊടുക്കാം|വരാം|അയക്കാം|\b(?:chalenge|jayenge|milenge|karenge|pokam|pokaam|povaam|vilikkam|kaanaam|cheyyam))$',
          caseSensitive: false,
        ).hasMatch(action)) {
      return RuleMatch(
        task: action,
        timeStr: spoken,
        matchedPattern: 'proposal',
      );
    }
    if (indian || language == 'hi' || language == 'ml') {
      final intent = RegExp(
        r'(?:याद (?:दिला|रख)|(?:करना|करनी|करने|जाना|खाना|पीना|भेजना|लेना|देना|मिलना|बुलाना|लगाना|उठना|जमा करना|पहुंचना|लाना|बनाना|देखना|पड़ना)\s+(?:है|हैं|होगा)|ഓർ(?:മ്മ|മ)ിപ്പി|ഓർക്കണം|(?:വിളിക്ക|ചെയ്യ|കഴിക്ക|പോക|വാങ്ങ|അയക്ക|എടുക്ക|ഉണര|കാണ|കൊടുക്ക|വര|കുടിക്ക|തര|എഴുന്നേൽക്ക)ണം|വേണം|yaad dila|(?:karna|jana|lena) hai|vilikkanam|cheyyanam)',
        caseSensitive: false,
      );
      if (intent.hasMatch(action) ||
          (spoken != null &&
              RegExp(
                'मीटिंग|अपॉइंटमेंट|മീറ്റിംഗ്|മീറ്റിങ്|അപ്പോയിന്റ്മെന്റ്',
              ).hasMatch(action))) {
        final task =
            action
                .replaceFirst(RegExp(r'^(?:मुझे|എനിക്ക്)\s+'), '')
                .replaceFirst(
                  RegExp(
                    r'\s+(?:याद दिलाना|याद दिलाओ|ഓർമ്മിപ്പിക്കണം|ഓർമിപ്പിക്കണം)$',
                  ),
                  '',
                )
                .trim();
        if (task.isNotEmpty) {
          return RuleMatch(
            task: task,
            timeStr: spoken,
            matchedPattern: 'indic',
          );
        }
      }
    }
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

      if (spoken != null &&
          (timeStr == null || TimeParser.parse(timeStr) == null)) {
        timeStr = spoken;
        task =
            task
                .replaceFirst(spoken, ' ')
                .replaceAll(RegExp(r'\s+'), ' ')
                .trim();
      }
      if (task.isEmpty) continue;
      return RuleMatch(
        task: task,
        timeStr: timeStr,
        matchedPattern: entry.regex.pattern,
      );
    }
    // Keep a damaged first-person deadline available to edit. A clock
    // word alone cannot establish a usable action or justify an alert.
    if (bilingual &&
        RegExp(
          r'^(?:मैं|main|mein|ഞാൻ|njan|njaan) ',
          caseSensitive: false,
        ).hasMatch(text) &&
        RegExp(
          r'बजे|മണിക്ക്|മനിക്ക്|\b(?:baje|manikku|[ap]m)\b',
          caseSensitive: false,
        ).hasMatch(text) &&
        !RegExp(
          r'\b(?:tha|thi|yesterday|already|kiya)\b|किया था|ഇന്നലെ|ആയിരുന്നു|ചെയ്തു',
          caseSensitive: false,
        ).hasMatch(text)) {
      return RuleMatch(task: text, matchedPattern: 'proposal');
    }
    return null;
  }

  static bool isReported(String text) => RegExp(
    r"^(?:(?:yeah|yes|okay|ok|well|so)[, ]+)*(?:(?:he|she|they|you)(?:'ll|\s+(?:will|should|need|must|have|said|told|promised))\b|.{1,40}\s+(?:said|told me|says|asked me)\b|(?:he|she|they|you|वह|वो|അവൻ|അവൾ|അവർ)\s+)",
    caseSensitive: false,
  ).hasMatch(text.trim());

  // Commitments are anchored to the speaker. Avoid treating every future
  // tense prediction, such as "it will rain", as a personal plan.
  static RuleMatch? commitment(String action, String? time) {
    final first = RegExp(
      r"^(?:(?:yeah|yep|sure|ok(?:ay)?|yes|well|so|alright|haan|हाँ|ശരി)[,\s]+)*(?:(?:if |maybe |perhaps |probably ).{0,70}?[ ,]+)?(?:i(?:'ll| will| am going to|'m going to)|we(?:'ll| will| are going to|'re going to)|let's|let us)\s+(?:go ahead and\s+)?(.+)$",
      caseSensitive: false,
    ).firstMatch(action);
    if (first != null) {
      final task = first[1]!.replaceFirst(RegExp(r'[, ]+$'), '').trim();
      if (task.isEmpty ||
          RegExp(
            r"^(?:be|probably be|see if|think|let you know if|try to be)\b",
            caseSensitive: false,
          ).hasMatch(task)) {
        return null;
      }
      final wake = RegExp(r'^wake up\b', caseSensitive: false).hasMatch(task);
      return RuleMatch(
        task: task,
        timeStr: time,
        matchedPattern: wake ? 'alarm' : 'promise',
      );
    }
    action = action.replaceFirst(
      RegExp(
        r'^(?:haan|han|हाँ|हां|जी|ശരി|okay|yeah)[, ]+',
        caseSensitive: false,
      ),
      '',
    );
    if (RegExp(
          r'^(?:मैं|हम|main|mein|hum|ഞാൻ|ഞാന്‍|njan|njaan|ഞങ്ങൾ|നമുക്ക്)\s+',
          caseSensitive: false,
        ).hasMatch(action) &&
        RegExp(
          r"(?:दू[ँं]गा|दू[ँं]गी|देंगे|भेजू[ँं]गा|भेजू[ँं]गी|करू[ँं]ग[ाी]|लू[ँं]ग[ाी]|करेंगे|भेजेंगे|जाऊ[ँं]ग[ाी]|dunga|doonga|dungi|karunga|karoonga|karungi|denge|bhejunga|karenge|chey+y?a+m|ayakka+m|vilikka+m|poka+m|വാങ്ങാം|വിളിക്കാം|അയക്കാം|എടുക്കാം|ചെയ്യാം|പോകാം|പോവാം|കാണാം|വരാം|തരാം|അയക്കും|ചെയ്യും|വിളിക്കും)$",
          caseSensitive: false,
        ).hasMatch(action)) {
      return RuleMatch(task: action, timeStr: time, matchedPattern: 'promise');
    }
    return null;
  }

  static bool isNegative(String text) =>
      RegExp(
        r"\b(?:don't|do not|never|cancel|delete|no need to|yesterday|already did)\b(?! (?:let me )?forget)|नहीं|मत (?:लगाना|करना|याद)|വേണ്ട|ക്കേണ്ട|അരുത്|റദ്ദാക്ക",
        caseSensitive: false,
      ).hasMatch(text) ||
      RegExp(
        r"\b(?:won't|wouldn't|will not|can't|cannot|couldn't|don't|already sent|already finished|nahi|nahin|mat karna)\b(?! (?:let me )?forget)|ചെയ്യില്ല|അയക്കില്ല|വിളിക്കില്ല",
        caseSensitive: false,
      ).hasMatch(text);
}
