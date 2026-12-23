/// English times are interpreted in local calendar time. A bare "tomorrow"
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
    final s = timeStr
        .trim()
        .toLowerCase()
        .replaceAll('.', '')
        .replaceAll(RegExp(r'\s+'), ' ');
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
