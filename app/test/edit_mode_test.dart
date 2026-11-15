import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/ble/known_dongle.dart';
import 'package:clipbridge/history/clip_entry.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/screens/app_root.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/history_controller.dart';
import 'package:clipbridge/state/layout_controller.dart';
import 'package:clipbridge/state/library_controller.dart';
import 'package:clipbridge/state/navigation.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/modules/action_button.dart';
import 'package:clipbridge/workspace/modules/key_bar.dart';

import 'support/layouts.dart';
import 'support/memory_layouts.dart';

class _NoDongle extends DongleController {
  @override
  DongleState build() => const DongleState();

  @override
  Future<List<NearbyDongle>> scanNearby({Duration duration = Duration.zero}) async => [];
}

class _EmptyHistory extends HistoryController {
  @override
  Future<List<ClipEntry>> build() async => [];
}

class _EmptyLibrary extends LibraryController {
  @override
  Future<LibraryState> build() async => const LibraryState(
    categories: [Category(id: Category.unsortedId, name: 'Unsorted')],
    items: [],
  );
}

late MemoryLayoutRepository repo;

/// The real app shell on the real layout controller, with layouts in memory.
Future<ProviderContainer> pump(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({Walkthrough.seenKey: true});
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  repo = MemoryLayoutRepository();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongleProvider.overrideWith(_NoDongle.new),
        historyProvider.overrideWith(_EmptyHistory.new),
        libraryProvider.overrideWith(_EmptyLibrary.new),
        layoutRepositoryProvider.overrideWith((_) async => repo),
        templatesFromDisk(),
      ],
      child: MaterialApp(theme: CbTheme.light(), home: const AppRoot()),
    ),
  );
  await tester.pumpAndSettle();
  final c = ProviderScope.containerOf(tester.element(find.byType(AppRoot)));
  c.read(shellOpenProvider.notifier).open();
  await tester.pumpAndSettle();
  return c;
}

/// What's saved: the default layout's pages, by title.
List<String> savedTitles() => [for (final p in repo.layouts.values.single.$1.pages) p.title];

