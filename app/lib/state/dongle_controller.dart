import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/clipbridge_device.dart';
import '../ble/clipbridge_uuids.dart';
import '../crypto/clipbridge_crypto.dart';
import '../crypto/key_store.dart';
import '../pairing/pairing_session.dart';

final keyStoreProvider = Provider<KeyStore>((ref) => KeyStore());

enum DongleConnection { bluetoothOff, searching, connecting, connected }

class DongleState {
  final DongleConnection connection;
  final ClipBridgeDevice? device;
  final DeviceStatus? status;
  final PairingStatus? pairing;
  final bool checkingPairing;
  final bool paired; // session key active: sends are encrypted to this dongle
  final double? progress; // 0..1 while a send is in flight
  final List<String> log;

  const DongleState({
    this.connection = DongleConnection.searching,
    this.device,
    this.status,
    this.pairing,
    this.checkingPairing = false,
    this.paired = false,
    this.progress,
    this.log = const [],
  });

  bool get canSend => connection == DongleConnection.connected && paired;

  String get name {
    final n = device?.device.platformName ?? '';
    return n.isEmpty ? 'ClipBridge' : n;
  }

  DongleState copyWith({
    DongleConnection? connection,
    ClipBridgeDevice? device,
    bool clearDevice = false,
    DeviceStatus? status,
    PairingStatus? pairing,
    bool? checkingPairing,
    bool? paired,
    double? progress,
    bool clearProgress = false,
    List<String>? log,
  }) => DongleState(
    connection: connection ?? this.connection,
    device: clearDevice ? null : (device ?? this.device),
    status: clearDevice ? null : (status ?? this.status),
    pairing: clearDevice ? null : (pairing ?? this.pairing),
    checkingPairing: checkingPairing ?? this.checkingPairing,
    paired: clearDevice ? false : (paired ?? this.paired),
    progress: clearProgress ? null : (progress ?? this.progress),
    log: log ?? this.log,
  );
}

final dongleProvider = NotifierProvider<DongleController, DongleState>(DongleController.new);

/// Owns the BLE connection: finds the dongle, keeps reconnecting, restores the
/// pairing and sends encrypted text.
class DongleController extends Notifier<DongleState> {
  static const _scanTimeout = Duration(seconds: 10);
  static const _retryDelay = Duration(seconds: 3);
  static const _maxLog = 200;

  final _deviceSubs = <StreamSubscription<Object?>>[];
  StreamSubscription<BluetoothAdapterState>? _adapterSub;
  Timer? _retry;
  bool _connecting = false;

  KeyStore get _keys => ref.read(keyStoreProvider);

  @override
  DongleState build() {
    _adapterSub = FlutterBluePlus.adapterState.listen((s) {
      if (s == BluetoothAdapterState.on) {
        if (state.connection == DongleConnection.bluetoothOff) {
          state = state.copyWith(connection: DongleConnection.searching);
        }
        unawaited(_connect());
      } else if (s == BluetoothAdapterState.off || s == BluetoothAdapterState.unauthorized) {
        _dropDevice();
        state = state.copyWith(connection: DongleConnection.bluetoothOff);
      }
    });
    ref.onDispose(() {
      unawaited(_adapterSub?.cancel());
      _retry?.cancel();
      _cancelDeviceSubs();
      unawaited(state.device?.disconnect());
    });
    return const DongleState();
  }

  void _log(String line) {
    if (!ref.mounted) return;
    final now = DateTime.now();
    final t =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    state = state.copyWith(log: ['$t  $line', ...state.log].take(_maxLog).toList());
  }

  /// Retry immediately, e.g. from a "Try again" button.
  void reconnect() {
    _retry?.cancel();
    unawaited(_connect());
  }

  void _scheduleRetry() {
    _retry?.cancel();
    if (!ref.mounted || state.connection == DongleConnection.bluetoothOff) return;
    _retry = Timer(_retryDelay, _connect);
  }

  Future<void> _connect() async {
    if (_connecting || state.connection == DongleConnection.connected) return;
    _connecting = true;
    try {
      state = state.copyWith(connection: DongleConnection.searching);
      final target = await _find();
      if (target == null) {
        _scheduleRetry();
        return;
      }
      state = state.copyWith(connection: DongleConnection.connecting);
      _log('Connecting to ${target.remoteId.str}');
      final cb = await ClipBridgeDevice.connect(target);
      await _keys.setLastDeviceId(target.remoteId.str);
      _attach(cb);
      await _restoreSession();
    } catch (e) {
      _log('Connection failed: $e');
      _dropDevice();
      _scheduleRetry();
    } finally {
      _connecting = false;
    }
  }

