import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/dongle_controller.dart';

/// Walks the user through pairing: instructions, code comparison, BOOT confirm.
/// Returns true if pairing completed.
Future<bool> runPairingFlow(BuildContext context, WidgetRef ref) async {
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
  if (go != true || !context.mounted) return false;

  final dongle = ref.read(dongleProvider.notifier);
  final messenger = ScaffoldMessenger.of(context);
  try {
    final (session, code) = await dongle.beginPairing();
    if (!context.mounted) return false;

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
              style: Theme.of(ctx).textTheme.displayMedium
                  ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            const SizedBox(height: 16),
            const Text(
              'Your computer should show the same code. If it matches, '
              'press BOOT once on the dongle (its light is solid now), then tap Codes match.',
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Don\'t match')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Codes match')),
        ],
      ),
    );
    if (match != true) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Pairing cancelled. The dongle gives up on its own after a minute.'),
        ),
      );
      return false;
    }

    if (!context.mounted) return false;
    // Keep a spinner up while waiting for the BOOT press.
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 20),
              Expanded(child: Text('Press BOOT once on the dongle…')),
            ],
          ),
        ),
      ),
    );
    try {
      await dongle.finishPairing(session);
    } finally {
      if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    }
    messenger.showSnackBar(const SnackBar(content: Text('Paired. Your clipboard is encrypted.')));
    return true;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('$e')));
    return false;
  }
}
