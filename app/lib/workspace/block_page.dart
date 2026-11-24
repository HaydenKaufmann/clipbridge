import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import 'model.dart';
import 'module_registry.dart';
import 'modules/live_keyboard.dart';
import 'role_colors.dart';

/// Where edit mode adds a block.
sealed class AddTarget {
  const AddTarget();
}

/// A button in the page header.
class AddToHeader extends AddTarget {
  const AddToHeader();
}

/// The end of grid section [sectionId].
class AddToSection extends AddTarget {
  final String sectionId;
  const AddToSection(this.sectionId);
}

/// A new section (grid or fill, depending on the block picked).
class AddSection extends AddTarget {
  const AddSection();
}

/// What edit mode does when a block, section or add button is tapped. The
/// page only draws; these open the menus.
class PageEditing {
  final void Function(BlockSpec block, Placement where) onBlock;
  final void Function(Section section) onSection;
  final void Function(AddTarget target) onAdd;

  const PageEditing({required this.onBlock, required this.onSection, required this.onAdd});
}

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

  /// Set in edit mode: blocks become tappable frames (their own controls
  /// are off), hidden blocks show, and add buttons appear.
  final PageEditing? editing;

  const BlockPage({super.key, required this.page, this.active = true, this.editing});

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
          editing: editing,
        ),
    ];
    final addSection = editing == null
        ? null
        : Padding(
            padding: const EdgeInsets.fromLTRB(BlockPage.gutter, 4, BlockPage.gutter, 12),
            child: _AddButton(
              label: 'add a section',
              onTap: () => editing!.onAdd(const AddSection()),
            ),
          );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (page.showHeader)
          ScreenHeader(
            title: page.headingText,
            showMark: page.showMark,
            actions: [
              for (final b in page.headerActions)
                _BlockView(
                  block: b,
                  page: page,
                  modules: modules,
                  placement: Placement.header,
                  editing: editing,
                ),
              if (editing != null)
                SquareIconButton(
                  tooltip: 'Add a header button',
                  onPressed: () => editing!.onAdd(const AddToHeader()),
                  child: const Icon(Icons.add),
                ),
            ],
          )
        else
          const SizedBox(height: 12),
        // Offscreen field that receives the phone keyboard's input.
        if (usesKeyboard && active && editing == null) const LiveKeyboardCapture(),
        // In edit mode the page scrolls (every section gets a bar), so fill
        // sections take a fixed height there instead of the leftover.
        if (editing == null && body.any((s) => s is FillSection)) ...[
          ...sections(body, last: docked.isEmpty),
          ?addSection,
        ] else
          // Nothing stretches to fill the height, so let a long page scroll.
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...sections(body, last: docked.isEmpty),
                  ?addSection,
                ],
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
  final PageEditing? editing;

  const _SectionView({
    required this.section,
    required this.page,
    required this.modules,
    required this.afterFill,
    required this.last,
    this.editing,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = _view(context, ref);
    final editing = this.editing;
    if (editing == null) return view;
    // In edit mode each section gets a bar naming it, with its menu.
    final bar = _SectionBar(section: section, onTap: () => editing.onSection(section));
    if (section is FillSection) {
      return SizedBox(
        height: 120.0 + 40 * (section as FillSection).flex.clamp(1, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            bar,
            Expanded(child: _unexpand(view)),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [bar, view],
    );
  }

  /// The fill view is an Expanded for the page's column; inside the edit
  /// column it's the child that matters.
  static Widget _unexpand(Widget w) => w is Expanded ? w.child : w;

  Widget _view(BuildContext context, WidgetRef ref) {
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
              editing: editing,
            ),
          ),
        );
      case GridSection(:final blocks):
        final rows = _rows(ref, blocks);
        if (editing case final e?) {
          rows.add(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: BlockPage.gutter),
              child: _AddButton(
                label: 'add to this section',
                onTap: () => e.onAdd(AddToSection(section.id)),
              ),
            ),
          );
        }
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
      // Edit mode shows hidden blocks too, so they can be changed.
      final hidden = !(module?.shownWhen?.call(ref, context) ?? true);
      if (hidden && editing == null) continue;
      if (module == null || module.height == BlockHeight.natural) {
        flush();
        final view = _BlockView(
          block: b,
          page: page,
          modules: modules,
          placement: Placement.grid,
          editing: editing,
        );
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

  /// One row of cell blocks. Normally each column is a quarter of the width
  /// (less gaps) and a block spans its columns, so widths line up from row
  /// to row and a short row leaves the rest empty. In a row that mixes
  /// one-column `square` blocks with wider ones (Classic's send row), the
  /// small ones stay square and the wider ones share what's left.
  Widget _cellRow(List<(BlockSpec, ModuleSpec)> run) {
    final rowsTall = run.map((e) => e.$1.rows).reduce((a, b) => a > b ? a : b);
    final height = ModuleSpec.cellHeight * rowsTall + BlockPage.rowGap * (rowsTall - 1);
    bool squared((BlockSpec, ModuleSpec) e) => e.$2.square && e.$1.span == 1;
    final mixed = run.any(squared) && run.any((e) => !squared(e));
    Widget view(BlockSpec b) => _BlockView(
      block: b,
      page: page,
      modules: modules,
      placement: Placement.grid,
      editing: editing,
    );

    if (!mixed) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: BlockPage.gutter),
        child: SizedBox(
          height: height,
          child: LayoutBuilder(
            builder: (context, box) {
              const gap = BlockPage.columnGap;
              final column = (box.maxWidth - gap * (GridSection.columns - 1)) / GridSection.columns;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, (b, _)) in run.indexed) ...[
                    if (i > 0) const SizedBox(width: gap),
                    SizedBox(width: column * b.span + gap * (b.span - 1), child: view(b)),
                  ],
                ],
              );
            },
          ),
        ),
      );
    }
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
                      editing: editing,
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
                    editing: editing,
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
  final PageEditing? editing;

  const _BlockView({
    required this.block,
    required this.page,
    required this.modules,
    required this.placement,
    this.editing,
  });

  @override
  Widget build(BuildContext context) {
    final module = modules[block.module];
    final Widget view;
    if (module == null) {
      view = placement == Placement.header
          ? const SquareIconButton(
              tooltip: 'Needs a newer ClipBridge',
              child: Icon(Icons.extension_off_outlined),
            )
          : const _Unsupported();
    } else {
      view = KeyedSubtree(
        key: ValueKey(block.id),
        child: module.build(context, BlockContext(block: block, page: page, placement: placement)),
      );
    }
    final editing = this.editing;
    if (editing == null) return view;
    return _EditFrame(
      label: 'Edit ${module?.name ?? 'unsupported block'}',
      onTap: () => editing.onBlock(block, placement),
      child: view,
    );
  }
}

