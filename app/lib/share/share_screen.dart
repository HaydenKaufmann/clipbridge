import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai/artifacts.dart' show madeInChat;
import '../home/apps.dart';
import '../home/pixel_icons.dart';
import '../library/library_item.dart';
import '../state/layout_controller.dart';
import '../state/library_controller.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import '../workspace/role_colors.dart';
import 'bundle.dart';
import 'import_review.dart';
import 'share_files.dart';
import 'share_io.dart';

/// The Share app: export apps, layouts, library items or everything as
/// `.clipbridge` files, and import them.
class ShareScreen extends ConsumerWidget {
  const ShareScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget row(IconData icon, String title, String subtitle, Future<Bundle?> Function() build) =>
        Builder(
          builder: (rowContext) => ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 14),
            leading: Icon(icon),
            title: Text(title),
            subtitle: Text(subtitle),
            trailing: const Icon(Icons.ios_share),
            onTap: () async {
              final bundle = await build();
              if (bundle != null && rowContext.mounted) {
                await shareBundle(rowContext, ref, bundle);
              }
            },
          ),
        );

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'SHARE',
                actions: [HelpButton(onPressed: () => _showHelp(context))],
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  children: [
                    LabelledSection(
                      label: 'Export',
                      child: BlockGroup(
                        children: [
                          row(
                            Icons.apps,
                            'An app',
                            'one you made in Chat or built yourself',
                            () => _pickApp(context, ref),
                          ),
                          row(
                            Icons.layers_outlined,
                            'A home screen',
                            'with its apps and the library items they use',
                            () => _pickLayout(context, ref),
                          ),
                          row(
                            Icons.bookmark_outline,
                            'Library items',
                            'snippets, shortcuts and macros you pick',
                            () => _pickLibrary(context, ref),
                          ),
                          row(
                            Icons.settings_backup_restore,
                            'Everything',
                            'a backup for a new phone; never your keys',
                            () => bundleForEverything(ref),
                          ),
                        ],
                      ),
                    ),
                    LabelledSection(
                      label: 'Import',
                      child: BlockCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const TipRow(
                              Icons.file_open_outlined,
                              'Open a .clipbridge file here, or tap one in Files, Mail or '
                              'AirDrop. You see what it holds before anything is added.',
                            ),
                            const SizedBox(height: 10),
                            FilledButton.icon(
                              icon: const Icon(Icons.folder_open, size: 18),
                              onPressed: () async {
                                final b = await pickBundle(context);
                                if (b != null && context.mounted) {
                                  await openImportReview(context, b);
                                }
                              },
                              label: const Text('OPEN A FILE'),
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton(
                              onPressed: () async {
                                final b = await pasteBundle(context);
                                if (b != null && context.mounted) {
                                  await openImportReview(context, b);
                                }
                              },
                              child: const Text('paste text instead'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showHelp(BuildContext context) => unawaited(
    showHelpSheet(
      context,
      title: 'SHARE',
      tips: const [
        (
          Icons.ios_share,
          'Exports are .clipbridge files: AirDrop them, keep them in Notes or Files, or put '
              'them on GitHub. They\'re plain JSON inside.',
        ),
        (
          Icons.layers_outlined,
          'A home screen brings its apps and the library items its buttons run.',
        ),
        (
          Icons.shield_outlined,
          'Before an import is added you see what each app can do on your computer.',
        ),
        (
          Icons.storefront_outlined,
          'Apps you made in Chat or imported are under Your apps in the Store.',
        ),
      ],
    ),
  );
}

/// A bottom sheet listing [children] under [title].
Future<T?> _sheet<T>(BuildContext context, String title, List<Widget> children) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => FractionallySizedBox(
        heightFactor: 0.7,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          children: [
            Text(title, style: CbType.heading(ctx, 16)),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );

Future<Bundle?> _pickApp(BuildContext context, WidgetRef ref) async {
  final apps = ref.read(shareableAppsProvider);
  final picked = await _sheet<AppSpec>(context, 'SHARE AN APP', [
    if (apps.isEmpty)
      const BlockCard(
        child: TipRow(
          Icons.apps,
          'Nothing of yours yet. Make an app in Chat, or build one: hold the home screen, '
          'then +.',
        ),
      )
    else
      BlockGroup(
        children: [
          for (final a in apps)
            Builder(
              builder: (ctx) {
                final scheme = Theme.of(ctx).colorScheme;
                final role = roleColors(scheme, a.accent);
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                  leading: Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: role.container,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: PixelIcon(a.icon, size: 22, color: role.onContainer),
                  ),
                  title: Text(a.name),
                  subtitle: Text(switch (a.manifest) {
                    null => 'made on this home screen',
                    final m when madeInChat(m) => 'made in Chat',
                    _ => 'imported',
                  }),
                  onTap: () => Navigator.pop(ctx, a),
                );
              },
            ),
        ],
      ),
  ]);
  if (picked == null) return null;
  return bundleForApp(ref, picked);
}

Future<Bundle?> _pickLayout(BuildContext context, WidgetRef ref) async {
  final layouts = [
    for (final l in (await ref.read(layoutsProvider.future)).layouts)
      if (!l.unreadable) l,
  ];
  if (!context.mounted) return null;
  final active = ref.read(activeLayoutProvider).value?.id;
  final picked = await _sheet<int>(context, 'SHARE A HOME SCREEN', [
    BlockGroup(
      children: [
        for (final l in layouts)
          Builder(
            builder: (ctx) => ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              leading: const Icon(Icons.layers_outlined),
              title: Text(l.layout.name),
              subtitle: Text(
                [
                  '${l.layout.pages.length} app${l.layout.pages.length == 1 ? '' : 's'}',
                  if (l.id == active) 'on screen',
                  if (l.isDefault) 'default',
                ].join(' · '),
              ),
              onTap: () => Navigator.pop(ctx, l.id),
            ),
          ),
      ],
    ),
  ]);
  final layout = layouts.where((l) => l.id == picked).firstOrNull;
  if (layout == null) return null;
  return bundleForLayout(ref, layout.layout);
}

Future<Bundle?> _pickLibrary(BuildContext context, WidgetRef ref) async {
  final picked = await Navigator.of(context).push<List<LibraryItem>>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _LibraryPicker()),
  );
  if (picked == null || picked.isEmpty) return null;
  return bundleForLibrary(ref, picked);
}

