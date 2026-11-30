import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/cb_theme.dart';
import '../workspace/role_colors.dart';
import 'apps.dart';
import 'home_model.dart';
import 'home_grid.dart';
import 'tile_menu.dart';

sealed class AddChoice {
  const AddChoice();
}

class AddTile extends AddChoice {
  final HomeTile tile;
  const AddTile(this.tile);
}

class NewApp extends AddChoice {
  const NewApp();
}

/// "+" in wiggle mode: every app, its icon and its widgets in each size,
/// and making a new app.
class AddSheet extends ConsumerWidget {
  final HomeSpec home;

  const AddSheet({super.key, required this.home});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final apps = ref.watch(appCatalogProvider).all.where((a) => a.onHome).toList();
    return FractionallySizedBox(
      heightFactor: 0.85,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        children: [
          Text('ADD TO HOME', style: CbType.heading(context, 16, scheme.onSurface)),
          const SizedBox(height: 4),
          Text(
            'Icons open the app. Widgets work right on the home screen.',
            style: CbType.mono(12, scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          for (final app in apps) ...[
            Row(
              children: [
                SizedBox(
                  width: 36,
                  height: 36,
                  child: AppIcon(app: app, size: 36, color: roleColors(scheme, app.accent)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    app.name,
                    style: CbType.mono(14, scheme.onSurface, weight: FontWeight.w700),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, AddTile(HomeTile.icon(app.id))),
                  child: Text(home.hasIcon(app.id) ? 'add icon again' : 'add icon'),
                ),
              ],
            ),
            for (final w in app.widgets)
              Padding(
                padding: const EdgeInsets.only(left: 48, top: 6),
                child: SizeRow(
                  label: w.name,
                  description: w.description,
                  sizes: w.sizes,
                  selected: null,
                  onPick: (s) => Navigator.pop(context, AddTile(HomeTile.widget(app.id, w.id, s))),
                ),
              ),
            const Divider(height: 20),
          ],
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => Navigator.pop(context, const NewApp()),
            icon: const Icon(Icons.add_box_outlined),
            label: const Text('make your own app'),
          ),
          const SizedBox(height: 8),
          Text(
            'More apps and widgets are in the Store.',
            textAlign: TextAlign.center,
            style: CbType.mono(12, scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
