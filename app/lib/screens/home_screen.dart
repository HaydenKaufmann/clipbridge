import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pasteboard/pasteboard.dart';

import '../ble/clipbridge_device.dart';
import '../history/clip_entry.dart';
import '../media/image_prep.dart';
import '../state/dongle_controller.dart';
import '../state/history_controller.dart';
import '../widgets/pairing_flow.dart';
import 'device_screen.dart';
import 'remote_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _search = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _snack(String msg, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), action: action));
  }

  String _errorText(Object e) => switch (e) {
    ArgumentError(:final message) => '$message',
    StateError() => 'Not connected to a paired dongle. Saved to history.',
    ClipBridgeWriteException(:final message) => message,
    _ => '$e',
  };

  Future<void> _send(String text) async {
    if (text.trim().isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await ref.read(historyProvider.notifier).send(text);
      final toClipboard = ref.read(dongleProvider).status?.clipboardMode ?? false;
      _snack(toClipboard ? 'Copied to your computer\'s clipboard' : 'Typed on your computer');
    } catch (e) {
      _snack(_errorText(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendClipboard() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (text.isNotEmpty) {
      await _send(text);
      return;
    }
    final image = await Pasteboard.image;
    if (image == null || image.isEmpty) {
      _snack('Your phone\'s clipboard is empty. Copy some text or an image first.');
      return;
    }
    await _sendImage(image);
  }

  /// Images aren't kept in history; they go straight to the computer.
  Future<void> _sendImage(Uint8List encoded) async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      final prepared = await prepareImage(encoded);
      await ref.read(dongleProvider.notifier).sendPayload(prepared.mime, prepared.bytes);
      _snack('Image (${prepared.width}×${prepared.height}) copied to your computer\'s clipboard');
    } catch (e) {
      _snack(_errorText(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _compose() async {
    final controller = TextEditingController();
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              minLines: 3,
              maxLines: 8,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'Type something to send',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, controller.text),
              icon: const Icon(Icons.send),
              label: const Text('Send'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (text != null) await _send(text);
  }

  Future<void> _delete(ClipEntry e) async {
    await ref.read(historyProvider.notifier).delete(e);
    _snack(
      'Deleted',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => ref.read(historyProvider.notifier).restore(e),
      ),
    );
  }

  Future<void> _showActions(ClipEntry e) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.keyboard),
              title: const Text('Type on computer'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_send(e.text));
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Copy to phone clipboard'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(Clipboard.setData(ClipboardData(text: e.text)));
                _snack('Copied');
              },
            ),
            ListTile(
              leading: Icon(e.pinned ? Icons.push_pin_outlined : Icons.push_pin),
              title: Text(e.pinned ? 'Unpin' : 'Pin'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(ref.read(historyProvider.notifier).setPinned(e, !e.pinned));
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_delete(e));
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dongle = ref.watch(dongleProvider);
    final history = ref.watch(historyProvider);
    final searching = ref.watch(searchQueryProvider).isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('ClipBridge'),
        actions: [
          IconButton(
            tooltip: 'Trackpad and keyboard',
            icon: const Icon(Icons.mouse),
            onPressed: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const RemoteScreen())),
          ),
          IconButton(
            tooltip: 'Device details',
            icon: const Icon(Icons.usb),
            onPressed: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const DeviceScreen())),
          ),
        ],
      ),
      body: Column(
        children: [
          _ConnectionBanner(state: dongle),
          if (dongle.progress != null)
            LinearProgressIndicator(value: dongle.progress! > 0 ? dongle.progress : null),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: SearchBar(
              controller: _search,
              hintText: 'Search history',
              leading: const Icon(Icons.search),
              trailing: [
                if (searching)
                  IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _search.clear();
                      ref.read(searchQueryProvider.notifier).set('');
                    },
                  ),
              ],
              onChanged: ref.read(searchQueryProvider.notifier).set,
              elevation: const WidgetStatePropertyAll(0),
            ),
          ),
          Expanded(
            child: history.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Couldn\'t load history: $e')),
              data: (entries) => entries.isEmpty
                  ? _EmptyHistory(searching: searching)
                  : _HistoryList(
                      entries: entries,
                      showSections: !searching,
                      onTap: (e) => _send(e.text),
                      onLongPress: _showActions,
                      onPin: (e) => ref.read(historyProvider.notifier).setPinned(e, !e.pinned),
                      onDelete: _delete,
                    ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: _sending ? null : _sendClipboard,
                  icon: _sending
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.content_paste_go),
                  label: Text(
                    dongle.progress != null && dongle.progress! < 1
                        ? 'Sending ${(dongle.progress! * 100).round()}%'
                        : 'Send clipboard',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'Type something',
                style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
                onPressed: _sending ? null : _compose,
                icon: const Icon(Icons.edit),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConnectionBanner extends ConsumerWidget {
  final DongleState state;
  const _ConnectionBanner({required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, color, text, action) = switch (state) {
      DongleState(connection: DongleConnection.bluetoothOff) => (
        Icons.bluetooth_disabled,
        scheme.error,
        'Bluetooth is off',
        null,
      ),
      DongleState(connection: DongleConnection.searching) => (
        Icons.bluetooth_searching,
        scheme.outline,
        'Looking for your dongle…',
        null,
      ),
      DongleState(connection: DongleConnection.connecting) || DongleState(checkingPairing: true) =>
        (Icons.bluetooth_searching, scheme.outline, 'Connecting…', null),
      DongleState(paired: false) => (
        Icons.lock_open,
        Colors.orange,
        'Connected, not paired',
        TextButton(onPressed: () => runPairingFlow(context, ref), child: const Text('Pair')),
      ),
      DongleState(status: DeviceStatus(usbConnected: false)) => (
        Icons.usb_off,
        Colors.orange,
        'Ready, but the dongle isn\'t plugged into a computer',
        null,
      ),
      DongleState(status: DeviceStatus(clipboardMode: true)) => (
        Icons.content_paste,
        Colors.green,
        'Ready · sends to computer clipboard',
        null,
      ),
      _ => (Icons.keyboard, Colors.green, 'Ready · types on computer', null),
    };
    return Material(
      color: color.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 10),
            Expanded(child: Text(text)),
            ?action,
          ],
        ),
      ),
    );
  }
}

