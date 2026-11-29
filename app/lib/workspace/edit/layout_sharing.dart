import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../home/apps.dart';
import '../../state/layout_controller.dart';
import '../../theme/cb_theme.dart';
import '../layout_edits.dart';
import '../model.dart';
import '../module_registry.dart';

/// Starting a new app from a copy of another app's page. Sharing as files
/// is in lib/share.

/// Picks an app whose page a new app starts from: a copy with fresh ids, so
/// it's a new app.
Future<PageSpec?> pickAppPage(BuildContext context, WidgetRef ref) async {
  final layout = ref.read(activeLayoutProvider).value?.layout;
  final apps = [
    for (final a in ref.read(appCatalogProvider).all)
      if (layout != null ? a.pageIn(layout) : a.page case final page?) (a, page),
  ];
  final picked = await showModalBottomSheet<PageSpec>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return FractionallySizedBox(
        heightFactor: 0.75,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          children: [
            Text('START FROM AN APP', style: CbType.heading(ctx, 16, scheme.onSurface)),
            const SizedBox(height: 8),
            for (final (app, page) in apps)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text(app.name),
                subtitle: Text(_describe(page), maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(ctx, page),
              ),
          ],
        ),
      );
    },
  );
  return picked?.withFreshIds(title: picked.title);
}

/// "trackpad, key bar, 4 buttons" for a page.
String _describe(PageSpec p) {
  final names = <String, int>{};
  for (final b in p.blocks) {
    final name = builtInModules[b.module]?.name.toLowerCase() ?? 'block';
    names[name] = (names[name] ?? 0) + 1;
  }
  return [
    for (final MapEntry(:key, :value) in names.entries)
      if (key != 'help') value == 1 ? key : '$value ${key}s',
  ].join(', ');
}
