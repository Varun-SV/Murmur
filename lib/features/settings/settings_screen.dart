import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:murmur/core/result.dart';
import 'package:murmur/core/stt/speech_languages.dart';
import 'package:murmur/features/listening_panel.dart';
import 'package:murmur/features/settings/settings_provider.dart';
import 'package:murmur/features/settings/plan_settings.dart';
import 'package:murmur/features/settings/battery_screen.dart';
import 'package:murmur/features/settings/speech_language_picker.dart';
import 'package:murmur/services/model_manager.dart';
import 'package:murmur/services/pipeline_orchestrator.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final active = ref.watch(pipelineProvider).active;
    final transfer = ref.watch(modelTransferProvider);
    final enabled = !active && transfer == null;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SafeArea(
        top: false,
        child: settings.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error:
              (_, __) => Center(
                child: TextButton(
                  onPressed: () => ref.invalidate(settingsProvider),
                  child: const Text('Unable to read settings. Retry'),
                ),
              ),
          data:
              (value) => ListView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 36),
                children: [
                  Text(
                    active
                        ? 'Stop listening to change the speech language or models.'
                        : 'Download from GitHub or Hugging Face, or import your own files. Models work offline.',
                    style: text.bodyLarge,
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.event_available_outlined),
                    title: const Text('Calendar, alarms & history'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap:
                        () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => const PlanSettings(),
                          ),
                        ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.battery_charging_full_rounded),
                    title: const Text('Battery monitor'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap:
                        () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => const BatteryScreen(),
                          ),
                        ),
                  ),
                  const SizedBox(height: 12),
                  Text('Speech model', style: text.titleMedium),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final engine in SpeechEngine.values)
                        ChoiceChip(
                          label: Text(
                            engine == SpeechEngine.whisper
                                ? 'Whisper models'
                                : 'IndicConformer',
                          ),
                          selected: value.engine == engine,
                          onSelected:
                              enabled
                                  ? (selected) {
                                    if (selected) {
                                      ref
                                          .read(settingsProvider.notifier)
                                          .setEngine(engine);
                                    }
                                  }
                                  : null,
                        ),
                    ],
                  ),
                  if (!value.useIndic) ...[
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.translate_rounded),
                      title: const Text('Speech language'),
                      subtitle: Text(speechLanguages[value.speechLanguage]!),
                      trailing: const Icon(Icons.chevron_right),
                      enabled: enabled,
                      onTap: () => chooseSpeechLanguage(context, ref),
                    ),
                    const Text(
                      'Use Hinglish or Manglish with its matching model to mix English into a sentence. Use Mixed with Base and both bilingual models to switch between all three languages.',
                    ),
                    for (final pack in ModelType.values.where(
                      (m) =>
                          m.language != null &&
                          (value.speechLanguage == 'mixed' ||
                              m == value.languagePack),
                    ))
                      _ModelTile(
                        model: pack,
                        settings: value,
                        enabled: enabled,
                        transfer: transfer?.model == pack ? transfer : null,
                      ),
                  ],
                  for (final model in ModelType.values.where(
                    (m) =>
                        m.language == null &&
                        m !=
                            (value.useIndic
                                ? ModelType.whisper
                                : ModelType.indicConformer),
                  )) ...[
                    if (model == ModelType.vad)
                      Padding(
                        padding: const EdgeInsets.only(top: 24),
                        child: Text(
                          'Optional models',
                          style: text.titleLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    _ModelTile(
                      model: model,
                      settings: value,
                      enabled: enabled,
                      transfer: transfer?.model == model ? transfer : null,
                    ),
                  ],
                  const SizedBox(height: 20),
                  Text('Notification timing', style: text.titleMedium),
                  const SizedBox(height: 6),
                  const Text(
                    'For precise delivery, allow Alarms & reminders in Android settings. Without it, Android may delay alerts.',
                  ),
                ],
              ),
        ),
      ),
    );
  }
}