/// A checklist of the library, searchable, to pick items to export.
class _LibraryPicker extends ConsumerStatefulWidget {
  const _LibraryPicker();

  @override
  ConsumerState<_LibraryPicker> createState() => _LibraryPickerState();
}

class _LibraryPickerState extends ConsumerState<_LibraryPicker> {
  final _search = TextEditingController();
  String _query = '';
  final _picked = <int>{};
  List<(LibraryItem, Category)>? _items;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final repo = await ref.read(libraryRepositoryProvider.future);
    final cats = {for (final c in await repo.categories()) c.id: c};
    final items = await repo.items();
    if (!mounted) return;
    setState(() {
      _items = [
        for (final i in items)
          (i, cats[i.categoryId] ?? const Category(id: Category.unsortedId, name: 'Unsorted')),
      ];
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final all = _items;
    final shown = [
      for (final (i, c) in all ?? const <(LibraryItem, Category)>[])
        if (_query.isEmpty ||
            i.name.toLowerCase().contains(_query) ||
            c.name.toLowerCase().contains(_query))
          (i, c),
    ];
    final allShownPicked = shown.isNotEmpty && shown.every((e) => _picked.contains(e.$1.id));

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'LIBRARY ITEMS',
                leading: SquareIconButton(
                  tooltip: 'Cancel',
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: const Icon(Icons.close),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: SearchField(
                  hint: 'search library',
                  controller: _search,
                  searching: _query.isNotEmpty,
                  onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
                  onClear: () => setState(() {
                    _search.clear();
                    _query = '';
                  }),
                ),
              ),
              Expanded(
                child: switch (all) {
                  null => const Center(child: CircularProgressIndicator()),
                  [] => ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                    children: const [
                      BlockCard(
                        child: TipRow(
                          Icons.bookmark_outline,
                          'Your library is empty. Save text, shortcuts and macros in Library.',
                        ),
                      ),
                    ],
                  ),
                  _ => ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                    children: [
                      LabelledSection(
                        label: '${_picked.length} picked',
                        trailing: TextButton(
                          onPressed: shown.isEmpty
                              ? null
                              : () => setState(() {
                                  for (final (i, _) in shown) {
                                    allShownPicked ? _picked.remove(i.id) : _picked.add(i.id!);
                                  }
                                }),
                          child: Text(allShownPicked ? 'select none' : 'select all'),
                        ),
                        child: shown.isEmpty
                            ? const BlockCard(child: TipRow(Icons.search_off, 'Nothing matches.'))
                            : BlockGroup(
                                children: [
                                  for (final (i, c) in shown)
                                    CheckboxListTile(
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                                      value: _picked.contains(i.id),
                                      onChanged: (v) => setState(
                                        () => v == true ? _picked.add(i.id!) : _picked.remove(i.id),
                                      ),
                                      secondary: Icon(
                                        c.sensitive ? Icons.lock_outline : Icons.bookmark_outline,
                                        color: scheme.primary,
                                      ),
                                      title: Text(i.name),
                                      subtitle: Text('${i.kind.badge.toLowerCase()} · ${c.name}'),
                                    ),
                                ],
                              ),
                      ),
                    ],
                  ),
                },
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: _picked.isEmpty
                      ? null
                      : () => Navigator.pop(context, [
                          for (final (i, _) in all ?? const <(LibraryItem, Category)>[])
                            if (_picked.contains(i.id)) i,
                        ]),
                  child: Text(_picked.isEmpty ? 'PICK ITEMS' : 'SHARE ${_picked.length}'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
