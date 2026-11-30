import '../workspace/model.dart' show newId;

/// The home screen, as data: pages of [HomeTile]s on a [HomeGrid.columns] ×
/// [HomeGrid.rows] grid, like the iPhone's. Tiles keep an order, not
/// positions; [HomeGrid.pack] places them, so moving one tile reflows the
/// rest the way iOS does.
///
/// A 1×1 tile is an app's icon (tap opens the app). Anything bigger is one
/// of the app's widgets, used right on the home screen.

/// A tile's size in grid cells.
enum TileSize {
  icon(1, 1),
  wide2(2, 1),
  wide3(3, 1),
  wide4(4, 1),
  small(2, 2),
  medium(4, 2),
  large(4, 4);

  final int w;
  final int h;
  const TileSize(this.w, this.h);

  /// e.g. `4x2`, as written in extension manifests.
  String get label => '${w}x$h';

  static TileSize? parse(Object? s) => values.where((t) => t.label == s).firstOrNull;
}

/// One thing on the home screen: [app]'s icon, or (with [widget]) one of its widgets.
class HomeTile {
  final String id;
  final String app;

  /// The widget id within the app; null for the icon.
  final String? widget;
  final TileSize size;

  const HomeTile({required this.id, required this.app, this.widget, this.size = TileSize.icon});

  HomeTile.icon(this.app) : id = newId(), widget = null, size = TileSize.icon;

  HomeTile.widget(this.app, String this.widget, this.size) : id = newId();

  bool get isIcon => widget == null;

  factory HomeTile.fromJson(Map<String, Object?> j) {
    final size = TileSize.parse(j['size']) ?? TileSize.icon;
    final widget = j['widget'] is String ? j['widget']! as String : null;
    return HomeTile(
      id: j['id'] is String ? j['id']! as String : newId(),
      app: j['app'] is String ? j['app']! as String : '',
      // An icon has no widget and a widget is never 1x1.
      widget: size == TileSize.icon ? null : widget,
      size: widget == null ? TileSize.icon : size,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'app': app,
    'widget': ?widget,
    if (size != TileSize.icon) 'size': size.label,
  };

  HomeTile copyWith({String? Function()? widget, TileSize? size}) => HomeTile(
    id: id,
    app: app,
    widget: widget != null ? widget() : this.widget,
    size: size ?? this.size,
  );
}

class HomePage {
  final String id;
  final List<HomeTile> tiles;

  /// Left out of the home screen (but kept, tiles and all) until shown
  /// again from the page overview, as on iOS.
  final bool hidden;

  const HomePage({required this.id, required this.tiles, this.hidden = false});

  HomePage.of(this.tiles) : id = newId(), hidden = false;

  factory HomePage.fromJson(Map<String, Object?> j) => HomePage(
    id: j['id'] is String ? j['id']! as String : newId(),
    tiles: [
      if (j['tiles'] case final List<Object?> list)
        for (final t in list)
          if (t is Map) HomeTile.fromJson(t.cast()),
    ],
    hidden: j['hidden'] == true,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'tiles': [for (final t in tiles) t.toJson()],
    if (hidden) 'hidden': true,
  };

  HomePage withTiles(List<HomeTile> tiles) => HomePage(id: id, tiles: tiles, hidden: hidden);

  HomePage withHidden(bool hidden) => HomePage(id: id, tiles: tiles, hidden: hidden);
}

class HomeSpec {
  final List<HomePage> pages;

  const HomeSpec({required this.pages});

  static final empty = HomeSpec(pages: [HomePage.of(const [])]);

  factory HomeSpec.fromJson(Map<String, Object?> j) {
    final pages = [
      if (j['pages'] case final List<Object?> list)
        for (final p in list)
          if (p is Map) HomePage.fromJson(p.cast()),
    ];
    return pages.isEmpty ? empty : HomeSpec(pages: pages);
  }

  Map<String, Object?> toJson() => {
    'pages': [for (final p in pages) p.toJson()],
  };

  Iterable<HomeTile> get tiles => pages.expand((p) => p.tiles);

  /// The indexes of the pages the home screen shows, in order: those not
  /// hidden, or the first page if every one is.
  List<int> get shownPages {
    final shown = [
      for (final (i, p) in pages.indexed)
        if (!p.hidden) i,
    ];
    return shown.isEmpty ? const [0] : shown;
  }

