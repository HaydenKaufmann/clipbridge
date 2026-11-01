import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/dongle_controller.dart';
import 'life_splash.dart';

/// Shows the Game of Life splash, then fades to [child].
class SplashGate extends ConsumerStatefulWidget {
  final Widget child;

  const SplashGate({super.key, required this.child});

  @override
  ConsumerState<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends ConsumerState<SplashGate> {
  bool _done = false;

  @override
  void initState() {
    super.initState();
    // Start looking for the dongle now, so the splash doesn't delay connecting.
    ref.read(dongleProvider);
  }

  @override
  Widget build(BuildContext context) {
    // Respect iOS "Reduce Motion": go straight to the app.
    if (MediaQuery.of(context).disableAnimations) return widget.child;

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      switchInCurve: Curves.easeOut,
      child: _done
          ? KeyedSubtree(key: const ValueKey('app'), child: widget.child)
          : LifeSplash(
              key: const ValueKey('splash'),
              credit: 'Hayden Kaufmann',
              onDone: () => setState(() => _done = true),
            ),
    );
  }
}
