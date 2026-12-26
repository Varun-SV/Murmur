import 'package:murmur/core/nlp/spoken_time.dart';

/// Times are interpreted in local calendar time. A bare "tomorrow"
/// means 09:00 the following morning. Relative durations use elapsed time.
class TimeParser {
  TimeParser._();

  static const _days = [
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
  ];
  static const _numbers = {
    'a': 1,
    'an': 1,
    'one': 1,
    'two': 2,
    'three': 3,
    'four': 4,
    'five': 5,
    'six': 6,
    'seven': 7,
    'eight': 8,
    'nine': 9,
    'ten': 10,
    'eleven': 11,
    'twelve': 12,
    'fifteen': 15,
    'twenty': 20,
    'thirty': 30,
    'forty-five': 45,
  };

  static final _weekday = RegExp(
    '^(?:(next|on) )?(${_days.join('|')})(?: (?:at |by )?(.+))?\$',
  );
  static final _relative = RegExp(
    r'^in ([a-z-]+|\d{1,6}) (minutes?|mins?|hours?|hrs?|days?)$',
  );
  static final _date = RegExp(r'^(today|tomorrow)(?: (?:at |by )?(.+))?$');
  static final _clock = RegExp(r'^([a-z]+|\d{1,2})(?::(\d{2}))? *(am|pm)?$');

  static DateTime? parse(String timeStr, {DateTime? now}) {
    final base = now ?? DateTime.now();
    final s = SpokenTime.normalize(timeStr);
    DateTime day(int delta, int h, int m) =>
        base.isUtc
            ? DateTime.utc(base.year, base.month, base.day + delta, h, m)
            : DateTime(base.year, base.month, base.day + delta, h, m);

    final relative = _relative.firstMatch(s);
    if (relative != null) {
      final amount = relative.group(1) ?? '';
      final n = int.tryParse(amount) ?? _numbers[amount];
      if (n == null || n <= 0) return null;
      final unit = relative.group(2) ?? '';
      if (unit.startsWith('m')) return base.add(Duration(minutes: n));
      if (unit.startsWith('h')) return base.add(Duration(hours: n));
      return day(n, base.hour, base.minute);
    }
    final date = _date.firstMatch(s);
    if (date != null) {
      final tomorrow = date.group(1) == 'tomorrow';
      if (!tomorrow && date.group(2) == null) return null;
      final t = _time(date.group(2) ?? '9am');
      return t == null ? null : day(tomorrow ? 1 : 0, t.$1, t.$2);
    }

    final weekday = _weekday.firstMatch(s);
    if (weekday != null) {
      final t = _time(weekday.group(3) ?? '00:00');
      if (t == null) return null;
      var delta =
          (_days.indexOf(weekday.group(2) ?? '') + 1 - base.weekday) % 7;
      if (delta == 0 &&
          (weekday.group(1) == 'next' || !day(0, t.$1, t.$2).isAfter(base))) {
        delta = 7;
      }
      return day(delta, t.$1, t.$2);
    }

    final clock = _time(s.replaceFirst(RegExp(r'^(at|by) '), ''));
    if (clock == null) return null;
    final today = day(0, clock.$1, clock.$2);
    return today.isAfter(base) ? today : day(1, clock.$1, clock.$2);
  }

  // Prefer the longest complete expression. Don't interpret bare numbers
  // (phone numbers, prices or quantities) in a task as times.
  static String? findIn(String text) {
    final words = RegExp(r'\S+').allMatches(text).toList();
    for (var i = 0; i < words.length; i++) {
      for (var j = (i + 7).clamp(0, words.length); j > i; j--) {
        final raw = text
            .substring(words[i].start, words[j - 1].end)
            .replaceFirst(RegExp(r'[,،]+$'), '');
        if (!RegExp(
          r'(?:\b(?:tomorrow|today|in|at|by|next|on|noon|midnight|morning|evening|afternoon|night|kal|aaj|baje|subah|shaam|manikku|naale|nale|baad|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b|[ap]m\b|[0-9]:[0-9]|[ऀ-ॿഀ-ൿ])',
          caseSensitive: false,
        ).hasMatch(raw)) {
          continue;
        }
        final normalized = SpokenTime.normalize(raw);
        if (RegExp(r'^\d+$').hasMatch(normalized) &&
            !RegExp(r'बजे|മണി|baje|manikku').hasMatch(raw)) {
          continue;
        }
        if (parse(raw) == null) continue;
        if (j < words.length &&
            RegExp(
              r'^(?:at|by|am|pm|सुबह|शाम|രാവിലെ|വൈകിട്ട്)$',
              caseSensitive: false,
            ).hasMatch(words[j][0]!)) {
          continue;
        }
        return raw;
      }
    }
    return null;
  }

