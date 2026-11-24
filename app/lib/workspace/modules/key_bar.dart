import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../remote/input_ops.dart';
import '../../theme/cb_theme.dart';
import 'remote_session.dart';

/// A sticky modifier on the key bar.
typedef BarMod = ({String id, String label, int bit, String name});

/// A key the bar taps, with the modifiers that are on.
typedef BarKey = ({String id, String label, int code, String name, IconData? icon});

/// A scrolling row of sticky modifiers and keys with no character. Modifiers
/// stay on for the next key sent from anywhere (this bar or the live keyboard).
class KeyBar extends ConsumerWidget {
  /// The modifiers and keys shown, in order. Defaults to all of them.
  final List<BarMod> mods;
  final List<BarKey> keys;
  final EdgeInsets padding;

  const KeyBar({
    super.key,
    this.mods = allMods,
    this.keys = allKeys,
    this.padding = const EdgeInsets.fromLTRB(20, 0, 14, 12),
  });

  static const List<BarMod> allMods = [
    (id: 'cmd', label: '⌘', bit: HidMod.gui, name: 'Command'),
    (id: 'ctrl', label: '⌃', bit: HidMod.ctrl, name: 'Control'),
    (id: 'alt', label: '⌥', bit: HidMod.alt, name: 'Option'),
    (id: 'shift', label: '⇧', bit: HidMod.shift, name: 'Shift'),
  ];

  static const List<BarKey> allKeys = [
    (id: 'esc', label: 'esc', code: HidKey.escape, name: 'Escape', icon: null),
    (id: 'tab', label: 'tab', code: HidKey.tab, name: 'Tab', icon: null),
    (id: 'left', label: 'Left', code: HidKey.left, name: 'Left arrow', icon: Icons.arrow_back),
    (id: 'up', label: 'Up', code: HidKey.up, name: 'Up arrow', icon: Icons.arrow_upward),
    (id: 'down', label: 'Down', code: HidKey.down, name: 'Down arrow', icon: Icons.arrow_downward),
    (
      id: 'right',
      label: 'Right',
      code: HidKey.right,
      name: 'Right arrow',
      icon: Icons.arrow_forward,
    ),
    (id: 'delete', label: '⌫', code: HidKey.backspace, name: 'Backspace', icon: null),
    (id: 'fwd-delete', label: 'del', code: HidKey.delete, name: 'Forward delete', icon: null),
    (id: 'return', label: '↵', code: HidKey.enter, name: 'Return', icon: null),
    (id: 'home', label: 'home', code: HidKey.home, name: 'Home', icon: null),
    (id: 'end', label: 'end', code: HidKey.end, name: 'End', icon: null),
    (id: 'page-up', label: 'pg up', code: HidKey.pageUp, name: 'Page up', icon: null),
    (id: 'page-down', label: 'pg dn', code: HidKey.pageDown, name: 'Page down', icon: null),
  ];

  /// The modifiers with these ids, in the given order; unknown ids are skipped.
  static List<BarMod> modsById(Iterable<String> ids) => [
    for (final id in ids) ...allMods.where((m) => m.id == id),
  ];

  /// The keys with these ids (names from `Keys.special`), in the given order.
  static List<BarKey> keysById(Iterable<String> ids) => [
    for (final id in ids) ...allKeys.where((k) => k.id == id),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(stickyModsProvider);
    final sticky = ref.read(stickyModsProvider.notifier);

    void tap(int code) {
      unawaited(HapticFeedback.selectionClick());
      ref.read(remoteInputProvider).key(code, mods: sticky.take());
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: Row(
        children: [
          for (final m in mods)
            KeyBarChip(
              tooltip: '${m.name}, applies to the next key',
              pressed: on & m.bit != 0,
              onTap: () => sticky.toggle(m.bit),
              child: Text(m.label),
            ),
          if (mods.isNotEmpty && keys.isNotEmpty) const SizedBox(width: 6),
          for (final k in keys)
            KeyBarChip(
              tooltip: k.name,
              onTap: () => tap(k.code),
              child: k.icon == null ? Text(k.label) : Icon(k.icon),
            ),
        ],
      ),
    );
  }
}

/// One key on the bar. [pressed] is null for plain keys, or whether a toggle is on.
class KeyBarChip extends StatelessWidget {
  final Widget child;
  final String tooltip;
  final VoidCallback onTap;
  final bool? pressed;

  const KeyBarChip({
    super.key,
    required this.child,
    required this.tooltip,
    required this.onTap,
    this.pressed,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final on = pressed ?? false;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          toggled: pressed,
          label: tooltip,
          excludeSemantics: true,
          child: Material(
            color: on ? scheme.primaryContainer : CbColors.card(scheme),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
              side: BorderSide(color: on ? scheme.primary : scheme.outlineVariant),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minWidth: 44),
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.center,
                child: DefaultTextStyle(
                  style: CbType.mono(
                    pressed == null ? 12 : 16,
                    on
                        ? scheme.onPrimaryContainer
                        : pressed == null
                        ? scheme.onSurfaceVariant
                        : scheme.onSurface,
                  ),
                  child: IconTheme(
                    data: IconThemeData(size: 18, color: scheme.onSurfaceVariant),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
