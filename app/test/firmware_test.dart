import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/firmware/firmware_image.dart';
import 'package:clipbridge/firmware/firmware_source.dart';
import 'package:clipbridge/firmware/firmware_updater.dart';

Uint8List _hex(String s) => Uint8List.fromList([
  for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16),
]);

/// The dongle's side of the update protocol (ota_core.c), minus the signature.
class _FakeDongle {
  final Uint8List expectedHeader;
  final int length;
  final written = BytesBuilder();
  final ops = <int>[];
  int next = 0;
  bool active = false, finished = false;

  /// Replies to the op with this index get [status] instead.
  final Map<int, int> failAt = {};

  /// Ops at these indexes "lose" the link: the call throws and nothing happens.
  final Set<int> dropAt = {};

  _FakeDongle(this.expectedHeader, this.length);

  Future<OtaReply> send(Uint8List op) async {
    final i = ops.length;
    ops.add(op[0]);
    if (dropAt.contains(i)) throw StateError('disconnected');
    final forced = failAt[i];
    if (forced != null) return OtaReply(forced, next);
    switch (op[0]) {
      case FirmwareUpdater.opBegin:
        expect(op.sublist(1), expectedHeader);
        active = true; // same header: keep `next`, i.e. resume
      case FirmwareUpdater.opData:
        if (!active) return OtaReply(ClipBridgeWriteException.updateSequence, next);
        final offset = ByteData.sublistView(op).getUint32(1);
        final bytes = op.sublist(5);
        if (offset + bytes.length <= next) return OtaReply(0, next);
        if (offset != next) return OtaReply(ClipBridgeWriteException.updateSequence, next);
        written.add(bytes);
        next += bytes.length;
      case FirmwareUpdater.opFinish:
        if (next != length) return OtaReply(ClipBridgeWriteException.updateSequence, next);
        finished = true;
      case FirmwareUpdater.opAbort:
        active = false;
        next = 0;
    }
    return OtaReply(0, next);
  }
}

