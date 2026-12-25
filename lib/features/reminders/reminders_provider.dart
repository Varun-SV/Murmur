import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:murmur/core/result.dart';
import 'package:murmur/data/database/reminder_dao.dart';
import 'package:murmur/data/models/reminder.dart';
import 'package:murmur/services/notification_service.dart';
import 'package:murmur/services/scheduler_service.dart';
import 'package:murmur/services/plan_service.dart';
import 'package:murmur/features/settings/settings_provider.dart';

final reminderFilterProvider = StateProvider<ReminderStatus?>((ref) => null);
final remindersProvider =
    AsyncNotifierProvider<RemindersNotifier, List<Reminder>>(
      RemindersNotifier.new,
    );

class RemindersNotifier extends AsyncNotifier<List<Reminder>> {
  @override
  Future<List<Reminder>> build() => _load(ref.watch(reminderDaoProvider));

  Future<List<Reminder>> _load(ReminderDao dao) async {
    final result = await dao.queryAll();
    return result.fold(
      ok: (list) => list,
      err: (_) => throw StateError('Cannot read reminders.'),
    );
  }

  Future<void> refresh() async {
    state = await AsyncValue.guard(() => _load(ref.read(reminderDaoProvider)));
  }

  Future<Result<void>> add(Reminder reminder) async {
    final result = await ref.read(reminderDaoProvider).insert(reminder);
    if (result is! Ok<int>) return const Err('Could not save the reminder.');
    final id = result.value;
    if (reminder.status == ReminderStatus.review) {
      await refresh();
      return const Ok(null);
    }
    final time = reminder.scheduledAt;
    final delivery =
        time != null && time.isAfter(DateTime.now())
            ? await ref
                .read(schedulerServiceProvider)
                .scheduleReminder(
                  id,
                  reminder.task,
                  time,
                  alarm: reminder.isAlarm,
                )
            : await ref
                .read(notificationServiceProvider)
                .showImmediate(id, reminder.task);
    if (delivery.isOk && time != null) {
      final settings = await ref.read(settingsProvider.future);
      final shared = await PlanService.share(reminder, settings);
      if (shared != null) {
        await ref.read(reminderDaoProvider).recordSharing(id, shared);
      }
    }
    await refresh();
    if (!delivery.isOk) {
      return const Err(
        'Reminder saved, but its notification failed. Try snoozing it.',
      );
    }
    return const Ok(null);
  }

  Future<Result<void>> finish(int id, ReminderStatus status) async {
    final saved = await ref.read(reminderDaoProvider).updateStatus(id, status);
    if (!saved.isOk) return const Err('Could not update the reminder.');
    final cancelled = await ref.read(schedulerServiceProvider).cancel(id);
    await refresh();
    return cancelled;
  }

  Future<Result<void>> snooze(Reminder reminder, Duration by) async {
    final id = reminder.id;
    if (id == null) return const Err('Missing reminder.');
    final next = DateTime.now().add(by);
    final scheduler = ref.read(schedulerServiceProvider);
    final result = await scheduler.scheduleReminder(
      id,
      reminder.task,
      next,
      alarm: reminder.isAlarm,
    );
    if (!result.isOk) return result;
    final saved = await ref
        .read(reminderDaoProvider)
        .updateStatus(id, ReminderStatus.snoozed, snoozeUntil: next);
    if (!saved.isOk) {
      await scheduler.cancel(id);
      final original = reminder.scheduledAt;
      if (original != null && original.isAfter(DateTime.now())) {
        await scheduler.scheduleReminder(
          id,
          reminder.task,
          original,
          alarm: reminder.isAlarm,
        );
      }
      return const Err('Could not save the snooze.');
    }
    await refresh();
    // On iOS cancel(id) would cancel the newly scheduled notification too.
    if (defaultTargetPlatform != TargetPlatform.android) return const Ok(null);
    try {
      await ref.read(notificationServiceProvider).cancel(id);
    } catch (error) {
      return Err(
        'Snoozed, but the old notification could not be cleared.',
        cause: error,
      );
    }
    return const Ok(null);
  }
}
