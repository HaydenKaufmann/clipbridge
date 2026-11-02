import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Pairing and message crypto. Must match firmware/main/cb_crypto.c;
/// see docs/protocol.md and tools/test_vectors.json.
class ClipBridgeCrypto {
  static const keyLength = 32;
  static const nonceLength = 16;
  static const fingerprintLength = 8;
  static const pairingIdLength = 8;
  static const headerLength = 9;
  static const tagLength = 16;
  static const messageOverhead = headerLength + tagLength;

  static final _commitLabel = utf8.encode('ClipBridge commit v1');
  static final _codeLabel = utf8.encode('ClipBridge pair v1');
  static final _sessionSalt = utf8.encode('ClipBridge session v2');
  static final _pairingIdLabel = utf8.encode('ClipBridge pairing id v1');
  static const _messageVersion = 2;
  static const maxMimeLength = 63;
  static const _noncePrefixAppToDevice = [0, 0, 0, 1];
  static const _noncePrefixDeviceToApp = [0, 0, 0, 2];

  static final _x25519 = X25519();
  static final _sha256 = Sha256();
  static final _aesGcm = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: keyLength);

  static Uint8List randomBytes(int n) {
    final r = Random.secure();
    return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
  }

  /// X25519 key pair from a 32-byte private key (clamped internally).
  static Future<SimpleKeyPair> keyPairFromPrivate(List<int> privateKey) =>
      _x25519.newKeyPairFromSeed(privateKey);

  static Future<Uint8List> publicKeyOf(SimpleKeyPair keyPair) async =>
      Uint8List.fromList((await keyPair.extractPublicKey()).bytes);

  static Future<Uint8List> sharedSecret(SimpleKeyPair own, List<int> peerPublic) async {
    final secret = await _x25519.sharedSecretKey(
      keyPair: own,
      remotePublicKey: SimplePublicKey(peerPublic, type: KeyPairType.x25519),
    );
    return Uint8List.fromList(await secret.extractBytes());
  }

  static Future<Uint8List> _sha(List<List<int>> parts) async {
    final h = await _sha256.hash(parts.expand((p) => p).toList());
    return Uint8List.fromList(h.bytes);
  }

  static Future<Uint8List> commitment(List<int> devPub, List<int> appPub, List<int> nd) =>
      _sha([_commitLabel, devPub, appPub, nd]);

  /// Six-digit code both sides display, zero-padded.
  static Future<String> pairCode(
    List<int> devPub,
    List<int> appPub,
    List<int> nd,
    List<int> na,
  ) async {
    final h = await _sha([_codeLabel, devPub, appPub, nd, na]);
    final v = ByteData.sublistView(h, 0, 4).getUint32(0);
    return (v % 1000000).toString().padLeft(6, '0');
  }

  /// Per-pairing key: the pairing nonces make it fresh each time the same phone
  /// and dongle pair again, so restarting the message counter never reuses a
  /// GCM nonce.
  static Future<SecretKey> sessionKey(
    List<int> shared,
    List<int> devPub,
    List<int> appPub,
    List<int> nd,
    List<int> na,
  ) {
    // In package:cryptography, HKDF's `nonce` is the RFC 5869 salt.
    return _hkdf.deriveKey(
      secretKey: SecretKey(shared),
      nonce: _sessionSalt,
      info: [...devPub, ...appPub, ...nd, ...na],
    );
  }

  /// Public id of one pairing, which the dongle reports in Pairing Status.
  static Future<Uint8List> pairingId(List<int> nd, List<int> na) async =>
      (await _sha([_pairingIdLabel, nd, na])).sublist(0, pairingIdLength);

  static Future<Uint8List> fingerprint(List<int> publicKey) async =>
      (await _sha([publicKey])).sublist(0, fingerprintLength);

  /// Plaintext inside the encryption: `[mime length][mime][data]`.
  static Uint8List encodePayload(String mime, List<int> data) {
    final m = utf8.encode(mime);
    if (m.isEmpty || m.length > maxMimeLength) throw ArgumentError('bad content type $mime');
    return Uint8List.fromList([m.length, ...m, ...data]);
  }

  /// `[0x02][counter u64 BE] ‖ ciphertext ‖ tag`, header used as AAD.
  static Future<Uint8List> encrypt(SecretKey key, int counter, List<int> plaintext) async {
    final header = ByteData(headerLength)
      ..setUint8(0, _messageVersion)
      ..setUint64(1, counter);
    final headerBytes = header.buffer.asUint8List();
    final nonce = [..._noncePrefixAppToDevice, ...headerBytes.sublist(1)];
    final box = await _aesGcm.encrypt(plaintext, secretKey: key, nonce: nonce, aad: headerBytes);
    return Uint8List.fromList([...headerBytes, ...box.concatenation(nonce: false, mac: true)]);
  }

  /// Authenticates and decrypts a dongle → app message (nonce prefix 2).
  /// Throws [SecretBoxAuthenticationError] if it was tampered with.
  static Future<Uint8List> decryptFromDevice(SecretKey key, List<int> msg) async {
    if (msg.length < messageOverhead || msg[0] != _messageVersion) {
      throw const FormatException('not a ClipBridge message');
    }
    final header = msg.sublist(0, headerLength);
    final box = SecretBox(
      msg.sublist(headerLength, msg.length - tagLength),
      nonce: [..._noncePrefixDeviceToApp, ...header.sublist(1)],
      mac: Mac(msg.sublist(msg.length - tagLength)),
    );
    return Uint8List.fromList(await _aesGcm.decrypt(box, secretKey: key, aad: header));
  }

  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
