import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import 'model.dart';
import 'module_registry.dart';
import 'modules/live_keyboard.dart';
import 'role_colors.dart';

/// Draws one [PageSpec]: the header with its action blocks, then the
/// sections top to bottom, with docked sections pinned to the bottom edge.
///
/// Spacing rules (so any page looks like the built-in ones):
/// - a 20 pt gutter left and right, except for `bleed` modules;
/// - in a grid section, 12 pt between rows and 10 pt between blocks in a row;
/// - 8 pt after each section, 12 pt after the last;
/// - 12 pt above a grid section that follows a fill section;
/// - 4 pt above a fill section's block unless it bleeds.
class BlockPage extends ConsumerWidget {
  static const gutter = 20.0;
  static const rowGap = 12.0;
  static const columnGap = 10.0;
  static const sectionGap = 8.0;

  final PageSpec page;

  /// Whether this is the page on screen. Only the active page holds the
  /// live-keyboard field, so two pages with a keyboard don't fight over it.
  final bool active;

  const BlockPage({super.key, required this.page, this.active = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final modules = ref.watch(moduleRegistryProvider);
    final firstDocked = page.sections.indexWhere((s) => s is GridSection && s.docked);
    final body = firstDocked < 0 ? page.sections : page.sections.sublist(0, firstDocked);
    final docked = firstDocked < 0 ? const <Section>[] : page.sections.sublist(firstDocked);
    final usesKeyboard = page.blocks.any((b) => modules[b.module]?.usesLiveKeyboard ?? false);

    /// [before] is the section just above [list]'s first one, if any.
    List<Widget> sections(List<Section> list, {Section? before, required bool last}) => [
      for (final (i, s) in list.indexed)
        _SectionView(
          section: s,
          page: page,
          modules: modules,
          afterFill: (i == 0 ? before : list[i - 1]) is FillSection,
          last: last && i == list.length - 1,
        ),
    ];

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (page.showHeader)
          ScreenHeader(
            title: page.headingText,
            showMark: page.showMark,
            actions: [
              for (final b in page.headerActions)
                _BlockView(block: b, page: page, modules: modules, placement: Placement.header),
            ],
          )
        else
          const SizedBox(height: 12),
        // Offscreen field that receives the phone keyboard's input.
        if (usesKeyboard && active) const LiveKeyboardCapture(),
        if (body.any((s) => s is FillSection))
          ...sections(body, last: docked.isEmpty)
        else
          // Nothing stretches to fill the height, so let a long page scroll.
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: sections(body, last: docked.isEmpty),
              ),
            ),
          ),
      ],
    );
    final safe = SafeArea(bottom: docked.isEmpty, child: content);
    final scaffold = Scaffold(
      body: page.background == PageBackground.grid ? CellBackground(child: safe) : safe,
      bottomNavigationBar: docked.isEmpty
          ? null
          : SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: sections(docked, before: body.lastOrNull, last: true),
              ),
            ),
    );
    // A page accent swaps the theme's primary colours for the chosen role's.
    if (page.accent case final accent?) {
      final theme = Theme.of(context);
      return Theme(
        data: theme.copyWith(colorScheme: withAccent(theme.colorScheme, accent)),
        child: scaffold,
      );
    }
    return scaffold;
  }
}

class _SectionView extends ConsumerWidget {
  final Section section;
  final PageSpec page;
  final ModuleRegistry modules;
  final bool afterFill;
  final bool last;

