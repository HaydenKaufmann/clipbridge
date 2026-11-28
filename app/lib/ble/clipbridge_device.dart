import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../crypto/clipbridge_crypto.dart';
import '../firmware/firmware_updater.dart';
import 'clipboard_reply.dart';
import 'clipbridge_uuids.dart';
import 'dongle_version.dart';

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
    6: 'needs agent',
    7: 'too long to type',
    8: 'transfer failed',
    9: 'firmware update failed',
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
  static const _fp = ClipBridgeCrypto.fingerprintLength, _id = ClipBridgeCrypto.pairingIdLength;

  final PairState state;
  final Uint8List fingerprint; // of the paired app's public key, zeros if unpaired
  final Uint8List pairingId; // of the current pairing; zeros if unpaired or older firmware

  PairingStatus(this.state, this.fingerprint, this.pairingId);

  factory PairingStatus.fromBytes(List<int> b) {
    if (b.length < 1 + _fp) {
      throw FormatException('pairing status too short: $b');
    }
    final state = b[0] < PairState.values.length ? PairState.values[b[0]] : PairState.unpaired;
    final id = b.length >= 1 + _fp + _id ? b.sublist(1 + _fp, 1 + _fp + _id) : List.filled(_id, 0);
    return PairingStatus(state, Uint8List.fromList(b.sublist(1, 1 + _fp)), Uint8List.fromList(id));
  }

  bool isPairedWith(List<int> appFingerprint) =>
      state != PairState.unpaired &&
      ClipBridgeCrypto.constantTimeEquals(fingerprint, appFingerprint);

  /// The dongle's current pairing is this one: this app's key and these nonces.
  /// Re-pairing the same phone changes the id, so this tells the pairings apart.
  bool isPairing(List<int> appFingerprint, List<int> id) =>
      isPairedWith(appFingerprint) && ClipBridgeCrypto.constantTimeEquals(pairingId, id);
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
  static const needsAgent = 0x88;
  static const tooLongToType = 0x89;
  static const tooLarge = 0x8A;
  static const transferFailed = 0x8B;
  static const clipboardEmpty = 0x8C;
  static const badSignature = 0x8D;
  static const downgrade = 0x8E;
  static const updateSequence = 0x8F;
  static const flashFailed = 0x90;

  static const _messages = {
    notPaired: 'The dongle isn\'t paired with this phone.',
    authFailed: 'The dongle couldn\'t decrypt the message. Try pairing again.',
    replay: 'The dongle rejected an old message counter.',
    badFormat: 'The dongle rejected a malformed message.',
    usbNotConnected: 'The dongle isn\'t plugged into a computer.',
    queueFull: 'The dongle is still typing. Try again in a moment.',
    pairingNotOpen:
        'Hold the dongle\'s BOOT button for 2 seconds until the light blinks, then try again.',
    pairingSequence: 'Pairing got out of step. Start again.',
    needsAgent: 'Images need the ClipBridge agent running on your computer.',
    tooLongToType:
        'That\'s too long to type. Run the ClipBridge agent on your computer to send it.',
    tooLarge: 'That\'s too large for the dongle (4 MB max).',
    transferFailed: 'The transfer was interrupted. Try again.',
    clipboardEmpty: 'Your computer\'s clipboard is empty, or holds something other than text.',
    badSignature:
        'The dongle refused the firmware: it isn\'t signed with the ClipBridge release key, '
        'or it was damaged on the way.',
    downgrade:
        'The dongle refused the firmware: it\'s older than a security fix already installed.',
    updateSequence: 'The firmware update got out of step. Start it again.',
    flashFailed: 'The dongle couldn\'t write the firmware to its flash. Try again.',
  };

  /// For codes that arrive in a Transfer Control notification rather than a failed write.
  factory ClipBridgeWriteException.code(int code) => ClipBridgeWriteException(
    code,
    _messages[code] ?? 'The dongle reported error 0x${code.toRadixString(16)}.',
  );

  factory ClipBridgeWriteException.from(Object e) {
    final code = e is FlutterBluePlusException ? e.code : null;
    return ClipBridgeWriteException(code, _messages[code] ?? '$e');
  }

  @override
  String toString() => message;
}

