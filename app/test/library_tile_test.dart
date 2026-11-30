import 'package:clipbridge/home/home_model.dart';
import 'package:clipbridge/home/library_tile.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/state/library_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _unsorted = Category(id: Category.unsortedId, name: 'Unsorted');
const _secrets = Category(id: 2, name: 'Secrets', sensitive: true);

class _Library extends LibraryController {
  final List<LibraryItem> items;
  _Library(this.items);

  @override
  Future<LibraryState> build() async =>
      LibraryState(categories: const [_unsorted, _secrets], items: items);
}

List<LibraryItem> snippets(int n) => [
  for (var i = 1; i <= n; i++)
    LibraryItem.text(
      'Snippet number $i with a long body that never fits on one line of the widget',
      name: 'Snippet $i',
    ),
];

Future<void> pumpTile(WidgetTester tester, List<LibraryItem> items, {double height = 360}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [libraryProvider.overrideWith(() => _Library(items))],
      child: MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 340,
              height: height,
              child: const LibraryTile(size: TileSize.large),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a few snippets all show, with no scrolling', (tester) async {
    await pumpTile(tester, snippets(3));
    for (var i = 1; i <= 3; i++) {
      expect(find.text('Snippet $i'), findsOneWidget);
    }
    expect(find.byType(Scrollable), findsNothing);
    expect(find.textContaining('more'), findsNothing);
  });

  testWidgets('more than fit: the last row says how many more', (tester) async {
    await pumpTile(tester, snippets(20));
    final slots = ((360 - 22) / LibraryTile.rowHeight).floor();
    expect(find.text('Snippet ${slots - 1}'), findsOneWidget);
    expect(find.text('Snippet $slots'), findsNothing);
    expect(find.text('${20 - (slots - 1)} more · open library'), findsOneWidget);
    expect(find.byType(Scrollable), findsNothing);
    expect(tester.takeException(), isNull, reason: 'no overflow');
  });

  testWidgets('a locked category stays out of the widget', (tester) async {
    await pumpTile(tester, [
      LibraryItem.text('hunter2', name: 'Wi-Fi password', categoryId: _secrets.id),
    ]);
    expect(find.text('Wi-Fi password'), findsNothing);
    expect(find.text('Your snippets are in a locked category.'), findsOneWidget);
  });

  testWidgets('empty: says what it is for, and fits a 4x2 tile', (tester) async {
    await pumpTile(tester, const [], height: 160);
    expect(find.text('add a snippet'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'no overflow');
  });
}
