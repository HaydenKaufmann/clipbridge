import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai/artifacts.dart' show aiExtensionPrefix;
import '../ai/chat_screen.dart' show openSourceChat;
import '../state/layout_controller.dart';
import '../state/navigation.dart';
import '../widgets/cb_widgets.dart';
import '../widgets/walkthrough.dart';
import '../workspace/block_page.dart';
import '../workspace/edit/page_editor.dart';
import '../workspace/edit/theme_picker.dart';
import '../workspace/layout_edits.dart';
import '../workspace/model.dart';
import '../workspace/modules/remote_session.dart';
import '../welcome/first_time_hint.dart';
import '../welcome/welcome.dart';
import 'apps.dart';
import 'home_header.dart';

/// Opens app [appId] full screen, zooming out of [from] (the tile's rect on
/// screen) when given. From inside another app, it replaces that app. With
/// [edit], it opens in edit mode.
Future<void> openApp(BuildContext context, String appId, {Rect? from, bool edit = false}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final app = container.read(appCatalogProvider)[appId];
  if (app == null) return;
  void reset() {
    container.read(editModeProvider.notifier).set(false);
    container.read(liveKeyboardProvider.notifier).set(false);
  }

  reset();
  final nav = Navigator.of(context);
  final route = AppRoute(app: app, from: from);
  final shown = ModalRoute.of(context) is AppRoute ? nav.pushReplacement(route) : nav.push(route);
  if (edit && app.page != null) container.read(editModeProvider.notifier).set(true);
  await shown;
  reset();
}

/// The rect of the widget [context] belongs to, in global coordinates.
Rect? globalRectOf(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// An app's full-screen route: grows out of its tile and shrinks back into it.
class AppRoute extends PageRoute<void> {
  final AppSpec app;
  final Rect? from;

  AppRoute({required this.app, this.from}) : super(settings: RouteSettings(name: '/app/${app.id}'));

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 340);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 260);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondary,
  ) => AppScreen(app: app);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return AnimatedBuilder(
      animation: curved,
      child: child,
      builder: (context, child) {
        final t = curved.value;
        if (t >= 1) return child!;
        final size = MediaQuery.sizeOf(context);
        final full = Offset.zero & size;
        final start =
            from ??
            Rect.fromCenter(
              center: full.center,
              width: size.width * 0.7,
              height: size.height * 0.7,
            );
        final r = Rect.lerp(start, full, t)!;
        return Opacity(
          opacity: (t * 3).clamp(0.0, 1.0),
          child: Transform.translate(
            offset: r.topLeft,
            child: Transform.scale(
              alignment: Alignment.topLeft,
              scaleX: r.width / size.width,
              scaleY: r.height / size.height,
              child: ClipRRect(borderRadius: BorderRadius.circular(28 * (1 - t)), child: child),
            ),
          ),
        );
      },
    );
  }
}

/// The one-off hint an app shows the first time it opens, if it has one.
(String, String)? _hintFor(String appId) => switch (appId) {
  // Chat explains itself on its own setup card.
  Hints.store => (
    'MORE APPS',
    // The list's own footer says to check what each can do; this adds the rest.
    'Add apps and widgets to your home screen. The list is signed, so the app '
        'knows it\'s genuine.',
  ),
  Hints.computerSetup => (
    'INSTALL THE AGENT',
    'With the computer in front of you, tap Install: the dongle opens a terminal and types the '
        'installer. The status turns green when the agent runs; tap it to test it.',
  ),
  _ => null,
};

/// An app, full screen: its page (or, for system apps, its own screen), the
/// dongle header on top and the home bar below.
class AppScreen extends ConsumerWidget {
  final AppSpec app;

