import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/ble/known_dongle.dart';
import 'package:clipbridge/home/apps.dart';
import 'package:clipbridge/home/home_model.dart';
import 'package:clipbridge/home/home_screen.dart';
import 'package:clipbridge/home/tile_menu.dart';
import 'package:clipbridge/home/search_screen.dart';
import 'package:clipbridge/home/all_apps_page.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/layout_controller.dart';
import 'package:clipbridge/store/extension_manifest.dart';
import 'package:clipbridge/store/extension_store.dart';
import 'package:clipbridge/store/store_screen.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/welcome/welcome.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/model.dart';

import 'support/catalogue.dart';
import 'support/layouts.dart';
import 'support/memory_layouts.dart';

class _NoDongle extends DongleController {
  @override
  DongleState build() => const DongleState();

  @override
  Future<List<NearbyDongle>> scanNearby({Duration duration = Duration.zero}) async => [];
}

/// Extensions taken out of the Store for now, kept as fixtures for the model tests.
ExtensionManifest _fixture(String id) => ExtensionManifest.fromJson(
  (jsonDecode(File('test/support/extensions/$id.json').readAsStringSync()) as Map).cast(),
);

Map<String, Object?> _manifest({
  String id = 'demo',
  String version = '1.0.0',
  Map<String, Object?>? extra,
}) => {
  'id': id,
  'name': 'Demo',
  'version': version,
  'author': 'Me',
  'summary': 'A demo',
  'page': {
    'title': 'DEMO',
    'sections': [
      {
        'id': 'g',
        'type': 'grid',
        'blocks': [
          {
            'id': 'b',
            'module': 'action_button',
            'settings': {
              'label': 'Hi',
              'action': {
                'type': 'steps',
                'steps': [
                  {'t': 'text', 'v': 'hi'},
                ],
              },
            },
          },
        ],
      },
    ],
  },
  ...?extra,
};