Future<void> enterEditMode(WidgetTester tester, String tab) async {
  await tester.longPress(find.text(tab).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('holding a tab edits that page; DONE leaves edit mode', (tester) async {
    final c = await pump(tester);
    await enterEditMode(tester, 'LIBRARY');
    expect(c.read(editModeProvider), isTrue);
    expect(c.read(selectedPageProvider), 'library');
    expect(find.bySemanticsLabel('Editing library'), findsOneWidget);
    expect(find.bySemanticsLabel('Edit Library'), findsOneWidget);
    expect(find.text('add a section'), findsOneWidget);

    await tester.tap(find.text('DONE'));
    await tester.pumpAndSettle();
    expect(c.read(editModeProvider), isFalse);
    expect(find.bySemanticsLabel('Editing library'), findsNothing);
    expect(find.bySemanticsLabel('Edit Library'), findsNothing);
  });

  testWidgets('adds a tool button through its settings, and saves it', (tester) async {
    await pump(tester);
    await enterEditMode(tester, 'REMOTE');

    await tester.tap(find.text('add to this section').first);
    await tester.pumpAndSettle();
    expect(find.text('ADD A BLOCK'), findsOneWidget);
    expect(
      find.text('Trackpad'),
      findsNothing,
      reason: 'fill-only blocks can\'t go in a grid section',
    );
    await tester.scrollUntilVisible(
      find.text('Tool button'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Tool button'));
    await tester.pumpAndSettle();
    expect(find.text('TOOL BUTTON'), findsOneWidget);
    await tester.tap(find.text('Send clipboard').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('SAVE'));
    await tester.pumpAndSettle();

    expect(find.byType(ActionButtonBlock), findsOneWidget);
    final remote = repo.layouts.values.single.$1.page('remote')!;
    expect(remote.blocks.map((b) => b.module), contains('action_button'));
  });

  testWidgets('dismissing a new tool button\'s settings adds nothing', (tester) async {
    await pump(tester);
    await enterEditMode(tester, 'REMOTE');
    await tester.tap(find.text('add a section'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Tool button'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Tool button'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.byType(ActionButtonBlock), findsNothing);
  });

  testWidgets('removes a block, and undo puts it back', (tester) async {
    await pump(tester);
    await enterEditMode(tester, 'REMOTE');
    expect(find.byType(KeyBar), findsOneWidget);
    expect(find.byTooltip('Undo'), findsOneWidget);
    expect(
      tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo)).onPressed,
      isNull,
    );

    await tester.tap(find.bySemanticsLabel('Edit Key bar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.byType(KeyBar), findsNothing);
    expect(
      repo.layouts.values.single.$1.page('remote')!.blocks.map((b) => b.module),
      isNot(contains('key_bar')),
    );

    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(find.byType(KeyBar), findsOneWidget);
    expect(
      repo.layouts.values.single.$1.page('remote')!.blocks.map((b) => b.module),
      contains('key_bar'),
    );
  });

  testWidgets('blocks don\'t act in edit mode: a tap opens their menu', (tester) async {
    final c = await pump(tester);
    await enterEditMode(tester, 'CLIPBOARD');
    await tester.tap(find.bySemanticsLabel('Edit Dongle status'));
    await tester.pumpAndSettle();
    expect(
      c.read(shellOpenProvider),
      isTrue,
      reason: 'the status card would have opened the dongle list',
    );
    expect(find.text('DONGLE STATUS'), findsOneWidget);
  });

  testWidgets('renames a page, adds one, and deletes it', (tester) async {
    final c = await pump(tester);
    await enterEditMode(tester, 'LIBRARY');

    await tester.tap(find.byTooltip('Page settings'));
    await tester.pumpAndSettle();
    final sheetFields = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(TextField),
    );
    await tester.enterText(sheetFields.first, 'snippets');
    // Closing the sheet (here by tapping above it) saves what was typed.
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(savedTitles(), ['REMOTE', 'SNIPPETS', 'CLIPBOARD']);
    expect(find.text('SNIPPETS'), findsWidgets, reason: 'the tab and header follow');

    await tester.tap(find.byTooltip('Add a page'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blank page'));
    await tester.pumpAndSettle();
    expect(savedTitles(), ['REMOTE', 'SNIPPETS', 'NEW PAGE', 'CLIPBOARD']);
    expect(find.text('NEW PAGE'), findsWidgets);
    final added = repo.layouts.values.single.$1.pages[2].id;
    expect(c.read(selectedPageProvider), added);

    await tester.tap(find.byTooltip('Page settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Delete page'),
      200,
      scrollable: find
          .descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable))
          .first,
    );
    await tester.tap(find.text('Delete page'));
    await tester.pumpAndSettle();
    expect(savedTitles(), ['REMOTE', 'SNIPPETS', 'CLIPBOARD']);
  });

  testWidgets('adds a page from a template', (tester) async {
    await pump(tester);
    await enterEditMode(tester, 'CLIPBOARD');
    await tester.tap(find.byTooltip('Add a page'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('From a template'));
    await tester.pumpAndSettle();
    expect(find.text('PAGE FROM A TEMPLATE'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('DEV'),
      200,
      scrollable: find
          .descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable))
          .first,
    );
    await tester.tap(find.text('DEV'));
    await tester.pumpAndSettle();
    expect(savedTitles(), ['REMOTE', 'LIBRARY', 'CLIPBOARD', 'DEV']);
    expect(find.text('Terminal'), findsOneWidget, reason: 'its tool buttons came too');
  });

  testWidgets('leaving the tabs leaves edit mode', (tester) async {
    final c = await pump(tester);
    await enterEditMode(tester, 'REMOTE');
    await tester.tap(find.text('DONGLE'));
    await tester.pumpAndSettle();
    expect(c.read(editModeProvider), isFalse);
  });

  testWidgets('help offers to edit the page', (tester) async {
    final c = await pump(tester);
    await tester.tap(find.byTooltip('Help and tips').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('edit this page'));
    await tester.pumpAndSettle();
    expect(c.read(editModeProvider), isTrue);
  });
}
