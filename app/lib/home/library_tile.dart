import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../library/library_item.dart';
import '../state/library_controller.dart';
import '../theme/cb_theme.dart';
import '../workspace/modules/library_list.dart';
import 'app_screen.dart';
import 'apps.dart';
import 'home_model.dart';

/// The Library widget: as many snippets as fit, tap to send, hold for more.
/// It never scrolls; when there are more than fit, the last row says how many
/// and opens the Library.
class LibraryTile extends ConsumerWidget {
  final TileSize size;

  const LibraryTile({super.key, required this.size});

  /// Height of one snippet row, gap included.
  static const rowHeight = 40.0;
  static const _headerHeight = 22.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final data = ref.watch(libraryProvider).value;
    final unlocked = ref.watch(unlockedCategoriesProvider);
    if (data == null) return const SizedBox.shrink();

    // Items in locked categories stay out until they're unlocked in the app.
    final open = {
      for (final c in data.categories)
        if (!c.sensitive || unlocked.contains(c.id)) c.id: c.sensitive,
    };
    final items = [
      for (final i in data.items)
        if (open.containsKey(i.categoryId)) i,
    ];

    if (items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              data.items.isEmpty
                  ? 'Save text you send often, then tap it here.'
                  : 'Your snippets are in a locked category.',
              textAlign: TextAlign.center,
              style: CbType.prose(12, scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => unawaited(
                data.items.isEmpty
                    ? newLibraryItem(context, ref)
                    : openApp(context, AppIds.library),
              ),
              icon: Icon(data.items.isEmpty ? Icons.add : Icons.lock_open, size: 18),
              label: Text(data.items.isEmpty ? 'add a snippet' : 'open library'),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        final slots = ((box.maxHeight - _headerHeight) / rowHeight).floor().clamp(1, 99);
        final overflow = items.length > slots;
        final shown = overflow ? slots - 1 : items.length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: _headerHeight,
              child: Row(
                children: [
                  Expanded(
                    child: Text('LIBRARY', style: CbType.heading(context, 11, scheme.primary)),
                  ),
                  Semantics(
                    button: true,
                    label: 'Add a snippet',
                    excludeSemantics: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(4),
                      onTap: () => unawaited(newLibraryItem(context, ref)),
                      child: Icon(Icons.add, size: 18, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
            for (final item in items.take(shown))
              _Row(
                item: item,
                hidden: (open[item.categoryId] ?? false) && item.kind == LibraryKind.text,
                onTap: () => unawaited(runLibraryItem(context, ref, item)),
                onHold: () => unawaited(showLibraryItemActions(context, ref, item)),
              ),
            if (overflow)
              SizedBox(
                height: rowHeight,
                child: TextButton(
                  onPressed: () => unawaited(openApp(context, AppIds.library)),
                  child: Text('${items.length - shown} more · open library'),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  final LibraryItem item;

  /// A text snippet from a Face ID category: its name shows, its text doesn't.
  final bool hidden;
  final VoidCallback onTap;
  final VoidCallback onHold;

  const _Row({required this.item, required this.hidden, required this.onTap, required this.onHold});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final preview = hidden
        ? '••••••'
        : item.preview == item.name
        ? ''
        : item.preview.replaceAll(RegExp(r'\s+'), ' ');
    return SizedBox(
      height: LibraryTile.rowHeight,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Material(
          color: CbColors.card(scheme),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(color: CbColors.grid(scheme)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onLongPress: onHold,
            child: Semantics(
              button: true,
              label: item.name,
              hint: item.kind == LibraryKind.text ? 'Double tap to send' : 'Double tap to play',
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    LibraryKindBadge(kind: item.kind),
                    const SizedBox(width: 8),
                    Flexible(
                      flex: 0,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 160),
                        child: Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: CbType.mono(13, scheme.onSurface, weight: FontWeight.w700),
                        ),
                      ),
                    ),
                    if (preview.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: CbType.mono(12, scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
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
