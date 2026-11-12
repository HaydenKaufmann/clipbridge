import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/clipbridge_device.dart';
import '../library/ducky_script.dart';
import '../library/library_item.dart';
import '../state/library_controller.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import '../widgets/key_picker.dart';
import 'ducky_import.dart';
import 'library_editor.dart';

/// Saved text, shortcuts and macros, sorted into categories.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _search = TextEditingController();

  /// The category chip that's selected; null shows them all.
  int? _filter;

  /// Sensitive categories lock again whenever the app leaves the screen.
  late final _lifecycle = AppLifecycleListener(
    onHide: () => ref.read(unlockedCategoriesProvider.notifier).lockAll(),
  );

  @override
  void initState() {
    super.initState();
    _lifecycle; // start listening
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _search.dispose();
    super.dispose();
  }

  void _snack(String msg, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), action: action));
  }

  Future<void> _run(LibraryItem item) async {
    unawaited(HapticFeedback.selectionClick());
    try {
      await ref.read(libraryProvider.notifier).run(item);
      _snack(item.kind == LibraryKind.text ? 'Sent ${item.name}' : 'Played ${item.name}');
    } on StateError {
      _snack('Not connected to a paired dongle.');
    } on ClipBridgeWriteException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _delete(LibraryItem item) async {
    await ref.read(libraryProvider.notifier).delete(item);
    _snack(
      'Deleted ${item.name}',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => ref.read(libraryProvider.notifier).restore(item),
      ),
    );
  }

  Future<void> _newItem(LibraryState data) async {
    final category = _filter ?? Category.unsortedId;
    await openLibraryEditor(
      context,
      LibraryItem(categoryId: category, name: '', kind: LibraryKind.text, steps: const []),
    );
  }

  Future<void> _import() async {
    final saved = await openDuckyImport(context, categoryId: _filter ?? Category.unsortedId);
    if (saved != null) _snack('Imported ${saved.name}. Tap it to play.');
  }

  Future<void> _showActions(LibraryItem item) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(item.kind == LibraryKind.text ? Icons.send : Icons.play_arrow),
              title: Text(item.kind == LibraryKind.text ? 'Send to computer' : 'Play on computer'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_run(item));
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(openLibraryEditor(context, item));
              },
            ),
            if (item.text case final text?)
              ListTile(
                leading: const Icon(Icons.copy),
                title: const Text('Copy to phone clipboard'),
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(Clipboard.setData(ClipboardData(text: text)));
                  _snack('Copied');
                },
              ),
            if (item.kind != LibraryKind.text)
              ListTile(
                leading: const Icon(Icons.code),
                title: const Text('Copy as DuckyScript'),
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(
                    Clipboard.setData(
                      ClipboardData(text: DuckyScript.export(item.steps, name: item.name)),
                    ),
                  );
                  _snack('Copied as DuckyScript');
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_delete(item));
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showHelp() => showHelpSheet(
    context,
    title: 'LIBRARY',
    tips: const [
      (
        Icons.text_fields,
        'TEXT items send like the clipboard: pasted with the agent, typed without it.',
      ),
      (
        Icons.keyboard_command_key,
        'SHORTCUT items press one key combo on your computer, like ⌘⇧4.',
      ),
      (
        Icons.playlist_play,
        'MACRO items play keys, text and pauses in order: ⌘space → "Terminal" → ↵.',
      ),
      (
        Icons.file_open_outlined,
        'Import a DuckyScript as a macro from a file or the clipboard; you review the steps '
            'before saving. Copy a macro out again from its ⋯ menu.',
      ),
      (Icons.touch_app_outlined, 'Tap an item to send or play it. Tap ⋯ to edit, copy or delete.'),
      (Icons.label_outline, 'Hold a category chip to rename it, lock it or delete it.'),
      (
        Icons.lock_outline,
        'Sensitive categories need Face ID to open, and lock again when you leave the app.',
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider);
    final unlocked = ref.watch(unlockedCategoriesProvider);
    final searching = ref.watch(librarySearchProvider).isNotEmpty;
    final data = library.value;

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'LIBRARY',
                actions: [
                  SquareIconButton(
                    tooltip: 'New item',
                    onPressed: data == null ? null : () => _newItem(data),
                    child: const Icon(Icons.add),
                  ),
                  SquareIconButton(
                    tooltip: 'Import DuckyScript',
                    onPressed: data == null ? null : _import,
                    child: const Icon(Icons.file_open_outlined),
                  ),
                  HelpButton(onPressed: _showHelp),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: SearchField(
                  hint: 'grep library',
                  controller: _search,
                  searching: searching,
                  onChanged: ref.read(librarySearchProvider.notifier).set,
                  onClear: () {
                    _search.clear();
                    ref.read(librarySearchProvider.notifier).set('');
                  },
                ),
              ),
              if (data != null)
                _CategoryChips(
                  categories: data.categories,
                  selected: _filter,
                  unlocked: unlocked,
                  onSelect: (id) => setState(() => _filter = id),
                  onEdit: (c) => showCategorySheet(context, ref, existing: c),
                  onAdd: () async {
                    final c = await showCategorySheet(context, ref);
                    if (c != null) setState(() => _filter = c.id);
                  },
                ),
              Expanded(
                child: library.when(
                  loading: () => const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(child: Text('Couldn\'t load the library: $e')),
                  data: (data) => _ItemList(
                    data: data,
                    filter: _filter,
                    unlocked: unlocked,
                    searching: searching,
                    onRun: _run,
                    onMore: _showActions,
                    onUnlock: (c) async {
                      final ok = await ref.read(unlockedCategoriesProvider.notifier).unlock(c);
                      if (!ok) _snack('Couldn\'t unlock ${c.name}.');
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryChips extends StatelessWidget {
  final List<Category> categories;
  final int? selected;
  final Set<int> unlocked;
  final ValueChanged<int?> onSelect;
  final ValueChanged<Category> onEdit;
  final VoidCallback onAdd;

  const _CategoryChips({
    required this.categories,
    required this.selected,
    required this.unlocked,
    required this.onSelect,
    required this.onEdit,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 10, 14, 6),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: KeyChip(
              label: 'ALL',
              tooltip: 'Every category',
              selected: selected == null,
              onTap: () => onSelect(null),
            ),
          ),
          for (final c in categories)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: GestureDetector(
                onLongPress: () => onEdit(c),
                child: KeyChip(
                  label: c.sensitive
                      ? '${unlocked.contains(c.id) ? '🔓' : '🔒'} ${c.name}'
                      : c.name,
                  tooltip: '${c.name} · hold to edit',
                  selected: selected == c.id,
                  onTap: () => onSelect(c.id),
                ),
              ),
            ),
          KeyChip(label: '+', tooltip: 'New category', selected: false, onTap: onAdd),
        ],
      ),
    );
  }
}

class _ItemList extends StatelessWidget {
  final LibraryState data;
  final int? filter;
  final Set<int> unlocked;
  final bool searching;
  final ValueChanged<LibraryItem> onRun;
  final ValueChanged<LibraryItem> onMore;
  final ValueChanged<Category> onUnlock;

  const _ItemList({
    required this.data,
    required this.filter,
    required this.unlocked,
    required this.searching,
    required this.onRun,
    required this.onMore,
    required this.onUnlock,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shown = [
      for (final c in data.categories)
        if (filter == null || filter == c.id) c,
    ];
    final children = <Widget>[];
    var hiddenMatches = false;

    for (final c in shown) {
      final items = data.items.where((i) => i.categoryId == c.id).toList();
      final open = !c.sensitive || unlocked.contains(c.id);
      if (!open && searching) {
        // Locked categories aren't searched; say so rather than show a count.
        hiddenMatches = hiddenMatches || items.isNotEmpty;
        continue;
      }
      if (items.isEmpty && (filter == null || searching)) continue;

      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 12, 0, 8),
          child: Row(
            children: [
              Expanded(child: SectionLabel(c.name)),
              if (open) Text('${items.length}', style: CbType.mono(11, scheme.onSurfaceVariant)),
            ],
          ),
        ),
      );
      if (!open) {
        children.add(_LockedCard(onUnlock: () => onUnlock(c)));
        continue;
      }
      if (items.isEmpty) {
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'nothing here yet · tap + to add',
              style: CbType.mono(12, scheme.onSurfaceVariant),
            ),
          ),
        );
      }
      for (final item in items) {
        children.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _ItemTile(
              item: item,
              sensitive: c.sensitive,
              onTap: () => onRun(item),
              onMore: () => onMore(item),
            ),
          ),
        );
      }
    }

    if (hiddenMatches) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            'locked categories aren\'t searched · unlock them to include them',
            style: CbType.mono(11, scheme.onSurfaceVariant),
          ),
        ),
      );
    }

    if (children.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GliderMark(size: 30, color: scheme.outlineVariant),
              const SizedBox(height: 16),
              Text(
                searching
                    ? 'no matches'
                    : 'Save text, shortcuts and macros you reuse.\n'
                          'Tap + to add one, or save one from history.',
                textAlign: TextAlign.center,
                style: CbType.mono(13, scheme.onSurfaceVariant).copyWith(height: 1.5),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: children);
  }
}

