import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/cb_theme.dart';
import 'app_screen.dart';
import 'apps.dart';
import 'search_screen.dart';

/// The last page, past the home pages: every app A–Z with a box to filter
/// them, like the iPhone's App Library. Removing an app from the home screen
/// never loses it: it's still here. Tap opens an app; hold adds it to the
/// home screen.
class AllAppsPage extends ConsumerStatefulWidget {
  const AllAppsPage({super.key});

  @override
  ConsumerState<AllAppsPage> createState() => _AllAppsPageState();
}

class _AllAppsPageState extends ConsumerState<AllAppsPage> {
  final _filter = TextEditingController();

  @override
  void initState() {
    super.initState();
    _filter.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final q = _filter.text.trim().toLowerCase();
    final apps = [
      for (final a in allApps(ref.watch(appCatalogProvider)))
        if (q.isEmpty || a.name.toLowerCase().contains(q)) a,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('ALL APPS', style: CbType.heading(context, 14, scheme.onSurface)),
          const SizedBox(height: 10),
          TextField(
            controller: _filter,
            textInputAction: TextInputAction.search,
            style: CbType.mono(14, scheme.onSurface),
            decoration: const InputDecoration(
              isDense: true,
              hintText: 'Find an app',
              prefixIcon: Icon(Icons.search, size: 20),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Hold an app to add it to your home screen.',
            style: CbType.mono(11, scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: apps.isEmpty
                ? Center(
                    child: Text(
                      'No app called "${_filter.text.trim()}".',
                      style: CbType.mono(13, scheme.onSurfaceVariant),
                    ),
                  )
                : ListView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.only(bottom: 16),
                    children: [
                      for (final a in apps)
                        AppRow(app: a, onOpen: () => unawaited(openApp(context, a.id))),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
