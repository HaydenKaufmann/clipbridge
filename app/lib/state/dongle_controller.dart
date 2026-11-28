import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/clipboard_reply.dart';
import '../ble/clipbridge_device.dart';
import '../ble/clipbridge_uuids.dart';
import '../ble/dongle_version.dart';
import '../ble/known_dongle.dart';
import '../crypto/clipbridge_crypto.dart';
import '../crypto/key_store.dart';
import '../firmware/firmware_image.dart';
import '../firmware/firmware_updater.dart';
import '../pairing/pairing_session.dart';

final keyStoreProvider = Provider<KeyStore>((ref) => KeyStore());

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

  /// Bumped when the user picks another dongle, so a scan in progress starts over.
  int _generation = 0;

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
    unawaited(_loadKnown());
    ref.onDispose(() {
      unawaited(_adapterSub?.cancel());
      _retry?.cancel();
      _cancelDeviceSubs();
      unawaited(state.device?.disconnect());
    });
    return const DongleState();
  }

  Future<void> _loadKnown() async {
    final known = await _keys.knownDongles();
    final target = await _keys.lastDeviceId();
    if (ref.mounted) state = state.copyWith(known: known, targetId: target);
  }

  Future<void> _saveKnown(List<KnownDongle> known) async {
    state = state.copyWith(known: known);
    await _keys.saveKnownDongles(known);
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
    final generation = _generation;
    try {
      state = state.copyWith(connection: DongleConnection.searching);
      final target = await _find();
      if (generation != _generation) return; // retried below with the new choice
      if (target == null) {
        _scheduleRetry();
        return;
      }
      state = state.copyWith(connection: DongleConnection.connecting);
      _log('Connecting to ${target.remoteId.str}');
      final cb = await ClipBridgeDevice.connect(target);
      _attach(cb);
      if (await _checkVersion(cb)) {
        await _restoreSession();
      } else {
        state = state.copyWith(checkingPairing: false);
      }
    } catch (e) {
      _log('Connection failed: $e');
      _dropDevice();
      _scheduleRetry();
    } finally {
      _connecting = false;
      if (generation != _generation && ref.mounted) unawaited(_connect());
    }
  }

  /// Scans until the dongle to connect to shows up (see [chooseDongle]).
  Future<BluetoothDevice?> _find() async {
    final target = await _keys.lastDeviceId();
    final known = {for (final d in await _keys.knownDongles()) d.id};
    final found = <String, ScanResult>{};
    List<NearbyDongle> nearby() => [for (final r in found.values) _nearby(r)];

    final sub = FlutterBluePlus.onScanResults.listen((rs) {
      for (final r in rs) {
        found[r.device.remoteId.str] = r;
      }
    });
    try {
      await FlutterBluePlus.startScan(
        withServices: [ClipBridgeUuids.service],
        timeout: _scanTimeout,
      );
      // Stop as soon as the target shows up; otherwise give everything a moment to appear.
      final deadline = DateTime.now().add(_scanTimeout);
      final settle = DateTime.now().add(const Duration(seconds: 2));
      while (DateTime.now().isBefore(deadline) && FlutterBluePlus.isScanningNow) {
        if (target != null && found.containsKey(target)) break;
        if (DateTime.now().isAfter(settle) &&
            chooseDongle(found: nearby(), target: target, known: known) != null) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } finally {
      await FlutterBluePlus.stopScan();
      await sub.cancel();
    }
    final id = chooseDongle(found: nearby(), target: target, known: known);
    return id == null ? null : found[id]!.device;
  }

  static NearbyDongle _nearby(ScanResult r) => NearbyDongle(
    id: r.device.remoteId.str,
    advertisedName: r.advertisementData.advName.isNotEmpty
        ? r.advertisementData.advName
        : (r.device.platformName.isNotEmpty ? r.device.platformName : 'ClipBridge'),
    rssi: r.rssi,
  );

  /// Scans briefly and lists dongles in range that aren't connected to this phone.
  Future<List<NearbyDongle>> scanNearby({Duration duration = const Duration(seconds: 4)}) async {
    final found = <String, ScanResult>{};
    final sub = FlutterBluePlus.onScanResults.listen((rs) {
      for (final r in rs) {
        found[r.device.remoteId.str] = r;
      }
    });
    try {
      if (FlutterBluePlus.isScanningNow) {
        // The reconnect loop is already scanning for ClipBridge dongles; listen in.
        await Future<void>.delayed(duration);
      } else {
        await FlutterBluePlus.startScan(withServices: [ClipBridgeUuids.service], timeout: duration);
        await FlutterBluePlus.isScanning.where((s) => !s).first;
      }
    } finally {
      await sub.cancel();
    }
    return [for (final r in found.values) _nearby(r)]..sort((a, b) => b.rssi.compareTo(a.rssi));
  }

  /// Makes [id] the dongle to use and connects to it, dropping the current one.
  /// [id] may be a dongle that isn't paired yet, to pair with it.
  Future<void> switchTo(String id) async {
    await _keys.setLastDeviceId(id);
    state = state.copyWith(targetId: id);
    if (state.device?.device.remoteId.str == id) return;
    _retry?.cancel();
    final old = state.device;
    _dropDevice();
    if (old != null) {
      _log('Switching dongles');
      await old.disconnect();
    }
    _generation++;
    if (_connecting) {
      // Cut the current scan short; that attempt starts over for the new choice.
      await FlutterBluePlus.stopScan();
    } else {
      await _connect();
    }
  }

  void _attach(ClipBridgeDevice cb) {
    _cancelDeviceSubs();
    // checkingPairing until the version and pairing checks are done.
    state = state.copyWith(
      device: cb,
      connection: DongleConnection.connected,
      checkingPairing: true,
    );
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

  /// Reads the dongle's version first, so a mismatch is reported as such instead of
  /// as a pairing failure. Returns false if the dongle or this app needs an update.
  Future<bool> _checkVersion(ClipBridgeDevice cb) async {
    final DongleVersion v;
    try {
      v = await cb.readVersion();
    } catch (e) {
      _log('Version read failed: $e');
      return true; // let the pairing check report what's wrong
    }
    if (!ref.mounted || state.device != cb) return false;
    state = state.copyWith(version: v);
    final id = cb.device.remoteId.str;
    final i = state.known.indexWhere((d) => d.id == id);
    if (v.firmware != null && i >= 0 && state.known[i].firmware != v.firmware) {
      await _saveKnown([...state.known]..[i] = state.known[i].copyWith(firmware: v.firmware));
    }
    switch (v.check) {
      case VersionCheck.ok:
        _log('Firmware ${v.firmwareLabel}');
        return true;
      case VersionCheck.updateDongle:
        _log('Dongle firmware ${v.firmwareLabel} is too old for this app — update the dongle');
        return false;
      case VersionCheck.updateApp:
        _log('Dongle firmware ${v.firmwareLabel} needs a newer app — update the app');
        return false;
    }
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
      final pairing = await _keys.pairingWith(devPub);
      final id = await pairing?.pairingId();
      if (pairing != null && id != null && status.isPairing(await _myFingerprint(), id)) {
        await cb.startSession(await _keys.sessionKeyFor(pairing), id);
        state = state.copyWith(paired: true);
        _log('Paired — messages are encrypted');
        await _remember(cb, devPub);
      } else if (pairing != null && status.isPairedWith(await _myFingerprint())) {
        _log('The dongle has a different pairing with this phone — pair again');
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
    final fp = await _myFingerprint();
    // Read after the await: finishPairing may have started the new pairing's session meanwhile.
    final id = state.device?.sessionPairingId;
    if (state.paired && (id == null || !s.isPairing(fp, id))) {
      state.device?.endSession();
      state = state.copyWith(paired: false);
      _log(
        s.isPairedWith(fp)
            ? 'Dongle was paired again'
            : 'Dongle is now paired with a different phone',
      );
    }
  }

  // ---------- Pairing (the UI drives the dialogs between these steps) ----------

  /// Exchanges keys with the dongle; returns the session and the code to show.
  Future<(PairingSession, String)> beginPairing() async {
    final cb = state.device;
    if (cb == null) throw PairingException('Not connected to the dongle.');
    switch (state.mismatch) {
      case VersionCheck.updateDongle:
        throw PairingException('Update the dongle firmware before pairing.');
      case VersionCheck.updateApp:
        throw PairingException('Update the app before pairing with this dongle.');
      case VersionCheck.ok || null:
        break;
    }
    final session = PairingSession(cb, _keys);
    final code = await session.exchange();
    _log('Pairing code $code');
    return (session, code);
  }

  /// After the user confirms the codes: waits for the BOOT press, then saves.
  Future<void> finishPairing(PairingSession session) async {
    _log('Waiting for BOOT press on the dongle…');
    final pairing = await session.confirm();
    await session.device.startSession(
      await _keys.sessionKeyFor(pairing),
      await pairing.pairingId(),
    );
    if (ref.mounted) state = state.copyWith(paired: true);
    _log('Paired — messages are encrypted');
    await _remember(session.device, session.devicePublicKey);
  }

  /// Adds a paired dongle to the list (or updates it) and makes it the one to use.
  Future<void> _remember(ClipBridgeDevice cb, List<int> devPub) async {
    if (!ref.mounted) return;
    final id = cb.device.remoteId.str;
    final key = base64Encode(devPub);
    final now = DateTime.now();
    final known = [...state.known];
    final i = known.indexWhere((d) => d.id == id);
    final firmware = state.device == cb ? state.version?.firmware : null;
    if (i >= 0) {
      known[i] = known[i].copyWith(lastConnected: now, firmware: firmware);
    } else {
      final advertised = cb.device.platformName;
      known.add(
        KnownDongle(
          id: id,
          name: KnownDongle.cleanName(advertised) ?? 'ClipBridge',
          publicKey: key,
          lastConnected: now,
          firmware: firmware,
        ),
      );
    }
    await _saveKnown(known);
    await _keys.setLastDeviceId(id);
    state = state.copyWith(targetId: id);
  }

  /// Renames a dongle here and, if it's connected, on the dongle itself so it
  /// advertises the new name. Older firmware ignores that part.
  Future<void> rename(KnownDongle d, String name) async {
    final clean = KnownDongle.cleanName(name);
    if (clean == null) return;
    await _saveKnown([for (final k in state.known) k.id == d.id ? k.copyWith(name: clean) : k]);
    if (state.canSend && state.device?.device.remoteId.str == d.id) {
      try {
        await sendPayload(nameMime, utf8.encode(clean));
      } catch (e) {
        _log('The dongle kept its old name: $e');
      }
    }
  }

  static const nameMime = 'x-cb/name';

  /// Forgets a dongle on this phone: its pairing key and its place in the list.
  /// The dongle keeps its side until it's paired again.
  Future<void> forgetDongle(KnownDongle d) async {
    await _keys.forget(base64Decode(d.publicKey));
    await _saveKnown([
      for (final k in state.known)
        if (k.id != d.id) k,
    ]);
    if (state.targetId == d.id) {
      await _keys.setLastDeviceId(null);
      state = state.copyWith(clearTarget: true);
    }
    if (state.device?.device.remoteId.str == d.id) {
      state.device!.endSession();
      state = state.copyWith(paired: false);
    }
    _log('Forgot ${d.name}');
  }

  /// Forgets the connected dongle on this phone.
  Future<void> forget() async {
    final cb = state.device;
    if (cb == null) return;
    final d = state.current;
    if (d != null) return forgetDongle(d);
    // Paired before dongles were listed: forget it by its key.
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

  /// Whether the connected dongle's firmware can send the computer's clipboard.
  bool get canFetch => state.device?.canReadClipboard ?? false;

  /// Fetches the computer's clipboard through the dongle and the desktop agent.
  Future<ComputerClipboard> fetchFromComputer() async {
    final cb = state.device;
    if (cb == null || !state.paired) throw StateError('Not connected to a paired dongle.');
    final watch = Stopwatch()..start();
    final clip = await cb.fetchClipboard();
    _log(
      'Got the computer\'s clipboard (${clip.mime}, ${clip.data.length} bytes) '
      'in ${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
    );
    return clip;
  }

  /// Checks the desktop agent answers, through the dongle: how long the
  /// round trip took and what the agent says it is.
  Future<AgentPing> pingAgent() async {
    final cb = state.device;
    if (cb == null || !state.paired) throw StateError('Not connected to a paired dongle.');
    final watch = Stopwatch()..start();
    final reply = await cb.pingAgent();
    watch.stop();
    if (reply.mime != 'x-cb/pong') throw const FormatException('not a pong');
    final ping = AgentPing.parse(utf8.decode(reply.data, allowMalformed: true), watch.elapsed);
    _log('The agent answered in ${watch.elapsedMilliseconds} ms (${ping.identity})');
    return ping;
  }

  /// Sends a command request to the desktop agent and returns its JSON reply
  /// (docs/app-commands.md).
  Future<Map<String, Object?>> agentRun(Map<String, Object?> request) async {
    final cb = state.device;
    if (cb == null || !state.paired) throw StateError('Not connected to a paired dongle.');
    final reply = await cb.runRequest(utf8.encode(jsonEncode(request)));
    if (reply.mime != 'x-cb/runout') throw const FormatException('not a run reply');
    final decoded = jsonDecode(utf8.decode(reply.data, allowMalformed: true));
    if (decoded is! Map) throw const FormatException('not a run reply');
    return decoded.cast<String, Object?>();
  }

  /// Whether the desktop agent is running on the computer, as the dongle
  /// last reported; null when not connected to a paired dongle.
  bool? get agentRunning => state.paired && state.connection == DongleConnection.connected
      ? state.status?.clipboardMode ?? false
      : null;

  /// Remote-control input (see remote/input_ops.dart). Fire-and-forget.
  Future<void> sendInput(Uint8List ops) async {
    final cb = state.device;
    if (cb == null || !state.paired) return;
    await cb.sendInput(ops);
  }

  // ---------- Firmware update ----------

  /// How long to wait for the dongle to come back after the link drops mid-update.
  static const _updateReconnectWait = Duration(seconds: 30);
  static const _updateAttempts = 4;
  static const _updateRefusals = {
    ClipBridgeWriteException.badSignature,
    ClipBridgeWriteException.downgrade,
    ClipBridgeWriteException.tooLarge,
    ClipBridgeWriteException.flashFailed,
    ClipBridgeWriteException.badFormat,
    ClipBridgeWriteException.notPaired,
    ClipBridgeWriteException.authFailed,
  };

  FirmwareUpdater? _updater;

  /// Sends signed firmware to the connected dongle, which checks the signature,
  /// installs it and restarts. If the connection drops, waits for the automatic
  /// reconnect and resumes where the dongle stopped. [onProgress] gets 0..1.
  Future<void> updateFirmware(FirmwareImage fw, {void Function(double)? onProgress}) async {
    final watch = Stopwatch()..start();
    _log('Updating firmware to ${fw.version} (${(fw.length / 1024).round()} KB)');
    for (var attempt = 1; ; attempt++) {
      final cb = state.device;
      if (cb == null || !state.paired) throw StateError('Not connected to a paired dongle.');
      final updater = _updater = FirmwareUpdater(cb.sendOta);
      try {
        await updater.run(fw, onProgress: (n) => onProgress?.call(n / fw.length));
        break;
      } on FirmwareUpdateCancelled {
        _log('Firmware update cancelled');
        rethrow;
      } on ClipBridgeWriteException catch (e) {
        // The dongle refused it: retrying won't help.
        if (_updateRefusals.contains(e.code) || attempt >= _updateAttempts) {
          _log('Firmware update failed: $e');
          rethrow;
        }
        _log('Firmware update interrupted; resuming');
      } catch (e) {
        if (attempt >= _updateAttempts) {
          _log('Firmware update failed: $e');
          rethrow;
        }
        _log('Lost the dongle mid-update; waiting to resume');
      } finally {
        if (_updater == updater) _updater = null;
      }
      if (!await _waitForSession(cb)) {
        throw ClipBridgeWriteException.code(ClipBridgeWriteException.transferFailed);
      }
    }
    _log(
      'Firmware ${fw.version} installed in ${(watch.elapsedMilliseconds / 1000).round()} s; '
      'the dongle is restarting',
    );
  }

  /// Stops an update in progress and has the dongle discard the partial image.
  Future<void> cancelFirmwareUpdate() async => _updater?.cancel();

  /// Waits for the reconnect loop to restore a paired session after [old] dropped.
  Future<bool> _waitForSession(ClipBridgeDevice old) async {
    final deadline = DateTime.now().add(_updateReconnectWait);
    while (DateTime.now().isBefore(deadline) && ref.mounted) {
      if (state.canSend && (state.device != old || old.hasSession)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  Future<void> ping() async {
    await state.device?.ping();
    _log('Ping sent');
  }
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
