import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../ble/clipbridge_device.dart';
import '../ble/clipbridge_uuids.dart';
import 'device_screen.dart';

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  List<ScanResult> _results = [];
  BluetoothAdapterState _adapterState = BluetoothAdapterState.unknown;
  bool _scanning = false;
  String? _connectingId;

  late final StreamSubscription _resultsSub;
  late final StreamSubscription _scanningSub;
  late final StreamSubscription _adapterSub;

  @override
  void initState() {
    super.initState();
    _resultsSub = FlutterBluePlus.scanResults.listen((r) => setState(() => _results = r));
    _scanningSub = FlutterBluePlus.isScanning.listen((s) => setState(() => _scanning = s));
    _adapterSub = FlutterBluePlus.adapterState.listen((s) {
      setState(() => _adapterState = s);
      if (s == BluetoothAdapterState.on) _startScan();
    });
  }

  @override
  void dispose() {
    _resultsSub.cancel();
    _scanningSub.cancel();
    _adapterSub.cancel();
    FlutterBluePlus.stopScan();
    super.dispose();
  }

  Future<void> _startScan() async {
    try {
      // Only devices advertising our service UUID show up.
      await FlutterBluePlus.startScan(
        withServices: [ClipBridgeUuids.service],
        timeout: const Duration(seconds: 10),
      );
    } catch (e) {
      _showError('Scan failed: $e');
    }
  }

  Future<void> _connect(ScanResult r) async {
    await FlutterBluePlus.stopScan();
    setState(() => _connectingId = r.device.remoteId.str);
    try {
      final cb = await ClipBridgeDevice.connect(r.device);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => DeviceScreen(device: cb)),
      );
    } catch (e) {
      _showError('Connect failed: $e');
      await r.device.disconnect();
    } finally {
      if (mounted) setState(() => _connectingId = null);
    }
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('ClipBridge')),
      body: _adapterState != BluetoothAdapterState.on
          ? Center(child: Text('Bluetooth is ${_adapterState.name}'))
          : RefreshIndicator(
              onRefresh: _startScan,
              child: _results.isEmpty
                  ? ListView(children: [
                      const SizedBox(height: 120),
                      Center(
                        child: Text(_scanning
                            ? 'Scanning for ClipBridge…'
                            : 'No devices found. Pull to scan again.'),
                      ),
                    ])
                  : ListView(
                      children: _results.map((r) {
                        final id = r.device.remoteId.str;
                        final name = r.advertisementData.advName.isNotEmpty
                            ? r.advertisementData.advName
                            : r.device.platformName;
                        return ListTile(
                          leading: const Icon(Icons.usb),
                          title: Text(name.isEmpty ? 'ClipBridge' : name),
                          subtitle: Text('$id  •  ${r.rssi} dBm'),
                          trailing: _connectingId == id
                              ? const SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.chevron_right),
                          onTap: _connectingId == null ? () => _connect(r) : null,
                        );
                      }).toList(),
                    ),
            ),
      floatingActionButton: _adapterState == BluetoothAdapterState.on
          ? FloatingActionButton(
              onPressed: _scanning ? FlutterBluePlus.stopScan : _startScan,
              child: Icon(_scanning ? Icons.stop : Icons.search),
            )
          : null,
    );
  }
}
