import 'dart:async';

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../home/pixel_icons.dart';
import '../splash/pixel_logo.dart';
import '../theme/cb_theme.dart';

/// Runs [builder] with an animation value from 0 to 1: once, or over and
/// over with [repeat]. With iOS Reduce Motion it draws [still] instead.
class Animated extends StatefulWidget {
  final Duration duration;
  final bool repeat;
  final double still;
  final Widget Function(BuildContext context, double t) builder;

  const Animated({
    super.key,
    required this.duration,
    this.repeat = false,
    this.still = 1,
    required this.builder,
  });

  @override
  State<Animated> createState() => _AnimatedState();
}

class _AnimatedState extends State<Animated> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: widget.duration);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _c
        ..stop()
        ..value = widget.still;
    } else if (!_c.isAnimating && _c.value < 1) {
      unawaited(widget.repeat ? _c.repeat() : _c.forward());
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AnimatedBuilder(animation: _c, builder: (context, _) => widget.builder(context, _c.value));
}

/// Children that slide up and fade in one after another.
class StaggerIn extends StatelessWidget {
  final List<Widget> children;
  final Duration each;

  const StaggerIn({
    super.key,
    required this.children,
    this.each = const Duration(milliseconds: 90),
  });

  @override
  Widget build(BuildContext context) {
    final total = each * (children.length + 4);
    return Animated(
      duration: total,
      builder: (context, t) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, child) in children.indexed)
            Builder(
              builder: (context) {
                final start = i / (children.length + 4);
                final p = Curves.easeOutCubic.transform(((t - start) * 3).clamp(0.0, 1.0));
                return Opacity(
                  opacity: p,
                  child: Transform.translate(offset: Offset(0, 16 * (1 - p)), child: child),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// The CLIP / BRIDGE logo, its pixels lighting up in a scattered order.
class LogoReveal extends StatelessWidget {
  final double cell;
  const LogoReveal({super.key, this.cell = 9});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Animated(
      duration: const Duration(milliseconds: 1600),
      builder: (context, t) => CustomPaint(
        size: Size(PixelLogo.width * cell, PixelLogo.height * cell),
        painter: _LogoPainter(t, cell, scheme.primary, CbColors.grid(scheme)),
      ),
    );
  }
}

class _LogoPainter extends CustomPainter {
  final double t;
  final double cell;
  final Color on;
  final Color off;
  _LogoPainter(this.t, this.cell, this.on, this.off);

  static final _cells = PixelLogo.cells();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (final (i, (x, y)) in _cells.indexed) {
      // A fixed scatter, so every frame agrees on which pixel comes when.
      final at = ((i * 7919) % _cells.length) / _cells.length * 0.7;
      final p = ((t - at) / 0.3).clamp(0.0, 1.0);
      paint.color = Color.lerp(off, on, p)!;
      final inset = cell * 0.1 + (1 - p) * cell * 0.25;
      canvas.drawRect(
        Rect.fromLTWH(x * cell + inset, y * cell + inset, cell - 2 * inset, cell - 2 * inset),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LogoPainter old) => old.t != t || old.on != on;
}

/// 12 × 12 pixel art drawn from rows of `#` and `.`.
class Glyph extends StatelessWidget {
  final List<String> rows;
  final double size;
  final Color color;
  const Glyph(this.rows, {super.key, required this.size, required this.color});

  static const phone = [
    '...######...',
    '..#......#..',
    '..#.####.#..',
    '..#.#..#.#..',
    '..#.#..#.#..',
    '..#.#..#.#..',
    '..#.#..#.#..',
    '..#.####.#..',
    '..#......#..',
    '..#..##..#..',
    '...######...',
    '............',
  ];

  static const computer = [
    '############',
    '#..........#',
    '#..........#',
    '#..........#',
    '#..........#',
    '#..........#',
    '############',
    '.....##.....',
    '.....##.....',
    '...######...',
    '............',
    '............',
  ];

  static const lock = [
    '............',
    '....####....',
    '...#....#...',
    '...#....#...',
    '..########..',
    '..########..',
    '..###..###..',
    '..###..###..',
    '..########..',
    '..########..',
    '............',
    '............',
  ];

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _GlyphPainter(rows, color));
}

class _GlyphPainter extends CustomPainter {
  final List<String> rows;
  final Color color;
  _GlyphPainter(this.rows, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / 12;
    final paint = Paint()..color = color;
    for (var y = 0; y < rows.length; y++) {
      for (var x = 0; x < rows[y].length; x++) {
        if (rows[y][x] == '#') {
          canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell, cell), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.color != color || old.rows != rows;
}

/// Phone → dongle → computer, with a locked packet travelling across:
/// Bluetooth (encrypted), then USB.
class FlowArt extends StatelessWidget {
  const FlowArt({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Animated(
      duration: const Duration(milliseconds: 2800),
      repeat: true,
      still: 0.25,
      builder: (context, t) => LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          const icon = 52.0;
          final xs = [0.0, (w - icon) / 2, w - icon];
          // 0–0.45 phone → dongle, 0.5–0.95 dongle → computer.
          final leg = t < 0.5 ? 0 : 1;
          final p = Curves.easeInOut.transform(((t - leg * 0.5) / 0.45).clamp(0.0, 1.0));
          final packetX = xs[leg] + icon / 2 + (xs[leg + 1] - xs[leg]) * p - 9;
          Widget node(Widget art, String label) => SizedBox(
            width: icon + 24,
            child: Column(
              children: [
                art,
                const SizedBox(height: 6),
                Text(label, style: CbType.mono(11, scheme.onSurfaceVariant)),
              ],
            ),
          );
          return SizedBox(
            height: 120,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final i in [0, 1])
                  Positioned(
                    left: xs[i] + icon,
                    width: xs[i + 1] - xs[i] - icon,
                    top: icon / 2,
                    child: Column(
                      children: [
                        _Dashes(color: scheme.outlineVariant),
                        const SizedBox(height: 18),
                        Text(
                          i == 0 ? 'Bluetooth\nencrypted' : 'USB',
                          textAlign: TextAlign.center,
                          style: CbType.mono(10, scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                Positioned(
                  left: xs[0] - 12,
                  child: node(Glyph(Glyph.phone, size: icon, color: scheme.primary), 'phone'),
                ),
                Positioned(
                  left: xs[1] - 12,
                  child: node(PixelIcon('dongle', size: icon, color: scheme.secondary), 'dongle'),
                ),
                Positioned(
                  left: xs[2] - 12,
                  child: node(
                    Glyph(Glyph.computer, size: icon, color: scheme.tertiary),
                    'computer',
                  ),
                ),
                if (t < 0.95)
                  Positioned(
                    left: packetX,
                    top: icon / 2 - 9,
                    child: Opacity(
                      opacity: math.sin(p * math.pi).clamp(0.0, 1.0),
                      child: Glyph(Glyph.lock, size: 18, color: scheme.primary),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Dashes extends StatelessWidget {
  final Color color;
  const _Dashes({required this.color});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        for (var i = 0; i < (box.maxWidth / 10).floor(); i++)
          Container(width: 4, height: 2, color: color),
      ],
    ),
  );
}

/// Without the agent the dongle types, letter by letter; with it, text and
/// images land on the clipboard at once.
class AgentArt extends StatelessWidget {
  const AgentArt({super.key});

  static const _typed = 'Hello from my phone';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget card(String title, Color accent, Widget body) => Expanded(
      child: Container(
        height: 112,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: CbColors.card(scheme),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: accent),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: CbType.heading(context, 11, scheme.onSurface)),
            const SizedBox(height: 8),
            Expanded(child: body),
          ],
        ),
      ),
    );
    return Animated(
      duration: const Duration(milliseconds: 3200),
      repeat: true,
      still: 0.7,
      builder: (context, t) {
        final shown = (_typed.length * (t / 0.8).clamp(0.0, 1.0)).floor();
        final cursor = (t * 8).floor().isEven ? '▌' : ' ';
        final pop = Curves.elasticOut.transform(((t - 0.1) / 0.3).clamp(0.0, 1.0));
        return Row(
          children: [
            card(
              'WITHOUT',
              scheme.outlineVariant,
              Text(
                '${_typed.substring(0, shown)}$cursor',
                style: CbType.mono(12, scheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: 10),
            card(
              'WITH THE AGENT',
              scheme.primary,
              Transform.scale(
                scale: 0.6 + 0.4 * pop,
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    PixelIcon('clipboard', size: 34, color: scheme.primary),
                    const SizedBox(width: 8),
                    Icon(Icons.image_outlined, color: scheme.secondary, size: 26),
                    const SizedBox(width: 4),
                    Icon(Icons.translate, color: scheme.tertiary, size: 22),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