  /// Scans for dongles, preferring the one used last.
  Future<BluetoothDevice?> _find() async {
    final lastId = await _keys.lastDeviceId();
    final found = <ScanResult>[];
    final sub = FlutterBluePlus.onScanResults.listen(
      (rs) => found
        ..clear()
        ..addAll(rs),
    );
    try {
      await FlutterBluePlus.startScan(
        withServices: [ClipBridgeUuids.service],
        timeout: _scanTimeout,
      );
      // Stop as soon as the remembered dongle shows up, or any dongle after a moment.
      final deadline = DateTime.now().add(_scanTimeout);
      while (DateTime.now().isBefore(deadline) && FlutterBluePlus.isScanningNow) {
        if (found.any((r) => r.device.remoteId.str == lastId)) break;
        if (lastId == null && found.isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } finally {
      await FlutterBluePlus.stopScan();
      await sub.cancel();
    }
    if (found.isEmpty) return null;
    final remembered = found.where((r) => r.device.remoteId.str == lastId);
    if (remembered.isNotEmpty) return remembered.first.device;
    found.sort((a, b) => b.rssi.compareTo(a.rssi));
    return found.first.device;
  }

  void _attach(ClipBridgeDevice cb) {
    _cancelDeviceSubs();
    state = state.copyWith(device: cb, connection: DongleConnection.connected);
    _log('Connected, MTU ${cb.mtu}');

    _deviceSubs.add(
      cb.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected && state.device == cb) {
          _log('Disconnected');
          _dropDevice();
          _scheduleRetry();
        }
      }),
    );
    _deviceSubs.add(
      cb.statusUpdates.listen((s) {
        if (ref.mounted) state = state.copyWith(status: s);
      }),
    );
    _deviceSubs.add(cb.pairingUpdates.listen(_onPairingUpdate));
    _deviceSubs.add(
      cb.controlNotifications
          .where((v) => v.isNotEmpty && v[0] == 0xAC) // ping replies; transfer events are noisy
          .listen((v) => _log('Ping reply')),
    );
    unawaited(
      cb
          .readStatus()
          .then((s) {
            if (ref.mounted && state.device == cb) state = state.copyWith(status: s);
          })
          .catchError((Object e) => _log('Status read failed: $e')),
    );
  }

  void _cancelDeviceSubs() {
    for (final s in _deviceSubs) {
      unawaited(s.cancel());
    }
    _deviceSubs.clear();
  }

  void _dropDevice() {
    _cancelDeviceSubs();
    if (!ref.mounted) return;
    final wasConnected =
        state.connection == DongleConnection.connected ||
        state.connection == DongleConnection.connecting;
    state = state.copyWith(
      clearDevice: true,
      connection: wasConnected ? DongleConnection.searching : state.connection,
    );
  }

  Future<List<int>> _myFingerprint() async =>
      ClipBridgeCrypto.fingerprint(await _keys.appPublicKey());

  /// Resumes an existing pairing if both this phone and the dongle remember it.
  Future<void> _restoreSession() async {
    final cb = state.device;
    if (cb == null) return;
    state = state.copyWith(checkingPairing: true);
    try {
      final devPub = await cb.readDevicePublicKey();
      final status = await cb.readPairingStatus();
      state = state.copyWith(pairing: status);
      if (status.isPairedWith(await _myFingerprint()) && await _keys.isPaired(devPub)) {
        await cb.startSession(await _keys.sessionKeyFor(devPub));
        state = state.copyWith(paired: true);
        _log('Paired — messages are encrypted');
      } else {
        _log('Not paired with this dongle');
      }
    } catch (e) {
      _log('Pairing check failed: $e');
    } finally {
      if (ref.mounted) state = state.copyWith(checkingPairing: false);
    }
  }

  Future<void> _onPairingUpdate(PairingStatus s) async {
    if (!ref.mounted) return;
    state = state.copyWith(pairing: s);
    if (state.paired && !s.isPairedWith(await _myFingerprint())) {
      state.device?.endSession();
      state = state.copyWith(paired: false);
      _log('Dongle is now paired with a different phone');
    }
  }

  // ---------- Pairing (the UI drives the dialogs between these steps) ----------

  /// Exchanges keys with the dongle; returns the session and the code to show.
  Future<(PairingSession, String)> beginPairing() async {
    final cb = state.device;
    if (cb == null) throw PairingException('Not connected to the dongle.');
    final session = PairingSession(cb, _keys);
    final code = await session.exchange();
    _log('Pairing code $code');
    return (session, code);
  }

  /// After the user confirms the codes: waits for the BOOT press, then saves.
  Future<void> finishPairing(PairingSession session) async {
    _log('Waiting for BOOT press on the dongle…');
    await session.confirm();
    await session.device.startSession(await _keys.sessionKeyFor(session.devicePublicKey));
    if (ref.mounted) state = state.copyWith(paired: true);
    _log('Paired — messages are encrypted');
  }

  /// Forgets the dongle on this phone. The dongle keeps its side until re-paired.
  Future<void> forget() async {
    final cb = state.device;
    if (cb == null) return;
    await _keys.forget(await cb.readDevicePublicKey());
    cb.endSession();
    state = state.copyWith(paired: false);
    _log('Forgot this dongle');
  }

  // ---------- Sending ----------

  Future<void> send(String text) => sendPayload('text/plain', utf8.encode(text));

  Future<void> sendPayload(String mime, List<int> data) async {
    final cb = state.device;
    if (cb == null || !state.paired) throw StateError('Not connected to a paired dongle.');
    final watch = Stopwatch()..start();
    state = state.copyWith(progress: 0);
    try {
      await cb.sendPayload(
        mime,
        data,
        onProgress: (p) {
          if (ref.mounted) state = state.copyWith(progress: p);
        },
      );
    } finally {
      if (ref.mounted) state = state.copyWith(clearProgress: true);
    }
    final kb = data.length / 1024;
    final secs = watch.elapsedMilliseconds / 1000;
    _log(
      'Sent $mime, ${kb.toStringAsFixed(1)} KB in ${secs.toStringAsFixed(1)} s'
      '${kb > 8 ? ' (${(kb / secs).toStringAsFixed(0)} KB/s)' : ''}',
    );
  }

  /// Remote-control input (see remote/input_ops.dart). Fire-and-forget.
  Future<void> sendInput(Uint8List ops) async {
    final cb = state.device;
    if (cb == null || !state.paired) return;
    await cb.sendInput(ops);
  }

  Future<void> ping() async {
    await state.device?.ping();
    _log('Ping sent');
  }
}
