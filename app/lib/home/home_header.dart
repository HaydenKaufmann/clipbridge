import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/dongle_controller.dart';
import '../theme/cb_theme.dart';
import '../widgets/dongle_list.dart';
import '../widgets/status_card.dart';
import 'app_screen.dart';
import 'app_widgets.dart';
import 'apps.dart';

/// The button at the top of the home screen and of apps: which dongle
/// is connected and how. Tap to switch dongles (or, with one, open Dongles).
class DongleHeader extends ConsumerWidget {
  static const height = 52.0;

  /// Shown on the right, e.g. the home screen's edit buttons.
  final List<Widget> trailing;

  const DongleHeader({super.key, this.trailing = const []});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final s = ref.watch(dongleProvider);
    final summary = statusSummary(s);
    final tone = toneColor(scheme, summary.tone);
    final none = s.known.isEmpty;
    final name = none ? 'NO DONGLE' : s.name.toUpperCase();
    final state = none ? 'tap to pair one' : summary.title.toLowerCase();

    final several = s.known.length > 1;
    void manage() => unawaited(openApp(context, AppIds.dongles));
    void open() =>
        several ? unawaited(showDongleSwitcher(context, ref, onManage: manage)) : manage();

    return SizedBox(
      height: height,
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              // A button, not a caption: it's how you reach your dongles. A
              // full 44 pt tall, since the Row would let it shrink to its text.
              child: SizedBox(
                height: 44,
                child: Semantics(
                  button: true,
                  label: '$name, $state. ${several ? 'Switch dongle' : 'Open dongles'}.',
                  excludeSemantics: true,
                  // No card around it: a status line, not another tile
                  // competing with the grid. The tap target stays full size.
                  child: Material(
                    type: MaterialType.transparency,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: open,
                      onLongPress: manage,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Row(
                          children: [
                            StatusDot(color: tone, glow: summary.tone == StatusTone.ready, size: 8),
                            const SizedBox(width: 10),
                            // Name and state share the room; the chevron stays at the edge.
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: CbType.heading(context, 12, scheme.onSurface),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      state,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: CbType.mono(11, tone),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              several ? Icons.unfold_more : Icons.chevron_right,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          ...trailing,
          if (trailing.isNotEmpty) const SizedBox(width: 12),
        ],
      ),
    );
  }
}

/// The bar at the bottom of an app: swipe up on it, or tap it, to go home.
/// [back] says it returns somewhere else (the welcome checklist) instead.
class HomePill extends StatelessWidget {
  final VoidCallback onHome;
  final bool back;

  const HomePill({super.key, required this.onHome, this.back = false});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: back ? 'Back' : 'Home',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onHome,
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) < -150) onHome();
        },
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 44,
            child: Center(
              // Not a copy of the system's home bar: a small pixel tab.
              child: Container(
                padding: const EdgeInsets.fromLTRB(10, 3, 12, 3),
                decoration: BoxDecoration(
                  color: CbColors.card(scheme),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      back ? Icons.keyboard_arrow_left : Icons.keyboard_arrow_up,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      back ? 'BACK' : 'HOME',
                      style: CbType.heading(context, 10, scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
