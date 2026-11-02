import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'life_grid.dart';
import 'pixel_font.dart';
import 'pixel_logo.dart';

/// Launch animation: a Game of Life soup that a wave sweeps through,
/// settling the cells into "CLIP / BRIDGE". Tap to skip.
class LifeSplash extends StatefulWidget {
  final VoidCallback onDone;

  /// For tests: a fixed seed makes the animation deterministic.
  final Random? random;

  /// A line at the bottom (e.g. the author's name), drawn in the logo's pixel
  /// font and revealed left to right as the logo forms. Letters and spaces only.
  final String? credit;

  const LifeSplash({super.key, required this.onDone, this.random, this.credit});

  /// Columns across the screen; the 35-cell-wide logo needs a little margin.
  static const columns = 40;

  /// Life runs freely, then a wave from the centre turns cells into the logo.
  static const lifePhase = Duration(milliseconds: 1050);
  static const wavePhase = Duration(milliseconds: 550);
  static const total = Duration(milliseconds: 2100);
  static const generation = Duration(milliseconds: 85);

  /// The credit starts appearing once the wave has drawn the middle of the logo,
  /// sweeping left to right; each block fades in over [creditBlockFade].
  static const creditFadeIn = Duration(milliseconds: 1200);
  static const creditSweep = Duration(milliseconds: 350);
  static const creditBlockFade = Duration(milliseconds: 200);

  /// Credit blocks are this fraction of a logo cell.
  static const creditScale = 0.42;

  /// How visible a credit block is at time [t], 0 → 1, for a block at
  /// [xFraction] (0 = left edge, 1 = right edge) of the credit.
  static double creditReveal(Duration t, double xFraction) {
    final start = creditFadeIn.inMicroseconds + xFraction * creditSweep.inMicroseconds;
    final p = (t.inMicroseconds - start) / creditBlockFade.inMicroseconds;
    return Curves.easeOut.transform(p.clamp(0.0, 1.0));
  }

  @override
  State<LifeSplash> createState() => _LifeSplashState();
}

