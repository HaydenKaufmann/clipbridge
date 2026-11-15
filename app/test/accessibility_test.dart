import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/ble/known_dongle.dart';
import 'package:clipbridge/history/clip_entry.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/library/macro_step.dart';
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
import 'package:clipbridge/workspace/templates.dart';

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

/// The real shell showing [layout], in [theme].
Future<ProviderContainer> pump(
  WidgetTester tester,
  Layout layout, {
  ThemeSpec? theme,
  double textScale = 1,
}) async {
  SharedPreferences.setMockInitialValues({Walkthrough.seenKey: true});
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final repo = MemoryLayoutRepository();
  await repo.insert(theme == null ? layout : layout.copyWith(theme: theme));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongleProvider.overrideWith(_Connected.new),
        historyProvider.overrideWith(_History.new),
        libraryProvider.overrideWith(_Library.new),
        layoutRepositoryProvider.overrideWith((_) async => repo),
        templatesFromDisk(),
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
  c.read(shellOpenProvider.notifier).open();
  await tester.pumpAndSettle();
  return c;
}

Layout template(LayoutTemplate t) => LayoutTemplate.parse(File(t.assetPath).readAsStringSync());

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
  for (final t in LayoutTemplate.values) {
    testWidgets('${t.title}: every page meets the guidelines', (tester) async {
      final handle = tester.ensureSemantics();
      final layout = template(t);
      final c = await pump(tester, layout);
      for (final p in layout.pages) {
        c.read(selectedPageProvider.notifier).select(p.id);
        await tester.pumpAndSettle();
        await checkGuidelines(tester, '${t.title} ${p.title}');
      }
      handle.dispose();
    });
  }

  for (final preset in ['terminal', 'amber', 'paper', 'high_contrast']) {
    testWidgets('Classic in $preset meets the guidelines', (tester) async {
      final handle = tester.ensureSemantics();
      final layout = classicLayout();
      final c = await pump(tester, layout, theme: ThemeSpec(preset: preset));
      for (final p in layout.pages) {
        c.read(selectedPageProvider.notifier).select(p.id);
        await tester.pumpAndSettle();
        await checkGuidelines(tester, '$preset ${p.title}');
      }
      handle.dispose();
    });
  }

  testWidgets('edit mode meets the guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    final layout = template(LayoutTemplate.developer);
    final c = await pump(tester, layout);
    c.read(editModeProvider.notifier).set(true);
    for (final p in layout.pages) {
      c.read(selectedPageProvider.notifier).select(p.id);
      await tester.pumpAndSettle();
      await checkGuidelines(tester, 'editing ${p.title}');
    }
    handle.dispose();
  });

  testWidgets('the editing sheets and screens meet the guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    final c = await pump(tester, classicLayout());
    Future<void> close() async {
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
    }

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
      find.text('Tool button'),
      200,
      scrollable: find
          .descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable))
          .first,
    );
    await tester.tap(find.text('Tool button'));
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'tool button settings');
    await close();

    await tester.tap(find.byTooltip('Page settings'));
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'page settings');
    await close();

    await tester.tap(find.byTooltip('Theme'));
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'theme picker');
    await close();

    await tester.tap(find.text('DONE'));
    await tester.pumpAndSettle();
    c.read(shellOpenProvider.notifier).close();
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'dongle list');
    await tester.tap(find.byTooltip('Layouts and themes'));
    await tester.pumpAndSettle();
    await checkGuidelines(tester, 'layouts screen');
    handle.dispose();
  });

  for (final t in LayoutTemplate.values) {
    testWidgets('${t.title} still lays out with larger text', (tester) async {
      final layout = template(t);
      final c = await pump(tester, layout, textScale: 1.35);
      for (final p in layout.pages) {
        c.read(selectedPageProvider.notifier).select(p.id);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '${t.title} ${p.title}');
      }
    });
  }
}
