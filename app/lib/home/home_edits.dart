import '../workspace/model.dart';
import 'home_model.dart';

/// Changes to the home screen. Each returns a new, [normalized] spec: every
/// page fits its grid (what doesn't fit moves to the front of the next page,
/// as on iOS) and there are no empty pages except a lone first one.
extension HomeEdits on HomeSpec {
  HomeSpec normalized() {
    final out = <HomePage>[];
    var carry = <HomeTile>[];
    for (var i = 0; i < pages.length || carry.isNotEmpty; i++) {
      final page = i < pages.length ? pages[i] : HomePage.of(const []);
      final packed = HomeGrid.pack([...carry, ...page.tiles]);
      carry = packed.overflow;
      // In the order they had, minus those carried over.
      out.add(page.withTiles([for (final p in packed.placed) p.tile]));
    }
    final nonEmpty = [
      for (final p in out)
        if (p.tiles.isNotEmpty) p,
    ];
    return HomeSpec(pages: nonEmpty.isEmpty ? [out.first.withTiles(const [])] : nonEmpty);
  }

  HomeSpec _mapPages(HomePage Function(HomePage) f) =>
      HomeSpec(pages: [for (final p in pages) f(p)]).normalized();

  /// Adds [tile] to page [pageIndex] (or the last page), at the end.
  HomeSpec addTile(HomeTile tile, {int? pageIndex}) {
    final i = (pageIndex ?? pages.length - 1).clamp(0, pages.length - 1);
    return HomeSpec(
      pages: [
        for (final (j, p) in pages.indexed) j == i ? p.withTiles([...p.tiles, tile]) : p,
      ],
    ).normalized();
  }

  /// Adds [app]'s icon to the first page with room, unless it's already there.
  HomeSpec addIcon(String app) {
    if (hasIcon(app)) return this;
    final tile = HomeTile.icon(app);
    for (final (i, p) in pages.indexed) {
      if (!p.hidden && HomeGrid.fits([...p.tiles, tile])) return addTile(tile, pageIndex: i);
    }
    return HomeSpec(
      pages: [
        ...pages,
        HomePage.of([tile]),
      ],
    );
  }

  HomeSpec removeTile(String id) => _mapPages(
    (p) => p.withTiles([
      for (final t in p.tiles)
        if (t.id != id) t,
    ]),
  );

  /// Every tile of [app] gone (it was uninstalled or deleted).
  HomeSpec removeApp(String app) => _mapPages(
    (p) => p.withTiles([
      for (final t in p.tiles)
        if (t.app != app) t,
    ]),
  );

  /// Tile [id] at [size]: the icon for [TileSize.icon], else widget [widget].
  HomeSpec resizeTile(String id, TileSize size, {String? widget}) => _mapPages(
    (p) => p.withTiles([
      for (final t in p.tiles)
        if (t.id != id)
          t
        else if (size == TileSize.icon)
          t.copyWith(widget: () => null, size: TileSize.icon)
        else
          t.copyWith(widget: () => widget ?? t.widget, size: size),
    ]),
  );

  /// Replaces page [index]'s tiles (a drag finished there).
  HomeSpec withPageTiles(int index, List<HomeTile> tiles) =>
      HomeSpec(pages: [for (final (i, p) in pages.indexed) i == index ? p.withTiles(tiles) : p]);

  /// Takes tile [id] off its page and puts it at the end of page [to],
  /// adding a page if [to] is one past the last. Not normalized: a drag in
  /// progress keeps the empty page it left until it's dropped.
  HomeSpec moveTileToPage(String id, int to) {
    final at = find(id);
    if (at == null) return this;
    final tile = pages[at.$1].tiles[at.$2];
    final list = [
      for (final p in pages)
        p.withTiles([
          for (final t in p.tiles)
            if (t.id != id) t,
        ]),
      if (to >= pages.length) HomePage.of(const []),
    ];
    list[to] = list[to].withTiles([...list[to].tiles, tile]);
    return HomeSpec(pages: list);
  }
}

