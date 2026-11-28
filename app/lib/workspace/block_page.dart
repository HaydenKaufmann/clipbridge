import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import 'icons.dart';
import 'model.dart';
import 'module_registry.dart';
import 'modules/live_keyboard.dart';
import 'role_colors.dart';
import 'section_view.dart';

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

/// A new section (grid or fill, depending on the block picked), on [tab]
/// for a page with tabs.
class AddSection extends AddTarget {
  final String? tab;
  const AddSection({this.tab});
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
class BlockPage extends ConsumerStatefulWidget {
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

  /// Buttons the app adds at the end of the header, after the page's own.
  final List<Widget> extraActions;

  const BlockPage({
    super.key,
    required this.page,
    this.active = true,
    this.editing,
    this.extraActions = const [],
  });

  @override
  ConsumerState<BlockPage> createState() => _BlockPageState();
}

class _BlockPageState extends ConsumerState<BlockPage> {
  /// The tab on screen, for a page with tabs.
  int _tab = 0;
  final _pager = PageController();

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  void _select(int i) {
    setState(() => _tab = i);
    if (_pager.hasClients) {
      final reduce = MediaQuery.disableAnimationsOf(context);
      if (reduce) {
        _pager.jumpToPage(i);
      } else {
        _pager.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final editing = widget.editing;
    final active = widget.active;
    final modules = ref.watch(moduleRegistryProvider);
    if (page.tabs.isNotEmpty) return _tabbed(context, modules);
    final firstDocked = page.sections.indexWhere((s) => s is GridSection && s.docked);
    final body = firstDocked < 0 ? page.sections : page.sections.sublist(0, firstDocked);
    final docked = firstDocked < 0 ? const <Section>[] : page.sections.sublist(firstDocked);
    final usesKeyboard = page.blocks.any((b) => modules[b.module]?.usesLiveKeyboard ?? false);

    /// [before] is the section just above [list]'s first one, if any.
    List<Widget> sections(List<Section> list, {Section? before, required bool last}) => [
      for (final (i, s) in list.indexed)
        SectionView(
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
            child: AddButton(
              label: 'add a section',
              onTap: () => editing.onAdd(const AddSection()),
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
                BlockView(
                  block: b,
                  page: page,
                  modules: modules,
                  placement: Placement.header,
                  editing: editing,
                ),
              ...widget.extraActions,
              if (editing != null)
                SquareIconButton(
                  tooltip: 'Add a header button',
                  onPressed: () => editing.onAdd(const AddToHeader()),
                  child: const Icon(Icons.add),
                ),
            ],
          )
        else if (widget.extraActions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(BlockPage.gutter, 8, BlockPage.gutter, 4),
            child: Row(mainAxisAlignment: MainAxisAlignment.end, children: widget.extraActions),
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
    return _accented(context, scaffold);
  }

  /// A page accent swaps the theme's primary colours for the chosen role's.
  Widget _accented(BuildContext context, Widget child) {
    if (widget.page.accent case final accent?) {
      final theme = Theme.of(context);
      return Theme(
        data: theme.copyWith(colorScheme: withAccent(theme.colorScheme, accent)),
        child: child,
      );
    }
    return child;
  }

  /// A page with tabs: the header, the row of tabs, then one tab's sections,
  /// its docked ones at the bottom. Swiping changes tab too, unless a tab
  /// has a fill block (a trackpad would fight the swipe) or it's being edited.
  Widget _tabbed(BuildContext context, ModuleRegistry modules) {
    final page = widget.page;
    final editing = widget.editing;
    final tabs = page.tabs;
    final tab = _tab.clamp(0, tabs.length - 1);
    final usesKeyboard = page.blocks.any((b) => modules[b.module]?.usesLiveKeyboard ?? false);
    final swipe = editing == null && !page.sections.any((s) => s is FillSection);

    Widget body(PageTab t) {
      final list = page.sectionsOn(t.id);
      final firstDocked = list.indexWhere((s) => s is GridSection && s.docked);
      final main = firstDocked < 0 ? list : list.sublist(0, firstDocked);
      final docked = firstDocked < 0 ? const <Section>[] : list.sublist(firstDocked);
      List<Widget> views(List<Section> l, {Section? before, required bool last}) => [
        for (final (i, s) in l.indexed)
          SectionView(
            section: s,
            page: page,
            modules: modules,
            afterFill: (i == 0 ? before : l[i - 1]) is FillSection,
            last: last && i == l.length - 1,
            editing: editing,
          ),
      ];
      final add = editing == null
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(BlockPage.gutter, 4, BlockPage.gutter, 12),
              child: AddButton(
                label: 'add a section to ${t.title}',
                onTap: () => editing.onAdd(AddSection(tab: t.id)),
              ),
            );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (editing == null && main.any((s) => s is FillSection))
            ...views(main, last: docked.isEmpty)
          else
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...views(main, last: docked.isEmpty),
                    ?add,
                  ],
                ),
              ),
            ),
          ...views(docked, before: main.lastOrNull, last: true),
        ],
      );
    }

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (page.showHeader)
          ScreenHeader(
            title: page.headingText,
            showMark: page.showMark,
            actions: [
              for (final b in page.headerActions)
                BlockView(
                  block: b,
                  page: page,
                  modules: modules,
                  placement: Placement.header,
                  editing: editing,
                ),
              ...widget.extraActions,
              if (editing != null)
                SquareIconButton(
                  tooltip: 'Add a header button',
                  onPressed: () => editing.onAdd(const AddToHeader()),
                  child: const Icon(Icons.add),
                ),
            ],
          )
        else if (widget.extraActions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(BlockPage.gutter, 8, BlockPage.gutter, 4),
            child: Row(mainAxisAlignment: MainAxisAlignment.end, children: widget.extraActions),
          )
        else
          const SizedBox(height: 12),
        _TabRow(tabs: tabs, selected: tab, onSelect: _select),
        if (usesKeyboard && widget.active && editing == null) const LiveKeyboardCapture(),
        Expanded(
          child: PageView(
            controller: _pager,
            physics: swipe ? null : const NeverScrollableScrollPhysics(),
            onPageChanged: (i) => setState(() => _tab = i),
            children: [for (final t in tabs) KeyedSubtree(key: ValueKey(t.id), child: body(t))],
          ),
        ),
      ],
    );
    final safe = SafeArea(child: content);
    return _accented(
      context,
      Scaffold(body: page.background == PageBackground.grid ? CellBackground(child: safe) : safe),
    );
  }
}

/// A page's tabs, in a row that scrolls sideways if they don't fit.
class _TabRow extends StatelessWidget {
  final List<PageTab> tabs;
  final int selected;
  final ValueChanged<int> onSelect;

  const _TabRow({required this.tabs, required this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(BlockPage.gutter, 0, BlockPage.gutter, 10),
      child: Row(
        children: [
          for (final (i, t) in tabs.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            Semantics(
              selected: i == selected,
              button: true,
              label: '${t.title}, tab ${i + 1} of ${tabs.length}',
              excludeSemantics: true,
              child: Material(
                color: i == selected ? scheme.primary : CbColors.card(scheme),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                  side: BorderSide(color: i == selected ? scheme.primary : scheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onSelect(i),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (t.icon.isNotEmpty) ...[
                            Icon(
                              BlockIcons.of(t.icon),
                              size: 16,
                              color: i == selected ? scheme.onPrimary : scheme.primary,
                            ),
                            const SizedBox(width: 8),
                          ],
                          Text(
                            t.title,
                            style: CbType.heading(
                              context,
                              11,
                              i == selected ? scheme.onPrimary : scheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
