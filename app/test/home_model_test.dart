import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/home/home_edits.dart';
import 'package:clipbridge/home/home_model.dart';
import 'package:clipbridge/home/pixel_icons.dart';
import 'package:clipbridge/workspace/model.dart';

HomeTile icon(String id) => HomeTile(id: id, app: id);
HomeTile widget(String id, TileSize size) => HomeTile(id: id, app: id, widget: 'w', size: size);

/// Where each tile was placed, as `id@col,row`.
List<String> where(List<HomeTile> tiles) => [
  for (final p in HomeGrid.pack(tiles).placed) '${p.tile.id}@${p.col},${p.row}',
];

void main() {
  group('packing', () {
    test('icons fill rows left to right, four to a row', () {
      expect(where([for (var i = 0; i < 6; i++) icon('$i')]), [
        '0@0,0',
        '1@1,0',
        '2@2,0',
        '3@3,0',
        '4@0,1',
        '5@1,1',
      ]);
    });

    test('an icon after a widget fills the gap beside it', () {
      expect(where([icon('a'), widget('w', TileSize.small), icon('b'), icon('c')]), [
        'a@0,0',
        'w@1,0',
        'b@3,0',
        'c@0,1',
      ]);
    });

    test('what doesn\'t fit on a page overflows, in order', () {
      final tiles = [widget('big', TileSize.large), widget('mid', TileSize.medium), icon('x')];
      final packed = HomeGrid.pack(tiles);
      expect(packed.overflow.map((t) => t.id), ['x']);
      expect(HomeGrid.fits(tiles), isFalse);
      expect(HomeGrid.fits(tiles.take(2).toList()), isTrue);
    });

    test('a dragged tile goes where it lands closest to the finger', () {
      final others = [for (var i = 0; i < 6; i++) icon('$i')];
      final moving = icon('m');
      final order = HomeGrid.insertNear(others, moving, 0, 0)!;
      expect(order.first.id, 'm');
      final later = HomeGrid.insertNear(others, moving, 2, 1)!;
      expect(where(later), contains('m@2,1'));
    });

    test('a tile dragged onto a full page goes in and pushes the last one off', () {
      // Dragging an icon from page 2 onto a full page 1 used to find no spot.
      final full = [for (var i = 0; i < 24; i++) icon('$i')];
      final order = HomeGrid.insertNear(full, icon('m'), 1, 0)!;
      final packed = HomeGrid.pack(order);
      expect(where(order), contains('m@1,0'));
      expect(packed.overflow.map((t) => t.id), ['23'], reason: 'only the last tile moves on');

      // A big widget pushes off as many as it needs to, and still lands.
      final big = HomeGrid.insertNear(
        [widget('a', TileSize.large), widget('b', TileSize.medium)],
        widget('c', TileSize.large),
        0,
        0,
      )!;
      expect(HomeGrid.pack(big).of('c'), isNotNull);
    });
  });

  group('edits', () {
    HomeSpec home(List<List<HomeTile>> pages) => HomeSpec(
      pages: [for (final (i, t) in pages.indexed) HomePage(id: 'p$i', tiles: t)],
    );

    test('growing a tile pushes what no longer fits to the next page', () {
      final h = home([
        [for (var i = 0; i < 24; i++) icon('$i')],
      ]);
      final grown = h.resizeTile('0', TileSize.small, widget: 'w');
      expect(grown.pages, hasLength(2));
      expect(grown.pages[1].tiles.map((t) => t.id), ['21', '22', '23']);
      expect(grown.tiles.firstWhere((t) => t.id == '0').size, TileSize.small);
    });

    test('shrinking back to an icon clears the widget', () {
      final h = home([
        [widget('w', TileSize.wide4)],
      ]).resizeTile('w', TileSize.icon);
      expect(h.tiles.single.isIcon, isTrue);
      expect(h.tiles.single.size, TileSize.icon);
    });

    test('removing tiles drops empty pages, but keeps one', () {
      final h = home([
        [icon('a')],
        [icon('b')],
      ]);
      expect(h.removeTile('b').pages, hasLength(1));
      expect(h.removeTile('a').removeTile('b').pages.single.tiles, isEmpty);
    });

    test('addIcon uses the first page with room and never doubles up', () {
      final full = home([
        [for (var i = 0; i < 24; i++) icon('$i')],
        [icon('z')],
      ]);
      final added = full.addIcon('new');
      expect(added.pages[1].tiles.map((t) => t.app), ['z', 'new']);
      expect(added.addIcon('new').tiles.where((t) => t.app == 'new'), hasLength(1));
    });

    test('removeApp takes every tile of it', () {
      final h = home([
        [icon('a'), widget('a', TileSize.wide2), icon('b')],
      ]);
      expect(h.removeApp('a').tiles.map((t) => t.app), ['b']);
    });

    test('moving a tile to the next page can make a new page; drop tidies up', () {
      final h = home([
        [icon('a'), icon('b')],
      ]);
      final moved = h.moveTileToPage('b', 1);
      expect(moved.pages, hasLength(2));
      expect(moved.pages[1].tiles.map((t) => t.id), ['b']);
      final back = moved.moveTileToPage('b', 0);
      expect(back.pages[1].tiles, isEmpty, reason: 'kept while dragging');
      expect(back.normalized().pages, hasLength(1));
    });
  });

  test('a new built-in app is offered once, and stays gone if removed', () {
    final l = Layout(
      name: 'l',
      pages: const [],
      home: HomeSpec.empty.addIcon('store'),
      seenApps: const {'store'},
    );
    final offered = l.offerNewApps(['store', 'keyboard']);
    expect(offered.home.hasIcon('keyboard'), isTrue);
    expect(offered.seenApps, {'store', 'keyboard'});
    expect(offered.offerNewApps(['store', 'keyboard']), same(offered));

    final removed = offered.copyWith(home: offered.home.removeApp('keyboard'));
    expect(removed.offerNewApps(['store', 'keyboard']).home.hasIcon('keyboard'), isFalse);
    expect(Layout.fromJson({'format': 2, 'name': 'x'}).seenApps, Layout.firstApps);
  });

  test('the old Keyboard app\'s icon becomes the Keyboard widget where it was', () {
    final l = Layout(
      name: 'l',
      pages: [PageSpec(id: 'keyboard', title: 'KEYBOARD', sections: const [])],
      home: HomeSpec(
        pages: [
          HomePage(
            id: 'p',
            tiles: [
              icon('a'),
              HomeTile(id: 'k', app: 'keyboard'),
              icon('b'),
            ],
          ),
        ],
      ),
    );
    final done = l.retireKeyboardApp();
    expect(done.page('keyboard'), isNull);
    final k = done.home.tiles.singleWhere((t) => t.id == 'k');
    expect((k.app, k.widget, k.size), ('keys_mouse', 'keyboard', TileSize.wide4));
    expect(done.home.tiles.map((t) => t.id), ['a', 'k', 'b']);
    expect(done.retireKeyboardApp(), same(done));

    // On a nearly full page it takes the widest size that still fits.
    final full = Layout(
      name: 'f',
      pages: const [],
      home: HomeSpec(
        pages: [
          HomePage(
            id: 'p',
            tiles: [
              for (var i = 0; i < 22; i++) icon('$i'),
              HomeTile(id: 'k', app: 'keyboard'),
            ],
          ),
        ],
      ),
    ).retireKeyboardApp();
    expect(full.home.pages, hasLength(1));
    expect(full.home.tiles.singleWhere((t) => t.id == 'k').size, TileSize.wide2);
  });

  test('History folds into Clipboard: its widget moves, its icon goes or becomes Clipboard', () {
    Layout withTiles(List<HomeTile> tiles) => Layout(
      name: 'h',
      pages: [PageSpec(id: 'history', title: 'HISTORY', sections: const [])],
      home: HomeSpec(
        pages: [HomePage(id: 'p', tiles: tiles)],
      ),
    );
    const recent = HomeTile(id: 'r', app: 'history', widget: 'recent', size: TileSize.medium);

    // Without a Clipboard icon, History's icon becomes one where it was.
    final a = withTiles([icon('a'), const HomeTile(id: 'h', app: 'history'), recent]);
    final doneA = a.retireHistoryApp();
    expect(doneA.page('history'), isNull);
    expect(doneA.home.tiles.map((t) => (t.id, t.app, t.widget)), [
      ('a', 'a', null),
      ('h', 'clipboard', null),
      ('r', 'clipboard', 'recent'),
    ]);
    expect(doneA.home.tiles.last.size, TileSize.medium);
    expect(doneA.retireHistoryApp(), same(doneA));

    // With one already, History's icon just goes.
    final b = withTiles([
      const HomeTile(id: 'c', app: 'clipboard'),
      const HomeTile(id: 'h', app: 'history'),
    ]).retireHistoryApp();
    expect(b.home.tiles.map((t) => t.id), ['c']);
  });

  test('system apps come off the editable pages: icons and widgets go', () {
    final l = Layout(
      name: 'd',
      pages: const [],
      home: HomeSpec(
        pages: [
          HomePage(
            id: 'p',
            tiles: [
              icon('a'),
              const HomeTile(id: 'd', app: 'dongles'),
              const HomeTile(id: 'w', app: 'dongles', widget: 'connection', size: TileSize.wide4),
            ],
          ),
        ],
      ),
    );
    final done = l.retireSystemApps(const ['store', 'dongles']);
    expect(done.home.tiles.map((t) => t.id), ['a']);
    expect(done.retireSystemApps(const ['store', 'dongles']), same(done));
  });

  test('retired Store apps go: their tiles and saved page, nothing else', () {
    final l = Layout(
      name: 'r',
      pages: [
        PageSpec(id: 'ducky', title: 'DUCKY', sections: const []),
        PageSpec(id: 'mine', title: 'MINE', sections: const []),
      ],
      home: HomeSpec(
        pages: [
          HomePage(
            id: 'p',
            tiles: [
              icon('a'),
              const HomeTile(id: 'd', app: 'ducky'),
              const HomeTile(id: 'w', app: 'ducky', widget: 'payloads', size: TileSize.medium),
            ],
          ),
        ],
      ),
    );
    final done = l.retireApps(const {'ducky'});
    expect(done.home.tiles.map((t) => t.id), ['a']);
    expect(done.pages.map((p) => p.id), ['mine']);
    expect(done.retireApps(const {'ducky'}), same(done));
  });

  test('tiles round-trip, and bad sizes become icons', () {
    final h = HomeSpec(
      pages: [
        HomePage(id: 'p', tiles: [icon('a'), widget('b', TileSize.medium)]),
      ],
    );
    final again = HomeSpec.fromJson((jsonDecode(jsonEncode(h.toJson())) as Map).cast());
    expect(again.toJson(), h.toJson());
    final odd = HomeTile.fromJson({'id': 'x', 'app': 'a', 'widget': 'w', 'size': '9x9'});
    expect(odd.isIcon, isTrue);
  });

  test('pixel icons are all 12 × 12', () {
    for (final MapEntry(:key, :value) in PixelIcons.glyphs.entries) {
      expect(value, hasLength(PixelIcons.size), reason: key);
      for (final row in value) {
        expect(row.length, PixelIcons.size, reason: '$key: "$row"');
        expect(row, matches(RegExp(r'^[.#]+$')), reason: key);
      }
    }
  });

  group('hidden pages', () {
    HomeSpec three() => HomeSpec(
      pages: [
        HomePage.of([HomeTile.icon('a')]),
        HomePage.of([HomeTile.icon('b')]),
        HomePage.of([HomeTile.icon('c')]),
      ],
    );

    test('a hidden page keeps its tiles, round-trips, and is left out of the shown ones', () {
      final h = three().withPageHidden(1, true);
      expect(h.shownPages, [0, 2]);
      expect(h.pages[1].tiles.single.app, 'b');
      final back = HomeSpec.fromJson(jsonDecode(jsonEncode(h.toJson())) as Map<String, Object?>);
      expect(back.pages[1].hidden, isTrue);
      expect(back.shownPages, [0, 2]);
      expect(h.withPageHidden(1, false).shownPages, [0, 1, 2]);
    });

    test('the last shown page can\'t be hidden', () {
      final h = three().withPageHidden(0, true).withPageHidden(1, true);
      expect(h.shownPages, [2]);
      expect(h.withPageHidden(2, true).shownPages, [2]);
    });

    test('pages move, keeping whether they\'re hidden', () {
      final h = three().withPageHidden(0, true).movePage(0, 2);
      expect([for (final p in h.pages) p.tiles.single.app], ['b', 'c', 'a']);
      expect(h.pages[2].hidden, isTrue);
    });

    test('a new icon never lands on a hidden page', () {
      final h = HomeSpec(pages: [HomePage.of(const [])]).withPageHidden(0, false);
      final hidden = HomeSpec(
        pages: [
          HomePage.of([HomeTile.icon('a')]).withHidden(true),
          HomePage.of([HomeTile.icon('b')]),
        ],
      ).addIcon('x');
      expect([for (final t in hidden.pages[0].tiles) t.app], ['a']);
      expect([for (final t in hidden.pages[1].tiles) t.app], ['b', 'x']);
      expect(h.addIcon('y').pages.single.tiles.single.app, 'y');
    });
  });
}
