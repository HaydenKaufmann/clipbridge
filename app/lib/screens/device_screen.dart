import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../ble/clipbridge_device.dart';
import '../crypto/clipbridge_crypto.dart';
import '../crypto/key_store.dart';
import '../pairing/pairing_session.dart';

class DeviceScreen extends StatefulWidget {
  final ClipBridgeDevice device;

  const DeviceScreen({super.key, required this.device});

  @override
  State<DeviceScreen> createState() => _DeviceScreenState();
}

class _DeviceScreenState extends State<DeviceScreen> {
  final _keyStore = KeyStore();
  final _text = TextEditingController();
  final _log = <String>[];
  DeviceStatus? _status;
  PairingStatus? _pairing;
  bool _connected = true;
  bool _sending = false;
  bool _pairingBusy = false;
  bool _checkingPairing = true;

  final _subs = <StreamSubscription>[];

  ClipBridgeDevice get _d => widget.device;
  bool get _paired => _d.hasSession;

  @override
  void initState() {
    super.initState();
    _subs.add(_d.connectionState.listen((s) {
      final connected = s == BluetoothConnectionState.connected;
      if (connected != _connected) {
        _addLog(connected ? 'Connected' : 'Disconnected');
        setState(() => _connected = connected);
      }
    }));
    _subs.add(_d.statusUpdates.listen((s) {
      _addLog('Status: $s');
      setState(() => _status = s);
    }));
    _subs.add(_d.pairingUpdates.listen(_onPairingUpdate));
    _subs.add(_d.controlNotifications.listen((v) => _addLog('Control notify: ${_hex(v)}')));

    _addLog('Connected, MTU ${_d.mtu}');
    _d.readStatus().then((s) {
      if (mounted) setState(() => _status = s);
    }).catchError((e) => _addLog('Status read failed: $e'));
    _restoreSession();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _text.dispose();
    _d.disconnect();
    super.dispose();
  }

  /// Resumes an existing pairing if both this phone and the dongle remember it.
  Future<void> _restoreSession() async {
    try {
      final devPub = await _d.readDevicePublicKey();
      final myFp = await ClipBridgeCrypto.fingerprint(await _keyStore.appPublicKey());
      final status = await _d.readPairingStatus();
      if (mounted) setState(() => _pairing = status);

      if (status.isPairedWith(myFp) && await _keyStore.isPaired(devPub)) {
        await _d.startSession(await _keyStore.sessionKeyFor(devPub));
        _addLog('Paired — messages are encrypted');
      } else {
        _addLog('Not paired with this dongle');
      }
    } catch (e) {
      _addLog('Pairing check failed: $e');
    } finally {
      if (mounted) setState(() => _checkingPairing = false);
    }
  }

  Future<void> _onPairingUpdate(PairingStatus s) async {
    setState(() => _pairing = s);
    if (!_paired) return;
    final myFp = await ClipBridgeCrypto.fingerprint(await _keyStore.appPublicKey());
    if (!s.isPairedWith(myFp)) {
      // The dongle was paired with another phone.
      _d.endSession();
      _addLog('Dongle is now paired with a different phone');
      if (mounted) setState(() {});
    }
  }

  void _addLog(String line) {
    if (!mounted) return;
    final t = TimeOfDay.now().format(context);
    setState(() => _log.insert(0, '$t  $line'));
  }

  static String _hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ');

  // ---------- Pairing ----------

