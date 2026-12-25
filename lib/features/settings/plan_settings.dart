import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:murmur/data/database/history_store.dart';
import 'package:murmur/features/settings/settings_provider.dart';
import 'package:murmur/features/transcript/history_screen.dart';
import 'package:murmur/services/plan_service.dart';

class PlanSettings extends ConsumerStatefulWidget {
  const PlanSettings({super.key});
  @override
  ConsumerState<PlanSettings> createState() => _PlanSettingsState();
}

class _PlanSettingsState extends ConsumerState<PlanSettings>
    with WidgetsBindingObserver {
  Map<String, bool>? delivery;
  bool choosing = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  Future<void> refresh() async {
    final status = await PlanService.status();
    if (mounted) setState(() => delivery = status);
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> chooseCalendar() async {
    setState(() => choosing = true);
    try {
      final options = await PlanService.calendars();
      if (!mounted) return;
      if (options.isEmpty) {
        message(
          'No writable calendars. Enable a synced calendar in Android first.',
        );
        return;
      }
      final selected = await showModalBottomSheet<(int, String)>(
        context: context,
        showDragHandle: true,
        builder:
            (ctx) => SafeArea(
              child: ListView(
                shrinkWrap: true,
                children: [
                  const ListTile(
                    title: Text('Choose a calendar'),
                    subtitle: Text(
                      'Share future reminder titles and times with this calendar.',
                    ),
                  ),
                  for (final item in options)
                    ListTile(
                      title: Text(item.$2),
                      onTap: () => Navigator.pop(ctx, item),
                    ),
                ],
              ),
            ),
      );
      if (mounted && selected != null) {
        await ref
            .read(settingsProvider.notifier)
            .setCalendar(selected.$1, selected.$2);
      }
    } on PlatformException catch (e) {
      message(e.message ?? 'Calendar unavailable.');
    } catch (_) {
      message('Unable to connect a calendar.');
    } finally {
      if (mounted) setState(() => choosing = false);
    }
  }

  Future<void> setBudget(int current, int next) async {
    if (next < current) {
      final agreed = await showDialog<bool>(
        context: context,
        builder:
            (ctx) => AlertDialog(
              title: const Text('Reduce storage?'),
              content: const Text(
                'Older entries beyond the new limit will be deleted.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Reduce limit'),
                ),
              ],
            ),
      );
      if (agreed != true || !mounted) return;
    }
    try {
      await ref.read(settingsProvider.notifier).setBudget(next);
    } catch (_) {
      message('Unable to change the storage limit.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).requireValue;
    final actions = ref.watch(settingsProvider.notifier);
    final exact = delivery?['exact'];
    final alerts = delivery?['alerts'];
    Widget label(String s) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        s,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Calendar, alarms & history')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 32),
          children: [
            label('Delivery'),
            ListTile(
              title: const Text('Alarms & reminders'),
              subtitle: Text(
                exact == true
                    ? 'Exact timing allowed'
                    : exact == false
                    ? 'Allow precise alarms. Android may delay alerts until enabled.'
                    : 'Check exact alarm access in Android settings.',
              ),
              trailing: const Icon(Icons.open_in_new),
              onTap:
                  () => PlanService.settings(true).catchError((_) {
                    message('Open Alarms & reminders in Android settings.');
                  }),
            ),
            ListTile(
              title: const Text('Notifications'),
              subtitle: Text(
                alerts == false
                    ? 'Notifications blocked. Tap to enable.'
                    : 'Check reminder sounds and alarm volume in Android.',
              ),
              trailing: const Icon(Icons.open_in_new),
              onTap:
                  () => PlanService.settings(false).catchError((_) {
                    message('Open notification settings in Android.');
                  }),
            ),
            SwitchListTile(
              title: const Text('Use Android Clock'),
              value: settings.useClock,
              onChanged: actions.setClock,
              subtitle: const Text(
                'Send explicit alarm commands to Clock when Murmur is visible and the next occurrence matches. Other alarms ring in Murmur. Check or cancel exported alarms in Clock.',
              ),
            ),
            const Divider(),
            label('Calendar'),
            ListTile(
              title: Text(
                settings.calendarId == null
                    ? 'Connect a calendar'
                    : settings.calendarName,
              ),
              subtitle: const Text(
                'Choose a synced Google or local calendar. Future timed reminders add a 30-minute event. Only the task and time are shared. Changes in Murmur do not edit exported events.',
              ),
              onTap: choosing ? null : chooseCalendar,
              trailing: const Icon(Icons.chevron_right),
            ),
            if (settings.calendarId != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => actions.setCalendar(null, ''),
                  child: const Text('Disconnect calendar'),
                ),
              ),
            const Divider(),
            label('On this phone'),
            SwitchListTile(
              title: const Text('Save transcript history'),
              value: settings.saveHistory,
              onChanged: actions.setHistory,
              subtitle: const Text(
                'Store new speech as compressed text in private app storage. No recordings. Turning this off keeps previously saved history.',
              ),
            ),
            if (settings.saveHistory)
              ListTile(
                title: const Text('Text storage limit'),
                subtitle: const Text(
                  'Oldest entries expire first. Database overhead is extra.',
                ),
                trailing: DropdownButton<int>(
                  value: settings.historyMb,
                  items: [
                    for (final mb in HistoryStore.limits)
                      DropdownMenuItem(
                        value: mb,
                        child: Text(mb >= 1000 ? '${mb ~/ 1000} GB' : '$mb MB'),
                      ),
                  ],
                  onChanged: (mb) {
                    if (mb != null) setBudget(settings.historyMb, mb);
                  },
                ),
              ),
            ListTile(
              title: const Text('Browse or delete history'),
              trailing: const Icon(Icons.history),
              onTap:
                  () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const HistoryScreen(),
                    ),
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
