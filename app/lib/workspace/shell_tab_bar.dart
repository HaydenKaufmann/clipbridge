import 'package:flutter/material.dart';

import '../theme/cb_theme.dart';

/// The bottom bar: one tab per (icon, label, hint), with a glowing marker on the selected one.
class ShellTabBar extends StatelessWidget {
  final int selected;
  final List<(IconData, String, String)> tabs;
  final void Function(int) onSelect;

  /// Holding a tab; null where holding does nothing.
  final void Function(int)? onLongPress;

  const ShellTabBar({
    super.key,
    required this.selected,
    required this.tabs,
    required this.onSelect,
    this.onLongPress,
  });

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
                    onLongPress: onLongPress == null ? null : () => onLongPress!(i),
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
  final VoidCallback? onLongPress;

  const _Tab({
    required this.icon,
    required this.label,
    required this.hint,
    required this.index,
    required this.count,
    required this.selected,
    required this.onTap,
    this.onLongPress,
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
          onLongPress: onLongPress,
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
                  child: Text(label, style: CbType.heading(context, 10, color)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
