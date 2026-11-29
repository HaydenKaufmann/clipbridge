import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/home/home_screen.dart';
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
import 'package:clipbridge/welcome/welcome.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/model.dart';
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

/// The real home screen on the real layout controller, with layouts in
/// memory, starting from [first] (the Classic fixture by default).
Future<ProviderContainer> pump(WidgetTester tester, {Layout? first}) async {
  SharedPreferences.setMockInitialValues({
    Walkthrough.seenKey: true,
    WelcomeController.seenKey: true,
    HintsSeen.prefsKey: Hints.all,
  });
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
        firstLayoutProvider.overrideWithValue(() async => first ?? classicLayout()),
      ],
      child: MaterialApp(theme: CbTheme.light(), home: const AppRoot()),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(AppRoot, skipOffstage: false)));
}

Layout get saved => repo.layouts.values.single.$1;

/// What's saved: the default layout's pages, by title.
List<String> savedTitles() => [for (final p in saved.pages) p.title];

/// Holds app [name]'s icon and picks "Edit app".
Future<void> enterEditMode(WidgetTester tester, String name) async {
  await tester.longPress(find.text(name).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Edit app'));
  await tester.pumpAndSettle();
}

Future<void> openApp(WidgetTester tester, String name) async {
  await tester.tap(find.text(name).last);
  await tester.pumpAndSettle();
}

/// A second of frames, for screens that never settle.
Future<void> frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder sheetScrollable() =>
    find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;

void main() {
  testWidgets('an icon\'s menu edits that app\'s page; DONE leaves edit mode', (tester) async {
    final c = await pump(tester);
    await enterEditMode(tester, 'Library');
    expect(c.read(editModeProvider), isTrue);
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
      find.text('Button'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Button'));
    await tester.pumpAndSettle();
    expect(find.text('TOOL BUTTON'), findsOneWidget);
    await tester.tap(find.text('Send clipboard').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('SAVE'));
    await tester.pumpAndSettle();

    expect(find.byType(ActionButtonBlock), findsOneWidget);
    expect(saved.page('remote')!.blocks.map((b) => b.module), contains('action_button'));
  });

  testWidgets('dismissing a new tool button\'s settings adds nothing', (tester) async {
    await pump(tester);
    await enterEditMode(tester, 'REMOTE');
    await tester.tap(find.text('add a section'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Button'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Button'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.byType(ActionButtonBlock), findsNothing);
  });

  testWidgets('removes a block, and undo puts it back', (tester) async {
    await pump(tester);
    await enterEditMode(tester, 'REMOTE');
    expect(find.byType(KeyBar), findsOneWidget);
    expect(
      tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo)).onPressed,
      isNull,
    );

    await tester.tap(find.bySemanticsLabel('Edit Key bar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.byType(KeyBar), findsNothing);
    expect(saved.page('remote')!.blocks.map((b) => b.module), isNot(contains('key_bar')));

    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(find.byType(KeyBar), findsOneWidget);
    expect(saved.page('remote')!.blocks.map((b) => b.module), contains('key_bar'));
  });

  testWidgets('blocks don\'t act in edit mode: a tap opens their menu', (tester) async {
    await pump(tester);
    await enterEditMode(tester, 'Clipboard');
    await tester.tap(find.bySemanticsLabel('Edit Dongle status'));
    await tester.pumpAndSettle();
    expect(find.text('PAIRED'), findsNothing, reason: 'the card would have opened Dongles');
    expect(find.text('DONGLE STATUS'), findsOneWidget);
  });

  testWidgets('renames your own app, duplicates it, and deletes it', (tester) async {
    await pump(tester);
    await enterEditMode(tester, 'REMOTE');

    await tester.tap(find.byTooltip('App settings'));
    await tester.pumpAndSettle();
    final sheetFields = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(TextField),
    );
    await tester.enterText(sheetFields.first, 'snippets');
    // Closing the sheet (here by tapping above it) saves what was typed.
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(savedTitles(), ['SNIPPETS', 'LIBRARY', 'CLIPBOARD']);
    expect(find.text('SNIPPETS'), findsWidgets, reason: 'the header follows');

    await tester.tap(find.byTooltip('App settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Duplicate as a new app'),
      200,
      scrollable: sheetScrollable(),
    );
    await tester.ensureVisible(find.text('Duplicate as a new app'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicate as a new app'));
    await tester.pumpAndSettle();
    expect(savedTitles(), ['SNIPPETS', 'SNIPPETS 2', 'LIBRARY', 'CLIPBOARD']);
    final copy = saved.pages[1].id;
    expect(saved.home.hasIcon(copy), isTrue);

    await tester.tap(find.byTooltip('App settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Delete this app'),
      200,
      scrollable: sheetScrollable(),
    );
    await tester.ensureVisible(find.text('Delete this app'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete this app'));
    await tester.pumpAndSettle();
    expect(savedTitles(), ['SNIPPETS 2', 'LIBRARY', 'CLIPBOARD']);
    expect(saved.home.tiles.map((t) => t.app), isNot(contains('remote')));
    expect(find.text('SNIPPETS 2'), findsOneWidget, reason: 'back home, with the copy\'s icon');
  });

  testWidgets('a built-in app\'s page is saved on its first edit, and Reset page restores it', (
    tester,
  ) async {
    await pump(tester, first: standardLayout());
    expect(saved.pages, isEmpty);
    await showHomePage(tester, 1);
    await enterEditMode(tester, 'Clipboard');
    expect(savedTitles(), ['CLIPBOARD']);

    await tester.tap(find.bySemanticsLabel('Edit History search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(saved.page('clipboard')!.blocks.map((b) => b.module), isNot(contains('history_search')));

    await tester.tap(find.byTooltip('App settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Reset page'), 200, scrollable: sheetScrollable());
    await tester.ensureVisible(find.text('Reset page'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset page'));
    await tester.pumpAndSettle();
    expect(saved.pages, isEmpty);
    expect(find.text('Delete this app'), findsNothing, reason: 'built-in apps can\'t be deleted');
  });

  testWidgets('makes a new app from another app\'s page', (tester) async {
    final c = await pump(tester);
    // Holding an empty spot starts wiggle mode.
    c.read(homeEditingProvider.notifier).set(true);
    // Wiggle mode animates until it's left, so pump frames, not settle.
    await frames(tester);
    await tester.tap(find.byTooltip('Add an app or widget'));
    await frames(tester);
    await tester.scrollUntilVisible(
      find.text('make your own app'),
      300,
      scrollable: sheetScrollable(),
    );
    await tester.tap(find.text('make your own app'));
    await frames(tester);
    await tester.tap(find.text('Start from an app'));
    await frames(tester);
    expect(find.text('START FROM AN APP'), findsOneWidget);
    await tester.tap(find.text('Remote'));
    await tester.pumpAndSettle();

    expect(savedTitles(), ['REMOTE', 'LIBRARY', 'CLIPBOARD', 'REMOTE']);
    expect(saved.home.hasIcon(saved.pages.last.id), isTrue);
    expect(c.read(editModeProvider), isTrue, reason: 'it opens ready to change');
  });

  testWidgets('going home leaves edit mode', (tester) async {
    final c = await pump(tester);
    await enterEditMode(tester, 'REMOTE');
    await tester.tap(find.bySemanticsLabel('Home').last);
    await tester.pumpAndSettle();
    expect(c.read(editModeProvider), isFalse);
  });

  testWidgets('help offers to edit the page', (tester) async {
    final c = await pump(tester);
    await openApp(tester, 'Clipboard');
    await tester.tap(find.byTooltip('Help and tips').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('edit this app'));
    await tester.pumpAndSettle();
    expect(c.read(editModeProvider), isTrue);
  });
}
