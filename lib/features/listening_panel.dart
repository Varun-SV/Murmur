import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:murmur/core/stt/speech_languages.dart';
import 'package:murmur/features/settings/settings_provider.dart';
import 'package:murmur/features/settings/speech_language_picker.dart';
import 'package:murmur/services/model_manager.dart';
import 'package:murmur/services/pipeline_orchestrator.dart';

Future<void> installModel(
  BuildContext context,
  WidgetRef ref,
  ModelType type, {
  bool download = false,
  bool includeVad = false,
}) async {
  if (ref.read(pipelineProvider).active) return;
  final messenger = ScaffoldMessenger.of(context);
  final message = await ref
      .read(modelTransferProvider.notifier)
      .install(type, download: download, includeVad: includeVad);
  if (message != null && messenger.mounted) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

class ModelProgress extends ConsumerWidget {
  const ModelProgress(this.transfer, {super.key, this.color});

  final ModelTransfer transfer;
  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final percent = transfer.percent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LinearProgressIndicator(
          color: color,
          backgroundColor: color?.withValues(alpha: 0.2),
          value: percent == null ? null : percent / 100,
          semanticsLabel: transfer.model.label,
          borderRadius: BorderRadius.circular(4),
        ),
        if (percent != null)
          Row(
            children: [
              Expanded(
                child: Text(
                  '$percent% of ${transfer.model.downloadSize}',
                  style: TextStyle(color: color),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: color),
                onPressed:
                    transfer.cancelling
                        ? null
                        : () async {
                          final messenger = ScaffoldMessenger.of(context);
                          final message =
                              await ref
                                  .read(modelTransferProvider.notifier)
                                  .cancel();
                          if (message != null && messenger.mounted) {
                            messenger.showSnackBar(
                              SnackBar(content: Text(message)),
                            );
                          }
                        },
                child: Text(transfer.cancelling ? 'Cancelling…' : 'Cancel'),
              ),
            ],
          ),
      ],
    );
  }
}

class ListeningPanel extends ConsumerWidget {
  const ListeningPanel({super.key, this.offerSilero = false});

