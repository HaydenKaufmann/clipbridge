import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/layout_controller.dart';
import '../state/library_controller.dart';
import '../store/extension_store.dart';
import '../welcome/first_time_hint.dart';
import '../welcome/welcome.dart';
import '../store/store_screen.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import '../workspace/edit/page_editor.dart';
import '../workspace/layout_edits.dart';
import '../workspace/layout_repository.dart';
import '../workspace/model.dart';
import '../workspace/modules/block_feedback.dart';
import '../workspace/modules/key_bar.dart';
import '../workspace/modules/live_keyboard.dart';
import '../workspace/modules/remote_session.dart';
import '../workspace/role_colors.dart';
import 'app_screen.dart';
import 'apps.dart';
import 'home_edits.dart';
import 'home_header.dart';
import 'home_model.dart';
import 'pixel_icons.dart';

/// Whether the home screen is in wiggle mode: tiles can be dragged,
/// resized, removed and added.
final homeEditingProvider = NotifierProvider<HomeEditing, bool>(HomeEditing.new);

class HomeEditing extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool on) => state = on;
}

/// The app's first screen: the dongle header, then pages of app icons and
/// widgets on a 4 × 6 grid, swiped between, like the iPhone's home screen.
///
/// Hold a tile for its menu, or hold and drag to move it (the others make
/// room). Hold an empty spot for wiggle mode, where tiles drag at once and
/// "+" adds apps and widgets.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> with SingleTickerProviderStateMixin {
  final _pages = PageController();
  final _stackKey = GlobalKey();
  int _page = 0;

  late final _wiggle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );

  late final _lifecycle = AppLifecycleListener(
    // Sensitive library categories lock whenever the app is hidden.
    onHide: () => ref.read(unlockedCategoriesProvider.notifier).lockAll(),
  );

  // A drag in progress: the tile, where the finger is, where on the tile it
  // grabbed, and the home screen as it would be if dropped now.
  String? _dragId;
  Offset _finger = Offset.zero;
  Offset _grab = Offset.zero;
  Size _dragSize = Size.zero;
  HomeSpec? _work;
  Timer? _edgeTimer;
  int _edgeDir = 0;

  // A press that may become a drag, or (released in place) the tile's menu.
  String? _pressed;
  Offset _pressAt = Offset.zero;

  @override
  void initState() {
    super.initState();
    _lifecycle; // start listening
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(defaultExtensionsProvider);
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _wiggle.dispose();
    _pages.dispose();
    _edgeTimer?.cancel();
    super.dispose();
  }

  bool get _editing => ref.read(homeEditingProvider);

  void _setEditing(bool on) {
    if (on) ref.read(liveKeyboardProvider.notifier).set(false);
    ref.read(homeEditingProvider.notifier).set(on);
  }

  Future<void> _save(int layoutId, HomeSpec Function(HomeSpec) change) =>
      ref.read(layoutsProvider.notifier).edit(layoutId, (l) => l.copyWith(home: change(l.home)));

  // Dragging ---------------------------------------------------------------

  void _pressStart(HomeTile tile, LongPressStartDetails d, BuildContext tileContext) {
    unawaited(HapticFeedback.mediumImpact());
    _pressed = tile.id;
    _pressAt = d.globalPosition;
    if (_editing) _startDrag(tile, d.globalPosition, tileContext);
  }

  void _pressMove(HomeTile tile, LongPressMoveUpdateDetails d, BuildContext tileContext) {
    if (_dragId == null) {
      if ((d.globalPosition - _pressAt).distance < 10) return;
      _setEditing(true);
      _startDrag(tile, d.globalPosition, tileContext);
    }
    _dragTo(d.globalPosition);
  }

  void _pressEnd(HomeTile tile, StoredLayout stored) {
    final pressed = _pressed;
    _pressed = null;
    if (_dragId != null) {
      _drop(stored.id);
    } else if (pressed == tile.id) {
      unawaited(_tileMenu(tile, stored));
    }
  }

  void _startDrag(HomeTile tile, Offset finger, BuildContext tileContext) {
    final rect = globalRectOf(tileContext);
    if (rect == null) return;
    setState(() {
      _dragId = tile.id;
      _work = ref.read(activeLayoutProvider).value?.layout.home;
      _grab = finger - rect.topLeft;
      _dragSize = rect.size;
      _finger = finger;
    });
  }

  void _dragTo(Offset finger) {
    final work = _work, id = _dragId;
    if (work == null || id == null) return;
    final stack = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (stack == null) return;
    final width = stack.size.width;
    final local = stack.globalToLocal(finger);

    // Near a side edge: after a moment, carry the tile to the next page.
    final dir = local.dx < 28 ? -1 : (local.dx > width - 28 ? 1 : 0);
    if (dir != _edgeDir) {
      _edgeDir = dir;
      _edgeTimer?.cancel();
      if (dir != 0) _edgeTimer = Timer(const Duration(milliseconds: 650), () => _flip(dir));
    }

    final geo = _Geometry(stack.size);
    final topLeft = stack.globalToLocal(finger - _grab);
    final (col, row) = geo.cellNear(topLeft);
    final at = work.find(id);
    var next = work;
    if (at != null && at.$1 == _page) {
      final tiles = work.pages[_page].tiles;
      final moving = tiles[at.$2];
      final order = HomeGrid.insertNear([...tiles]..removeAt(at.$2), moving, col, row);
      if (order != null) next = work.withPageTiles(_page, order);
    }
    setState(() {
      _finger = finger;
      _work = next;
    });
  }

  void _flip(int dir) {
    final work = _work, id = _dragId;
    if (work == null || id == null) return;
    final to = _page + dir;
    final at = work.find(id);
    if (to < 0 || at == null) return;
    // A new page past the last, unless the tile is already alone on its page.
    if (to >= work.pages.length && work.pages[at.$1].tiles.length <= 1) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _work = work.moveTileToPage(id, to);
      _page = to;
    });
    unawaited(
      _pages.animateToPage(to, duration: const Duration(milliseconds: 300), curve: Curves.easeOut),
    );
    // Keep flipping while the finger stays at the edge.
    _edgeTimer = Timer(const Duration(milliseconds: 900), () {
      if (_edgeDir == dir) _flip(dir);
    });
  }

  void _drop(int layoutId) {
    _edgeTimer?.cancel();
    _edgeDir = 0;
    final work = _work;
    if (work != null) {
      final done = work.normalized();
      unawaited(_save(layoutId, (_) => done));
      if (_page >= done.pages.length) _page = done.pages.length - 1;
    }
    setState(() {
      _dragId = null;
      _work = null;
    });
  }

  // Menus -----------------------------------------------------------------

  Future<void> _tileMenu(HomeTile tile, StoredLayout stored) async {
    final app = ref.read(appCatalogProvider)[tile.app];
    if (app == null) {
      await _save(stored.id, (h) => h.removeTile(tile.id));
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => _TileMenu(
        app: app,
        tile: tile,
        editingHome: _editing,
        onOpen: () => _open(app, null),
        onEditPage: app.page == null ? null : () => unawaited(openApp(context, app.id, edit: true)),
        onEditHome: () => _setEditing(true),
        onResize: (size, widget) =>
            _save(stored.id, (h) => h.resizeTile(tile.id, size, widget: widget)),
        onRemove: app.removable ? () => _remove(tile, stored) : null,
        onDeleteApp: switch (app.kind) {
          AppKind.extension => () => _uninstall(app),
          AppKind.custom => () => _deleteCustom(app, stored),
          _ => null,
        },
      ),
    );
  }

  Future<void> _remove(HomeTile tile, StoredLayout stored) async {
    await _save(stored.id, (h) => h.removeTile(tile.id));
    if (!mounted) return;
    showBlockNotice(
      context,
      'Removed from Home',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => ref.read(layoutsProvider.notifier).undo(stored.id),
      ),
    );
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _uninstall(AppSpec app) async {
    if (!await _confirm(
      'UNINSTALL ${app.name.toUpperCase()}?',
      'Its icon and widgets leave every home screen, and changes you made to its page are lost. You can install it again from the Store.',
      'UNINSTALL',
    )) {
      return;
    }
    await ref.read(installedExtensionsProvider.notifier).uninstall(app.id);
  }

  Future<void> _deleteCustom(AppSpec app, StoredLayout stored) async {
    if (!await _confirm(
      'DELETE ${app.name.toUpperCase()}?',
      'Its page and its icon are deleted from this layout.',
      'DELETE',
    )) {
      return;
    }
    await ref.read(layoutsProvider.notifier).edit(stored.id, (l) => l.removePage(app.id));
  }

  Future<void> _add(StoredLayout stored) async {
    final added = await showModalBottomSheet<_AddChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _AddSheet(home: stored.layout.home),
    );
    if (added == null || !mounted) return;
    switch (added) {
      case _AddTile(:final tile):
        await _save(stored.id, (h) => h.addTile(tile, pageIndex: _page));
      case _NewApp():
        final id = await newApp(context, ref, stored.id);
        if (id != null && mounted) {
          _setEditing(false);
          await openApp(context, id, edit: true);
        }
    }
  }

  void _open(AppSpec app, Rect? from) {
    if (_editing) return;
    unawaited(HapticFeedback.selectionClick());
    unawaited(openApp(context, app.id, from: from));
  }

  // Build -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final layout = ref.watch(activeLayoutProvider);
    final editing = ref.watch(homeEditingProvider);
    final scheme = Theme.of(context).colorScheme;
    if (editing && !_wiggle.isAnimating) {
      unawaited(_wiggle.repeat(reverse: true));
    } else if (!editing && _wiggle.isAnimating) {
      _wiggle.stop();
    }

    return switch (layout) {
      AsyncValue(value: final stored?) when !stored.unreadable => _home(stored, editing, scheme),
      AsyncValue(value: final stored?) => _Broken(stored: stored),
      AsyncError(:final error) => Material(
        color: scheme.surface,
        child: Center(child: Text('Couldn\'t load your home screen: $error')),
      ),
      _ => Material(
        color: scheme.surface,
        child: const Center(child: CircularProgressIndicator()),
      ),
    };
  }

  Widget _home(StoredLayout stored, bool editing, ColorScheme scheme) {
    final home = _work ?? stored.layout.home;
    final apps = ref.watch(appCatalogProvider);
    final page = _page.clamp(0, home.pages.length - 1);
    // The Keyboard widget types from here, so home holds a keyboard field
    // while it's in front (an open app holds its own).
    final inFront = ModalRoute.of(context)?.isCurrent ?? true;
    final typing = inFront && ref.watch(liveKeyboardProvider);
    final keyboardHeight = MediaQuery.viewInsetsOf(context).bottom;

    return PopScope(
      canPop: !editing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _setEditing(false);
      },
      // A Scaffold, so notices (like "Removed from Home · Undo") show.
      child: Scaffold(
        backgroundColor: scheme.surface,
        // The keyboard covers the bottom of the grid rather than squashing it.
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            Positioned.fill(
              child: CellBackground(
                child: SafeArea(
                  child: Column(
                    children: [
                      DongleHeader(
                        trailing: [
                          if (editing) ...[
                            IconButton(
                              tooltip: 'Add an app or widget',
                              onPressed: () => _add(stored),
                              icon: const Icon(Icons.add),
                            ),
                            FilledButton(
                              onPressed: () => _setEditing(false),
                              child: const Text('DONE'),
                            ),
                          ],
                        ],
                      ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, box) {
                            final geo = _Geometry(box.biggest);
                            return Stack(
                              key: _stackKey,
                              children: [
                                GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  // Screen readers get there from a tile's menu instead.
                                  excludeFromSemantics: true,
                                  // Hold an empty spot for wiggle mode; tap one to leave it.
                                  onLongPress: editing
                                      ? null
                                      : () {
                                          unawaited(HapticFeedback.mediumImpact());
                                          _setEditing(true);
                                        },
                                  onTap: editing ? () => _setEditing(false) : null,
                                  child: PageView.builder(
                                    controller: _pages,
                                    physics: _dragId != null
                                        ? const NeverScrollableScrollPhysics()
                                        : const PageScrollPhysics(),
                                    itemCount: home.pages.length,
                                    onPageChanged: (i) => setState(() => _page = i),
                                    itemBuilder: (context, i) => _Grid(
                                      key: ValueKey(home.pages[i].id),
                                      tiles: home.pages[i].tiles,
                                      geo: geo,
                                      apps: apps,
                                      layout: stored.layout,
                                      editing: editing,
                                      wiggle: _wiggle,
                                      hiddenId: _dragId,
                                      onOpen: _open,
                                      onPressStart: _pressStart,
                                      onPressMove: _pressMove,
                                      onPressEnd: (t) => _pressEnd(t, stored),
                                      onMenu: (t) => _tileMenu(t, stored),
                                      onRemove: (t) => _remove(t, stored),
                                    ),
                                  ),
                                ),
                                if (_dragId case final id?)
                                  if (home.find(id) case (final p, final t))
                                    Builder(
                                      builder: (context) {
                                        final stack =
                                            _stackKey.currentContext?.findRenderObject()
                                                as RenderBox?;
                                        final at =
                                            stack?.globalToLocal(_finger - _grab) ?? Offset.zero;
                                        final tile = home.pages[p].tiles[t];
                                        return Positioned(
                                          left: at.dx,
                                          top: at.dy,
                                          width: _dragSize.width,
                                          height: _dragSize.height,
                                          child: IgnorePointer(
                                            child: Transform.scale(
                                              scale: 1.08,
                                              child: _TileView(
                                                tile: tile,
                                                app: apps[tile.app],
                                                layout: stored.layout,
                                                geo: geo,
                                                lifted: true,
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                              ],
                            );
                          },
                        ),
                      ),
                      _PageDots(count: home.pages.length, current: page),
                    ],
                  ),
                ),
              ),
            ),
            if (inFront) const Positioned(left: 0, top: 0, right: 0, child: LiveKeyboardCapture()),
            if (typing)
              Positioned(
                left: 0,
                right: 0,
                bottom: keyboardHeight,
                child: _TypingBar(keyboardUp: keyboardHeight > 0),
              ),
            if (editing)
              const HintOverlay(
                id: Hints.editHome,
                title: 'EDITING THE HOME SCREEN',
                text:
                    'Drag tiles to move them, even to another page. Tap − to take one off, and + '
                    'at the top to add apps and widgets. Tap DONE when you\'re finished.',
              ),
          ],
        ),
      ),
    );
  }
}

