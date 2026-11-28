import '../home/home_edits.dart';
import 'model.dart';
import 'module_registry.dart';

/// The edits edit mode makes, as pure functions: each returns a new layout
/// or page and leaves the old one alone (so undo is keeping the old one).
/// Ids that don't exist are ignored rather than thrown, since a stale menu
/// could name a block that was just removed.

extension LayoutEdits on Layout {
  /// Applies [change] to page [pageId].
  Layout updatePage(String pageId, PageSpec Function(PageSpec) change) =>
      copyWith(pages: [for (final p in pages) p.id == pageId ? change(p) : p]);

  /// Adds [page] after page [afterId] (or at the end).
  Layout addPage(PageSpec page, {String? afterId}) {
    final i = pages.indexWhere((p) => p.id == afterId);
    return copyWith(pages: [...pages]..insert(i < 0 ? pages.length : i + 1, page));
  }

  /// Removes a page: the user's own app is gone (with its home tiles); a
  /// built-in or store app goes back to its default page.
  Layout removePage(String pageId) => copyWith(
    home: home.removeApp(pageId),
    pages: [
      for (final p in pages)
        if (p.id != pageId) p,
    ],
  );

  /// Forgets the user's changes to an app's page; its tiles stay.
  Layout resetPage(String pageId) => copyWith(
    pages: [
      for (final p in pages)
        if (p.id != pageId) p,
    ],
  );

  /// Moves a page [delta] places along the tab bar, clamped to the ends.
  Layout movePage(String pageId, int delta) =>
      copyWith(pages: _move(pages, (p) => p.id == pageId, delta));

  /// A copy of page [page] as a new app of the user's own, with its icon on
  /// the home screen.
  Layout duplicatePage(PageSpec page) {
    final copy = page.withFreshIds(title: '${page.title} 2');
    return addPage(copy, afterId: page.id).copyWith(home: home.addIcon(copy.id));
  }
}

extension PageEdits on PageSpec {
  /// Adds [block] where it can go: the header, a new fill section, or grid
  /// section [sectionId] (a new grid section if null). New sections go above
  /// any docked ones, so docked sections stay at the bottom.
  PageSpec addBlock(BlockSpec block, Placement where, {String? sectionId, String? tab}) {
    switch (where) {
      case Placement.header:
        return copyWith(headerActions: [...headerActions, block]);
      case Placement.fill:
        return _insertSection(FillSection(id: newId(), block: block, tab: tab));
      case Placement.grid:
        final target = sections
            .whereType<GridSection>()
            .where((s) => s.id == sectionId)
            .firstOrNull;
        if (target == null) {
          return _insertSection(GridSection(id: newId(), blocks: [block], tab: tab));
        }
        return _replaceSection(
          target.id,
          GridSection(
            id: target.id,
            blocks: [...target.blocks, block],
            docked: target.docked,
            tab: target.tab,
          ),
        );
    }
  }

  PageSpec _insertSection(Section s) {
    final docked = sections.indexWhere((x) => x is GridSection && x.docked);
    return copyWith(sections: [...sections]..insert(docked < 0 ? sections.length : docked, s));
  }

  PageSpec _replaceSection(String id, Section? s) => copyWith(
    sections: [
      for (final x in sections)
        if (x.id != id) x else ?s,
    ],
  );

  /// Removes a block; a section left with no blocks goes too.
  PageSpec removeBlock(String blockId) => copyWith(
    headerActions: [
      for (final b in headerActions)
        if (b.id != blockId) b,
    ],
    sections: [
      for (final s in sections)
        switch (s) {
          FillSection(:final block) when block.id == blockId => null,
          GridSection(:final blocks, :final docked) when blocks.any((b) => b.id == blockId) =>
            blocks.length == 1
                ? null
                : GridSection(
                    id: s.id,
                    blocks: [
                      for (final b in blocks)
                        if (b.id != blockId) b,
                    ],
                    docked: docked,
                    tab: s.tab,
                  ),
          _ => s,
        },
    ].nonNulls.toList(),
  );

  /// Changes block [blockId] wherever it is.
  PageSpec updateBlock(String blockId, BlockSpec Function(BlockSpec) change) {
    BlockSpec apply(BlockSpec b) => b.id == blockId ? change(b) : b;
    return copyWith(
      headerActions: [for (final b in headerActions) apply(b)],
      sections: [
        for (final s in sections)
          switch (s) {
            GridSection(:final blocks, :final docked) => GridSection(
              id: s.id,
              blocks: [for (final b in blocks) apply(b)],
              docked: docked,
              tab: s.tab,
            ),
            FillSection(:final block, :final flex) => FillSection(
              id: s.id,
              block: apply(block),
              flex: flex,
              tab: s.tab,
            ),
            UnknownSection() => s,
          },
      ],
    );
  }

