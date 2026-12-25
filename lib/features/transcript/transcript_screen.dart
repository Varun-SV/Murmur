import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:murmur/features/listening_panel.dart';
import 'package:murmur/features/settings/settings_provider.dart';
import 'package:murmur/features/transcript/history_screen.dart';
import 'package:murmur/features/transcript/transcript_provider.dart';

class TranscriptScreen extends ConsumerWidget {
  const TranscriptScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transcripts = ref.watch(transcriptProvider);
    final history =
        ref.watch(settingsProvider).valueOrNull?.saveHistory ?? false;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Transcripts'),
        actions: [
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: 'Saved transcripts',
            onPressed:
                () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const HistoryScreen(),
                  ),
                ),
          ),
          if (transcripts.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: 'Clear transcripts',
              onPressed: () => ref.read(transcriptProvider.notifier).clear(),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          slivers: [
            const SliverToBoxAdapter(child: ListeningPanel(offerSilero: true)),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 18),
                child: Text(
                  history
                      ? 'History is on. Tap the clock to browse or delete saved text. Clearing this list only clears the live view.'
                      : 'The last 100 transcripts stay in memory. Saving new history is off.',
                ),
              ),
            ),
            if (transcripts.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: Text('No speech transcribed yet.')),
              )
            else
              SliverList.builder(
                itemCount: transcripts.length,
                itemBuilder: (context, index) {
                  final entry = transcripts[index];
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 6,
                    ),
                    title: Text(entry.text),
                    subtitle: Text(
                      [
                        TimeOfDay.fromDateTime(entry.timestamp).format(context),
                        if (entry.speakerId != 'unknown')
                          entry.speakerId.replaceFirst('spk_', 'Speaker '),
                        entry.language.toUpperCase(),
                        '${(entry.confidence * 100).round()}% confidence',
                      ].join(' · '),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
