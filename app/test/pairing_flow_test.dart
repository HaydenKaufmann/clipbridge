import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/ble/dongle_version.dart';
import 'package:clipbridge/crypto/key_store.dart';
import 'package:clipbridge/pairing/computer_type.dart';
import 'package:clipbridge/pairing/pairing_session.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/widgets/pairing_flow.dart';

PairingStatus _pairing(PairState s) => PairingStatus(s, Uint8List(16), Uint8List(16));

final _device = ClipBridgeDevice.forTesting(BluetoothDevice.fromId('BB:02'));

DongleState _state(PairState pair, {int protocol = 4, bool agent = false}) => DongleState(
  connection: DongleConnection.connected,
  device: _device,
  version: DongleVersion(protocol: protocol, minAppProtocol: 2),
  status: DeviceStatus(1, true, agent ? 1 : 0, 0),
  pairing: _pairing(pair),
);

/// Plays the dongle: the test moves its pairing state; BOOT is [boot].
class _FakeDongle extends DongleController {
  final DongleState initial;
  final hosts = <int?>[];
  var boot = Completer<void>();
  Object? beginError;

  _FakeDongle(this.initial);

  @override
  DongleState build() => initial;

  void setPairing(PairState s) => state = state.copyWith(pairing: _pairing(s));

  @override
  Future<(PairingSession, String)> beginPairing({int? host}) async {
    hosts.add(host);
    if (beginError case final e?) throw e;
    setPairing(PairState.awaitingConfirm);
    return (PairingSession(_device, KeyStore()), '042137');
  }

  @override
  Future<void> finishPairing(PairingSession session) async {
    await boot.future;
    state = state.copyWith(paired: true, pairing: _pairing(PairState.paired));
  }
}

/// The screen keeps a spinner and a blinking light going, so it never "settles":
/// pump long enough for routes, prefs and fake futures instead.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<bool?> _open(WidgetTester tester, _FakeDongle dongle) async {
  bool? result;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dongleProvider.overrideWith(() => dongle)],
      child: MaterialApp(
        theme: CbTheme.light(),
        home: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async => result = await runPairingFlow(context, ref),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await _settle(tester);
  return result;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a new dongle: pick the computer once, then BOOT alone finishes', (tester) async {
    final dongle = _FakeDongle(_state(PairState.windowOpen));
    await _open(tester, dongle);

    expect(find.text('What is the dongle plugged into?'), findsOneWidget);
    await tester.tap(find.text('Mac'));
    await _settle(tester);

    // The window was already open, so the exchange started with no tap.
    expect(dongle.hosts, [ComputerType.mac.hostByte]);
    expect(find.text('042 137'), findsOneWidget);
    expect(find.textContaining('Spotlight'), findsOneWidget);
    expect(find.text('CODES MATCH'), findsNothing, reason: 'BOOT is the confirmation');

    dongle.boot.complete();
    await _settle(tester);
    expect(find.text('Paired'), findsOneWidget);
    expect(find.textContaining('Esc'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await _settle(tester);
    expect(find.text('PAIR WITH CLIPBRIDGE'), findsNothing, reason: 'closes by itself');
    expect((await SharedPreferences.getInstance()).getString(ComputerType.prefsKey), 'mac');
  });

  testWidgets('waits for the BOOT hold instead of failing when the window is shut', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({ComputerType.prefsKey: 'windows'});
    final dongle = _FakeDongle(_state(PairState.paired));
    await _open(tester, dongle);

    expect(find.text('Hold BOOT for 2 seconds'), findsOneWidget);
    expect(find.text('Computer: Windows'), findsOneWidget);
    expect(dongle.hosts, isEmpty);

    dongle.setPairing(PairState.windowOpen);
    await _settle(tester);
    expect(dongle.hosts, [ComputerType.windows.hostByte]);
    expect(find.textContaining('Start search'), findsOneWidget);
  });

  testWidgets('with the agent running, the computer question is skipped', (tester) async {
    final dongle = _FakeDongle(_state(PairState.windowOpen, agent: true));
    await _open(tester, dongle);

    expect(find.text('What is the dongle plugged into?'), findsNothing);
    expect(find.textContaining('ClipBridge window'), findsOneWidget);
  });

  testWidgets('older firmware: no computer question, no host byte, typed code', (tester) async {
    final dongle = _FakeDongle(_state(PairState.windowOpen, protocol: 3));
    await _open(tester, dongle);

    expect(find.text('What is the dongle plugged into?'), findsNothing);
    expect(dongle.hosts, [null]);
    expect(find.textContaining('where your cursor is'), findsOneWidget);
  });

  testWidgets('a refused start waits for the dongle to move on, then retries', (tester) async {
    SharedPreferences.setMockInitialValues({ComputerType.prefsKey: 'mac'});
    final dongle = _FakeDongle(_state(PairState.awaitingConfirm))
      ..beginError = ClipBridgeWriteException(ClipBridgeWriteException.pairingNotOpen, 'not open');
    await _open(tester, dongle);

    expect(dongle.hosts, hasLength(1));
    expect(find.text('Finishing an earlier try…'), findsOneWidget);

    dongle.beginError = null;
    dongle.setPairing(PairState.windowOpen);
    await _settle(tester);
    expect(dongle.hosts, hasLength(2));
    expect(find.text('042 137'), findsOneWidget);
  });

  testWidgets('"Codes don\'t match" cancels and returns false', (tester) async {
    SharedPreferences.setMockInitialValues({ComputerType.prefsKey: 'mac'});
    final dongle = _FakeDongle(_state(PairState.windowOpen));
    await _open(tester, dongle);

    await tester.tap(find.text('Codes don\'t match'));
    await _settle(tester);
    expect(find.text('PAIR WITH CLIPBRIDGE'), findsNothing);
    expect(find.textContaining('Don\'t press BOOT'), findsOneWidget);
  });
}
