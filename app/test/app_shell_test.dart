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
import 'package:clipbridge/screens/app_root.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/history_controller.dart';
import 'package:clipbridge/state/library_controller.dart';
import 'package:clipbridge/state/navigation.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/templates.dart';
import 'package:clipbridge/workspace/workspace_shell.dart';

const _workMac = KnownDongle(id: 'AA:01', name: 'Work Mac', publicKey: 'AAAA');
const _stranger = NearbyDongle(id: 'BB:02', advertisedName: 'ClipBridge-1A2B', rssi: -50);

/// No Bluetooth in tests: starts in [initial], "finds" [nearby], and connects
/// instantly when a dongle is picked (paired if it's one this phone knows).
class _FakeDongle extends DongleController {
  final DongleState initial;
  final List<NearbyDongle> nearby;
  final picked = <String>[];

  _FakeDongle({this.initial = const DongleState(), this.nearby = const []});

  @override
  DongleState build() => initial;

  @override
  Future<List<NearbyDongle>> scanNearby({Duration duration = Duration.zero}) async => nearby;

  @override
  Future<void> switchTo(String id) async {
    picked.add(id);
    state = _connected(state.known, id, paired: state.known.any((d) => d.id == id));
  }
}

DongleState _connected(List<KnownDongle> known, String id, {required bool paired}) => DongleState(
  connection: DongleConnection.connected,
  device: ClipBridgeDevice.forTesting(BluetoothDevice.fromId(id)),
  paired: paired,
  known: known,
  targetId: id,
);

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

/// Which shell the tests run against: the fixed screens, or the same tabs
/// drawn from the Classic layout. Every test runs against both.
var _blockShell = false;

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  _FakeDongle? dongle,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongleProvider.overrideWith(() => dongle ?? _FakeDongle()),
        historyProvider.overrideWith(_EmptyHistory.new),
        libraryProvider.overrideWith(_EmptyLibrary.new),
        useBlockShellProvider.overrideWithValue(_blockShell),
        // Read from disk: bundle loads don't complete under the test clock.
        activeLayoutProvider.overrideWith(
          (_) => LayoutTemplate.parse(File(LayoutTemplate.classic.assetPath).readAsStringSync()),
        ),
      ],
      child: MaterialApp(
        theme: brightness == Brightness.light ? CbTheme.light() : CbTheme.dark(),
        home: const AppRoot(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(AppRoot)));
}

/// Opens the tabs on CLIPBOARD, as if a dongle had connected and the user switched there.
Future<void> _openClipboard(WidgetTester tester, ProviderContainer c) async {
  c.read(shellOpenProvider.notifier).open();
  await tester.pumpAndSettle();
  await tester.tap(find.text('CLIPBOARD'));
  await tester.pumpAndSettle();
}

