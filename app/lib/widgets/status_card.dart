import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/clipbridge_device.dart';
import '../state/dongle_controller.dart';
import '../theme/cb_theme.dart';
import 'pairing_flow.dart';

enum StatusTone { ready, waiting, attention }

/// What the status card says for a connection state.
class StatusSummary {
  final String title;
  final String detail;
  final StatusTone tone;
  final bool offerPairing;

  const StatusSummary(this.title, this.detail, this.tone, {this.offerPairing = false});
}

StatusSummary statusSummary(DongleState s) => switch (s) {
  DongleState(connection: DongleConnection.bluetoothOff) => const StatusSummary(
    'BLUETOOTH OFF',
    'turn on bluetooth to connect',
    StatusTone.attention,
  ),
  DongleState(connection: DongleConnection.searching) => const StatusSummary(
    'SEARCHING…',
    'looking for your dongle',
    StatusTone.waiting,
  ),
  DongleState(connection: DongleConnection.connecting) || DongleState(checkingPairing: true) =>
    const StatusSummary('CONNECTING…', 'checking the pairing', StatusTone.waiting),
  DongleState(paired: false) => const StatusSummary(
    'NOT PAIRED',
    'pair once to send encrypted',
    StatusTone.attention,
    offerPairing: true,
  ),
  DongleState(status: DeviceStatus(usbConnected: false)) => const StatusSummary(
    'READY · NO COMPUTER',
    'plug the dongle into a computer',
    StatusTone.attention,
  ),
  DongleState(status: DeviceStatus(clipboardMode: true)) => const StatusSummary(
    'READY · ENCRYPTED',
    '→ computer clipboard',
    StatusTone.ready,
  ),
  _ => const StatusSummary('READY · ENCRYPTED', '→ types on computer', StatusTone.ready),
};

/// The tappable status strip at the top of the Clipboard tab.
class StatusCard extends ConsumerWidget {
  final VoidCallback onOpenDetails;

  const StatusCard({super.key, required this.onOpenDetails});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final summary = statusSummary(ref.watch(dongleProvider));
    final tone = switch (summary.tone) {
      StatusTone.ready => scheme.primary,
      StatusTone.waiting => scheme.outline,
      StatusTone.attention => scheme.tertiary,
    };

    return Semantics(
      button: true,
      label: '${summary.title}, ${summary.detail}. Opens dongle details.',
      excludeSemantics: !summary.offerPairing,
      child: Material(
        color: CbColors.card(scheme),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: tone),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onOpenDetails,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: tone,
                    borderRadius: BorderRadius.circular(2),
                    boxShadow: summary.tone == StatusTone.ready ? CbColors.glow(scheme) : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        summary.title,
                        style: CbType.mono(14, scheme.onSurface, weight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(summary.detail, style: CbType.mono(12, scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
                if (summary.offerPairing)
                  FilledButton(
                    onPressed: () => runPairingFlow(context, ref),
                    child: const Text('PAIR'),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Text('details ›', style: CbType.mono(12, scheme.primary)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
