import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../history/clip_entry.dart';
import '../library/library_item.dart';
import '../screens/library_editor.dart';
import '../state/dongle_controller.dart';
import '../state/history_controller.dart';
import '../state/layout_controller.dart';
import '../state/library_controller.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import '../workspace/modules/block_feedback.dart';
import '../workspace/modules/clipboard_actions.dart';
import '../workspace/modules/library_list.dart';
import '../workspace/role_colors.dart';
import 'app_screen.dart';
import 'apps.dart';
import 'home_edits.dart';
import 'home_grid.dart';
import 'pixel_icons.dart';

/// Every app you can open, A–Z: built in, your own and from the Store.
/// Retired ones (History, folded into Clipboard) are left out.
List<AppSpec> allApps(AppCatalog catalog) => [
  for (final a in catalog.all)
    if (a.id != AppIds.history) a,
]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

/// Puts [app]'s icon on the current home screen, if it isn't there, and
/// says so.
Future<void> addAppToHome(BuildContext context, WidgetRef ref, AppSpec app) async {
  final stored = ref.read(activeLayoutProvider).value;
  if (stored == null) return;
  if (systemPageApps.contains(app.id)) {
    showBlockNotice(context, '${app.name} is always on the first page.');
    return;
  }
  if (stored.layout.home.hasIcon(app.id)) {
    showBlockNotice(context, '${app.name} is already on your home screen.');
    return;
  }
  await ref
      .read(layoutsProvider.notifier)
      .edit(stored.id, (l) => l.copyWith(home: l.home.addIcon(app.id)));
  if (context.mounted) showBlockNotice(context, 'Added ${app.name} to your home screen.');
}

/// An app as a row: its icon and name. Tap opens it; hold offers to add it
/// to the home screen.
class AppRow extends ConsumerWidget {
  final AppSpec app;
  final VoidCallback onOpen;

  const AppRow({super.key, required this.app, required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: app.name,
      onLongPressHint: 'add to home screen',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onOpen,
        onLongPress: () {
          unawaited(HapticFeedback.mediumImpact());
          unawaited(addAppToHome(context, ref, app));
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              AppIcon(app: app, size: 40, color: roleColors(scheme, app.accent)),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  app.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CbType.mono(15, scheme.onSurface),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens search over the home screen. [home] is the home screen's context:
/// what a result does (open an app, send) happens there, after search
/// closes, so its notices show on the home screen.
Future<void> openHomeSearch(BuildContext home) => Navigator.of(home).push(
  PageRouteBuilder<void>(
    opaque: false,
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (_, _, _) => HomeSearchScreen(home: home),
    transitionsBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, -0.04), end: Offset.zero).animate(curved),
          child: child,
        ),
      );
    },
  ),
);

/// One search box across apps, library items and clipboard history.
/// Tapping a library item or a clip sends it (or, with no dongle, opens
/// Dongles); holding one offers more. Locked library categories aren't
/// searched.
class HomeSearchScreen extends ConsumerStatefulWidget {
  final BuildContext home;

  const HomeSearchScreen({super.key, required this.home});

  @override
  ConsumerState<HomeSearchScreen> createState() => _HomeSearchScreenState();
}

class _HomeSearchScreenState extends ConsumerState<HomeSearchScreen> {
  final _query = TextEditingController();

  static const _maxApps = 6;
  static const _maxItems = 20;

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  /// Closes search, then does [then] on the home screen.
  void _closeThen(void Function(BuildContext home) then) {
    Navigator.of(context).pop();
    if (widget.home.mounted) then(widget.home);
  }

  /// Sends from the home screen; without a connected dongle, opens Dongles.
  void _send(void Function(BuildContext home) send) => _closeThen((home) {
    if (ref.read(dongleProvider).canSend) {
      send(home);
    } else {
      unawaited(openApp(home, AppIds.dongles));
    }
  });

  void _sendItem(LibraryItem item) => _send((home) => unawaited(runLibraryItem(home, ref, item)));

  void _sendClip(ClipEntry e) => _send((home) async {
    final message = await ref.read(clipboardActionsProvider.notifier).send(e.text);
    if (message != null && home.mounted) showBlockNotice(home, message);
  });

