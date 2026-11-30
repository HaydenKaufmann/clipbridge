import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/dongle_controller.dart';
import '../../theme/cb_theme.dart';
import '../../widgets/cb_widgets.dart';
import 'block_feedback.dart';
import 'clipboard_actions.dart';

/// Runs a clipboard action and shows what came of it.
Future<void> _report(BuildContext context, Future<String?> action) async {
  final message = await action;
  if (message != null && context.mounted) showBlockNotice(context, message);
}

/// The big glowing SEND CLIPBOARD button; shows the transfer's progress.
class SendClipboardButton extends ConsumerWidget {
  const SendClipboardButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = ref.watch(clipboardActionsProvider);
    final progress = ref.watch(dongleProvider.select((s) => s.progress));
    // Without a dongle it looks as off as the buttons beside it: no fill, no glow.
    final canSend = ref.watch(dongleProvider.select((s) => s.canSend));
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'Sends whatever your phone last copied',
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          boxShadow: busy || !canSend ? null : CbColors.glow(scheme, blur: 18),
        ),
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(54),
            textStyle: CbType.button(16),
          ),
          onPressed: busy || !canSend
              ? null
              : () => _report(context, ref.read(clipboardActionsProvider.notifier).sendClipboard()),
          icon: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.content_paste_go),
          // A short word when narrow (a 2×1 widget), never a cut-off one.
          label: LayoutBuilder(
            builder: (context, box) {
              final sending = progress != null && progress < 1;
              final pct = sending ? '${(progress * 100).round()}%' : '';
              final full = sending ? 'SENDING $pct' : 'SEND CLIPBOARD';
              final painter = TextPainter(
                text: TextSpan(text: full, style: DefaultTextStyle.of(context).style),
                textDirection: TextDirection.ltr,
                maxLines: 1,
                textScaler: MediaQuery.textScalerOf(context),
              )..layout();
              final fits = painter.width <= box.maxWidth;
              painter.dispose();
              return Text(
                fits ? full : (sending ? pct : 'SEND'),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A thin bar showing a transfer to the dongle; nothing when there isn't one.
class TransferProgressBar extends ConsumerWidget {
  const TransferProgressBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(dongleProvider.select((s) => s.progress));
    if (progress == null) return const SizedBox.shrink();
    return LinearProgressIndicator(
      value: progress > 0 ? progress : null,
      minHeight: 3,
      backgroundColor: Theme.of(context).colorScheme.outlineVariant,
    );
  }
}

/// Copies the computer's clipboard onto this phone: a square icon button,
/// or with [labeled], a full-width GET button.
class FetchClipboardButton extends ConsumerWidget {
  final double size;
  final bool labeled;

  const FetchClipboardButton({super.key, this.size = 54, this.labeled = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = ref.watch(clipboardActionsProvider);
    void fetch() =>
        _report(context, ref.read(clipboardActionsProvider.notifier).fetchFromComputer());
    if (labeled) {
      return _LabeledButton(
        tooltip: 'Get your computer\'s clipboard',
        icon: Icons.download_outlined,
        // Half a row wide, beside WRITE: the short word fits the pixel type.
        label: 'GET',
        onPressed: busy ? null : fetch,
      );
    }
    return SizedBox.square(
      dimension: size,
      child: SquareIconButton(
        tooltip: 'Get your computer\'s clipboard',
        onPressed: busy
            ? null
            : () =>
                  _report(context, ref.read(clipboardActionsProvider.notifier).fetchFromComputer()),
        child: const Icon(Icons.download_outlined),
      ),
    );
  }
}

/// Type something in a sheet and send it: a square icon button, or with
/// [labeled], a full-width WRITE button.
class ComposeButton extends ConsumerWidget {
  final double size;
  final bool labeled;

  const ComposeButton({super.key, this.size = 54, this.labeled = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = ref.watch(clipboardActionsProvider);
    if (labeled) {
      return _LabeledButton(
        tooltip: 'Type something to send',
        icon: Icons.edit_outlined,
        label: 'WRITE',
        onPressed: busy ? null : () => composeAndSend(context, ref),
      );
    }
    return SizedBox.square(
      dimension: size,
      child: SquareIconButton(
        tooltip: 'Type something to send',
        onPressed: busy ? null : () => composeAndSend(context, ref),
        child: const Icon(Icons.edit_outlined),
      ),
    );
  }
}

/// GET and WRITE when they're two or more columns wide: outlined,
/// under the filled SEND CLIPBOARD, in the same heading type.
class _LabeledButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  const _LabeledButton({
    required this.tooltip,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        textStyle: CbType.button(13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      onPressed: onPressed,
      icon: Icon(icon),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
  );
}

/// Opens the "type something to send" sheet and sends what's typed.
Future<void> composeAndSend(BuildContext context, WidgetRef ref) async {
  final controller = TextEditingController();
  final text = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(ctx).viewInsets.bottom + 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionLabel('Type something to send'),
          const SizedBox(height: 8),
          TextField(
            controller: controller,
            autofocus: true,
            minLines: 3,
            maxLines: 8,
            decoration: const InputDecoration(hintText: 'it goes straight to your computer'),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('SEND'),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
  if (text != null && context.mounted) {
    await _report(context, ref.read(clipboardActionsProvider.notifier).send(text));
  }
}

/// SEND CLIPBOARD with the get and compose buttons beside it, as on the clipboard screen.
class ClipboardActionRow extends StatelessWidget {
  const ClipboardActionRow({super.key});

  @override
  Widget build(BuildContext context) => const Row(
    children: [
      Expanded(child: SendClipboardButton()),
      SizedBox(width: 10),
      FetchClipboardButton(),
      SizedBox(width: 10),
      ComposeButton(),
    ],
  );
}
