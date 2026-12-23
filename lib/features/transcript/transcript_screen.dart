import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:murmur/features/listening_panel.dart';
import 'package:murmur/features/transcript/transcript_provider.dart';

class TranscriptScreen extends ConsumerWidget {
  const TranscriptScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transcripts = ref.watch(transcriptProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Transcripts'),
        actions: [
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
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 6, 20, 18),
                child: Text(
                  'The last 100 transcripts stay in memory until you clear them or close the app.',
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
