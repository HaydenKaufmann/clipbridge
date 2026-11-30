import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai/chat_screen.dart' show askAiAbout;
import '../../history/clip_entry.dart';
import '../../library/library_item.dart';
import '../../screens/library_editor.dart';
import '../../state/history_controller.dart';
import '../../theme/cb_theme.dart';
import '../../widgets/cb_widgets.dart';
import '../../widgets/walkthrough.dart';
import 'block_feedback.dart';
import 'clipboard_actions.dart';

/// The history of what was sent (and fetched): tap to send again, hold for
/// more, swipe left to delete. Fills the space it's given. Filtered by
/// [HistorySearchField] if there is one.
class HistoryList extends ConsumerWidget {
  const HistoryList({super.key});

  Future<void> _send(BuildContext context, WidgetRef ref, ClipEntry e) async {
    final message = await ref.read(clipboardActionsProvider.notifier).send(e.text);
    if (message != null && context.mounted) showBlockNotice(context, message);
  }

  void _saveToLibrary(BuildContext context, ClipEntry e) =>
      unawaited(openLibraryEditor(context, LibraryItem.text(e.text)));

  Future<void> _delete(BuildContext context, WidgetRef ref, ClipEntry e) async {
    final history = ref.read(historyProvider.notifier);
    await history.delete(e);
    if (!context.mounted) return;
    showBlockNotice(
      context,
      'Deleted',
      action: SnackBarAction(label: 'Undo', onPressed: () => history.restore(e)),
    );
  }

  Future<void> _showActions(BuildContext context, WidgetRef ref, ClipEntry e) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.keyboard),
              title: const Text('Type on computer'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_send(context, ref, e));
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Copy to phone clipboard'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(Clipboard.setData(ClipboardData(text: e.text)));
                showBlockNotice(context, 'Copied');
              },
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome_outlined),
              title: const Text('Ask AI about this'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(
                  askAiAbout(
                    context,
                    ref,
                    e.text,
                    from: e.fromComputer
                        ? 'I copied this on my computer'
                        : 'I sent this to my computer',
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.bookmark_add_outlined),
              title: const Text('Save to library'),
              onTap: () {
                Navigator.pop(ctx);
                _saveToLibrary(context, e);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_delete(context, ref, e));
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(historyProvider);
    final searching = ref.watch(searchQueryProvider).isNotEmpty;
    return history.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Couldn\'t load history: $e')),
      data: (entries) => entries.isEmpty
          ? EmptyHistory(searching: searching)
          : _HistoryEntries(
              entries: entries,
              showSections: !searching,
              onTap: (e) => _send(context, ref, e),
              onLongPress: (e) => _showActions(context, ref, e),
              onSave: (e) => _saveToLibrary(context, e),
              onDelete: (e) => _delete(context, ref, e),
            ),
    );
  }
}

/// The "grep history" box; filters every [HistoryList].
class HistorySearchField extends ConsumerStatefulWidget {
  const HistorySearchField({super.key});

  @override
  ConsumerState<HistorySearchField> createState() => _HistorySearchFieldState();
}

class _HistorySearchFieldState extends ConsumerState<HistorySearchField> {
  late final _search = TextEditingController(text: ref.read(searchQueryProvider));

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.read(searchQueryProvider.notifier);
    return SearchField(
      hint: 'search history',
      controller: _search,
      searching: ref.watch(searchQueryProvider).isNotEmpty,
      onChanged: query.set,
      onClear: () {
        _search.clear();
        query.set('');
      },
    );
  }
}

class EmptyHistory extends ConsumerWidget {
  final bool searching;
  const EmptyHistory({super.key, required this.searching});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    // The walkthrough's first step says this already; don't say it twice.
    final coached = ref.watch(walkthroughProvider) == 0;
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
              if (!coached || searching)
                Text(
                  searching
                      ? 'no matches'
                      : 'Copy text or an image on your phone,\nthen tap SEND CLIPBOARD.\n'
                            'Text you send shows up here.',
                  textAlign: TextAlign.center,
                  style: CbType.prose(13, scheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HistoryEntries extends StatelessWidget {
  final List<ClipEntry> entries;
  final bool showSections;
  final void Function(ClipEntry) onTap;
  final void Function(ClipEntry) onLongPress;
  final void Function(ClipEntry) onSave;
  final void Function(ClipEntry) onDelete;

  const _HistoryEntries({
    required this.entries,
    required this.showSections,
    required this.onTap,
    required this.onLongPress,
    required this.onSave,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    String? section;
    for (final e in entries) {
      const s = 'Recent';
      if (showSections && s != section) {
        section = s;
        items.add(Padding(padding: const EdgeInsets.fromLTRB(0, 12, 0, 8), child: SectionLabel(s)));
      }
      items.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: ClipTile(
            entry: e,
            onTap: () => onTap(e),
            onLongPress: () => onLongPress(e),
            onSave: () => onSave(e),
            onDelete: () => onDelete(e),
          ),
        ),
      );
    }
    return ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 8), children: items);
  }
}

class ClipTile extends StatelessWidget {
  final ClipEntry entry;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onSave;
  final VoidCallback onDelete;

  const ClipTile({
    super.key,
    required this.entry,
    required this.onTap,
    required this.onLongPress,
    required this.onSave,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final failed = entry.sendCount == 0 && !entry.fromComputer;
    final meta = entry.fromComputer
        ? 'from computer · ${_relative(entry.lastUsedAt)}'
        : failed
        ? 'not sent · tap to retry'
        : '${_relative(entry.lastUsedAt)} · ×${entry.sendCount}';
    final radius = BorderRadius.circular(6);

    return Dismissible(
      key: ValueKey(entry.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: radius),
        child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
      ),
      onDismissed: (_) => onDelete(),
      child: Material(
        color: CbColors.card(scheme),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: CbColors.grid(scheme)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 0, 6),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    hint: failed ? 'Double tap to retry' : 'Double tap to send again',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.text.trim().replaceAll(RegExp(r'\s+'), ' '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: CbType.mono(13, scheme.onSurface),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          meta,
                          style: CbType.mono(11, failed ? scheme.error : scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Save to library',
                  icon: Icon(Icons.bookmark_add_outlined, size: 18, color: scheme.onSurfaceVariant),
                  onPressed: onSave,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _relative(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    if (d.inDays < 7) return '${d.inDays} d ago';
    return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  }
}
