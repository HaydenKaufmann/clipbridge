import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../home/app_screen.dart';
import '../home/app_widgets.dart';
import '../home/apps.dart' show AppIds;
import '../home/home_model.dart';
import '../home/pixel_icons.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import '../workspace/block_page.dart';
import '../workspace/modules/block_feedback.dart';
import '../workspace/role_colors.dart';
import '../ai/artifacts.dart' show madeInChat;
import '../ai/chat_screen.dart' show openSourceChat;
import '../home/home_edits.dart';
import '../share/share_io.dart';
import '../state/layout_controller.dart';
import 'extension_manifest.dart';
import 'extension_store.dart';

/// Installed extensions with a newer version in the catalogue: (installed, newer).
final storeUpdatesProvider = Provider<List<(ExtensionManifest, ExtensionManifest)>>((ref) {
  final catalogue = ref.watch(catalogueProvider).value?.catalogue;
  final installed = ref.watch(installedExtensionsProvider).value ?? const [];
  if (catalogue == null) return const [];
  return [
    for (final i in installed)
      if (catalogue.byId(i.id) case final c? when i.olderThan(c)) (i, c),
  ];
});

/// The Store app: browse, search and install extensions, and update them.
class StoreScreen extends ConsumerStatefulWidget {
  const StoreScreen({super.key});

  @override
  ConsumerState<StoreScreen> createState() => _StoreScreenState();
}

class _StoreScreenState extends ConsumerState<StoreScreen> {
  final _search = TextEditingController();
  String _query = '';
  ExtensionCategory? _category;