/// Wraps a connected ClipBridge dongle and its characteristics.
class ClipBridgeDevice {
  /// Firmware rejects single writes larger than this (CB_MAX_WRITE); bigger
  /// messages go as a chunked transfer.
  static const maxWrite = 512;

  /// Firmware's PSRAM transfer limit (TRANSFER_MAX_BYTES).
  static const maxTransfer = 4 * 1024 * 1024;

  static const _frameChunk = 0xC0;
  static const _chunkHeader = 7;
  static const _ctrlStart = 0x01, _ctrlEnd = 0x03, _ctrlCancel = 0x04, _ctrlPing = 0x05;
  static const _ctrlStarted = 0x81, _ctrlResult = 0x83;

  final BluetoothDevice device;
  late final BluetoothCharacteristic _clipboard;
  late final BluetoothCharacteristic _control;
  late final BluetoothCharacteristic _status;
  late final BluetoothCharacteristic _keyExchange;
  late final BluetoothCharacteristic _sessionNonce;
  late final BluetoothCharacteristic _pairingStatus;

  /// Clipboard Read; null on firmware from before computer → phone.
  BluetoothCharacteristic? _clipboardRead;

  /// Version; null on firmware from before protocol 2.
  BluetoothCharacteristic? _version;

  SecretKey? _sessionKey;
  Uint8List? _sessionPairingId;
  int _nextCounter = 1;

  /// Sends run one at a time so messages reach the dongle in counter order.
  Future<void> _queue = Future.value();

  Future<T> _serial<T>(Future<T> Function() fn) {
    final result = _queue.then((_) => fn());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  ClipBridgeDevice._(this.device);

  /// A stand-in for widget tests: nothing is connected, so only [device] works.
  @visibleForTesting
  ClipBridgeDevice.forTesting(this.device);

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
    cb._clipboardRead = clip.characteristics
        .where((c) => c.uuid == ClipBridgeUuids.clipboardRead)
        .firstOrNull;
    cb._version = clip.characteristics.where((c) => c.uuid == ClipBridgeUuids.version).firstOrNull;

    final crypto = svc(ClipBridgeUuids.cryptoService);
    cb._keyExchange = chr(crypto, ClipBridgeUuids.keyExchange);
    cb._sessionNonce = chr(crypto, ClipBridgeUuids.sessionNonce);
    cb._pairingStatus = chr(crypto, ClipBridgeUuids.pairingStatus);

    await cb._control.setNotifyValue(true);
    await cb._status.setNotifyValue(true);
    await cb._pairingStatus.setNotifyValue(true);
    await cb._clipboardRead?.setNotifyValue(true);
    return cb;
  }

  int get mtu => device.mtuNow;

  Stream<BluetoothConnectionState> get connectionState => device.connectionState;

  /// Raw notifications from Transfer Control (firmware acks are [0xAC, opcode]).
  Stream<List<int>> get controlNotifications => _control.onValueReceived;

  Stream<DeviceStatus> get statusUpdates => _status.onValueReceived.map(DeviceStatus.fromBytes);

  Future<DeviceStatus> readStatus() async => DeviceStatus.fromBytes(await _status.read());

  /// What the dongle speaks; [DongleVersion.legacy] if its firmware doesn't say.
  Future<DongleVersion> readVersion() async {
    final c = _version;
    return c == null ? DongleVersion.legacy : DongleVersion.fromBytes(await c.read());
  }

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

  Future<Uint8List> readKeyExchange() async => Uint8List.fromList(await _keyExchange.read());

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

  /// Pairing id the current session's key belongs to.
  Uint8List? get sessionPairingId => _sessionPairingId;

  /// Enables [sendText]. Continues from the dongle's last accepted counter,
  /// which is safe because each pairing has its own key.
  Future<void> startSession(SecretKey key, List<int> pairingId) async {
    _nextCounter = await readCounter() + 1;
    _sessionKey = key;
    _sessionPairingId = Uint8List.fromList(pairingId);
  }

  void endSession() {
    _sessionKey = null;
    _sessionPairingId = null;
  }

  Future<void> sendText(String text, {void Function(double)? onProgress}) =>
      sendPayload('text/plain', utf8.encode(text), onProgress: onProgress);

