import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/dongle_controller.dart';
import '../store/store_screen.dart';
import '../theme/cb_theme.dart';
import '../widgets/fit_text.dart';
import '../workspace/model.dart';
import '../workspace/role_colors.dart';
import 'app_screen.dart';
import 'apps.dart';
import 'home_model.dart';
import 'pixel_icons.dart';

/// Cell sizes for a home page of [size]: four columns and six rows, with a
/// tile's box inset in its cells so icons line up and there's room for
/// labels under them. Rows are spaced evenly: the gap above the first row,
/// between rows, and below the last one (before the page dots) is the same.
class TileGeometry {
  static const side = 10.0;
  static const labelGap = 4.0;
  static const labelHeight = 14.0;

  final Size size;
  late final double cellW = (size.width - side * 2) / HomeGrid.columns;
  late final double _roughCellH = size.height / HomeGrid.rows;

  /// The side of an icon.
  late final double icon = math.min(
    64.0,
    math.min(cellW - 18, _roughCellH - labelGap - labelHeight - 12),
  );
  late final double insetX = (cellW - icon) / 2;

  /// One row's icon (or widget row) with its label.
  late final double _row = icon + labelGap + labelHeight;

  /// The vertical gap above, between and below the rows.
  late final double gap = math.max(0.0, (size.height - HomeGrid.rows * _row) / (HomeGrid.rows + 1));

  /// From one row's top to the next one's.
  late final double pitch = _row + gap;

  TileGeometry(this.size);

  /// The tile's box (icon or widget), without its label. A widget spans the
  /// gaps between its rows, so its label lines up with icons' labels.
  Rect box(int col, int row, TileSize s) => Rect.fromLTWH(
    side + col * cellW + insetX,
    gap + row * pitch,
    s.w * cellW - insetX * 2,
    (s.h - 1) * pitch + icon,
  );

  /// The cell a tile whose box's top-left is at [p] would snap to.
  (int, int) cellNear(Offset p) => (
    ((p.dx - side - insetX) / cellW).round().clamp(0, HomeGrid.columns - 1),
    ((p.dy - gap) / pitch).round().clamp(0, HomeGrid.rows - 1),
  );
}

class TileGrid extends StatelessWidget {
  final List<HomeTile> tiles;
  final TileGeometry geo;
  final AppCatalog apps;
  final Layout layout;
  final bool editing;
  final Animation<double> wiggle;
  final String? hiddenId;
  final void Function(AppSpec app, Rect? from) onOpen;
  final void Function(HomeTile, LongPressStartDetails, BuildContext) onPressStart;
  final void Function(HomeTile, LongPressMoveUpdateDetails, BuildContext) onPressMove;
  final void Function(HomeTile) onPressEnd;

  /// Opens [HomeTile]'s menu beside it, at its place on screen.
  final void Function(HomeTile, Rect?) onMenu;
  final void Function(HomeTile) onRemove;

  const TileGrid({
    super.key,
    required this.tiles,
    required this.geo,
    required this.apps,
    required this.layout,
    required this.editing,
    required this.wiggle,
    required this.hiddenId,
    required this.onOpen,
    required this.onPressStart,
    required this.onPressMove,
    required this.onPressEnd,
    required this.onMenu,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final packed = HomeGrid.pack(tiles);
    return Stack(
      children: [
        for (final (i, p) in packed.placed.indexed)
          _positioned(context, i, p, geo.box(p.col, p.row, p.tile.size)),
      ],
    );
  }

  Widget _positioned(BuildContext context, int index, TilePlacement p, Rect box) {
    final tile = p.tile;
    final app = apps[tile.app];
    final hidden = tile.id == hiddenId;
    Widget view = Builder(
      builder: (tileContext) => _TileGestures(
        editing: editing,
        onStart: (d) => onPressStart(tile, d, tileContext),
        onMove: (d) => onPressMove(tile, d, tileContext),
        onEnd: () => onPressEnd(tile),
        child: TileView(
          tile: tile,
          app: app,
          layout: layout,
          geo: geo,
          editing: editing,
          onOpen: app == null ? null : () => onOpen(app, globalRectOf(tileContext)),
          onMenu: () => onMenu(tile, globalRectOf(tileContext)),
        ),
      ),
    );
    // Always wrapped the same way, so lifting a tile mid-gesture doesn't
    // rebuild (and cancel) the gesture under the finger.
    final wiggling = editing && !hidden;
    final phase = (index.isEven ? 1.0 : -1.0) * (tile.isIcon ? 1 : 0.35);
    view = AnimatedBuilder(
      animation: wiggle,
      child: view,
      builder: (_, child) => Transform.rotate(
        angle: wiggling ? (wiggle.value - 0.5) * 0.045 * phase : 0,
        child: child,
      ),
    );
    return AnimatedPositioned(
      key: ValueKey(tile.id),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      left: box.left,
      top: box.top,
      width: box.width,
      height: box.height + TileGeometry.labelGap + TileGeometry.labelHeight,
      child: Opacity(
        opacity: hidden ? 0 : 1,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(child: view),
            if (editing && !hidden && (app?.removable ?? true))
              Positioned(
                left: -13,
                top: -13,
                child: _RemoveBadge(name: app?.name ?? 'tile', onTap: () => onRemove(tile)),
              ),
          ],
        ),
      ),
    );
  }
}

