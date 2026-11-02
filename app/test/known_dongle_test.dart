import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/ble/known_dongle.dart';

NearbyDongle _d(String id, int rssi) => NearbyDongle(id: id, advertisedName: id, rssi: rssi);

void main() {
  group('choosing a dongle', () {
    test('the chosen dongle wins when it is in range, even if weaker', () {
      expect(
        chooseDongle(found: [_d('a', -40), _d('b', -80)], target: 'b', known: {'a', 'b'}),
        'b',
      );
    });

    test('otherwise the strongest paired dongle in range', () {
      expect(
        chooseDongle(
          found: [_d('a', -70), _d('b', -50), _d('x', -30)],
          target: 'gone',
          known: {'a', 'b', 'gone'},
        ),
        'b',
      );
    });

    test('never a stranger once something is paired', () {
      expect(chooseDongle(found: [_d('x', -30)], target: null, known: {'a'}), isNull);
    });

    test('first run: the strongest dongle in range', () {
      expect(chooseDongle(found: [_d('x', -70), _d('y', -40)], target: null, known: {}), 'y');
    });

    test('a dongle picked for pairing is the only choice', () {
      expect(chooseDongle(found: [_d('a', -30)], target: 'new', known: {'a'}), isNull);
      expect(
        chooseDongle(found: [_d('a', -30), _d('new', -90)], target: 'new', known: {'a'}),
        'new',
      );
    });

    test('nothing in range: keep scanning', () {
      expect(chooseDongle(found: [], target: 'a', known: {'a'}), isNull);
    });
  });

  group('names', () {
    test('are trimmed and stripped of control characters', () {
      expect(KnownDongle.cleanName('  Work\nMac  '), 'Work Mac');
      expect(KnownDongle.cleanName('   '), isNull);
    });

    test('are cut to 20 bytes without splitting a character', () {
      final long = KnownDongle.cleanName('abcdefghijklmnopqrstuvwxyz')!;
      expect(long, 'abcdefghijklmnopqrst');
      // "é" is 2 bytes and "☕" 3: 18 + 3 would be 21, so the cup goes.
      final cut = KnownDongle.cleanName('${'é' * 9}☕')!;
      expect(cut, 'é' * 9);
      expect(utf8.encode(cut).length, lessThanOrEqualTo(KnownDongle.maxNameBytes));
    });
  });

  test('the list round-trips through JSON', () {
    final ds = [
      KnownDongle(
        id: 'A-1',
        name: 'Work Mac',
        publicKey: 'a2V5',
        lastConnected: DateTime(2026, 11, 1, 9),
      ),
      const KnownDongle(id: 'B-2', name: 'Desktop', publicKey: 'b2V5'),
    ];
    final back = KnownDongle.decodeAll(KnownDongle.encodeAll(ds));
    expect(back.map((d) => (d.id, d.name, d.publicKey, d.lastConnected)), [
      for (final d in ds) (d.id, d.name, d.publicKey, d.lastConnected),
    ]);
  });
}
