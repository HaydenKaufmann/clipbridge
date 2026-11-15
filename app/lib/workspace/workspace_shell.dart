import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../screens/app_shell.dart';
import '../state/navigation.dart';
import '../widgets/walkthrough.dart';
import 'block_page.dart';
import 'icons.dart';
import 'model.dart';
import 'modules/remote_session.dart';
import 'templates.dart';

/// Draw the tabs from the active layout instead of the fixed screens. Off by
/// default until layouts are stored; turn it on with
/// `flutter run --dart-define=CB_BLOCK_SHELL=true`.
final useBlockShellProvider = Provider<bool>((_) => const bool.fromEnvironment('CB_BLOCK_SHELL'));

/// The layout the shell draws. For now always the Classic template; once
/// layouts are stored it's the connected dongle's layout, or the default.
final activeLayoutProvider = FutureProvider<Layout>((_) => LayoutTemplate.classic.load());

/// The tabs, built from the active layout's pages, and the bar that switches
/// them. DONGLE, always last, goes back to the dongle list. With more pages
/// than fit, the last slot opens a list of the rest.
class WorkspaceShell extends ConsumerWidget {
  /// Page tabs in the bar, before DONGLE.
  static const maxTabs = 5;

  const WorkspaceShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = ref.watch(activeLayoutProvider);
    final scheme = Theme.of(context).colorScheme;
    return switch (layout) {
      AsyncData(:final value) when value.pages.isNotEmpty => _Shell(layout: value),
      AsyncError(:final error) => Material(
        color: scheme.surface,
        child: Center(child: Text('Couldn\'t load your layout: $error')),
      ),
      _ => Material(
        color: scheme.surface,
        child: const Center(child: CircularProgressIndicator()),
      ),
    };
  }
}

class _Shell extends ConsumerWidget {
  final Layout layout;

  const _Shell({required this.layout});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pages = layout.pages;
    final selectedId = ref.watch(selectedPageProvider);
    final index = switch (pages.indexWhere((p) => p.id == selectedId)) {
      -1 => 0,
      final i => i,
    };
    final page = pages[index];
    final scheme = Theme.of(context).colorScheme;
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;

    // Tabs: the pages that fit, a MORE tab for the rest, then DONGLE.
    final overflow = pages.length > WorkspaceShell.maxTabs;
    final inBar = overflow ? pages.take(WorkspaceShell.maxTabs - 1).toList() : pages;
    final tabs = [
      for (final p in inBar) (BlockIcons.of(p.icon), p.title, 'Open ${p.title.toLowerCase()}'),
      if (overflow) (Icons.more_horiz, 'MORE', 'The rest of your pages'),
      (Icons.usb_rounded, 'DONGLE', 'Back to your dongles'),
    ];
    final selectedTab = index < inBar.length ? index : inBar.length; // MORE when off the bar

    void open(PageSpec p) {
      if (p.id != page.id) {
        unawaited(HapticFeedback.selectionClick());
        // The live keyboard belongs to the page that showed it.
        ref.read(liveKeyboardProvider.notifier).set(false);
      }
      ref.read(selectedPageProvider.notifier).select(p.id);
    }

    return Material(
      color: scheme.surface,
      child: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                MediaQuery.removePadding(
                  context: context,
                  removeBottom: !keyboardUp,
                  child: IndexedStack(
                    index: index,
                    children: [
                      for (final (i, p) in pages.indexed)
                        BlockPage(key: ValueKey(p.id), page: p, active: i == index),
                    ],
                  ),
                ),
                // The walkthrough points at SEND CLIPBOARD and the history.
                if (page.blocks.any((b) => b.module == 'send_clipboard')) const WalkthroughCard(),
              ],
            ),
          ),
          if (!keyboardUp)
            ShellTabBar(
              selected: selectedTab,
              tabs: tabs,
              onSelect: (i) {
                if (i < inBar.length) return open(inBar[i]);
                if (overflow && i == inBar.length) {
                  unawaited(_showMore(context, pages.sublist(inBar.length), page, open));
                  return;
                }
                unawaited(HapticFeedback.selectionClick());
                ref.read(shellOpenProvider.notifier).close();
              },
            ),
        ],
      ),
    );
  }

  Future<void> _showMore(
    BuildContext context,
    List<PageSpec> rest,
    PageSpec current,
    void Function(PageSpec) open,
  ) => showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final p in rest)
            ListTile(
              leading: Icon(BlockIcons.of(p.icon)),
              title: Text(p.title),
              selected: p.id == current.id,
              onTap: () {
                Navigator.pop(ctx);
                open(p);
              },
            ),
        ],
      ),
    ),
  );
}