  const _SectionView({
    required this.section,
    required this.page,
    required this.modules,
    required this.afterFill,
    required this.last,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bottom = last ? 12.0 : BlockPage.sectionGap;
    switch (section) {
      case FillSection(:final block, :final flex):
        final module = modules[block.module];
        final bleed = module?.bleed ?? false;
        return Expanded(
          flex: flex,
          child: Padding(
            padding: bleed
                ? EdgeInsets.zero
                : const EdgeInsets.fromLTRB(BlockPage.gutter, 4, BlockPage.gutter, 0),
            child: _BlockView(
              block: block,
              page: page,
              modules: modules,
              placement: Placement.fill,
            ),
          ),
        );
      case GridSection(:final blocks):
        final rows = _rows(ref, blocks);
        if (rows.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: EdgeInsets.only(top: afterFill ? 12 : 0, bottom: bottom),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, row) in rows.indexed) ...[
                if (i > 0) const SizedBox(height: BlockPage.rowGap),
                row,
              ],
            ],
          ),
        );
      case UnknownSection():
        return Padding(
          padding: EdgeInsets.fromLTRB(BlockPage.gutter, 0, BlockPage.gutter, bottom),
          child: const _Unsupported(),
        );
    }
  }

  /// Lays the visible blocks out in rows: a natural-height block takes a row
  /// of its own; cell blocks fill rows up to [GridSection.columns].
  List<Widget> _rows(WidgetRef ref, List<BlockSpec> blocks) {
    final rows = <Widget>[];
    var run = <(BlockSpec, ModuleSpec)>[];
    var used = 0;

    void flush() {
      if (run.isNotEmpty) rows.add(_cellRow(run));
      run = [];
      used = 0;
    }

    for (final b in blocks) {
      final module = modules[b.module];
      final context = BlockContext(block: b, page: page, placement: Placement.grid);
      if (module?.shownWhen case final shown? when !shown(ref, context)) continue;
      if (module == null || module.height == BlockHeight.natural) {
        flush();
        final view = _BlockView(block: b, page: page, modules: modules, placement: Placement.grid);
        rows.add(
          module?.bleed ?? false
              ? view
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: BlockPage.gutter),
                  child: view,
                ),
        );
        continue;
      }
      if (used + b.span > GridSection.columns) flush();
      run.add((b, module));
      used += b.span;
    }
    flush();
    return rows;
  }

  Widget _cellRow(List<(BlockSpec, ModuleSpec)> run) {
    final rowsTall = run.map((e) => e.$1.rows).reduce((a, b) => a > b ? a : b);
    final height = ModuleSpec.cellHeight * rowsTall + BlockPage.rowGap * (rowsTall - 1);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: BlockPage.gutter),
      child: SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, (b, m)) in run.indexed) ...[
              if (i > 0) const SizedBox(width: BlockPage.columnGap),
              if (m.square && b.span == 1)
                SizedBox(
                  width: height,
                  child: Center(
                    child: _BlockView(
                      block: b,
                      page: page,
                      modules: modules,
                      placement: Placement.grid,
                    ),
                  ),
                )
              else
                Expanded(
                  flex: b.span,
                  child: _BlockView(
                    block: b,
                    page: page,
                    modules: modules,
                    placement: Placement.grid,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One block, drawn by its module, or as unsupported if this version doesn't have it.
class _BlockView extends StatelessWidget {
  final BlockSpec block;
  final PageSpec page;
  final ModuleRegistry modules;
  final Placement placement;

  const _BlockView({
    required this.block,
    required this.page,
    required this.modules,
    required this.placement,
  });

  @override
  Widget build(BuildContext context) {
    final module = modules[block.module];
    if (module == null) {
      return placement == Placement.header
          ? const SquareIconButton(
              tooltip: 'Needs a newer ClipBridge',
              child: Icon(Icons.extension_off_outlined),
            )
          : const _Unsupported();
    }
    return KeyedSubtree(
      key: ValueKey(block.id),
      child: module.build(context, BlockContext(block: block, page: page, placement: placement)),
    );
  }
}

class _Unsupported extends StatelessWidget {
  const _Unsupported();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: CbColors.card(scheme),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Icon(Icons.extension_off_outlined, size: 18, color: scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'This block needs a newer version of ClipBridge.',
              style: CbType.mono(12, scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}
