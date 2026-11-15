import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/history/clip_entry.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/history_controller.dart';
import 'package:clipbridge/state/library_controller.dart';
import 'package:clipbridge/state/navigation.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/block_page.dart';
import 'package:clipbridge/workspace/model.dart';
import 'package:clipbridge/workspace/modules/action_button.dart';
import 'package:clipbridge/workspace/modules/key_bar.dart';
import 'package:clipbridge/workspace/modules/live_keyboard.dart';
import 'package:clipbridge/workspace/modules/remote_session.dart';
import 'package:clipbridge/workspace/workspace_shell.dart';

import 'support/layouts.dart';

class _Dongle extends DongleController {
  final bool connected;
  _Dongle({this.connected = false});

  @override
  DongleState build() => connected
      ? DongleState(
          connection: DongleConnection.connected,
          device: ClipBridgeDevice.forTesting(BluetoothDevice.fromId('AA:01')),
          paired: true,
          targetId: 'AA:01',
        )
      : const DongleState();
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

BlockSpec block(String module, {int span = 4, Map<String, Object?> settings = const {}}) =>
    BlockSpec(
      id: '$module-${settings.hashCode}',
      module: module,
      span: span,
      settings: BlockSettings(settings),
    );

PageSpec page(String id, List<Section> sections, {List<BlockSpec> actions = const []}) =>
    PageSpec(id: id, title: id.toUpperCase(), headerActions: actions, sections: sections);

Future<ProviderContainer> pump(
  WidgetTester tester,
  Widget home, {
  Layout? layout,
  bool connected = false,
}) async {
  SharedPreferences.setMockInitialValues({Walkthrough.seenKey: true});
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(), // a fresh scope each pump, so new overrides apply
      overrides: [
        dongleProvider.overrideWith(() => _Dongle(connected: connected)),
        historyProvider.overrideWith(_EmptyHistory.new),
        libraryProvider.overrideWith(_EmptyLibrary.new),
        if (layout != null) activeLayout(layout),
      ],
      child: MaterialApp(theme: CbTheme.light(), home: home),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byWidget(home)));
}