  @override
  void initState() {
    super.initState();
    // Look for a newer catalogue when the store opens, unless it just did.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          ref.read(catalogueProvider.notifier).refreshIfOlderThan(const Duration(minutes: 5)),
        );
      }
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
    final catalogue = ref.watch(catalogueProvider);
    final updates = ref.watch(storeUpdatesProvider);

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'STORE',
                actions: [HelpButton(onPressed: () => _showHelp(context))],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: SearchField(
                  hint: 'search apps',
                  controller: _search,
                  searching: _query.isNotEmpty,
                  onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
                  onClear: () => setState(() {
                    _search.clear();
                    _query = '';
                  }),
                ),
              ),
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  children: [
                    for (final c in [null, ...ExtensionCategory.values])
                      Padding(
                        padding: const EdgeInsets.only(right: 8, bottom: 4),
                        child: ChoiceChip(
                          label: Text(c?.label ?? 'All'),
                          selected: _category == c,
                          onSelected: (_) => setState(() => _category = c),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: switch (catalogue) {
                  AsyncValue(value: final cat?) => RefreshIndicator(
                    onRefresh: ref.read(catalogueProvider.notifier).refresh,
                    child: _list(cat, updates, scheme),
                  ),
                  AsyncError() => ListView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    children: [
                      BlockCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const TipRow(
                              Icons.cloud_off_outlined,
                              'Couldn\'t load the store. Check the phone is online.',
                            ),
                            const SizedBox(height: 10),
                            OutlinedButton(
                              onPressed: () => ref.invalidate(catalogueProvider),
                              child: const Text('try again'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  _ => const Center(child: CircularProgressIndicator()),
                },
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
      title: 'STORE',
      tips: const [
        (Icons.extension_outlined, 'Add apps and widgets to your home screen.'),
        (
          Icons.verified_outlined,
          'The list is signed, so the app knows it\'s genuine. Pull down to look for a newer one.',
        ),
        (
          Icons.shield_outlined,
          'Before installing, open an app to see what it can do on your computer.',
        ),
      ],
    ),
  );

  Widget _list(
    CatalogueState state,
    List<(ExtensionManifest, ExtensionManifest)> updates,
    ColorScheme scheme,
  ) {
    final cat = state.catalogue;
    bool matches(ExtensionManifest e) =>
        (_category == null || e.category == _category) &&
        (_query.isEmpty ||
            '${e.name} ${e.summary} ${e.author} ${e.category.label}'.toLowerCase().contains(
              _query,
            ));
    final mine = [
      for (final m in ref.watch(mineExtensionsProvider))
        if (matches(m)) m,
    ];
    final showUpdates = updates.isNotEmpty && _query.isEmpty && _category == null;
    final shown = [
      for (final e in cat.extensions)
        // Built-in, or installed with the app: not offered (updates still show).
        if (!builtInExtensionIds.contains(e.id) &&
            !retiredExtensionIds.contains(e.id) &&
            !defaultExtensionIds.contains(e.id) &&
            (_category == null || e.category == _category) &&
            (_query.isEmpty ||
                '${e.name} ${e.summary} ${e.author} ${e.category.label}'.toLowerCase().contains(
                  _query,
                )))
          e,
    ];
    return ListView(
      // Pull down to look for a newer catalogue, even when it's short.
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      children: [
        _CatalogueStatus(state: state),
        const SizedBox(height: 8),
        if (mine.isNotEmpty) ...[
          LabelledSection(
            label: 'Your apps · ${mine.length}',
            child: BlockGroup(children: [for (final m in mine) _MineRow(manifest: m)]),
          ),
          const SizedBox(height: 18),
        ],
        if (showUpdates) ...[
          LabelledSection(
            label: 'Updates · ${updates.length}',
            trailing: TextButton(
              onPressed: () async {
                for (final (_, newer) in updates) {
                  await ref.read(installedExtensionsProvider.notifier).install(newer);
                }
              },
              child: const Text('update all'),
            ),
            child: BlockGroup(
              children: [for (final (_, newer) in updates) _ExtensionRow(manifest: newer)],
            ),
          ),
          const SizedBox(height: 18),
        ],
        if (showUpdates || mine.isNotEmpty) ...[
          const SectionLabel('Everything'),
          const SizedBox(height: 8),
        ],
        if (shown.isEmpty && _query.isEmpty && _category == null)
          BlockCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const TipRow(Icons.hourglass_empty, 'More apps are on the way.'),
                const TipRow(
                  Icons.auto_awesome_outlined,
                  'Meanwhile, describe one in Chat, like "buttons for Zoom", and the AI makes it.',
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: () => openApp(context, AppIds.chat),
                  child: const Text('open chat'),
                ),
              ],
            ),
          )
        else if (shown.isEmpty)
          const BlockCard(
            child: TipRow(Icons.search_off, 'Nothing matches. Try another word or category.'),
          )
        else
          BlockGroup(children: [for (final e in shown) _ExtensionRow(manifest: e)]),
        const SizedBox(height: 16),
        Text(
          'Before installing, check what each app can do on your computer.',
          textAlign: TextAlign.center,
          style: CbType.mono(11, scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// One line on where the list came from and how fresh it is.
class _CatalogueStatus extends StatelessWidget {
  final CatalogueState state;

  const _CatalogueStatus({required this.state});

  static String ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final checked = state.checkedAt;
    final (icon, text, color) = switch (state) {
      CatalogueState(checking: true) => (
        Icons.sync,
        'Checking the store…',
        scheme.onSurfaceVariant,
      ),
      CatalogueState(problem: final p?) => (
        Icons.cloud_off_outlined,
        '$p ${switch (state.origin) {
          CatalogueOrigin.bundled => 'Showing the list that came with the app.',
          _ => 'Showing the list from ${checked == null ? 'before' : ago(checked)}.',
        }}',
        scheme.tertiary,
      ),
      _ when checked != null => (
        Icons.cloud_done_outlined,
        'Up to date · checked ${ago(checked)} · pull to check again',
        scheme.onSurfaceVariant,
      ),
      _ => (Icons.cloud_outlined, 'Pull down to check the store.', scheme.onSurfaceVariant),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: CbType.mono(11, color))),
      ],
    );
  }
}

/// Whether [m] is installed, and at which version.
ExtensionManifest? _installed(WidgetRef ref, String id) =>
    ref.watch(installedExtensionsProvider).value?.where((e) => e.id == id).firstOrNull;

class ExtensionIcon extends StatelessWidget {
  final ExtensionManifest manifest;
  final double size;

  const ExtensionIcon({super.key, required this.manifest, this.size = 52});

  @override
  Widget build(BuildContext context) {
    final c = roleColors(Theme.of(context).colorScheme, manifest.accent);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.container,
        borderRadius: BorderRadius.circular(size * 0.22),
        border: Border.all(color: c.main, width: 1.5),
      ),
      alignment: Alignment.center,
      child: PixelIcon(manifest.icon, size: size * 0.56, color: c.onContainer),
    );
  }
}

class _ExtensionRow extends ConsumerWidget {
  final ExtensionManifest manifest;