void main() {
  for (final blockShell in [false, true]) {
    group(blockShell ? 'layout shell' : 'fixed shell', () {
      setUp(() => _blockShell = blockShell);

      setUp(() => SharedPreferences.setMockInitialValues({Walkthrough.seenKey: true}));

      testWidgets('opens on the dongle list: paired dongles and new ones nearby', (tester) async {
        await _pump(
          tester,
          dongle: _FakeDongle(
            initial: const DongleState(known: [_workMac]),
            nearby: [
              _stranger,
              const NearbyDongle(id: 'AA:01', advertisedName: 'Work', rssi: -70),
            ],
          ),
        );

        expect(find.text('YOUR DONGLES'), findsOneWidget);
        expect(find.text('Work Mac'), findsOneWidget);
        expect(find.text('in range'), findsOneWidget);
        expect(find.text('ClipBridge-1A2B'), findsOneWidget);
        expect(find.text('pair ›'), findsOneWidget);
        expect(find.text('REMOTE'), findsNothing); // no tab bar until connected
      });

      testWidgets('tapping a paired dongle connects and opens on REMOTE', (tester) async {
        final dongle = _FakeDongle(initial: const DongleState(known: [_workMac]));
        final c = await _pump(tester, dongle: dongle);

        await tester.tap(find.text('Work Mac'));
        await tester.pumpAndSettle();

        expect(dongle.picked, ['AA:01']);
        expect(c.read(shellOpenProvider), isTrue);
        expect(c.read(selectedTabProvider), SelectedTab.remote);
        final x = [
          for (final t in ['REMOTE', 'LIBRARY', 'CLIPBOARD', 'DONGLE'])
            tester.getCenter(find.text(t).last).dx,
        ];
        expect(x, orderedEquals([...x]..sort()), reason: 'tabs in order');
      });

      testWidgets('tapping a new dongle pairs; cancelling goes back to the one in use', (
        tester,
      ) async {
        final dongle = _FakeDongle(
          initial: const DongleState(known: [_workMac], targetId: 'AA:01'),
          nearby: [_stranger],
        );
        final c = await _pump(tester, dongle: dongle);

        await tester.tap(find.text('ClipBridge-1A2B'));
        await tester.pumpAndSettle();
        expect(find.text('Pair with ClipBridge'), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(dongle.picked, ['BB:02', 'AA:01']);
        expect(c.read(shellOpenProvider), isTrue); // back on the paired one, so on to REMOTE
      });

      testWidgets('DONGLE goes back to the list, and the connected dongle opens the tabs again', (
        tester,
      ) async {
        final c = await _pump(
          tester,
          dongle: _FakeDongle(initial: _connected(const [_workMac], 'AA:01', paired: true)),
        );
        expect(find.text('IN USE'), findsOneWidget);

        await tester.tap(find.text('open ›'));
        await tester.pumpAndSettle();
        expect(c.read(shellOpenProvider), isTrue);
        expect(find.text('YOUR DONGLES'), findsNothing);

        await tester.tap(find.text('DONGLE'));
        await tester.pumpAndSettle();
        expect(c.read(shellOpenProvider), isFalse);
        expect(find.text('YOUR DONGLES'), findsOneWidget);
        expect(find.text('Work Mac'), findsOneWidget);
      });

      testWidgets('first launch shows the walkthrough, and finishing it is remembered', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({});
        final c = await _pump(tester);
        await _openClipboard(tester, c);

        expect(find.text('GETTING STARTED · 1/3'), findsOneWidget);
        await tester.tap(find.text('Next →'));
        await tester.pumpAndSettle();
        expect(find.text('GETTING STARTED · 2/3'), findsOneWidget);
        await tester.tap(find.text('Next →'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Got it'));
        await tester.pumpAndSettle();

        expect(find.textContaining('GETTING STARTED'), findsNothing);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(Walkthrough.seenKey), isTrue);
      });

      testWidgets('a returning user goes straight to the clipboard', (tester) async {
        final c = await _pump(tester);
        await _openClipboard(tester, c);
        expect(find.textContaining('GETTING STARTED'), findsNothing);
        expect(find.text('SEND CLIPBOARD'), findsOneWidget);
      });

      testWidgets('tabs switch screens, and the status card opens the dongle list', (tester) async {
        final c = await _pump(tester, brightness: Brightness.dark);
        c.read(shellOpenProvider.notifier).open();
        await tester.pumpAndSettle();
        expect(find.text('Connect to a paired dongle to use the trackpad.'), findsOneWidget);

        await tester.tap(find.text('LIBRARY'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Save text, shortcuts and macros'), findsOneWidget);

        await tester.tap(find.text('CLIPBOARD'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('SEARCHING…'));
        await tester.pumpAndSettle();
        expect(c.read(shellOpenProvider), isFalse);
        expect(find.text('RECENT ACTIVITY'), findsOneWidget);
      });

      testWidgets('help explains the screen and can replay the walkthrough', (tester) async {
        final c = await _pump(tester);
        await _openClipboard(tester, c);

        await tester.tap(find.byTooltip('Help and tips').first);
        await tester.pumpAndSettle();
        expect(find.textContaining('SEND CLIPBOARD sends'), findsOneWidget);
        await tester.tap(find.text('replay getting started'));
        await tester.pumpAndSettle();
        expect(find.text('GETTING STARTED · 1/3'), findsOneWidget);
      });
    });
  }
}
