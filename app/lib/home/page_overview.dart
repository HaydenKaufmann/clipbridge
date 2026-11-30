import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/layout_controller.dart';
import '../theme/cb_theme.dart';
import '../workspace/model.dart';
import 'apps.dart';
import 'home_grid.dart';
import 'home_model.dart';

/// Shows every home page small, as on iOS: tick a page to show or hide it,
/// hold and drag one to move it. [pageSize] is a home page's size on
/// screen, so the thumbnails are the real thing scaled down. Every change
/// is saved at once.
Future<void> showPageOverview(BuildContext context, {required Size pageSize}) =>
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close pages',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (_, _, _) => PageOverview(pageSize: pageSize),
      transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween(
            begin: 1.06,
            end: 1.0,
          ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
    );

class PageOverview extends ConsumerWidget {
  final Size pageSize;

  const PageOverview({super.key, required this.pageSize});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final stored = ref.watch(activeLayoutProvider).value;
    if (stored == null) return const SizedBox.shrink();
    final home = stored.layout.home;
    final apps = ref.watch(appCatalogProvider);
    final geo = TileGeometry(pageSize);
    final lastShown = home.shownPages.length <= 1;

    Future<void> save(HomeSpec Function(HomeSpec) change) =>
        ref.read(layoutsProvider.notifier).edit(stored.id, (l) => l.copyWith(home: change(l.home)));

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: ColoredBox(color: scheme.surface.withValues(alpha: 0.8)),
            ),
          ),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 12, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('PAGES', style: CbType.heading(context, 16, scheme.onSurface)),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('DONE'),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    'Tick the pages to show. Hold and drag a page to move it.',
                    style: CbType.mono(12, scheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.fromLTRB(32, 12, 32, 24),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 20,
                      crossAxisSpacing: 28,
                      // The page, then its tick below.
                      childAspectRatio: pageSize.width / (pageSize.height + 56),
                    ),
                    itemCount: home.pages.length,
                    itemBuilder: (context, i) {
                      final page = home.pages[i];
                      final thumb = _Thumb(page: page, apps: apps, geo: geo, layout: stored.layout);
                      final shownPage = !page.hidden;
                      return DragTarget<int>(
                        onWillAcceptWithDetails: (d) => d.data != i,
                        onAcceptWithDetails: (d) {
                          unawaited(HapticFeedback.selectionClick());
                          unawaited(save((h) => h.movePage(d.data, i)));
                        },
                        builder: (context, candidates, _) => Semantics(
                          label: 'Page ${i + 1}, ${shownPage ? 'shown' : 'hidden'}',
                          customSemanticsActions: {
                            if (i > 0)
                              const CustomSemanticsAction(label: 'Move earlier'): () =>
                                  unawaited(save((h) => h.movePage(i, i - 1))),
                            if (i < home.pages.length - 1)
                              const CustomSemanticsAction(label: 'Move later'): () =>
                                  unawaited(save((h) => h.movePage(i, i + 1))),
                          },
                          child: Column(
                            children: [
                              Expanded(
                                child: LongPressDraggable<int>(
                                  data: i,
                                  hapticFeedbackOnStart: true,
                                  feedback: SizedBox(
                                    width: 140,
                                    height: 140 * pageSize.height / pageSize.width,
                                    child: Opacity(opacity: 0.85, child: thumb),
                                  ),
                                  childWhenDragging: Opacity(opacity: 0.25, child: thumb),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 150),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(
                                        color: candidates.isNotEmpty
                                            ? scheme.primary
                                            : Colors.transparent,
                                        width: 2,
                                      ),
                                    ),
                                    child: AnimatedOpacity(
                                      duration: const Duration(milliseconds: 150),
                                      opacity: shownPage ? 1 : 0.4,
                                      child: thumb,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Tooltip(
                                message: shownPage
                                    ? (lastShown ? 'One page must stay shown' : 'Hide this page')
                                    : 'Show this page',
                                child: IconButton(
                                  onPressed: shownPage && lastShown
                                      ? null
                                      : () {
                                          unawaited(HapticFeedback.selectionClick());
                                          unawaited(save((h) => h.withPageHidden(i, shownPage)));
                                        },
                                  icon: Icon(
                                    shownPage ? Icons.check_circle : Icons.circle_outlined,
                                    size: 28,
                                    color: shownPage ? scheme.primary : scheme.outline,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A home page drawn small: the real grid at full size, scaled to fit, and
/// untouchable.
class _Thumb extends StatelessWidget {
  final HomePage page;
  final AppCatalog apps;
  final TileGeometry geo;
  final Layout layout;

  const _Thumb({required this.page, required this.apps, required this.geo, required this.layout});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surface,
          border: Border.all(color: scheme.outlineVariant),
          borderRadius: BorderRadius.circular(14),
        ),
        child: ExcludeSemantics(
          child: IgnorePointer(
            child: FittedBox(
              child: SizedBox.fromSize(
                size: geo.size,
                child: TileGrid(
                  tiles: page.tiles,
                  geo: geo,
                  apps: apps,
                  layout: layout,
                  editing: false,
                  wiggle: const AlwaysStoppedAnimation(0.5),
                  hiddenId: null,
                  onOpen: (_, _) {},
                  onPressStart: (_, _, _) {},
                  onPressMove: (_, _, _) {},
                  onPressEnd: (_) {},
                  onMenu: (_, _) {},
                  onRemove: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
