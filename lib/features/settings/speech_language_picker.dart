import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:murmur/core/stt/speech_languages.dart';
import 'package:murmur/features/settings/settings_provider.dart';
import 'package:murmur/services/pipeline_orchestrator.dart';

Future<void> chooseSpeechLanguage(BuildContext context, WidgetRef ref) async {
  final selected = ref.read(settingsProvider).requireValue.speechLanguage;
  var query = '';
  final choice = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder:
        (context) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: FractionallySizedBox(
            heightFactor: 0.82,
            child: StatefulBuilder(
              builder: (context, setState) {
                final matches =
                    speechLanguages.entries
                        .where(
                          (entry) =>
                              entry.value.toLowerCase().contains(query) ||
                              entry.key == query,
                        )
                        .toList();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 0, 22, 14),
                      child: Text(
                        'Speech language',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: TextField(
                        decoration: const InputDecoration(
                          hintText: 'Find a language',
                          prefixIcon: Icon(Icons.search),
                          border: OutlineInputBorder(),
                        ),
                        onChanged:
                            (text) => setState(
                              () => query = text.trim().toLowerCase(),
                            ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child:
                          matches.isEmpty
                              ? const Center(
                                child: Text('No matching language'),
                              )
                              : ListView.builder(
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                itemCount: matches.length,
                                itemBuilder: (context, index) {
                                  final entry = matches[index];
                                  final active = entry.key == selected;
                                  return ListTile(
                                    title: Text(entry.value),
                                    subtitle:
                                        entry.key == 'auto'
                                            ? const Text(
                                              'Switch between phrases using Base and enabled language models',
                                            )
                                            : null,
                                    selected: active,
                                    trailing:
                                        active ? const Icon(Icons.check) : null,
                                    onTap:
                                        () => Navigator.pop(context, entry.key),
                                  );
                                },
                              ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
  );
  if (!context.mounted ||
      choice == null ||
      choice == selected ||
      ref.read(pipelineProvider).active) {
    return;
  }
  await ref.read(settingsProvider.notifier).setSpeechLanguage(choice);
}