/// Hold to start a drag (at once in wiggle mode), move to drag, release to drop.
class _TileGestures extends StatelessWidget {
  final bool editing;
  final void Function(LongPressStartDetails) onStart;
  final void Function(LongPressMoveUpdateDetails) onMove;
  final VoidCallback onEnd;
  final Widget child;

  const _TileGestures({
    required this.editing,
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    void setUp(LongPressGestureRecognizer r) => r
      ..onLongPressStart = onStart
      ..onLongPressMoveUpdate = onMove
      ..onLongPressEnd = (_) {
        onEnd();
      };
    // Both recognizers stay for the tile's life, so going into wiggle mode
    // mid-press doesn't cancel the press. Which one tracks a touch is
    // decided when it starts: quick in wiggle mode, a proper hold otherwise.
    return RawGestureDetector(
      gestures: {
        _Press: GestureRecognizerFactoryWithHandlers<_Press>(
          () => _Press(duration: const Duration(milliseconds: 400)),
          (r) => setUp(r..allowed = () => !editing),
        ),
        _QuickPress: GestureRecognizerFactoryWithHandlers<_QuickPress>(
          _QuickPress.new,
          (r) => setUp(r..allowed = () => editing),
        ),
      },
      child: child,
    );
  }
}

/// A hold that only tracks touches that start while [allowed] says so.
class _Press extends LongPressGestureRecognizer {
  bool Function() allowed = () => true;

  _Press({super.duration});

  @override
  bool isPointerAllowed(PointerDownEvent event) => allowed() && super.isPointerAllowed(event);
}

class _QuickPress extends _Press {
  _QuickPress() : super(duration: const Duration(milliseconds: 120));
}

/// One tile: the icon or widget box, and the app's name under it.
class TileView extends StatelessWidget {
  final HomeTile tile;
  final AppSpec? app;
  final Layout layout;
  final TileGeometry geo;
  final bool editing;
  final bool lifted;
  final VoidCallback? onOpen;
  final VoidCallback? onMenu;

  const TileView({
    super.key,
    required this.tile,
    required this.app,
    required this.layout,
    required this.geo,
    this.editing = false,
    this.lifted = false,
    this.onOpen,
    this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final app = this.app;
    final name = app?.name ?? 'Missing app';
    final widgetSpec = tile.widget == null ? null : app?.widget(tile.widget!);
    final accent = roleColors(scheme, app?.accent ?? ThemeRole.neutral);

    Widget box;
    if (app == null || (tile.widget != null && widgetSpec == null)) {
      box = TileFrame(
        child: Center(
          child: Icon(Icons.help_outline, color: scheme.error, size: geo.icon * 0.4),
        ),
      );
    } else if (widgetSpec == null) {
      box = Semantics(
        button: true,
        label: name,
        onLongPressHint: 'options',
        excludeSemantics: true,
        onTap: editing ? onMenu : onOpen,
        onLongPress: onMenu,
        child: GestureDetector(
          onTap: editing ? onMenu : onOpen,
          child: AppIcon(app: app, size: geo.icon, color: accent),
        ),
      );
    } else {
      Widget content = widgetSpec.build(
        context,
        TileContext(app: app, tile: tile, page: app.pageIn(layout)),
      );
      if (editing || lifted) {
        content = IgnorePointer(child: content);
        if (widgetSpec.needsDongle) content = _NeedsDongle(dimOnly: true, child: content);
      } else if (widgetSpec.needsDongle) {
        content = _NeedsDongle(child: widgetSpec.capturesTouch ? _eager(content) : content);
      } else if (widgetSpec.capturesTouch) {
        content = _eager(content);
      }
      box = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: editing ? onMenu : null,
        child: TileFrame(lifted: lifted, child: content),
      );
    }

    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: box),
        const SizedBox(height: TileGeometry.labelGap),
        SizedBox(
          height: TileGeometry.labelHeight,
          // The same plain name under every tile. Under a widget it's also
          // the way into the app (the widget's own taps belong to it), so
          // the whole row takes the tap.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // The icon above, or "Open" on the widget, is the button for
            // screen readers.
            excludeFromSemantics: true,
            onTap: editing ? onMenu : onOpen,
            child: ExcludeSemantics(
              child: // As on iOS, a name may use the whole cell, gaps included,
                  // and shrinks a little before it's cut off.
                  OverflowBox(
                    minWidth: 0,
                    maxWidth: geo.cellW * tile.size.w - 4,
                    child: FitText(
                      name,
                      textAlign: TextAlign.center,
                      minSize: 9,
                      style: CbType.mono(10, scheme.onSurface, weight: FontWeight.w500),
                    ),
                  ),
            ),
          ),
        ),
      ],
    );
    final open = editing ? onMenu : onOpen;
    if (widgetSpec == null || open == null) return column;
    return Semantics(
      container: true,
      label: name,
      customSemanticsActions: {CustomSemanticsAction(label: 'Open $name'): open},
      child: column,
    );
  }
}