class _LockedCard extends StatelessWidget {
  final VoidCallback onUnlock;

  const _LockedCard({required this.onUnlock});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: CbColors.raised(scheme),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onUnlock,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(Icons.lock_outline, color: scheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'LOCKED · tap to unlock with Face ID',
                  style: CbType.mono(12, scheme.onSurface, weight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ItemTile extends StatelessWidget {
  final LibraryItem item;
  final bool sensitive;
  final VoidCallback onTap;
  final VoidCallback onMore;

  const _ItemTile({
    required this.item,
    required this.sensitive,
    required this.onTap,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final verb = item.kind == LibraryKind.text ? 'send' : 'play';
    return Material(
      color: CbColors.card(scheme),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: CbColors.grid(scheme)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onMore,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 0, 8),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  hint: 'Double tap to $verb',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _KindBadge(kind: item.kind),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: CbType.mono(14, scheme.onSurface, weight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                      // Sensitive text stays hidden even when unlocked; keys and macros are fine.
                      if (sensitive && item.kind == LibraryKind.text) ...[
                        const SizedBox(height: 4),
                        Text('••••••••', style: CbType.mono(12, scheme.onSurfaceVariant)),
                      ] else if (item.preview != item.name) ...[
                        const SizedBox(height: 4),
                        Text(
                          item.preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: CbType.mono(12, scheme.onSurfaceVariant),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'More: edit, copy, delete',
                icon: Icon(Icons.more_horiz, color: scheme.onSurfaceVariant),
                onPressed: onMore,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KindBadge extends StatelessWidget {
  final LibraryKind kind;

  const _KindBadge({required this.kind});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = kind == LibraryKind.text ? scheme.onSurfaceVariant : scheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: color),
      ),
      child: Text(kind.badge, style: CbType.pixel(9, color)),
    );
  }
}