  static final _malayalamFragment = RegExp(
    r'മണി(?:ക്കു|ക്ക്|യ്ക്ക്)|മണക്ക്|മനിക്ക്|(?:പി?|എ)\s*എം|(?:^|\s)എം(?:\s|$)|(?:പി|എ)\s*അം|വൈകീട്ട്|വൈകിട്ട്|വൈകുന്നേരം|ഉച്ചയ്ക്ക്|രാത്രി|രാവിലെ',
  );

  // If a clock was garbled, a matching date alone must not supply 9 AM.
  static bool incompleteClock(String? time, String task) =>
      time != null &&
      SpokenTime.normalize(time) == 'tomorrow' &&
      _malayalamFragment.hasMatch(task);

  /// Parsing a date can supply display defaults. A spoken alarm needs an
  /// explicit hour, and an ambiguous or conflicting time needs confirmation.
  static bool needsReview(
    String sentence,
    String? time, {
    required bool alarm,
  }) {
    final remainder =
        time == null ? sentence : sentence.replaceFirst(time, ' ');
    // Do not turn "if I have time", a broken AM/PM or a second clock
    // into an automatic alarm using the bare date's default time.
    if (remainder.contains('െങ്കിൽ') ||
        _malayalamFragment.hasMatch(remainder)) {
      return true;
    }
    // An unparsed clock clue can be a misheard time. Do not immediately
    // notify or silently choose the first of two alternative deadlines.
    if (RegExp(
      r"\b(?:unless|provided that|or (?:at |by )?(?:\d+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)|baje|manikku|agar|shayad)\b|बजे|മണിക്ക്|മനിക്ക്|മണിയ്ക്ക്|എങ്കിൽ",
      caseSensitive: false,
    ).hasMatch(remainder)) {
      return true;
    }
    if (RegExp(
      r'\b(?:maybe|perhaps|might|if|possibly|probably|sometime|later|around|morning|afternoon|evening|night|tonight|next week|every|daily|weekly)\b|शायद|अगर|सुबह|शाम|रोज़?|ചിലപ്പോൾ|വൈകിട്ട്|രാവിലെ|ദിവസവും',
      caseSensitive: false,
    ).hasMatch(remainder)) {
      return true;
    }
    if (time == null) return alarm;
    if (findIn(remainder) != null) return true;
    final s = SpokenTime.normalize(time);
    if (_relative.hasMatch(s) ||
        RegExp(r'(?:am|pm|noon|midnight)$').hasMatch(s)) {
      return false;
    }
    final hour = s.split(' ').last;
    if (hour.contains(':')) return false;
    final n = int.tryParse(hour) ?? _numbers[hour];
    if (n != null) return n >= 1 && n <= 12;
    return alarm || s != 'tomorrow';
  }

  static (int, int)? _time(String s) {
    if (s == 'noon') return (12, 0);
    if (s == 'midnight') return (0, 0);
    final clock = _clock.firstMatch(s);
    if (clock == null) return null;
    final raw = clock.group(1) ?? '';
    final hour = int.tryParse(raw) ?? _numbers[raw];
    final minute = int.tryParse(clock.group(2) ?? '0') ?? 0;
    final meridiem = clock.group(3);
    if (hour == null || hour > 23 || minute > 59 || raw == 'a' || raw == 'an') {
      return null;
    }
    if (meridiem == null) return (hour, minute);
    if (hour < 1 || hour > 12) return null;
    return (hour % 12 + (meridiem == 'pm' ? 12 : 0), minute);
  }
}
