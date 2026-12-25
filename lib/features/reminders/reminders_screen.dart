import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:murmur/core/result.dart';
import 'package:murmur/data/models/reminder.dart';
import 'package:murmur/features/listening_panel.dart';
import 'package:murmur/features/reminders/reminder_card.dart';
import 'package:murmur/features/reminders/reminders_provider.dart';

class RemindersScreen extends ConsumerWidget {
  const RemindersScreen({super.key});

  Future<String?> _reviewTask(BuildContext context, String initial) {
    var title = initial;
    return showDialog<String>(
      context: context,
      builder:
          (dialog) => StatefulBuilder(
            builder:
                (context, setState) => AlertDialog(
                  title: const Text('Review task'),
                  content: TextFormField(
                    initialValue: initial,
                    minLines: 1,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'What should Murmur remind you about?',
                    ),
                    onChanged: (value) => setState(() => title = value.trim()),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialog),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed:
                          title.isEmpty
                              ? null
                              : () => Navigator.pop(dialog, title),
                      child: const Text('Choose date'),
                    ),
                  ],
                ),
          ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final reminders = ref.watch(remindersProvider);
    final filter = ref.watch(reminderFilterProvider);
    final items =
        reminders.valueOrNull
            ?.where((r) => filter == null || r.status == filter)
            .toList() ??
        [];
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Icon(
              Icons.graphic_eq_rounded,
              color: theme.colorScheme.primary,
              size: 30,
            ),
            const SizedBox(width: 8),
            const Text('Murmur'),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.shield_outlined),
            tooltip: 'Privacy',
            onPressed:
                () => showDialog<void>(
                  context: context,
                  builder:
                      (ctx) => AlertDialog(
                        title: const Text('On this device'),
                        content: const Text(
                          'Stop listening here or in the Android notification. Audio stays in memory. Speech processing and Gemma run on this phone.\n\nReminders are stored locally. Saving compressed transcript history is optional.\n\nCalendar and Clock sharing are off by default. If enabled, task titles and times go to the chosen app and may sync with your account. Model downloads contact GitHub or Hugging Face.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('Close'),
                          ),
                        ],
                      ),
                ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () => ref.read(remindersProvider.notifier).refresh(),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              const SliverToBoxAdapter(child: ListeningPanel()),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: Text(
                    'Reminders',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Row(
                    children: [
                      for (final status in [
                        null,
                        ReminderStatus.review,
                        ReminderStatus.pending,
                        ReminderStatus.snoozed,
                        ReminderStatus.confirmed,
                        ReminderStatus.dismissed,
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            shape: const StadiumBorder(),
                            showCheckmark: false,
                            selectedColor: theme.colorScheme.primary,
                            labelStyle: TextStyle(
                              color:
                                  filter == status
                                      ? theme.colorScheme.onPrimary
                                      : theme.colorScheme.onSurface,
                            ),
                            selected: filter == status,
                            onSelected:
                                (selected) =>
                                    ref
                                        .read(reminderFilterProvider.notifier)
                                        .state = selected ? status : null,
                            label: Text(
                              status == null ? 'All' : statusLabel(status),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (reminders.isLoading)
                const SliverToBoxAdapter(child: LinearProgressIndicator())
              else if (reminders.hasError)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: TextButton(
                      onPressed:
                          () => ref.read(remindersProvider.notifier).refresh(),
                      child: const Text('Could not load reminders. Retry'),
                    ),
                  ),
                )
              else if (items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 32,
                      vertical: 32,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.notifications_none_rounded,
                          size: 44,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          filter == null
                              ? 'No reminders yet'
                              : 'No ${filter.name} reminders',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (filter == null) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Try saying “Remind me to call the doctor tomorrow at 9 AM.”',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                              height: 1.45,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.only(top: 10, bottom: 16),
                  sliver: SliverList.builder(
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final reminder = items[index];
                      return ReminderCard(
                        reminder: reminder,
                        onAction: (status) async {
                          final notifier = ref.read(remindersProvider.notifier);
                          final id = reminder.id;
                          if (id == null) return;
                          if (status == ReminderStatus.pending) {
                            final task = await _reviewTask(
                              context,
                              reminder.task,
                            );
                            if (task == null || !context.mounted) return;
                            final now = DateTime.now();
                            final suggested = reminder.scheduledAt;
                            final initial =
                                suggested != null && suggested.isAfter(now)
                                    ? suggested
                                    : now.add(const Duration(minutes: 15));
                            final day = await showDatePicker(
                              context: context,
                              initialDate: initial,
                              firstDate: now,
                              lastDate: DateTime(now.year + 10),
                            );
                            if (day == null || !context.mounted) return;
                            final clock = await showTimePicker(
                              context: context,
                              initialTime: TimeOfDay.fromDateTime(initial),
                            );
                            if (clock == null || !context.mounted) return;
                            final selected = DateTime(
                              day.year,
                              day.month,
                              day.day,
                              clock.hour,
                              clock.minute,
                            );
                            if (!selected.isAfter(DateTime.now())) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Choose a future time.'),
                                ),
                              );
                              return;
                            }
                            final saved = await notifier.add(
                              reminder.copyWith(
                                task: task,
                                status: ReminderStatus.pending,
                                scheduledAt: selected,
                              ),
                            );
                            if (context.mounted && saved is Err<void>) {
                              final message = saved.message;
                              ScaffoldMessenger.of(
                                context,
                              ).showSnackBar(SnackBar(content: Text(message)));
                            }
                            return;
                          }
                          final result =
                              status == ReminderStatus.snoozed
                                  ? await notifier.snooze(
                                    reminder,
                                    const Duration(minutes: 15),
                                  )
                                  : await notifier.finish(id, status);
                          if (context.mounted && result is Err<void>) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(result.message)),
                            );
                          }
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