class _EmptyHistory extends StatelessWidget {
  final bool searching;
  const _EmptyHistory({required this.searching});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          searching
              ? 'Nothing matches.'
              : 'Copy text or an image on your phone, then tap Send clipboard.\n'
                    'Text you send shows up here.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).colorScheme.outline),
        ),
      ),
    );
  }
}

class _HistoryList extends StatelessWidget {
  final List<ClipEntry> entries;
  final bool showSections;
  final void Function(ClipEntry) onTap;
  final void Function(ClipEntry) onLongPress;
  final void Function(ClipEntry) onPin;
  final void Function(ClipEntry) onDelete;

  const _HistoryList({
    required this.entries,
    required this.showSections,
    required this.onTap,
    required this.onLongPress,
    required this.onPin,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    String? section;
    for (final e in entries) {
      final s = e.pinned ? 'Pinned' : 'Recent';
      if (showSections && s != section) {
        section = s;
        items.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(s, style: Theme.of(context).textTheme.labelLarge),
          ),
        );
      }
      items.add(
        _ClipTile(
          entry: e,
          onTap: () => onTap(e),
          onLongPress: () => onLongPress(e),
          onPin: () => onPin(e),
          onDelete: () => onDelete(e),
        ),
      );
    }
    return ListView(padding: const EdgeInsets.only(bottom: 8), children: items);
  }
}

class _ClipTile extends StatelessWidget {
  final ClipEntry entry;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onPin;
  final VoidCallback onDelete;

  const _ClipTile({
    required this.entry,
    required this.onTap,
    required this.onLongPress,
    required this.onPin,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final sent = entry.sendCount == 0
        ? 'not sent'
        : entry.sendCount == 1
        ? 'sent once'
        : 'sent ${entry.sendCount}×';
    return Dismissible(
      key: ValueKey(entry.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        color: Theme.of(context).colorScheme.errorContainer,
        child: const Icon(Icons.delete_outline),
      ),
      onDismissed: (_) => onDelete(),
      child: ListTile(
        title: Text(
          entry.text.trim().replaceAll(RegExp(r'\s+'), ' '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text('${_relative(entry.lastUsedAt)} · $sent'),
        trailing: IconButton(
          tooltip: entry.pinned ? 'Unpin' : 'Pin',
          icon: Icon(entry.pinned ? Icons.push_pin : Icons.push_pin_outlined),
          onPressed: onPin,
        ),
        onTap: onTap,
        onLongPress: onLongPress,
      ),
    );
  }

  static String _relative(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    if (d.inDays < 7) return '${d.inDays} d ago';
    return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  }
}
