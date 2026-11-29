import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/layout_controller.dart';
import '../state/library_controller.dart';
import '../store/extension_store.dart';
import '../welcome/first_time_hint.dart';
import '../welcome/welcome.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import '../workspace/edit/page_editor.dart';
import '../workspace/layout_edits.dart';
import '../workspace/layout_repository.dart';
import '../workspace/modules/block_feedback.dart';
import '../workspace/modules/key_bar.dart';
import '../workspace/modules/live_keyboard.dart';
import '../workspace/modules/remote_session.dart';
import 'add_sheet.dart';
import 'all_apps_page.dart';
import 'app_screen.dart';
import 'app_widgets.dart';
import 'apps.dart';
import 'home_edits.dart';
import 'home_header.dart';
import 'home_grid.dart';
import 'home_model.dart';
import 'system_page.dart';
import 'page_overview.dart';
import 'quick_actions.dart';
import 'search_screen.dart';
import 'tile_menu.dart';
import '../share/share_files.dart';
import '../share/share_io.dart';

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
  /// Roughly the page dots' height, which the keyboard covers first.
  static const _dotsHeight = 24.0;

  /// How far the grid is slid up for a focused text field, as last built.
  double _lift = 0;

  /// How far to slide the grid up so the focused text field (the Ask AI
  /// box, wherever it is) clears the keyboard: as far as it needs, no more.
  double _liftFor(double keyboardHeight) {
    final box = FocusManager.instance.primaryFocus?.context?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return 0;
    // Where its bottom would be unshifted, against the top of the keys.
    final bottom = box.localToGlobal(Offset(0, box.size.height)).dy + _lift;
    final keysTop = MediaQuery.sizeOf(context).height - keyboardHeight;
    return (bottom + _dotsHeight - keysTop).clamp(0.0, double.infinity);
  }

  /// The grid's geometry as last laid out, for the typing view to match.
  TileGeometry? _geo;

  /// Whether the typing view was up last frame: it stays while the keyboard
  /// goes down after typing stops.
  bool _padShown = false;

  // Page view index 0 is the fixed system page; home page i is at i + 1.
  final _pages = PageController(initialPage: 1);
  final _stackKey = GlobalKey();
  int _page = 0;

  /// On the fixed system page, before the first home page.
  bool _onSystem = false;

  /// On the All apps page, after the last home page.
  bool _onAllApps = false;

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

  /// Where the last-pressed tile is on screen, for its menu to sit beside.
  (String, Rect)? _pressedRect;

  @override
  void initState() {
    super.initState();
    _lifecycle; // start listening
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
    if (globalRectOf(tileContext) case final r?) _pressedRect = (tile.id, r);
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

    final geo = TileGeometry(stack.size);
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
    final at = work.find(id);
    if (at == null) return;
    // The next shown page that way (hidden pages are skipped), or a new
    // page past the last.
    final shown = work.shownPages;
    final pos = shown.indexOf(_page) + dir;
    if (pos < 0) return;
    final to = pos < shown.length ? shown[pos] : work.pages.length;
    // No new page if the tile is already alone on its page.
    if (to >= work.pages.length && work.pages[at.$1].tiles.length <= 1) return;
    unawaited(HapticFeedback.selectionClick());
    final next = work.moveTileToPage(id, to);
    setState(() {
      _work = next;
      _page = to;
    });
    unawaited(
      _pages.animateToPage(
        next.shownPages.indexOf(to) + 1,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      ),
    );
    // Keep flipping while the finger stays at the edge.
    _edgeTimer = Timer(const Duration(milliseconds: 900), () {
      if (_edgeDir == dir) _flip(dir);
    });
  }

  void _drop(int layoutId) {
    _edgeTimer?.cancel();
    _edgeDir = 0;
    // The finger lifting also ends the tile's long press; that's not a tap.
    _pressed = null;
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

  Future<void> _tileMenu(HomeTile tile, StoredLayout stored, {Rect? rect}) async {
    final app = ref.read(appCatalogProvider)[tile.app];
    if (app == null) {
      await _save(stored.id, (h) => h.removeTile(tile.id));
      return;
    }
    rect ??= _pressedRect?.$1 == tile.id ? _pressedRect?.$2 : null;
    await showTileMenu(
      context,
      tile: rect,
      menu: TileMenu(
        app: app,
        quickActions: _editing ? const [] : quickActionsFor(app.id),
        onQuick: (a) => a.run(context, ref),
        onOpen: () => _open(app, null),
        onEditPage: app.page == null ? null : () => unawaited(openApp(context, app.id, edit: true)),
        onChangeSize: app.widgets.isEmpty
            ? null
            : () => unawaited(
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => TileSizeSheet(
                    app: app,
                    tile: tile,
                    onResize: (size, widget) =>
                        _save(stored.id, (h) => h.resizeTile(tile.id, size, widget: widget)),
                  ),
                ),
              ),
        onRemove: app.removable ? () => _remove(tile, stored) : null,
        onShare: ref.read(shareableAppsProvider).any((a) => a.id == app.id)
            ? () => unawaited(_share(app))
            : null,
        onDeleteApp: switch (app.kind) {
          // Computer Setup comes with the app: it can leave Home, not the phone.
          AppKind.extension when defaultExtensionIds.contains(app.id) => null,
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
            DangerButton(label: action, onPressed: () => Navigator.pop(ctx, true)),
          ],
        ),
      ) ??
      false;

  Future<void> _share(AppSpec app) async {
    final bundle = await bundleForApp(ref, app);
    if (mounted) await shareBundle(context, ref, bundle);
  }

  Future<void> _uninstall(AppSpec app) async {
    if (!await _confirm(
      'DELETE ${app.name.toUpperCase()}?',
      'It leaves every home screen, with any changes you made to it. You can get it again from the Store.',
      'DELETE',
    )) {
      return;
    }
    await ref.read(installedExtensionsProvider.notifier).uninstall(app.id);
  }

  Future<void> _deleteCustom(AppSpec app, StoredLayout stored) async {
    if (!await _confirm(
      'DELETE ${app.name.toUpperCase()}?',
      'You made this app, so it\'s gone for good. Share it first if you want to keep a copy.',
      'DELETE',
    )) {
      return;
    }
    await ref.read(layoutsProvider.notifier).edit(stored.id, (l) => l.removePage(app.id));
  }

  Future<void> _add(StoredLayout stored) async {
    final added = await showModalBottomSheet<AddChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => AddSheet(home: stored.layout.home),
    );
    if (added == null || !mounted) return;
    switch (added) {
      case AddTile(:final tile):
        await _save(stored.id, (h) => h.addTile(tile, pageIndex: _page));
      case NewApp():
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
    // Home pages as the page view has them: shown ones only, then All apps.
    final shown = home.shownPages;
    final page = shown.contains(_page) ? _page : shown.first;
    // The Keyboard widget types from here, so home holds a keyboard field
    // while it's in front (an open app holds its own).
    final inFront = ModalRoute.of(context)?.isCurrent ?? true;
    final typing = inFront && ref.watch(liveKeyboardProvider);
    final keyboardHeight = MediaQuery.viewInsetsOf(context).bottom;
    // Typing live from a page with a trackpad: the keyboard would cover it.
    // The trackpad is drawn over its own tile instead, shrinking only as far
    // as the keys need; it stays until the keyboard is all the way down, so
    // opening and closing follow the keyboard without a jump.
    final pad = _onSystem || _onAllApps
        ? null
        : home.pages[page].tiles
              .where((t) => t.app == AppIds.keysMouse && t.widget == 'trackpad')
              .firstOrNull;
    final padWhileTyping = pad != null && (typing || (_padShown && keyboardHeight > 0));
    _padShown = padWhileTyping;
    // A text field on home (the Chat widget, on the bottom row) has the
    // keyboard: slide the grid up just enough to keep that row above it.
    final lift = !inFront || typing || padWhileTyping || keyboardHeight == 0
        ? 0.0
        : _liftFor(keyboardHeight);
    _lift = lift;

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
        // A drag follows the finger from here, not from the tile: carried to
        // another page, the tile (and the gesture it started) leaves the
        // page it came from, which would strand the drag mid-air.
        body: Listener(
          onPointerMove: (e) {
            if (_dragId != null) _dragTo(e.position);
          },
          onPointerUp: (_) {
            if (_dragId != null) _drop(stored.id);
          },
          onPointerCancel: (_) {
            if (_dragId != null) _drop(stored.id);
          },
          child: Stack(
            children: [
              Positioned.fill(
                child: CellBackground(
                  // Keep the bottom inset while the keyboard is up (iOS
                  // reports it as 0 then), so the grid doesn't grow and
                  // every tile shift a little.
                  child: SafeArea(
                    maintainBottomViewPadding: true,
                    child: Column(
                      children: [
                        // While editing, as on iOS: just "+" and Done, with
                        // room to breathe; the dongle status comes back after.
                        if (editing)
                          SizedBox(
                            height: DongleHeader.height,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              child: Row(
                                children: [
                                  IconButton.outlined(
                                    tooltip: 'Add an app or widget',
                                    onPressed: () => _add(stored),
                                    icon: const Icon(Icons.add),
                                  ),
                                  const Spacer(),
                                  FilledButton(
                                    onPressed: () => _setEditing(false),
                                    child: const Text('DONE'),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else
                          DongleHeader(
                            trailing: [
                              IconButton(
                                tooltip: 'Search',
                                onPressed: () => unawaited(openHomeSearch(context)),
                                icon: const Icon(Icons.search),
                              ),
                            ],
                          ),
                        Expanded(
                          child: ClipRect(
                            child: Transform.translate(
                              offset: Offset(0, -lift),
                              child: LayoutBuilder(
                                builder: (context, box) {
                                  final geo = TileGeometry(box.biggest);
                                  // The typing view lines up with the grid.
                                  _geo = geo;
                                  // Pull down anywhere on a page (not on
                                  // the trackpad, which keeps its touches)
                                  // for search, as on iOS.
                                  return GestureDetector(
                                    onVerticalDragEnd: editing
                                        ? null
                                        : (d) {
                                            if ((d.primaryVelocity ?? 0) > 250) {
                                              unawaited(openHomeSearch(context));
                                            }
                                          },
                                    child: Stack(
                                      key: _stackKey,
                                      children: [
                                        GestureDetector(
                                          behavior: HitTestBehavior.translucent,
                                          // Screen readers get there from a tile's menu instead.
                                          excludeFromSemantics: true,
                                          // Hold an empty spot for wiggle mode; tap one to leave it.
                                          // The system page can't be edited.
                                          onLongPress: editing || _onSystem || _onAllApps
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
                                            itemCount: shown.length + 2,
                                            onPageChanged: (i) => setState(() {
                                              _onSystem = i == 0;
                                              _onAllApps = i == shown.length + 1;
                                              if (i > 0 && i <= shown.length) _page = shown[i - 1];
                                            }),
                                            itemBuilder: (context, i) => i == 0
                                                ? SystemPage(
                                                    key: const ValueKey('system-page'),
                                                    geo: geo,
                                                    apps: apps,
                                                  )
                                                : i > shown.length
                                                ? const AllAppsPage(key: ValueKey('all-apps'))
                                                : TileGrid(
                                                    key: ValueKey(home.pages[shown[i - 1]].id),
                                                    tiles: home.pages[shown[i - 1]].tiles,
                                                    geo: geo,
                                                    apps: apps,
                                                    layout: stored.layout,
                                                    editing: editing,
                                                    wiggle: _wiggle,
                                                    hiddenId:
                                                        _dragId ?? (padWhileTyping ? pad.id : null),
                                                    onOpen: _open,
                                                    onPressStart: _pressStart,
                                                    onPressMove: _pressMove,
                                                    onPressEnd: (t) => _pressEnd(t, stored),
                                                    onMenu: (t, rect) =>
                                                        _tileMenu(t, stored, rect: rect),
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
                                                    stack?.globalToLocal(_finger - _grab) ??
                                                    Offset.zero;
                                                final tile = home.pages[p].tiles[t];
                                                return Positioned(
                                                  left: at.dx,
                                                  top: at.dy,
                                                  width: _dragSize.width,
                                                  height: _dragSize.height,
                                                  child: IgnorePointer(
                                                    child: Transform.scale(
                                                      scale: 1.08,
                                                      child: TileView(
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
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                        // Hold the dots to see every page small: hide, show or
                        // move pages, as on iOS.
                        Semantics(
                          onLongPressHint: 'edit pages',
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onLongPress: () {
                              final size = _geo?.size;
                              if (size == null) return;
                              unawaited(HapticFeedback.mediumImpact());
                              unawaited(showPageOverview(context, pageSize: size));
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 60, vertical: 6),
                              child: PageDots(
                                count: shown.length,
                                current: shown.indexOf(page),
                                onSystem: _onSystem,
                                onAllApps: _onAllApps,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (inFront)
                const Positioned(left: 0, top: 0, right: 0, child: LiveKeyboardCapture()),
              // Over the trackpad's own tile (hidden meanwhile), below the
              // dongle button: the same widget in the same place, as tall as
              // it is on home or as the keys leave room for. Its keyboard
              // button closes it, so the bar has no button of its own.
              if (padWhileTyping)
                Positioned(
                  left: 0,
                  right: 0,
                  top: MediaQuery.paddingOf(context).top + DongleHeader.height,
                  bottom: 0,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, box) {
                            final geo = _geo;
                            final at = HomeGrid.pack(home.pages[page].tiles).of(pad.id);
                            if (geo == null || at == null) return const SizedBox.shrink();
                            // Its own tile's place and size, sliding up when
                            // the keys reach it and shrinking only once it's
                            // at the top.
                            final tile = geo.box(at.col, at.row, pad.size);
                            final height = tile.height.clamp(
                              0.0,
                              (box.maxHeight - geo.gap * 2).clamp(0.0, double.infinity),
                            );
                            final top = tile.top.clamp(
                              geo.gap,
                              (box.maxHeight - geo.gap - height).clamp(geo.gap, double.infinity),
                            );
                            final r = Rect.fromLTWH(tile.left, top, tile.width, height);
                            return Stack(
                              children: [
                                Positioned.fromRect(
                                  rect: r,
                                  child: TileFrame(child: TrackpadTile(size: pad.size)),
                                ),
                                // Its label, as on home, riding the bottom edge.
                                Positioned(
                                  left: r.left,
                                  top: r.bottom + TileGeometry.labelGap,
                                  width: r.width,
                                  height: TileGeometry.labelHeight,
                                  child: Text(
                                    apps[pad.app]?.name ?? '',
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                    style: CbType.mono(
                                      10,
                                      scheme.onSurface,
                                      weight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                      if (typing || keyboardHeight > 0)
                        _TypingBar(keyboardUp: keyboardHeight > 0, showHide: false),
                      SizedBox(height: keyboardHeight),
                    ],
                  ),
                )
              else if (typing)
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
      ),
    );
  }
}

/// Above the keyboard while typing from the home screen: the key bar, for
/// modifiers, esc, tab and the arrows, and a button to stop.
class _TypingBar extends ConsumerWidget {
  final bool keyboardUp;

  /// Whether it has its own button to put the keyboard away (not when the
  /// trackpad above it has one).
  final bool showHide;

  const _TypingBar({required this.keyboardUp, this.showHide = true});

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
            Expanded(child: KeyBar(padding: EdgeInsets.fromLTRB(12, 8, showHide ? 4 : 12, 8))),
            if (showHide) ...[
              IconButton(
                tooltip: 'Hide keyboard',
                onPressed: () => ref.read(liveKeyboardProvider.notifier).set(false),
                icon: Icon(Icons.keyboard_hide_outlined, color: scheme.primary),
              ),
              const SizedBox(width: 4),
            ],
          ],
        ),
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