/// Above the keyboard while typing from the home screen: the key bar, for
/// modifiers, esc, tab and the arrows, and a button to stop.
class _TypingBar extends ConsumerWidget {
  final bool keyboardUp;

  const _TypingBar({required this.keyboardUp});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: CbColors.raised(scheme),
      shape: Border(top: BorderSide(color: scheme.outlineVariant)),
      child: SafeArea(
        top: false,
        bottom: !keyboardUp,
        child: Row(
          children: [
            const Expanded(child: KeyBar(padding: EdgeInsets.fromLTRB(12, 8, 4, 8))),
            IconButton(
              tooltip: 'Hide keyboard',
              onPressed: () => ref.read(liveKeyboardProvider.notifier).set(false),
              icon: Icon(Icons.keyboard_hide_outlined, color: scheme.primary),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}

/// Cell sizes for a home page of [size]: four columns and six rows, with a
/// tile's box inset in its cells so icons line up and there's room for
/// labels under them.
class _Geometry {
  static const side = 10.0;
  static const top = 6.0;
  static const labelGap = 4.0;
  static const labelHeight = 14.0;

  final Size size;
  late final double cellW = (size.width - side * 2) / HomeGrid.columns;
  late final double cellH = size.height / HomeGrid.rows;

  /// The side of an icon.
  late final double icon = math.min(
    64.0,
    math.min(cellW - 18, cellH - top - labelGap - labelHeight - 6),
  );
  late final double insetX = (cellW - icon) / 2;

  _Geometry(this.size);

  /// The tile's box (icon or widget), without its label.
  Rect box(int col, int row, TileSize s) => Rect.fromLTWH(
    side + col * cellW + insetX,
    row * cellH + top,
    s.w * cellW - insetX * 2,
    (s.h - 1) * cellH + icon,
  );

  /// The cell a tile whose box's top-left is at [p] would snap to.
  (int, int) cellNear(Offset p) => (
    ((p.dx - side - insetX) / cellW).round().clamp(0, HomeGrid.columns - 1),
    ((p.dy - top) / cellH).round().clamp(0, HomeGrid.rows - 1),
  );
}

class _Grid extends StatelessWidget {
  final List<HomeTile> tiles;
  final _Geometry geo;
  final AppCatalog apps;
  final Layout layout;
  final bool editing;
  final Animation<double> wiggle;
  final String? hiddenId;
  final void Function(AppSpec app, Rect? from) onOpen;
  final void Function(HomeTile, LongPressStartDetails, BuildContext) onPressStart;
  final void Function(HomeTile, LongPressMoveUpdateDetails, BuildContext) onPressMove;
  final void Function(HomeTile) onPressEnd;
  final void Function(HomeTile) onMenu;
  final void Function(HomeTile) onRemove;

  const _Grid({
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
        child: _TileView(
          tile: tile,
          app: app,
          layout: layout,
          geo: geo,
          editing: editing,
          onOpen: app == null ? null : () => onOpen(app, globalRectOf(tileContext)),
          onMenu: () => onMenu(tile),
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
      height: box.height + _Geometry.labelGap + _Geometry.labelHeight,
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
class _TileView extends StatelessWidget {
  final HomeTile tile;
  final AppSpec? app;
  final Layout layout;
  final _Geometry geo;
  final bool editing;
  final bool lifted;
  final VoidCallback? onOpen;
  final VoidCallback? onMenu;

  const _TileView({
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
      box = _Frame(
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
          child: _AppIcon(app: app, size: geo.icon, color: accent),
        ),
      );
    } else {
      Widget content = widgetSpec.build(
        context,
        TileContext(app: app, tile: tile, page: app.pageIn(layout)),
      );
      if (editing || lifted) {
        content = IgnorePointer(child: content);
      } else if (widgetSpec.capturesTouch) {
        // Keep swipes on it from turning the page.
        content = RawGestureDetector(
          gestures: {
            EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
              EagerGestureRecognizer.new,
              (_) {},
            ),
          },
          child: content,
        );
      }
      box = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: editing ? onMenu : null,
        child: _Frame(lifted: lifted, child: content),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: box),
        const SizedBox(height: _Geometry.labelGap),
        SizedBox(
          height: _Geometry.labelHeight,
          child: GestureDetector(
            // The icon above is the button for screen readers.
            excludeFromSemantics: true,
            onTap: editing ? onMenu : onOpen,
            child: ExcludeSemantics(
              excluding: widgetSpec == null,
              child: Text(
                name,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: CbType.mono(10, scheme.onSurface, weight: FontWeight.w500),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Frame extends StatelessWidget {
  final Widget child;
  final bool lifted;

  const _Frame({required this.child, this.lifted = false});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: CbColors.card(scheme),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant),
        boxShadow: lifted ? CbColors.glow(scheme, blur: 20) : null,
      ),
      child: child,
    );
  }
}

class _AppIcon extends StatelessWidget {
  final AppSpec app;
  final double size;
  final RoleColors color;

  const _AppIcon({required this.app, required this.size, required this.color});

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

class _PageDots extends StatelessWidget {
  final int count;
  final int current;

  const _PageDots({required this.count, required this.current});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Page ${current + 1} of $count',
      child: SizedBox(
        height: 22,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < count; i++)
              Container(
                width: 7,
                height: 7,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: i == current ? scheme.primary : scheme.outlineVariant,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A tile's menu: open, its sizes and widgets, edit, remove.
class _TileMenu extends StatelessWidget {
  final AppSpec app;
  final HomeTile tile;
  final bool editingHome;
  final VoidCallback onOpen;
  final VoidCallback? onEditPage;
  final VoidCallback onEditHome;
  final void Function(TileSize size, String? widget) onResize;
  final VoidCallback? onRemove;
  final VoidCallback? onDeleteApp;

  const _TileMenu({
    required this.app,
    required this.tile,
    required this.editingHome,
    required this.onOpen,
    required this.onEditPage,
    required this.onEditHome,
    required this.onResize,
    required this.onRemove,
    required this.onDeleteApp,
  });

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
            _SizeRow(
              label: 'Icon',
              sizes: const [TileSize.icon],
              selected: tile.isIcon ? TileSize.icon : null,
              onPick: (s) => then(() => onResize(s, null)),
            ),
            for (final w in app.widgets)
              _SizeRow(
                label: w.name,
                description: w.description,
                sizes: w.sizes,
                selected: tile.widget == w.id ? tile.size : null,
                onPick: (s) => then(() => onResize(s, w.id)),
              ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.open_in_full),
              title: const Text('Open'),
              onTap: () => then(onOpen),
            ),
            if (onEditPage case final edit?)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit this app\'s page'),
                onTap: () => then(edit),
              ),
            if (!editingHome)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.dashboard_customize_outlined),
                title: const Text('Edit Home Screen'),
                onTap: () => then(onEditHome),
              ),
            if (onRemove case final remove?)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.remove_circle_outline),
                title: const Text('Remove from Home'),
                subtitle: const Text('the app stays; add it back with +'),
                onTap: () => then(remove),
              ),
            if (onDeleteApp case final delete?)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.delete_outline, color: scheme.error),
                title: Text(
                  app.kind == AppKind.extension ? 'Uninstall' : 'Delete app',
                  style: TextStyle(color: scheme.error),
                ),
                onTap: () => then(delete),
              ),
          ],
        ),
      ),
    );
  }
}

