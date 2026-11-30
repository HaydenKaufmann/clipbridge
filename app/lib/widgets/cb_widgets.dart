import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/cb_theme.dart';

/// The Game of Life glider, the app's mark.
class GliderMark extends StatelessWidget {
  final double size;
  final Color? color;

  const GliderMark({super.key, this.size = 24, this.color});

  static const cells = [(1, 0), (2, 1), (0, 2), (1, 2), (2, 2)];

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    final cell = size / 3;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          children: [
            for (final (x, y) in cells)
              Positioned(
                left: x * cell,
                top: y * cell,
                child: Container(
                  width: cell * 0.85,
                  height: cell * 0.85,
                  decoration: BoxDecoration(
                    color: c,
                    borderRadius: BorderRadius.circular(cell * 0.18),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A screen's title row: pixel title (optionally with the glider) and square buttons.
class ScreenHeader extends StatelessWidget {
  final String title;
  final bool showMark;
  final Widget? leading;
  final List<Widget> actions;

  const ScreenHeader({
    super.key,
    required this.title,
    this.showMark = false,
    this.leading,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Row(
        children: [
          if (leading case final l?) ...[l, const SizedBox(width: 12)],
          if (showMark) ...[const GliderMark(), const SizedBox(width: 10)],
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: CbType.heading(context, 20, scheme.onSurface)),
            ),
          ),
          for (final (i, a) in actions.indexed) ...[if (i > 0) const SizedBox(width: 8), a],
        ],
      ),
    );
  }
}

/// A 44 × 44 bordered square button with a tooltip, for header actions.
class SquareIconButton extends StatelessWidget {
  final Widget child;
  final String tooltip;
  final VoidCallback? onPressed;

  const SquareIconButton({super.key, required this.child, required this.tooltip, this.onPressed});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: Material(
          color: CbColors.card(scheme),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(color: scheme.outlineVariant),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onPressed,
            child: SizedBox.square(
              dimension: 44,
              child: Center(
                child: IconTheme(
                  data: IconThemeData(color: scheme.primary, size: 22),
                  child: ExcludeSemantics(child: child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The button that opens a screen's help: says HELP rather than a lone "?",
/// which read as unclear on its own.
class HelpButton extends StatelessWidget {
  final VoidCallback onPressed;

  const HelpButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'Help and tips',
      child: Semantics(
        button: true,
        label: 'Help and tips',
        excludeSemantics: true,
        child: Material(
          color: CbColors.card(scheme),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(color: scheme.outlineVariant),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onPressed,
            child: SizedBox(
              height: 44,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.help_outline, size: 16, color: scheme.primary),
                    const SizedBox(width: 6),
                    Text('HELP', style: CbType.button(11, scheme.primary)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small uppercase pixel label above a group.
class SectionLabel extends StatelessWidget {
  final String text;

  const SectionLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      text.toUpperCase(),
      style: CbType.heading(context, 12, Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// A framed block, as app pages draw theirs: card colour, a thin border,
/// small corners. [highlight] draws the border in the primary colour and
/// [borderColor] in any other (a status tone, say); with [onTap] the whole
/// block is a button.
class BlockCard extends StatelessWidget {
  final Widget child;
  final bool highlight;
  final Color? borderColor;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  const BlockCard({
    super.key,
    required this.child,
    this.highlight = false,
    this.borderColor,
    this.padding = const EdgeInsets.all(14),
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(color: borderColor ?? (highlight ? scheme.primary : scheme.outlineVariant)),
    );
    return Material(
      color: CbColors.card(scheme),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? Padding(padding: padding, child: child)
          : InkWell(
              onTap: onTap,
              child: Padding(padding: padding, child: child),
            ),
    );
  }
}

/// A sunken box inside a block: a log, a list of facts, a placeholder.
class InsetBox extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const InsetBox({super.key, required this.child, this.padding = const EdgeInsets.all(12)});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: CbColors.inset(scheme),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: child,
    );
  }
}

/// The filled button that confirms something destructive (delete, forget,
/// clear, uninstall): drawn in the error colour.
class DangerButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;

  const DangerButton({super.key, required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FilledButton(
      style: FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError),
      onPressed: onPressed,
      child: Text(label),
    );
  }
}

/// Rows (usually [ListTile]s) in one framed block, with a line between each,
/// as a settings-style list draws a section.
class BlockGroup extends StatelessWidget {
  final List<Widget> children;

  const BlockGroup({super.key, required this.children});

  @override
  Widget build(BuildContext context) => BlockCard(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, c) in children.indexed) ...[if (i > 0) const Divider(height: 1), c],
      ],
    ),
  );
}

/// A labelled section of a screen: its [SectionLabel] and what's under it.
class LabelledSection extends StatelessWidget {
  final String label;
  final Widget child;

  /// Beside the label, e.g. a small text button.
  final Widget? trailing;

  const LabelledSection({super.key, required this.label, required this.child, this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (trailing case final t?)
          Row(
            children: [
              Expanded(child: SectionLabel(label)),
              t,
            ],
          )
        else
          SectionLabel(label),
        const SizedBox(height: 8),
        child,
      ],
    ),
  );
}

/// An icon and a line of text, as in a block's tips or empty state.
class TipRow extends StatelessWidget {
  final IconData icon;
  final String text;

  const TipRow(this.icon, this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: CbType.prose(12, scheme.onSurfaceVariant))),
        ],
      ),
    );
  }
}

