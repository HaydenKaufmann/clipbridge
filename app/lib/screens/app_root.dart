import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../home/app_screen.dart';
import '../home/apps.dart';
import '../home/home_screen.dart';
import '../store/extension_store.dart';
import '../welcome/welcome.dart';
import '../welcome/welcome_screen.dart';
import '../widgets/pairing_flow.dart';

/// The app opens on the home screen, after the welcome the first time.
/// Apps (Dongles among them) open over it.
class AppRoot extends ConsumerStatefulWidget {
  const AppRoot({super.key});

  @override
  ConsumerState<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends ConsumerState<AppRoot> {
  @override
  Widget build(BuildContext context) {
    final seen = ref.watch(welcomeProvider);
    final Widget child = switch (seen) {
      AsyncData(value: false) => WelcomeScreen(
        key: const ValueKey('welcome'),
        onDone: (action) async {
          await ref.read(welcomeProvider.notifier).finish();
          // Once the home screen is up, so what opens sits over it.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(runWelcomeAction(context, ref, action));
          });
        },
      ),
      AsyncLoading() => const SizedBox.shrink(key: ValueKey('loading')),
      _ => const HomeScreen(key: ValueKey('home')),
    };
    return AnimatedSwitcher(duration: const Duration(milliseconds: 350), child: child);
  }
}

/// Does what the user picked at the end of the welcome.
Future<void> runWelcomeAction(BuildContext context, WidgetRef ref, WelcomeAction action) async {
  switch (action) {
    case WelcomeAction.pair:
      await runPairingFlow(context, ref);
    case WelcomeAction.agent:
      final installed = await ref.read(installedExtensionsProvider.future);
      if (!context.mounted) return;
      final setup = installed.any((e) => e.id == 'computer-setup');
      await openApp(context, setup ? 'computer-setup' : AppIds.store);
    case WelcomeAction.chat:
      await openApp(context, AppIds.chat);
    case WelcomeAction.home:
      break;
  }
}
