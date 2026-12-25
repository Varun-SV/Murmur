import 'dart:typed_data';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:murmur/core/result.dart';

final notificationServiceProvider = Provider<NotificationService>(
  (ref) => NotificationService(),
);

final _log = Logger('NotificationService');

const _channelId = 'murmur_reminders';
const _channelName = 'Reminders';

class NotificationService {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  Future<Result<void>> initialize() async {
    try {
      const androidSettings = AndroidInitializationSettings('ic_notification');
      const iosSettings = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      const initSettings = InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      );
      await _plugin.initialize(initSettings);

      // Create the Android notification channel (no-op on iOS).
      const channel = AndroidNotificationChannel(
        _channelId,
        _channelName,
        importance: Importance.high,
        playSound: true,
      );
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(channel);

      _log.info('NotificationService initialized');
      return const Ok(null);
    } catch (e, st) {
      _log.severe('NotificationService init failed', e, st);
      return Err('NotificationService init failed: $e', cause: e);
    }
  }

  Future<Result<void>> showImmediate(int id, String task) async {
    try {
      const androidDetails = AndroidNotificationDetails(
        _channelId,
        _channelName,
        importance: Importance.high,
        priority: Priority.high,
      );
      const iosDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      );
      const details = NotificationDetails(
        android: androidDetails,
        iOS: iosDetails,
      );
      await _plugin.show(id, 'Reminder', task, details);
      _log.info('Showed notification #$id');
      return const Ok(null);
    } catch (e, st) {
      _log.severe('showImmediate failed', e, st);
      return Err('Failed to show notification: $e', cause: e);
    }
  }

  Future<void> cancel(int id) => _plugin.cancel(id);

  Future<Result<void>> ring(int id, String task) async {
    try {
      final android = AndroidNotificationDetails(
        'murmur_alarms',
        'Alarms',
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.alarm,
        audioAttributesUsage: AudioAttributesUsage.alarm,
        sound: const UriAndroidNotificationSound(
          'content://settings/system/alarm_alert',
        ),
        additionalFlags: Int32List.fromList([
          4,
        ]), // FLAG_INSISTENT until dismissed or timed out.
        timeoutAfter: 60000,
        autoCancel: true,
      );
      await _plugin.show(
        id,
        'Murmur alarm',
        task,
        NotificationDetails(android: android),
      );
      return const Ok(null);
    } catch (error) {
      return showImmediate(id, task);
    }
  }
}
