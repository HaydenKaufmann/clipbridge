import 'package:flutter/material.dart';

import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import 'apps.dart';
import 'home_model.dart';

/// A tile's menu: open, its sizes and widgets, edit, share, remove.
class TileMenu extends StatelessWidget {
  final AppSpec app;
  final HomeTile tile;
  final bool editingHome;
  final VoidCallback onOpen;
  final VoidCallback? onEditPage;
  final VoidCallback onEditHome;
  final void Function(TileSize size, String? widget) onResize;
  final VoidCallback? onRemove;
  final VoidCallback? onDeleteApp;

  /// Exports the app as a file; null for apps that aren't yours to share.
  final VoidCallback? onShare;

  const TileMenu({
    super.key,
    required this.app,
    required this.tile,
    required this.editingHome,
    required this.onOpen,
    required this.onEditPage,
    required this.onEditHome,
    required this.onResize,
    required this.onRemove,
    required this.onDeleteApp,
    this.onShare,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    void then(VoidCallback f) {
      Navigator.pop(context);
      f();
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(app.name.toUpperCase(), style: CbType.heading(context, 16, scheme.onSurface)),
            const SizedBox(height: 12),
            const SectionLabel('Size'),
            const SizedBox(height: 8),
            SizeRow(
              label: 'Icon',
              sizes: const [TileSize.icon],
              selected: tile.isIcon ? TileSize.icon : null,
              onPick: (s) => then(() => onResize(s, null)),
            ),
            for (final w in app.widgets)
              SizeRow(
                label: w.name,
                description: w.description,
                sizes: w.sizes,
                selected: tile.widget == w.id ? tile.size : null,
                onPick: (s) => then(() => onResize(s, w.id)),
              ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.open_in_full),
              title: const Text('Open'),
              onTap: () => then(onOpen),
            ),
            if (onEditPage case final edit?)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit this app\'s page'),
                onTap: () => then(edit),
              ),
            if (onShare case final share?)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.ios_share),
                title: const Text('Share app'),
                subtitle: const Text('as a file for another layout or phone'),
                onTap: () => then(share),
              ),
            if (!editingHome)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.dashboard_customize_outlined),
                title: const Text('Edit Home Screen'),
                onTap: () => then(onEditHome),
              ),
            if (onRemove case final remove?)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.remove_circle_outline),
                title: const Text('Remove from Home'),
                subtitle: const Text('the app stays; add it back with +'),
                onTap: () => then(remove),
              ),
            if (onDeleteApp case final delete?)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.delete_outline, color: scheme.error),
                title: Text(
                  app.kind == AppKind.extension ? 'Uninstall' : 'Delete app',
                  style: TextStyle(color: scheme.error),
                ),
                onTap: () => then(delete),
              ),
          ],
        ),
      ),
    );
  }
}

class SizeRow extends StatelessWidget {
  final String label;
  final String? description;
  final List<TileSize> sizes;
  final TileSize? selected;
  final void Function(TileSize) onPick;

  const SizeRow({
    super.key,
    required this.label,
    this.description,
    required this.sizes,
    required this.selected,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: CbType.mono(13, scheme.onSurface, weight: FontWeight.w700)),
                if (description case final d?)
                  Text(d, style: CbType.mono(11, scheme.onSurfaceVariant)),
              ],
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final s in sizes)
                SizeChip(size: s, selected: s == selected, onTap: () => onPick(s)),
            ],
          ),
        ],
      ),
    );
  }
}

/// A size as a little picture of its cells, e.g. 4x2 as a wide block.
class SizeChip extends StatelessWidget {
  final TileSize size;
  final bool selected;
  final VoidCallback onTap;

  const SizeChip({super.key, required this.size, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const cell = 7.0;
    return Semantics(
      button: true,
      selected: selected,
      label: size == TileSize.icon ? 'icon' : '${size.w} by ${size.h}',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer : CbColors.card(scheme),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: selected ? scheme.primary : scheme.outlineVariant),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: size.w * cell + (size.w - 1),
                height: size.h * cell + (size.h - 1),
                decoration: BoxDecoration(
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
              const SizedBox(height: 3),
              Text(size.label, style: CbType.mono(9, scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }
}
