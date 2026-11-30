import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/cb_theme.dart';
import 'apps.dart';
import 'home_model.dart';
import 'quick_actions.dart';

/// Shows [menu] beside the held tile at [tile] (global coordinates), as on
/// an iPhone: everything else blurred and dimmed, the tile itself left
/// sharp, and the menu just below it (or above, near the bottom). Without
/// [tile], the menu sits in the middle. A tap outside closes it.
Future<void> showTileMenu(BuildContext context, {Rect? tile, required Widget menu}) =>
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close menu',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (_, _, _) => _TileMenuOverlay(tile: tile, menu: menu),
      transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween(
            begin: 0.96,
            end: 1.0,
          ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
    );

class _TileMenuOverlay extends StatelessWidget {
  final Rect? tile;
  final Widget menu;

  const _TileMenuOverlay({required this.tile, required this.menu});

  static const _width = 260.0;
  static const _gap = 10.0;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final width = math.min(_width, size.width - 32);
    final hole = tile?.inflate(4);
    return Stack(
      children: [
        Positioned.fill(
          child: Semantics(
            button: true,
            label: 'Close menu',
            onTap: () => Navigator.pop(context),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: () => Navigator.pop(context),
              child: ClipPath(
                clipper: _Hole(hole),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                  child: const ColoredBox(color: Color(0x73000000)),
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: CustomSingleChildLayout(
            delegate: _MenuPlacement(tile: tile, width: width, safe: pad, gap: _gap),
            child: menu,
          ),
        ),
      ],
    );
  }
}

/// Puts the menu beside [tile] by its real height: below the tile if it fits,
/// else above, else as close as it can while staying on screen (over the
/// tile, which happens for a tall tile near the top). A menu taller than the
/// screen scrolls.
class _MenuPlacement extends SingleChildLayoutDelegate {
  final Rect? tile;
  final double width;
  final EdgeInsets safe;
  final double gap;

  const _MenuPlacement({
    required this.tile,
    required this.width,
    required this.safe,
    required this.gap,
  });

  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints(
    minWidth: width,
    maxWidth: width,
    maxHeight: math.max(0, constraints.maxHeight - safe.vertical - 2 * _margin),
  );

  @override
  Offset getPositionForChild(Size size, Size child) {
    final top = safe.top + _margin;
    final bottom = size.height - safe.bottom - _margin;
    final tile = this.tile;
    if (tile == null) {
      return Offset((size.width - child.width) / 2, (size.height - child.height) / 2);
    }
    final left = tile.left.clamp(16.0, math.max(16.0, size.width - child.width - 16)).toDouble();
    final double y;
    if (tile.bottom + gap + child.height <= bottom) {
      y = tile.bottom + gap;
    } else if (tile.top - gap - child.height >= top) {
      y = tile.top - gap - child.height;
    } else if (bottom - tile.bottom >= tile.top - top) {
      // Neither side has room: sit on the roomier side and grow over the
      // tile, so a menu that gets taller (Change size) pulls up from the
      // bottom of the screen.
      y = math.max(top, bottom - child.height);
    } else {
      y = top;
    }
    return Offset(left, y);
  }

  @override
  bool shouldRelayout(_MenuPlacement old) =>
      old.tile != tile || old.width != width || old.safe != safe || old.gap != gap;
}

/// Everything but [hole] (a rounded rect), so the held tile stays sharp.
class _Hole extends CustomClipper<Path> {
  final Rect? hole;

  const _Hole(this.hole);

  @override
  Path getClip(Size size) {
    final all = Path()..addRect(Offset.zero & size);
    final hole = this.hole;
    if (hole == null) return all;
    return Path.combine(
      PathOperation.difference,
      all,
      Path()..addRRect(RRect.fromRectAndRadius(hole, const Radius.circular(18))),
    );
  }

  @override
  bool shouldReclip(_Hole old) => old.hole != hole;
}

/// A tile's hold menu: the app's own quick actions on top, then short rows
/// to open, edit, share, resize, remove or delete it. Each callback is null
/// when it doesn't apply, and that row is left out. Rows close the menu
/// before they act. Change size swaps the rows for the sizes, in the same
/// menu.
class TileMenu extends StatefulWidget {
  final AppSpec app;
  final List<QuickAction> quickActions;
  final void Function(QuickAction action) onQuick;
  final VoidCallback onOpen;
  final VoidCallback? onEditPage;
  final VoidCallback? onShare;

  /// The held tile, for the sizes; with [onResize], the menu offers Change size.
  final HomeTile? tile;

  /// Resizes the tile; null when the app has no widgets.
  final void Function(TileSize size, String? widget)? onResize;
  final VoidCallback? onRemove;
  final VoidCallback? onDeleteApp;

  const TileMenu({
    super.key,
    required this.app,
    this.quickActions = const [],
    required this.onQuick,
    required this.onOpen,
    this.onEditPage,
    this.onShare,
    this.tile,
    this.onResize,
    this.onRemove,
    this.onDeleteApp,
  });

