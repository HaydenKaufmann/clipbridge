import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/layout_controller.dart';
import '../state/library_controller.dart';
import '../state/navigation.dart';
import '../theme/cb_theme.dart';
import '../widgets/walkthrough.dart';
import 'block_page.dart';
import 'edit/page_editor.dart';
import 'edit/theme_picker.dart';
import 'icons.dart';
import 'layout_repository.dart';
import 'model.dart';
import 'modules/remote_session.dart';
import 'shell_tab_bar.dart';
import 'templates.dart';

/// The tabs, built from the active layout's pages, and the bar that switches
/// them. DONGLE, always last, goes back to the dongle list. With more pages
/// than fit, the last slot opens a list of the rest.
///
/// Sensitive library categories lock again whenever the app is hidden, here
/// because any page (a list, a tool button) may have unlocked one.
class WorkspaceShell extends ConsumerStatefulWidget {
  /// Page tabs in the bar, before DONGLE.
  static const maxTabs = 5;

  const WorkspaceShell({super.key});

  @override
  ConsumerState<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends ConsumerState<WorkspaceShell> {
  late final _lifecycle = AppLifecycleListener(
    onHide: () => ref.read(unlockedCategoriesProvider.notifier).lockAll(),
  );

  @override
  void initState() {
    super.initState();
    _lifecycle; // start listening
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = ref.watch(activeLayoutProvider);
    final scheme = Theme.of(context).colorScheme;
    return switch (layout) {
      AsyncValue(value: final stored?) when stored.layout.pages.isNotEmpty => _Shell(
        stored: stored,
      ),
      AsyncValue(value: final stored?) => _Broken(stored: stored),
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

/// A layout that couldn't be read, or has no pages: say so, and offer to
/// start it again from Classic (the only thing that overwrites it).
class _Broken extends ConsumerWidget {
  final StoredLayout stored;

  const _Broken({required this.stored});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                stored.unreadable
                    ? 'Couldn\'t read the layout "${stored.layout.name}".'
                    : 'The layout "${stored.layout.name}" has no pages.',
                textAlign: TextAlign.center,
                style: CbType.mono(14, scheme.onSurface),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () async {
                  final classic = await ref.read(templateLoaderProvider)(LayoutTemplate.classic);
                  await ref
                      .read(layoutsProvider.notifier)
                      .save(stored.id, classic.copyWith(name: stored.layout.name));
                },
                child: const Text('RESET TO CLASSIC'),
              ),
              TextButton(
                onPressed: ref.read(shellOpenProvider.notifier).close,
                child: const Text('back to your dongles'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Shell extends ConsumerWidget {
  final StoredLayout stored;

  const _Shell({required this.stored});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pages = stored.layout.pages;
    final editing = ref.watch(editModeProvider);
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
                        BlockPage(
                          key: ValueKey(p.id),
                          page: p,
                          active: i == index,
                          editing: editing && i == index
                              ? pageEditing(context, ref, stored.id, p)
                              : null,
                        ),
                    ],
                  ),
                ),
                // The walkthrough points at SEND CLIPBOARD and the history.
                if (!editing && page.blocks.any((b) => b.module == 'send_clipboard'))
                  const WalkthroughCard(),
              ],
            ),
          ),
          if (editing && !keyboardUp) _EditToolbar(layoutId: stored.id, page: page),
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
              // Hold a page's tab to edit that page.
              onLongPress: (i) {
                if (i >= inBar.length) return;
                unawaited(HapticFeedback.mediumImpact());
                open(inBar[i]);
                ref.read(editModeProvider.notifier).set(true);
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

/// Edit mode's bar above the tabs: undo, this page's settings, a new page,
/// and done.
class _EditToolbar extends ConsumerWidget {
  final int layoutId;
  final PageSpec page;

  const _EditToolbar({required this.layoutId, required this.page});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final canUndo = ref.watch(canUndoProvider);
    // The bar's colour says "editing"; the label is for screen readers.
    // Compact buttons so it fits a 320 pt wide phone.
    return Semantics(
      container: true,
      label: 'Editing ${page.title.toLowerCase()}',
      child: Material(
        color: scheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
          child: IconButtonTheme(
            data: const IconButtonThemeData(
              style: ButtonStyle(visualDensity: VisualDensity.compact),
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Undo',
                  color: scheme.onPrimaryContainer,
                  onPressed: canUndo
                      ? () => ref.read(layoutsProvider.notifier).undo(layoutId)
                      : null,
                  icon: const Icon(Icons.undo),
                ),
                IconButton(
                  tooltip: 'Theme',
                  color: scheme.onPrimaryContainer,
                  onPressed: () => editTheme(context, layoutId),
                  icon: const Icon(Icons.palette_outlined),
                ),
                IconButton(
                  tooltip: 'Page settings',
                  color: scheme.onPrimaryContainer,
                  onPressed: () => editPageSettings(context, ref, layoutId, page),
                  icon: const Icon(Icons.tune),
                ),
                IconButton(
                  tooltip: 'Add a page',
                  color: scheme.onPrimaryContainer,
                  onPressed: () => addPage(context, ref, layoutId, page),
                  icon: const Icon(Icons.add_box_outlined),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => ref.read(editModeProvider.notifier).set(false),
                  child: const Text('DONE'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
