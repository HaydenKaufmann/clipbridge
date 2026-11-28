import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../store/store_screen.dart';
import '../theme/cb_theme.dart';
import '../workspace/role_colors.dart';
import 'app_screen.dart';
import 'apps.dart';
import 'home_grid.dart';
import 'home_model.dart';
import 'pixel_icons.dart';

/// How big each system app's tile is: together they fill the page.
const _sizes = {
  AppIds.store: TileSize.medium,
  AppIds.dongles: TileSize.wide4,
  AppIds.settings: TileSize.medium,
};

/// The fixed page before the first home page: a big launcher tile per system
/// app (see [systemPageApps]), in the home grid's geometry. Each is the app's
/// icon, large and centred; a tap opens the app, and that's all it does.
class SystemPage extends StatelessWidget {
  final TileGeometry geo;
  final AppCatalog apps;

  const SystemPage({super.key, required this.geo, required this.apps});

  @override
  Widget build(BuildContext context) {
    final tiles = [
      for (final id in systemPageApps)
        if (apps[id] != null)
          HomeTile(id: 'system-$id', app: id, widget: 'launch', size: _sizes[id] ?? TileSize.wide4),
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
                child: _LaunchTile(app: app),
              ),
      ],
    );
  }
}

class _LaunchTile extends ConsumerWidget {
  final AppSpec app;

  const _LaunchTile({required this.app});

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
              child: LayoutBuilder(
                builder: (context, box) => Container(
                  decoration: BoxDecoration(
                    color: color.container,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: color.main, width: 1.5),
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      PixelIcon(
                        app.icon,
                        size: (box.maxHeight * 0.5).clamp(24.0, 64.0),
                        color: color.onContainer,
                      ),
                      if (updates > 0)
                        Positioned(
                          right: 10,
                          top: 10,
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: scheme.error,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '$updates',
                              style: CbType.mono(12, scheme.onError, weight: FontWeight.w700),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: TileGeometry.labelGap),
            SizedBox(
              height: TileGeometry.labelHeight,
              child: Text(
                app.name,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: CbType.mono(10, scheme.onSurface, weight: FontWeight.w500),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
