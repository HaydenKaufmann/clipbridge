import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/dongle_controller.dart';
import '../state/incoming_text_controller.dart';
import '../theme/cb_theme.dart';

/// Shows text shared to ClipBridge (share sheet, Shortcuts) on its way to the
/// computer, in a banner over [child]. Also checks for new text whenever the
/// app comes back to the foreground, which is how the share extension's text
/// arrives.
class IncomingTextHost extends ConsumerStatefulWidget {
  final Widget child;

  const IncomingTextHost({super.key, required this.child});

  @override
  ConsumerState<IncomingTextHost> createState() => _IncomingTextHostState();
}

class _IncomingTextHostState extends ConsumerState<IncomingTextHost> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(ref.read(incomingTextProvider.notifier).check()),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final incoming = ref.watch(incomingTextProvider);
    return Stack(
      children: [
        widget.child,
        if (incoming != null)
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: IncomingTextBanner(incoming: incoming),
              ),
            ),
          ),
      ],
    );
  }
}

class IncomingTextBanner extends ConsumerWidget {
  final IncomingSend incoming;

  const IncomingTextBanner({super.key, required this.incoming});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final dongle = ref.watch(dongleProvider);
    final controller = ref.read(incomingTextProvider.notifier);
    final toClipboard = dongle.status?.clipboardMode ?? false;

    final (title, tone) = switch (incoming.phase) {
      IncomingPhase.waiting => (
        'CONNECTING TO ${dongle.targetName.toUpperCase()}…',
        scheme.onSurfaceVariant,
      ),
      IncomingPhase.sending => (toClipboard ? 'SENDING…' : 'TYPING…', scheme.onSurfaceVariant),
      IncomingPhase.sent => (
        toClipboard ? 'ON YOUR COMPUTER\'S CLIPBOARD' : 'TYPED ON YOUR COMPUTER',
        scheme.primary,
      ),
      IncomingPhase.failed => ('NOT SENT', scheme.tertiary),
    };

    return Semantics(
      liveRegion: true,
      container: true,
      child: Material(
        color: CbColors.card(scheme),
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: tone),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: CbType.mono(13, scheme.onSurface, weight: FontWeight.w700),
                    ),
                  ),
                  if (incoming.busy)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          value: incoming.phase == IncomingPhase.sending ? dongle.progress : null,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                incoming.text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: CbType.mono(12, scheme.onSurfaceVariant),
              ),
              if (incoming.error case final error?) ...[
                const SizedBox(height: 6),
                Text(error, style: CbType.mono(12, scheme.tertiary)),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (!incoming.busy)
                    TextButton(
                      onPressed: incoming.kept ? null : () => unawaited(controller.keep()),
                      child: Text(incoming.kept ? 'IN HISTORY' : 'KEEP IN HISTORY'),
                    ),
                  if (incoming.phase == IncomingPhase.failed)
                    TextButton(onPressed: controller.retry, child: const Text('retry')),
                  if (incoming.phase != IncomingPhase.sending)
                    TextButton(
                      onPressed: controller.dismiss,
                      child: Text(incoming.phase == IncomingPhase.waiting ? 'CANCEL' : 'DONE'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
