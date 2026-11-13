import 'dart:convert';

/// A dongle this phone has paired with.
class KnownDongle {
  /// Most bytes the dongle will advertise (CB_NAME_MAX in firmware).
  static const maxNameBytes = 20;

  /// The phone's Bluetooth id for it (stable per phone on iOS).
  final String id;

  /// What the user calls it, e.g. "Work Mac".
  final String name;

  /// Its X25519 public key, base64. The pairing lives in the Keychain under it.
  final String publicKey;

  final DateTime? lastConnected;

  /// Its firmware version when last connected, e.g. "v0.3.0"; null if it didn't say.
  final String? firmware;

  const KnownDongle({
    required this.id,
    required this.name,
    required this.publicKey,
    this.lastConnected,
    this.firmware,
  });

  factory KnownDongle.fromJson(Map<String, Object?> j) => KnownDongle(
    id: j['id']! as String,
    name: j['name']! as String,
    publicKey: j['key']! as String,
    lastConnected: switch (j['seen']) {
      final int t => DateTime.fromMillisecondsSinceEpoch(t),
      _ => null,
    },
    firmware: j['fw'] as String?,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'key': publicKey,
    if (lastConnected case final t?) 'seen': t.millisecondsSinceEpoch,
    'fw': ?firmware,
  };

  static String encodeAll(List<KnownDongle> ds) => jsonEncode([for (final d in ds) d.toJson()]);

  static List<KnownDongle> decodeAll(String json) => [
    for (final j in jsonDecode(json) as List<Object?>)
      KnownDongle.fromJson(j! as Map<String, Object?>),
  ];

  KnownDongle copyWith({String? name, DateTime? lastConnected, String? firmware}) => KnownDongle(
    id: id,
    name: name ?? this.name,
    publicKey: publicKey,
    lastConnected: lastConnected ?? this.lastConnected,
    firmware: firmware ?? this.firmware,
  );

  /// Trims [name] and cuts it to what the dongle can advertise, without
  /// splitting a character. Returns null if nothing usable is left.
  static String? cleanName(String name) {
    var s = name.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ').trim();
    while (utf8.encode(s).length > maxNameBytes) {
      final runes = s.runes.toList()..removeLast();
      s = String.fromCharCodes(runes).trimRight();
    }
    return s.isEmpty ? null : s;
  }
}

/// A ClipBridge dongle seen while scanning.
class NearbyDongle {
  final String id;
  final String advertisedName;
  final int rssi;

  const NearbyDongle({required this.id, required this.advertisedName, required this.rssi});
}

/// Picks which scanned dongle to connect to.
///
/// - The chosen target, if it's in range.
/// - A target that isn't paired yet (the user picked it to pair) is the only choice.
/// - Otherwise the strongest paired dongle in range.
/// - With nothing paired yet, the strongest dongle in range (first run).
///
/// Returns null to keep scanning: never connects to a stranger once something is paired.
String? chooseDongle({
  required List<NearbyDongle> found,
  required String? target,
  required Set<String> known,
}) {
  if (found.isEmpty) return null;
  if (target != null && found.any((d) => d.id == target)) return target;
  if (target != null && !known.contains(target)) return null;
  final pool = known.isEmpty ? found : found.where((d) => known.contains(d.id)).toList();
  if (pool.isEmpty) return null;
  return (pool.toList()..sort((a, b) => b.rssi.compareTo(a.rssi))).first.id;
}
