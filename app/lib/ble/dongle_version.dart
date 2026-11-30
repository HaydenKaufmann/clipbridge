import 'dart:convert';

/// What a version mismatch asks the user to do.
enum VersionCheck { ok, updateDongle, updateApp }

/// Decoded value of the Version characteristic (0x0005); see docs/protocol.md#versions.
class DongleVersion {
  /// The protocol this app speaks. Must match CB_PROTOCOL_VERSION in firmware.
  ///   1  session key from the two public keys only
  ///   2  per-pairing session keys ("ClipBridge session v2")
  ///   3  firmware updates over BLE (x-cb/ota)
  ///   4  easier pairing: window opens by itself when unpaired, host byte on the nonce
  ///   5  media keys (consumer-control input op 0x05)
  static const appProtocol = 5;

  /// The first dongle protocol that opens pairing by itself when unpaired and
  /// takes the computer type, so it can show the code in the computer's search.
  static const easyPairingProtocol = 4;

  /// The first dongle protocol that takes firmware updates over Bluetooth.
  static const otaProtocol = 3;

  /// The first dongle protocol that takes media keys ([InputBatch.consumer]).
  static const mediaKeysProtocol = 5;

  /// The oldest dongle protocol this app can talk to.
  static const minDongleProtocol = 2;

  /// What the dongle speaks.
  final int protocol;

  /// The oldest app protocol the dongle still understands.
  final int minAppProtocol;

  /// e.g. "v0.3.0-2-gabc1234"; null on firmware from before the Version characteristic.
  final String? firmware;

  const DongleVersion({required this.protocol, required this.minAppProtocol, this.firmware});

  /// Firmware without the Version characteristic: everything before protocol 2.
  static const legacy = DongleVersion(protocol: 1, minAppProtocol: 1);

  factory DongleVersion.fromBytes(List<int> b) {
    if (b.length < 3 || b.length < 3 + b[2]) {
      throw FormatException('version too short: $b');
    }
    final fw = utf8.decode(b.sublist(3, 3 + b[2]), allowMalformed: true);
    // Later fields may follow; they're ignored until this app knows them.
    return DongleVersion(protocol: b[0], minAppProtocol: b[1], firmware: fw.isEmpty ? null : fw);
  }

  VersionCheck get check {
    if (protocol < minDongleProtocol) return VersionCheck.updateDongle;
    if (appProtocol < minAppProtocol) return VersionCheck.updateApp;
    return VersionCheck.ok;
  }

  /// The dongle can install firmware from the app; older ones need one USB flash first.
  bool get canUpdateOverBle => protocol >= otaProtocol;

  /// The dongle can press media keys (play/pause, volume, track skip).
  bool get canSendMediaKeys => protocol >= mediaKeysProtocol;

  /// For display: the firmware version, or what's known without one.
  String get firmwareLabel => firmware ?? (protocol < 2 ? 'older than v2' : 'unknown');

  @override
  bool operator ==(Object other) =>
      other is DongleVersion &&
      other.protocol == protocol &&
      other.minAppProtocol == minAppProtocol &&
      other.firmware == firmware;

  @override
  int get hashCode => Object.hash(protocol, minAppProtocol, firmware);

  @override
  String toString() => 'protocol $protocol (app ≥ $minAppProtocol), firmware $firmwareLabel';
}