void main() {
  group('manifest', () {
    test('its page always has the extension\'s id', () {
      final m = ExtensionManifest.fromJson(_manifest());
      expect(m.page.id, 'demo');
    });

    test('a bad id or a missing page is refused', () {
      expect(() => ExtensionManifest.fromJson(_manifest(id: 'Bad Id!')), throwsFormatException);
      expect(
        () => ExtensionManifest.fromJson({..._manifest(), 'page': null}),
        throwsFormatException,
      );
    });

    test('permissions include what its blocks do, even if not declared', () {
      final m = ExtensionManifest.fromJson(
        _manifest(
          extra: {
            'permissions': ['mouse'],
            'widgets': [
              {
                'id': 'w',
                'name': 'W',
                'sizes': ['2x1', '1x1', '9x9'],
                'blocks': [
                  {'id': 'k', 'module': 'key_bar'},
                ],
              },
            ],
            'script': 'cb.type("x")',
          },
        ),
      );
      expect(m.permissions, {
        ExtensionPermission.mouse,
        ExtensionPermission.typeText, // the button types "hi"
        ExtensionPermission.pressKeys, // the widget's key bar
        ExtensionPermission.runScript,
      });
      expect(m.widgets.single.sizes, [TileSize.wide2], reason: 'no icon size, no unknown sizes');
    });

    test('versions compare by number', () {
      expect(compareVersions('1.2.0', '1.10.0'), lessThan(0));
      expect(compareVersions('2.0', '2.0.0'), 0);
      expect(compareVersions('3', '2.9.9'), greaterThan(0));
    });

    test('a catalogue skips entries it can\'t read and keeps the rest', () {
      final cat = Catalogue.parse(
        jsonEncode({
          'extensions': [
            _manifest(),
            {'id': 'broken'},
          ],
        }),
      );
      expect(cat.extensions.map((e) => e.id), ['demo']);
      expect(cat.skipped, ['broken']);
    });

    test('an extension becomes an app with its widgets', () {
      final m = _fixture('media-presenter');
      final app = extensionApp(m);
      expect(app.kind, AppKind.extension);
      expect(app.removable, isTrue);
      expect(app.sizes, containsAll([TileSize.icon, TileSize.wide2, TileSize.wide4]));
      expect(app.widgetsFor(TileSize.wide4).map((w) => w.id), ['slides', 'player']);
    });
  });

  group('installing', () {
    late MemoryLayoutRepository repo;

    Future<ProviderContainer> container() async {
      SharedPreferences.setMockInitialValues({});
      final store = await sampleStore();
      repo = MemoryLayoutRepository();
      await repo.insert(standardLayout(), makeDefault: true);
      await repo.insert(classicLayout());
      final c = ProviderContainer(
        overrides: [
          layoutRepositoryProvider.overrideWith((_) async => repo),
          dongleProvider.overrideWith(_NoDongle.new),
          ...store,
        ],
      );
      addTearDown(c.dispose);
      c.listen(appCatalogProvider, (_, _) {});
      c.listen(storeUpdatesProvider, (_, _) {});
      await c.read(layoutsProvider.future);
      await c.read(installedExtensionsProvider.future);
      await c.read(catalogueProvider.future);
      return c;
    }

    test('puts its icon on every layout\'s home screen, and is kept', () async {
      final c = await container();
      final m = _fixture('shortcut-deck');
      await c.read(installedExtensionsProvider.notifier).install(m);
      for (final (layout, _) in repo.layouts.values) {
        expect(layout.home.hasIcon('shortcut-deck'), isTrue, reason: layout.name);
      }
      expect(c.read(appCatalogProvider)['shortcut-deck']?.name, 'Shortcut Deck');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(InstalledExtensions.prefsKey), contains('shortcut-deck'));
    });

    test('uninstalling takes its tiles and page changes off every layout', () async {
      final c = await container();
      final m = _fixture('calls');
      final installed = c.read(installedExtensionsProvider.notifier);
      await installed.install(m);
      final id = repo.layouts.keys.first;
      await c
          .read(layoutsProvider.notifier)
          .save(
            id,
            repo.layouts[id]!.$1.copyWith(
              pages: [
                ...repo.layouts[id]!.$1.pages,
                m.page.copyWith(title: 'MINE'),
              ],
            ),
          );

      await installed.uninstall('calls');
      for (final (layout, _) in repo.layouts.values) {
        expect(layout.home.tiles.map((t) => t.app), isNot(contains('calls')));
        expect(layout.page('calls'), isNull);
      }
      expect(c.read(appCatalogProvider)['calls'], isNull);
    });

    test('an older installed version shows as an update', () async {
      final c = await container();
      final newer = ExtensionManifest.fromJson(sampleExtension);
      final older = ExtensionManifest.fromJson({...newer.toJson(), 'version': '0.0.1'});
      await c.read(installedExtensionsProvider.notifier).install(older);
      expect(c.read(storeUpdatesProvider).map((u) => u.$2.version), [newer.version]);

      await c.read(installedExtensionsProvider.notifier).install(newer);
      expect(c.read(storeUpdatesProvider), isEmpty);
      expect(
        repo.layouts.values.first.$1.home.tiles.where((t) => t.app == newer.id),
        hasLength(1),
        reason: 'an update doesn\'t add another icon',
      );
    });

    test('layouts from before the home screen start afresh, keeping name and theme', () async {
      SharedPreferences.setMockInitialValues({});
      repo = MemoryLayoutRepository();
      await repo.insert(
        Layout.fromJson({
          'format': 1,
          'name': 'Old',
          'theme': {'preset': 'amber'},
          'pages': [
            {'id': 'p', 'title': 'P', 'sections': <Object>[]},
          ],
        }),
      );
      final c = ProviderContainer(
        overrides: [
          layoutRepositoryProvider.overrideWith((_) async => repo),
          firstLayoutProvider.overrideWithValue(() async => standardLayout()),
          dongleProvider.overrideWith(_NoDongle.new),
        ],
      );
      addTearDown(c.dispose);
      final s = await c.read(layoutsProvider.future);
      final l = s.layouts.single.layout;
      expect(l.legacy, isFalse);
      expect(l.name, 'Old');
      expect(l.theme.preset, 'amber');
      expect(
        l.home.tiles.map((t) => t.app),
        contains(AppIds.keysMouse),
        reason: 'the standard home',
      );
      expect(l.pages, isEmpty);
    });
  });

  group('screens', () {
    late MemoryLayoutRepository repo;

    Future<void> pump(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        Walkthrough.seenKey: true,
        WelcomeController.seenKey: true,
        HintsSeen.prefsKey: Hints.all,
      });
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      repo = MemoryLayoutRepository();
      final store = (await tester.runAsync(sampleStore))!;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            layoutRepositoryProvider.overrideWith((_) async => repo),
            firstLayoutProvider.overrideWithValue(() async => standardLayout()),
            dongleProvider.overrideWith(_NoDongle.new),
            ...store,
          ],
          child: MaterialApp(theme: CbTheme.light(), home: const HomeScreen()),
        ),
      );
      await tester.pumpAndSettle();
      // Page view index 0 is the system page; the standard home opens on 1.
    }

    Layout saved(WidgetTester tester) => repo.layouts.values.single.$1;

    /// The GET / OPEN button in extension [name]'s store row.
    Finder button(String name) => find.descendant(
      of: find.widgetWithText(InkWell, name),
      matching: find.byType(FilledButton),
    );

    testWidgets('GET asks about permissions, then the icon is on the home screen', (tester) async {
      await pump(tester);
      await showHomePage(tester, 0);
      await tester.tap(find.text('Store'));
      await tester.pumpAndSettle();
      // Rows are built as they scroll into view.
      await tester.scrollUntilVisible(
        button(sampleName),
        200,
        scrollable: find
            .byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down)
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(button(sampleName));
      await tester.pumpAndSettle();
      expect(find.text('GET SHORTCUT DECK?'), findsOneWidget);
      expect(find.text('Presses keys and shortcuts'), findsOneWidget);
      await tester.tap(find.text('INSTALL'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: button(sampleName), matching: find.text('OPEN')), findsOneWidget);
      expect(saved(tester).home.hasIcon(sampleId), isTrue);
    });

    testWidgets('"not now" installs nothing; search and categories filter', (tester) async {
      await pump(tester);
      await showHomePage(tester, 0);
      await tester.tap(find.text('Store'));
      await tester.pumpAndSettle();
      expect(find.text('Library & Macros'), findsNothing, reason: 'built in now');
      expect(find.text('Computer Setup'), findsNothing, reason: 'it comes with the app');
      await tester.tap(button(sampleName));
      await tester.pumpAndSettle();
      await tester.tap(find.text('not now'));
      await tester.pumpAndSettle();
      expect(saved(tester).home.hasIcon(sampleId), isFalse);

      await tester.enterText(find.byType(TextField), 'deck');
      await tester.pumpAndSettle();
      expect(find.text(sampleName), findsOneWidget);

      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      // The category chips scroll sideways; Utilities is off to the right.
      final chips = find.byWidgetPredicate(
        (w) => w is ListView && w.scrollDirection == Axis.horizontal,
      );
      final row = tester.state<ScrollableState>(
        find.descendant(of: chips, matching: find.byType(Scrollable)),
      );
      row.position.jumpTo(row.position.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Utilities'));
      await tester.pumpAndSettle();
      expect(find.text(sampleName), findsNothing, reason: 'a developer tool');
    });

    testWidgets('a tile\'s menu turns a widget into an icon, and back', (tester) async {
      await pump(tester);
      Iterable<HomeTile> clipboard() => saved(tester).home.tiles.where((t) => t.app == 'clipboard');
      await tester.longPress(find.text('Clipboard').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change size'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('icon').first);
      await tester.pumpAndSettle();
      expect(clipboard().single.isIcon, isTrue);

      await tester.longPress(find.text('Clipboard').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change size'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('4 by 2').first);
      await tester.pumpAndSettle();
      expect(clipboard().single.size, TileSize.medium);
    });

    testWidgets('the system page only opens apps: no menu, no remove', (tester) async {
      await pump(tester);
      await showHomePage(tester, 0);
      expect(find.bySemanticsLabel('System apps page'), findsOneWidget);
      for (final name in ['Store', 'Settings', 'Share']) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
      await tester.longPress(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Remove from home'), findsNothing);
      expect(find.byType(BottomSheet), findsNothing);
    });

    testWidgets('remove from Home, then undo', (tester) async {
      await pump(tester);
      bool onHome() => saved(tester).home.tiles.any((t) => t.app == 'clipboard');
      await tester.longPress(find.text('Clipboard').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from home'));
      await tester.pumpAndSettle();
      expect(onHome(), isFalse);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(onHome(), isTrue);
    });

    testWidgets('wiggle mode shows remove badges on the home pages', (tester) async {
      await pump(tester);
      final c = ProviderScope.containerOf(tester.element(find.byType(HomeScreen)));
      c.read(homeEditingProvider.notifier).set(true);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.bySemanticsLabel('Remove Clipboard from Home'), findsWidgets);
      expect(find.bySemanticsLabel('Remove Settings from Home'), findsNothing);
      await tester.tap(find.text('DONE'));
      await tester.pumpAndSettle();
      expect(c.read(homeEditingProvider), isFalse);
    });

    testWidgets('the All apps page lists every app; holding one adds it to home', (tester) async {
      await pump(tester);
      // System page, two home pages, then All apps.
      await showHomePage(tester, 3);
      expect(find.text('ALL APPS'), findsOneWidget);
      expect(find.bySemanticsLabel('All apps page'), findsOneWidget);
      expect(saved(tester).home.hasIcon('keys_mouse'), isFalse);
      await tester.longPress(find.bySemanticsLabel('Remote'));
      await tester.pumpAndSettle();
      expect(saved(tester).home.hasIcon('keys_mouse'), isTrue);
      await tester.enterText(
        find.descendant(of: find.byType(AllAppsPage), matching: find.byType(TextField)),
        'zzz',
      );
      await tester.pump();
      expect(find.text('No app called "zzz".'), findsOneWidget);
    });

    testWidgets('search finds an app and opens it', (tester) async {
      await pump(tester);
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(of: find.byType(HomeSearchScreen), matching: find.byType(TextField)),
        'remo',
      );
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Remote').last);
      await tester.pumpAndSettle();
      expect(find.text('REMOTE'), findsWidgets);
      expect(find.byType(HomeSearchScreen), findsNothing);
    });

    testWidgets('holding the page dots hides a page; the home screen skips it', (tester) async {
      await pump(tester);
      // The overview draws page 2's Library widget, whose list keeps
      // loading here (no database), so step frames instead of settling.
      Future<void> step() async {
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }
      }

      expect(find.bySemanticsLabel('Page 1 of 2'), findsOneWidget);
      await tester.longPress(find.bySemanticsLabel('Page 1 of 2'));
      await step();
      expect(find.text('PAGES'), findsOneWidget);
      await tester.tap(find.byTooltip('Hide this page').last);
      await step();
      expect(saved(tester).home.pages[1].hidden, isTrue);
      expect(find.byTooltip('One page must stay shown'), findsOneWidget);
      await tester.tap(find.text('DONE'));
      await step();
      expect(find.bySemanticsLabel('Page 1 of 1'), findsOneWidget);
    });

    testWidgets('in wiggle mode a tap opens the menu beside the tile', (tester) async {
      await pump(tester);
      final c = ProviderScope.containerOf(tester.element(find.byType(HomeScreen)));
      c.read(homeEditingProvider.notifier).set(true);
      await tester.pump(const Duration(milliseconds: 300));
      final label = find.text('Clipboard').last;
      final tile = tester.getRect(label);
      await tester.tap(label);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final menu = tester.getRect(find.byType(TileMenu));
      final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
      // Just below or just above the tile, not in the middle of the screen.
      final beside = (menu.top - tile.bottom).abs() < 40 || (tile.top - menu.bottom).abs() < 80;
      expect(beside, isTrue, reason: 'tile $tile, menu $menu, screen $screen');
    });
  });
}
