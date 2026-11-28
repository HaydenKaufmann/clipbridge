import 'button_action.dart';
import 'model.dart';
import 'module_registry.dart';

/// Something about a layout that this version can't show as intended.
/// None of these stop a layout loading: the page shows the block as
/// unsupported, or lays it out as best it can.
class LayoutProblem {
  final String pageId;
  final String? blockId;
  final String message;

  const LayoutProblem(this.pageId, this.blockId, this.message);

  @override
  String toString() => '$pageId${blockId == null ? '' : '/$blockId'}: $message';
}

/// The most tabs a page can have.
const maxTabs = 8;

/// Checks [layout] against [modules]: every block's module exists and is
/// allowed where it's placed, at a width it allows; ids are unique; buttons
/// that open a page point at one that exists.
List<LayoutProblem> checkLayout(Layout layout, ModuleRegistry modules) {
  final problems = <LayoutProblem>[];
  final pageIds = <String>{};
  final ids = <String>{};

  void checkBlock(PageSpec page, BlockSpec b, Placement where) {
    void add(String m) => problems.add(LayoutProblem(page.id, b.id, m));
    if (!ids.add(b.id)) add('duplicate id');
    final module = modules[b.module];
    if (module == null) return add('unknown module "${b.module}"');
    if (!module.canGo(where)) add('${b.module} can\'t go in the ${where.name}');
    if (where == Placement.grid) {
      final spans = module.height == BlockHeight.natural ? [GridSection.columns] : module.spans;
      if (!spans.contains(b.span)) add('${b.module} can\'t be ${b.span} columns wide');
    }
    if (b.settings.map('action') case final action?) {
      if (ButtonAction.fromJson(action) case OpenPage(:final pageId)
          when !layout.pages.any((p) => p.id == pageId)) {
        add('opens a page that isn\'t in the layout');
      }
    }
  }

  // No pages is fine: built-in apps bring their own.
  for (final page in layout.pages) {
    if (!pageIds.add(page.id)) problems.add(LayoutProblem(page.id, null, 'duplicate page id'));
    for (final b in page.headerActions) {
      checkBlock(page, b, Placement.header);
    }
    final tabIds = <String>{};
    for (final t in page.tabs) {
      if (!tabIds.add(t.id)) problems.add(LayoutProblem(page.id, t.id, 'duplicate tab id'));
    }
    if (page.tabs.length > maxTabs) {
      problems.add(LayoutProblem(page.id, null, 'has ${page.tabs.length} tabs; $maxTabs at most'));
    }
    for (final t in page.tabs) {
      if (page.sectionsOn(t.id).isEmpty) {
        problems.add(LayoutProblem(page.id, t.id, 'tab "${t.title}" has no sections'));
      }
    }
    // Docked sections come last on each tab.
    final docked = <String?>{};
    for (final s in page.sections) {
      if (page.tabs.isNotEmpty && s.tab != null && !tabIds.contains(s.tab)) {
        problems.add(
          LayoutProblem(page.id, s.id, 'is on tab "${s.tab}", which the page doesn\'t have'),
        );
      }
      final tab = page.tabOf(s);
      if (s case GridSection(docked: true)) {
        docked.add(tab);
      } else if (docked.contains(tab)) {
        problems.add(LayoutProblem(page.id, s.id, 'comes after a docked section'));
      }
      if (!ids.add(s.id)) problems.add(LayoutProblem(page.id, s.id, 'duplicate id'));
      switch (s) {
        case GridSection(:final blocks):
          for (final b in blocks) {
            checkBlock(page, b, Placement.grid);
          }
        case FillSection(:final block):
          checkBlock(page, block, Placement.fill);
        case UnknownSection():
          problems.add(LayoutProblem(page.id, s.id, 'unknown section type'));
      }
    }
  }
  return problems;
}