  const _ExtensionRow({required this.manifest});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () =>
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => ExtensionDetail(id: manifest.id))),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            ExtensionIcon(manifest: manifest),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    manifest.name,
                    style: CbType.mono(14, scheme.onSurface, weight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    manifest.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: CbType.mono(12, scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${manifest.category.label} · ${manifest.author}',
                    style: CbType.mono(10, scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            InstallButton(manifest: manifest, compact: true),
          ],
        ),
      ),
    );
  }
}

/// One of your own extensions (made in Chat or imported): opens its page;
/// ⋯ puts it back on this layout, shares it, opens its chat or deletes it.
class _MineRow extends ConsumerWidget {
  final ExtensionManifest manifest;

  const _MineRow({required this.manifest});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final m = manifest;
    final active = ref.watch(activeLayoutProvider).value;
    final onLayout = active?.layout.home.tiles.any((t) => t.app == m.id) ?? false;
    return InkWell(
      onTap: () =>
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => ExtensionDetail(id: m.id))),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
        child: Row(
          children: [
            ExtensionIcon(manifest: m),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(m.name, style: CbType.mono(14, scheme.onSurface, weight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    m.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: CbType.mono(12, scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      madeInChat(m) ? 'made in Chat' : 'imported',
                      'v${m.version}',
                      if (!onLayout) 'not on this home screen',
                    ].join(' · '),
                    style: CbType.mono(10, scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Actions for ${m.name}',
              icon: const Icon(Icons.more_horiz),
              onPressed: () => unawaited(_actions(context, ref, onLayout, active?.id)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _actions(BuildContext context, WidgetRef ref, bool onLayout, int? layoutId) async {
    final m = manifest;
    final scheme = Theme.of(context).colorScheme;
    final pick = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(m.name.toUpperCase(), style: CbType.heading(ctx, 16)),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                enabled: !onLayout && layoutId != null,
                leading: const Icon(Icons.add_to_home_screen),
                title: const Text('Add to this home screen'),
                subtitle: Text(onLayout ? 'it\'s on this home screen' : 'puts its icon back'),
                onTap: () => Navigator.pop(ctx, 'add'),
              ),
              if (madeInChat(m))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.chat_bubble_outline),
                  title: const Text('Fix in chat'),
                  subtitle: const Text('opens the chat that made it'),
                  onTap: () => Navigator.pop(ctx, 'chat'),
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.delete_outline, color: scheme.error),
                title: Text('Delete', style: TextStyle(color: scheme.error)),
                subtitle: const Text('from every home screen'),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted) return;
    switch (pick) {
      case 'add' when layoutId != null:
        await ref
            .read(layoutsProvider.notifier)
            .edit(layoutId, (l) => l.copyWith(home: l.home.addIcon(m.id)));
        if (context.mounted) showBlockNotice(context, '${m.name} is on your home screen');
      case 'chat':
        await openSourceChat(context, ref, m.id, m.name);
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('DELETE ${m.name.toUpperCase()}?'),
            content: const Text(
              'It goes from every home screen, with anything it saved. To keep a copy, share it from the Share app first.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              DangerButton(label: 'DELETE', onPressed: () => Navigator.pop(ctx, true)),
            ],
          ),
        );
        if (ok != true) return;
        await ref.read(installedExtensionsProvider.notifier).uninstall(m.id);
        if (context.mounted) showBlockNotice(context, 'Deleted ${m.name}');
    }
  }
}

/// GET, UPDATE or OPEN, as fits.
class InstallButton extends ConsumerWidget {
  final ExtensionManifest manifest;
  final bool compact;

  const InstallButton({super.key, required this.manifest, this.compact = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final installed = _installed(ref, manifest.id);
    final (label, action) = switch (installed) {
      null => ('GET', () => install(context, ref, manifest)),
      final i when i.olderThan(manifest) => (
        'UPDATE',
        () => ref.read(installedExtensionsProvider.notifier).install(manifest),
      ),
      _ => ('OPEN', () => openApp(context, manifest.id)),
    };
    final button = FilledButton(
      style: compact
          ? FilledButton.styleFrom(minimumSize: const Size(76, 44), padding: EdgeInsets.zero)
          : FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      onPressed: () => unawaited(action()),
      child: Text(label),
    );
    return Semantics(
      label: '$label ${manifest.name}',
      excludeSemantics: true,
      button: true,
      child: button,
    );
  }
}

/// Asks the user to accept what [m] can do, then installs it. [warning] is
/// shown above the permissions, for extensions that aren't from the Store.
Future<bool> install(
  BuildContext context,
  WidgetRef ref,
  ExtensionManifest m, {
  String? warning,
}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _PermissionsSheet(manifest: m, warning: warning),
  );
  if (ok != true) return false;
  await ref.read(installedExtensionsProvider.notifier).install(m);
  if (context.mounted) showBlockNotice(context, '${m.name} is on your home screen');
  return true;
}