class _ModelTile extends ConsumerWidget {
  const _ModelTile({
    required this.model,
    required this.settings,
    required this.enabled,
    required this.transfer,
  });
  final ModelType model;
  final AppSettings settings;
  final bool enabled;
  final ModelTransfer? transfer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = settings.path(model);
    final title = model.label;
    final description = switch (model) {
      ModelType.indicConformer =>
        'Malayalam · മലയാളം. Uses one CPU thread and writes English sounds in Malayalam script. Mixed speech is experimental. Check Needs review before scheduling. Works without Whisper.',
      ModelType.whisper =>
        'Compact multilingual Base for Mixed and Auto-detect. Redownload replaces the installed Base with the 60 MB version. You can import the full model instead.',
      ModelType.hinglish =>
        'Hindi and English in the same sentence. Writes Hindi in English letters. Works with Hinglish and Mixed.',
      ModelType.manglish =>
        'Malayalam and English in the same sentence. Works with Manglish and Mixed.',
      ModelType.whisperHindi =>
        'For Hindi, Mixed and Auto-detect. Switch off to use Base.',
      ModelType.whisperMalayalam =>
        'For Malayalam, Mixed and Auto-detect. Uses more memory and may take longer. Switch off to use Base.',
      ModelType.vad => 'Skip silent audio before running the speech model.',
      ModelType.speaker =>
        'Label speakers with ECAPA-TDNN. Labels reset when you stop listening.',
      ModelType.gemma =>
        'Check missed speech for possible reminders. Suggestions stay in Needs review. Gemma 3 1B uses extra memory and works offline.',
    };
    final text = Theme.of(context).textTheme;
    return Card.outlined(
      margin: const EdgeInsets.only(top: 14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: text.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (model != ModelType.whisper &&
                    model != ModelType.indicConformer)
                  Switch(
                    value: settings.enabled(model),
                    onChanged:
                        enabled && path.isNotEmpty
                            ? (value) => ref
                                .read(settingsProvider.notifier)
                                .setEnabled(model, value)
                            : null,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(description, style: text.bodyMedium),
            if (model == settings.activeModel && path.isNotEmpty)
              Text(
                'Active speech model',
                style: text.labelMedium?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            if (path.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Installed · ${path.split('/').last}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall,
                ),
              ),
            if (model == ModelType.vad && settings.vadEnabled) ...[
              const SizedBox(height: 12),
              Text(
                'Speech threshold  ${settings.vadThreshold.toStringAsFixed(2)}',
              ),
              Slider(
                value: settings.vadThreshold,
                min: 0.1,
                max: 0.9,
                divisions: 16,
                onChanged:
                    enabled
                        ? ref.read(settingsProvider.notifier).setVadThreshold
                        : null,
              ),
            ],
            if (transfer case final current?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: ModelProgress(current),
              )
            else
              Wrap(
                children: [
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.download_rounded),
                    onPressed:
                        enabled
                            ? () => installModel(
                              context,
                              ref,
                              model,
                              download: true,
                            )
                            : null,
                    label: Text(
                      '${path.isEmpty ? 'Download' : 'Redownload'} · ${model.downloadSize}',
                    ),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.folder_open_rounded),
                    onPressed:
                        enabled
                            ? () => installModel(context, ref, model)
                            : null,
                    label: Text(path.isEmpty ? 'Import' : 'Replace'),
                  ),
                  if (model != ModelType.indicConformer)
                    TextButton(
                      onPressed:
                          enabled
                              ? () => _edit(context, ref, title, path)
                              : null,
                      child: const Text('Set path'),
                    ),
                  if (model == ModelType.gemma)
                    TextButton.icon(
                      onPressed: () async {
                        final result =
                            await ref
                                .read(modelManagerProvider)
                                .openGemmaTerms();
                        if (!context.mounted) return;
                        if (result case Err(:final message)) {
                          ScaffoldMessenger.of(
                            context,
                          ).showSnackBar(SnackBar(content: Text(message)));
                        }
                      },
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: const Text('Gemma terms'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    String title,
    String path,
  ) async {
    var input = path;
    final value = await showDialog<String>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: Text('$title model path'),
            content: TextFormField(
              initialValue: path,
              autofocus: true,
              decoration: const InputDecoration(
                helperText: 'Use a file Murmur can read.',
              ),
              onChanged: (v) => input = v,
              onFieldSubmitted: (v) => Navigator.pop(ctx, v),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, input),
                child: const Text('Save'),
              ),
            ],
          ),
    );
    if (value != null && context.mounted) {
      await ref.read(settingsProvider.notifier).setPath(model, value);
    }
  }
}
