import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/known_dongle.dart';
import '../state/dongle_controller.dart';
import '../theme/cb_theme.dart';
import 'cb_widgets.dart';
import 'pairing_flow.dart';

/// Short "seen …" text for a dongle that isn't connected.
String lastSeen(DateTime? t) {
  if (t == null) return 'not seen yet';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'seen just now';
  if (d.inHours < 1) return 'seen ${d.inMinutes} min ago';
  if (d.inDays < 1) return 'seen ${d.inHours} h ago';
  return 'seen ${d.inDays} d ago';
}

/// The paired dongles: tap one to use it, ⋯ to rename or forget it.
class DongleList extends ConsumerWidget {
  const DongleList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(dongleProvider);
    final scheme = Theme.of(context).colorScheme;
    final connectedId = s.device?.device.remoteId.str;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: SectionLabel('Your dongles')),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: scheme.primary,
                textStyle: const TextStyle(
                  fontFamily: CbFonts.mono,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: () => pairAnotherDongle(context, ref),
              child: const Text('+ pair another'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (s.known.isEmpty)
          Text(
            'none paired yet · pair below to add one',
            style: CbType.mono(12, scheme.onSurfaceVariant),
          ),
        for (final d in s.known)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _DongleRow(
              dongle: d,
              connected: d.id == connectedId && s.connection == DongleConnection.connected,
              target: d.id == s.targetId,
              searching: d.id == s.targetId && s.connection != DongleConnection.connected,
            ),
          ),
      ],
    );
  }
}

class _DongleRow extends ConsumerWidget {
  final KnownDongle dongle;
  final bool connected;
  final bool target;
  final bool searching;

  const _DongleRow({
    required this.dongle,
    required this.connected,
    required this.target,
    required this.searching,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final (label, tone) = connected
        ? ('IN USE', scheme.primary)
        : searching
        ? ('LOOKING…', scheme.outline)
        : (lastSeen(dongle.lastConnected), scheme.onSurfaceVariant);

    return Material(
      color: connected ? CbColors.raised(scheme) : CbColors.card(scheme),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: connected ? scheme.primary : CbColors.grid(scheme)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: connected ? null : () => ref.read(dongleProvider.notifier).switchTo(dongle.id),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 0, 6),
          child: Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: connected ? scheme.primary : Colors.transparent,
                  border: Border.all(color: connected ? scheme.primary : scheme.outline),
                  borderRadius: BorderRadius.circular(2),
                  boxShadow: connected ? CbColors.glow(scheme) : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  hint: connected ? null : 'Double tap to use this dongle',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        dongle.name,
                        style: CbType.mono(14, scheme.onSurface, weight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        label,
                        style: CbType.mono(11, tone, weight: connected ? FontWeight.w700 : null),
                      ),
                    ],
                  ),
                ),
              ),
              if (!connected && !target)
                Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: Text('use ›', style: CbType.mono(12, scheme.primary)),
                ),
              IconButton(
                tooltip: 'Rename or forget ${dongle.name}',
                icon: Icon(Icons.more_horiz, color: scheme.onSurfaceVariant),
                onPressed: () => _actions(context, ref),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _actions(BuildContext context, WidgetRef ref) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(renameDongle(context, ref, dongle));
              },
            ),
            ListTile(
              leading: Icon(Icons.link_off, color: Theme.of(ctx).colorScheme.error),
              title: const Text('Forget'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(confirmForgetDongle(context, ref, dongle));
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for a new name; the dongle advertises it too if it's connected.
Future<void> renameDongle(BuildContext context, WidgetRef ref, KnownDongle d) async {
  final controller = TextEditingController(text: d.name);
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialog) {
        final bytes = utf8.encode(controller.text.trim()).length;
        return AlertDialog(
          title: const Text('RENAME DONGLE'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  hintText: 'e.g. Work Mac',
                  counterText: '$bytes/${KnownDongle.maxNameBytes}',
                ),
                onChanged: (_) => setDialog(() {}),
                onSubmitted: (v) => Navigator.pop(ctx, v),
              ),
              const SizedBox(height: 8),
              Text(
                'The dongle shows this name too, once it\'s connected.',
                style: CbType.mono(12, Theme.of(ctx).colorScheme.onSurfaceVariant),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: KnownDongle.cleanName(controller.text) == null
                  ? null
                  : () => Navigator.pop(ctx, controller.text),
              child: const Text('SAVE'),
            ),
          ],
        );
      },
    ),
  );
  if (name != null) await ref.read(dongleProvider.notifier).rename(d, name);
}

