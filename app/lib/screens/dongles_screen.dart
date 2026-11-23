import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/clipbridge_device.dart';
import '../state/dongle_controller.dart';
import '../state/history_controller.dart';
import '../theme/cb_theme.dart';
import 'firmware_update_screen.dart';
import '../widgets/cb_widgets.dart';
import '../widgets/dongle_list.dart';
import '../widgets/pairing_flow.dart';
import '../widgets/version_mismatch.dart';
import '../workspace/edit/layouts_screen.dart';

/// The Dongles app: the dongles to pick from, then the connected one's
/// status, pairing and recent activity. The Dongles app, and the dongle bar
/// at the top of the home screen, come here.
class DonglesScreen extends ConsumerWidget {
  const DonglesScreen({super.key});

  Future<void> _confirmForget(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('FORGET THIS DONGLE?'),
        content: const Text(
          'This phone will stop sending to it until you pair again. '
          'Your history stays.',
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
    if (ok == true) await ref.read(dongleProvider.notifier).forget();
  }

  Future<void> _confirmClear(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('CLEAR HISTORY?'),
        content: const Text('Deletes everything in history. The library isn\'t touched.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('CLEAR')),
        ],
      ),
    );
    if (ok == true) await ref.read(historyProvider.notifier).clear();
  }

  void _showHelp(BuildContext context) => showHelpSheet(
    context,
    title: 'DONGLES',
    tips: const [
      (
        Icons.usb_rounded,
        'Plug the dongle into the computer you want to send to. It shows up as a keyboard.',
      ),
      (
        Icons.content_paste,
        'Run the ClipBridge agent on the computer to paste into its clipboard (and send images). Without it, text is typed.',
      ),
      (
        Icons.lock_outline,
        'Pairing swaps keys once, confirmed with the BOOT button. Only this phone and that dongle can read what you send.',
      ),
      (
        Icons.devices_other,
        'Tap a dongle to connect; a new one is paired first. Several? Pair each once and name them with ⋯. The app connects to one at a time.',
      ),
      (
        Icons.home_outlined,
        'Once connected, you\'re back on the home screen. The bar at its top shows the dongle in use; tap it to switch.',
      ),
      (
        Icons.dashboard_customize_outlined,
        'The layouts button (top right) holds your home screens and their themes. Each dongle can use its own: ⋯ beside it, then Layout.',
      ),
      (
        Icons.refresh,
        'Stuck searching? Unplug the dongle and plug it back in; the app reconnects on its own.',
      ),
    ],
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(dongleProvider);
    final scheme = Theme.of(context).colorScheme;
    // Once a paired dongle is ready, go back to the home screen.
    ref.listen(dongleProvider.select((s) => s.canSend), (was, now) {
      if (now && was == false && (ModalRoute.of(context)?.isCurrent ?? false)) {
        unawaited(Navigator.of(context).maybePop());
      }
    });

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'CLIPBRIDGE',
                showMark: true,
                actions: [
                  SquareIconButton(
                    tooltip: 'Layouts and themes',
                    onPressed: () => openLayouts(context),
                    child: const Icon(Icons.dashboard_customize_outlined),
                  ),
                  HelpButton(onPressed: () => _showHelp(context)),
                ],
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  children: [
                    const DongleList(),
                    const SizedBox(height: 18),
                    const SectionLabel('Connection'),
                    const SizedBox(height: 8),
                    _ConnectionCard(state: s),
                    if (s.device != null) ...[
                      const SizedBox(height: 14),
                      if ((s.mismatch, s.version) case (final check?, final version?))
                        VersionMismatchCard(check: check, version: version, dongleName: s.name)
                      else
                        _PairingCard(state: s, onForget: () => _confirmForget(context, ref)),
                    ],
                    if (s.paired && s.canUpdateFirmware) ...[
                      const SizedBox(height: 14),
                      Tooltip(
                        message: 'Install new firmware on this dongle over Bluetooth',
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                          onPressed: () => openFirmwareUpdate(context),
                          icon: const Icon(Icons.system_update_alt, size: 18),
                          label: const Text('update firmware'),
                        ),
                      ),
                    ] else if (s.paired && s.version != null) ...[
                      const SizedBox(height: 14),
                      Text(
                        'To update this dongle from the app, flash it over USB once '
                        '(firmware/flash.sh). After that, updates come over Bluetooth.',
                        style: CbType.mono(12, scheme.onSurfaceVariant).copyWith(height: 1.4),
                      ),
                    ],
                    const SizedBox(height: 18),
                    _RecentActivity(log: s.log),
                    const SizedBox(height: 14),
                    Material(
                      color: CbColors.card(scheme),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: BorderSide(color: scheme.outlineVariant),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _confirmClear(context, ref),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 48),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'clear history (library stays)',
                            style: CbType.mono(13, scheme.error),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Center(
                      child: TextButton(
                        style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
                        onPressed: () => showLicensePage(
                          context: context,
                          applicationName: 'ClipBridge',
                          applicationIcon: const Padding(
                            padding: EdgeInsets.all(12),
                            child: GliderMark(size: 36),
                          ),
                        ),
                        child: const Text('open-source licences'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConnectionCard extends ConsumerWidget {
  final DongleState state;

  const _ConnectionCard({required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final s = state;
    final connected = s.connection == DongleConnection.connected;
    final (label, tone) = switch (s.connection) {
      DongleConnection.bluetoothOff => ('BLUETOOTH OFF', scheme.tertiary),
      DongleConnection.searching => ('SEARCHING', scheme.outline),
      DongleConnection.connecting => ('CONNECTING', scheme.outline),
      DongleConnection.connected => ('CONNECTED', scheme.primary),
    };
    final status = s.status;
    final rows = [
      ('computer', status == null ? '—' : (status.usbConnected ? 'plugged in' : 'not plugged in')),
      ('mode', status == null ? '—' : (status.clipboardMode ? 'clipboard · agent on' : 'typing')),
      ('encryption', s.paired ? 'x25519 + aes-256-gcm' : 'off until paired'),
      if (s.version case final v?) ('firmware', v.firmwareLabel),
      if (status != null && status.error != 0) ('last error', status.errorName),
    ];

    return Semantics(
      container: true,
      label: 'Connection',
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: CbColors.card(scheme),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: connected ? scheme.primary : scheme.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: tone,
                    borderRadius: BorderRadius.circular(2),
                    boxShadow: connected ? CbColors.glow(scheme) : null,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    s.name.toLowerCase(),
                    style: CbType.mono(15, scheme.onSurface, weight: FontWeight.w700),
                  ),
                ),
                Text(label, style: CbType.mono(12, tone, weight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 10),
            for (final (k, v) in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Text(k, style: CbType.mono(13, scheme.onSurfaceVariant)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        v,
                        textAlign: TextAlign.end,
                        style: CbType.mono(13, scheme.onSurface),
                      ),
                    ),
                  ],
                ),
              ),
            if (!connected) ...[
              const SizedBox(height: 4),
              Tooltip(
                message: 'Scan for the dongle again now',
                child: OutlinedButton(
                  onPressed: ref.read(dongleProvider.notifier).reconnect,
                  child: const Text('try again'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PairingCard extends ConsumerWidget {
  final DongleState state;
  final VoidCallback onForget;

  const _PairingCard({required this.state, required this.onForget});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final s = state;
    final canPair = s.connection == DongleConnection.connected && !s.checkingPairing;
    final text = s.paired
        ? 'Paired with this phone. Only this phone and this dongle hold the key.'
        : s.pairing?.state == PairState.windowOpen
        ? 'The dongle\'s pairing window is open.'
        : 'Not paired yet. Pair once and everything you send is encrypted.';

    return Semantics(
      container: true,
      label: 'Pairing',
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: CbColors.card(scheme),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SectionLabel('Pairing'),
            const SizedBox(height: 10),
            Text(text, style: CbType.mono(13, scheme.onSurface).copyWith(height: 1.45)),
            const SizedBox(height: 12),
            if (s.paired)
              Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: 'Swap keys with the dongle again',
                      child: OutlinedButton(
                        onPressed: canPair ? () => runPairingFlow(context, ref) : null,
                        child: const Text('pair again'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Tooltip(
                      message: 'Stop sending to this dongle',
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: scheme.error,
                          side: BorderSide(color: scheme.error),
                        ),
                        onPressed: onForget,
                        child: const Text('forget dongle'),
                      ),
                    ),
                  ),
                ],
              )
            else
              FilledButton(
                onPressed: canPair ? () => runPairingFlow(context, ref) : null,
                child: const Text('PAIR'),
              ),
          ],
        ),
      ),
    );
  }
}

class _RecentActivity extends StatelessWidget {
  final List<String> log;

  const _RecentActivity({required this.log});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: SectionLabel('Recent activity')),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: scheme.primary,
                textStyle: const TextStyle(
                  fontFamily: CbFonts.mono,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: () =>
                  Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => const LogScreen())),
              child: const Text('full log ›'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        _LogBox(lines: log.take(3).toList(), empty: 'nothing yet'),
      ],
    );
  }
}

