import 'package:flutter/material.dart';

import '../library/macro_step.dart';
import '../theme/cb_theme.dart';
import 'cb_widgets.dart';

/// Picks a key and its modifiers, e.g. ⌘⇧4.
class KeyPicker extends StatefulWidget {
  final KeyStep? value;
  final ValueChanged<KeyStep?> onChanged;

  const KeyPicker({super.key, required this.value, required this.onChanged});

  @override
  State<KeyPicker> createState() => _KeyPickerState();
}

class _KeyPickerState extends State<KeyPicker> {
  static const _specials = [
    'return', 'esc', 'tab', 'space', 'delete', 'fwd-delete', //
    'left', 'right', 'up', 'down', 'home', 'end', 'page-up', 'page-down',
    'f1', 'f2', 'f3', 'f4', 'f5', 'f6', 'f7', 'f8', 'f9', 'f10', 'f11', 'f12',
  ];

  late final _char = TextEditingController(text: _charOf(widget.value));
  late int _mods = widget.value?.mods ?? 0;
  late String? _key = widget.value?.key;

  static String _charOf(KeyStep? s) => s != null && s.key.length == 1 ? s.key : '';

  @override
  void dispose() {
    _char.dispose();
    super.dispose();
  }

  void _emit() =>
      widget.onChanged(_key != null && Keys.isValid(_key!) ? KeyStep(_key!, mods: _mods) : null);

  void _setKey(String? key) {
    setState(() => _key = key);
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final preview = _key != null && Keys.isValid(_key!)
        ? KeyStep(_key!, mods: _mods).label
        : '${Keys.modLabel(_mods)}…';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 64,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: CbColors.inset(scheme),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Semantics(
            label: 'Shortcut',
            value: preview,
            child: Text(preview, style: CbType.mono(26, scheme.primary, weight: FontWeight.w700)),
          ),
        ),
        const SizedBox(height: 14),
        const SectionLabel('Hold'),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final (bit, sym, name) in Keys.modOrder)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: bit == Keys.modOrder.last.$1 ? 0 : 6),
                  child: KeyChip(
                    label: sym,
                    tooltip: name,
                    selected: _mods & bit != 0,
                    big: true,
                    onTap: () {
                      setState(() => _mods ^= bit);
                      _emit();
                    },
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        const SectionLabel('Then press'),
        const SizedBox(height: 8),
        TextField(
          controller: _char,
          maxLength: 1,
          textAlign: TextAlign.center,
          autocorrect: false,
          enableSuggestions: false,
          style: CbType.mono(18, scheme.onSurface),
          decoration: const InputDecoration(
            hintText: 'a letter, number or symbol',
            counterText: '',
          ),
          onChanged: (v) {
            // Letters as lowercase: Shift is a modifier you choose above.
            final c = v.toLowerCase();
            if (c != v) _char.text = c;
            _setKey(c.isEmpty ? null : c);
          },
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final k in _specials)
              KeyChip(
                label: Keys.label(k),
                tooltip: k,
                selected: _key == k,
                onTap: () {
                  _char.clear();
                  _setKey(k);
                },
              ),
          ],
        ),
      ],
    );
  }
}

/// A square key-cap chip: pressed = primaryContainer.
class KeyChip extends StatelessWidget {
  final String label;
  final String tooltip;
  final bool selected;
  final bool big;
  final VoidCallback onTap;

  const KeyChip({
    super.key,
    required this.label,
    required this.tooltip,
    required this.selected,
    required this.onTap,
    this.big = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        selected: selected,
        label: tooltip,
        excludeSemantics: true,
        child: Material(
          color: selected ? scheme.primaryContainer : CbColors.card(scheme),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(color: selected ? scheme.primary : scheme.outlineVariant),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minWidth: 44),
              height: big ? 48 : 40,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              // widthFactor 1: as wide as the label in a Wrap, full width when stretched.
              child: Center(
                widthFactor: 1,
                child: Text(
                  label,
                  style: CbType.mono(
                    big ? 18 : 13,
                    selected ? scheme.onPrimaryContainer : scheme.onSurface,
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

/// Opens a [KeyPicker] in a sheet; returns the chosen key, or null if dismissed.
Future<KeyStep?> pickKey(BuildContext context, {KeyStep? initial}) {
  KeyStep? chosen = initial;
  return showModalBottomSheet<KeyStep>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(ctx).viewInsets.bottom + 16),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              KeyPicker(value: initial, onChanged: (k) => chosen = k),
              const SizedBox(height: 16),
              FilledButton(onPressed: () => Navigator.pop(ctx, chosen), child: const Text('DONE')),
            ],
          ),
        ),
      ),
    ),
  );
}
