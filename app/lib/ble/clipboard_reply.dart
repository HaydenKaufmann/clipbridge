import 'dart:convert';
import 'dart:typed_data';

import '../crypto/clipbridge_crypto.dart';

/// The computer's clipboard, as the dongle sent it.
class ComputerClipboard {
  final String mime;
  final Uint8List data;

  const ComputerClipboard(this.mime, this.data);

  String? get text => mime == 'text/plain' ? utf8.decode(data, allowMalformed: true) : null;
}

/// The dongle said there's no reply; [code] is a ClipBridgeWriteException code.
class ReplyError implements Exception {
  final int code;
  const ReplyError(this.code);
}

/// Collects Clipboard Read notifications for one request (docs/protocol.md#computer--phone):
/// `[0xD0|0xD1][offset u32][bytes]` parts of the encrypted reply, or
/// `[0xDE][request id][error]`. Frames for other requests are ignored.
class ReplyAssembler {
  static const part = 0xD0, last = 0xD1, error = 0xDE;
  static const headerLength = 5;
  static const requestIdLength = 8;

  final Uint8List requestId;
  final _bytes = BytesBuilder(copy: false);

  ReplyAssembler(this.requestId);

  /// Returns the whole encrypted reply once the last part arrives, else null.
  /// Throws [ReplyError] for an error frame about this request, or
  /// [FormatException] if a part is missing.
  Uint8List? add(List<int> frame) {
    if (frame.isEmpty) return null;
    if (frame[0] == error) {
      if (frame.length == 2 + requestIdLength &&
          ClipBridgeCrypto.constantTimeEquals(frame.sublist(1, 1 + requestIdLength), requestId)) {
        throw ReplyError(frame[1 + requestIdLength]);
      }
      return null;
    }
    if ((frame[0] != part && frame[0] != last) || frame.length < headerLength) return null;
    final offset = ByteData.sublistView(Uint8List.fromList(frame.sublist(1, 5))).getUint32(0);
    if (offset != _bytes.length) {
      throw FormatException('reply part at $offset, expected ${_bytes.length}');
    }
    _bytes.add(frame.sublist(headerLength));
    return frame[0] == last ? _bytes.takeBytes() : null;
  }

  /// Decrypts the reply and checks it answers this request.
  Future<ComputerClipboard> open(
    Future<Uint8List> Function(List<int> msg) decrypt,
    Uint8List msg,
  ) async {
    final plain = await decrypt(msg);
    if (plain.length < requestIdLength + 2 ||
        !ClipBridgeCrypto.constantTimeEquals(plain.sublist(0, requestIdLength), requestId)) {
      throw const FormatException('the reply is for a different request');
    }
    final mimeLength = plain[requestIdLength];
    final start = requestIdLength + 1 + mimeLength;
    if (mimeLength == 0 || start > plain.length) throw const FormatException('bad reply payload');
    final mime = utf8.decode(plain.sublist(requestIdLength + 1, start));
    return ComputerClipboard(mime, Uint8List.sublistView(plain, start));
  }
}
