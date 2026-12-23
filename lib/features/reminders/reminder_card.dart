import 'package:flutter/material.dart';

import 'package:murmur/data/models/reminder.dart';

String statusLabel(ReminderStatus status) => switch (status) {
  ReminderStatus.pending => 'Pending',
  ReminderStatus.snoozed => 'Snoozed',
  ReminderStatus.confirmed => 'Confirmed',
  ReminderStatus.dismissed => 'Dismissed',
};

class ReminderCard extends StatelessWidget {
  const ReminderCard({
    super.key,
    required this.reminder,
    required this.onAction,
  });

  final Reminder reminder;
  final ValueChanged<ReminderStatus> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active =
        reminder.status == ReminderStatus.pending ||
        reminder.status == ReminderStatus.snoozed;
    final when = reminder.scheduledAt;
    return Card.outlined(
      margin: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                statusLabel(reminder.status),
                if (reminder.speakerId != 'unknown')
                  reminder.speakerId.replaceFirst('spk_', 'Speaker '),
                reminder.language.toUpperCase(),
              ].join(' · '),
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 5),
            Text(reminder.task, style: theme.textTheme.titleMedium),
            if (when != null) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(Icons.schedule_rounded, size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _format(context, when),
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            ],
            if (active) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  TextButton(
                    onPressed: () => onAction(ReminderStatus.dismissed),
                    child: const Text('Dismiss'),
                  ),
                  TextButton(
                    onPressed: () => onAction(ReminderStatus.snoozed),
                    child: const Text('Snooze 15m'),
                  ),
                  FilledButton.tonal(
                    onPressed: () => onAction(ReminderStatus.confirmed),
                    child: const Text('Confirm'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _format(BuildContext context, DateTime time) {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final date =
        DateUtils.isSameDay(now, time)
            ? 'Today'
            : DateUtils.isSameDay(tomorrow, time)
            ? 'Tomorrow'
            : MaterialLocalizations.of(context).formatMediumDate(time);
    return '$date at ${TimeOfDay.fromDateTime(time).format(context)}';
  }
}