  /// Hides or shows page [index]. The last shown page can't be hidden.
  HomeSpec withPageHidden(int index, bool hidden) {
    if (hidden && shownPages.length <= 1 && shownPages.single == index) return this;
    return HomeSpec(
      pages: [for (final (i, p) in pages.indexed) i == index ? p.withHidden(hidden) : p],
    );
  }

  /// Moves page [from] to position [to] (an index in the new order).
  HomeSpec movePage(int from, int to) {
    final list = [...pages];
    final page = list.removeAt(from);
    list.insert(to.clamp(0, list.length), page);
    return HomeSpec(pages: list);
  }

  /// Where tile [id] is: (page index, tile index), or null.
  (int, int)? find(String id) {
    for (final (p, page) in pages.indexed) {
      final t = page.tiles.indexWhere((t) => t.id == id);
      if (t >= 0) return (p, t);
    }
    return null;
  }

  bool hasIcon(String app) => tiles.any((t) => t.app == app && t.isIcon);
}

/// A tile's place on its page, in cells.
class TilePlacement {
  final HomeTile tile;
  final int col;
  final int row;

  const TilePlacement(this.tile, this.col, this.row);

  int get w => tile.size.w;
  int get h => tile.size.h;

  bool covers(int c, int r) => c >= col && c < col + w && r >= row && r < row + h;
}

class PackResult {
  final List<TilePlacement> placed;

  /// Tiles that didn't fit on the page, in order.
  final List<HomeTile> overflow;

  const PackResult(this.placed, this.overflow);

  TilePlacement? of(String tileId) => placed.where((p) => p.tile.id == tileId).firstOrNull;
}

abstract final class HomeGrid {
  static const columns = 4;
  static const rows = 6;

  /// Places [tiles] in order, each at the first free spot reading left to
  /// right, top to bottom, where it fits. An icon after a widget can fill a
  /// gap beside it, as on iOS.
  static PackResult pack(List<HomeTile> tiles) {
    final used = List.generate(rows, (_) => List.filled(columns, false));
    final placed = <TilePlacement>[];
    final overflow = <HomeTile>[];

    bool free(int c, int r, TileSize s) {
      if (c + s.w > columns || r + s.h > rows) return false;
      for (var y = r; y < r + s.h; y++) {
        for (var x = c; x < c + s.w; x++) {
          if (used[y][x]) return false;
        }
      }
      return true;
    }

    for (final t in tiles) {
      TilePlacement? spot;
      search:
      for (var r = 0; r < rows; r++) {
        for (var c = 0; c < columns; c++) {
          if (free(c, r, t.size)) {
            spot = TilePlacement(t, c, r);
            break search;
          }
        }
      }
      if (spot == null) {
        overflow.add(t);
        continue;
      }
      for (var y = spot.row; y < spot.row + t.size.h; y++) {
        for (var x = spot.col; x < spot.col + t.size.w; x++) {
          used[y][x] = true;
        }
      }
      placed.add(spot);
    }
    return PackResult(placed, overflow);
  }

  static bool fits(List<HomeTile> tiles) => pack(tiles).overflow.isEmpty;

  /// The order of [tiles] (which mustn't include [moving]) with [moving]
  /// inserted where it lands closest to cell ([col], [row]). On a full page
  /// it still goes in, as on iOS: the tiles that no longer fit overflow, and
  /// [HomeEdits.normalized] carries them to the next page on drop. Orders
  /// that push fewer tiles off win. Null only if [moving] can't be placed
  /// even then.
  static List<HomeTile>? insertNear(List<HomeTile> tiles, HomeTile moving, int col, int row) {
    List<HomeTile>? best;
    var bestScore = double.infinity;
    for (var i = 0; i <= tiles.length; i++) {
      final order = [...tiles]..insert(i, moving);
      final packed = pack(order);
      final at = packed.of(moving.id);
      if (at == null) continue;
      final dx = (at.col - col).toDouble(), dy = (at.row - row).toDouble();
      // Rows count more than columns, so a tile stays on the row it's dragged to.
      final score = packed.overflow.length * 1000 + dx * dx + dy * dy * 4;
      if (score < bestScore) {
        bestScore = score;
        best = order;
      }
    }
    return best;
  }
}