/// A block in edit mode: its own controls are off, and a tap opens its menu.
class _EditFrame extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final Widget child;

  const _EditFrame({required this.label, required this.onTap, required this.child});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            IgnorePointer(child: Opacity(opacity: 0.85, child: child)),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: scheme.primary, width: 1.5),
                ),
              ),
            ),
            Positioned(
              top: -6,
              right: -6,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                child: Icon(Icons.tune, size: 12, color: scheme.onPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The bar above a section in edit mode: what kind it is, and its menu.
class _SectionBar extends StatelessWidget {
  final Section section;
  final VoidCallback onTap;

  const _SectionBar({required this.section, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = switch (section) {
      GridSection(docked: true) => 'GRID · DOCKED',
      GridSection() => 'GRID',
      FillSection(:final flex) => 'FILL · ×$flex',
      UnknownSection() => 'UNKNOWN',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(BlockPage.gutter, 4, BlockPage.gutter, 6),
      child: Semantics(
        button: true,
        label: 'Section options, $name',
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(4),
          child: Row(
            children: [
              Text(name, style: CbType.heading(context, 10, scheme.primary)),
              const SizedBox(width: 8),
              Expanded(child: Divider(color: scheme.primary.withValues(alpha: 0.4))),
              Icon(Icons.more_horiz, size: 18, color: scheme.primary),
            ],
          ),
        ),
      ),
    );
  }
}

/// A dashed-looking "+ ..." button for adding in edit mode.
class _AddButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _AddButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onTap,
    icon: const Icon(Icons.add, size: 16),
    label: Text(label),
  );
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
