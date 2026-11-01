import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../crypto/clipbridge_crypto.dart';
import 'clipbridge_uuids.dart';

/// Decoded value of the Device Status characteristic (0x0003).
class DeviceStatus {
  final int version;
  final bool usbConnected;
  final int mode; // 0 = HID, 1 = CDC
  final int error;

  DeviceStatus(this.version, this.usbConnected, this.mode, this.error);

  factory DeviceStatus.fromBytes(List<int> b) {
    if (b.length < 4) throw FormatException('status too short: $b');
    return DeviceStatus(b[0], b[1] == 1, b[2], b[3]);
  }

  String get modeName => mode == 0 ? 'HID' : 'CDC';

  /// The desktop agent is running: text goes to the computer's clipboard
  /// instead of being typed.
  bool get clipboardMode => mode == 1;

  static const _errorNames = {
    0: 'OK',
    1: 'no USB host',
    2: 'typing queue full',
    3: 'not paired',
    4: 'decryption failed',
    5: 'replayed message',
  };

  String get errorName => _errorNames[error] ?? 'error $error';

  @override
  String toString() =>
      'USB ${usbConnected ? 'connected' : 'disconnected'} · '
      '${clipboardMode ? 'clipboard mode (agent running)' : 'typing mode'} · $errorName';
}

enum PairState { unpaired, windowOpen, exchanging, awaitingConfirm, paired }

/// Decoded value of the Pairing Status characteristic (0x0012).
class PairingStatus {
  final PairState state;
  final Uint8List fingerprint; // of the paired app's public key, zeros if unpaired

  PairingStatus(this.state, this.fingerprint);

  factory PairingStatus.fromBytes(List<int> b) {
    if (b.length < 1 + ClipBridgeCrypto.fingerprintLength) {
      throw FormatException('pairing status too short: $b');
    }
    final state = b[0] < PairState.values.length ? PairState.values[b[0]] : PairState.unpaired;
    return PairingStatus(state, Uint8List.fromList(b.sublist(1, 9)));
  }

  bool isPairedWith(List<int> appFingerprint) =>
      state != PairState.unpaired &&
      ClipBridgeCrypto.constantTimeEquals(fingerprint, appFingerprint);
}

/// A write the dongle rejected, with its ATT application error code.
class ClipBridgeWriteException implements Exception {
  final int? code;
  final String message;
  ClipBridgeWriteException(this.code, this.message);

  static const notPaired = 0x80;
  static const authFailed = 0x81;
  static const replay = 0x82;
  static const badFormat = 0x83;
  static const usbNotConnected = 0x84;
  static const queueFull = 0x85;
  static const pairingNotOpen = 0x86;
  static const pairingSequence = 0x87;

  static const _messages = {
    notPaired: 'The dongle isn\'t paired with this phone.',
    authFailed: 'The dongle couldn\'t decrypt the message. Try pairing again.',
    replay: 'The dongle rejected an old message counter.',
    badFormat: 'The dongle rejected a malformed message.',
    usbNotConnected: 'The dongle isn\'t plugged into a computer.',
    queueFull: 'The dongle is still typing. Try again in a moment.',
    pairingNotOpen: 'Hold the dongle\'s BOOT button for 2 seconds until the light blinks, then try again.',
    pairingSequence: 'Pairing got out of step. Start again.',
  };

  factory ClipBridgeWriteException.from(Object e) {
    final code = e is FlutterBluePlusException ? e.code : null;
    return ClipBridgeWriteException(code, _messages[code] ?? '$e');
  }

  @override
  String toString() => message;
}

/// Wraps a connected ClipBridge dongle and its characteristics.
class ClipBridgeDevice {
  /// Firmware rejects single writes larger than this (CB_MAX_WRITE).
  static const maxWrite = 512;
  static const maxPlaintext = maxWrite - ClipBridgeCrypto.messageOverhead;

  final BluetoothDevice device;
  late final BluetoothCharacteristic _clipboard;
  late final BluetoothCharacteristic _control;
  late final BluetoothCharacteristic _status;
  late final BluetoothCharacteristic _keyExchange;
  late final BluetoothCharacteristic _sessionNonce;
  late final BluetoothCharacteristic _pairingStatus;

  SecretKey? _sessionKey;
  int _nextCounter = 1;

  ClipBridgeDevice._(this.device);