class _LifeSplashState extends State<LifeSplash> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  final _frame = ValueNotifier<int>(0);

  LifeGrid? _grid;
  late Float32List _brightness; // per cell, eased towards 0 or 1 every frame
  late Set<int> _logo;
  late Float32List _waveDelay; // seconds after lifePhase when the wave reaches a cell
  int _generations = 0;
  Duration _last = Duration.zero;
  bool _done = false;

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _setUp(int cols, int rows) {
    final grid = LifeGrid(cols, rows)..seedRandom(widget.random ?? Random(), density: 0.32);
    _grid = grid;
    _brightness = Float32List(cols * rows);
    _logo = PixelLogo.centredIn(cols, rows);

    // The wave spreads from the centre; nearer cells settle first.
    final cx = (cols - 1) / 2, cy = (rows - 1) / 2;
    final maxDist = sqrt(cx * cx + cy * cy);
    final waveSeconds = LifeSplash.wavePhase.inMicroseconds / 1e6;
    _waveDelay = Float32List(cols * rows);
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < cols; x++) {
        final d = sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy));
        _waveDelay[y * cols + x] = d / maxDist * waveSeconds;
      }
    }
    _ticker.start();
  }

  void _finish() {
    if (_done) return;
    _done = true;
    _ticker.stop();
    widget.onDone();
  }

  void _onTick(Duration elapsed) {
    final grid = _grid!;
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;

    // Keep evolving the whole time: cells the wave hasn't reached yet stay alive.
    final due = elapsed.inMicroseconds ~/ LifeSplash.generation.inMicroseconds;
    while (_generations < due) {
      grid.step();
      _generations++;
    }

    final sinceWave = (elapsed - LifeSplash.lifePhase).inMicroseconds / 1e6;
    // Turning on is quick; turning off leaves a short trail.
    final on = min(1.0, dt * 22), off = min(1.0, dt * 9);
    for (var i = 0; i < _brightness.length; i++) {
      final reached = sinceWave >= _waveDelay[i];
      final target = reached ? (_logo.contains(i) ? 1.0 : 0.0) : (grid.aliveAt(i) ? 1.0 : 0.0);
      final b = _brightness[i];
      _brightness[i] = b + (target - b) * (target > b ? on : off);
    }
    _frame.value++;

    if (elapsed >= LifeSplash.total) _finish();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _finish,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final cell = constraints.maxWidth / LifeSplash.columns;
            final rows = max(PixelLogo.height + 2, (constraints.maxHeight / cell).floor());
            if (_grid == null) _setUp(LifeSplash.columns, rows);
            final credit = widget.credit;
            return Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(
                  painter: _LifePainter(
                    grid: _grid!,
                    brightness: _brightness,
                    cell: cell,
                    // Centre the grid vertically in the leftover space.
                    top: (constraints.maxHeight - rows * cell) / 2,
                    color: scheme.primary,
                    repaint: _frame,
                  ),
                ),
                if (credit != null)
                  Semantics(
                    label: credit,
                    child: CustomPaint(
                      painter: _CreditPainter(
                        text: credit,
                        // Same blocks as the logo, smaller, and never wider than the screen.
                        cell: min(
                          cell * LifeSplash.creditScale,
                          (constraints.maxWidth - 2 * cell) / PixelFont.width(credit),
                        ),
                        // Clear of the home indicator.
                        bottom: constraints.maxHeight - MediaQuery.paddingOf(context).bottom - 28,
                        color: scheme.onSurfaceVariant,
                        elapsed: () => _last,
                        repaint: _frame,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _LifePainter extends CustomPainter {
  final LifeGrid grid;
  final Float32List brightness;
  final double cell;
  final double top;
  final Color color;

  _LifePainter({
    required this.grid,
    required this.brightness,
    required this.cell,
    required this.top,
    required this.color,
    required Listenable repaint,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    final inset = cell * 0.1;
    final radius = Radius.circular(cell * 0.22);
    for (var i = 0; i < brightness.length; i++) {
      final b = brightness[i];
      if (b < 0.02) continue;
      final x = (i % grid.cols) * cell, y = top + (i ~/ grid.cols) * cell;
      paint.color = color.withValues(alpha: b);
      canvas.drawRRect(
        RRect.fromLTRBR(x + inset, y + inset, x + cell - inset, y + cell - inset, radius),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LifePainter old) =>
      old.color != color || old.cell != cell || old.grid != grid || old.top != top;
}

/// The credit line in the logo's pixel font, revealed left to right.
class _CreditPainter extends CustomPainter {
  final String text;
  final double cell;
  final double bottom; // y of the credit's baseline
  final Color color;
  final Duration Function() elapsed;
  final List<(int, int)> _cells;
  final int _width;

  _CreditPainter({
    required this.text,
    required this.cell,
    required this.bottom,
    required this.color,
    required this.elapsed,
    required Listenable repaint,
  }) : _cells = PixelFont.cells(text),
       _width = PixelFont.width(text),
       super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final t = elapsed();
    final left = (size.width - _width * cell) / 2;
    final top = bottom - PixelFont.glyphHeight * cell;
    final paint = Paint();
    final inset = cell * 0.1;
    final radius = Radius.circular(cell * 0.22);
    for (final (x, y) in _cells) {
      final b = LifeSplash.creditReveal(t, _width <= 1 ? 0 : x / (_width - 1));
      if (b < 0.02) continue;
      paint.color = color.withValues(alpha: color.a * b);
      final px = left + x * cell, py = top + y * cell;
      canvas.drawRRect(
        RRect.fromLTRBR(px + inset, py + inset, px + cell - inset, py + cell - inset, radius),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_CreditPainter old) =>
      old.text != text || old.cell != cell || old.bottom != bottom || old.color != color;
}
