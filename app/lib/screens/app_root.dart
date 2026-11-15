import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/dongle_controller.dart';
import '../state/navigation.dart';
import 'app_shell.dart';
import 'dongles_screen.dart';
import '../workspace/workspace_shell.dart';

/// Switches between the dongle list and the tabs. The app opens on the list and
/// moves to the tabs, on REMOTE, as soon as a paired dongle is connected.
///
/// Both stay built so that dialogs started on one (pairing) outlive the switch.
class AppRoot extends ConsumerWidget {
  const AppRoot({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(shellOpenProvider);
    ref.listen(dongleProvider.select((s) => s.canSend), (was, now) {
      if (now && was != true && !ref.read(shellOpenProvider)) {
        ref.read(shellOpenProvider.notifier).open();
      }
    });

    return PopScope(
      canPop: !open,
      // Back from the tabs goes to the dongle list, not out of the app.
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ref.read(shellOpenProvider.notifier).close();
      },
      child: IndexedStack(
        index: open ? 1 : 0,
        children: [
          const DonglesScreen(),
          if (ref.watch(useBlockShellProvider)) const WorkspaceShell() else const AppShell(),
        ],
      ),
    );
  }
}
