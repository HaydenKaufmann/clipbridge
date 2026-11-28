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
import 'package:clipbridge/store/extension_store.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/welcome/welcome.dart';
import 'package:clipbridge/widgets/walkthrough.dart';

import 'support/layouts.dart';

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

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  _FakeDongle? dongle,
  Brightness brightness = Brightness.light,
  VoidCallback? onDefaultExtensions,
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
        activeLayout(),
        if (onDefaultExtensions != null)
          defaultExtensionsProvider.overrideWith((_) async => onDefaultExtensions()),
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

/// Taps the home screen icon labelled [name] and waits for the app to open.
Future<void> _openApp(WidgetTester tester, String name) async {
  await tester.tap(find.text(name).last);
  await tester.pumpAndSettle();
}

/// Back to the home screen with the bar at the bottom of an app.
Future<void> _goHome(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('Home').last);
  await tester.pumpAndSettle();
}

Future<void> _openClipboard(WidgetTester tester) => _openApp(tester, 'Clipboard');

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({
      Walkthrough.seenKey: true,
      WelcomeController.seenKey: true,
      HintsSeen.prefsKey: Hints.all,
    }),
  );

  testWidgets('opens on the home screen: the dongle bar, then app icons', (tester) async {
    await _pump(tester);
    expect(find.text('NO DONGLE'), findsOneWidget);
    for (final name in ['REMOTE', 'Library', 'Clipboard', 'Store', 'Settings', 'Dongles']) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    expect(find.bySemanticsLabel('Page 1 of 1'), findsOneWidget);
  });

  testWidgets('Dongles lists paired dongles and new ones nearby', (tester) async {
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
    await _openApp(tester, 'Dongles');

    expect(find.text('YOUR DONGLES'), findsOneWidget);
    expect(find.text('Work Mac'), findsOneWidget);
    expect(find.text('in range'), findsOneWidget);
    expect(find.text('ClipBridge-1A2B'), findsOneWidget);
    expect(find.text('pair ›'), findsOneWidget);
  });

  testWidgets('tapping a paired dongle connects and goes back home', (tester) async {
    final dongle = _FakeDongle(initial: const DongleState(known: [_workMac]));
    await _pump(tester, dongle: dongle);
    await _openApp(tester, 'Dongles');

    await tester.tap(find.text('Work Mac'));
    await tester.pumpAndSettle();

    expect(dongle.picked, ['AA:01']);
    expect(find.text('YOUR DONGLES'), findsNothing);
    expect(find.text('WORK MAC'), findsOneWidget, reason: 'the dongle bar names it');
  });

  testWidgets('tapping a new dongle pairs; cancelling goes back to the one in use', (tester) async {
    final dongle = _FakeDongle(
      initial: const DongleState(known: [_workMac], targetId: 'AA:01'),
      nearby: [_stranger],
    );
    await _pump(tester, dongle: dongle);
    await _openApp(tester, 'Dongles');

    await tester.tap(find.text('ClipBridge-1A2B'));
    await tester.pumpAndSettle();
    expect(find.text('Pair with ClipBridge'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(dongle.picked, ['BB:02', 'AA:01']);
    expect(find.text('YOUR DONGLES'), findsNothing, reason: 'back on the paired one, so home');
  });

  testWidgets('the dongle in use goes home with "open", and the dongle bar opens Dongles', (
    tester,
  ) async {
    await _pump(
      tester,
      dongle: _FakeDongle(initial: _connected(const [_workMac], 'AA:01', paired: true)),
    );
    await _openApp(tester, 'Dongles');
    expect(find.text('IN USE'), findsOneWidget);

    await tester.tap(find.text('open ›'));
    await tester.pumpAndSettle();
    expect(find.text('YOUR DONGLES'), findsNothing);

    await tester.tap(find.text('WORK MAC'));
    await tester.pumpAndSettle();
    expect(find.text('YOUR DONGLES'), findsOneWidget);
  });

  testWidgets('first launch shows the welcome, then the walkthrough; both are remembered', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({HintsSeen.prefsKey: Hints.all});
    await _pump(tester);

    expect(find.text('WELCOME TO CLIPBRIDGE'), findsOneWidget);
    await tester.tap(find.text('SHOW ME'));
    await _settle(tester);
    expect(find.text('HOW IT WORKS'), findsOneWidget);
    for (final heading in ['WHAT YOU CAN DO', 'THE AGENT (OPTIONAL)', 'YOUR DATA']) {
      await tester.tap(find.text('NEXT'));
      await _settle(tester);
      expect(find.text(heading), findsOneWidget);
    }
    await tester.tap(find.text('NEXT'));
    await _settle(tester);
    expect(find.text('SET UP'), findsOneWidget);
    await tester.tap(find.text('DONE'));
    await _settle(tester);
    expect(find.text('WELCOME TO CLIPBRIDGE'), findsNothing);
    expect((await SharedPreferences.getInstance()).getBool(WelcomeController.seenKey), isTrue);

    await _openClipboard(tester);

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

  testWidgets('the default extensions install while the welcome shows', (tester) async {
    // Its checklist opens Computer Setup, so it must be there before home.
    SharedPreferences.setMockInitialValues({});
    var installs = 0;
    await _pump(tester, onDefaultExtensions: () => installs++);
    expect(find.text('WELCOME TO CLIPBRIDGE'), findsOneWidget);
    expect(installs, 1);
  });

  testWidgets('skipping the welcome goes home and is remembered', (tester) async {
    SharedPreferences.setMockInitialValues({Walkthrough.seenKey: true});
    await _pump(tester);
    await tester.tap(find.text('SKIP'));
    await tester.pumpAndSettle();
    expect(find.text('WELCOME TO CLIPBRIDGE'), findsNothing);
    expect((await SharedPreferences.getInstance()).getBool(WelcomeController.seenKey), isTrue);
  });

  testWidgets('a returning user goes straight to the clipboard', (tester) async {
    await _pump(tester);
    await _openClipboard(tester);
    expect(find.textContaining('GETTING STARTED'), findsNothing);
    expect(find.text('SEND CLIPBOARD'), findsOneWidget);
  });

  testWidgets('icons open apps, the home bar comes back, the status card opens Dongles', (
    tester,
  ) async {
    await _pump(tester, brightness: Brightness.dark);
    await _openApp(tester, 'REMOTE');
    expect(find.text('Connect to a paired dongle to use the trackpad.'), findsOneWidget);
    await _goHome(tester);

    await _openApp(tester, 'Library');
    expect(find.textContaining('Save text, shortcuts and macros'), findsOneWidget);
    await _goHome(tester);

    await _openClipboard(tester);
    await tester.tap(find.text('SEARCHING…'));
    await tester.pumpAndSettle();
    expect(find.text('RECENT ACTIVITY'), findsOneWidget);
  });

  testWidgets('help explains the screen and can replay the walkthrough', (tester) async {
    await _pump(tester);
    await _openClipboard(tester);

    await tester.tap(find.byTooltip('Help and tips').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('SEND CLIPBOARD sends'), findsOneWidget);
    await tester.tap(find.text('replay getting started'));
    await tester.pumpAndSettle();
    expect(find.text('GETTING STARTED · 1/3'), findsOneWidget);
  });
}

/// A second of frames: the welcome's animations loop, so they never settle.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
