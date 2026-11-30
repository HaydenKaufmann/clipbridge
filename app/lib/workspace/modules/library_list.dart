import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai/chat_screen.dart' show askAiAbout;
import '../../ble/clipbridge_device.dart';
import '../../library/ducky_script.dart';
import '../../library/library_item.dart';
import '../../screens/ducky_import.dart';
import '../../screens/library_editor.dart';
import '../../state/library_controller.dart';
import '../../theme/cb_theme.dart';
import '../../widgets/cb_widgets.dart';
import '../../widgets/key_picker.dart';
import 'block_feedback.dart';

/// The category chip that's selected, shared by the chips, the lists that
/// follow it and the "new item" / import buttons. Null shows them all.
final libraryFilterProvider = NotifierProvider<LibraryFilter, int?>(LibraryFilter.new);

class LibraryFilter extends Notifier<int?> {
  @override
  int? build() => null;

  void select(int? categoryId) => state = categoryId;
}

/// Sends a text item or plays a shortcut or macro, and says how it went,
/// calling it [displayName] if given (a tool button for a sensitive item
/// doesn't show the item's own name).
Future<void> runLibraryItem(
  BuildContext context,
  WidgetRef ref,
  LibraryItem item, {
  String? displayName,
}) async {
  unawaited(HapticFeedback.selectionClick());
  final name = displayName ?? item.name;
  String message;
  try {
    await ref.read(libraryProvider.notifier).run(item);
    message = item.kind == LibraryKind.text ? 'Sent $name' : 'Played $name';
  } on StateError catch (e) {
    // Not connected, or the dongle can't play this item (its message says which).
    message = e.message;
  } on ClipBridgeWriteException catch (e) {
    message = e.message;
  } catch (e) {
    message = '$e';
  }
  if (context.mounted) showBlockNotice(context, message);
}

/// Deletes [item], offering undo.
Future<void> deleteLibraryItem(BuildContext context, WidgetRef ref, LibraryItem item) async {
  final library = ref.read(libraryProvider.notifier);
  await library.delete(item);
  if (!context.mounted) return;
  showBlockNotice(
    context,
    'Deleted ${item.name}',
    action: SnackBarAction(label: 'Undo', onPressed: () => library.restore(item)),
  );
}

/// Opens the editor on a new text item in the selected category.
Future<void> newLibraryItem(BuildContext context, WidgetRef ref) => openLibraryEditor(
  context,
  LibraryItem(
    categoryId: ref.read(libraryFilterProvider) ?? Category.unsortedId,
    name: '',
    kind: LibraryKind.text,
    steps: const [],
  ),
);

/// The Library's + button: a new item, or a DuckyScript imported as a macro.
Future<void> addToLibrary(BuildContext context, WidgetRef ref) async {
  final pick = await showModalBottomSheet<bool>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('New item'),
            subtitle: const Text('text to send, or a shortcut to press'),
            onTap: () => Navigator.pop(ctx, false),
          ),
          ListTile(
            leading: const Icon(Icons.file_open_outlined),
            title: const Text('Import a DuckyScript'),
            subtitle: const Text('a payload file or pasted script, saved as a macro'),
            onTap: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    ),
  );
  if (pick == null || !context.mounted) return;
  await (pick ? importDuckyScript(context, ref) : newLibraryItem(context, ref));
}

/// Imports a DuckyScript as a macro into the selected category.
Future<void> importDuckyScript(BuildContext context, WidgetRef ref) async {
  final saved = await openDuckyImport(
    context,
    categoryId: ref.read(libraryFilterProvider) ?? Category.unsortedId,
  );
  if (saved != null && context.mounted) {
    showBlockNotice(context, 'Imported ${saved.name}. Tap it to play.');
  }
}

/// Send/play, edit, copy and delete for one item.
Future<void> showLibraryItemActions(BuildContext context, WidgetRef ref, LibraryItem item) async {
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
              unawaited(runLibraryItem(context, ref, item));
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
                showBlockNotice(context, 'Copied');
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
                showBlockNotice(context, 'Copied as DuckyScript');
              },
            ),
          ListTile(
            leading: const Icon(Icons.auto_awesome_outlined),
            title: const Text('Ask AI about this'),
            onTap: () {
              Navigator.pop(ctx);
              unawaited(
                item.text == null
                    ? askAiAbout(
                        context,
                        ref,
                        DuckyScript.export(item.steps, name: item.name),
                        from: 'My "${item.name}" macro from my Library, as DuckyScript',
                      )
                    : askAiAbout(
                        context,
                        ref,
                        item.text!,
                        from: 'My "${item.name}" item from my Library',
                      ),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Delete'),
            onTap: () {
              Navigator.pop(ctx);
              unawaited(deleteLibraryItem(context, ref, item));
            },
          ),
        ],
      ),
    ),
  );
}

/// Library items grouped by category: tap to send or play, ⋯ for more.
/// Shows the category picked in [libraryFilterProvider], or always [category]
/// if one is given. Fills the space it's given.
///
/// Sensitive categories show as locked until Face ID (they lock again when
/// the app is hidden; see WorkspaceShell).
class LibraryList extends ConsumerStatefulWidget {
  final int? category;

  const LibraryList({super.key, this.category});

  @override
  ConsumerState<LibraryList> createState() => _LibraryListState();
}

