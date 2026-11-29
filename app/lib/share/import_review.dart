import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai/artifacts.dart' show checkExtension;
import '../state/layout_controller.dart';
import '../store/extension_manifest.dart';
import '../store/extension_store.dart';
import '../store/store_screen.dart' show CommandList, ExtensionIcon, PermissionRow;
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import '../workspace/layout_io.dart';
import '../workspace/model.dart';
import '../workspace/module_registry.dart';
import 'bundle.dart';
import 'share_files.dart';
import 'share_io.dart';

/// Shows what [bundle] holds and what it can do, and saves what the user
/// approves. Every import goes through here: a file from Share, one iOS
/// opened in the app, or pasted text.
Future<void> openImportReview(BuildContext context, Bundle bundle) => Navigator.of(context).push(
  MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => ImportReview(bundle: bundle)),
);

class ImportReview extends ConsumerStatefulWidget {
  final Bundle bundle;

  const ImportReview({super.key, required this.bundle});

  @override
  ConsumerState<ImportReview> createState() => _ImportReviewState();
}

class _ImportReviewState extends ConsumerState<ImportReview> {
  /// Why each extension can't be installed, by id; empty when it can.
  final _problems = <String, List<String>>{};
  final _install = <String>{};
  final _duplicates = <String, DuplicateChoice>{};
  late final Set<String> _storeApps = {...widget.bundle.storeApps};
  late bool _checking = widget.bundle.extensions.isNotEmpty;
  bool _saving = false;

