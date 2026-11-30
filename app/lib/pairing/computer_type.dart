import 'package:shared_preferences/shared_preferences.dart';

/// The kind of computer the dongle is plugged into, so it can show the pairing
/// code where it will be seen: Spotlight on a Mac, Start search on Windows.
/// Values match CB_HOST_* in firmware/main/cb_protocol.h.
enum ComputerType {
  mac(1, 'Mac'),
  windows(2, 'Windows'),
  linux(3, 'Linux'),
  other(0, 'Something else');

  /// The byte the dongle gets on the nonce write.
  final int hostByte;
  final String label;

  const ComputerType(this.hostByte, this.label);

  static const prefsKey = 'pairing.computer';

  /// From the agent's OS name (macos, windows, linux).
  static ComputerType? fromOs(String? os) => switch (os) {
    'macos' => mac,
    'windows' => windows,
    'linux' => linux,
    _ => null,
  };

  /// Where the code shows up, for the pairing screen.
  String get whereCodeShows => switch (this) {
    mac => 'Spotlight opens on your Mac with a code in it.',
    windows => 'Start search opens on your computer with a code in it.',
    linux => 'Your computer\'s search opens with a code in it.',
    other => 'The dongle types a code wherever your cursor is on the computer.',
  };

  /// The search box stays open after pairing; tells the user how to close it.
  String? get closeHint => switch (this) {
    mac || windows || linux => 'Press Esc on your computer to close the search.',
    other => null,
  };

  static Future<ComputerType?> load() async {
    try {
      final name = (await SharedPreferences.getInstance()).getString(prefsKey);
      return ComputerType.values.where((t) => t.name == name).firstOrNull;
    } on Object {
      return null;
    }
  }

  Future<void> save() async {
    try {
      await (await SharedPreferences.getInstance()).setString(prefsKey, name);
    } on Object {
      // Only a convenience: the screen asks again next time.
    }
  }
}