  /// Encrypts and sends content of any type. Small messages go in one write;
  /// larger ones as a chunked transfer, reporting progress from 0 to 1.
  Future<void> sendPayload(String mime, List<int> data, {void Function(double)? onProgress}) =>
      _serial(() => _sendPayload(mime, data, onProgress));

  /// Remote-control input: lowest latency, no reply. The dongle reports
  /// problems through Device Status instead.
  Future<void> sendInput(Uint8List ops) => _serial(() async {
    final key = _sessionKey;
    if (key == null) throw StateError('not paired');
    final msg = await ClipBridgeCrypto.encrypt(
      key,
      _nextCounter++,
      ClipBridgeCrypto.encodePayload('x-cb/input', ops),
    );
    if (msg.length <= mtu - 3) {
      await _clipboard.write(msg, withoutResponse: true);
    } else {
      await _clipboard.write(msg, allowLongWrite: true); // e.g. a long TEXT op
    }
  });

  /// One firmware-update op (see [FirmwareUpdater]) and the dongle's reply. Always
  /// a chunked transfer, so the dongle handles it on its worker task rather than
  /// the BLE host task. Update errors come back as a reply, not an exception.
  Future<OtaReply> sendOta(Uint8List op) => _serial(() async {
    OtaReply? reply;
    final sub = _control.onValueReceived.listen((v) => reply = OtaReply.tryParse(v) ?? reply);
    try {
      // The reply is notified just before the transfer's RESULT, so it's here by now.
      await _sendPayload(otaMime, op, null, chunked: true);
    } on ClipBridgeWriteException catch (e) {
      if (reply case final r? when r.status == e.code) return r;
      rethrow;
    } finally {
      await sub.cancel();
    }
    return reply ?? (throw ClipBridgeWriteException.code(ClipBridgeWriteException.transferFailed));
  });

  static const otaMime = 'x-cb/ota';

  Future<void> _sendPayload(
    String mime,
    List<int> data,
    void Function(double)? onProgress, {
    bool chunked = false,
  }) async {
    final key = _sessionKey;
    if (key == null) throw StateError('not paired');
    final plaintext = ClipBridgeCrypto.encodePayload(mime, data);
    if (plaintext.length + ClipBridgeCrypto.messageOverhead > maxTransfer) {
      throw ClipBridgeWriteException.code(ClipBridgeWriteException.tooLarge);
    }
    try {
      await _sendMessage(key, plaintext, onProgress, chunked);
    } on ClipBridgeWriteException catch (e) {
      // Another phone or an earlier session may have moved the counter on; resync once.
      if (e.code != ClipBridgeWriteException.replay) rethrow;
      _nextCounter = await readCounter() + 1;
      await _sendMessage(key, plaintext, onProgress, chunked);
    }
  }

  Future<void> _sendMessage(
    SecretKey key,
    List<int> plaintext,
    void Function(double)? onProgress,
    bool chunked,
  ) async {
    final msg = await ClipBridgeCrypto.encrypt(key, _nextCounter++, plaintext);
    if (msg.length <= maxWrite && !chunked) {
      try {
        await _clipboard.write(msg, allowLongWrite: msg.length > mtu - 3);
      } catch (e) {
        throw ClipBridgeWriteException.from(e);
      }
      onProgress?.call(1);
    } else {
      await _sendChunked(msg, onProgress);
    }
  }

