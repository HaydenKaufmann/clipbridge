import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/ble/dongle_version.dart';
import 'package:clipbridge/ble/known_dongle.dart';
import 'package:clipbridge/history/clip_entry.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/pairing/pairing_session.dart';
import 'package:clipbridge/screens/app_root.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/history_controller.dart';
import 'package:clipbridge/state/library_controller.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/welcome/welcome.dart';
import 'package:clipbridge/widgets/walkthrough.dart';

import 'support/layouts.dart';

const _workMac = KnownDongle(id: 'AA:01', name: 'Work Mac', publicKey: 'AAAA', firmware: 'v0.2.0');
const _stranger = NearbyDongle(id: 'BB:02', advertisedName: 'ClipBridge-1A2B', rssi: -50);

const _current = DongleVersion(protocol: 2, minAppProtocol: 2, firmware: 'v0.3.0');
const _future = DongleVersion(protocol: 5, minAppProtocol: 4, firmware: 'v9.0.0');

/// No Bluetooth: picking a dongle connects at once and reports [versions] for it.
class _FakeDongle extends DongleController {
  final DongleState initial;
  final List<NearbyDongle> nearby;
  final Map<String, DongleVersion> versions;
  final picked = <String>[];

  _FakeDongle({
    this.initial = const DongleState(),
    this.nearby = const [],
    this.versions = const {},
  });

  @override
  DongleState build() => initial;

  @override
  Future<List<NearbyDongle>> scanNearby({Duration duration = Duration.zero}) async => nearby;

  @override
  Future<void> switchTo(String id) async {
    picked.add(id);
    final version = versions[id] ?? _current;
    state = _connected(
      state.known,
      id,
      version,
      paired: version.check == VersionCheck.ok && state.known.any((d) => d.id == id),
    );
  }
}

DongleState _connected(
  List<KnownDongle> known,
  String id,
  DongleVersion version, {
  required bool paired,
}) => DongleState(
  connection: DongleConnection.connected,
  device: ClipBridgeDevice.forTesting(BluetoothDevice.fromId(id)),
  version: version,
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

Future<ProviderContainer> _pump(WidgetTester tester, _FakeDongle dongle) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongleProvider.overrideWith(() => dongle),
        historyProvider.overrideWith(_EmptyHistory.new),
        libraryProvider.overrideWith(_EmptyLibrary.new),
        activeLayout(),
      ],
      child: MaterialApp(theme: CbTheme.light(), home: const AppRoot()),
    ),
  );
  await tester.pumpAndSettle();
  // The dongle list is the Dongles app.
  await tester.tap(find.text('Dongles').last);
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(AppRoot, skipOffstage: false)));
}

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({
      Walkthrough.seenKey: true,
      WelcomeController.seenKey: true,
      HintsSeen.prefsKey: Hints.all,
    }),
  );

  testWidgets('a new dongle with old firmware asks for a firmware update instead of pairing', (
    tester,
  ) async {
    final dongle = _FakeDongle(
      initial: const DongleState(known: [_workMac], targetId: 'AA:01'),
      nearby: [_stranger],
      versions: {'BB:02': DongleVersion.legacy},
    );
    await _pump(tester, dongle);

    await tester.tap(find.text('ClipBridge-1A2B'));
    await tester.pumpAndSettle();

    expect(find.text('UPDATE THE DONGLE FIRMWARE'), findsOneWidget);
    expect(find.text('Pair with ClipBridge'), findsNothing);
    expect(find.text('older than v2'), findsOneWidget);
    expect(find.textContaining('./flash.sh'), findsOneWidget);

    await tester.tap(find.text('BACK TO DONGLES'));
    await tester.pumpAndSettle();
    expect(dongle.picked, ['BB:02', 'AA:01'], reason: 'back to the dongle that was in use');
    expect(find.text('YOUR DONGLES'), findsNothing, reason: 'it\'s paired, so back home');
  });

  testWidgets('a dongle that needs a newer app says to update the app', (tester) async {
    final dongle = _FakeDongle(
      initial: const DongleState(known: [_workMac]),
      versions: {'AA:01': _future},
    );
    await _pump(tester, dongle);

    await tester.tap(find.text('Work Mac'));
    await tester.pumpAndSettle();

    expect(find.text('UPDATE THE APP'), findsOneWidget);
    expect(find.text('v9.0.0'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    // The list and the card say so too, and lead back to the explanation.
    expect(find.text('UPDATE THE APP · v9.0.0'), findsOneWidget);
    expect(find.text('PAIR'), findsNothing);
    await tester.scrollUntilVisible(find.text('what to do'), 100);
    await tester.tap(find.text('what to do'));
    await tester.pumpAndSettle();
    expect(find.text('UPDATE THE APP'), findsOneWidget);
  });

  testWidgets('a connected dongle with old firmware shows the update card, not PAIR', (
    tester,
  ) async {
    await _pump(
      tester,
      _FakeDongle(
        initial: _connected(const [_workMac], 'AA:01', DongleVersion.legacy, paired: false),
      ),
    );

    expect(find.text('UPDATE FIRMWARE · older than v2'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('what to do'), 100);
    expect(find.text('UPDATE THE DONGLE FIRMWARE'), findsOneWidget);
    expect(find.text('PAIR'), findsNothing);

    await tester.tap(find.text('why ›'));
    await tester.pumpAndSettle();
    expect(find.text('UPDATE NEEDED'), findsOneWidget);
  });

  testWidgets('shows the firmware version of the dongle in use and of the others', (tester) async {
    const home = KnownDongle(id: 'CC:03', name: 'Home PC', publicKey: 'CCCC', firmware: 'v0.1.9');
    await _pump(
      tester,
      _FakeDongle(initial: _connected(const [_workMac, home], 'AA:01', _current, paired: true)),
    );

    expect(find.text('IN USE · v0.3.0'), findsOneWidget, reason: 'what it reports now');
    expect(find.text('not seen yet · v0.1.9'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('firmware'), 100);
    expect(find.text('v0.3.0'), findsOneWidget);
  });

  test('pairing refuses to start while the versions don\'t match', () async {
    final c = ProviderContainer(
      overrides: [
        dongleProvider.overrideWith(
          () => _FakeDongle(
            initial: _connected(const [], 'BB:02', DongleVersion.legacy, paired: false),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    await expectLater(
      c.read(dongleProvider.notifier).beginPairing(),
      throwsA(
        isA<PairingException>().having((e) => e.message, 'message', contains('dongle firmware')),
      ),
    );
  });
}
