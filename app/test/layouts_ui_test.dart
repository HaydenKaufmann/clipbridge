import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/ble/known_dongle.dart';
import 'package:clipbridge/history/clip_entry.dart';
import 'package:clipbridge/home/app_screen.dart';
import 'package:clipbridge/home/apps.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/screens/app_root.dart';
import 'package:clipbridge/share/bundle.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/history_controller.dart';
import 'package:clipbridge/state/layout_controller.dart';
import 'package:clipbridge/state/library_controller.dart';
import 'package:clipbridge/state/navigation.dart';
import 'package:clipbridge/state/theme_controller.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/welcome/welcome.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/layout_io.dart';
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
  SharedPreferences.setMockInitialValues({
    Walkthrough.seenKey: true,
    WelcomeController.seenKey: true,
    HintsSeen.prefsKey: Hints.all,
  });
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
        templatesFromDisk(),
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
  return ProviderScope.containerOf(tester.element(find.byType(AppRoot, skipOffstage: false)));
}

Map<int, (Layout, bool)> get saved => repo.layouts;

/// Through the dongle button at the top of home: with several paired
/// dongles it offers them, and Manage dongles opens the screen.
Future<void> openDongles(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel(RegExp('Switch dongle|Open dongles')).first);
  await tester.pumpAndSettle();
  if (find.text('Manage dongles').evaluate().isNotEmpty) {
    await tester.tap(find.text('Manage dongles'));
    await tester.pumpAndSettle();
  }
}

Future<void> openShare(WidgetTester tester) async {
  unawaited(openApp(tester.element(find.byType(Scaffold).first), AppIds.share));
  await tester.pumpAndSettle();
}

/// Opens Home screens the way people do: Settings, then its row.
Future<void> openLayoutsScreen(WidgetTester tester) async {
  unawaited(openApp(tester.element(find.byType(Scaffold).first), AppIds.settings));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Home screens'));
  await tester.pumpAndSettle();
}

/// Opens app [name] from the home screen in edit mode.
Future<void> editApp(WidgetTester tester, ProviderContainer c, String name) async {
  await tester.tap(find.text(name).last);
  await tester.pumpAndSettle();
  c.read(editModeProvider.notifier).set(true);
  await tester.pumpAndSettle();
}

