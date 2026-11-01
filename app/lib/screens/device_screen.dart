import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/clipbridge_device.dart';
import '../state/dongle_controller.dart';
import '../state/history_controller.dart';
import '../widgets/pairing_flow.dart';

/// Connection, pairing and debug details for the dongle.
class DeviceScreen extends ConsumerWidget {
  const DeviceScreen({super.key});

  Future<void> _confirmForget(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Forget this dongle?'),
        content: const Text(
          'This phone will stop sending to it until you pair again. '
          'Your history stays.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Forget')),
        ],
      ),
    );
    if (ok == true) await ref.read(dongleProvider.notifier).forget();
  }

  Future<void> _confirmClear(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear history?'),
        content: const Text('Deletes everything except pinned items.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Clear')),
        ],
      ),
    );
    if (ok == true) await ref.read(historyProvider.notifier).clearUnpinned();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(dongleProvider);
    final dongle = ref.read(dongleProvider.notifier);
    final connected = s.connection == DongleConnection.connected;

    final connectionText = switch (s.connection) {
      DongleConnection.bluetoothOff => 'Bluetooth is off',
      DongleConnection.searching => 'Searching…',
      DongleConnection.connecting => 'Connecting…',
      DongleConnection.connected => 'Connected',
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(s.name),
        actions: [
          IconButton(
            tooltip: 'Ping (control write)',
            onPressed: connected ? dongle.ping : null,
            icon: const Icon(Icons.network_ping),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: Icon(
                connected ? Icons.bluetooth_connected : Icons.bluetooth_searching,
                color: connected ? Colors.green : null,
              ),
              title: Text(connectionText),
              subtitle: Text(s.status?.toString() ?? '—'),
              trailing: connected
                  ? null
                  : TextButton(onPressed: dongle.reconnect, child: const Text('Retry')),
            ),
          ),
          Card(
            child: ListTile(
              leading: Icon(
                s.paired ? Icons.lock : Icons.lock_open,
                color: s.paired ? Colors.green : Colors.orange,
              ),
              title: Text(s.paired ? 'Paired' : 'Not paired'),
              subtitle: Text(
                s.paired
                    ? 'Clipboard is end-to-end encrypted'
                    : s.pairing?.state == PairState.windowOpen
                    ? 'Pairing window is open'
                    : 'Pair once to send encrypted text',
              ),
              trailing: s.paired
                  ? TextButton(
                      onPressed: () => _confirmForget(context, ref),
                      child: const Text('Forget'),
                    )
                  : FilledButton(
                      onPressed: connected && !s.checkingPairing
                          ? () => runPairingFlow(context, ref)
                          : null,
                      child: const Text('Pair'),
                    ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.delete_sweep_outlined),
              title: const Text('Clear history'),
              subtitle: const Text('Keeps pinned items'),
              onTap: () => _confirmClear(context, ref),
            ),
          ),
          const SizedBox(height: 16),
          Text('Log', style: Theme.of(context).textTheme.titleSmall),
          const Divider(),
          for (final line in s.log)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(line, style: const TextStyle(fontFamily: 'Menlo', fontSize: 12)),
            ),
        ],
      ),
    );
  }
}