  Bundle get b => widget.bundle;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  /// Checks each extension the way the Store's CI does, and that it doesn't
  /// pose as a Store app.
  Future<void> _check() async {
    if (b.extensions.isEmpty) return;
    final store = (await ref.read(catalogueProvider.future)).catalogue;
    final installed = await ref.read(installedExtensionsProvider.future);
    for (final m in b.extensions) {
      final problems = <String>[];
      if (store.byId(m.id) != null ||
          builtInExtensionIds.contains(m.id) ||
          defaultExtensionIds.contains(m.id)) {
        problems.add('It has the id of a Store app. Get that one from the Store instead.');
      } else {
        final check = await checkExtension(jsonEncode(m.toJson()), fromAi: false);
        problems.addAll(check.problems);
      }
      _problems[m.id] = problems;
      if (problems.isEmpty) _install.add(m.id);
      if (installed.any((e) => e.id == m.id)) _duplicates[m.id] = DuplicateChoice.replace;
    }
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _import() async {
    setState(() => _saving = true);
    final outcome = await applyBundle(
      ref,
      b,
      ImportPlan(extensions: _install, duplicates: _duplicates, storeApps: _storeApps),
    );
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    final unset = outcome.unsetButtons;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            unset == 0
                ? outcome.summary
                : '${outcome.summary}. $unset button${unset == 1 ? '' : 's'} need a library '
                      'item picked.',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final installed = ref.watch(installedExtensionsProvider).value ?? const <ExtensionManifest>[];
    final catalogue = ref.watch(catalogueProvider).value?.catalogue;
    final layoutName = ref.watch(activeLayoutProvider).value?.layout.name ?? 'this layout';
    final allPages = [...b.pages, for (final l in b.layouts) ...l.pages];
    final notes = allPages.isEmpty
        ? const <ImportNote>[]
        : reviewImport(
            ImportResult(ImportedLayout(Layout(name: '', pages: allPages)), 0),
            ref.read(moduleRegistryProvider),
          );
    final nothing =
        b.layouts.isEmpty &&
        b.pages.isEmpty &&
        b.library.isEmpty &&
        _install.isEmpty &&
        _storeApps.isEmpty;

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'IMPORT',
                leading: SquareIconButton(
                  tooltip: 'Cancel',
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: const Icon(Icons.close),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  children: [
                    BlockCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(b.title.toUpperCase(), style: CbType.heading(context, 16)),
                          const SizedBox(height: 6),
                          Text(b.summary, style: CbType.mono(12, scheme.onSurfaceVariant)),
                          if (b.backup) ...[
                            const SizedBox(height: 8),
                            const TipRow(
                              Icons.settings_backup_restore,
                              'A backup. Its layouts and items are added beside yours; nothing '
                              'here is deleted.',
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (b.extensions.isNotEmpty)
                      LabelledSection(
                        label: 'Apps',
                        child: Column(
                          children: [
                            for (final (i, m) in b.extensions.indexed) ...[
                              if (i > 0) const SizedBox(height: 10),
                              _ExtensionReview(
                                manifest: m,
                                checking: _checking,
                                problems: _problems[m.id] ?? const [],
                                install: _install.contains(m.id),
                                onInstall: (v) =>
                                    setState(() => v ? _install.add(m.id) : _install.remove(m.id)),
                                have: installed.where((e) => e.id == m.id).firstOrNull,
                                duplicate: _duplicates[m.id],
                                onDuplicate: (c) => setState(() => _duplicates[m.id] = c),
                              ),
                            ],
                          ],
                        ),
                      ),
                    if (b.pages.isNotEmpty)
                      LabelledSection(
                        label: b.extensions.isEmpty ? 'Apps' : 'Apps you built',
                        child: BlockGroup(
                          children: [
                            for (final p in b.pages)
                              ListTile(
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                                leading: const Icon(Icons.dashboard_customize_outlined),
                                title: Text(p.title),
                                subtitle: Text('added to $layoutName as a new app'),
                              ),
                          ],
                        ),
                      ),
                    if (b.layouts.isNotEmpty)
                      LabelledSection(
                        label: 'Layouts',
                        child: BlockGroup(
                          children: [
                            for (final l in b.layouts)
                              ListTile(
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                                leading: const Icon(Icons.layers_outlined),
                                title: Text(l.name),
                                subtitle: Text(
                                  '${l.pages.length} page${l.pages.length == 1 ? '' : 's'} · '
                                  'added as a new layout',
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (b.storeApps.isNotEmpty)
                      LabelledSection(
                        label: 'From the Store',
                        child: BlockGroup(
                          children: [
                            for (final id in b.storeApps)
                              if (installed.any((e) => e.id == id))
                                ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                                  leading: const Icon(Icons.check_circle_outline),
                                  title: Text(catalogue?.byId(id)?.name ?? id),
                                  subtitle: const Text('already installed'),
                                )
                              else if (catalogue?.byId(id) case final m?)
                                SwitchListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                                  title: Text(m.name),
                                  subtitle: Text(m.summary, maxLines: 2),
                                  value: _storeApps.contains(id),
                                  onChanged: (v) => setState(
                                    () => v ? _storeApps.add(id) : _storeApps.remove(id),
                                  ),
                                )
                              else
                                ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                                  leading: const Icon(Icons.help_outline),
                                  title: Text(id),
                                  subtitle: const Text('not in the Store any more'),
                                ),
                          ],
                        ),
                      ),
                    if (b.library.isNotEmpty)
                      LabelledSection(
                        label: 'Library · ${b.library.length}',
                        child: BlockCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final i in b.library.take(6))
                                TipRow(switch (i.item.kind) {
                                  _ when i.sensitive => Icons.lock_outline,
                                  _ => Icons.bookmark_outline,
                                }, '${i.item.name} · ${i.category}'),
                              if (b.library.length > 6)
                                TipRow(Icons.more_horiz, 'and ${b.library.length - 6} more'),
                              const TipRow(
                                Icons.merge_type,
                                'Items you already have aren\'t added twice. Buttons that run '
                                'them are pointed at your copies.',
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (notes.isNotEmpty)
                      LabelledSection(
                        label: 'Check these buttons',
                        child: BlockCard(
                          borderColor: scheme.tertiary,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'A label can say one thing and do another. These press keys or '
                                'type:',
                                style: CbType.mono(12, scheme.onSurfaceVariant),
                              ),
                              const SizedBox(height: 6),
                              for (final n in notes)
                                TipRow(Icons.keyboard_outlined, '${n.title}: ${n.detail}'),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: _checking || _saving || nothing ? null : _import,
                  child: Text(_checking ? 'CHECKING…' : (_saving ? 'IMPORTING…' : 'IMPORT')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One extension in the review: what it is, what it can do on the computer,
/// and (if the phone has it) whether to replace it or keep both.
class _ExtensionReview extends StatelessWidget {
  final ExtensionManifest manifest;
  final bool checking;
  final List<String> problems;
  final bool install;
  final ValueChanged<bool> onInstall;
  final ExtensionManifest? have;
  final DuplicateChoice? duplicate;
  final ValueChanged<DuplicateChoice> onDuplicate;

  const _ExtensionReview({
    required this.manifest,
    required this.checking,
    required this.problems,
    required this.install,
    required this.onInstall,
    required this.have,
    required this.duplicate,
    required this.onDuplicate,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final m = manifest;
    final perms = m.permissions.toList()..sort((a, b) => a.index - b.index);
    final have = this.have;
    return BlockCard(
      borderColor: problems.isNotEmpty ? scheme.error : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ExtensionIcon(manifest: m, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m.name, style: CbType.mono(14, scheme.onSurface, weight: FontWeight.w700)),
                    Text(
                      '${m.author} · v${m.version}',
                      style: CbType.mono(11, scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (!checking && problems.isEmpty) Switch(value: install, onChanged: onInstall),
            ],
          ),
          if (m.summary.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(m.summary, style: CbType.mono(12, scheme.onSurfaceVariant)),
          ],
          const SizedBox(height: 10),
          if (checking)
            const TipRow(Icons.hourglass_empty, 'Checking it…')
          else if (problems.isNotEmpty) ...[
            const TipRow(Icons.block, 'It can\'t be installed:'),
            for (final p in problems) TipRow(Icons.error_outline, p),
          ] else ...[
            Text(
              perms.isEmpty
                  ? 'It doesn\'t send anything to your computer.'
                  : 'It can do this on the computer your dongle is plugged into:',
              style: CbType.mono(12, scheme.onSurfaceVariant),
            ),
            for (final p in perms) PermissionRow(permission: p),
            if (m.commands.isNotEmpty) CommandList(commands: m.commands),
            if (have != null && install) ...[
              const SizedBox(height: 10),
              Text(
                'You have v${have.version}${have.name == m.name ? '' : ' ("${have.name}")'}; '
                'this is v${m.version}.',
                style: CbType.mono(12, scheme.onSurface),
              ),
              const SizedBox(height: 6),
              SegmentedButton<DuplicateChoice>(
                segments: const [
                  ButtonSegment(value: DuplicateChoice.replace, label: Text('replace')),
                  ButtonSegment(value: DuplicateChoice.keepBoth, label: Text('keep both')),
                ],
                selected: {duplicate ?? DuplicateChoice.replace},
                showSelectedIcon: false,
                onSelectionChanged: (s) => onDuplicate(s.first),
              ),
              const SizedBox(height: 4),
              Text(
                duplicate == DuplicateChoice.keepBoth
                    ? 'Installed beside yours as "${m.name} 2".'
                    : 'Yours is updated: its tiles stay where they are.',
                style: CbType.mono(11, scheme.onSurfaceVariant),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Reads text iOS handed over (a file opened in the app) and reviews it.
Future<void> reviewText(BuildContext context, String text) async {
  if (decodeOrSay(context, text) case final bundle?) await openImportReview(context, bundle);
}

/// Opens the import review when iOS hands the app a `.clipbridge` file:
/// one that launched it, or one opened while it runs. Wraps the home screen,
/// so a file waits until the splash and the welcome are done.
class IncomingFileHost extends ConsumerStatefulWidget {
  final Widget child;

  const IncomingFileHost({super.key, required this.child});

  @override
  ConsumerState<IncomingFileHost> createState() => _IncomingFileHostState();
}

class _IncomingFileHostState extends ConsumerState<IncomingFileHost> {
  late final IncomingFileSource _source = ref.read(incomingFileSourceProvider);
  late final AppLifecycleListener _lifecycle;
  bool _taking = false;

  @override
  void initState() {
    super.initState();
    _source.listen(() => unawaited(_take()));
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_take()));
    // A file that launched the app is already waiting.
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_take()));
  }

  @override
  void dispose() {
    _source.close();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _take() async {
    if (_taking) return;
    _taking = true;
    try {
      final text = await _source.take();
      if (text != null && mounted) await reviewText(context, text);
    } finally {
      _taking = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
