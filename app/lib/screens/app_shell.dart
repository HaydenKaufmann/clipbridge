import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/cb_theme.dart';
import '../widgets/walkthrough.dart';
import 'clipboard_screen.dart';
import 'dongle_screen.dart';
import 'library_screen.dart';
import 'remote_screen.dart';

/// Which bottom tab is showing; screens switch it (the status card opens DONGLE).
final selectedTabProvider = NotifierProvider<SelectedTab, int>(SelectedTab.new);

class SelectedTab extends Notifier<int> {
  static const clipboard = 0, library = 1, remote = 2, dongle = 3;

  @override
  int build() => clipboard;

  void select(int tab) => state = tab;
}

/// The three tabs and the bar that switches them.
class AppShell extends ConsumerWidget {
  const AppShell({super.key});

  static const _tabs = [
    (Icons.content_paste_outlined, 'CLIPBOARD', 'Send your clipboard and history'),
    (Icons.bookmarks_outlined, 'LIBRARY', 'Saved text, shortcuts and macros'),
    (Icons.desktop_mac_outlined, 'REMOTE', 'Trackpad and keyboard'),
    (Icons.usb_rounded, 'DONGLE', 'Pairing, status and log'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(selectedTabProvider);
    final scheme = Theme.of(context).colorScheme;
    // The bar would sit behind the keyboard anyway; dropping it lets the
    // screen above use the whole space.
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;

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
                    index: tab,
                    children: const [
                      ClipboardScreen(),
                      LibraryScreen(),
                      RemoteScreen(),
                      DongleScreen(),
                    ],
                  ),
                ),
                if (tab == SelectedTab.clipboard) const WalkthroughCard(),
              ],
            ),
          ),
          if (!keyboardUp)
            _TabBar(
              selected: tab,
              tabs: _tabs,
              onSelect: (i) {
                if (i != tab) unawaited(HapticFeedback.selectionClick());
                ref.read(selectedTabProvider.notifier).select(i);
              },
            ),
        ],
      ),
    );
  }
}

class _TabBar extends StatelessWidget {
  final int selected;
  final List<(IconData, String, String)> tabs;
  final void Function(int) onSelect;

  const _TabBar({required this.selected, required this.tabs, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: Row(
            children: [
              for (final (i, (icon, label, hint)) in tabs.indexed)
                Expanded(
                  child: _Tab(
                    icon: icon,
                    label: label,
                    hint: hint,
                    index: i,
                    count: tabs.length,
                    selected: i == selected,
                    onTap: () => onSelect(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  final IconData icon;
  final String label;
  final String hint;
  final int index;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  const _Tab({
    required this.icon,
    required this.label,
    required this.hint,
    required this.index,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    return Tooltip(
      message: hint,
      child: Semantics(
        button: true,
        selected: selected,
        label: '${label.toLowerCase()} tab, ${index + 1} of $count',
        hint: hint,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: selected ? 20 : 0,
                  height: 3,
                  decoration: BoxDecoration(
                    color: color,
                    boxShadow: selected ? CbColors.glow(scheme, blur: 8, alpha: 0.6) : null,
                  ),
                ),
                const SizedBox(height: 8),
                Icon(icon, size: 22, color: color),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label, style: CbType.pixel(10, color)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
