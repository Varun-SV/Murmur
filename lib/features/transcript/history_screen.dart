import 'package:flutter/material.dart';
import 'package:murmur/data/database/history_store.dart';
import 'package:murmur/features/transcript/transcript_provider.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});
  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final cursors = <int>[];
  late Future<List<(int, TranscriptEntry)>> entries = HistoryStore.page();
  void load() =>
      setState(() => entries = HistoryStore.page(before: cursors.lastOrNull));

  Future<void> clear() async {
    final agreed = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: const Text('Delete saved transcripts?'),
            content: const Text(
              'This clears saved history on this phone. Your reminders and live list will stay.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Delete history'),
              ),
            ],
          ),
    );
    if (agreed != true || !mounted) return;
    try {
      await HistoryStore.clear();
      cursors.clear();
      if (mounted) load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to clear history.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Saved transcripts'),
      actions: [
        IconButton(
          onPressed: clear,
          icon: const Icon(Icons.delete_outline),
          tooltip: 'Delete history',
        ),
      ],
    ),
    body: SafeArea(
      child: FutureBuilder<List<(int, TranscriptEntry)>>(
        future: entries,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: load,
                child: const Text('Unable to read history. Retry'),
              ),
            );
          }
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final rows = snapshot.data ?? [];
          if (rows.isEmpty && cursors.isEmpty) {
            return const Center(child: Text('No saved transcripts yet.'));
          }
          return Column(
            children: [
              Expanded(
                child: ListView.builder(
                  key: ValueKey(cursors.lastOrNull),
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final entry = rows[i].$2;
                    return ListTile(
                      title: SelectableText(entry.text),
                      subtitle: Text(
                        [
                          MaterialLocalizations.of(
                            context,
                          ).formatMediumDate(entry.timestamp),
                          TimeOfDay.fromDateTime(
                            entry.timestamp,
                          ).format(context),
                          entry.language.toUpperCase(),
                        ].join(' · '),
                      ),
                    );
                  },
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  TextButton(
                    onPressed:
                        cursors.isEmpty
                            ? null
                            : () {
                              cursors.removeLast();
                              load();
                            },
                    child: const Text('Newer'),
                  ),
                  TextButton(
                    onPressed:
                        rows.length < 50
                            ? null
                            : () {
                              cursors.add(rows.last.$1);
                              load();
                            },
                    child: const Text('Older'),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    ),
  );
}
