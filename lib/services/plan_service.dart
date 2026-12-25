import 'package:flutter/services.dart';
import 'package:murmur/data/models/reminder.dart';
import 'package:murmur/features/settings/settings_provider.dart';

class PlanService {
  static const _channel = MethodChannel('com.murmur.plans');

  static Future<Map<String, bool>?> status() async {
    try {
      return await _channel.invokeMapMethod<String, bool>('status');
    } on Exception {
      return null;
    }
  }

  static Future<void> settings(bool exact) => _channel.invokeMethod<void>(
    exact ? 'exactSettings' : 'notificationSettings',
  );
  static Future<List<(int, String)>> calendars() async {
    final rows = await _channel.invokeListMethod<Map>('calendars');
    return [
      for (final row in rows ?? const <Map>[])
        (row['id'] as int, row['name'] as String),
    ];
  }

  static Future<String?> share(Reminder reminder, AppSettings settings) async {
    final time = reminder.scheduledAt;
    if (time == null ||
        !time.isAfter(DateTime.now()) ||
        reminder.status != ReminderStatus.pending) {
      return null;
    }
    if (reminder.isAlarm ? !settings.useClock : settings.calendarId == null) {
      return null;
    }
    final target = reminder.isAlarm ? 'clock' : 'event';
    try {
      final sent = await _channel.invokeMethod<bool>(target, {
        'title': reminder.task,
        'when': time.millisecondsSinceEpoch,
        if (!reminder.isAlarm) ...{
          'calendar': settings.calendarId,
          'name': settings.calendarName,
        },
      });
      if (sent == true) return target;
    } on Exception {
      // Keep the local alarm or reminder when the provider is unavailable.
    }
    return '${target}_unavailable';
  }
}