/// Keeps swipes on a widget that takes every touch (a trackpad) from
/// turning the page.
Widget _eager(Widget child) => RawGestureDetector(
  gestures: {
    EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
      EagerGestureRecognizer.new,
      (_) {},
    ),
  },
  child: child,
);

/// A widget that needs a dongle, as it is: live with one connected; without,
/// dimmed and untouchable under a small "Pair a dongle" (or "Connect your
/// dongle") button that opens Dongles. [dimOnly] dims it without the button,
/// for wiggle mode, where taps open the tile's menu.
class _NeedsDongle extends ConsumerWidget {
  final Widget child;
  final bool dimOnly;

  const _NeedsDongle({required this.child, this.dimOnly = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (canSend, paired) = ref.watch(
      dongleProvider.select((s) => (s.canSend, s.known.isNotEmpty)),
    );
    if (canSend) return child;
    final scheme = Theme.of(context).colorScheme;
    final dimmed = Opacity(
      opacity: 0.3,
      child: ExcludeSemantics(child: IgnorePointer(child: child)),
    );
    if (dimOnly) return dimmed;
    final label = paired ? 'Connect your dongle' : 'Pair a dongle';
    return Stack(
      fit: StackFit.expand,
      children: [
        dimmed,
        Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Semantics(
              button: true,
              label: '$label to use this',
              excludeSemantics: true,
              child: Material(
                color: CbColors.card(scheme),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: BorderSide(color: scheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => unawaited(openApp(context, AppIds.dongles)),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.link, size: 16, color: scheme.primary),
                          const SizedBox(width: 8),
                          Text(
                            label,
                            style: CbType.mono(12, scheme.onSurface, weight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A widget tile's card: the frame the home screen draws around a widget.
class TileFrame extends StatelessWidget {
  final Widget child;
  final bool lifted;

  const TileFrame({super.key, required this.child, this.lifted = false});

  static const radius = 14.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: CbColors.card(scheme),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: scheme.outlineVariant),
        boxShadow: lifted ? CbColors.glow(scheme, blur: 20) : null,
      ),
      child: child,
    );
  }
}

class AppIcon extends StatelessWidget {
  final AppSpec app;
  final double size;
  final RoleColors color;

  const AppIcon({super.key, required this.app, required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    final icon = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.container,
        borderRadius: BorderRadius.circular(size * 0.22),
        border: Border.all(color: color.main, width: 1.5),
      ),
      alignment: Alignment.center,
      child: PixelIcon(app.icon, size: size * 0.56, color: color.onContainer),
    );
    if (app.id != AppIds.store) return Center(child: icon);
    // The Store's icon counts the updates waiting.
    return Center(
      child: Consumer(
        builder: (context, ref, child) {
          final n = ref.watch(storeUpdatesProvider).length;
          if (n == 0) return child!;
          final scheme = Theme.of(context).colorScheme;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              child!,
              Positioned(
                right: -6,
                top: -6,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: scheme.error,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '$n',
                    semanticsLabel: '$n updates',
                    style: CbType.mono(11, scheme.onError, weight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          );
        },
        child: icon,
      ),
    );
  }
}

class _RemoveBadge extends StatelessWidget {
  final String name;
  final VoidCallback onTap;

  const _RemoveBadge({required this.name, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Remove $name from Home',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        // A 44 pt target, bigger than it looks.
        child: Padding(
          padding: const EdgeInsets.all(11),
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: scheme.outline),
            ),
            child: Icon(Icons.remove, size: 16, color: scheme.onSurface),
          ),
        ),
      ),
    );
  }
}

/// The page dots under the grid: a hollow square for the fixed system page,
/// then a dot per home page.
class PageDots extends StatelessWidget {
  final int count;
  final int current;

  /// On the system page (then [current] is ignored).
  final bool onSystem;

  /// On the All apps page after the last (then [current] is ignored).
  final bool onAllApps;

  const PageDots({
    super.key,
    required this.count,
    required this.current,
    this.onSystem = false,
    this.onAllApps = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: onSystem
          ? 'System apps page'
          : onAllApps
          ? 'All apps page'
          : 'Page ${current + 1} of $count',
      child: SizedBox(
        height: 22,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: onSystem ? scheme.primary : null,
                border: Border.all(color: onSystem ? scheme.primary : scheme.outline),
                borderRadius: BorderRadius.circular(1),
              ),
            ),
            for (var i = 0; i < count; i++)
              Container(
                width: 7,
                height: 7,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: i == current && !onSystem && !onAllApps ? scheme.primary : scheme.outline,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            // All apps: a small list mark rather than a dot, as iOS marks
            // its special pages.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Icon(
                Icons.format_list_bulleted,
                size: 11,
                color: onAllApps ? scheme.primary : scheme.outline,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
