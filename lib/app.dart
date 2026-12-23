import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:murmur/features/reminders/reminders_provider.dart';
import 'package:murmur/features/reminders/reminders_screen.dart';
import 'package:murmur/features/settings/settings_screen.dart';
import 'package:murmur/features/transcript/transcript_screen.dart';

final _tabProvider = StateProvider<int>((ref) => 0);

class MurmurApp extends StatelessWidget {
  const MurmurApp({super.key});

  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xff246550),
      brightness: brightness,
      primary: dark ? const Color(0xff9de6bf) : const Color(0xff155641),
      surface: dark ? const Color(0xff121c19) : const Color(0xfff8faf7),
    );
    return ThemeData(
      colorScheme: colors,
      useMaterial3: true,
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: colors.onSurface,
          fontSize: 25,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.7,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        backgroundColor: colors.surface,
        elevation: 0,
        indicatorColor: colors.primaryContainer,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Murmur',
    debugShowCheckedModeBanner: false,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: const _MainShell(),
  );
}

class _MainShell extends ConsumerStatefulWidget {
  const _MainShell();
  @override
  ConsumerState<_MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<_MainShell> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // A scheduled alarm may have fired in a separate isolate. The user
    // controls listening independently of the activity's visibility.
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.read(remindersProvider.notifier).refresh(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final index = ref.watch(_tabProvider);
    return Scaffold(
      body:
          const [
            RemindersScreen(),
            TranscriptScreen(),
            SettingsScreen(),
          ][index],
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
              width: 0.5,
            ),
          ),
        ),
        child: NavigationBar(
          selectedIndex: index,
          onDestinationSelected:
              (i) => ref.read(_tabProvider.notifier).state = i,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.notifications_none_rounded),
              selectedIcon: Icon(Icons.notifications_rounded),
              label: 'Reminders',
            ),
            NavigationDestination(
              icon: Icon(Icons.graphic_eq_rounded),
              label: 'Transcripts',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings_rounded),
              label: 'Settings',
            ),
          ],
        ),
      ),
    );
  }
}
