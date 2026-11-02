import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../remote/input_ops.dart';
import '../remote/remote_input.dart';
import '../state/dongle_controller.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';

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
    _focus.addListener(() => setState(() {})); // keyboard button's tooltip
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
    unawaited(HapticFeedback.selectionClick());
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

  void _showHelp() => showHelpSheet(
    context,
    title: 'REMOTE',
    tips: const [
      (Icons.pan_tool_alt_outlined, 'Drag one finger to move the pointer, two fingers to scroll.'),
      (Icons.touch_app_outlined, 'Tap to click. Tap with two fingers to right-click.'),
      (Icons.mouse_outlined, 'Hold LEFT while you drag on the pad to select or move things.'),
      (
        Icons.keyboard_outlined,
        'The keyboard button types live on your computer. Tap ⌘ ⌃ ⌥ ⇧ first for shortcuts like ⌘C.',
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final dongle = ref.watch(dongleProvider);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScreenHeader(
              title: 'REMOTE',
              actions: [
                SquareIconButton(
                  tooltip: _focus.hasFocus ? 'Hide keyboard' : 'Show keyboard',
                  onPressed: dongle.canSend ? _toggleKeyboard : null,
                  child: Icon(
                    Icons.keyboard_outlined,
                    color: dongle.canSend ? scheme.primary : scheme.outlineVariant,
                  ),
                ),
                HelpButton(onPressed: _showHelp),
              ],
            ),
            if (!dongle.canSend)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: CbColors.card(scheme),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: scheme.tertiary),
                  ),
                  child: Text(
                    'Connect to a paired dongle to use the trackpad.',
                    style: CbType.mono(13, scheme.onSurface),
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
            _KeyBar(mods: _mods, onToggleMod: (m) => setState(() => _mods ^= m), onKey: _special),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                child: _Trackpad(input: _input, enabled: dongle.canSend),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              child: Row(
                children: [
                  Expanded(
                    child: _MouseButton(input: _input, button: MouseButton.left, label: 'LEFT'),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _MouseButton(input: _input, button: MouseButton.right, label: 'RIGHT'),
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

  const _Trackpad({required this.input, required this.enabled});

  @override
  State<_Trackpad> createState() => _TrackpadState();
}

class _TrackpadState extends State<_Trackpad> with SingleTickerProviderStateMixin {
  static const _tapMaxTime = Duration(milliseconds: 220);
  static const _tapMaxTravel = 10.0;

  final _pointers = <int, Offset>{};
  int _maxFingers = 0;
  double _travel = 0;
  DateTime? _gestureStart;

  final _trail = _Trail();
  late final Ticker _ticker = createTicker((t) {
    _trail.tick(t);
    if (_trail.cells.isEmpty) _ticker.stop();
  });

  @override
  void dispose() {
    _ticker.dispose();
    _trail.dispose();
    super.dispose();
  }

  /// Lights the cells along the finger's path, so fast swipes don't skip any.
  void _light(Offset from, Offset to) {
    if (!_ticker.isActive) {
      _trail.now = Duration.zero;
      unawaited(_ticker.start());
    }
    final steps = ((to - from).distance / (_Trail.cell / 2)).ceil().clamp(1, 64);
    for (var i = 0; i <= steps; i++) {
      _trail.light(Offset.lerp(from, to, i / steps)!);
    }
  }

  void _down(PointerDownEvent e) {
    if (_pointers.isEmpty) {
      _gestureStart = DateTime.now();
      _maxFingers = 0;
      _travel = 0;
    }
    _pointers[e.pointer] = e.position;
    if (_pointers.length > _maxFingers) _maxFingers = _pointers.length;
    _light(e.localPosition, e.localPosition);
  }

  void _move(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _light(e.localPosition - e.localDelta, e.localPosition);
    if (!widget.enabled) return;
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
    final quick = _gestureStart != null && DateTime.now().difference(_gestureStart!) < _tapMaxTime;
    if (quick && _travel < _tapMaxTravel) {
      unawaited(HapticFeedback.lightImpact());
      widget.input.click(_maxFingers >= 2 ? MouseButton.right : MouseButton.left);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Trackpad',
      hint: 'Drag to move, tap to click, two fingers to scroll or right-click',
      child: Listener(
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: CbColors.inset(scheme),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: CustomPaint(
            painter: _GridPainter(
              line: CbColors.grid(scheme),
              lit: scheme.primary,
              glow: scheme.brightness == Brightness.dark,
              trail: _trail,
            ),
            child: Stack(
              children: [
                Positioned(left: 12, right: 12, bottom: 12, child: _Legend(scheme: scheme)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Grid cells the finger has passed over, and when; each fades out on its own.
class _Trail extends ChangeNotifier {
  static const cell = 18.0;
  static const fade = Duration(milliseconds: 700);

  final cells = <(int, int), Duration>{};
  Duration now = Duration.zero;

  void light(Offset p) {
    if (p.dx < 0 || p.dy < 0) return;
    cells[((p.dx / cell).floor(), (p.dy / cell).floor())] = now;
    notifyListeners();
  }

  void tick(Duration t) {
    now = t;
    cells.removeWhere((_, lit) => t - lit > fade);
    notifyListeners();
  }
}

class _GridPainter extends CustomPainter {
  final Color line;
  final Color lit;
  final bool glow;
  final _Trail trail;

  _GridPainter({required this.line, required this.lit, required this.glow, required this.trail})
    : super(repaint: trail);

  @override
  void paint(Canvas canvas, Size size) {
    const step = _Trail.cell;
    final paint = Paint()
      ..color = line
      ..strokeWidth = 1;
    for (var x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }

    final fadeMs = _Trail.fade.inMilliseconds;
    for (final MapEntry(key: (cx, cy), value: at) in trail.cells.entries) {
      final age = (trail.now - at).inMilliseconds.clamp(0, fadeMs) / fadeMs;
      final alpha = Curves.easeIn.transform(1 - age);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(cx * step, cy * step, step, step).deflate(2),
        const Radius.circular(3),
      );
      if (glow) {
        canvas.drawRRect(
          rect,
          Paint()
            ..color = lit.withValues(alpha: alpha * 0.5)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
        );
      }
      canvas.drawRRect(rect, Paint()..color = lit.withValues(alpha: alpha * 0.85));
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) =>
      old.line != line || old.lit != lit || old.glow != glow || old.trail != trail;
}

class _Legend extends StatelessWidget {
  final ColorScheme scheme;

  const _Legend({required this.scheme});

  @override
  Widget build(BuildContext context) {
    Widget item(String gesture, String action) => Expanded(
      child: Row(
        children: [
          Text(gesture, style: CbType.mono(12, scheme.primary, weight: FontWeight.w700)),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              action,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: CbType.mono(12, scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
    return ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: CbColors.card(scheme).withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Column(
          children: [
            Row(children: [item('1×drag', 'move'), item('tap', 'click')]),
            const SizedBox(height: 6),
            Row(children: [item('2×drag', 'scroll'), item('2×tap', 'right click')]),
          ],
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

  const _MouseButton({required this.input, required this.button, required this.label});

  @override
  State<_MouseButton> createState() => _MouseButtonState();
}

class _MouseButtonState extends State<_MouseButton> {
  bool _down = false;

  void _set(bool down) {
    if (down == _down) return;
    setState(() => _down = down);
    if (down) unawaited(HapticFeedback.lightImpact());
    widget.input.setButton(widget.button, down);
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
            style: CbType.pixel(14, _down ? scheme.onPrimaryContainer : scheme.onSurface),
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

  const _KeyBar({required this.mods, required this.onToggleMod, required this.onKey});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    Widget chip({
      required Widget child,
      required String tooltip,
      required VoidCallback onTap,
      bool? pressed,
    }) {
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

    Widget mod(String label, int bit, String name) => chip(
      tooltip: '$name, applies to the next key',
      pressed: mods & bit != 0,
      onTap: () => onToggleMod(bit),
      child: Text(label),
    );
    Widget key(String label, int code, String name, {IconData? icon}) => chip(
      tooltip: name,
      onTap: () => onKey(code),
      child: icon == null ? Text(label) : Icon(icon),
    );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 0, 14, 12),
      child: Row(
        children: [
          mod('⌘', HidMod.gui, 'Command'),
          mod('⌃', HidMod.ctrl, 'Control'),
          mod('⌥', HidMod.alt, 'Option'),
          mod('⇧', HidMod.shift, 'Shift'),
          const SizedBox(width: 6),
          key('esc', HidKey.escape, 'Escape'),
          key('tab', HidKey.tab, 'Tab'),
          key('Left', HidKey.left, 'Left arrow', icon: Icons.arrow_back),
          key('Up', HidKey.up, 'Up arrow', icon: Icons.arrow_upward),
          key('Down', HidKey.down, 'Down arrow', icon: Icons.arrow_downward),
          key('Right', HidKey.right, 'Right arrow', icon: Icons.arrow_forward),
          key('⌫', HidKey.backspace, 'Backspace'),
          key('del', HidKey.delete, 'Forward delete'),
          key('↵', HidKey.enter, 'Return'),
          key('home', HidKey.home, 'Home'),
          key('end', HidKey.end, 'End'),
          key('pg up', HidKey.pageUp, 'Page up'),
          key('pg dn', HidKey.pageDown, 'Page down'),
        ],
      ),
    );
  }
}