void main() {
  testWidgets('blocks from a newer app show as unsupported; the rest still work', (tester) async {
    await pump(
      tester,
      BlockPage(
        page: page(
          'p',
          [
            GridSection(id: 'g', blocks: [block('hologram'), block('send_clipboard', span: 2)]),
            const UnknownSection('w', {'type': 'wheel'}),
          ],
          actions: [block('beam')],
        ),
      ),
    );
    expect(find.text('This block needs a newer version of ClipBridge.'), findsNWidgets(2));
    expect(find.byTooltip('Needs a newer ClipBridge'), findsOneWidget);
    expect(find.text('SEND CLIPBOARD'), findsOneWidget);
  });

  testWidgets('a hidden block leaves no gap', (tester) async {
    Future<double> keyBarTop({required bool connected}) async {
      await pump(
        tester,
        BlockPage(
          page: page('p', [
            GridSection(
              id: 'g',
              blocks: [
                block('connect_notice', settings: {'message': 'Not connected'}),
                block('key_bar'),
              ],
            ),
          ]),
        ),
        connected: connected,
      );
      return tester.getTopLeft(find.byType(KeyBar)).dy;
    }

    final withNotice = await keyBarTop(connected: false);
    expect(find.text('Not connected'), findsOneWidget);
    final without = await keyBarTop(connected: true);
    expect(find.text('Not connected'), findsNothing);
    // The notice's height plus one row gap, nothing more.
    expect(withNotice - without, greaterThan(BlockPage.rowGap));
    final header = tester.getBottomLeft(find.text('P')).dy;
    expect(without - header, lessThan(30), reason: 'key bar sits right under the header');
  });

  testWidgets('one-column blocks in a row of their own line up as quarters', (tester) async {
    BlockSpec tool(String id, int span) => BlockSpec(
      id: id,
      module: 'action_button',
      span: span,
      settings: const BlockSettings({
        'action': {'type': 'send_clipboard'},
      }),
    );
    await pump(
      tester,
      BlockPage(
        page: page('p', [
          GridSection(id: 'g', blocks: [tool('a', 1), tool('b', 1)]),
          GridSection(id: 'h', blocks: [tool('c', 2)]),
        ]),
      ),
    );
    final cells = find.byType(ActionButtonBlock);
    final a = tester.getRect(cells.at(0)),
        b = tester.getRect(cells.at(1)),
        c = tester.getRect(cells.at(2));
    // 390 wide: (390 - 2 × 20 - 3 × 10) / 4 = 80 a column.
    expect(a.width, closeTo(80, 0.01));
    expect(b.left - a.right, BlockPage.columnGap);
    expect(
      c.width,
      closeTo(a.width * 2 + BlockPage.columnGap, 0.01),
      reason: 'two columns line up with two singles',
    );
    expect(c.right, closeTo(b.right, 0.01));
  });

  testWidgets('a one-column square block stays square; its neighbours share the rest', (
    tester,
  ) async {
    await pump(
      tester,
      BlockPage(
        page: page('p', [
          GridSection(
            id: 'g',
            blocks: [
              block('send_clipboard', span: 2),
              block('fetch_clipboard', span: 1),
              block('compose', span: 1),
            ],
          ),
        ]),
      ),
    );
    final fetch = tester.getSize(find.byTooltip('Get your computer\'s clipboard'));
    expect(fetch.width, fetch.height);
    final send = tester.getSize(find.text('SEND CLIPBOARD').hitTestable());
    expect(send.width, greaterThan(fetch.width));
  });

  group('shell', () {
    Layout pages(int n) => Layout(
      name: 't',
      pages: [
        for (var i = 1; i <= n; i++)
          page(
            'p$i',
            [
              GridSection(id: 'g$i', blocks: [block('key_bar')]),
            ],
            actions: [block('keyboard_toggle', span: 1)],
          ),
      ],
    );

    testWidgets('more pages than fit go behind MORE', (tester) async {
      final c = await pump(tester, const WorkspaceShell(), layout: pages(7));
      for (final t in ['P1', 'P2', 'P3', 'P4', 'MORE', 'DONGLE']) {
        expect(find.text(t), findsWidgets, reason: t);
      }
      expect(find.text('P5'), findsNothing);
      await tester.tap(find.text('MORE'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('P6'));
      await tester.pumpAndSettle();
      expect(c.read(selectedPageProvider), 'p6');
      expect(find.text('P6'), findsOneWidget, reason: 'its header');
    });

    testWidgets('only the page on screen holds the live keyboard, and switching drops it', (
      tester,
    ) async {
      final c = await pump(tester, const WorkspaceShell(), layout: pages(2), connected: true);
      expect(find.byType(LiveKeyboardCapture, skipOffstage: false), findsOneWidget);

      c.read(liveKeyboardProvider.notifier).set(true);
      await tester.pump();
      await tester.tap(find.text('P2').last);
      await tester.pumpAndSettle();
      expect(c.read(liveKeyboardProvider), isFalse);
      expect(find.byType(LiveKeyboardCapture, skipOffstage: false), findsOneWidget);
    });

    testWidgets('a layout with no pages says so and offers a reset', (tester) async {
      await pump(
        tester,
        const WorkspaceShell(),
        layout: const Layout(name: 'Empty', pages: []),
      );
      expect(find.text('The layout "Empty" has no pages.'), findsOneWidget);
      expect(find.text('RESET TO CLASSIC'), findsOneWidget);
    });

    testWidgets('a selected page that no longer exists falls back to the first', (tester) async {
      final c = await pump(tester, const WorkspaceShell(), layout: pages(2));
      c.read(selectedPageProvider.notifier).select('gone');
      await tester.pumpAndSettle();
      expect(tester.widget<BlockPage>(find.byType(BlockPage).first).active, isTrue);
    });
  });
}
