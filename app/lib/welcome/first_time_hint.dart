import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/cb_theme.dart';
import 'welcome.dart';
import 'welcome_art.dart';

/// [child] with a one-off hint card along the bottom, until it's dismissed.
class FirstTimeHint extends StatelessWidget {
  final String id;
  final String title;
  final String text;
  final Widget child;

  const FirstTimeHint({
    super.key,
    required this.id,
    required this.title,
    required this.text,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(child: child),
      HintOverlay(id: id, title: title, text: text),
    ],
  );
}

/// The hint card itself, positioned along the bottom of a [Stack]; nothing
/// once hint [id] has been dismissed.
class HintOverlay extends ConsumerWidget {
  final String id;
  final String title;
  final String text;

  const HintOverlay({super.key, required this.id, required this.title, required this.text});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seen = ref.watch(hintsSeenProvider).value;
    // Positioned even when hidden: a plain child would size the Stack it's in.
    if (seen == null || seen.contains(id)) {
      return const Positioned(left: 0, top: 0, child: SizedBox.shrink());
    }
    final scheme = Theme.of(context).colorScheme;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Positioned(
      left: 16,
      right: 16,
      bottom: 16 + bottom,
      child: Animated(
        duration: const Duration(milliseconds: 450),
        builder: (context, t) {
          final p = Curves.easeOutBack.transform(t);
          return Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, 40 * (1 - p)),
              child: child(context, ref, scheme),
            ),
          );
        },
      ),
    );
  }

  Widget child(BuildContext context, WidgetRef ref, ColorScheme scheme) => Semantics(
    container: true,
    liveRegion: true,
    child: Material(
      color: CbColors.raised(scheme),
      elevation: 6,
      shadowColor: Colors.black54,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: scheme.primary),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.lightbulb_outline, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(child: Text(title, style: CbType.heading(context, 13, scheme.onSurface))),
              ],
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                text,
                style: CbType.mono(12, scheme.onSurfaceVariant).copyWith(height: 1.4),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(88, 44)),
                onPressed: () => ref.read(hintsSeenProvider.notifier).dismiss(id),
                child: const Text('got it'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
