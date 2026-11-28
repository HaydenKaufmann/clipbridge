import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/dongle_version.dart';
import '../ble/known_dongle.dart';
import '../state/dongle_controller.dart';
import '../state/layout_controller.dart';
import '../theme/cb_theme.dart';
import '../workspace/edit/layouts_screen.dart';
import 'cb_widgets.dart';
import 'pairing_flow.dart';
import 'version_mismatch.dart';

/// Short "seen …" text for a dongle that isn't connected.
String lastSeen(DateTime? t) {
  if (t == null) return 'not seen yet';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'seen just now';
  if (d.inHours < 1) return 'seen ${d.inMinutes} min ago';
  if (d.inDays < 1) return 'seen ${d.inHours} h ago';
  return 'seen ${d.inDays} d ago';
}

/// The dongles the app opens on: paired ones, then new ones in range. Tap one to
/// connect to it (pairing first if it's new); ⋯ renames or forgets a paired one.
class DongleList extends ConsumerStatefulWidget {
  const DongleList({super.key});

  @override
  ConsumerState<DongleList> createState() => _DongleListState();
}

class _DongleListState extends ConsumerState<DongleList> {
  List<NearbyDongle> _found = const [];
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    unawaited(_scan());
  }

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    var found = const <NearbyDongle>[];
    try {
      found = await ref.read(dongleProvider.notifier).scanNearby();
    } on Object catch (e) {
      // Bluetooth is off or not allowed; the connection card says so.
      debugPrint('Scan for nearby dongles failed: $e');
    }
    if (mounted) {
      setState(() {
        _found = found;
        _scanning = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(dongleProvider);
    final layouts = ref.watch(layoutsProvider).value;
    final scheme = Theme.of(context).colorScheme;
    final connected = s.connection == DongleConnection.connected ? s.device?.device : null;
    final connectedId = connected?.remoteId.str;
    final inRange = {for (final d in _found) d.id};
    final knownIds = {for (final d in s.known) d.id};
    final strangers = [
      // A connected dongle doesn't advertise, so it won't be in the scan.
      if (connected != null && !knownIds.contains(connectedId))
        NearbyDongle(
          id: connectedId!,
          advertisedName: connected.platformName.isEmpty ? 'ClipBridge' : connected.platformName,
          rssi: 0,
        ),
      for (final d in _found)
        if (!knownIds.contains(d.id) && d.id != connectedId) d,
    ];

    // Adds the firmware version, when known, to a row's label.
    String withFirmware(String label, String? fw) => fw == null ? label : '$label · $fw';

    (String, Color, String?)? mismatch() => switch (s.mismatch) {
      VersionCheck.updateDongle => ('UPDATE FIRMWARE', scheme.tertiary, 'why ›'),
      VersionCheck.updateApp => ('UPDATE THE APP', scheme.tertiary, 'why ›'),
      _ => null,
    };

    (String, Color, String?) known(KnownDongle d) {
      if (d.id == connectedId) {
        if (s.checkingPairing) return ('CHECKING PAIRING…', scheme.outline, null);
        if (mismatch() case (final label, final tone, final action)) {
          return (withFirmware(label, s.version?.firmwareLabel), tone, action);
        }
        final fw = s.version?.firmware ?? d.firmware;
        if (s.paired) return (withFirmware('IN USE', fw), scheme.primary, 'open ›');
        return (withFirmware('CONNECTED · NOT PAIRED', fw), scheme.tertiary, 'pair ›');
      }
      if (d.id == s.targetId) return ('LOOKING…', scheme.outline, null);
      if (inRange.contains(d.id)) {
        return (withFirmware('in range', d.firmware), scheme.onSurfaceVariant, 'use ›');
      }
      return (
        withFirmware(lastSeen(d.lastConnected), d.firmware),
        scheme.onSurfaceVariant,
        'use ›',
      );
    }

    (String, Color, String?) stranger(NearbyDongle d) {
      if (d.id == connectedId) {
        if (s.checkingPairing) return ('CHECKING PAIRING…', scheme.outline, null);
        if (mismatch() case (final label, final tone, final action)) {
          return (withFirmware(label, s.version?.firmwareLabel), tone, action);
        }
        return (
          withFirmware('CONNECTED · NOT PAIRED', s.version?.firmware),
          scheme.tertiary,
          'pair ›',
        );
      }
      if (d.id == s.targetId) return ('CONNECTING…', scheme.outline, null);
      return (d.rssi > -60 ? 'close by' : 'in range', scheme.onSurfaceVariant, 'pair ›');
    }

    void tap(String id, String name) {
      if (id == connectedId && s.mismatch != null) {
        unawaited(
          showVersionMismatch(context, check: s.mismatch!, version: s.version!, dongleName: name),
        );
      } else if (id == connectedId && s.paired) {
        // In use already: back to the home screen.
        unawaited(Navigator.of(context).maybePop());
      } else {
        unawaited(useDongle(context, ref, id, name));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Paired'),
        const SizedBox(height: 8),
        if (s.known.isEmpty)
          const BlockCard(
            child: TipRow(
              Icons.link_off,
              'None yet. Pair one from Nearby below: it takes a code and a press of its BOOT button.',
            ),
          ),
        for (final d in s.known)
          if (known(d) case (final label, final tone, final action))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _DongleRow(
                name: d.name,
                label: label,
                layout: switch (layouts?.assignments[d.id]) {
                  final id? => layouts!.byId(id)?.layout.name,
                  null => null,
                },
                tone: tone,
                connected: d.id == connectedId,
                action: action,
                onTap: () => tap(d.id, d.name),
                onMore: () => _dongleActions(context, ref, d),
              ),
            ),
        const SizedBox(height: 18),
        Row(
          children: [
            const Expanded(child: SectionLabel('Nearby')),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: scheme.primary,
                textStyle: const TextStyle(
                  fontFamily: CbFonts.mono,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: _scanning ? null : _scan,
              child: Text(_scanning ? 'scanning…' : 'scan again'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (strangers.isEmpty)
          BlockCard(
            child: _scanning
                ? const TipRow(Icons.bluetooth_searching, 'Looking for dongles in range…')
                : const Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TipRow(Icons.usb, 'Plug the dongle into a computer (any USB port).'),
                      TipRow(Icons.near_me_outlined, 'Keep your phone within a few metres of it.'),
                      TipRow(
                        Icons.refresh,
                        'Still nothing? Unplug it, plug it back in, then scan again.',
                      ),
                    ],
                  ),
          ),
        for (final d in strangers)
          if (stranger(d) case (final label, final tone, final action))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _DongleRow(
                name: d.advertisedName,
                label: label,
                tone: tone,
                connected: d.id == connectedId,
                action: action,
                onTap: () => tap(d.id, d.advertisedName),
              ),
            ),
      ],
    );
  }
}

class _DongleRow extends StatelessWidget {
  final String name;
  final String label;
  final Color tone;
  final bool connected;

  /// The dongle's own layout, if it has one (null: the default).
  final String? layout;

  /// What a tap does, e.g. "use ›"; null while there's nothing to do but wait.
  final String? action;
  final VoidCallback onTap;

  /// Rename or forget; only for paired dongles.
  final VoidCallback? onMore;

  const _DongleRow({
    required this.name,
    required this.label,
    required this.tone,
    required this.connected,
    this.layout,
    required this.action,
    required this.onTap,
    this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final action = this.action;
    final onMore = this.onMore;

    return Material(
      color: connected ? CbColors.raised(scheme) : CbColors.card(scheme),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: connected ? scheme.primary : CbColors.grid(scheme)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: action == null ? null : onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 6, onMore == null ? 12 : 0, 6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: connected ? tone : Colors.transparent,
                    border: Border.all(color: connected ? tone : scheme.outline),
                    borderRadius: BorderRadius.circular(2),
                    boxShadow: connected && tone == scheme.primary ? CbColors.glow(scheme) : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Semantics(
                    hint: action == null ? null : 'Double tap to ${action.replaceAll(' ›', '')}',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: CbType.mono(14, scheme.onSurface, weight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          label,
                          style: CbType.mono(11, tone, weight: connected ? FontWeight.w700 : null),
                        ),
                        if (layout case final l?)
                          Text('layout: $l', style: CbType.mono(11, scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ),
                if (action != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: Text(action, style: CbType.mono(12, scheme.primary)),
                  ),
                if (onMore != null)
                  IconButton(
                    tooltip: 'Rename, layout or forget $name',
                    icon: Icon(Icons.more_horiz, color: scheme.onSurfaceVariant),
                    onPressed: onMore,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _dongleActions(BuildContext context, WidgetRef ref, KnownDongle d) async {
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
              unawaited(renameDongle(context, ref, d));
            },
          ),
          ListTile(
            leading: const Icon(Icons.dashboard_customize_outlined),
            title: const Text('Layout'),
            subtitle: const Text('which pages and theme this dongle uses'),
            onTap: () {
              Navigator.pop(ctx);
              unawaited(pickLayoutFor(context, ref, d));
            },
          ),
          ListTile(
            leading: Icon(Icons.link_off, color: Theme.of(ctx).colorScheme.error),
            title: const Text('Forget'),
            onTap: () {
              Navigator.pop(ctx);
              unawaited(confirmForgetDongle(context, ref, d));
            },
          ),
        ],
      ),
    ),
  );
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

/// Picks which paired dongle to send to (from the status card). With
/// [onManage], a last row opens the full Dongles screen.
Future<void> showDongleSwitcher(BuildContext context, WidgetRef ref, {VoidCallback? onManage}) {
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
                Text('SEND TO', style: CbType.heading(context, 16, scheme.onSurface)),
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
                if (onManage != null) ...[
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.settings_bluetooth),
                    title: Text('Manage dongles', style: CbType.mono(14, scheme.onSurface)),
                    subtitle: Text(
                      'pair, rename, update firmware',
                      style: CbType.mono(12, scheme.onSurfaceVariant),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.pop(ctx);
                      onManage();
                    },
                  ),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// Connects to dongle [id] and runs the pairing if this phone hasn't paired with it.
/// Once it's paired, Dongles goes back to the home screen. If a new dongle doesn't connect or
/// pair, goes back to the one that was in use.
Future<void> useDongle(BuildContext context, WidgetRef ref, String id, String name) async {
  final dongle = ref.read(dongleProvider.notifier);
  final messenger = ScaffoldMessenger.of(context);
  final before = ref.read(dongleProvider);
  final isNew = !before.known.any((d) => d.id == id);
  final previous = before.targetId == id ? null : before.targetId;
  await dongle.switchTo(id);

  // Wait for the connection and the pairing check (switching may restart a scan).
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  bool ready() {
    final s = ref.read(dongleProvider);
    return s.device?.device.remoteId.str == id && !s.checkingPairing;
  }

  while (!ready() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  if (!context.mounted) return;
  if (!ready()) {
    if (!isNew) {
      // A paired dongle: keep looking for it in the background.
      messenger.showSnackBar(SnackBar(content: Text('Still looking for $name. Is it plugged in?')));
      return;
    }
    messenger.showSnackBar(SnackBar(content: Text('Couldn\'t connect to $name.')));
    if (previous != null) await dongle.switchTo(previous);
    return;
  }
  final s = ref.read(dongleProvider);
  if ((s.mismatch, s.version) case (final check?, final version?)) {
    // Pairing would only fail: say what needs updating instead.
    await showVersionMismatch(context, check: check, version: version, dongleName: name);
    if (isNew && previous != null) await dongle.switchTo(previous);
    return;
  }
  if (s.paired) return;
  final ok = await runPairingFlow(context, ref);
  if (!ok && isNew && previous != null) await dongle.switchTo(previous);
}