extension NewApps on Layout {
  /// Adds the icon of each app in [builtIn] this layout hasn't been offered
  /// yet, and remembers they were. Unchanged (identical) if there are none.
  Layout offerNewApps(Iterable<String> builtIn) {
    final fresh = [
      for (final id in builtIn)
        if (!seenApps.contains(id)) id,
    ];
    if (fresh.isEmpty) return this;
    var h = home;
    for (final id in fresh) {
      h = h.addIcon(id);
    }
    return copyWith(home: h, seenApps: {...seenApps, ...fresh});
  }
}

extension RetiredApps on Layout {
  /// The Keyboard app (briefly built in) became Keys & Mouse's Keyboard
  /// widget: its tiles turn into that widget where they were, at the widest
  /// size that still fits the page (4×1, 3×1, then 2×1), and any saved copy
  /// of its page goes. Unchanged (identical) if it had none.
  Layout retireKeyboardApp() {
    const old = 'keyboard';
    if (!home.tiles.any((t) => t.app == old) && page(old) == null) return this;

    List<HomeTile> swap(List<HomeTile> tiles) {
      var out = tiles;
      for (final (i, t) in tiles.indexed) {
        if (t.app != old) continue;
        HomeTile widget(TileSize s) =>
            HomeTile(id: t.id, app: 'keys_mouse', widget: 'keyboard', size: s);
        final sizes = [TileSize.wide4, TileSize.wide3, TileSize.wide2];
        final fitting = sizes.where((s) => HomeGrid.fits([...out]..[i] = widget(s)));
        out = [...out]..[i] = widget(fitting.firstOrNull ?? TileSize.wide4);
      }
      return out;
    }

    return copyWith(
      home: HomeSpec(pages: [for (final p in home.pages) p.withTiles(swap(p.tiles))]).normalized(),
      pages: [
        for (final p in pages)
          if (p.id != old) p,
      ],
    );
  }

  /// History merged into Clipboard, whose page already lists it: a History
  /// icon becomes a Clipboard icon (or goes, if Clipboard has one already),
  /// the Recent widget moves to Clipboard where it was, and any saved copy
  /// of History's page goes. Unchanged (identical) if it had none.
  Layout retireHistoryApp() {
    const old = 'history';
    const into = 'clipboard';
    if (!home.tiles.any((t) => t.app == old) && page(old) == null) return this;

    var hasIcon = home.tiles.any((t) => t.app == into && t.isIcon);
    List<HomeTile> swap(List<HomeTile> tiles) {
      final out = <HomeTile>[];
      for (final t in tiles) {
        if (t.app != old) {
          out.add(t);
        } else if (!t.isIcon) {
          out.add(HomeTile(id: t.id, app: into, widget: t.widget, size: t.size));
        } else if (!hasIcon) {
          out.add(HomeTile(id: t.id, app: into));
          hasIcon = true;
        }
      }
      return out;
    }

    return copyWith(
      home: HomeSpec(pages: [for (final p in home.pages) p.withTiles(swap(p.tiles))]).normalized(),
      pages: [
        for (final p in pages)
          if (p.id != old) p,
      ],
    );
  }

  /// Apps that no longer exist ([ids]) come off: their tiles and any saved
  /// copy of their page. Unchanged (identical) if it had none.
  Layout retireApps(Iterable<String> ids) {
    final gone = ids.toSet();
    if (!home.tiles.any((t) => gone.contains(t.app)) && !pages.any((p) => gone.contains(p.id))) {
      return this;
    }
    var h = home;
    for (final id in gone) {
      h = h.removeApp(id);
    }
    return copyWith(
      home: h,
      pages: [
        for (final p in pages)
          if (!gone.contains(p.id)) p,
      ],
    );
  }

  /// The system apps ([ids]: Store, Settings, Dongles, Computer Setup) live
  /// on the fixed page before the first one, so their tiles come off the
  /// editable pages. Unchanged (identical) if it had none.
  Layout retireSystemApps(Iterable<String> ids) {
    final gone = ids.toSet();
    if (!home.tiles.any((t) => gone.contains(t.app))) return this;
    var h = home;
    for (final id in gone) {
      h = h.removeApp(id);
    }
    return copyWith(home: h);
  }
}
