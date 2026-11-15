import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/cb_theme.dart';

/// The first-run walkthrough: the current step, or null when it isn't showing.
/// Shown once on first launch; the Clipboard help sheet can replay it.
final walkthroughProvider = NotifierProvider<Walkthrough, int?>(Walkthrough.new);

class Walkthrough extends Notifier<int?> {
  static const seenKey = 'walkthrough_seen_v1';

  static const steps = [
    'Copy anything on your phone, then tap SEND CLIPBOARD. Text and images both work.',
    'Everything you send lands in history. Tap an item to send it again; save the ones you reuse to the LIBRARY.',
    'LIBRARY keeps named text, shortcuts and macros. REMOTE is a trackpad and keyboard. DONGLE goes back to your dongles. Hold a tab to change its page.',
  ];

  @override
  int? build() {
    unawaited(_startIfUnseen());
    return null;
  }

  Future<void> _startIfUnseen() async {
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool(seenKey) ?? false) && ref.mounted) state = 0;
  }

  void start() => state = 0;

  void next() {
    final s = state;
    if (s == null) return;
    if (s + 1 < steps.length) {
      state = s + 1;
    } else {
      finish();
    }
  }

  void finish() {
    state = null;
    unawaited(SharedPreferences.getInstance().then((p) => p.setBool(seenKey, true)));
  }
}

/// Where each step's card sits, measured up from the bottom of the shell body.
const _stepBottom = [82.0, 260.0, 8.0];

/// The coach-mark card for the current step; doesn't block the screen behind it.
class WalkthroughCard extends ConsumerWidget {
  const WalkthroughCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final step = ref.watch(walkthroughProvider);
    if (step == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final walk = ref.read(walkthroughProvider.notifier);
    final last = step == Walkthrough.steps.length - 1;
    final dark = scheme.brightness == Brightness.dark;

    return Positioned(
      left: 20,
      right: 20,
      bottom: _stepBottom[step],
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'Getting started, step ${step + 1} of ${Walkthrough.steps.length}',
        child: Material(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(8),
          elevation: 8,
          shadowColor: Colors.black,
          shape: dark
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: BorderSide(color: scheme.primary),
                )
              : null,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'GETTING STARTED · ${step + 1}/${Walkthrough.steps.length}',
                        style: CbType.heading(context, 12, scheme.onInverseSurface),
                      ),
                    ),
                    for (var i = 0; i < Walkthrough.steps.length; i++)
                      Container(
                        width: 8,
                        height: 8,
                        margin: const EdgeInsets.only(left: 4),
                        decoration: BoxDecoration(
                          color: i == step ? scheme.inversePrimary : scheme.outline,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  Walkthrough.steps[step],
                  style: CbType.mono(13, scheme.onInverseSurface).copyWith(height: 1.45),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (!last)
                      TextButton(
                        style: TextButton.styleFrom(foregroundColor: scheme.outlineVariant),
                        onPressed: walk.finish,
                        child: const Text('Skip'),
                      ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: dark ? scheme.primary : scheme.inversePrimary,
                        foregroundColor: dark ? scheme.onPrimary : scheme.onPrimaryContainer,
                        minimumSize: const Size(64, 40),
                        textStyle: const TextStyle(
                          fontFamily: CbFonts.mono,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      onPressed: walk.next,
                      child: Text(last ? 'Got it' : 'Next →'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
