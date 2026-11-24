import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/dongle_controller.dart';
import '../../theme/cb_theme.dart';

/// A card with [message] while no paired dongle is connected; nothing otherwise.
class NotConnectedNotice extends ConsumerWidget {
  final String message;
  final EdgeInsets padding;

  const NotConnectedNotice({
    super.key,
    required this.message,
    this.padding = const EdgeInsets.fromLTRB(20, 0, 20, 10),
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(dongleProvider.select((s) => s.canSend))) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: padding,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: CbColors.card(scheme),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.tertiary),
        ),
        child: Text(message, style: CbType.mono(13, scheme.onSurface)),
      ),
    );
  }
}
