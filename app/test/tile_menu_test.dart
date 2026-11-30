import 'package:clipbridge/home/tile_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const menuKey = Key('menu');

  Future<Rect> menuFor(WidgetTester tester, Rect tile) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showTileMenu(
                context,
                tile: tile,
                menu: const SizedBox(key: menuKey, height: 360),
              ),
              child: const Text('hold'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('hold'));
    await tester.pumpAndSettle();
    return tester.getRect(find.byKey(menuKey));
  }

  testWidgets('below a small tile with room under it', (tester) async {
    const tile = Rect.fromLTWH(16, 120, 80, 80);
    final menu = await menuFor(tester, tile);
    expect(menu.top, greaterThan(tile.bottom));
  });

  testWidgets('above a tile near the bottom', (tester) async {
    const tile = Rect.fromLTWH(16, 700, 80, 80);
    final menu = await menuFor(tester, tile);
    expect(menu.bottom, lessThan(tile.top));
  });

  testWidgets('a tall tile at the top keeps the whole menu on screen', (tester) async {
    // A 4x4 trackpad under the header: no room above, not enough below.
    const tile = Rect.fromLTWH(16, 90, 361, 470);
    final menu = await menuFor(tester, tile);
    expect(menu.top, greaterThanOrEqualTo(0));
    expect(menu.bottom, lessThanOrEqualTo(852));
    expect(menu.height, 360);
  });
}
