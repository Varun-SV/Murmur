import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:murmur/core/result.dart';
import 'package:murmur/services/pipeline_orchestrator.dart';

@immutable
class BatterySession {
  const BatterySession({
    required this.active,
    required this.model,
    required this.duration,
    required this.start,
    required this.end,
    required this.powered,
  });
  BatterySession.fromMap(Map<String, dynamic> data)
    : this(
        active: data['active'] as bool,
        model: data['model'] as String,
        duration: Duration(milliseconds: data['elapsed'] as int),
        start: data['start'] as int,
        end: data['end'] as int,
        powered: data['powered'] as bool,
      );
  final bool active;
  final String model;
  final Duration duration;
  final int start, end;
  final bool powered;

  bool get valid => start >= 0 && start <= 100 && end >= 0 && end <= 100;
  int? get drop => !valid || powered || end > start ? null : start - end;
  double? get hourly {
    final points = drop;
    if (points == null || duration.inHours < 1) return null;
    return points * Duration.millisecondsPerHour / duration.inMilliseconds;
  }

  String get elapsed =>
      duration.inHours > 0
          ? '${duration.inHours} h ${duration.inMinutes % 60} min'
          : '${duration.inMinutes} min ${duration.inSeconds % 60} s';

  String compare(String input) {
    final base = int.tryParse(input.trim());
    if (input.trim().isEmpty) {
      return 'Enter the battery drop on a similar 12-hour day with listening off.';
    }
    if (base == null || base < 0 || base > 100) {
      return 'Enter a whole number from 0 to 100.';
    }
    final rate = hourly;
    if (rate == null) return 'Use at least one unplugged hour for an estimate.';
    final difference = rate * 12 - base;
    if (difference < 0) {
      return 'Below the baseline. Repeat on comparable days to check normal variation.';
    }
    final status = difference > 15 ? 'above' : 'within';
    return 'Estimated ${difference.toStringAsFixed(1)} extra points over 12 hours · $status the 15-point goal.';
  }
}

final batteryProvider = FutureProvider.autoDispose<Result<BatterySession?>>((
  ref,
) async {
  final result = await ref.watch(audioCaptureProvider).battery();
  return switch (result) {
    Err(:final message) => Err(message),
    Ok(:final value) => Ok(
      value == null ? null : BatterySession.fromMap(value),
    ),
  };
});

final _baselineProvider = StateProvider.autoDispose<String>((ref) => '');

class BatteryScreen extends ConsumerStatefulWidget {
  const BatteryScreen({super.key});
  @override
  ConsumerState<BatteryScreen> createState() => _BatteryScreenState();
}

class _BatteryScreenState extends ConsumerState<BatteryScreen> {
  Timer? _timer;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        ref.invalidate(batteryProvider);
        _refreshWhileVisible();
      },
      onInactive: () => _timer?.cancel(),
    );
    _refreshWhileVisible();
  }

  void _refreshWhileVisible() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (ref.read(pipelineProvider).active) ref.invalidate(batteryProvider);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final result = ref.watch(batteryProvider);
    final baseline = ref.watch(_baselineProvider);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Battery monitor'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => ref.invalidate(batteryProvider),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            result.when(
              loading: () => const LinearProgressIndicator(),
              error:
                  (_, __) =>
                      const Text('Battery readings unavailable. Try Refresh.'),
              data:
                  (data) => switch (data) {
                    Err(:final message) => Text(message),
                    Ok(value: null) => const Text(
                      'Start listening to measure a session. Your latest result stays on this device.',
                    ),
                    Ok(:final value) => _Summary(
                      session: value!,
                      baseline: baseline,
                    ),
                  },
            ),
            const SizedBox(height: 22),
            Text('Your 12-hour goal', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            const Text(
              'Allow up to 15 extra battery percentage points over a similar day with listening off. Session readings include the whole phone, including the screen and other apps.',
            ),
            const SizedBox(height: 14),
            const Text(
              'For a fair comparison, use similar starting charge, screen time, network and hours of conversation. Stay unplugged. Check that Murmur is still listening throughout the day. Repeat with the other model.',
            ),
            const SizedBox(height: 14),
            const Text(
              'Only the last completed session is saved locally. Your comparison entry clears when you leave this screen.',
            ),
          ],
        ),
      ),
    );
  }
}

class _Summary extends ConsumerWidget {
  const _Summary({required this.session, required this.baseline});
  final BatterySession session;
  final String baseline;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = session;
    final theme = Theme.of(context);
    final rate = s.hourly;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card.filled(
          margin: EdgeInsets.zero,
          color: theme.colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.active ? 'Listening now' : 'Last session',
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                Text(s.model, style: theme.textTheme.titleLarge),
                Text(s.elapsed),
                const SizedBox(height: 18),
                if (s.valid)
                  Text(
                    '${s.start}% → ${s.end}%',
                    style: theme.textTheme.headlineMedium,
                  ),
                Text(
                  s.powered
                      ? 'Power was connected. Repeat unplugged to compare.'
                      : s.drop == null
                      ? 'No reliable battery reading for this session.'
                      : 'Whole phone · ${s.drop} percentage points used',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (rate != null) ...[
          Text(
            '${rate.toStringAsFixed(2)} points per hour across the phone. Short sessions can give misleading projections.',
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('baseline'),
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '12-hour drop with listening off',
              suffixText: 'points',
              border: OutlineInputBorder(),
            ),
            onChanged:
                (value) => ref.read(_baselineProvider.notifier).state = value,
          ),
          const SizedBox(height: 8),
          Text(s.compare(baseline)),
        ] else if (s.drop != null)
          const Text(
            'An hourly rate and comparison appear after one uninterrupted hour. A full 12 hours gives the most useful reading.',
          ),
      ],
    );
  }
}