  Future<void> _clipActions(ClipEntry e) async {
    final scheme = Theme.of(context).colorScheme;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheet) {
        void then(VoidCallback f) {
          Navigator.pop(sheet);
          f();
        }

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.copy),
                title: const Text('Copy to phone'),
                onTap: () => then(() {
                  unawaited(Clipboard.setData(ClipboardData(text: e.text)));
                  showBlockNotice(context, 'Copied');
                }),
              ),
              ListTile(
                leading: const Icon(Icons.bookmark_add_outlined),
                title: const Text('Save to library'),
                onTap: () => then(
                  () => _closeThen(
                    (home) => unawaited(openLibraryEditor(home, LibraryItem.text(e.text))),
                  ),
                ),
              ),
              ListTile(
                leading: Icon(Icons.open_in_new, color: scheme.onSurfaceVariant),
                title: const Text('Open in Clipboard'),
                onTap: () =>
                    then(() => _closeThen((home) => unawaited(openApp(home, AppIds.clipboard)))),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final q = _query.text.trim().toLowerCase();
    bool hit(String s) => s.toLowerCase().contains(q);

    final apps = q.isEmpty
        ? const <AppSpec>[]
        : allApps(ref.watch(appCatalogProvider)).where((a) => hit(a.name)).take(_maxApps).toList();

    final library = ref.watch(libraryProvider).value;
    final unlocked = ref.watch(unlockedCategoriesProvider);
    final items = <LibraryItem>[
      if (library != null)
        for (final i in library.items)
          if (!library.category(i.categoryId).sensitive || unlocked.contains(i.categoryId))
            if (q.isEmpty || hit(i.searchText)) i,
    ];
    if (q.isEmpty) items.sort((a, b) => b.useCount.compareTo(a.useCount));
    final shownItems = items.take(q.isEmpty ? 5 : _maxItems).toList();

    final clips = [
      for (final e in ref.watch(historyProvider).value ?? const <ClipEntry>[])
        if (q.isEmpty || hit(e.text)) e,
    ].take(q.isEmpty ? 5 : _maxItems).toList();

    final nothing = apps.isEmpty && shownItems.isEmpty && clips.isEmpty;

    Widget section(String label) =>
        Padding(padding: const EdgeInsets.fromLTRB(0, 16, 0, 6), child: SectionLabel(label));

    Widget sendRow({
      required String title,
      String? subtitle,
      required IconData icon,
      required VoidCallback onTap,
      required VoidCallback onHold,
      required String semantics,
    }) => Semantics(
      button: true,
      label: semantics,
      onLongPressHint: 'more',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        onLongPress: () {
          unawaited(HapticFeedback.mediumImpact());
          onHold();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Row(
            children: [
              Icon(icon, size: 18, color: scheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: CbType.mono(14, scheme.onSurface),
                    ),
                    if (subtitle != null && subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: CbType.mono(12, scheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              Icon(Icons.north_east, size: 16, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );

    return Scaffold(
      backgroundColor: scheme.surface,
      body: CellBackground(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _query,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        style: CbType.mono(15, scheme.onSurface),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: 'Search everything',
                          prefixIcon: Padding(
                            padding: const EdgeInsets.all(12),
                            child: PixelIcon('search', size: 18, color: scheme.onSurfaceVariant),
                          ),
                          suffixIcon: _query.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear',
                                  onPressed: _query.clear,
                                  icon: const Icon(Icons.close, size: 18),
                                ),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('cancel'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: nothing
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Text(
                            q.isEmpty
                                ? 'Type to find an app, a saved snippet or something you sent.'
                                : 'Nothing matches "${_query.text.trim()}".',
                            textAlign: TextAlign.center,
                            style: CbType.prose(13, scheme.onSurfaceVariant),
                          ),
                        ),
                      )
                    : ListView(
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                        children: [
                          if (apps.isNotEmpty) ...[
                            section('Apps'),
                            for (final a in apps)
                              AppRow(
                                app: a,
                                onOpen: () => _closeThen((home) => unawaited(openApp(home, a.id))),
                              ),
                          ],
                          if (shownItems.isNotEmpty) ...[
                            section(q.isEmpty ? 'Most used' : 'Library'),
                            for (final i in shownItems)
                              sendRow(
                                title: i.name,
                                subtitle: i.preview,
                                icon: Icons.bookmark_outline,
                                semantics: 'Send ${i.name}',
                                onTap: () => _sendItem(i),
                                onHold: () => unawaited(showLibraryItemActions(context, ref, i)),
                              ),
                          ],
                          if (clips.isNotEmpty) ...[
                            section(q.isEmpty ? 'Recently sent' : 'Clipboard'),
                            for (final e in clips)
                              sendRow(
                                title: e.text.replaceAll(RegExp(r'\s+'), ' ').trim(),
                                icon: e.fromComputer ? Icons.download_outlined : Icons.history,
                                semantics: 'Send again: ${e.text}',
                                onTap: () => _sendClip(e),
                                onHold: () => unawaited(_clipActions(e)),
                              ),
                          ],
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
