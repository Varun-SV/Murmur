import 'package:flutter_test/flutter_test.dart';
import 'package:murmur/features/settings/battery_screen.dart';

void main() {
  BatterySession reading({
    int end = 40,
    int hours = 12,
    bool powered = false,
  }) => BatterySession.fromMap({
    'active': false,
    'model': 'IndicConformer',
    'elapsed': Duration(hours: hours).inMilliseconds,
    'start': 85,
    'end': end,
    'powered': powered,
  });
  test('12-hour drop compares against user-entered baseline', () {
    final day = reading();
    expect(day.drop, 45);
    expect(day.hourly, 3.75);
    expect(day.compare('30'), contains('within'));
    expect(day.compare('29'), contains('above'));
    expect(day.compare('46'), contains('Repeat'));
    expect(day.compare('-1'), contains('0 to 100'));
    expect(day.compare('101'), contains('0 to 100'));
    expect(day.compare(''), contains('listening off'));
    expect(reading(hours: 6, end: 65).compare('30'), contains('10.0 extra'));
  });
  test(
    'charging, increasing, missing or short readings cannot claim a saving',
    () {
      for (final s in [
        reading(powered: true),
        reading(end: 86),
        reading(end: -1),
        reading(hours: 0),
      ]) {
        expect(s.hourly, isNull);
        expect(s.compare('0'), isNot(contains('within')));
      }
    },
  );
}
