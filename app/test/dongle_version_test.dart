import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/ble/dongle_version.dart';
import 'package:clipbridge/ble/known_dongle.dart';

/// The Version characteristic as firmware encodes it (version_info.c).
List<int> _encode(int protocol, int minApp, String fw) {
  final b = utf8.encode(fw);
  return [protocol, minApp, b.length, ...b];
}

void main() {
  group('decoding', () {
    test('reads the protocol, the minimum app protocol and the firmware version', () {
      final v = DongleVersion.fromBytes(_encode(2, 2, 'v0.3.0-2-gabc1234'));
      expect(v.protocol, 2);
      expect(v.minAppProtocol, 2);
      expect(v.firmware, 'v0.3.0-2-gabc1234');
      expect(v.firmwareLabel, 'v0.3.0-2-gabc1234');
    });

    test('ignores fields added after the firmware version', () {
      expect(
        DongleVersion.fromBytes([..._encode(3, 2, 'v1'), 0xAA, 0xBB]),
        const DongleVersion(protocol: 3, minAppProtocol: 2, firmware: 'v1'),
      );
    });

    test('an empty firmware version is unknown', () {
      final v = DongleVersion.fromBytes([2, 2, 0]);
      expect(v.firmware, isNull);
      expect(v.firmwareLabel, 'unknown');
    });

    test('rejects a value too short for its own length byte', () {
      expect(() => DongleVersion.fromBytes([2, 2]), throwsFormatException);
      expect(() => DongleVersion.fromBytes([2, 2, 5, 0x41]), throwsFormatException);
    });

    test('survives malformed UTF-8', () {
      expect(DongleVersion.fromBytes([2, 2, 2, 0x41, 0xFF]).firmware, startsWith('A'));
    });
  });

  group('compatibility', () {
    test('this app speaks protocol 5 and needs a dongle on 2 or later', () {
      expect(DongleVersion.appProtocol, 5);
      expect(DongleVersion.easyPairingProtocol, 4);
      expect(DongleVersion.minDongleProtocol, 2);
    });

    test('only protocol 3 dongles take firmware updates from the app', () {
      expect(const DongleVersion(protocol: 2, minAppProtocol: 2).canUpdateOverBle, isFalse);
      expect(const DongleVersion(protocol: 2, minAppProtocol: 2).check, VersionCheck.ok);
      expect(const DongleVersion(protocol: 3, minAppProtocol: 2).canUpdateOverBle, isTrue);
      expect(DongleVersion.legacy.canUpdateOverBle, isFalse);
    });

    test('only protocol 5 dongles press media keys', () {
      expect(const DongleVersion(protocol: 4, minAppProtocol: 2).canSendMediaKeys, isFalse);
      expect(const DongleVersion(protocol: 4, minAppProtocol: 2).check, VersionCheck.ok);
      expect(const DongleVersion(protocol: 5, minAppProtocol: 2).canSendMediaKeys, isTrue);
      expect(const DongleVersion(protocol: 5, minAppProtocol: 2).canUpdateOverBle, isTrue);
      expect(DongleVersion.legacy.canSendMediaKeys, isFalse);
    });

    test('matching versions are fine', () {
      expect(DongleVersion.fromBytes(_encode(2, 2, 'v0.3.0')).check, VersionCheck.ok);
    });

    test('newer firmware that still accepts this app is fine', () {
      expect(DongleVersion.fromBytes(_encode(6, 2, 'v2.0.0')).check, VersionCheck.ok);
    });

    test('firmware without the Version characteristic is older than v2', () {
      expect(DongleVersion.legacy.check, VersionCheck.updateDongle);
      expect(DongleVersion.legacy.firmwareLabel, 'older than v2');
    });

    test('a dongle that reports protocol 1 needs a firmware update', () {
      expect(DongleVersion.fromBytes(_encode(1, 1, 'v0.1.0')).check, VersionCheck.updateDongle);
    });

    test('a dongle that needs a newer app says so', () {
      expect(DongleVersion.fromBytes(_encode(7, 6, 'v5.0.0')).check, VersionCheck.updateApp);
    });

    test('an old dongle is reported before anything else', () {
      expect(const DongleVersion(protocol: 1, minAppProtocol: 9).check, VersionCheck.updateDongle);
    });
  });

  test('a known dongle remembers its firmware version', () {
    const d = KnownDongle(id: 'AA:01', name: 'Work Mac', publicKey: 'AAAA', firmware: 'v0.3.0');
    final back = KnownDongle.decodeAll(KnownDongle.encodeAll([d])).single;
    expect(back.firmware, 'v0.3.0');
    expect(KnownDongle.fromJson({'id': 'x', 'name': 'n', 'key': 'k'}).firmware, isNull);
    expect(d.copyWith(name: 'Home').firmware, 'v0.3.0');
  });
}
