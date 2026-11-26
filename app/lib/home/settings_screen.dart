import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/history_controller.dart';
import '../state/layout_controller.dart';
import '../store/extension_store.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import '../welcome/welcome.dart';
import '../welcome/welcome_screen.dart';
import '../widgets/walkthrough.dart';
import '../screens/app_root.dart' show runWelcomeAction;
import '../workspace/edit/layouts_screen.dart';
import '../workspace/edit/theme_picker.dart';
import 'app_screen.dart';
import 'apps.dart';
import 'home_screen.dart';

/// The Settings app: the home screen and its theme, layouts, extensions,
/// history, and the licences.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _confirmClear(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('CLEAR HISTORY?'),
        content: const Text('Deletes everything in history. The library isn\'t touched.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('CLEAR')),
        ],
      ),
    );
    if (ok == true) await ref.read(historyProvider.notifier).clear();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final layoutId = ref.watch(activeLayoutProvider).value?.id;
    final installed = ref.watch(installedExtensionsProvider).value?.length ?? 0;

    Widget item(
      IconData icon,
      String title,
      String? subtitle,
      VoidCallback? onTap, {
      Color? color,
    }) => ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      leading: Icon(icon, color: color ?? scheme.primary),
      title: Text(title, style: color == null ? null : TextStyle(color: color)),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: onTap == null ? null : Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
      onTap: onTap,
    );

    Widget label(String text) =>
        Padding(padding: const EdgeInsets.fromLTRB(20, 18, 20, 4), child: SectionLabel(text));

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ScreenHeader(title: 'SETTINGS'),
            Expanded(
              child: ListView(
                children: [
                  label('Home screen'),
                  item(
                    Icons.dashboard_customize_outlined,
                    'Edit Home Screen',
                    'move, resize, add and remove apps',
                    () {
                      ref.read(homeEditingProvider.notifier).set(true);
                      unawaited(Navigator.of(context).maybePop());
                    },
                  ),
                  item(
                    Icons.palette_outlined,
                    'Theme',
                    'colours, light or dark, heading font',
                    layoutId == null ? null : () => editTheme(context, layoutId),
                  ),
                  item(
                    Icons.layers_outlined,
                    'Layouts',
                    'more home screens: one per dongle if you like',
                    () => openLayouts(context),
                  ),
                  label('Extensions'),
                  item(
                    Icons.storefront_outlined,
                    'Store',
                    installed == 0 ? 'nothing installed yet' : '$installed installed',
                    () => openApp(context, AppIds.store),
                  ),
                  label('Help'),
                  item(
                    Icons.waving_hand_outlined,
                    'Welcome tour',
                    'what ClipBridge does, the agent, and where your data goes',
                    () => replayWelcome(context, ref),
                  ),
                  label('Clipboard'),
                  item(Icons.school_outlined, 'Replay the walkthrough', null, () {
                    ref.read(walkthroughProvider.notifier).start();
                    unawaited(openApp(context, AppIds.clipboard));
                  }),
                  item(
                    Icons.delete_sweep_outlined,
                    'Clear history',
                    'the library stays',
                    () => _confirmClear(context, ref),
                    color: scheme.error,
                  ),
                  label('About'),
                  item(
                    Icons.description_outlined,
                    'Open-source licences',
                    null,
                    () => showLicensePage(
                      context: context,
                      applicationName: 'ClipBridge',
                      applicationIcon: const Padding(
                        padding: EdgeInsets.all(12),
                        child: GliderMark(size: 36),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Center(
                    child: Text(
                      'CLIPBRIDGE',
                      style: CbType.heading(context, 11, scheme.onSurfaceVariant),
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows the welcome again, and its one-off hints; then does what was chosen.
Future<void> replayWelcome(BuildContext context, WidgetRef ref) async {
  await ref.read(hintsSeenProvider.notifier).reset();
  if (!context.mounted) return;
  final action = await Navigator.of(context).push<WelcomeAction>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (ctx) => WelcomeScreen(onDone: (a) => Navigator.pop(ctx, a)),
    ),
  );
  if (action != null && context.mounted) await runWelcomeAction(context, ref, action);
}
