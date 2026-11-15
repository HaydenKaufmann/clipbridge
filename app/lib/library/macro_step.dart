import 'dart:convert';

import '../remote/input_ops.dart';

/// One step of a library item. A text item is a single [TextStep], a shortcut a
/// single [KeyStep]; a macro is any sequence of steps.
sealed class MacroStep {
  const MacroStep();

  Map<String, Object> toJson();

  static MacroStep fromJson(Map<String, Object?> j) => switch (j['t']) {
    'text' => TextStep(j['v'] as String),
    'key' => KeyStep(j['k'] as String, mods: j['m'] as int? ?? 0),
    'wait' => WaitStep(Duration(milliseconds: j['ms'] as int)),
    'media' => MediaKeyStep(j['k'] as String),
    final t => throw FormatException('unknown step type $t'),
  };

  static String encodeAll(List<MacroStep> steps) => jsonEncode([for (final s in steps) s.toJson()]);

  static List<MacroStep> decodeAll(String json) => [
    for (final j in jsonDecode(json) as List<Object?>) fromJson(j! as Map<String, Object?>),
  ];

  /// Short human-readable form, e.g. `⌘⇧4`, `"Terminal"`, `wait 0.5 s`.
  String get label;
}

/// Types (or, for a text item in clipboard mode, pastes) a string.
class TextStep extends MacroStep {
  final String text;

  const TextStep(this.text);

  @override
  Map<String, Object> toJson() => {'t': 'text', 'v': text};

  @override
  String get label {
    final oneLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return '"${oneLine.length > 24 ? '${oneLine.substring(0, 23)}…' : oneLine}"';
  }

  @override
  bool operator ==(Object other) => other is TextStep && other.text == text;

  @override
  int get hashCode => text.hashCode;
}

/// Taps a key with modifiers held. [key] is a single printable ASCII character
/// or one of the names in [Keys.special].
class KeyStep extends MacroStep {
  final String key;
  final int mods;

  const KeyStep(this.key, {this.mods = 0});

  @override
  Map<String, Object> toJson() => {'t': 'key', 'k': key, 'm': mods};

  @override
  String get label => '${Keys.modLabel(mods)}${Keys.label(key)}';

  /// Adds this tap to [batch].
  void addTo(InputBatch batch) {
    final code = Keys.special[key];
    if (code != null) {
      batch.key(code, mods: mods);
    } else {
      batch.char(key, mods: mods);
    }
  }

  @override
  bool operator ==(Object other) => other is KeyStep && other.key == key && other.mods == mods;

  @override
  int get hashCode => Object.hash(key, mods);
}

/// Pauses between steps, e.g. while an app opens.
class WaitStep extends MacroStep {
  static const max = Duration(seconds: 5);

  final Duration duration;

  const WaitStep(this.duration);

  @override
  Map<String, Object> toJson() => {'t': 'wait', 'ms': duration.inMilliseconds};

  @override
  String get label {
    final s = duration.inMilliseconds / 1000;
    return 'wait ${s == s.roundToDouble() ? s.round() : s} s';
  }

  @override
  bool operator ==(Object other) => other is WaitStep && other.duration == duration;

  @override
  int get hashCode => duration.hashCode;
}

/// Taps a media key: one of the names in [MediaKeys.usages]. Needs a dongle on
/// protocol 4 or later (`DongleVersion.canSendMediaKeys`).
class MediaKeyStep extends MacroStep {
  final String key;

  const MediaKeyStep(this.key);

  @override
  Map<String, Object> toJson() => {'t': 'media', 'k': key};

  @override
  String get label => MediaKeys.label(key);

  /// Adds this tap to [batch].
  void addTo(InputBatch batch) {
    final usage = MediaKeys.usages[key];
    if (usage == null) throw StateError('unknown media key $key');
    batch.consumer(usage);
  }

  @override
  bool operator ==(Object other) => other is MediaKeyStep && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// Media key names, labels and HID Consumer usages.
class MediaKeys {
  static const usages = {
    'play-pause': HidConsumer.playPause,
    'next': HidConsumer.next,
    'previous': HidConsumer.previous,
    'volume-up': HidConsumer.volumeUp,
    'volume-down': HidConsumer.volumeDown,
    'mute': HidConsumer.mute,
  };

  static const _labels = {
    'play-pause': '⏯',
    'next': '⏭',
    'previous': '⏮',
    'volume-up': 'vol +',
    'volume-down': 'vol −',
    'mute': 'mute',
  };

  static String label(String key) => _labels[key] ?? key;

  static bool isValid(String key) => usages.containsKey(key);
}

/// Key names, labels and HID codes for keys without a character.
class Keys {
  static final special = {
    'return': HidKey.enter,
    'esc': HidKey.escape,
    'delete': HidKey.backspace,
    'tab': HidKey.tab,
    'space': 0x2C,
    'fwd-delete': HidKey.delete,
    'left': HidKey.left,
    'right': HidKey.right,
    'up': HidKey.up,
    'down': HidKey.down,
    'home': HidKey.home,
    'end': HidKey.end,
    'page-up': HidKey.pageUp,
    'page-down': HidKey.pageDown,
    for (var i = 1; i <= 12; i++) 'f$i': 0x3A + i - 1,
  };

  static const _labels = {
    'return': '↵',
    'esc': 'esc',
    'delete': '⌫',
    'tab': '⇥',
    'space': 'space',
    'fwd-delete': '⌦',
    'left': '←',
    'right': '→',
    'up': '↑',
    'down': '↓',
    'home': 'home',
    'end': 'end',
    'page-up': 'pg up',
    'page-down': 'pg dn',
  };

  static String label(String key) => _labels[key] ?? key.toUpperCase();

  /// Modifiers in the order macOS menus show them.
  static const modOrder = [
    (HidMod.ctrl, '⌃', 'Control'),
    (HidMod.alt, '⌥', 'Option'),
    (HidMod.shift, '⇧', 'Shift'),
    (HidMod.gui, '⌘', 'Command'),
  ];

  static String modLabel(int mods) => [
    for (final (bit, sym, _) in modOrder)
      if (mods & bit != 0) sym,
  ].join();

  /// Whether [key] is something a [KeyStep] can send.
  static bool isValid(String key) =>
      special.containsKey(key) ||
      (key.length == 1 && key.codeUnitAt(0) >= 0x21 && key.codeUnitAt(0) < 0x7F);
}
