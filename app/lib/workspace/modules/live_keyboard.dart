import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../remote/input_ops.dart';
import '../../state/dongle_controller.dart';
import '../../widgets/cb_widgets.dart';
import 'remote_session.dart';

/// The invisible field that receives the iOS keyboard and types each key on
/// the computer. Shows the keyboard while [liveKeyboardProvider] is true.
///
/// Mount exactly one per page that offers the keyboard; it takes 1 pt of height.
class LiveKeyboardCapture extends ConsumerStatefulWidget {
  const LiveKeyboardCapture({super.key});

  @override
  ConsumerState<LiveKeyboardCapture> createState() => _LiveKeyboardCaptureState();
}

class _LiveKeyboardCaptureState extends ConsumerState<LiveKeyboardCapture> {
  // The field always holds this sentinel. Typing appends to it and Backspace
  // eats into it, so every change maps to a key press.
  static const _sentinel = '\u200B\u200B\u200B\u200B'; // four zero-width spaces
  final _field = TextEditingController(text: _sentinel);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
    _resetField();
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// iOS can hide the keyboard on its own (swipe down, another field); keep the flag in step.
  void _onFocus() {
    final open = ref.read(liveKeyboardProvider);
    if (open != _focus.hasFocus) ref.read(liveKeyboardProvider.notifier).set(_focus.hasFocus);
  }

  void _resetField() {
    _field.value = const TextEditingValue(
      text: _sentinel,
      selection: TextSelection.collapsed(offset: _sentinel.length),
    );
  }

  void _onTyped(String value) {
    final input = ref.read(remoteInputProvider);
    final sticky = ref.read(stickyModsProvider.notifier);
    if (value.length < _sentinel.length) {
      for (var i = 0; i < _sentinel.length - value.length; i++) {
        input.key(HidKey.backspace, mods: sticky.take());
      }
    } else if (value.length > _sentinel.length) {
      final typed = value.substring(_sentinel.length);
      final mods = sticky.take();
      if (mods != 0) {
        // Shortcut such as Cmd+C: send as key taps with the modifiers held.
        for (final c in typed.split('')) {
          input.char(c, mods: mods);
        }
      } else {
        input.text(typed);
      }
    }
    _resetField();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(liveKeyboardProvider, (_, open) {
      if (open && !_focus.hasFocus) {
        _resetField();
        _focus.requestFocus();
      } else if (!open && _focus.hasFocus) {
        _focus.unfocus();
      }
    });
    return SizedBox(
      height: 1,
      child: Opacity(
        opacity: 0,
        child: TextField(
          controller: _field,
          focusNode: _focus,
          onChanged: _onTyped,
          autocorrect: false,
          enableSuggestions: false,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          textCapitalization: TextCapitalization.none,
          keyboardType: TextInputType.multiline,
          maxLines: null,
          enableInteractiveSelection: false,
        ),
      ),
    );
  }
}

/// The square header button that shows and hides the live keyboard.
class LiveKeyboardButton extends ConsumerWidget {
  const LiveKeyboardButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canSend = ref.watch(dongleProvider.select((s) => s.canSend));
    final open = ref.watch(liveKeyboardProvider);
    final scheme = Theme.of(context).colorScheme;
    return SquareIconButton(
      tooltip: open ? 'Hide keyboard' : 'Show keyboard',
      onPressed: canSend ? ref.read(liveKeyboardProvider.notifier).toggle : null,
      child: Icon(Icons.keyboard_outlined, color: canSend ? scheme.primary : scheme.outlineVariant),
    );
  }
}