  final bool offerSilero;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(pipelineProvider);
    final settings = ref.watch(settingsProvider);
    final transfer = ref.watch(modelTransferProvider);
    final setup = settings.valueOrNull?.activeModelPath.isEmpty ?? false;
    final indic = settings.valueOrNull?.useIndic ?? false;
    final primary = indic ? ModelType.indicConformer : ModelType.whisper;
    final language = settings.valueOrNull?.speechLanguage ?? 'auto';
    final pack = indic ? null : settings.valueOrNull?.languagePack;
    final offerPack =
        pack != null &&
        settings.valueOrNull!.path(pack).isEmpty &&
        !state.active;
    final canChooseLanguage =
        !indic &&
        (!setup || (settings.valueOrNull?.enabledPacks.isNotEmpty ?? false));
    final includeVad = settings.valueOrNull?.vadModelPath.isEmpty ?? false;
    final addSilero =
        offerSilero && !setup && includeVad && state is PipelineIdle;
    final recording = state is PipelineRecording;
    final disabled =
        !settings.hasValue ||
        state is PipelineStarting ||
        state is PipelineStopping;
    final title = switch (state) {
      PipelineStarting() => 'Starting…',
      PipelineStopping() => 'Stopping…',
      PipelineRecording(busy: true) => 'Transcribing…',
      PipelineRecording() => 'Listening',
      _ when transfer != null =>
        transfer.downloading
            ? 'Downloading ${transfer.model.label}'
            : 'Importing ${transfer.model.label}…',
      PipelineError() => 'Listening stopped',
      _ when setup => 'Set up listening',
      _ => 'Ready to listen',
    };
    final message = switch (state) {
      _ when transfer != null => 'Keep Murmur open until setup finishes.',
      PipelineError(:final message) => message,
      PipelineRecording(:final warning) when warning != null => warning,
      PipelineRecording(:final feedback) when feedback != null => feedback,
      PipelineRecording(busy: true) =>
        'Processing the last phrase on this device.',
      PipelineRecording(:final unavailable) when unavailable.isNotEmpty =>
        'Listening without ${unavailable.join(', ')}. Check Settings.',
      PipelineRecording() when indic =>
        'IndicConformer · Speak Malayalam. Check Needs review for suggestions.',
      PipelineRecording() =>
        '${speechLanguages[language]}. Speak now, then pause briefly.',
      PipelineStarting() => 'Loading the speech model on this device.',
      PipelineStopping() => 'Releasing the microphone.',
      _ when setup && indic =>
        includeVad
            ? 'Download IndicConformer and Silero VAD (140 MB) for offline Malayalam. Suggestions need review.'
            : 'Download IndicConformer (138 MB) for offline Malayalam.',
      _ when setup && includeVad =>
        'Whisper transcribes speech and Silero VAD skips silence. Download both (62 MB) to listen offline.',
      _ when setup => 'Download Whisper (60 MB) for offline transcripts.',
      _
          when !indic &&
              language == 'mixed' &&
              !(settings.valueOrNull?.enabledPacks.containsAll({
                    ModelType.hinglish,
                    ModelType.manglish,
                  }) ??
                  false) =>
        'For English within Hindi or Malayalam sentences, download Hinglish or Manglish in Settings.',
      _ when offerPack && pack.language!.endsWith('-en') =>
        'Using Base. Download ${pack.label} to mix both languages in one sentence.',
      _ when offerPack =>
        'Whisper Base is ready. For better results in the original script, download ${pack.label}.',
      _ when addSilero =>
        '${settings.requireValue.activeModel.label} is ready. Add Silero VAD (2.3 MB) to skip silence.',
      _ when indic =>
        'IndicConformer · Malayalam. Suggestions go to Needs review.',
      _ =>
        '${settings.valueOrNull?.activeModel.label ?? 'Whisper'} · Audio stays on this phone.',
    };
    const mint = Color(0xffb4f2cf);
    return Container(
      margin: const EdgeInsets.fromLTRB(18, 8, 18, 16),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: const LinearGradient(
          colors: [Color(0xff113b34), Color(0xff225948)],
          end: Alignment.bottomRight,
        ),
      ),
      child: CustomPaint(
        painter: transfer == null && !recording ? const _Waves() : null,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    recording
                        ? Icons.graphic_eq_rounded
                        : Icons.mic_none_rounded,
                    color: mint,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 23,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              Text(
                message,
                style: const TextStyle(
                  color: Color(0xffd9ebe3),
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
              if (recording) ...[const SizedBox(height: 16), const _MicLevel()],
              const SizedBox(height: 18),
              if (transfer != null)
                ModelProgress(transfer, color: mint)
              else if (state is PipelineStopping)
                const LinearProgressIndicator(color: mint)
              else
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: mint,
                        foregroundColor: const Color(0xff10372c),
                        disabledBackgroundColor: const Color(0xffbcd8cc),
                        disabledForegroundColor: const Color(0xff36574a),
                        minimumSize: const Size(0, 48),
                      ),
                      onPressed:
                          disabled
                              ? null
                              : () {
                                final notifier = ref.read(
                                  pipelineProvider.notifier,
                                );
                                if (recording) {
                                  notifier.stopPipeline();
                                } else if (setup) {
                                  installModel(
                                    context,
                                    ref,
                                    primary,
                                    download: true,
                                    includeVad: includeVad,
                                  );
                                } else {
                                  notifier.startPipeline();
                                }
                              },
                      icon: Icon(
                        recording
                            ? Icons.stop_rounded
                            : setup
                            ? Icons.download_rounded
                            : Icons.mic_rounded,
                      ),
                      label: Text(
                        recording
                            ? 'Stop listening'
                            : setup
                            ? (includeVad
                                ? 'Download models'
                                : 'Download ${primary.label}')
                            : 'Start listening',
                      ),
                    ),
                    if (canChooseLanguage && !state.active && settings.hasValue)
                      TextButton.icon(
                        style: TextButton.styleFrom(foregroundColor: mint),
                        onPressed: () => chooseSpeechLanguage(context, ref),
                        icon: const Icon(Icons.translate_rounded, size: 19),
                        label: Text(speechLanguages[language]!),
                      ),
                    if (recording)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: mint,
                          disabledForegroundColor: const Color(0xff9bb7ac),
                        ),
                        onPressed:
                            state.busy
                                ? null
                                : () => ref
                                    .read(pipelineProvider.notifier)
                                    .processWindow(manual: true),
                        icon: const Icon(Icons.graphic_eq_rounded, size: 19),
                        label: const Text('Transcribe now'),
                      ),
                    if (setup)
                      TextButton.icon(
                        style: TextButton.styleFrom(foregroundColor: mint),
                        onPressed:
                            disabled
                                ? null
                                : () => installModel(context, ref, primary),
                        icon: const Icon(Icons.folder_open_rounded, size: 19),
                        label: Text('Import ${primary.label}'),
                      ),
                    if (offerPack)
                      TextButton.icon(
                        style: TextButton.styleFrom(foregroundColor: mint),
                        onPressed:
                            disabled
                                ? null
                                : () => installModel(
                                  context,
                                  ref,
                                  pack,
                                  download: true,
                                ),
                        icon: const Icon(Icons.download_rounded, size: 19),
                        label: Text(
                          'Download ${pack.label} · ${pack.downloadSize}',
                        ),
                      ),
                    if (addSilero && !offerPack)
                      TextButton.icon(
                        style: TextButton.styleFrom(foregroundColor: mint),
                        onPressed:
                            disabled
                                ? null
                                : () => installModel(
                                  context,
                                  ref,
                                  ModelType.vad,
                                  download: true,
                                ),
                        icon: const Icon(Icons.download_rounded, size: 19),
                        label: const Text('Download Silero'),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MicLevel extends ConsumerWidget {
  const _MicLevel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = ref.watch(micLevelProvider);
    return Row(
      children: [
        const Text(
          'Mic level',
          style: TextStyle(color: Color(0xffd9ebe3), fontSize: 13),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: LinearProgressIndicator(
            semanticsLabel: 'Microphone input level',
            value: level,
            minHeight: 6,
            borderRadius: BorderRadius.circular(4),
            color: const Color(0xffb4f2cf),
            backgroundColor: const Color(0x33b4f2cf),
          ),
        ),
      ],
    );
  }
}

class _Waves extends CustomPainter {
  const _Waves();
  @override
  void paint(Canvas canvas, Size size) {
    final paint =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..shader = const LinearGradient(
            colors: [Color(0x00acffcc), Color(0x53acffcc)],
            stops: [0.57, 1],
          ).createShader(Offset.zero & size);
    for (var i = 0; i < 18; i++) {
      final path = Path();
      for (var x = 0.0; x <= size.width + 2; x += 2) {
        final t = x / size.width;
        final amplitude = math.pow(t, 3) * 42;
        final y =
            size.height -
            7 -
            i * 2.6 +
            amplitude * math.sin(t * 14 + i * 0.12 - 5);
        if (x == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_Waves oldDelegate) => false;
}