  /// Connects, discovers services and subscribes to notifications.
  static Future<ClipBridgeDevice> connect(BluetoothDevice device) async {
    // Personal/hobby project: see the FlutterBluePlus LICENSE before any commercial use.
    await device.connect(license: License.nonprofit, timeout: const Duration(seconds: 15));

    final cb = ClipBridgeDevice._(device);
    final services = await device.discoverServices();
    BluetoothService svc(Guid id) => services.firstWhere(
          (s) => s.uuid == id,
          orElse: () => throw StateError('service $id not found — is the firmware up to date?'),
        );
    BluetoothCharacteristic chr(BluetoothService s, Guid id) => s.characteristics.firstWhere(
          (c) => c.uuid == id,
          orElse: () => throw StateError('characteristic $id not found'),
        );

    final clip = svc(ClipBridgeUuids.service);
    cb._clipboard = chr(clip, ClipBridgeUuids.clipboardWrite);
    cb._control = chr(clip, ClipBridgeUuids.transferControl);
    cb._status = chr(clip, ClipBridgeUuids.deviceStatus);

    final crypto = svc(ClipBridgeUuids.cryptoService);
    cb._keyExchange = chr(crypto, ClipBridgeUuids.keyExchange);
    cb._sessionNonce = chr(crypto, ClipBridgeUuids.sessionNonce);
    cb._pairingStatus = chr(crypto, ClipBridgeUuids.pairingStatus);

    await cb._control.setNotifyValue(true);
    await cb._status.setNotifyValue(true);
    await cb._pairingStatus.setNotifyValue(true);
    return cb;
  }

  int get mtu => device.mtuNow;

  Stream<BluetoothConnectionState> get connectionState => device.connectionState;

  /// Raw notifications from Transfer Control (firmware acks are [0xAC, opcode]).
  Stream<List<int>> get controlNotifications => _control.onValueReceived;

  Stream<DeviceStatus> get statusUpdates =>
      _status.onValueReceived.map(DeviceStatus.fromBytes);

  Future<DeviceStatus> readStatus() async =>
      DeviceStatus.fromBytes(await _status.read());

  Stream<PairingStatus> get pairingUpdates =>
      _pairingStatus.onValueReceived.map(PairingStatus.fromBytes);

  Future<PairingStatus> readPairingStatus() async =>
      PairingStatus.fromBytes(await _pairingStatus.read());

  /// The dongle's long-term public key, from any Key Exchange read.
  Future<Uint8List> readDevicePublicKey() async {
    final v = await readKeyExchange();
    if (v.length < 1 + ClipBridgeCrypto.keyLength || v[0] > 1) {
      throw const FormatException('unexpected Key Exchange value');
    }
    return Uint8List.fromList(v.sublist(1, 1 + ClipBridgeCrypto.keyLength));
  }

  Future<Uint8List> readKeyExchange() async =>
      Uint8List.fromList(await _keyExchange.read());

  Future<void> writeKeyExchange(List<int> value) async {
    try {
      await _keyExchange.write(value);
    } catch (e) {
      throw ClipBridgeWriteException.from(e);
    }
  }

  Future<int> readCounter() async {
    final v = await _sessionNonce.read();
    return ByteData.sublistView(Uint8List.fromList(v)).getUint64(0);
  }

  bool get hasSession => _sessionKey != null;

  /// Enables [sendText]. Continues from the dongle's last accepted counter.
  Future<void> startSession(SecretKey key) async {
    _nextCounter = await readCounter() + 1;
    _sessionKey = key;
  }

  void endSession() => _sessionKey = null;

  /// Encrypts and sends plain UTF-8 text.
  Future<void> sendText(String text) async {
    final key = _sessionKey;
    if (key == null) throw StateError('not paired');
    final bytes = utf8.encode(text);
    if (bytes.length > maxPlaintext) {
      throw ArgumentError('${bytes.length} bytes exceeds the $maxPlaintext-byte limit');
    }
    try {
      await _writeEncrypted(key, bytes);
    } on ClipBridgeWriteException catch (e) {
      // Another phone or an earlier session may have moved the counter on; resync once.
      if (e.code != ClipBridgeWriteException.replay) rethrow;
      _nextCounter = await readCounter() + 1;
      await _writeEncrypted(key, bytes);
    }
  }

  Future<void> _writeEncrypted(SecretKey key, List<int> bytes) async {
    final msg = await ClipBridgeCrypto.encrypt(key, _nextCounter++, bytes);
    try {
      await _clipboard.write(msg, allowLongWrite: msg.length > mtu - 3);
    } catch (e) {
      throw ClipBridgeWriteException.from(e);
    }
  }

  Future<void> sendControl(List<int> bytes) => _control.write(bytes);

  Future<void> disconnect() => device.disconnect();
}
