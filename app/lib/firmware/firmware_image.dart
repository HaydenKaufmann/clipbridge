import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// A signed firmware file (.cbfw) made by tools/ota_sign.py:
/// manifest (80 bytes) ‖ signature (64) ‖ image. See docs/protocol.md#firmware-update.
///
/// The app only checks that the file is well formed and the image matches the
/// manifest's hash; the dongle checks the signature before writing anything.
class FirmwareImage {
  static const manifestLength = 80;
  static const signatureLength = 64;
  static const headerLength = manifestLength + signatureLength;
  static const _magic = [0x43, 0x42, 0x46, 0x57]; // "CBFW"
  static const _format = 1;

  /// Manifest and signature, sent as-is in BEGIN.
  final Uint8List header;
  final Uint8List image;
  final String version;
  final int securityVersion;

  /// Where it came from, for the UI ("bundled", "GitHub v1.2.0", a file name).
  final String source;

  FirmwareImage._(this.header, this.image, this.version, this.securityVersion, this.source);

  /// Parses and checks a .cbfw file. Throws [FormatException] if it isn't one.
  static Future<FirmwareImage> parse(List<int> bytes, {String source = ''}) async {
    if (bytes.length <= headerLength) throw const FormatException('too short for a firmware file');
    final b = Uint8List.fromList(bytes);
    for (var i = 0; i < _magic.length; i++) {
      if (b[i] != _magic[i]) throw const FormatException('not a ClipBridge firmware file');
    }
    if (b[4] != _format) throw FormatException('unsupported firmware file format ${b[4]}');
    final m = ByteData.sublistView(b, 0, manifestLength);
    final length = m.getUint32(8);
    final image = Uint8List.sublistView(b, headerLength);
    if (image.length != length) {
      throw FormatException('image is ${image.length} bytes; the manifest says $length');
    }
    final hash = await Sha256().hash(image);
    final expected = b.sublist(16, 48);
    for (var i = 0; i < expected.length; i++) {
      if (hash.bytes[i] != expected[i]) {
        throw const FormatException('image doesn\'t match its manifest (damaged download?)');
      }
    }
    final versionBytes = b.sublist(48, manifestLength).takeWhile((c) => c != 0).toList();
    return FirmwareImage._(
      Uint8List.sublistView(b, 0, headerLength),
      image,
      utf8.decode(versionBytes, allowMalformed: true),
      m.getUint32(12),
      source,
    );
  }

  int get length => image.length;
}
