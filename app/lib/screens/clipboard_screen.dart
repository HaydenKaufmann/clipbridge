import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pasteboard/pasteboard.dart';

import '../ble/clipbridge_device.dart';
import '../history/clip_entry.dart';
import '../library/library_item.dart';
import '../media/image_prep.dart';
import '../state/dongle_controller.dart';
import '../state/history_controller.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import '../widgets/status_card.dart';
import '../widgets/walkthrough.dart';
import 'app_shell.dart';
import 'library_editor.dart';

/// The main tab: send what's on the phone's clipboard, and the history of what was sent.
class ClipboardScreen extends ConsumerStatefulWidget {
  const ClipboardScreen({super.key});

  @override
  ConsumerState<ClipboardScreen> createState() => _ClipboardScreenState();
}

class _ClipboardScreenState extends ConsumerState<ClipboardScreen> {
  final _search = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _snack(String msg, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), action: action));
  }

  String _errorText(Object e) => switch (e) {
    ArgumentError(:final message) => '$message',
    StateError() => 'Not connected to a paired dongle. Saved to history.',
    ClipBridgeWriteException(:final message) => message,
    _ => '$e',
  };

  Future<void> _send(String text) async {
    if (text.trim().isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await ref.read(historyProvider.notifier).send(text);
      final toClipboard = ref.read(dongleProvider).status?.clipboardMode ?? false;
      _snack(toClipboard ? 'Copied to your computer\'s clipboard' : 'Typed on your computer');
    } catch (e) {
      _snack(_errorText(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendClipboard() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (text.isNotEmpty) {
      await _send(text);
      return;
    }
    final image = await Pasteboard.image;
    if (image == null || image.isEmpty) {
      _snack('Your phone\'s clipboard is empty. Copy some text or an image first.');
      return;
    }
    await _sendImage(image);
  }

  /// Copies the computer's clipboard onto this phone (needs the desktop agent).
  Future<void> _fetchFromComputer() async {
    if (_sending) return;
    final dongle = ref.read(dongleProvider.notifier);
    if (!ref.read(dongleProvider).canSend) {
      _snack('Not connected to a paired dongle.');
      return;
    }
    if (!dongle.canFetch) {
      _snack('Update the dongle\'s firmware to get your computer\'s clipboard.');
      return;
    }
    setState(() => _sending = true);
    try {
      final clip = await dongle.fetchFromComputer();
      final text = clip.text;
      if (text == null || text.isEmpty) {
        _snack('Your computer\'s clipboard has nothing this phone can take.');
        return;
      }
      await Clipboard.setData(ClipboardData(text: text));
      await ref.read(historyProvider.notifier).addFromComputer(text);
      _snack('Copied your computer\'s clipboard to this phone');
    } on ClipBridgeWriteException catch (e) {
      _snack(
        e.code == ClipBridgeWriteException.needsAgent
            ? 'Start the ClipBridge agent on your computer to get its clipboard.'
            : e.message,
      );
    } catch (e) {
      _snack(_errorText(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Images aren't kept in history; they go straight to the computer.
  Future<void> _sendImage(Uint8List encoded) async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      final prepared = await prepareImage(encoded);
      await ref.read(dongleProvider.notifier).sendPayload(prepared.mime, prepared.bytes);
      _snack('Image (${prepared.width}×${prepared.height}) copied to your computer\'s clipboard');
    } catch (e) {
      _snack(_errorText(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _compose() async {
    final controller = TextEditingController();
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(ctx).viewInsets.bottom + 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SectionLabel('Type something to send'),
            const SizedBox(height: 8),
            TextField(
              controller: controller,
              autofocus: true,
              minLines: 3,
              maxLines: 8,
              decoration: const InputDecoration(hintText: 'it goes straight to your computer'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('SEND'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (text != null) await _send(text);
  }

  void _saveToLibrary(ClipEntry e) =>
      unawaited(openLibraryEditor(context, LibraryItem.text(e.text)));

  Future<void> _delete(ClipEntry e) async {
    await ref.read(historyProvider.notifier).delete(e);
    _snack(
      'Deleted',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => ref.read(historyProvider.notifier).restore(e),
      ),
    );
  }

  Future<void> _showActions(ClipEntry e) async {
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
                unawaited(_send(e.text));
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Copy to phone clipboard'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(Clipboard.setData(ClipboardData(text: e.text)));
                _snack('Copied');
              },
            ),
            ListTile(
              leading: const Icon(Icons.bookmark_add_outlined),
              title: const Text('Save to library'),
              onTap: () {
                Navigator.pop(ctx);
                _saveToLibrary(e);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_delete(e));
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showHelp() => showHelpSheet(
    context,
    title: 'CLIPBOARD',
    tips: const [
      (
        Icons.content_paste_go,
        'SEND CLIPBOARD sends whatever your phone last copied: text or an image.',
      ),
      (
        Icons.download_outlined,
        'The arrow gets your computer\'s clipboard onto this phone. It needs the ClipBridge agent.',
      ),
      (Icons.edit_outlined, 'The pencil lets you type something to send instead.'),
      (
        Icons.touch_app_outlined,
        'Tap a history item to send it again. Hold it for more: copy, save, delete.',
      ),
      (
        Icons.bookmark_add_outlined,
        'Save the things you reuse to the LIBRARY, where you can name and sort them.',
      ),
      (Icons.swipe_left_outlined, 'Swipe an item left to delete it.'),
      (Icons.lock_outline, 'Everything is encrypted between this phone and your dongle.'),
    ],
    onReplayWalkthrough: ref.read(walkthroughProvider.notifier).start,
  );

  @override
  Widget build(BuildContext context) {
    final dongle = ref.watch(dongleProvider);
    final history = ref.watch(historyProvider);
    final searching = ref.watch(searchQueryProvider).isNotEmpty;
    final scheme = Theme.of(context).colorScheme;
    final progress = dongle.progress;

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'CLIPBRIDGE',
                showMark: true,
                actions: [HelpButton(onPressed: _showHelp)],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: StatusCard(
                  onOpenDetails: () =>
                      ref.read(selectedTabProvider.notifier).select(SelectedTab.dongle),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: SearchField(
                  hint: 'grep history',
                  controller: _search,
                  searching: searching,
                  onChanged: ref.read(searchQueryProvider.notifier).set,
                  onClear: () {
                    _search.clear();
                    ref.read(searchQueryProvider.notifier).set('');
                  },
                ),
              ),
              Expanded(
                child: history.when(
                  loading: () => const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(child: Text('Couldn\'t load history: $e')),
                  data: (entries) => entries.isEmpty
                      ? _EmptyHistory(searching: searching)
                      : _HistoryList(
                          entries: entries,
                          showSections: !searching,
                          onTap: (e) => _send(e.text),
                          onLongPress: _showActions,
                          onSave: _saveToLibrary,
                          onDelete: _delete,
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (progress != null)
              LinearProgressIndicator(
                value: progress > 0 ? progress : null,
                minHeight: 3,
                backgroundColor: scheme.outlineVariant,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: 'Sends whatever your phone last copied',
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          boxShadow: _sending ? null : CbColors.glow(scheme, blur: 18),
                        ),
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(54),
                            textStyle: const TextStyle(
                              fontFamily: CbFonts.pixel,
                              fontSize: 16,
                              letterSpacing: 1,
                            ),
                          ),
                          onPressed: _sending ? null : _sendClipboard,
                          icon: _sending
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.content_paste_go),
                          label: Text(
                            progress != null && progress < 1
                                ? 'SENDING ${(progress * 100).round()}%'
                                : 'SEND CLIPBOARD',
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox.square(
                    dimension: 54,
                    child: SquareIconButton(
                      tooltip: 'Get your computer\'s clipboard',
                      onPressed: _sending ? null : _fetchFromComputer,
                      child: const Icon(Icons.download_outlined),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox.square(
                    dimension: 54,
                    child: SquareIconButton(
                      tooltip: 'Type something to send',
                      onPressed: _sending ? null : _compose,
                      child: const Icon(Icons.edit_outlined),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyHistory extends StatelessWidget {
  final bool searching;
  const _EmptyHistory({required this.searching});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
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
                  : 'Copy text or an image on your phone,\nthen tap SEND CLIPBOARD.\n'
                        'Text you send shows up here.',
              textAlign: TextAlign.center,
              style: CbType.mono(13, scheme.onSurfaceVariant).copyWith(height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryList extends StatelessWidget {
  final List<ClipEntry> entries;
  final bool showSections;
  final void Function(ClipEntry) onTap;
  final void Function(ClipEntry) onLongPress;
  final void Function(ClipEntry) onSave;
  final void Function(ClipEntry) onDelete;

  const _HistoryList({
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
          child: _ClipTile(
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

class _ClipTile extends StatelessWidget {
  final ClipEntry entry;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onSave;
  final VoidCallback onDelete;

  const _ClipTile({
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
