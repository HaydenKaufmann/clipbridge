import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/ble/known_dongle.dart';
import 'package:clipbridge/history/clip_entry.dart';
import 'package:clipbridge/home/app_screen.dart';
import 'package:clipbridge/home/apps.dart';
import 'package:clipbridge/home/home_screen.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/library/macro_step.dart';
import 'package:clipbridge/screens/app_root.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/history_controller.dart';
import 'package:clipbridge/state/layout_controller.dart';
import 'package:clipbridge/state/library_controller.dart';
import 'package:clipbridge/state/navigation.dart';
import 'package:clipbridge/state/theme_controller.dart';
import 'package:clipbridge/store/extension_store.dart';
import 'package:clipbridge/store/store_screen.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/welcome/welcome.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/model.dart';

import 'support/catalogue.dart';
import 'support/chat.dart';
import 'support/layouts.dart';
import 'support/memory_layouts.dart';

class _Connected extends DongleController {
  @override
  DongleState build() => DongleState(
    connection: DongleConnection.connected,
    device: ClipBridgeDevice.forTesting(BluetoothDevice.fromId('AA:01')),
    paired: true,
    known: const [KnownDongle(id: 'AA:01', name: 'Work Mac', publicKey: 'AAAA')],
    targetId: 'AA:01',
  );

  @override
  Future<List<NearbyDongle>> scanNearby({Duration duration = Duration.zero}) async => [];
}

class _History extends HistoryController {
  @override
  Future<List<ClipEntry>> build() async => [
    ClipEntry(
      id: 1,
      text: 'ssh pi@192.168.1.40',
      createdAt: DateTime(2026),
      lastUsedAt: DateTime(2026),
      sendCount: 2,
    ),
  ];
}

class _Library extends LibraryController {
  @override
  Future<LibraryState> build() async => const LibraryState(
    categories: [Category(id: 1, name: 'Unsorted')],
    items: [
      LibraryItem(
        id: 1,
        categoryId: 1,
        name: 'Open Terminal',
        kind: LibraryKind.macro,
        steps: [KeyStep('return')],
      ),
    ],
  );
}

/// The real home screen showing [layout], in [theme], with every store
/// extension installed.
Future<ProviderContainer> pump(
  WidgetTester tester,
  Layout layout, {
  ThemeSpec? theme,
  double textScale = 1,
  bool installAll = true,
}) async {
  SharedPreferences.setMockInitialValues({
    Walkthrough.seenKey: true,
    WelcomeController.seenKey: true,
    HintsSeen.prefsKey: Hints.all,
    if (installAll)
      InstalledExtensions.prefsKey: jsonEncode((jsonDecode(bundledIndex) as Map)['extensions']),
  });
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final repo = MemoryLayoutRepository();
  await repo.insert(theme == null ? layout : layout.copyWith(theme: theme));
  final store = (await tester.runAsync(sampleStore))!;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongleProvider.overrideWith(_Connected.new),
        historyProvider.overrideWith(_History.new),
        libraryProvider.overrideWith(_Library.new),
        layoutRepositoryProvider.overrideWith((_) async => repo),
        templatesFromDisk(),
        ...store,
        ...offlineChat(),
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
  final c = ProviderScope.containerOf(tester.element(find.byType(AppRoot)));
  await c.read(installedExtensionsProvider.future);
  await tester.pumpAndSettle();
  return c;
}

BuildContext homeContext(WidgetTester tester) =>
    tester.element(find.byType(HomeScreen, skipOffstage: false));

/// Opens app [id] over the home screen; [check] runs on it, then it closes.
Future<void> withApp(
  WidgetTester tester,
  String id,
  Future<void> Function() check, {
  bool edit = false,
}) async {
  unawaited(openApp(homeContext(tester), id, edit: edit));
  await tester.pumpAndSettle();
  await check();
  Navigator.of(homeContext(tester)).popUntil((r) => r.isFirst);
  await tester.pumpAndSettle();
}

/// Ids of every app with a page, in [c]'s catalogue.
List<String> pageApps(ProviderContainer c) => [
  for (final a in c.read(appCatalogProvider).all)
    if (a.page != null) a.id,
];

