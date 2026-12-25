import 'package:murmur/core/nlp/rule_engine.dart';
import 'package:murmur/core/nlp/time_parser.dart';

/// Bounded, session-only links between requests, promises and later corrections.
/// Keep only a short action and its object, never a copy of the conversation.
class Conversation {
  static const lifetime = Duration(minutes: 2);
  final _requests = <({String verb, String object, DateTime at})>[];
  final _last = <String, ({int id, DateTime at})>{};
  String? _part;
  String? _day;
  DateTime? _partAt;
  int _turns = 0;

  void reset() {
    _requests.clear();
    _last.clear();
    _part = null;
    _day = null;
    _partAt = null;
    _turns = 0;
  }

  void expire(DateTime now) {
    _requests.removeWhere((r) => now.difference(r.at) >= lifetime);
    _last.removeWhere((_, r) => now.difference(r.at) >= lifetime);
    if (_partAt != null &&
        now.difference(_partAt!) >= const Duration(seconds: 35)) {
      _part = null;
      _day = null;
      _partAt = null;
    }
  }

  static final _request = RegExp(
    r"^(?:(?:hey|please)[, ]+)?(?:can|could|would|will) you (?:please )?(send|email|forward|share|buy|get|order|book|call|finish|submit|bring|pick up|pay|check|review|collect|print|upload)(?: me| us)? (.{2,120})$",
    caseSensitive: false,
  );
  static final _reference = RegExp(
    r"^(send|email|forward|share|buy|get|order|book|call|finish|submit|bring|pick up|pay|check|review|collect|print|upload|do)(?: you| me| us)? (it|that|this|the same thing)$",
    caseSensitive: false,
  );
  static final _vague = RegExp(
    r"\b(?:it|that|this|the same thing|something|somebody|then|this time)\b|(?:इसे|वो|उसे|അത്|ഇത്)(?:\s|$)",
    caseSensitive: false,
  );

  // A request can be made by another speaker. It is context only, never a
  // commitment by the person asking the question.
  bool observe(String sentence, DateTime now, double confidence) {
    expire(now);
    if (++_turns > 4) _requests.clear();
    // A different speaker may suggest a day or daypart, but only the
    // original speaker can confirm a specific new time.
    if (_last.isNotEmpty && confidence >= .55) {
      final hint = RegExp(
        r'^(?:actually|ok(?:ay)?|instead|no)[, ]+(?:(tomorrow|today) )?(morning|evening|afternoon)(?: is fine| works| then)?$',
        caseSensitive: false,
      ).firstMatch(sentence);
      if (hint != null) {
        _day = hint[1];
        _part = hint[2];
        _partAt = now;
        return true;
      }
    }
    final words = sentence.replaceFirst(RegExp(r'[?？]$'), '').trim();
    final request = _request.firstMatch(words);
    if (request != null) {
      _part = null;
      _day = null;
      final object = request[2]!;
      final time = TimeParser.findIn(object);
      final subject =
          (time == null ? object : object.replaceFirst(time, '')).trim();
      if (confidence >= .55 &&
          subject.length >= 2 &&
          !_vague.hasMatch(subject) &&
          !RuleEngine.isNegative(subject) &&
          !RegExp(
            r'\b(?:or|and|if|unless)\b',
            caseSensitive: false,
          ).hasMatch(subject)) {
        _requests.add((
          verb: request[1]!.toLowerCase(),
          object: subject,
          at: now,
        ));
        if (_requests.length > 3) _requests.removeAt(0);
        _turns = 0;
      } else {
        _requests.clear();
      }
      return true;
    }
    if (sentence.endsWith('?') || sentence.endsWith('？')) {
      _requests.clear();
      return true;
    }
    return false;
  }

  // Some replies omit the object entirely, e.g. "main bhej doonga".
  // Only resolve a short reply with no competing object of its own.
  static final _shortReply = RegExp(
    r'^(?:main|mein|मैं|ഞാൻ|njan|njaan) (?:(?:yeh|woh|ise|इसे|वो|അത്|ഇത്|athu) )?(?:(send|bhej|भेज|അയക്കാം|ayakka+m)(?: |$))?(?:(?:kar |कर )?(?:doonga|dunga|dungi|दू[ंँ]ग[ाी])|karunga|करू[ंँ]ग[ाी]|chey+a+m|ചെയ്യാം)?$',
    caseSensitive: false,
  );

  (RuleMatch, bool) resolve(RuleMatch match) {
    if (match.matchedPattern != 'promise') return (match, false);
    final ref = _reference.firstMatch(match.task);
    final short = _shortReply.firstMatch(match.task);
    if ((ref != null || short != null) && _requests.length == 1) {
      final request = _requests.single;
      final verb =
          ref?[1]?.toLowerCase() ?? (short?[1] == null ? 'do' : 'send');
      const sending = {'send', 'forward', 'email', 'share'};
      if (verb == 'do' ||
          verb == request.verb ||
          (sending.contains(verb) && sending.contains(request.verb))) {
        final resolvedVerb =
            verb == 'do' || short != null ? request.verb : verb;
        _requests.clear();
        return (
          RuleMatch(
            task: '$resolvedVerb ${request.object}',
            timeStr: match.timeStr,
            matchedPattern: 'promise',
          ),
          false,
        );
      }
    }
    _requests.clear();
    return (
      match,
      short != null || _vague.hasMatch(match.task) || match.task.length < 3,
    );
  }

  void saved(String speaker, int id, DateTime at) {
    _last[speaker] = (id: id, at: at);
    if (_last.length > 12) _last.remove(_last.keys.first);
    _part = null;
    _day = null;
  }

  int? recent(String speaker, DateTime now) {
    expire(now);
    return _last[speaker]?.id;
  }

  void forget(String speaker) => _last.remove(speaker);

  static bool cancellation(String s) => RegExp(
    r"^(?:actually[, ]+)?(?:cancel (?:that|the last|my last)(?: alarm| reminder)?|forget that reminder|वो रिमाइंडर कैंसल करो|ആ റിമൈൻഡർ ഒഴിവാക്കൂ)$",
    caseSensitive: false,
  ).hasMatch(s);

  // Only a time-only follow-up may change the last open reminder. A second
  // task, or an unrelated occurrence of "actually", starts a fresh turn.
  String? correction(String s) {
    final prefix = RegExp(
      r"^(?:actually|ok(?:ay)?|no|instead|make (?:it|that)|change (?:it|that) to|नहीं|ठीक है|ശരി|പകരം)[, ]+",
      caseSensitive: false,
    );
    if (!prefix.hasMatch(s)) return null;
    final words =
        s
            .replaceFirst(prefix, '')
            .replaceFirst(
              RegExp(
                r'^(?:make (?:it|that)|change it to) ',
                caseSensitive: false,
              ),
              '',
            )
            .replaceFirst(
              RegExp(
                r'\s+(?:then|instead|is fine|works|please)$',
                caseSensitive: false,
              ),
              '',
            )
            .trim();
    if (_part != null &&
        RegExp(
          r'^(?:(?:today|tomorrow) )?(?:(?:at|by) )?(?:[1-9]|1[0-2]|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)$',
          caseSensitive: false,
        ).hasMatch(words)) {
      final day =
          _day != null &&
                  !RegExp(
                    r'^(?:today|tomorrow) ',
                    caseSensitive: false,
                  ).hasMatch(words)
              ? '$_day '
              : '';
      return '$day$words $_part';
    }
    return TimeParser.findIn(words) == words ? words : null;
  }
}
