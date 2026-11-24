import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../remote/input_ops.dart';
import '../../theme/cb_theme.dart';
import 'remote_session.dart';

/// LEFT and RIGHT side by side, like a laptop's buttons under the trackpad.
class MouseButtons extends StatelessWidget {
  const MouseButtons({super.key});

  @override
  Widget build(BuildContext context) => const Row(
    children: [
      Expanded(
        child: MouseButtonPad(button: MouseButton.left, label: 'LEFT'),
      ),
      SizedBox(width: 10),
      Expanded(
        child: MouseButtonPad(button: MouseButton.right, label: 'RIGHT'),
      ),
    ],
  );
}

/// Hold to keep the button down (for dragging), like a laptop's physical buttons.
class MouseButtonPad extends ConsumerStatefulWidget {
  final int button;
  final String label;

  const MouseButtonPad({super.key, required this.button, required this.label});

  @override
  ConsumerState<MouseButtonPad> createState() => _MouseButtonState();
}

class _MouseButtonState extends ConsumerState<MouseButtonPad> {
  bool _down = false;

  void _set(bool down) {
    if (down == _down) return;
    setState(() => _down = down);
    if (down) unawaited(HapticFeedback.lightImpact());
    ref.read(remoteInputProvider).setButton(widget.button, down);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '${widget.label.toLowerCase()} mouse button',
      hint: 'Hold to drag',
      excludeSemantics: true,
      child: Listener(
        onPointerDown: (_) => _set(true),
        onPointerUp: (_) => _set(false),
        onPointerCancel: (_) => _set(false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 80),
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _down ? scheme.primaryContainer : CbColors.card(scheme),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: _down ? scheme.primary : scheme.outlineVariant),
            boxShadow: _down ? CbColors.glow(scheme) : null,
          ),
          child: Text(
            widget.label,
            style: CbType.heading(
              context,
              14,
              _down ? scheme.onPrimaryContainer : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}
