import 'dart:async';
import 'dart:typed_data';

import '../ble/clipbridge_device.dart';
import '../crypto/clipbridge_crypto.dart';
import '../crypto/key_store.dart';

class PairingException implements Exception {
  final String message;
  PairingException(this.message);
  @override
  String toString() => message;
}

/// App side of the commit-then-reveal pairing in docs/protocol.md.
class PairingSession {
  static const _kxAppKey = 0x01;
  static const _kxNonce = 0x02;

  final ClipBridgeDevice device;
  final KeyStore keyStore;

  late Uint8List devicePublicKey;
  late Uint8List _appFingerprint;
  late Uint8List _nd, _na;

  PairingSession(this.device, this.keyStore);

  /// Runs the key and nonce exchange and returns the 6-digit code to show.
  /// The dongle's pairing window must already be open. [host] (CB_HOST_*, from
  /// [ComputerType]) tells protocol-4 dongles where to show the code; leave it
  /// null for older ones, which refuse the extra byte.
  Future<String> exchange({int? host}) async {
    final appPub = await keyStore.appPublicKey();
    _appFingerprint = await ClipBridgeCrypto.fingerprint(appPub);

    await device.writeKeyExchange([_kxAppKey, ...appPub]);
    final r1 = await device.readKeyExchange();
    if (r1.length != 1 + 32 + 32 || r1[0] != _kxAppKey) {
      throw PairingException('Unexpected reply from the dongle. Start pairing again.');
    }
    devicePublicKey = r1.sublist(1, 33);
    final commitment = r1.sublist(33, 65);

    // Na goes out only after the dongle has committed to Nd.
    final na = ClipBridgeCrypto.randomBytes(ClipBridgeCrypto.nonceLength);
    await device.writeKeyExchange([_kxNonce, ...na, ?host]);
    final r2 = await device.readKeyExchange();
    if (r2.length != 1 + 16 || r2[0] != _kxNonce) {
      throw PairingException('Unexpected reply from the dongle. Start pairing again.');
    }
    final nd = r2.sublist(1);

    final expected = await ClipBridgeCrypto.commitment(devicePublicKey, appPub, nd);
    if (!ClipBridgeCrypto.constantTimeEquals(expected, commitment)) {
      throw PairingException(
        'The dongle\'s reply didn\'t match its commitment. Someone may be interfering — '
        'don\'t pair, and try again somewhere else.',
      );
    }
    _nd = nd;
    _na = na;
    return ClipBridgeCrypto.pairCode(devicePublicKey, appPub, nd, na);
  }

  /// Call after the user confirms the codes match. Waits for the BOOT press on
  /// the dongle, then saves the pairing and returns it.
  ///
  /// Matches on the pairing id, not just this app's fingerprint: when this
  /// phone was already paired, the dongle reports the old pairing until BOOT is
  /// pressed (and again if the confirmation times out).
  Future<StoredPairing> confirm({Duration timeout = const Duration(seconds: 60)}) async {
    final id = await ClipBridgeCrypto.pairingId(_nd, _na);
    bool done(PairingStatus s) => s.state == PairState.paired && s.isPairing(_appFingerprint, id);
    final pairedHere = device.pairingUpdates.where(done).first;
    final now = await device.readPairingStatus();
    if (done(now)) {
      pairedHere.ignore();
    } else {
      try {
        await pairedHere.timeout(timeout);
      } on TimeoutException {
        throw PairingException(
          'The dongle wasn\'t confirmed in time. Press BOOT once while its light is solid.',
        );
      }
    }
    await keyStore.savePairing(devicePublicKey, _nd, _na);
    return StoredPairing(devicePublicKey, _nd, _na);
  }
}