  const AppScreen({super.key, required this.app});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    // Read it again: the user may rename it, or change its page.
    final found = ref.watch(appCatalogProvider)[app.id];
    final current = found ?? app;
    if (found == null) {
      // Deleted or uninstalled while open: back home.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
          Navigator.of(context).pop();
        }
      });
    }
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    void home() => unawaited(Navigator.of(context).maybePop());
    // Opened from the welcome checklist, the pill goes back there, not home.
    final fromWelcome = ref.watch(welcomeProvider).value == false;

    if (current.screen case final screen?) {
      return _EdgeSwipe(
        onSwipe: home,
        child: Material(
          color: scheme.surface,
          child: _Dots(
            on: true,
            child: Column(
              children: [
                Expanded(
                  child: MediaQuery.removePadding(
                    context: context,
                    removeBottom: !keyboardUp,
                    child: switch (_hintFor(current.id)) {
                      (final title, final text) => FirstTimeHint(
                        id: current.id,
                        title: title,
                        text: text,
                        child: Builder(builder: screen),
                      ),
                      null => Builder(builder: screen),
                    },
                  ),
                ),
                if (!keyboardUp) HomePill(onHome: home, back: fromWelcome),
              ],
            ),
          ),
        ),
      );
    }

    final stored = ref.watch(activeLayoutProvider).value;
    if (stored == null) {
      return Material(
        color: scheme.surface,
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    final page = current.pageIn(stored.layout)!;
    final saved = stored.layout.page(app.id) != null;
    final coached = page.blocks.any((b) => b.module == 'send_clipboard');
    final editing = ref.watch(editModeProvider);

    // Edits go to the layout's own copy of the page, made on the first edit.
    if (editing && !saved) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        unawaited(
          ref
              .read(layoutsProvider.notifier)
              .edit(stored.id, (l) => l.page(app.id) == null ? l.addPage(page) : l),
        );
      });
    }

    return PopScope(
      // Back leaves edit mode before it leaves the app.
      canPop: !editing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ref.read(editModeProvider.notifier).set(false);
      },
      child: _EdgeSwipe(
        onSwipe: home,
        child: Material(
          color: scheme.surface,
          // The page's dots run on behind the header and the home bar too.
          child: _Dots(
            on: page.background == PageBackground.grid,
            child: Column(
              children: [
                const SafeArea(bottom: false, child: DongleHeader()),
                Expanded(
                  child: MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    removeBottom: !keyboardUp,
                    child: Stack(
                      children: [
                        BlockPage(
                          key: ValueKey(page.id),
                          page: page,
                          editing: editing && saved
                              ? pageEditing(context, ref, stored.id, page)
                              : null,
                          extraActions: [
                            // An AI-made app leads back to the chat that made it.
                            if (!editing && current.id.startsWith(aiExtensionPrefix))
                              SquareIconButton(
                                tooltip: 'Fix in chat',
                                onPressed: () => unawaited(
                                  openSourceChat(context, ref, current.id, current.name),
                                ),
                                child: const Icon(Icons.chat_bubble_outline),
                              ),
                          ],
                        ),
                        // One hint at a time: where the walkthrough can show
                        // (it points at SEND CLIPBOARD and the history), it
                        // takes the place of the screen's own hint.
                        if (!editing && coached)
                          const WalkthroughCard()
                        else if (!editing)
                          if (_hintFor(current.id) case (final title, final text))
                            HintOverlay(id: current.id, title: title, text: text),
                      ],
                    ),
                  ),
                ),
                if (editing && !keyboardUp) _EditToolbar(layoutId: stored.id, page: page),
                if (!keyboardUp) HomePill(onHome: home, back: fromWelcome),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The dot grid behind [child] when [on]; nothing extra when off.
class _Dots extends StatelessWidget {
  final bool on;
  final Widget child;

  const _Dots({required this.on, required this.child});

  @override
  Widget build(BuildContext context) => on ? CellBackground(child: child) : child;
}

/// A swipe in from the left edge goes home (or back), as iOS's back swipe
/// does: easier to reach than the pill, and well away from the system's own
/// swipe up from the bottom edge. Only a thin strip listens, so trackpads
/// and lists keep the rest of the screen.
class _EdgeSwipe extends StatefulWidget {
  final VoidCallback onSwipe;
  final Widget child;

  const _EdgeSwipe({required this.onSwipe, required this.child});

  @override
  State<_EdgeSwipe> createState() => _EdgeSwipeState();
}

class _EdgeSwipeState extends State<_EdgeSwipe> {
  static const _edge = 20.0;
  static const _distance = 80.0;
  static const _speed = 400.0;

  double _dx = 0;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.child,
      Positioned(
        left: 0,
        top: 0,
        bottom: 0,
        width: _edge,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: (_) => _dx = 0,
          onHorizontalDragUpdate: (d) => _dx += d.delta.dx,
          onHorizontalDragEnd: (d) {
            if (_dx > _distance || (d.primaryVelocity ?? 0) > _speed) {
              unawaited(HapticFeedback.lightImpact());
              widget.onSwipe();
            }
          },
        ),
      ),
    ],
  );
}

/// Edit mode's bar at the bottom of an app: undo, theme, page settings, done.
class _EditToolbar extends ConsumerWidget {
  final int layoutId;
  final PageSpec page;

  const _EditToolbar({required this.layoutId, required this.page});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final canUndo = ref.watch(canUndoProvider);
    return Semantics(
      container: true,
      label: 'Editing ${page.title.toLowerCase()}',
      child: Material(
        color: scheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Undo',
                color: scheme.onPrimaryContainer,
                onPressed: canUndo ? () => ref.read(layoutsProvider.notifier).undo(layoutId) : null,
                icon: const Icon(Icons.undo),
              ),
              IconButton(
                tooltip: 'Theme',
                color: scheme.onPrimaryContainer,
                onPressed: () => editTheme(context, layoutId),
                icon: const Icon(Icons.palette_outlined),
              ),
              IconButton(
                tooltip: 'App settings',
                color: scheme.onPrimaryContainer,
                onPressed: () => editPageSettings(context, ref, layoutId, page),
                icon: const Icon(Icons.tune),
              ),
              const Spacer(),
              FilledButton(
                onPressed: () => ref.read(editModeProvider.notifier).set(false),
                child: const Text('DONE'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
