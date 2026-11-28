import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../ble/clipbridge_device.dart';
import 'firmware_image.dart';

/// The dongle's answer to one update op: Transfer Control [0x84][status][next u32].
class OtaReply {
  /// 0 or a CB_ATT_ERR_* code.
  final int status;

  /// Bytes the dongle has written: where the next DATA block starts.
  final int next;

  const OtaReply(this.status, this.next);

  static OtaReply? tryParse(List<int> v) {
    if (v.length < 6 || v[0] != opcode) return null;
    return OtaReply(v[1], ByteData.sublistView(Uint8List.fromList(v)).getUint32(2));
  }

  static const opcode = 0x84;
}

/// Thrown by [FirmwareUpdater.run] after [FirmwareUpdater.cancel].
class FirmwareUpdateCancelled implements Exception {
  @override
  String toString() => 'Firmware update cancelled.';
}

/// Sends one x-cb/ota payload over the encrypted session and returns the
/// dongle's reply. Throws if the link drops.
typedef OtaSend = Future<OtaReply> Function(Uint8List op);

/// Drives a firmware update: BEGIN, DATA blocks in order, FINISH
/// (docs/protocol.md#firmware-update). Running it again with the same image
/// after a dropped connection resumes where the dongle stopped.
class FirmwareUpdater {
  static const opBegin = 0x01, opData = 0x02, opFinish = 0x03, opAbort = 0x04;

  /// One encrypted chunked transfer per block. Bigger blocks waste less time on
  /// round trips; smaller ones lose less on a disconnect.
  static const defaultBlockSize = 32 * 1024;

  /// Wrong-offset replies in a row before giving up (each one resyncs).
  static const _maxResyncs = 3;

  final OtaSend send;
  final int blockSize;

  bool _cancelled = false;

  FirmwareUpdater(this.send, {this.blockSize = defaultBlockSize});

  Future<OtaReply> _send(Uint8List op) {
    if (_cancelled) throw FirmwareUpdateCancelled();
    return send(op);
  }

  /// Sends [fw]; [onProgress] gets bytes the dongle has written so far.
  /// Returns once the dongle has checked the image and is rebooting into it.
  Future<void> run(FirmwareImage fw, {void Function(int written)? onProgress}) async {
    var next = _check(await _send(Uint8List.fromList([opBegin, ...fw.header]))).next;
    onProgress?.call(next);
    var resyncs = 0;
    while (next < fw.length) {
      final end = min(next + blockSize, fw.length);
      final op = BytesBuilder(copy: false)
        ..addByte(opData)
        ..add((ByteData(4)..setUint32(0, next)).buffer.asUint8List())
        ..add(Uint8List.sublistView(fw.image, next, end));
      final reply = await _send(op.takeBytes());
      if (reply.status == ClipBridgeWriteException.updateSequence &&
          reply.next <= fw.length &&
          ++resyncs <= _maxResyncs) {
        next = reply.next; // the dongle says where it got to
        continue;
      }
      next = _check(reply).next;
      resyncs = 0;
      onProgress?.call(next);
    }
    _check(await _send(Uint8List.fromList([opFinish])));
  }

  /// Stops [run] before its next op and asks the dongle to discard the partly
  /// sent image. Best effort.
  Future<void> cancel() async {
    _cancelled = true;
    try {
      await send(Uint8List.fromList([opAbort]));
    } on Object catch (e) {
      // The update is stopping either way; the dongle drops a half-written
      // image on its next boot. Log it so a stuck abort can be traced.
      debugPrint('Firmware update: the abort didn\'t reach the dongle: $e');
    }
  }

  static OtaReply _check(OtaReply r) {
    if (r.status != 0) throw ClipBridgeWriteException.code(r.status);
    return r;
  }
}