class _SizeRow extends StatelessWidget {
  final String label;
  final String? description;
  final List<TileSize> sizes;
  final TileSize? selected;
  final void Function(TileSize) onPick;

  const _SizeRow({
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

sealed class _AddChoice {
  const _AddChoice();
}

class _AddTile extends _AddChoice {
  final HomeTile tile;
  const _AddTile(this.tile);
}

class _NewApp extends _AddChoice {
  const _NewApp();
}

/// "+" in wiggle mode: every app, its icon and its widgets in each size,
/// and making a new app.
class _AddSheet extends ConsumerWidget {
  final HomeSpec home;

  const _AddSheet({required this.home});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final apps = ref.watch(appCatalogProvider).all.toList();
    return FractionallySizedBox(
      heightFactor: 0.85,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        children: [
          Text('ADD TO HOME', style: CbType.heading(context, 16, scheme.onSurface)),
          const SizedBox(height: 4),
          Text(
            'Icons open the app. Widgets work right on the home screen.',
            style: CbType.mono(12, scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          for (final app in apps) ...[
            Row(
              children: [
                SizedBox(
                  width: 36,
                  height: 36,
                  child: _AppIcon(app: app, size: 36, color: roleColors(scheme, app.accent)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    app.name,
                    style: CbType.mono(14, scheme.onSurface, weight: FontWeight.w700),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, _AddTile(HomeTile.icon(app.id))),
                  child: Text(home.hasIcon(app.id) ? 'add icon again' : 'add icon'),
                ),
              ],
            ),
            for (final w in app.widgets)
              Padding(
                padding: const EdgeInsets.only(left: 48, top: 6),
                child: _SizeRow(
                  label: w.name,
                  description: w.description,
                  sizes: w.sizes,
                  selected: null,
                  onPick: (s) => Navigator.pop(context, _AddTile(HomeTile.widget(app.id, w.id, s))),
                ),
              ),
            const Divider(height: 20),
          ],
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => Navigator.pop(context, const _NewApp()),
            icon: const Icon(Icons.add_box_outlined),
            label: const Text('make your own app'),
          ),
          const SizedBox(height: 8),
          Text(
            'More apps and widgets are in the Store.',
            textAlign: TextAlign.center,
            style: CbType.mono(12, scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// A layout that couldn't be read: say so, and offer to start it afresh.
class _Broken extends ConsumerWidget {
  final StoredLayout stored;

  const _Broken({required this.stored});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Couldn\'t read the home screen "${stored.layout.name}".',
                textAlign: TextAlign.center,
                style: CbType.mono(14, scheme.onSurface),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () async {
                  final fresh = await ref.read(firstLayoutProvider)();
                  await ref
                      .read(layoutsProvider.notifier)
                      .save(stored.id, fresh.copyWith(name: stored.layout.name));
                },
                child: const Text('START AFRESH'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
