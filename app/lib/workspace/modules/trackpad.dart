import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../remote/input_ops.dart';
import '../../remote/remote_input.dart';
import '../../state/dongle_controller.dart';
import '../../theme/cb_theme.dart';
import 'remote_session.dart';

/// One finger moves, two fingers scroll; quick taps click (two-finger tap = right click).
/// Fills whatever space it's given. Inert (the trail still lights) until a
/// paired dongle is connected.
class Trackpad extends ConsumerWidget {
  const Trackpad({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => TrackpadSurface(
    input: ref.watch(remoteInputProvider),
    enabled: ref.watch(dongleProvider.select((s) => s.canSend)),
  );
}

class TrackpadSurface extends StatefulWidget {
  final RemoteInput input;
  final bool enabled;

  const TrackpadSurface({super.key, required this.input, required this.enabled});

  @override
  State<TrackpadSurface> createState() => _TrackpadState();
}

/// How many trackpad gestures this phone has made, so the gesture legend
/// shows while someone is learning it and then steps aside behind a "?".
class TrackpadTips {
  static const key = 'trackpad.gestures';

  /// Gestures before the legend hides by itself.
  static const learnedAfter = 25;

  static final uses = ValueNotifier<int?>(null);

  static Future<void> load() async {
    if (uses.value != null) return;
    uses.value = (await SharedPreferences.getInstance()).getInt(key) ?? 0;
  }

  static void count() {
    final n = uses.value;
    if (n == null || n >= learnedAfter) return;
    uses.value = n + 1;
    unawaited(SharedPreferences.getInstance().then((p) => p.setInt(key, n + 1)));
  }

  static bool get learned => (uses.value ?? 0) >= learnedAfter;
}

class _TrackpadState extends State<TrackpadSurface> with SingleTickerProviderStateMixin {
  static const _tapMaxTime = Duration(milliseconds: 220);
  static const _tapMaxTravel = 10.0;

  /// The legend opened with "?" after it has hidden itself.
  bool _legendOpen = false;
  bool _counted = false;

  @override
  void initState() {
    super.initState();
    unawaited(TrackpadTips.load());
  }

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
      _counted = false;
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
    if (!_counted) {
      _counted = true;
      TrackpadTips.count();
    }
    final quick = _gestureStart != null && DateTime.now().difference(_gestureStart!) < _tapMaxTime;
    if (quick && _travel < _tapMaxTravel) {
      unawaited(HapticFeedback.lightImpact());
      widget.input.click(_maxFingers >= 2 ? MouseButton.right : MouseButton.left);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final surface = Semantics(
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
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    // The legend only where it fits (not on a small home widget). It sits
    // over the surface without taking touches; the "?" sits beside the
    // surface in the stack, so tapping it never clicks the computer.
    return LayoutBuilder(
      builder: (context, box) {
        final fits = box.maxWidth >= 260 && box.maxHeight >= 160;
        return ValueListenableBuilder<int?>(
          valueListenable: TrackpadTips.uses,
          builder: (context, uses, _) {
            if (uses == null || !fits) return surface;
            final learned = TrackpadTips.learned;
            final showLegend = !learned || _legendOpen;
            return Stack(
              children: [
                Positioned.fill(child: surface),
                if (showLegend)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 12,
                    child: IgnorePointer(child: _Legend(scheme: scheme)),
                  ),
                if (learned)
                  Positioned(
                    top: 0,
                    right: 0,
                    child: Semantics(
                      button: true,
                      label: _legendOpen ? 'Hide gestures' : 'Show gestures',
                      excludeSemantics: true,
                      onTap: () => setState(() => _legendOpen = !_legendOpen),
                      // A raw listener: the home widget claims every touch
                      // for the trackpad, which would beat a tap recogniser.
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerUp: (_) => setState(() => _legendOpen = !_legendOpen),
                        child: SizedBox.square(
                          dimension: 44,
                          child: Center(
                            child: Container(
                              width: 22,
                              height: 22,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: _legendOpen
                                    ? scheme.primaryContainer
                                    : CbColors.card(scheme),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: scheme.outlineVariant),
                              ),
                              child: Text(
                                _legendOpen ? '×' : '?',
                                style: CbType.button(12, scheme.onSurfaceVariant),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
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
