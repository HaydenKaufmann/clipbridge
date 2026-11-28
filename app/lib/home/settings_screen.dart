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
import '../workspace/edit/layouts_screen.dart';
import '../workspace/edit/theme_picker.dart';
import 'app_screen.dart';
import 'apps.dart';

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
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      leading: Icon(icon, color: color ?? scheme.primary),
      title: Text(title, style: color == null ? null : TextStyle(color: color)),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: onTap == null ? null : Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
      onTap: onTap,
    );

    Widget section(String text, List<Widget> rows) => LabelledSection(
      label: text,
      child: BlockGroup(children: rows),
    );

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'SETTINGS',
                actions: [HelpButton(onPressed: () => _showHelp(context))],
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  children: [
                    section('Home screen', [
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
                    ]),
                    section('Extensions', [
                      item(
                        Icons.storefront_outlined,
                        'Store',
                        installed == 0 ? 'nothing installed yet' : '$installed installed',
                        () => openApp(context, AppIds.store),
                      ),
                    ]),
                    section('Help', [
                      item(
                        Icons.waving_hand_outlined,
                        'Welcome tour',
                        'what ClipBridge does, the agent, and where your data goes',
                        () => replayWelcome(context, ref),
                      ),
                    ]),
                    section('Clipboard', [
                      item(
                        Icons.delete_sweep_outlined,
                        'Clear history',
                        'the library stays',
                        () => _confirmClear(context, ref),
                        color: scheme.error,
                      ),
                    ]),
                    section('About', [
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
                    ]),
                    const SizedBox(height: 24),
                    Center(
                      child: Text(
                        'CLIPBRIDGE',
                        style: CbType.heading(context, 11, scheme.onSurfaceVariant),
                      ),
                    ),
                    const SizedBox(height: 4),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showHelp(BuildContext context) => unawaited(
    showHelpSheet(
      context,
      title: 'SETTINGS',
      tips: const [
        (
          Icons.palette_outlined,
          'Theme changes the colours and heading font of the layout in use.',
        ),
        (
          Icons.layers_outlined,
          'Layouts are whole home screens. Give each dongle its own from Dongles › ⋯.',
        ),
        (Icons.touch_app_outlined, 'To move or remove tiles, hold the home screen.'),
      ],
    ),
  );
}

/// Shows the welcome again, and its one-off hints.
Future<void> replayWelcome(BuildContext context, WidgetRef ref) async {
  await ref.read(hintsSeenProvider.notifier).reset();
  if (!context.mounted) return;
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (ctx) => WelcomeScreen(onDone: () => Navigator.pop(ctx)),
    ),
  );
}
