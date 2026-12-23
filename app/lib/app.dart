import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/app_config.dart';
import 'core/routing/app_router.dart';
import 'core/session/refresh_all.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/clock.dart';

class DiamondPolymersApp extends ConsumerStatefulWidget {
  const DiamondPolymersApp({super.key});

  @override
  ConsumerState<DiamondPolymersApp> createState() => _DiamondPolymersAppState();
}

/// Keeps the app on the right day, with current figures.
///
/// These phones are not restarted between shifts. Without this the dashboard
/// went on showing yesterday until somebody closed the app, and an entry made
/// in the morning was dated the day before.
class _DiamondPolymersAppState extends ConsumerState<DiamondPolymersApp>
    with WidgetsBindingObserver {
  /// How long out of sight before the figures are worth fetching again. Short
  /// enough to matter, long enough that answering a call does not count.
  static const _staleAfter = Duration(minutes: 2);

  Timer? _midnight;
  DateTime? _hiddenAt;

  DateTime _now() => ref.read(clockProvider)();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _waitForMidnight();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _waitForMidnight() {
    _midnight?.cancel();
    final now = _now();
    final next = DateTime(now.year, now.month, now.day + 1);
    // A second past, so a clock that is a touch slow is safely into the day.
    _midnight = Timer(next.difference(now) + const Duration(seconds: 1), () {
      if (!mounted) return;
      ref.read(todayProvider.notifier).refresh();
      _waitForMidnight();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        _hiddenAt ??= _now();
      case AppLifecycleState.resumed:
        final hiddenAt = _hiddenAt;
        _hiddenAt = null;
        final day = ref.read(todayProvider);
        ref.read(todayProvider.notifier).refresh();
        // A timer does not run while the phone sleeps, so it is set again.
        _waitForMidnight();
        // A new day refreshes everything by itself, below.
        if (day == ref.read(todayProvider) &&
            hiddenAt != null &&
            _now().difference(hiddenAt) >= _staleAfter) {
          refreshAllData(ref);
        }
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    ref.listen(todayProvider, (_, _) => refreshAllData(ref));
    followSignedInPerson(ref);

    return MaterialApp.router(
      title: AppConfig.factoryName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.light,
      routerConfig: router,
      // A permanent, unmissable marker on every screen. Demo figures look
      // exactly like real ones, so the app has to say which it is showing
      // (§65) — otherwise a screenshot of demo data ends up in a meeting.
      builder: (context, child) => VersionMark(
        child: AppConfig.demoMode
            ? _DemoBadge(child: child ?? const SizedBox.shrink())
            : child ?? const SizedBox.shrink(),
      ),
    );
  }
}

/// Shown when the Supabase credentials were not supplied at build time.
///
/// §65 forbids pretending a feature works. Without a backend nothing in this
/// app can function, so it says exactly that and exactly how to fix it, rather
/// than opening a login form that could never succeed.
class ConfigurationRequiredApp extends StatelessWidget {
  const ConfigurationRequiredApp({super.key});

  static const _command = 'flutter run \\\n'
      '  --dart-define=SUPABASE_URL=https://YOUR-PROJECT.supabase.co \\\n'
      '  --dart-define=SUPABASE_ANON_KEY=YOUR-ANON-KEY';

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.light();

    return MaterialApp(
      title: AppConfig.factoryName,
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.settings_ethernet_rounded,
                      size: 40,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'Backend not configured',
                      style: theme.textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'This build has no Supabase credentials, so it cannot '
                      'sign in or read any factory data. Supply them at build '
                      'time:',
                      style: theme.textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 20),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SelectableText(
                        _command,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          height: 1.6,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'Only the publishable anon key belongs in the app. Never '
                      'build with a service-role key.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The version, on every screen (A59).
///
/// Small and pale in the strip above an app bar's title and icons, where no
/// screen puts anything: it is for whoever reads the screenshot, not for the
/// person working.
class VersionMark extends StatelessWidget {
  const VersionMark({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final edge = MediaQuery.paddingOf(context);

    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        child,
        Positioned(
          top: edge.top + 1,
          // Beside the demo ribbon, which has the corner.
          right: edge.right + (AppConfig.demoMode ? 98 : 6),
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: Text(
                AppConfig.version == 'dev' ? 'dev' : 'v${AppConfig.version}',
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: 8,
                  height: 1.2,
                  fontWeight: FontWeight.w400,
                  letterSpacing: 0,
                  decoration: TextDecoration.none,
                  color: Theme.of(context)
                      .colorScheme
                      .onSurfaceVariant
                      .withValues(alpha: 0.6),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A corner ribbon marking a build that is running on in-memory data.
class _DemoBadge extends StatelessWidget {
  const _DemoBadge({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        Positioned(
          right: 0,
          top: 0,
          child: IgnorePointer(
            child: Material(
              color: const Color(0xFFB26A00),
              borderRadius: const BorderRadius.only(
                bottomLeft: Radius.circular(10),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 5),
                child: Text(
                  'DEMO DATA',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                      ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