/// The "> grep …" search box with a SEARCH label.
class SearchField extends StatelessWidget {
  final String hint;
  final TextEditingController controller;
  final bool searching;
  final void Function(String) onChanged;
  final VoidCallback onClear;

  const SearchField({
    super.key,
    required this.hint,
    required this.controller,
    required this.searching,
    required this.onChanged,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionLabel('Search'),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          onChanged: onChanged,
          textInputAction: TextInputAction.search,
          style: CbType.mono(14, scheme.onSurface),
          decoration: InputDecoration(
            hintText: hint,
            prefixIcon: Padding(
              padding: const EdgeInsets.only(left: 12, right: 8),
              child: Text('>', style: CbType.mono(15, scheme.primary)),
            ),
            prefixIconConstraints: const BoxConstraints(),
            suffixIcon: searching
                ? IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: onClear,
                  )
                : null,
          ),
        ),
      ],
    );
  }
}

/// The faint dot grid behind screens. The dots line up with the screen, not
/// with this widget, so two grids that meet (an app's header and its page)
/// join without a seam, and every screen's dots sit in the same places.
class CellBackground extends SingleChildRenderObjectWidget {
  final double spacing;

  const CellBackground({super.key, required Widget super.child, this.spacing = 14});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderDotGrid(color: CbColors.grid(Theme.of(context).colorScheme), spacing: spacing);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderDotGrid)
        ..color = CbColors.grid(Theme.of(context).colorScheme)
        ..spacing = spacing;
}

class _RenderDotGrid extends RenderProxyBox {
  _RenderDotGrid({required Color color, required double spacing})
    : _color = color, // ignore: prefer_initializing_formals
      _spacing = spacing; // ignore: prefer_initializing_formals

  Color _color;
  set color(Color v) {
    if (v == _color) return;
    _color = v;
    markNeedsPaint();
  }

  double _spacing;
  set spacing(double v) {
    if (v == _spacing) return;
    _spacing = v;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // Where this box's corner is on screen, so the grid can be shifted to
    // the screen's grid: dots at spacing/2 + n*spacing from its top left.
    final origin = localToGlobal(Offset.zero);
    double first(double at) {
      final phase = (_spacing / 2 - at) % _spacing;
      return phase < 0 ? phase + _spacing : phase;
    }

    final paint = Paint()..color = _color;
    final canvas = context.canvas;
    for (var y = first(origin.dy); y < size.height; y += _spacing) {
      for (var x = first(origin.dx); x < size.width; x += _spacing) {
        canvas.drawCircle(offset + Offset(x, y), 1.2, paint);
      }
    }
    super.paint(context, offset);
  }
}

/// Shows a screen's help: a few tips, and optionally a way to replay the walkthrough.
Future<void> showHelpSheet(
  BuildContext context, {
  required String title,
  required List<(IconData, String)> tips,
  VoidCallback? onReplayWalkthrough,
  VoidCallback? onEditPage,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const GliderMark(size: 18),
                  const SizedBox(width: 10),
                  Text(title, style: CbType.heading(context, 16, scheme.onSurface)),
                ],
              ),
              const SizedBox(height: 16),
              for (final (icon, tip) in tips)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(icon, size: 20, color: scheme.primary),
                      const SizedBox(width: 12),
                      Expanded(child: Text(tip, style: CbType.mono(13, scheme.onSurface))),
                    ],
                  ),
                ),
              if (onEditPage != null) ...[
                const SizedBox(height: 4),
                OutlinedButton.icon(
                  icon: const Icon(Icons.dashboard_customize_outlined, size: 16),
                  onPressed: () {
                    Navigator.pop(ctx);
                    onEditPage();
                  },
                  label: const Text('edit this app'),
                ),
              ],
              if (onReplayWalkthrough != null) ...[
                const SizedBox(height: 4),
                OutlinedButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    onReplayWalkthrough();
                  },
                  child: const Text('replay getting started'),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}
