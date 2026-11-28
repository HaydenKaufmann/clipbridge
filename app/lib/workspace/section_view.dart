import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import 'model.dart';
import 'module_registry.dart';
import 'block_page.dart';

class SectionView extends ConsumerWidget {
  final Section section;
  final PageSpec page;
  final ModuleRegistry modules;
  final bool afterFill;
  final bool last;
  final PageEditing? editing;

  const SectionView({
    super.key,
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
            child: BlockView(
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
              child: AddButton(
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
        final view = BlockView(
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
    Widget view(BlockSpec b) => BlockView(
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
                    child: BlockView(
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
                  child: BlockView(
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
class BlockView extends StatelessWidget {
  final BlockSpec block;
  final PageSpec page;
  final ModuleRegistry modules;
  final Placement placement;
  final PageEditing? editing;

  const BlockView({
    super.key,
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
class AddButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const AddButton({super.key, required this.label, required this.onTap});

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
