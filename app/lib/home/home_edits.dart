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
      if (HomeGrid.fits([...p.tiles, tile])) return addTile(tile, pageIndex: i);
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