  @override
  State<TileMenu> createState() => _TileMenuState();
}

class _TileMenuState extends State<TileMenu> {
  bool _sizes = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final w = widget;
    void then(VoidCallback f) {
      Navigator.pop(context);
      f();
    }

    Widget row(String label, IconData icon, VoidCallback f, {bool danger = false}) {
      final color = danger ? scheme.error : scheme.onSurface;
      return InkWell(
        onTap: f,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Expanded(child: Text(label, style: CbType.mono(14, color))),
                Icon(icon, size: 18, color: danger ? scheme.error : scheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      );
    }

    final divider = Divider(height: 1, thickness: 1, color: scheme.outlineVariant);
    final tile = w.tile;
    final resize = w.onResize;
    final List<Widget> body;
    if (_sizes && tile != null && resize != null) {
      body = [
        InkWell(
          onTap: () => setState(() => _sizes = false),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Icon(Icons.chevron_left, size: 20, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Text('Change size', style: CbType.mono(14, scheme.onSurface)),
                ],
              ),
            ),
          ),
        ),
        divider,
        _MenuSizes(
          label: 'Icon',
          sizes: const [TileSize.icon],
          selected: tile.isIcon ? TileSize.icon : null,
          onPick: (s) => then(() => resize(s, null)),
        ),
        for (final spec in w.app.widgets)
          _MenuSizes(
            label: spec.name,
            sizes: spec.sizes,
            selected: tile.widget == spec.id ? tile.size : null,
            onPick: (s) => then(() => resize(s, spec.id)),
          ),
        const SizedBox(height: 6),
      ];
    } else {
      final rows = [
        row('Open', Icons.open_in_full, () => then(w.onOpen)),
        if (w.onEditPage case final f?) row('Edit app', Icons.edit_outlined, () => then(f)),
        if (w.onShare case final f?) row('Share app', Icons.ios_share, () => then(f)),
        if (tile != null && resize != null)
          row('Change size', Icons.aspect_ratio, () => setState(() => _sizes = true)),
        if (w.onRemove case final f?)
          row('Remove from home', Icons.remove_circle_outline, () => then(f)),
        if (w.onDeleteApp case final f?)
          row('Delete app', Icons.delete_outline, () => then(f), danger: true),
      ];
      body = [
        if (w.quickActions.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                for (final (i, a) in w.quickActions.take(3).indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: _QuickButton(action: a, onTap: () => then(() => w.onQuick(a))),
                  ),
                ],
              ],
            ),
          ),
          divider,
        ],
        for (final (i, r) in rows.indexed) ...[if (i > 0) divider, r],
      ];
    }
    return Material(
      color: CbColors.card(scheme),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: AnimatedSize(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: body,
          ),
        ),
      ),
    );
  }
}

/// One line of sizes in the menu: a name, then its sizes as little pictures.
class _MenuSizes extends StatelessWidget {
  final String label;
  final List<TileSize> sizes;
  final TileSize? selected;
  final void Function(TileSize) onPick;

  const _MenuSizes({
    required this.label,
    required this.sizes,
    required this.selected,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: CbType.mono(12, scheme.onSurfaceVariant, weight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final s in sizes)
                SizeChip(size: s, selected: s == selected, onTap: () => onPick(s)),
            ],
          ),
        ],
      ),
    );
  }
}

class _QuickButton extends StatelessWidget {
  final QuickAction action;
  final VoidCallback onTap;

  const _QuickButton({required this.action, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(action.icon, size: 20, color: scheme.primary),
              const SizedBox(height: 4),
              Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: CbType.mono(11, scheme.onSurface, weight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SizeRow extends StatelessWidget {
  final String label;
  final String? description;
  final List<TileSize> sizes;
  final TileSize? selected;
  final void Function(TileSize) onPick;

  const SizeRow({
    super.key,
    required this.label,
    this.description,
    required this.sizes,
    required this.selected,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: CbType.mono(13, scheme.onSurface, weight: FontWeight.w700)),
                if (description case final d?)
                  Text(d, style: CbType.mono(11, scheme.onSurfaceVariant)),
              ],
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final s in sizes)
                SizeChip(size: s, selected: s == selected, onTap: () => onPick(s)),
            ],
          ),
        ],
      ),
    );
  }
}

/// A size as a little picture of its cells, e.g. 4x2 as a wide block.
class SizeChip extends StatelessWidget {
  final TileSize size;
  final bool selected;
  final VoidCallback onTap;

  const SizeChip({super.key, required this.size, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const cell = 7.0;
    return Semantics(
      button: true,
      selected: selected,
      label: size == TileSize.icon ? 'icon' : '${size.w} by ${size.h}',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer : CbColors.card(scheme),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: selected ? scheme.primary : scheme.outlineVariant),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: size.w * cell + (size.w - 1),
                height: size.h * cell + (size.h - 1),
                decoration: BoxDecoration(
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
              const SizedBox(height: 3),
              Text(size.label, style: CbType.mono(9, scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }
}
