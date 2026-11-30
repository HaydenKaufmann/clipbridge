import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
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
    final tile = this.tile;
    final width = math.min(_width, size.width - 32);
    final hole = tile?.inflate(4);
    final left = tile == null
        ? (size.width - width) / 2
        : tile.left.clamp(16.0, math.max(16.0, size.width - width - 16)).toDouble();
    // Below the tile if there's room for most menus, else above it.
    final roomBelow = tile == null ? 0.0 : size.height - pad.bottom - tile.bottom - _gap;
    final below = tile != null && roomBelow >= 300;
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
        if (tile == null)
          Center(
            child: SizedBox(width: width, child: menu),
          )
        else if (below)
          Positioned(left: left, width: width, top: tile.bottom + _gap, child: menu)
        else
          Positioned(
            left: left,
            width: width,
            bottom: math.max(pad.bottom + 8, size.height - tile.top + _gap),
            child: menu,
          ),
      ],
    );
  }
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
/// before they act.
class TileMenu extends StatelessWidget {
  final AppSpec app;
  final List<QuickAction> quickActions;
  final void Function(QuickAction action) onQuick;
  final VoidCallback onOpen;
  final VoidCallback? onEditPage;
  final VoidCallback? onShare;

  /// Opens the size picker; null when the app has no widgets.
  final VoidCallback? onChangeSize;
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
    this.onChangeSize,
    this.onRemove,
    this.onDeleteApp,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    void then(VoidCallback f) {
      Navigator.pop(context);
      f();
    }

    Widget row(String label, IconData icon, VoidCallback f, {bool danger = false}) {
      final color = danger ? scheme.error : scheme.onSurface;
      return InkWell(
        onTap: () => then(f),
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

    final rows = [
      row('Open', Icons.open_in_full, onOpen),
      if (onEditPage case final f?) row('Edit app', Icons.edit_outlined, f),
      if (onShare case final f?) row('Share app', Icons.ios_share, f),
      if (onChangeSize case final f?) row('Change size', Icons.aspect_ratio, f),
      if (onRemove case final f?) row('Remove from home', Icons.remove_circle_outline, f),
      if (onDeleteApp case final f?) row('Delete app', Icons.delete_outline, f, danger: true),
    ];
    final divider = Divider(height: 1, thickness: 1, color: scheme.outlineVariant);
    return Material(
      color: CbColors.card(scheme),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (quickActions.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  for (final (i, a) in quickActions.take(3).indexed) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: _QuickButton(action: a, onTap: () => then(() => onQuick(a))),
                    ),
                  ],
                ],
              ),
            ),
            divider,
          ],
          for (final (i, r) in rows.indexed) ...[if (i > 0) divider, r],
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

/// The sizes an app's tile can take: its icon, and each of its widgets at
/// each size it comes in. Picking one closes the sheet and resizes.
class TileSizeSheet extends StatelessWidget {
  final AppSpec app;
  final HomeTile tile;
  final void Function(TileSize size, String? widget) onResize;

  const TileSizeSheet({super.key, required this.app, required this.tile, required this.onResize});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    void then(VoidCallback f) {
      Navigator.pop(context);
      f();
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(app.name.toUpperCase(), style: CbType.heading(context, 16, scheme.onSurface)),
            const SizedBox(height: 12),
            const SectionLabel('Size'),
            const SizedBox(height: 8),
            SizeRow(
              label: 'Icon',
              sizes: const [TileSize.icon],
              selected: tile.isIcon ? TileSize.icon : null,
              onPick: (s) => then(() => onResize(s, null)),
            ),
            for (final w in app.widgets)
              SizeRow(
                label: w.name,
                description: w.description,
                sizes: w.sizes,
                selected: tile.widget == w.id ? tile.size : null,
                onPick: (s) => then(() => onResize(s, w.id)),
              ),
          ],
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
