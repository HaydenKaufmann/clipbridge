import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/ble/clipbridge_uuids.dart';

void main() {
  test('UUIDs match firmware base', () {
    expect(ClipBridgeUuids.service.str128, '7a1c1000-5e2b-4c6d-9f3a-1b2c3d4e5f60');
    expect(ClipBridgeUuids.clipboardWrite.str128, '7a1c0001-5e2b-4c6d-9f3a-1b2c3d4e5f60');
  });

  test('DeviceStatus decodes firmware struct', () {
    final s = DeviceStatus.fromBytes([1, 0, 0, 0]);
    expect(s.version, 1);
    expect(s.usbConnected, false);
    expect(s.modeName, 'HID');
  });
}