  /// Moves a block [delta] places within its own row of blocks (the header
  /// or its grid section), clamped to the ends.
  PageSpec moveBlock(String blockId, int delta) {
    bool hit(BlockSpec b) => b.id == blockId;
    if (headerActions.any(hit)) return copyWith(headerActions: _move(headerActions, hit, delta));
    return copyWith(
      sections: [
        for (final s in sections)
          if (s case GridSection(:final blocks, :final docked) when blocks.any(hit))
            GridSection(id: s.id, blocks: _move(blocks, hit, delta), docked: docked, tab: s.tab)
          else
            s,
      ],
    );
  }

  /// Moves a section [delta] places up or down. Docked sections stay below
  /// the rest: a section can't be moved past the docked/undocked boundary.
  PageSpec moveSection(String sectionId, int delta) {
    final i = sections.indexWhere((s) => s.id == sectionId);
    if (i < 0) return this;
    bool isDocked(Section s) => s is GridSection && s.docked;
    final docked = isDocked(sections[i]);
    final group = [
      for (final (j, s) in sections.indexed)
        if (isDocked(s) == docked) j,
    ];
    final at = group.indexOf(i);
    final to = (at + delta).clamp(0, group.length - 1);
    if (to == at) return this;
    final list = [...sections];
    final moved = list.removeAt(i);
    list.insert(group[to], moved);
    return copyWith(sections: list);
  }

  /// Removes a section and its blocks.
  PageSpec removeSection(String sectionId) => _replaceSection(sectionId, null);

  /// Docks a grid section to the bottom edge, or undocks it. A docked
  /// section moves below the others; an undocked one moves just above the
  /// docked ones.
  PageSpec setDocked(String sectionId, bool docked) {
    final s = sections.whereType<GridSection>().where((x) => x.id == sectionId).firstOrNull;
    if (s == null || s.docked == docked) return this;
    final rest = [
      for (final x in sections)
        if (x.id != sectionId) x,
    ];
    final changed = GridSection(id: s.id, blocks: s.blocks, docked: docked, tab: s.tab);
    final firstDocked = rest.indexWhere((x) => x is GridSection && x.docked);
    return copyWith(
      sections: docked
          ? [...rest, changed]
          : ([...rest]..insert(firstDocked < 0 ? rest.length : firstDocked, changed)),
    );
  }

  /// Sets how much of the leftover height a fill section takes.
  PageSpec setFlex(String sectionId, int flex) => copyWith(
    sections: [
      for (final s in sections)
        if (s case FillSection(:final block) when s.id == sectionId)
          FillSection(id: s.id, block: block, flex: flex.clamp(1, 10), tab: s.tab)
        else
          s,
    ],
  );

  /// This page with new ids for itself, its sections and blocks, so a copy
  /// can sit in the same layout.
  PageSpec withFreshIds({String? title}) {
    BlockSpec fresh(BlockSpec b) =>
        BlockSpec(id: newId(), module: b.module, span: b.span, rows: b.rows, settings: b.settings);
    return PageSpec(
      id: newId(),
      title: title ?? this.title,
      heading: heading,
      icon: icon,
      showHeader: showHeader,
      showMark: showMark,
      headerActions: [for (final b in headerActions) fresh(b)],
      background: background,
      accent: accent,
      tabs: tabs,
      sections: [
        for (final s in sections)
          switch (s) {
            GridSection(:final blocks, :final docked) => GridSection(
              id: newId(),
              blocks: [for (final b in blocks) fresh(b)],
              docked: docked,
              tab: s.tab,
            ),
            FillSection(:final block, :final flex) => FillSection(
              id: newId(),
              block: fresh(block),
              flex: flex,
              tab: s.tab,
            ),
            UnknownSection(:final raw) => UnknownSection(newId(), raw, tab: s.tab),
          },
      ],
    );
  }
}

/// A new, empty page.
PageSpec blankPage({String title = 'NEW PAGE'}) =>
    PageSpec(id: newId(), title: title, icon: 'page', sections: const []);

List<T> _move<T>(List<T> list, bool Function(T) hit, int delta) {
  final i = list.indexWhere(hit);
  if (i < 0) return list;
  final to = (i + delta).clamp(0, list.length - 1);
  if (to == i) return list;
  final out = [...list];
  out.insert(to, out.removeAt(i));
  return out;
}
