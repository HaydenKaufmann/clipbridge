import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/remote/input_ops.dart';

void main() {
  test('encodes ops in the layout the firmware parses', () {
    final b = InputBatch()
      ..key(HidKey.enter, mods: HidMod.gui)
      ..char('c', mods: HidMod.gui)
      ..mouse(buttons: MouseButton.left, dx: -2, dy: 300, wheel: -1)
      ..text('hi');
    expect(b.take(), [
      0x01, 0x08, 0x28, //
      0x02, 0x08, 0x63, //
      0x03, 0x01, 0xFF, 0xFE, 0x01, 0x2C, 0xFF, 0x00, //
      0x04, 0x00, 0x02, 0x68, 0x69,
    ]);
  });

  test('media keys are op 0x05 with a big-endian 16-bit usage', () {
    final b = InputBatch()
      ..consumer(HidConsumer.playPause)
      ..consumer(HidConsumer.volumeUp)
      ..consumer(HidConsumer.max);
    expect(b.take(), [0x05, 0x00, 0xCD, 0x05, 0x00, 0xE9, 0x05, 0x03, 0xFF]);
  });

  test('media key usages match the HID Consumer page', () {
    expect(
      [
        HidConsumer.playPause,
        HidConsumer.next,
        HidConsumer.previous,
        HidConsumer.volumeUp,
        HidConsumer.volumeDown,
        HidConsumer.mute,
      ],
      [0xCD, 0xB5, 0xB6, 0xE9, 0xEA, 0xE2],
    );
  });

  test('usages the dongle would reject are refused', () {
    expect(() => InputBatch().consumer(0), throwsRangeError);
    expect(() => InputBatch().consumer(0x400), throwsRangeError);
  });

  test('clamps scroll and replaces non-ASCII chars', () {
    final b = InputBatch()
      ..mouse(wheel: 500)
      ..char('é');
    final bytes = b.take();
    expect(bytes[6], 127);
    expect(bytes.sublist(8), [0x02, 0x00, 0x3F]);
  });
}