class _LogBox extends StatelessWidget {
  final List<String> lines;
  final String empty;

  const _LogBox({required this.lines, required this.empty});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: CbColors.inset(scheme),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: lines.isEmpty
          ? Text(empty, style: CbType.mono(12, scheme.onSurfaceVariant))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final line in lines) _LogLine(line)],
            ),
    );
  }
}

/// A log line is "HH:MM:SS  message"; the time is drawn dimmer.
class _LogLine extends StatelessWidget {
  final String line;

  const _LogLine(this.line);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final gap = line.indexOf('  ');
    final (time, msg) = gap > 0 ? (line.substring(0, gap), line.substring(gap + 2)) : ('', line);
    final good = msg.startsWith('Paired');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (time.isNotEmpty) ...[
            Text(time, style: CbType.mono(12, scheme.onSurfaceVariant)),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Text(
              msg,
              style: CbType.mono(
                12,
                good ? scheme.primary : scheme.onSurface,
                weight: good ? FontWeight.w700 : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The whole connection log, plus a ping for checking the link.
class LogScreen extends ConsumerWidget {
  const LogScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(dongleProvider);
    final connected = s.connection == DongleConnection.connected;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScreenHeader(
              title: 'LOG',
              leading: SquareIconButton(
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).pop(),
                child: const Icon(Icons.arrow_back),
              ),
              actions: [
                SquareIconButton(
                  tooltip: connected ? 'Ping the dongle' : 'Ping (connect first)',
                  onPressed: connected ? ref.read(dongleProvider.notifier).ping : null,
                  child: Icon(
                    Icons.network_ping,
                    color: connected ? scheme.primary : scheme.outlineVariant,
                  ),
                ),
              ],
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: _LogBox(lines: s.log, empty: 'nothing logged yet'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
