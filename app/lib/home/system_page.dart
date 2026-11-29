import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../store/store_screen.dart';
import '../theme/cb_theme.dart';
import '../widgets/fit_text.dart';
import '../workspace/role_colors.dart';
import 'app_screen.dart';
import 'apps.dart';
import 'home_grid.dart';
import 'home_model.dart';

/// The fixed page before the first home page: an icon per system app (see
/// [systemPageApps]), in the home grid's geometry and looking just like the
/// icons on the home pages. A tap opens the app, and that's all it does.
class SystemPage extends StatelessWidget {
  final TileGeometry geo;
  final AppCatalog apps;

  const SystemPage({super.key, required this.geo, required this.apps});

  @override
  Widget build(BuildContext context) {
    final tiles = [
      for (final id in systemPageApps)
        if (apps[id] != null) HomeTile(id: 'system-$id', app: id),
    ];
    final packed = HomeGrid.pack(tiles);
    return Stack(
      children: [
        for (final p in packed.placed)
          if (apps[p.tile.app] case final app?)
            if (geo.box(p.col, p.row, p.tile.size) case final box)
              // The tile and its label, one target, as on the home pages.
              Positioned(
                left: box.left,
                top: box.top,
                width: box.width,
                height: box.height + TileGeometry.labelGap + TileGeometry.labelHeight,
                child: _LaunchTile(app: app, geo: geo),
              ),
      ],
    );
  }
}

class _LaunchTile extends ConsumerWidget {
  final AppSpec app;
  final TileGeometry geo;

  const _LaunchTile({required this.app, required this.geo});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final color = roleColors(scheme, app.accent);
    final updates = app.id == AppIds.store ? ref.watch(storeUpdatesProvider).length : 0;
    return Semantics(
      button: true,
      label: updates > 0 ? '${app.name}, $updates updates' : app.name,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          unawaited(openApp(context, app.id, from: globalRectOf(context)));
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Center(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AppIcon(app: app, size: geo.icon, color: color),
                    if (updates > 0)
                      Positioned(
                        right: -6,
                        top: -6,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: scheme.error,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '$updates',
                            style: CbType.mono(11, scheme.onError, weight: FontWeight.w700),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: TileGeometry.labelGap),
            SizedBox(
              height: TileGeometry.labelHeight,
              child: // As on iOS, a name may use the whole cell, gaps included,
                  // and shrinks a little before it's cut off.
                  OverflowBox(
                    minWidth: 0,
                    maxWidth: geo.cellW - 4,
                    child: FitText(
                      app.name,
                      textAlign: TextAlign.center,
                      minSize: 9,
                      style: CbType.mono(10, scheme.onSurface, weight: FontWeight.w500),
                    ),
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
