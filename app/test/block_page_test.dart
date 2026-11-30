import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/ai/chat_widget.dart';
import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/history/clip_entry.dart';
import 'package:clipbridge/home/app_screen.dart';
import 'package:clipbridge/home/apps.dart';
import 'package:clipbridge/home/home_edits.dart';
import 'package:clipbridge/home/home_model.dart';
import 'package:clipbridge/home/home_screen.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/history_controller.dart';
import 'package:clipbridge/state/layout_controller.dart';
import 'package:clipbridge/state/library_controller.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/welcome/welcome.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/block_page.dart';
import 'package:clipbridge/workspace/layout_repository.dart';
import 'package:clipbridge/workspace/model.dart';
import 'package:clipbridge/workspace/modules/action_button.dart';
import 'package:clipbridge/workspace/modules/key_bar.dart';
import 'package:clipbridge/workspace/modules/trackpad.dart';
import 'package:clipbridge/workspace/modules/live_keyboard.dart';
import 'package:clipbridge/workspace/modules/remote_session.dart';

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
  SharedPreferences.setMockInitialValues({
    Walkthrough.seenKey: true,
    WelcomeController.seenKey: true,
    HintsSeen.prefsKey: Hints.all,
  });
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
    expect(find.byTooltip('Sends whatever your phone last copied'), findsOneWidget);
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
    final send = tester.getSize(find.text('SEND').hitTestable());
    expect(send.width, greaterThan(fetch.width));
  });

  group('home screen', () {
    Layout apps(int n, {TileSize size = TileSize.icon}) => Layout(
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
      home: HomeSpec(
        pages: [
          HomePage(
            id: 'h',
            tiles: [for (var i = 1; i <= n; i++) HomeTile(id: 't$i', app: 'p$i')],
          ),
        ],
      ).normalized(),
    );

    testWidgets('more icons than fit flow onto a second page, swiped to', (tester) async {
      await pump(tester, const HomeScreen(), layout: apps(30));
      expect(find.bySemanticsLabel('Page 1 of 2'), findsOneWidget);
      expect(find.text('P24'), findsOneWidget);
      expect(find.text('P25'), findsNothing);
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
      await tester.pumpAndSettle();
      expect(find.text('P25'), findsOneWidget);
      expect(find.bySemanticsLabel('Page 2 of 2'), findsOneWidget);
    });

    testWidgets('an app holds the live keyboard, and going home drops it', (tester) async {
      final c = await pump(tester, const HomeScreen(), layout: apps(2), connected: true);
      expect(find.byType(LiveKeyboardCapture), findsOneWidget, reason: 'home\'s own');
      await tester.tap(find.text('P1'));
      await tester.pumpAndSettle();
      expect(
        find.byType(LiveKeyboardCapture, skipOffstage: false),
        findsOneWidget,
        reason: 'only the app\'s, so the two don\'t fight over the keyboard',
      );

      c.read(liveKeyboardProvider.notifier).set(true);
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Home').last);
      await tester.pumpAndSettle();
      expect(c.read(liveKeyboardProvider), isFalse);
    });

    testWidgets('the trackpad\'s keyboard button types from the home screen, with the key bar', (
      tester,
    ) async {
      final c = await pump(tester, const HomeScreen(), layout: standardLayout(), connected: true);
      expect(find.byType(LiveKeyboardCapture), findsOneWidget, reason: 'home holds the field');
      final keyboard = find.bySemanticsLabel('Keyboard: type live on your computer');

      await tester.tap(keyboard);
      await tester.pumpAndSettle();
      expect(c.read(liveKeyboardProvider), isTrue);
      expect(find.byType(AppScreen), findsNothing, reason: 'still on the home screen');
      expect(find.byType(KeyBar), findsOneWidget, reason: 'the bar above the keyboard');

      // The same button puts it away (the key bar has none of its own here).
      expect(find.byTooltip('Hide keyboard'), findsNothing);
      await tester.tap(keyboard.last);
      await tester.pumpAndSettle();
      expect(c.read(liveKeyboardProvider), isFalse);
      expect(find.byType(KeyBar), findsNothing);

      // An open app holds its own field; home lets go of its one.
      await tester.tap(keyboard);
      await tester.pumpAndSettle();
      // The Remote app (its icon isn't on the standard home pages).
      unawaited(openApp(tester.element(find.byType(HomeScreen)), AppIds.keysMouse));
      await tester.pumpAndSettle();
      expect(c.read(liveKeyboardProvider), isFalse, reason: 'opening an app drops it');
      expect(find.byType(LiveKeyboardCapture, skipOffstage: false), findsOneWidget);
    });

    testWidgets(
      'typing from the trackpad keeps the dongle button and the trackpad above the keys',
      (tester) async {
        final c = await pump(tester, const HomeScreen(), layout: standardLayout(), connected: true);
        await tester.tap(find.bySemanticsLabel('Keyboard: type live on your computer'));
        // The phone keyboard comes up.
        tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        expect(c.read(liveKeyboardProvider), isTrue);
        expect(
          find.bySemanticsLabel(RegExp('Open dongles|Switch dongle')),
          findsOneWidget,
          reason: 'the dongle button stays on screen',
        );
        expect(find.byType(KeyBar), findsOneWidget);
        expect(
          find.byTooltip('Hide keyboard'),
          findsNothing,
          reason: 'the trackpad has the button',
        );
        final pad = tester.getRect(find.byType(Trackpad).last);
        final keys = tester.getRect(find.byType(KeyBar));
        expect(pad.bottom, lessThanOrEqualTo(keys.top), reason: 'the trackpad sits above the keys');
      },
    );

    Layout onePage(List<HomeTile> tiles) => standardLayout().copyWith(
      home: HomeSpec(
        pages: [HomePage(id: 'p', tiles: tiles)],
      ),
    );

    testWidgets('typing from a trackpad low on the page slides it up into view', (tester) async {
      final layout = onePage(const [
        HomeTile(id: 'c', app: 'clipboard', widget: 'actions', size: TileSize.medium),
        HomeTile(id: 't', app: 'keys_mouse', widget: 'trackpad', size: TileSize.large),
      ]);
      await pump(tester, const HomeScreen(), layout: layout, connected: true);
      final home = tester.getRect(find.byType(Trackpad));
      await tester.tap(find.bySemanticsLabel('Keyboard: type live on your computer'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final pad = tester.getRect(find.byType(Trackpad).last);
      final keys = tester.getRect(find.byType(KeyBar));
      expect(pad.bottom, lessThanOrEqualTo(keys.top), reason: 'above the keys');
      expect(pad.top, lessThan(home.top), reason: 'it moved up rather than being squashed');
      expect(pad.height, greaterThan(150), reason: 'still a usable trackpad');
    });

    testWidgets('a text field at the top of home doesn\'t get pushed off by the keyboard', (
      tester,
    ) async {
      final layout = onePage(const [
        HomeTile(id: 'a', app: 'chat', widget: 'prompt', size: TileSize.wide4),
      ]);
      await pump(tester, const HomeScreen(), layout: layout);
      final field = find.descendant(
        of: find.byType(ChatPromptTile),
        matching: find.byType(TextField),
      );
      final before = tester.getRect(field);
      tester
          .state<EditableTextState>(find.descendant(of: field, matching: find.byType(EditableText)))
          .requestKeyboard();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.pump();
      expect(tester.getRect(field), before, reason: 'it already clears the keys');
    });

    testWidgets('without a dongle the trackpad is dimmed and opens Dongles', (tester) async {
      final c = await pump(tester, const HomeScreen(), layout: standardLayout());
      expect(find.bySemanticsLabel('Keyboard: connect a dongle first'), findsNothing);
      await tester.tap(find.bySemanticsLabel(RegExp('dongle to use this')).first);
      await tester.pumpAndSettle();
      expect(c.read(liveKeyboardProvider), isFalse);
      expect(find.text('PAIRED'), findsOneWidget);
    });

    testWidgets('a layout that can\'t be read says so and offers to start afresh', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dongleProvider.overrideWith(_Dongle.new),
            activeLayoutProvider.overrideWithValue(
              AsyncData(
                StoredLayout(
                  id: 1,
                  layout: Layout(name: 'Odd', pages: const []),
                  unreadable: true,
                ),
              ),
            ),
          ],
          child: MaterialApp(theme: CbTheme.light(), home: const HomeScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Couldn\'t read the home screen "Odd".'), findsOneWidget);
      expect(find.text('START AFRESH'), findsOneWidget);
    });

    testWidgets('a tile of an app that\'s gone shows as missing', (tester) async {
      final layout = apps(1);
      await pump(
        tester,
        const HomeScreen(),
        layout: layout.copyWith(home: layout.home.addTile(HomeTile.icon('uninstalled'))),
      );
      expect(find.text('Missing app'), findsOneWidget);
    });
  });
}
