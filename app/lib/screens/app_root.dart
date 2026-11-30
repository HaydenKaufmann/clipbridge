import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../home/home_screen.dart';
import '../share/import_review.dart';
import '../store/extension_store.dart';
import '../welcome/welcome.dart';
import '../welcome/welcome_screen.dart';

/// The app opens on the home screen, after the welcome the first time.
/// Apps (Dongles among them) open over it.
class AppRoot extends ConsumerWidget {
  const AppRoot({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Installed at launch, not when home opens: the welcome's checklist
    // opens Computer Setup before home is ever shown.
    ref.listen(defaultExtensionsProvider, (_, _) {});
    final Widget child = switch (ref.watch(welcomeProvider)) {
      AsyncData(value: false) => WelcomeScreen(
        key: const ValueKey('welcome'),
        onDone: () => ref.read(welcomeProvider.notifier).finish(),
      ),
      AsyncLoading() => const SizedBox.shrink(key: ValueKey('loading')),
      _ => const IncomingFileHost(key: ValueKey('home'), child: HomeScreen()),
    };
    return AnimatedSwitcher(duration: const Duration(milliseconds: 350), child: child);
  }
}
