import 'dart:convert';
import 'dart:typed_data';

/// HID keyboard usage codes for keys that have no character.
class HidKey {
  static const enter = 0x28;
  static const escape = 0x29;
  static const backspace = 0x2A;
  static const tab = 0x2B;
  static const home = 0x4A;
  static const pageUp = 0x4B;
  static const delete = 0x4C;
  static const end = 0x4D;
  static const pageDown = 0x4E;
  static const right = 0x4F;
  static const left = 0x50;
  static const down = 0x51;
  static const up = 0x52;
}

/// HID modifier bits (left-hand keys). On a Mac, [gui] is Command and [alt] is Option.
class HidMod {
  static const ctrl = 0x01;
  static const shift = 0x02;
  static const alt = 0x04;
  static const gui = 0x08;
}

/// HID Consumer page (0x0C) usages for media keys, sent with [InputBatch.consumer].
class HidConsumer {
  static const playPause = 0xCD;
  static const next = 0xB5;
  static const previous = 0xB6;
  static const volumeUp = 0xE9;
  static const volumeDown = 0xEA;
  static const mute = 0xE2;

  /// The largest usage the dongle's report descriptor allows.
  static const max = 0x03FF;
}

class MouseButton {
  static const left = 0x01;
  static const right = 0x02;
  static const middle = 0x04;
}

/// Builds a remote-control payload (content type [mime]): a list of ops the
/// dongle replays as USB keyboard/mouse input. Must match firmware cb_protocol.h.
class InputBatch {
  static const mime = 'x-cb/input';

  static const _opKey = 0x01;
  static const _opChar = 0x02;
  static const _opMouse = 0x03;
  static const _opText = 0x04;
  static const _opConsumer = 0x05;

  final _bytes = BytesBuilder();

  bool get isEmpty => _bytes.isEmpty;

  /// Taps a key from [HidKey].
  void key(int keycode, {int mods = 0}) => _bytes.add([_opKey, mods & 0xff, keycode & 0xff]);

  /// Taps the key for an ASCII character with extra modifiers, e.g. Cmd + 'c'.
  void char(String c, {int mods = 0}) {
    final code = c.codeUnitAt(0);
    _bytes.add([_opChar, mods & 0xff, code < 128 ? code : 0x3F]);
  }

  /// Relative move with the current button state, plus scroll steps.
  void mouse({int buttons = 0, int dx = 0, int dy = 0, int wheel = 0, int pan = 0}) {
    final b = ByteData(8)
      ..setUint8(0, _opMouse)
      ..setUint8(1, buttons)
      ..setInt16(2, dx.clamp(-32768, 32767))
      ..setInt16(4, dy.clamp(-32768, 32767))
      ..setInt8(6, wheel.clamp(-127, 127))
      ..setInt8(7, pan.clamp(-127, 127));
    _bytes.add(b.buffer.asUint8List());
  }

  /// Types a string (US layout; non-ASCII becomes '?').
  void text(String s) {
    final utf = utf8.encode(s);
    for (var off = 0; off < utf.length; off += 0xffff) {
      final part = utf.sublist(off, (off + 0xffff).clamp(0, utf.length));
      _bytes.add([_opText, part.length >> 8, part.length & 0xff, ...part]);
    }
  }

  /// Taps a media key from [HidConsumer]. Only dongles on protocol 5 or later
  /// understand it (`DongleVersion.canSendMediaKeys`); older ones reject the batch.
  void consumer(int usage) {
    if (usage < 1 || usage > HidConsumer.max) {
      throw RangeError.range(usage, 1, HidConsumer.max, 'usage');
    }
    _bytes.add([_opConsumer, usage >> 8, usage & 0xff]);
  }

  Uint8List take() => _bytes.takeBytes();
}
