import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:timezone/timezone.dart' as tz;

import 'package:murmur/core/result.dart';
import 'package:murmur/data/database/reminder_dao.dart';
import 'package:murmur/data/models/reminder.dart';
import 'package:murmur/services/notification_service.dart';

final schedulerServiceProvider = Provider((ref) => SchedulerService());
final _log = Logger('SchedulerService');

// Look up the current row, not a duplicate of the task stored in preferences.
// This also ignores stale callbacks after dismissal or rescheduling.
@pragma('vm:entry-point')
Future<void> _alarmCallback(int id) async {
  final dao = ReminderDao();
  final result = await dao.find(id);
  if (result is! Ok<Reminder?>) {
    _log.warning('Unable to read reminder #$id');
    return;
  }
  final reminder = result.value;
  if (reminder == null ||
      reminder.status == ReminderStatus.review ||
      reminder.status == ReminderStatus.dismissed ||
      reminder.status == ReminderStatus.confirmed ||
      (reminder.scheduledAt?.isAfter(DateTime.now()) ?? false)) {
    return;
  }
  final notifications = NotificationService();
  if (!(await notifications.initialize()).isOk) return;
  final ring =
      reminder.isAlarm &&
      (reminder.sharedWith != 'clock' ||
          reminder.status == ReminderStatus.snoozed);
  final shown =
      ring
          ? await notifications.ring(id, reminder.task)
          : await notifications.showImmediate(id, reminder.task);
  if (shown.isOk && reminder.status == ReminderStatus.snoozed) {
    await dao.updateStatus(id, ReminderStatus.pending);
  }
}

class SchedulerService {
  final _plugin = FlutterLocalNotificationsPlugin();

  Future<Result<void>> scheduleReminder(
    int id,
    String task,
    DateTime when, {
    bool alarm = false,
  }) async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        final android =
            _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >();
        final exact = await android?.canScheduleExactNotifications() ?? false;
        final scheduled = await AndroidAlarmManager.oneShotAt(
          when,
          id,
          _alarmCallback,
          alarmClock: alarm && exact,
          exact: exact,
          allowWhileIdle: true,
          wakeup: true,
          rescheduleOnReboot: true,
        );
        if (!scheduled) {
          return const Err('Android could not schedule the alarm.');
        }
      } else {
        await _plugin.zonedSchedule(
          id,
          'Reminder',
          task,
          tz.TZDateTime.from(when, tz.local),
          const NotificationDetails(iOS: DarwinNotificationDetails()),
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
        );
      }
      return const Ok(null);
    } catch (error) {
      return Err('Could not schedule the notification.', cause: error);
    }
  }

  Future<Result<void>> cancel(int id) async {
    try {
      await _plugin.cancel(id);
      if (defaultTargetPlatform == TargetPlatform.android) {
        await AndroidAlarmManager.cancel(id);
      }
      return const Ok(null);
    } catch (error) {
      return Err('Could not cancel the notification.', cause: error);
    }
  }
}