Future<void> typeName(WidgetTester tester, String name) async {
  await tester.enterText(
    find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)),
    name,
  );
  await tester.tap(find.text('SAVE'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the theme picker restyles the app at once, and undo takes it back', (tester) async {
    final c = await pump(tester);
    await editApp(tester, c, 'REMOTE');

    await tester.tap(find.byTooltip('Theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Terminal theme'));
    await tester.pumpAndSettle();
    expect(c.read(appThemeProvider).preset, 'terminal');
    expect(saved.values.single.$1.theme.preset, 'terminal');
    expect(
      Theme.of(tester.element(find.byType(AppRoot, skipOffstage: false))).brightness,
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
    expect(
      c.read(appThemeProvider).toJson(),
      const ThemeSpec(preset: 'pixel_indigo').toJson(),
      reason: 'back to Classic\'s own theme',
    );
  });

  testWidgets('a dongle gets its own layout from the dongle list, and home follows', (
    tester,
  ) async {
    await pump(tester);
    await openDongles(tester);
    await tester.tap(find.byTooltip('Rename, home screen or forget Work Mac'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home screen'));
    await tester.pumpAndSettle();
    expect(find.text('The default (Classic)'), findsOneWidget);
    await tester.tap(find.text('A new one for this dongle'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blank'));
    await tester.pumpAndSettle();
    await typeName(tester, 'Work');

    expect(saved.values.map((l) => l.$1.name), ['Classic', 'Work']);
    expect(repo.dongles, {'AA:01': saved.keys.last});
    expect(find.text('home screen: Work'), findsOneWidget);

    _dongle.target('AA:01');
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Home').last);
    await tester.pumpAndSettle();
    expect(find.text('Store'), findsOneWidget, reason: 'the Work layout\'s home screen');
    expect(find.text('REMOTE'), findsNothing);
  });

  testWidgets('the layouts screen makes, renames, defaults and deletes layouts', (tester) async {
    final c = await pump(tester);
    await openLayoutsScreen(tester);
    expect(find.text('HOME SCREENS'), findsOneWidget);
    expect(find.text('IN USE'), findsOneWidget);
    expect(
      find.textContaining('default'),
      findsNothing,
      reason: 'one dongle: no defaults to explain',
    );

    await tester.tap(find.byTooltip('New home screen'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('Standard')),
    );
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
    await tester.tap(find.text('Use this one'));
    await tester.pumpAndSettle();
    expect(saved[home]!.$2, isTrue);
    expect(c.read(activeLayoutProvider).value!.layout.name, 'Home office');

    // Classic is no longer the default, so it can go.
    await tester.tap(find.text('Classic'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('DELETE CLASSIC?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'DELETE'));
    await tester.pumpAndSettle();
    expect(saved.values.map((l) => l.$1.name), ['Home office']);
  });

  group('sharing', () {
    String? phoneClipboard;
    setUp(() => phoneClipboard = null);

    void fakeClipboard(WidgetTester tester) => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          switch (call.method) {
            case 'Clipboard.setData':
              phoneClipboard = (call.arguments as Map)['text'] as String?;
            case 'Clipboard.getData':
              return phoneClipboard == null ? null : {'text': phoneClipboard};
          }
          return null;
        });

    testWidgets('a home screen shares out as a file, and text imports after a review', (
      tester,
    ) async {
      await pump(tester);
      fakeClipboard(tester);
      final shared = <Map<Object?, Object?>>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/share'),
        (call) async {
          shared.add(call.arguments as Map);
          return 'dev.fluttercommunity.plus/share/success';
        },
      );
      await openShare(tester);

      await tester.tap(find.text('A home screen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Classic').last);
      // Writing the file is real IO: let it run.
      for (var i = 0; i < 20 && shared.isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      expect(shared, hasLength(1));
      final path = (shared.single['paths']! as List).single as String;
      expect(path, endsWith('classic.clipbridge'));
      final file = await tester.runAsync(() => File(path).readAsString());
      expect(Bundle.decode(file!).layouts.single.name, 'Classic');

      // Someone hands over a layout with a button that types.
      phoneClipboard = Bundle(
        title: 'Shared',
        layouts: [
          Layout(
            name: 'Shared',
            pages: [
              PageSpec(
                id: 's',
                title: 'SHARED',
                sections: [
                  GridSection(
                    id: 'g',
                    blocks: [
                      BlockSpec(
                        id: 'b',
                        module: 'action_button',
                        span: 2,
                        settings: BlockSettings({
                          'label': 'Copy',
                          'action': {
                            'type': 'steps',
                            'steps': [
                              {'t': 'text', 'v': 'rm -rf ~'},
                            ],
                          },
                        }),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ).encode();
      await tester.tap(find.text('paste text instead'));
      await tester.pumpAndSettle();
      expect(find.text('IMPORT'), findsWidgets);
      expect(find.text('CHECK THESE BUTTONS'), findsOneWidget);
      expect(
        find.text('"Copy" on SHARED: "rm -rf ~"'),
        findsOneWidget,
        reason: 'what the button really types',
      );

      // The review checks against the Store catalogue first.
      final importButton = find.widgetWithText(FilledButton, 'IMPORT');
      for (var i = 0; i < 40 && importButton.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      await tester.tap(importButton);
      await tester.pumpAndSettle();
      expect(saved.values.map((l) => l.$1.name), ['Classic', 'Shared']);
      expect(find.text('Imported 1 home screen'), findsOneWidget);
    });

    testWidgets('cancelling the review imports nothing; bad text says why', (tester) async {
      await pump(tester);
      fakeClipboard(tester);
      await openShare(tester);

      phoneClipboard = 'not a layout';
      await tester.tap(find.text('paste text instead'));
      await tester.pumpAndSettle();
      expect(find.textContaining('isn\'t JSON'), findsOneWidget);

      // Text from before files still reads. (The notice sits over the button.)
      ScaffoldMessenger.of(tester.element(find.text('paste text instead'))).hideCurrentSnackBar();
      await tester.pumpAndSettle();
      phoneClipboard = exportLayout(classicLayout().copyWith(name: 'Again'));
      await tester.tap(find.text('paste text instead'));
      await tester.pumpAndSettle();
      expect(find.text('Again'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();
      expect(saved.values.map((l) => l.$1.name), ['Classic']);
    });
  });

  testWidgets('a new layout can start from the standard home screen', (tester) async {
    await pump(tester);
    await openLayoutsScreen(tester);
    await tester.tap(find.byTooltip('New home screen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Standard'));
    await tester.pumpAndSettle();
    await typeName(tester, 'Talks');
    final talks = saved.values.last.$1;
    expect(talks.name, 'Talks');
    expect(talks.home.tiles.map((t) => t.app), containsAll(['keys_mouse', 'library']));
    expect(talks.home.tiles.map((t) => t.app), isNot(contains('store')), reason: 'on page 0');
    expect(talks.pages, isEmpty, reason: 'built-in apps keep their own pages');
  });

  testWidgets('the home screen in use offers no delete or default', (tester) async {
    await pump(tester);
    await openLayoutsScreen(tester);
    await tester.tap(find.text('Classic'));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Delete'), findsNothing);
    expect(find.text('Use this one'), findsNothing, reason: 'it already is');
    expect(find.text('Make default'), findsNothing, reason: 'one dongle');
  });

  testWidgets('the edit toolbar fits a small phone', (tester) async {
    final c = await pump(tester, width: 320);
    await editApp(tester, c, 'REMOTE');
    expect(tester.takeException(), isNull);
    for (final t in ['Undo', 'Theme', 'App settings']) {
      expect(find.byTooltip(t), findsOneWidget);
    }
    expect(find.text('DONE'), findsOneWidget);
  });
}
