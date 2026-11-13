import 'package:flutter_blue_plus/flutter_blue_plus.dart';

/// Must match firmware/main/ble_clipboard.c.
/// Base UUID 7a1cXXXX-5e2b-4c6d-9f3a-1b2c3d4e5f60, XXXX = short id.
Guid _cbUuid(int shortId) =>
    Guid('7a1c${shortId.toRadixString(16).padLeft(4, '0')}-5e2b-4c6d-9f3a-1b2c3d4e5f60');

class ClipBridgeUuids {
  static final service = _cbUuid(0x1000);
  static final clipboardWrite = _cbUuid(0x0001);
  static final transferControl = _cbUuid(0x0002);
  static final deviceStatus = _cbUuid(0x0003);
  static final clipboardRead = _cbUuid(0x0004);
  static final version = _cbUuid(0x0005);

  static final cryptoService = _cbUuid(0x1001);
  static final keyExchange = _cbUuid(0x0010);
  static final sessionNonce = _cbUuid(0x0011);
  static final pairingStatus = _cbUuid(0x0012);
}