/// A second of frames, for wiggle mode, which never settles.
Future<void> frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Every page passes the platform's accessibility guidelines: tap targets
/// big enough for iOS (44 pt) and labelled, and text with enough contrast.
Future<void> checkGuidelines(WidgetTester tester, String where) async {
  for (final (name, guideline) in [
    ('44 pt tap targets', iOSTapTargetGuideline),
    ('labelled tap targets', labeledTapTargetGuideline),
    ('text contrast', textContrastGuideline),
  ]) {
    await expectLater(tester, meetsGuideline(guideline), reason: '$where: $name');
  }
}

void main() {
  testWidgets('the home screen and every app meet the guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    final c = await pump(tester, standardLayout());
    await checkGuidelines(tester, 'home screen');
    for (final id in c.read(appCatalogProvider).byId.keys) {
      await withApp(tester, id, () => checkGuidelines(tester, id));
    }
    handle.dispose();
  });

  for (final preset in ['terminal', 'amber', 'paper', 'high_contrast']) {
    testWidgets('Classic in $preset meets the guidelines', (tester) async {
      final handle = tester.ensureSemantics();
      final layout = classicLayout();
      await pump(tester, layout, theme: ThemeSpec(preset: preset));
      await checkGuidelines(tester, '$preset home');
      for (final p in layout.pages) {
        await withApp(tester, p.id, () => checkGuidelines(tester, '$preset ${p.title}'));
      }
      handle.dispose();
    });
  }

  testWidgets('edit mode meets the guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    final c = await pump(tester, standardLayout());
    for (final id in pageApps(c)) {
      await withApp(tester, id, () => checkGuidelines(tester, 'editing $id'), edit: true);
    }
    handle.dispose();
  });

  testWidgets('wiggle mode and the home screen sheets meet the guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    final c = await pump(tester, standardLayout());
    Future<void> close() async {
      await tester.tapAt(const Offset(20, 20));
      await frames(tester);
    }

    await tester.longPress(find.text('Remote').last);
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'tile menu');
    await close();

    c.read(homeEditingProvider.notifier).set(true);
    await frames(tester);
    await checkGuidelines(tester, 'wiggle mode');
    await tester.tap(find.byTooltip('Add an app or widget'));
    await frames(tester);
    await checkGuidelines(tester, 'add sheet');
    await close();
    c.read(homeEditingProvider.notifier).set(false);
    await tester.pumpAndSettle();
    handle.dispose();
  });

  testWidgets('the store, an extension and installing meet the guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, standardLayout(), installAll: false);
    unawaited(openApp(homeContext(tester), AppIds.store));
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'store');
    await tester.scrollUntilVisible(
      find.text(sampleName),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text(sampleName));
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'extension page');
    await tester.tap(find.byType(InstallButton).first);
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'permissions');
    handle.dispose();
  });

  testWidgets('the editing sheets and screens meet the guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    final c = await pump(tester, classicLayout());
    Future<void> close() async {
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
    }

    unawaited(openApp(homeContext(tester), 'remote'));
    await tester.pumpAndSettle();
    c.read(editModeProvider.notifier).set(true);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Edit Key bar'));
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'block menu');
    await close();

    await tester.tap(find.text('add to this section').first);
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'block picker');
    await tester.scrollUntilVisible(
      find.text('Button'),
      200,
      scrollable: find
          .descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable))
          .first,
    );
    await tester.tap(find.text('Button'));
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'tool button settings');
    await close();

    await tester.tap(find.byTooltip('App settings'));
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'app settings');
    await close();

    await tester.tap(find.byTooltip('Theme'));
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'theme picker');
    await close();

    await tester.tap(find.text('DONE'));
    await tester.pumpAndSettle();
    await withApp(tester, AppIds.dongles, () async {
      await tester.tap(find.byTooltip('Home screens'));
      await tester.pumpAndSettle();
      await checkGuidelines(tester, 'layouts screen');
    });
    handle.dispose();
  });

  testWidgets('home and every app still lay out with larger text', (tester) async {
    final c = await pump(tester, standardLayout(), textScale: 1.35);
    expect(tester.takeException(), isNull, reason: 'home');
    for (final id in c.read(appCatalogProvider).byId.keys) {
      await withApp(tester, id, () async {
        expect(tester.takeException(), isNull, reason: id);
      });
    }
  });
}