  /// START, chunks (write-without-response), END; see docs/protocol.md.
  Future<void> _sendChunked(Uint8List msg, void Function(double)? onProgress) async {
    final id = Random().nextInt(0x10000);
    final idBytes = [id >> 8, id & 0xff];
    Future<int> statusFor(int op, Duration timeout) => _control.onValueReceived
        .where((v) => v.length >= 4 && v[0] == op && v[1] == idBytes[0] && v[2] == idBytes[1])
        .map((v) => v[3])
        .first
        .timeout(timeout);

    try {
      // Listen before writing so a fast reply isn't missed.
      final started = statusFor(_ctrlStarted, const Duration(seconds: 5));
      final total = ByteData(4)..setUint32(0, msg.length);
      await _control.write([_ctrlStart, ...idBytes, ...total.buffer.asUint8List()]);
      final startStatus = await started;
      if (startStatus != 0) throw ClipBridgeWriteException.code(startStatus);

      final chunk = mtu - 3 - _chunkHeader;
      for (var off = 0; off < msg.length; off += chunk) {
        final end = min(off + chunk, msg.length);
        final offset = ByteData(4)..setUint32(0, off);
        await _clipboard.write([
          _frameChunk,
          ...idBytes,
          ...offset.buffer.asUint8List(),
          ...msg.sublist(off, end),
        ], withoutResponse: true);
        onProgress?.call(end / msg.length);
      }

      // Decrypting and handing a few MB to the agent takes a few seconds.
      final result = statusFor(_ctrlResult, const Duration(seconds: 60));
      await _control.write([_ctrlEnd, ...idBytes]);
      final status = await result;
      if (status != 0) throw ClipBridgeWriteException.code(status);
    } on TimeoutException {
      await _cancel(idBytes);
      throw ClipBridgeWriteException.code(ClipBridgeWriteException.transferFailed);
    } on ClipBridgeWriteException {
      rethrow;
    } catch (e) {
      await _cancel(idBytes);
      throw ClipBridgeWriteException.from(e);
    }
  }

  Future<void> _cancel(List<int> idBytes) async {
    try {
      await _control.write([_ctrlCancel, ...idBytes]);
    } on Object catch (e) {
      // Best effort: the dongle also drops the transfer on disconnect.
      debugPrint('Couldn\'t cancel a transfer: $e');
    }
  }

  /// Whether the firmware can send the computer's clipboard.
  bool get canReadClipboard => _clipboardRead != null;

  /// Asks for the computer's clipboard (needs the desktop agent). Throws
  /// [ClipBridgeWriteException] if the dongle can't provide it.
  Future<ComputerClipboard> fetchClipboard({Duration timeout = const Duration(seconds: 10)}) =>
      _ask('x-cb/get', timeout);

  /// Asks the desktop agent to answer (firmware with `x-cb/ping`); the reply's
  /// content type is `x-cb/pong` and its data the agent's identity. Throws
  /// [ClipBridgeWriteException] if there's no agent or no answer.
  Future<ComputerClipboard> pingAgent({Duration timeout = const Duration(seconds: 5)}) =>
      _ask('x-cb/ping', timeout);

  /// Sends a command request (JSON) to the desktop agent (agent 0.3.0+,
  /// firmware with `x-cb/run`; docs/app-commands.md) and returns its reply,
  /// whose content type is `x-cb/runout`. Throws [ClipBridgeWriteException]
  /// if there's no agent or no answer.
  Future<ComputerClipboard> runRequest(
    List<int> json, {
    Duration timeout = const Duration(seconds: 8),
  }) => _ask('x-cb/run', timeout, body: json);

  /// Sends a request [mime] with a fresh request id (then [body], if any)
  /// and waits for the dongle's encrypted reply on Clipboard Read.
  Future<ComputerClipboard> _ask(String mime, Duration timeout, {List<int>? body}) async {
    final read = _clipboardRead;
    final key = _sessionKey;
    if (read == null) throw StateError('firmware too old');
    if (key == null) throw StateError('not paired');

    final requestId = ClipBridgeCrypto.randomBytes(ReplyAssembler.requestIdLength);
    final assembler = ReplyAssembler(requestId);
    final done = Completer<Uint8List>();
    final sub = read.onValueReceived.listen((frame) {
      if (done.isCompleted) return;
      try {
        final msg = assembler.add(frame);
        if (msg != null) done.complete(msg);
      } on ReplyError catch (e) {
        done.completeError(ClipBridgeWriteException.code(e.code));
      } catch (e) {
        done.completeError(e);
      }
    });
    try {
      // Listening first: the reply can start before the write's response arrives.
      final payload = body == null ? requestId : [...requestId, ...body];
      await _serial(() => _sendPayload(mime, payload, null));
      final msg = await done.future.timeout(
        timeout,
        onTimeout: () =>
            throw ClipBridgeWriteException.code(ClipBridgeWriteException.transferFailed),
      );
      return await assembler.open((m) => ClipBridgeCrypto.decryptFromDevice(key, m), msg);
    } finally {
      await sub.cancel();
    }
  }

  Future<void> ping() => _control.write([_ctrlPing]);

  Future<void> disconnect() => device.disconnect();
}
