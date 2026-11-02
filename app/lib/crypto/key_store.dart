import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../ble/known_dongle.dart';
import 'clipbridge_crypto.dart';

/// The app's X25519 key pair and the dongles it has paired with, kept in the
/// iOS Keychain / Android Keystore.
class KeyStore {
  static const _storage = FlutterSecureStorage();
  static const _appPrivateKey = 'app_private_key';
  static const _pairedPrefix = 'paired_device:';
  static const _lastDeviceId = 'last_device_id';
  static const _knownDongles = 'known_dongles';
  static const _databaseKey = 'database_key';

  /// Kept out of backups and off other devices, so a copy of the database
  /// is unreadable anywhere but this phone.
  static const _thisDeviceOnly = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  );

  SimpleKeyPair? _keyPair;

  Future<SimpleKeyPair> appKeyPair() async {
    if (_keyPair != null) return _keyPair!;
    var stored = await _storage.read(key: _appPrivateKey);
    if (stored == null) {
      stored = base64Encode(ClipBridgeCrypto.randomBytes(ClipBridgeCrypto.keyLength));
      await _storage.write(key: _appPrivateKey, value: stored);
    }
    return _keyPair = await ClipBridgeCrypto.keyPairFromPrivate(base64Decode(stored));
  }

  Future<Uint8List> appPublicKey() async => ClipBridgeCrypto.publicKeyOf(await appKeyPair());

  Future<String> _slot(List<int> devicePublicKey) async {
    final fp = await ClipBridgeCrypto.fingerprint(devicePublicKey);
    return _pairedPrefix + fp.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<bool> isPaired(List<int> devicePublicKey) async {
    final stored = await _storage.read(key: await _slot(devicePublicKey));
    return stored != null &&
        ClipBridgeCrypto.constantTimeEquals(base64Decode(stored), devicePublicKey);
  }

  Future<void> savePairing(List<int> devicePublicKey) async {
    await _storage.write(key: await _slot(devicePublicKey), value: base64Encode(devicePublicKey));
  }

  Future<void> forget(List<int> devicePublicKey) async {
    await _storage.delete(key: await _slot(devicePublicKey));
  }

  /// BLE id of the dongle to connect to: the one chosen last.
  Future<String?> lastDeviceId() => _storage.read(key: _lastDeviceId);

  Future<void> setLastDeviceId(String? id) => id == null
      ? _storage.delete(key: _lastDeviceId)
      : _storage.write(key: _lastDeviceId, value: id);

  /// The dongles this phone has paired with, with the names the user gave them.
  Future<List<KnownDongle>> knownDongles() async {
    final stored = await _storage.read(key: _knownDongles);
    return stored == null ? [] : KnownDongle.decodeAll(stored);
  }

  Future<void> saveKnownDongles(List<KnownDongle> ds) =>
      _storage.write(key: _knownDongles, value: KnownDongle.encodeAll(ds));

  /// The key the local database is encrypted with, or null if none was made yet.
  Future<Uint8List?> databaseKey() async {
    final stored = await _storage.read(key: _databaseKey, iOptions: _thisDeviceOnly);
    return stored == null ? null : base64Decode(stored);
  }

  Future<Uint8List> createDatabaseKey() async {
    final key = ClipBridgeCrypto.randomBytes(ClipBridgeCrypto.keyLength);
    await _storage.write(key: _databaseKey, value: base64Encode(key), iOptions: _thisDeviceOnly);
    return key;
  }

  /// Session key for a paired dongle.
  Future<SecretKey> sessionKeyFor(List<int> devicePublicKey) async {
    final kp = await appKeyPair();
    final shared = await ClipBridgeCrypto.sharedSecret(kp, devicePublicKey);
    return ClipBridgeCrypto.sessionKey(shared, devicePublicKey, await appPublicKey());
  }
}