void main() {
  // Signed by tools/ota_sign.py in tools/gen_test_vectors.py; the firmware tests use it too.
  final v =
      jsonDecode(File('../tools/test_vectors.json').readAsStringSync()) as Map<String, dynamic>;
  final file = _hex(v['ota_file'] as String);
  final imageBytes = _hex(v['ota_image'] as String);

  group('FirmwareImage', () {
    test('parses the signed test vector', () async {
      final fw = await FirmwareImage.parse(file, source: 'test');
      expect(fw.version, v['ota_version']);
      expect(fw.securityVersion, v['ota_security_version']);
      expect(fw.length, imageBytes.length);
      expect(fw.image, imageBytes);
      expect(fw.header, file.sublist(0, FirmwareImage.headerLength));
      expect(fw.source, 'test');
    });

    test('rejects files that are not firmware or are damaged', () async {
      Future<void> bad(List<int> bytes) =>
          expectLater(FirmwareImage.parse(bytes), throwsA(isA<FormatException>()));
      await bad(file.sublist(0, FirmwareImage.headerLength));
      await bad([0x50, 0x4B, ...file.sublist(2)]); // a zip, say
      await bad([...file.sublist(0, 4), 2, ...file.sublist(5)]); // future format
      await bad(file.sublist(0, file.length - 1)); // truncated image
      final flipped = Uint8List.fromList(file)..[file.length - 1] ^= 1;
      await bad(flipped); // image doesn't match the hash
    });
  });

  group('FirmwareUpdater', () {
    late FirmwareImage fw;
    setUp(() async => fw = await FirmwareImage.parse(file));

    test('sends BEGIN, every block in order, then FINISH', () async {
      final d = _FakeDongle(fw.header, fw.length);
      final progress = <int>[];
      await FirmwareUpdater(d.send, blockSize: 30).run(fw, onProgress: progress.add);
      expect(d.finished, isTrue);
      expect(d.written.toBytes(), imageBytes);
      expect(d.ops, [1, 2, 2, 2, 2, 3]);
      expect(progress, [0, 30, 60, 90, 100]);
    });

    test('resumes where the dongle stopped', () async {
      final d = _FakeDongle(fw.header, fw.length);
      d.dropAt.add(3); // the link drops on the third block
      final updater = FirmwareUpdater(d.send, blockSize: 30);
      await expectLater(updater.run(fw), throwsStateError);
      expect(d.next, 60);

      final progress = <int>[];
      await FirmwareUpdater(d.send, blockSize: 30).run(fw, onProgress: progress.add);
      expect(progress.first, 60); // BEGIN with the same file reports how far it got
      expect(d.finished, isTrue);
      expect(d.written.toBytes(), imageBytes);
    });

    test('follows the dongle when a block went missing', () async {
      final d = _FakeDongle(fw.header, fw.length);
      // Block 0 never reached the flash; the dongle says it's still at 0, so it's resent.
      d.failAt[1] = ClipBridgeWriteException.updateSequence;
      await FirmwareUpdater(d.send, blockSize: 30).run(fw);
      expect(d.written.toBytes(), imageBytes);
      expect(d.finished, isTrue);
    });

    test('a refusal ends the update with its error', () async {
      final d = _FakeDongle(fw.header, fw.length);
      d.failAt[0] = ClipBridgeWriteException.badSignature;
      await expectLater(
        FirmwareUpdater(d.send).run(fw),
        throwsA(
          isA<ClipBridgeWriteException>().having(
            (e) => e.code,
            'code',
            ClipBridgeWriteException.badSignature,
          ),
        ),
      );
      expect(d.ops, [FirmwareUpdater.opBegin]);
    });

    test('gives up if the dongle keeps saying the offset is wrong', () async {
      final d = _FakeDongle(fw.header, fw.length);
      for (var i = 1; i < 10; i++) {
        d.failAt[i] = ClipBridgeWriteException.updateSequence;
      }
      await expectLater(
        FirmwareUpdater(d.send, blockSize: 30).run(fw),
        throwsA(isA<ClipBridgeWriteException>()),
      );
      expect(d.ops.length, lessThan(10));
    });

    test('cancel stops before the next op and aborts on the dongle', () async {
      final d = _FakeDongle(fw.header, fw.length);
      late FirmwareUpdater updater;
      updater = FirmwareUpdater((op) async {
        final r = await d.send(op);
        if (op[0] == FirmwareUpdater.opData && d.next == 30) await updater.cancel();
        return r;
      }, blockSize: 30);
      await expectLater(updater.run(fw), throwsA(isA<FirmwareUpdateCancelled>()));
      expect(d.ops, [1, 2, 4]);
      expect(d.finished, isFalse);
      expect(d.next, 0);
    });

    test('blocks fit in one transfer', () {
      // [mime len][x-cb/ota][op][offset][block] + encryption must stay under the PSRAM limit.
      expect(
        1 + 8 + 5 + FirmwareUpdater.defaultBlockSize + 25,
        lessThan(ClipBridgeDevice.maxTransfer),
      );
    });
  });

  test('OtaReply parses the Transfer Control notification', () {
    final r = OtaReply.tryParse([0x84, 0x8F, 0x00, 0x01, 0x02, 0x03])!;
    expect(r.status, 0x8F);
    expect(r.next, 0x010203);
    expect(OtaReply.tryParse([0x83, 0, 0, 0]), isNull);
    expect(OtaReply.tryParse([0x84, 0]), isNull);
  });

  group('GitHub release', () {
    test('finds the signed firmware among the release assets', () {
      final (tag, url) = FirmwareSources.releaseAsset({
        'tag_name': 'v1.2.0',
        'assets': [
          {'name': 'clipbridge-firmware-v1.2.0.zip', 'browser_download_url': 'https://x/zip'},
          {'name': 'clipbridge-v1.2.0.cbfw', 'browser_download_url': 'https://x/cbfw'},
        ],
      });
      expect(tag, 'v1.2.0');
      expect(url, Uri.parse('https://x/cbfw'));
    });

    test('a release without signed firmware is an error', () {
      expect(
        () => FirmwareSources.releaseAsset({'tag_name': 'v1.0.0', 'assets': <Object>[]}),
        throwsFormatException,
      );
      expect(() => FirmwareSources.releaseAsset('nope'), throwsFormatException);
    });
  });

  test('a random file is never mistaken for firmware', () async {
    final rng = Random(1);
    final junk = List.generate(400, (_) => rng.nextInt(256));
    await expectLater(FirmwareImage.parse(junk), throwsA(isA<FormatException>()));
  });
}
