import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../remote/input_ops.dart';
import '../remote/remote_input.dart';
import '../state/dongle_controller.dart';

/// Trackpad and live keyboard for the computer the dongle is plugged into.
class RemoteScreen extends ConsumerStatefulWidget {
  const RemoteScreen({super.key});

  @override
  ConsumerState<RemoteScreen> createState() => _RemoteScreenState();
}

class _RemoteScreenState extends ConsumerState<RemoteScreen> {
  late final RemoteInput _input;

  /// Sticky modifiers: apply to the next key, then clear (like iOS shift).
  int _mods = 0;

  // Keyboard capture: the field always holds this sentinel. Typing appends to
  // it and Backspace eats into it, so every change maps to a key press.
  static const _sentinel = '​​​​';
  final _field = TextEditingController(text: _sentinel);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _input = RemoteInput(ref.read(dongleProvider.notifier).sendInput);
    _resetField();
  }

  @override
  void dispose() {
    _input.dispose();
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _resetField() {
    _field.value = const TextEditingValue(
      text: _sentinel,
      selection: TextSelection.collapsed(offset: _sentinel.length),
    );
  }

  void _onTyped(String value) {
    if (value.length < _sentinel.length) {
      for (var i = 0; i < _sentinel.length - value.length; i++) {
        _input.key(HidKey.backspace, mods: _takeMods());
      }
    } else if (value.length > _sentinel.length) {
      final typed = value.substring(_sentinel.length);
      if (_mods != 0) {
        // Shortcut such as Cmd+C: send as key taps with the modifiers held.
        final mods = _takeMods();
        for (final c in typed.split('')) {
          _input.char(c, mods: mods);
        }
      } else {
        _input.text(typed);
      }
    }
    _resetField();
  }

  int _takeMods() {
    final m = _mods;
    if (m != 0) setState(() => _mods = 0);
    return m;
  }

  void _special(int keycode) {
    HapticFeedback.selectionClick();
    _input.key(keycode, mods: _takeMods());
  }

  void _toggleKeyboard() {
    if (_focus.hasFocus) {
      _focus.unfocus();
    } else {
      _resetField();
      _focus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final dongle = ref.watch(dongleProvider);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Remote'),
        actions: [
          IconButton(
            tooltip: 'Keyboard',
            icon: const Icon(Icons.keyboard),
            onPressed: dongle.canSend ? _toggleKeyboard : null,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (!dongle.canSend)
              Material(
                color: Colors.orange.withValues(alpha: 0.15),
                child: const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'Connect to a paired dongle to use the trackpad.',
                  ),
                ),
              ),
            // Offscreen field that receives the iOS keyboard's input.
            SizedBox(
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
            ),
            _KeyBar(
              mods: _mods,
              onToggleMod: (m) => setState(() => _mods ^= m),
              onKey: _special,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                child: _Trackpad(
                  input: _input,
                  enabled: dongle.canSend,
                  color: scheme.surfaceContainerHighest,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: _MouseButton(
                      input: _input,
                      button: MouseButton.left,
                      label: 'Left',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _MouseButton(
                      input: _input,
                      button: MouseButton.right,
                      label: 'Right',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One finger moves, two fingers scroll; quick taps click (two-finger tap = right click).
class _Trackpad extends StatefulWidget {
  final RemoteInput input;
  final bool enabled;
  final Color color;

  const _Trackpad({
    required this.input,
    required this.enabled,
    required this.color,
  });

  @override
  State<_Trackpad> createState() => _TrackpadState();
}

class _TrackpadState extends State<_Trackpad> {
  static const _tapMaxTime = Duration(milliseconds: 220);
  static const _tapMaxTravel = 10.0;

  final _pointers = <int, Offset>{};
  int _maxFingers = 0;
  double _travel = 0;
  DateTime? _gestureStart;

  void _down(PointerDownEvent e) {
    if (_pointers.isEmpty) {
      _gestureStart = DateTime.now();
      _maxFingers = 0;
      _travel = 0;
    }
    _pointers[e.pointer] = e.position;
    if (_pointers.length > _maxFingers) _maxFingers = _pointers.length;
  }

  void _move(PointerMoveEvent e) {
    if (!widget.enabled || !_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.position;
    _travel += e.delta.distance;
    if (_pointers.length == 1) {
      widget.input.move(e.delta.dx, e.delta.dy);
    } else if (_pointers.length == 2) {
      // Each finger reports its own delta; average them.
      widget.input.scroll(e.delta.dx / 2, e.delta.dy / 2);
    }
  }

  void _up(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.isNotEmpty || !widget.enabled) return;
    final quick =
        _gestureStart != null &&
        DateTime.now().difference(_gestureStart!) < _tapMaxTime;
    if (quick && _travel < _tapMaxTravel) {
      HapticFeedback.lightImpact();
      widget.input.click(
        _maxFingers >= 2 ? MouseButton.right : MouseButton.left,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: Container(
        decoration: BoxDecoration(
          color: widget.color,
          borderRadius: BorderRadius.circular(20),
        ),
        alignment: Alignment.center,
        child: Text(
          'Move with one finger · scroll with two\nTap to click · two-finger tap to right-click',
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).colorScheme.outline),
        ),
      ),
    );
  }
}

/// Hold to keep the button down (for dragging), like a laptop's physical buttons.
class _MouseButton extends StatefulWidget {
  final RemoteInput input;
  final int button;
  final String label;

  const _MouseButton({
    required this.input,
    required this.button,
    required this.label,
  });

  @override
  State<_MouseButton> createState() => _MouseButtonState();
}

class _MouseButtonState extends State<_MouseButton> {
  bool _down = false;

  void _set(bool down) {
    if (down == _down) return;
    setState(() => _down = down);
    if (down) HapticFeedback.lightImpact();
    widget.input.setButton(widget.button, down);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 80),
        height: 56,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _down ? scheme.primary : scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          widget.label,
          style: TextStyle(
            color: _down ? scheme.onPrimary : scheme.onSecondaryContainer,
          ),
        ),
      ),
    );
  }
}

class _KeyBar extends StatelessWidget {
  final int mods;
  final void Function(int mod) onToggleMod;
  final void Function(int keycode) onKey;

  const _KeyBar({
    required this.mods,
    required this.onToggleMod,
    required this.onKey,
  });

  @override
  Widget build(BuildContext context) {
    Widget mod(String label, int bit, String tooltip) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FilterChip(
        label: Text(label),
        tooltip: tooltip,
        selected: mods & bit != 0,
        showCheckmark: false,
        onSelected: (_) => onToggleMod(bit),
      ),
    );
    Widget key(String label, int code, {IconData? icon}) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ActionChip(
        label: icon == null
            ? Text(label)
            : Icon(icon, size: 18, semanticLabel: label),
        onPressed: () => onKey(code),
      ),
    );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          mod('⌘', HidMod.gui, 'Command'),
          mod('⌃', HidMod.ctrl, 'Control'),
          mod('⌥', HidMod.alt, 'Option'),
          mod('⇧', HidMod.shift, 'Shift'),
          const SizedBox(width: 6),
          key('esc', HidKey.escape),
          key('tab', HidKey.tab),
          key('Left', HidKey.left, icon: Icons.arrow_back),
          key('Up', HidKey.up, icon: Icons.arrow_upward),
          key('Down', HidKey.down, icon: Icons.arrow_downward),
          key('Right', HidKey.right, icon: Icons.arrow_forward),
          key('⌫', HidKey.backspace),
          key('del', HidKey.delete),
          key('↵', HidKey.enter),
          key('home', HidKey.home),
          key('end', HidKey.end),
          key('pg up', HidKey.pageUp),
          key('pg dn', HidKey.pageDown),
        ],
      ),
    );
  }
}
