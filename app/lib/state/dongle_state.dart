import '../ble/clipbridge_device.dart';
import '../ble/dongle_version.dart';
import '../ble/known_dongle.dart';

enum DongleConnection { bluetoothOff, searching, connecting, connected }

class DongleState {
  final DongleConnection connection;
  final ClipBridgeDevice? device;
  final DeviceStatus? status;
  final PairingStatus? pairing;

  /// The connected dongle's protocol and firmware; null until read.
  final DongleVersion? version;
  final bool checkingPairing;
  final bool paired; // session key active: sends are encrypted to this dongle
  final double? progress; // 0..1 while a send is in flight
  final List<String> log;
  final List<KnownDongle> known; // paired dongles, with the user's names
  final String? targetId; // the dongle to connect to; null = any paired one

  const DongleState({
    this.connection = DongleConnection.searching,
    this.device,
    this.status,
    this.pairing,
    this.version,
    this.checkingPairing = false,
    this.paired = false,
    this.progress,
    this.log = const [],
    this.known = const [],
    this.targetId,
  });

  bool get canSend => connection == DongleConnection.connected && paired;

  /// The connected dongle's firmware can be updated from the app (protocol 3 or later).
  bool get canUpdateFirmware => version?.canUpdateOverBle ?? false;

  /// The connected dongle can press media keys (protocol 4 or later).
  bool get canSendMediaKeys => version?.canSendMediaKeys ?? false;

  /// The connected dongle and this app can't work together: one of them needs updating.
  VersionCheck? get mismatch => switch (version?.check) {
    VersionCheck.ok || null => null,
    final c => c,
  };

  /// The connected dongle, if it's one this phone has paired with.
  KnownDongle? get current {
    final id = device?.device.remoteId.str;
    return id == null ? null : known.where((d) => d.id == id).firstOrNull;
  }

  /// The connected dongle's name: the user's, else what it advertises.
  String get name {
    if (current case final d?) return d.name;
    final n = device?.device.platformName ?? '';
    return n.isEmpty ? 'ClipBridge' : n;
  }

  /// What the app is looking for while not connected.
  String get targetName {
    final t = known.where((d) => d.id == targetId).firstOrNull;
    return t?.name ?? (known.length == 1 ? known.single.name : 'your dongle');
  }

  DongleState copyWith({
    DongleConnection? connection,
    ClipBridgeDevice? device,
    bool clearDevice = false,
    DeviceStatus? status,
    PairingStatus? pairing,
    DongleVersion? version,
    bool? checkingPairing,
    bool? paired,
    double? progress,
    bool clearProgress = false,
    List<String>? log,
    List<KnownDongle>? known,
    String? targetId,
    bool clearTarget = false,
  }) => DongleState(
    connection: connection ?? this.connection,
    device: clearDevice ? null : (device ?? this.device),
    status: clearDevice ? null : (status ?? this.status),
    pairing: clearDevice ? null : (pairing ?? this.pairing),
    version: clearDevice ? null : (version ?? this.version),
    checkingPairing: checkingPairing ?? this.checkingPairing,
    paired: clearDevice ? false : (paired ?? this.paired),
    progress: clearProgress ? null : (progress ?? this.progress),
    log: log ?? this.log,
    known: known ?? this.known,
    targetId: clearTarget ? null : (targetId ?? this.targetId),
  );
}

/// The desktop agent's answer to a ping.
class AgentPing {
  /// e.g. `clipbridge-agent/0.2.0 macos/aarch64`.
  final String identity;
  final Duration roundTrip;

  const AgentPing(this.identity, this.roundTrip);

  factory AgentPing.parse(String identity, Duration roundTrip) =>
      AgentPing(identity.trim(), roundTrip);

  /// The agent's version, e.g. `0.2.0`.
  String? get version => RegExp(r'^[\w.-]+/(\S+)').firstMatch(identity)?.group(1);

  /// The computer's OS as the agent reports it: macos, windows or linux.
  String? get os => RegExp(r'\s(\w+)/').firstMatch(identity)?.group(1);
}