Future<void> confirmForgetDongle(BuildContext context, WidgetRef ref, KnownDongle d) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('FORGET ${d.name.toUpperCase()}?'),
      content: const Text(
        'This phone will stop sending to it until you pair again. Your history stays.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
            foregroundColor: Theme.of(ctx).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('FORGET'),
        ),
      ],
    ),
  );
  if (ok == true) await ref.read(dongleProvider.notifier).forgetDongle(d);
}

/// Picks which paired dongle to send to (from the status card).
Future<void> showDongleSwitcher(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => Consumer(
      builder: (ctx, ref, _) {
        final s = ref.watch(dongleProvider);
        final scheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('SEND TO', style: CbType.pixel(16, scheme.onSurface)),
                const SizedBox(height: 12),
                for (final d in s.known)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      d.id == s.targetId ? Icons.radio_button_checked : Icons.radio_button_off,
                    ),
                    title: Text(d.name, style: CbType.mono(14, scheme.onSurface)),
                    subtitle: Text(
                      d.id == s.device?.device.remoteId.str ? 'in use' : lastSeen(d.lastConnected),
                      style: CbType.mono(12, scheme.onSurfaceVariant),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      unawaited(ref.read(dongleProvider.notifier).switchTo(d.id));
                    },
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// Finds a dongle that isn't paired yet, connects to it and runs the pairing.
/// If pairing doesn't finish, goes back to the dongle that was in use.
Future<void> pairAnotherDongle(BuildContext context, WidgetRef ref) async {
  final picked = await showModalBottomSheet<NearbyDongle>(
    context: context,
    builder: (_) => const _NearbySheet(),
  );
  if (picked == null || !context.mounted) return;

  final dongle = ref.read(dongleProvider.notifier);
  final messenger = ScaffoldMessenger.of(context);
  final previous = ref.read(dongleProvider).targetId;
  await dongle.switchTo(picked.id);

  // Wait for the connection and the pairing check (switching may restart a scan).
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  bool ready() {
    final s = ref.read(dongleProvider);
    return s.device?.device.remoteId.str == picked.id && !s.checkingPairing;
  }

  while (!ready() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  if (!context.mounted) return;
  if (!ready()) {
    messenger.showSnackBar(
      SnackBar(content: Text('Couldn\'t connect to ${picked.advertisedName}.')),
    );
    if (previous != null) await dongle.switchTo(previous);
    return;
  }
  if (ref.read(dongleProvider).paired) return; // already paired with this phone
  final ok = await runPairingFlow(context, ref);
  if (!ok && previous != null) await dongle.switchTo(previous);
}

class _NearbySheet extends ConsumerStatefulWidget {
  const _NearbySheet();

  @override
  ConsumerState<_NearbySheet> createState() => _NearbySheetState();
}

class _NearbySheetState extends ConsumerState<_NearbySheet> {
  List<NearbyDongle>? _found;

  @override
  void initState() {
    super.initState();
    unawaited(_scan());
  }

  Future<void> _scan() async {
    setState(() => _found = null);
    final found = await ref.read(dongleProvider.notifier).scanNearby();
    if (mounted) setState(() => _found = found);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final known = {for (final d in ref.watch(dongleProvider).known) d.id};
    final strangers = _found?.where((d) => !known.contains(d.id)).toList();

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('PAIR ANOTHER DONGLE', style: CbType.pixel(16, scheme.onSurface)),
            const SizedBox(height: 8),
            Text(
              'Plug it into a computer. New dongles show up as ClipBridge-XXXX.',
              style: CbType.mono(12, scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            if (strangers == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (strangers.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text('No new dongles in range.', style: CbType.mono(13, scheme.onSurface)),
              )
            else
              for (final d in strangers)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.usb_rounded, color: scheme.primary),
                  title: Text(d.advertisedName, style: CbType.mono(14, scheme.onSurface)),
                  subtitle: Text(
                    d.rssi > -60 ? 'close by' : 'in range',
                    style: CbType.mono(12, scheme.onSurfaceVariant),
                  ),
                  trailing: Text('pair ›', style: CbType.mono(12, scheme.primary)),
                  onTap: () => Navigator.pop(context, d),
                ),
            if (strangers != null) ...[
              const SizedBox(height: 8),
              OutlinedButton(onPressed: _scan, child: const Text('scan again')),
            ],
          ],
        ),
      ),
    );
  }
}
