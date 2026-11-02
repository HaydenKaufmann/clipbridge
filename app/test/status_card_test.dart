import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/ble/known_dongle.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/widgets/status_card.dart';

void main() {
  DeviceStatus status({bool usb = true, int mode = 0}) => DeviceStatus(1, usb, mode, 0);

  test('bluetooth off asks for attention', () {
    final s = statusSummary(const DongleState(connection: DongleConnection.bluetoothOff));
    expect(s.title, 'BLUETOOTH OFF');
    expect(s.tone, StatusTone.attention);
  });

  test('searching and connecting are waiting states', () {
    expect(statusSummary(const DongleState()).title, 'SEARCHING…');
    expect(
      statusSummary(const DongleState(connection: DongleConnection.connecting)).tone,
      StatusTone.waiting,
    );
    expect(
      statusSummary(
        const DongleState(connection: DongleConnection.connected, checkingPairing: true),
      ).title,
      'CONNECTING…',
    );
  });

  test('connected but unpaired offers pairing', () {
    final s = statusSummary(DongleState(connection: DongleConnection.connected, status: status()));
    expect(s.title, 'NOT PAIRED');
    expect(s.offerPairing, isTrue);
  });

  test('paired without a computer says so', () {
    final s = statusSummary(
      DongleState(connection: DongleConnection.connected, paired: true, status: status(usb: false)),
    );
    expect(s.title, 'READY · NO COMPUTER');
    expect(s.offerPairing, isFalse);
  });

  test('ready names where text goes', () {
    final clip = statusSummary(
      DongleState(connection: DongleConnection.connected, paired: true, status: status(mode: 1)),
    );
    final typing = statusSummary(
      DongleState(connection: DongleConnection.connected, paired: true, status: status()),
    );
    expect(clip.tone, StatusTone.ready);
    expect(clip.detail, contains('clipboard'));
    expect(typing.detail, contains('types'));
  });

  test('names the dongle once there are names', () {
    const known = [
      KnownDongle(id: 'w', name: 'Work Mac', publicKey: 'k'),
      KnownDongle(id: 'd', name: 'Desktop', publicKey: 'k'),
    ];
    expect(
      statusSummary(const DongleState(known: known, targetId: 'd')).detail,
      'looking for Desktop',
    );
    expect(statusSummary(const DongleState()).detail, 'looking for your dongle');
    expect(
      statusSummary(
        const DongleState(
          known: [KnownDongle(id: 'w', name: 'Work Mac', publicKey: 'k')],
        ),
      ).detail,
      'looking for Work Mac',
    );
  });
}