class _LibraryListState extends ConsumerState<LibraryList> {
  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider);
    final unlocked = ref.watch(unlockedCategoriesProvider);
    final searching = ref.watch(librarySearchProvider).isNotEmpty;
    final filter = widget.category ?? ref.watch(libraryFilterProvider);
    return library.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Couldn\'t load the library: $e')),
      data: (data) => _LibraryEntries(
        data: data,
        filter: filter,
        unlocked: unlocked,
        searching: searching,
        onRun: (item) => runLibraryItem(context, ref, item),
        onMore: (item) => showLibraryItemActions(context, ref, item),
        onAdd: () => unawaited(newLibraryItem(context, ref)),
        onUnlock: (c) async {
          final ok = await ref.read(unlockedCategoriesProvider.notifier).unlock(c);
          if (!ok && context.mounted) showBlockNotice(context, 'Couldn\'t unlock ${c.name}.');
        },
      ),
    );
  }
}

/// The "grep library" box; filters every [LibraryList].
class LibrarySearchField extends ConsumerStatefulWidget {
  const LibrarySearchField({super.key});

  @override
  ConsumerState<LibrarySearchField> createState() => _LibrarySearchFieldState();
}

class _LibrarySearchFieldState extends ConsumerState<LibrarySearchField> {
  late final _search = TextEditingController(text: ref.read(librarySearchProvider));

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.read(librarySearchProvider.notifier);
    return SearchField(
      hint: 'search library',
      controller: _search,
      searching: ref.watch(librarySearchProvider).isNotEmpty,
      onChanged: query.set,
      onClear: () {
        _search.clear();
        query.set('');
      },
    );
  }
}

/// ALL, each category (hold to edit) and +; sets [libraryFilterProvider].
class LibraryCategoryChips extends ConsumerWidget {
  final EdgeInsets padding;

  const LibraryCategoryChips({super.key, this.padding = CategoryChipRow.defaultPadding});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(libraryProvider).value;
    if (data == null) return const SizedBox.shrink();
    final filter = ref.read(libraryFilterProvider.notifier);
    return CategoryChipRow(
      categories: data.categories,
      selected: ref.watch(libraryFilterProvider),
      unlocked: ref.watch(unlockedCategoriesProvider),
      padding: padding,
      onSelect: filter.select,
      onEdit: (c) => showCategorySheet(context, ref, existing: c),
      onAdd: () async {
        final c = await showCategorySheet(context, ref);
        if (c != null) filter.select(c.id);
      },
    );
  }
}

class CategoryChipRow extends StatelessWidget {
  static const defaultPadding = EdgeInsets.fromLTRB(20, 10, 14, 6);

  final List<Category> categories;
  final int? selected;
  final Set<int> unlocked;
  final ValueChanged<int?> onSelect;
  final ValueChanged<Category> onEdit;
  final VoidCallback onAdd;
  final EdgeInsets padding;

  const CategoryChipRow({
    super.key,
    required this.categories,
    required this.selected,
    required this.unlocked,
    required this.onSelect,
    required this.onEdit,
    required this.onAdd,
    this.padding = defaultPadding,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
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

class _LibraryEntries extends StatelessWidget {
  final LibraryState data;
  final int? filter;
  final Set<int> unlocked;
  final bool searching;
  final ValueChanged<LibraryItem> onRun;
  final ValueChanged<LibraryItem> onMore;
  final ValueChanged<Category> onUnlock;

  /// Starts a new item: offered under a short list, so the space below a
  /// few items (or none) says what it's for.
  final VoidCallback onAdd;

  /// Fewer items than this and the list ends with an add button.
  static const _few = 4;

  const _LibraryEntries({
    required this.onAdd,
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
          // The first heading sits at the top; later ones get room above.
          padding: EdgeInsets.fromLTRB(0, children.isEmpty ? 2 : 12, 0, 8),
          child: Row(
            children: [
              Expanded(child: SectionLabel(c.name)),
              if (open) Text('${items.length}', style: CbType.mono(11, scheme.onSurfaceVariant)),
            ],
          ),
        ),
      );
      if (!open) {
        children.add(LockedCategoryCard(onUnlock: () => onUnlock(c)));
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
            child: LibraryItemTile(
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
        // Scrolls if a page leaves the list little room.
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GliderMark(size: 30, color: scheme.outlineVariant),
                const SizedBox(height: 16),
                Text(
                  searching ? 'no matches' : 'Save text, shortcuts and macros you reuse.',
                  textAlign: TextAlign.center,
                  style: CbType.prose(13, scheme.onSurfaceVariant),
                ),
                if (!searching) ...[
                  const SizedBox(height: 14),
                  FilledButton.tonalIcon(
                    onPressed: onAdd,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('ADD YOUR FIRST SNIPPET'),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }
    final count = data.items.where((i) => filter == null || i.categoryId == filter).length;
    if (!searching && count < _few) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: OutlinedButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('add a snippet'),
          ),
        ),
      );
    }
    return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), children: children);
  }
}

class LockedCategoryCard extends StatelessWidget {
  final VoidCallback onUnlock;

  const LockedCategoryCard({super.key, required this.onUnlock});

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

class LibraryItemTile extends StatelessWidget {
  final LibraryItem item;
  final bool sensitive;
  final VoidCallback onTap;
  final VoidCallback onMore;

  const LibraryItemTile({
    super.key,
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
                          LibraryKindBadge(kind: item.kind),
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

class LibraryKindBadge extends StatelessWidget {
  final LibraryKind kind;

  const LibraryKindBadge({super.key, required this.kind});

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
      child: Text(kind.badge, style: CbType.button(9, color)),
    );
  }
}
