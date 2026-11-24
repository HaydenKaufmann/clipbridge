import 'package:flutter/material.dart';

import '../ble/dongle_version.dart';
import '../theme/cb_theme.dart';
import 'cb_widgets.dart';

/// Title and what to do for a mismatch.
(String, String) _wording(VersionCheck check, String dongle) => switch (check) {
  VersionCheck.updateDongle => (
    'UPDATE THE DONGLE FIRMWARE',
    '$dongle runs firmware that\'s too old for this app, so they can\'t pair or talk '
        'securely. Flash the latest firmware (cd firmware && ./flash.sh, or a release '
        'build), then plug it back in. You may need to pair again afterwards.',
  ),
  VersionCheck.updateApp => (
    'UPDATE THE APP',
    '$dongle runs newer firmware than this app understands. Install the latest '
        'ClipBridge app, then connect again.',
  ),
  VersionCheck.ok => ('UP TO DATE', 'This app and $dongle work together.'),
};

List<(String, String)> _versionRows(DongleVersion v) => [
  ('dongle firmware', v.firmwareLabel),
  ('dongle protocol', '${v.protocol}'),
  ('app protocol', '${DongleVersion.appProtocol}'),
];

/// Shown instead of the pairing flow when the dongle and this app can't work together.
class VersionMismatchScreen extends StatelessWidget {
  final VersionCheck check;
  final DongleVersion version;
  final String dongleName;

  const VersionMismatchScreen({
    super.key,
    required this.check,
    required this.version,
    required this.dongleName,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (title, body) = _wording(check, dongleName);
    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'UPDATE NEEDED',
                leading: SquareIconButton(
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Icon(Icons.arrow_back),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  children: [
                    Icon(
                      check == VersionCheck.updateApp
                          ? Icons.system_update_outlined
                          : Icons.memory_outlined,
                      size: 48,
                      color: scheme.tertiary,
                    ),
                    const SizedBox(height: 16),
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: CbType.heading(context, 18, scheme.onSurface),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(body, style: CbType.mono(13, scheme.onSurface).copyWith(height: 1.5)),
                    const SizedBox(height: 18),
                    _VersionTable(rows: _versionRows(version)),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('BACK TO DONGLES'),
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

Future<void> showVersionMismatch(
  BuildContext context, {
  required VersionCheck check,
  required DongleVersion version,
  required String dongleName,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => VersionMismatchScreen(check: check, version: version, dongleName: dongleName),
  ),
);

/// Takes the pairing card's place on the dongle screen while there's a mismatch.
class VersionMismatchCard extends StatelessWidget {
  final VersionCheck check;
  final DongleVersion version;
  final String dongleName;

  const VersionMismatchCard({
    super.key,
    required this.check,
    required this.version,
    required this.dongleName,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (title, _) = _wording(check, dongleName);
    return Semantics(
      container: true,
      label: 'Update needed',
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: CbColors.card(scheme),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.tertiary),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: CbType.mono(13, scheme.tertiary, weight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              check == VersionCheck.updateApp
                  ? 'This dongle needs a newer ClipBridge app.'
                  : 'This dongle\'s firmware is too old to pair with this app.',
              style: CbType.mono(13, scheme.onSurface).copyWith(height: 1.45),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => showVersionMismatch(
                context,
                check: check,
                version: version,
                dongleName: dongleName,
              ),
              child: const Text('what to do'),
            ),
          ],
        ),
      ),
    );
  }
}

class _VersionTable extends StatelessWidget {
  final List<(String, String)> rows;

  const _VersionTable({required this.rows});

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
      child: Column(
        children: [
          for (final (k, v) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Text(k, style: CbType.mono(12, scheme.onSurfaceVariant)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      v,
                      textAlign: TextAlign.end,
                      style: CbType.mono(12, scheme.onSurface),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