  Future<void> _pair() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Pair with ClipBridge'),
        content: const Text(
          '1. Click into an empty text field on your computer. The dongle will type a code there.\n\n'
          '2. Hold the BOOT button on the dongle for 2 seconds, until its light blinks slowly.\n\n'
          '3. Tap Continue.\n\n'
          '4. When the light turns solid and the codes match, press BOOT once more '
          '(a quick press), then tap Codes match.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continue')),
        ],
      ),
    );
    if (go != true || !mounted) return;

    setState(() => _pairingBusy = true);
    final session = PairingSession(_d, _keyStore);
    try {
      final code = await session.exchange();
      _addLog('Pairing code $code');
      if (!mounted) return;

      final match = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Compare codes'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${code.substring(0, 3)} ${code.substring(3)}',
                style: Theme.of(ctx).textTheme.displayMedium?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Your computer should show the same code. If it matches, '
                'press BOOT once on the dongle (its light is solid now), then tap Codes match.',
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false), child: const Text('Don\'t match')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true), child: const Text('Codes match')),
          ],
        ),
      );
      if (match != true) {
        _addLog('Pairing cancelled — codes didn\'t match');
        return;
      }

      _addLog('Waiting for BOOT press on the dongle…');
      await session.confirm();
      await _d.startSession(await _keyStore.sessionKeyFor(session.devicePublicKey));
      _addLog('Paired — messages are encrypted');
    } catch (e) {
      _addLog('Pairing failed: $e');
      _showSnack('$e');
    } finally {
      if (mounted) setState(() => _pairingBusy = false);
    }
  }

  // ---------- Sending ----------

  Future<void> _send(String text) async {
    if (text.isEmpty) return;
    setState(() => _sending = true);
    try {
      await _d.sendText(text);
      _addLog('Sent ${utf8.encode(text).length} bytes (encrypted)');
    } catch (e) {
      _addLog('Send failed: $e');
      _showSnack('$e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pasteAndSend() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.isEmpty) {
      _addLog('Phone clipboard is empty');
      return;
    }
    _text.text = text;
    await _send(text);
  }

  Future<void> _ping() async {
    try {
      await _d.sendControl([0x05]);
      _addLog('Control write: 05');
    } catch (e) {
      _addLog('Control write failed: $e');
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // ---------- UI ----------

  Widget _pairingCard() {
    if (_checkingPairing) {
      return const Card(child: ListTile(title: Text('Checking pairing…')));
    }
    if (_paired) {
      return const Card(
        child: ListTile(
          leading: Icon(Icons.lock, color: Colors.green),
          title: Text('Paired'),
          subtitle: Text('Clipboard is end-to-end encrypted'),
        ),
      );
    }
    return Card(
      child: ListTile(
        leading: const Icon(Icons.lock_open, color: Colors.orange),
        title: const Text('Not paired'),
        subtitle: Text(_pairing?.state == PairState.windowOpen
            ? 'Pairing window is open — tap Pair'
            : 'Pair once to send encrypted text'),
        trailing: _pairingBusy
            ? const SizedBox(
                width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
            : FilledButton(onPressed: _connected ? _pair : null, child: const Text('Pair')),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canSend = _connected && _paired && !_sending;
    return Scaffold(
      appBar: AppBar(
        title: Text(_d.device.platformName.isEmpty ? 'ClipBridge' : _d.device.platformName),
        actions: [
          IconButton(
            tooltip: 'Ping (control write)',
            onPressed: _connected ? _ping : null,
            icon: const Icon(Icons.network_ping),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: ListTile(
                leading: Icon(
                  _connected ? Icons.bluetooth_connected : Icons.bluetooth_disabled,
                  color: _connected ? Colors.green : Colors.red,
                ),
                title: Text(_connected ? 'Connected' : 'Disconnected'),
                subtitle: Text(_status?.toString() ?? 'Reading status…'),
              ),
            ),
            _pairingCard(),
            const SizedBox(height: 12),
            TextField(
              controller: _text,
              minLines: 2,
              maxLines: 5,
              enabled: _paired,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: 'Text to send',
                helperText: 'Up to ${ClipBridgeDevice.maxPlaintext} bytes',
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: canSend ? _pasteAndSend : null,
                    icon: const Icon(Icons.content_paste),
                    label: const Text('Send clipboard'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: canSend ? () => _send(_text.text) : null,
                    icon: const Icon(Icons.send),
                    label: const Text('Send'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text('Log', style: Theme.of(context).textTheme.titleSmall),
            const Divider(),
            Expanded(
              child: ListView.builder(
                itemCount: _log.length,
                itemBuilder: (_, i) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(_log[i],
                      style: const TextStyle(fontFamily: 'Menlo', fontSize: 12)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
