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
import 'package:clipbridge/state/theme_controller.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/model.dart';

import 'support/layouts.dart';
import 'support/memory_layouts.dart';

const _workMac = KnownDongle(id: 'AA:01', name: 'Work Mac', publicKey: 'AAAA');

class _Dongle extends DongleController {
  @override
  DongleState build() => const DongleState(known: [_workMac]);

  @override
  Future<List<NearbyDongle>> scanNearby({Duration duration = Duration.zero}) async => [];

  void target(String id) => state = DongleState(known: const [_workMac], targetId: id);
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
_Dongle _dongle = _Dongle();

Future<ProviderContainer> pump(WidgetTester tester, {double width = 390}) async {
  SharedPreferences.setMockInitialValues({Walkthrough.seenKey: true});
  tester.view.physicalSize = Size(width * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  repo = MemoryLayoutRepository();
  _dongle = _Dongle();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongleProvider.overrideWith(() => _dongle),
        historyProvider.overrideWith(_EmptyHistory.new),
        libraryProvider.overrideWith(_EmptyLibrary.new),
        layoutRepositoryProvider.overrideWith((_) async => repo),
        firstLayoutProvider.overrideWithValue(() async => classicLayout()),
      ],
      child: Consumer(
        builder: (_, ref, _) {
          final spec = ref.watch(appThemeProvider);
          return MaterialApp(
            theme: CbTheme.build(spec, Brightness.light),
            darkTheme: CbTheme.build(spec, Brightness.dark),
            themeMode: CbTheme.modeOf(spec),
            home: const AppRoot(),
          );
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(AppRoot)));
}

Map<int, (Layout, bool)> get saved => repo.layouts;

Future<void> openLayoutsScreen(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Layouts and themes'));
  await tester.pumpAndSettle();
}

Future<void> typeName(WidgetTester tester, String name) async {
  await tester.enterText(
    find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)),
    name,
  );
  await tester.tap(find.text('Save'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the theme picker restyles the app at once, and undo takes it back', (tester) async {
    final c = await pump(tester);
    c.read(shellOpenProvider.notifier).open();
    await tester.pumpAndSettle();
    await tester.longPress(find.text('REMOTE').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Terminal theme'));
    await tester.pumpAndSettle();
    expect(c.read(appThemeProvider).preset, 'terminal');
    expect(saved.values.single.$1.theme.preset, 'terminal');
    expect(
      Theme.of(tester.element(find.byType(AppRoot))).brightness,
      Brightness.dark,
      reason: 'Terminal is always dark',
    );
    expect(find.text('Terminal is always dark.'), findsOneWidget);

    final sheet = find
        .descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(find.text('MONO'), 200, scrollable: sheet);
    await tester.tap(find.text('MONO'));
    await tester.pumpAndSettle();
    expect(c.read(appThemeProvider).headingFont, HeadingFont.mono);

    await tester.scrollUntilVisible(
      find.bySemanticsLabel('Colour 00897b'),
      -200,
      scrollable: sheet,
    );
    await tester.tap(find.bySemanticsLabel('Colour 00897b'));
    await tester.pumpAndSettle();
    expect(c.read(appThemeProvider).seed, 0xFF00897B);
    expect(
      find.text('Terminal is always dark.'),
      findsNothing,
      reason: 'a custom colour has light and dark',
    );

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
    }
    expect(c.read(appThemeProvider).toJson(), const ThemeSpec().toJson());
  });

  testWidgets('a dongle gets its own layout from the dongle list, and the tabs follow', (
    tester,
  ) async {
    final c = await pump(tester);
    await tester.tap(find.byTooltip('Rename, layout or forget Work Mac'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Layout'));
    await tester.pumpAndSettle();
    expect(find.text('The default (Classic)'), findsOneWidget);
    await tester.tap(find.text('New layout for this dongle'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start blank'));
    await tester.pumpAndSettle();
    await typeName(tester, 'Work');

    expect(saved.values.map((l) => l.$1.name), ['Classic', 'Work']);
    expect(repo.dongles, {'AA:01': saved.keys.last});
    expect(find.text('layout: Work'), findsOneWidget);

    _dongle.target('AA:01');
    c.read(shellOpenProvider.notifier).open();
    await tester.pumpAndSettle();
    expect(find.text('HOME'), findsWidgets, reason: 'the Work layout\'s blank page');
    expect(find.text('REMOTE'), findsNothing);
  });

  testWidgets('the layouts screen makes, renames, defaults and deletes layouts', (tester) async {
    final c = await pump(tester);
    await openLayoutsScreen(tester);
    expect(find.text('LAYOUTS'), findsOneWidget);
    expect(find.textContaining('default'), findsWidgets);

    await tester.tap(find.byTooltip('New layout'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start from Classic'));
    await tester.pumpAndSettle();
    await typeName(tester, 'Home');
    expect(find.text('Home'), findsOneWidget);
    final home = saved.keys.last;

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await typeName(tester, 'Home office');
    expect(saved[home]!.$1.name, 'Home office');

    await tester.tap(find.text('Home office'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Make default'));
    await tester.pumpAndSettle();
    expect(saved[home]!.$2, isTrue);
    expect(c.read(activeLayoutProvider).value!.layout.name, 'Home office');

    // Classic is no longer the default, so it can go.
    await tester.tap(find.text('Classic'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('DELETE CLASSIC?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(saved.values.map((l) => l.$1.name), ['Home office']);
  });

  testWidgets('the default layout can\'t be deleted', (tester) async {
    await pump(tester);
    await openLayoutsScreen(tester);
    await tester.tap(find.text('Classic'));
    await tester.pumpAndSettle();
    expect(find.text('The default can\'t be deleted'), findsOneWidget);
    expect(find.text('Make default'), findsNothing);
  });

  testWidgets('the edit toolbar fits a small phone', (tester) async {
    final c = await pump(tester, width: 320);
    c.read(shellOpenProvider.notifier).open();
    await tester.pumpAndSettle();
    await tester.longPress(find.text('REMOTE').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final t in ['Undo', 'Theme', 'Page settings', 'Add a page']) {
      expect(find.byTooltip(t), findsOneWidget);
    }
    expect(find.text('DONE'), findsOneWidget);
  });
}