class _PermissionsSheet extends StatelessWidget {
  final ExtensionManifest manifest;
  final String? warning;

  const _PermissionsSheet({required this.manifest, this.warning});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final perms = manifest.permissions.toList()..sort((a, b) => a.index - b.index);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                ExtensionIcon(manifest: manifest, size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'GET ${manifest.name.toUpperCase()}?',
                    style: CbType.heading(context, 16, scheme.onSurface),
                  ),
                ),
              ],
            ),
            if (warning case final w?) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  border: Border.all(color: scheme.tertiary),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(w, style: CbType.mono(12, scheme.onSurface)),
              ),
            ],
            const SizedBox(height: 14),
            Text(
              perms.isEmpty
                  ? 'It doesn\'t send anything to your computer.'
                  : 'Once installed, it can do this on the computer your dongle is plugged into:',
              style: CbType.mono(12, scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            for (final p in perms) PermissionRow(permission: p),
            if (manifest.commands.isNotEmpty) CommandList(commands: manifest.commands),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('INSTALL'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('not now'),
            ),
          ],
        ),
      ),
    );
  }
}

/// One thing an extension can do on the computer, with its icon.
class PermissionRow extends StatelessWidget {
  final ExtensionPermission permission;

  const PermissionRow({super.key, required this.permission});

  static IconData _icon(ExtensionPermission p) => switch (p) {
    ExtensionPermission.typeText => Icons.text_fields,
    ExtensionPermission.pressKeys => Icons.keyboard_command_key,
    ExtensionPermission.mouse => Icons.mouse_outlined,
    ExtensionPermission.runDucky => Icons.playlist_play,
    ExtensionPermission.readClipboard => Icons.download_outlined,
    ExtensionPermission.runScript => Icons.code,
    ExtensionPermission.runCommands => Icons.terminal,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final risky =
        permission == ExtensionPermission.runDucky ||
        permission == ExtensionPermission.runScript ||
        permission == ExtensionPermission.runCommands;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(_icon(permission), size: 20, color: risky ? scheme.tertiary : scheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  permission.title,
                  style: CbType.mono(13, scheme.onSurface, weight: FontWeight.w700),
                ),
                Text(permission.detail, style: CbType.mono(11, scheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// An extension's page in the store: previews of its app and widgets, what
/// it can do, what's new.
class ExtensionDetail extends ConsumerWidget {
  final String id;

  const ExtensionDetail({super.key, required this.id});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final m = ref.watch(catalogueProvider).value?.catalogue.byId(id) ?? _installed(ref, id);
    if (m == null) {
      return _DetailFrame(
        title: 'STORE',
        children: const [
          BlockCard(
            child: TipRow(
              Icons.search_off,
              'This app isn\'t in the store any more, and it isn\'t installed.',
            ),
          ),
        ],
      );
    }
    final installed = _installed(ref, id);
    final perms = m.permissions.toList()..sort((a, b) => a.index - b.index);

    return _DetailFrame(
      title: m.name.toUpperCase(),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExtensionIcon(manifest: m, size: 76),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(m.summary, style: CbType.mono(12, scheme.onSurfaceVariant)),
                  const SizedBox(height: 4),
                  Text(
                    '${m.author} · v${m.version}${installed != null && installed.olderThan(m) ? ' (you have v${installed.version})' : ''}',
                    style: CbType.mono(11, scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        InstallButton(manifest: m),
        const SizedBox(height: 20),
        const SectionLabel('Preview'),
        const SizedBox(height: 8),
        SizedBox(
          height: 300,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _PagePreview(manifest: m),
              for (final w in m.widgets)
                for (final s in w.sizes.take(1)) _WidgetPreview(manifest: m, widget: w, size: s),
            ],
          ),
        ),
        if (m.description.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(m.description, style: CbType.mono(13, scheme.onSurface).copyWith(height: 1.45)),
        ],
        const SizedBox(height: 20),
        const SectionLabel('What it can do'),
        const SizedBox(height: 4),
        if (perms.isEmpty)
          Text('Nothing on your computer.', style: CbType.mono(12, scheme.onSurfaceVariant))
        else
          for (final p in perms) PermissionRow(permission: p),
        if (m.commands.isNotEmpty) CommandList(commands: m.commands),
        if (m.widgets.isNotEmpty) ...[
          const SizedBox(height: 16),
          const SectionLabel('Widgets'),
          const SizedBox(height: 4),
          for (final w in m.widgets)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                '${w.name} · ${w.sizes.map((s) => s.label).join(', ')}',
                style: CbType.mono(12, scheme.onSurface),
              ),
            ),
        ],
        if (m.changelog.isNotEmpty) ...[
          const SizedBox(height: 16),
          const SectionLabel('What\'s new'),
          const SizedBox(height: 4),
          for (final c in m.changelog)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 56,
                    child: Text(
                      'v${c.version}',
                      style: CbType.mono(12, scheme.primary, weight: FontWeight.w700),
                    ),
                  ),
                  Expanded(child: Text(c.notes, style: CbType.mono(12, scheme.onSurface))),
                ],
              ),
            ),
        ],
        const SizedBox(height: 16),
        const SectionLabel('Info'),
        const SizedBox(height: 4),
        Text(
          'Category: ${m.category.label}\nMade by: ${m.author}\nId: ${m.id}',
          style: CbType.mono(12, scheme.onSurfaceVariant).copyWith(height: 1.5),
        ),
        if (installed != null) ...[
          const SizedBox(height: 20),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: scheme.error,
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: () async {
              await ref.read(installedExtensionsProvider.notifier).uninstall(m.id);
              if (context.mounted) showBlockNotice(context, 'Uninstalled ${m.name}');
            },
            icon: const Icon(Icons.delete_outline),
            label: const Text('uninstall'),
          ),
        ],
      ],
    );
  }
}

/// A store sub-page: the header with a back button over the dot grid, and
/// [children] in a padded list.
class _DetailFrame extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _DetailFrame({required this.title, required this.children});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: CellBackground(
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScreenHeader(
              title: title,
              leading: SquareIconButton(
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Icon(Icons.arrow_back),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                children: children,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The extension's app page, drawn small inside a phone outline.
class _PagePreview extends StatelessWidget {
  final ExtensionManifest manifest;

  const _PagePreview({required this.manifest});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Container(
        width: 150,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: scheme.outline, width: 2),
        ),
        clipBehavior: Clip.antiAlias,
        child: ExcludeSemantics(
          child: IgnorePointer(
            child: FittedBox(
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 390,
                height: 780,
                child: MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(padding: EdgeInsets.zero, viewInsets: EdgeInsets.zero),
                  child: BlockPage(page: manifest.page, active: false),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One of the extension's widgets at [size], drawn as it'd look on the home screen.
class _WidgetPreview extends StatelessWidget {
  final ExtensionManifest manifest;
  final ExtensionWidget widget;
  final TileSize size;

  const _WidgetPreview({required this.manifest, required this.widget, required this.size});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const cell = 72.0;
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: size.w * cell,
            height: size.h * cell,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: CbColors.card(scheme),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: ExcludeSemantics(
              child: IgnorePointer(
                child: BlocksTile(blocks: widget.blocks, page: manifest.page, size: size),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text('${widget.name} · ${size.label}', style: CbType.mono(10, scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

/// An extension's commands, exactly as they'll run, for approving at install.
class CommandList extends StatelessWidget {
  final List<CommandSpec> commands;

  const CommandList({super.key, required this.commands});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 32, top: 2, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final c in commands)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: CbColors.card(scheme),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.title, style: CbType.mono(11, scheme.onSurfaceVariant)),
                  const SizedBox(height: 2),
                  Text(c.run, style: CbType.mono(12, scheme.onSurface, weight: FontWeight.w500)),
                  if (c.cwd.isNotEmpty)
                    Text('in ${c.cwd}', style: CbType.mono(11, scheme.onSurfaceVariant)),
                ],
              ),
            ),
          Text(
            '{names} are filled in when it runs, quoted so they can\'t add commands. The shell '
            'must be turned on at the computer: clipbridge-agent shell enable',
            style: CbType.mono(11, scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
