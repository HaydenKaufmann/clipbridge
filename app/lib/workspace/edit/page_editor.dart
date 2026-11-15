import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/layout_controller.dart';
import '../../state/navigation.dart';
import '../../theme/cb_theme.dart';
import '../../widgets/cb_widgets.dart';
import '../../widgets/key_picker.dart';
import '../block_page.dart';
import '../icons.dart';
import '../layout_edits.dart';
import '../modules/help_topics.dart';
import '../model.dart';
import '../module_registry.dart';
import '../role_colors.dart';
import 'layout_sharing.dart';

/// Edit mode's menus for one page of layout [layoutId]. Every change goes
/// through [LayoutController.edit], so it's saved at once and can be undone.
PageEditing pageEditing(BuildContext context, WidgetRef ref, int layoutId, PageSpec page) {
  Future<void> edit(PageSpec Function(PageSpec) change) =>
      ref.read(layoutsProvider.notifier).edit(layoutId, (l) => l.updatePage(page.id, change));

  return PageEditing(
    onBlock: (block, where) => unawaited(_blockMenu(context, ref, block, where, edit)),
    onSection: (section) => unawaited(_sectionMenu(context, page, section, edit)),
    onAdd: (target) => unawaited(_add(context, ref, target, edit)),
  );
}

typedef _Edit = Future<void> Function(PageSpec Function(PageSpec));

Future<void> _blockMenu(
  BuildContext context,
  WidgetRef ref,
  BlockSpec block,
  Placement where,
  _Edit edit,
) async {
  final module = ref.read(moduleRegistryProvider)[block.module];
  final cell = module != null && where == Placement.grid && module.height == BlockHeight.cell;
  final spans = cell ? module.spans : const <int>[];
  final movable = where != Placement.fill;

  await showModalBottomSheet<void>(
    context: context,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      void close(Future<void> Function() then) {
        Navigator.pop(ctx);
        unawaited(then());
      }

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(module?.icon ?? Icons.extension_off_outlined, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      (module?.name ?? 'Unsupported block').toUpperCase(),
                      style: CbType.heading(ctx, 14, scheme.onSurface),
                    ),
                  ),
                ],
              ),
              if (module != null) ...[
                const SizedBox(height: 4),
                Text(module.description, style: CbType.mono(12, scheme.onSurfaceVariant)),
              ],
              const SizedBox(height: 12),
              if (module?.editSettings case final editSettings?)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.tune),
                  title: const Text('Settings'),
                  onTap: () => close(() async {
                    final settings = await editSettings(context, block);
                    if (settings == null) return;
                    await edit(
                      (p) => p.updateBlock(block.id, (b) => b.copyWith(settings: settings)),
                    );
                  }),
                ),
              if (spans.length > 1) ...[
                const SectionLabel('Width'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final span in spans)
                      KeyChip(
                        label: '$span/${GridSection.columns}',
                        tooltip: '$span of ${GridSection.columns} columns',
                        selected: block.span == span,
                        onTap: () => close(
                          () => edit((p) => p.updateBlock(block.id, (b) => b.copyWith(span: span))),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              if (cell) ...[
                const SectionLabel('Height'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final rows in [1, 2])
                      KeyChip(
                        label: rows == 1 ? 'SHORT' : 'TALL',
                        tooltip: '$rows row${rows == 1 ? '' : 's'} high',
                        selected: block.rows == rows,
                        onTap: () => close(
                          () => edit((p) => p.updateBlock(block.id, (b) => b.copyWith(rows: rows))),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              if (movable)
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.arrow_back, size: 16),
                        label: const Text('move earlier'),
                        onPressed: () => close(() => edit((p) => p.moveBlock(block.id, -1))),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.arrow_forward, size: 16),
                        label: const Text('move later'),
                        onPressed: () => close(() => edit((p) => p.moveBlock(block.id, 1))),
                      ),
                    ),
                  ],
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.delete_outline, color: scheme.error),
                title: Text('Remove', style: TextStyle(color: scheme.error)),
                onTap: () => close(() => edit((p) => p.removeBlock(block.id))),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> _sectionMenu(BuildContext context, PageSpec page, Section section, _Edit edit) async {
  final dockedAt = page.sections.indexWhere((s) => s is GridSection && s.docked);
  final i = page.sections.indexOf(section);
  // Only the last grid sections can dock (they'd jump below everything else).
  final canDock = section is GridSection && !section.docked;

  await showModalBottomSheet<void>(
    context: context,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      void close(Future<void> Function() then) {
        Navigator.pop(ctx);
        unawaited(then());
      }

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionLabel(switch (section) {
                GridSection() => 'Grid section',
                FillSection() => 'Fill section',
                UnknownSection() => 'Unknown section',
              }),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.arrow_upward, size: 16),
                      label: const Text('move up'),
                      onPressed: () => close(() => edit((p) => p.moveSection(section.id, -1))),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.arrow_downward, size: 16),
                      label: const Text('move down'),
                      onPressed: () => close(() => edit((p) => p.moveSection(section.id, 1))),
                    ),
                  ),
                ],
              ),
              if (section case GridSection(:final docked))
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Dock to the bottom'),
                  subtitle: const Text('stays at the bottom edge; the keyboard covers it'),
                  value: docked,
                  onChanged: docked || canDock || (dockedAt >= 0 && i >= dockedAt)
                      ? (v) => close(() => edit((p) => p.setDocked(section.id, v)))
                      : null,
                ),
              if (section case FillSection(:final flex)) ...[
                const SizedBox(height: 10),
                const SectionLabel('Share of the leftover height'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final f in [1, 2, 3])
                      KeyChip(
                        label: '×$f',
                        tooltip: '$f share${f == 1 ? '' : 's'}',
                        selected: flex == f,
                        onTap: () => close(() => edit((p) => p.setFlex(section.id, f))),
                      ),
                  ],
                ),
              ],
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.delete_outline, color: scheme.error),
                title: Text('Remove section and its blocks', style: TextStyle(color: scheme.error)),
                onTap: () => close(() => edit((p) => p.removeSection(section.id))),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> _add(BuildContext context, WidgetRef ref, AddTarget target, _Edit edit) async {
  final placements = switch (target) {
    AddToHeader() => {Placement.header},
    AddToSection() => {Placement.grid},
    AddSection() => {Placement.grid, Placement.fill},
  };
  final module = await pickModule(context, ref.read(moduleRegistryProvider), placements);
  if (module == null || !context.mounted) return;
  var block = module.newBlock();
  if (module.setUpWhenAdded && module.editSettings != null) {
    final settings = await module.editSettings!(context, block);
    if (settings == null) return;
    block = block.copyWith(settings: settings);
  }
  final where = switch (target) {
    AddToHeader() => Placement.header,
    _ when module.canGo(Placement.grid) => Placement.grid,
    _ => Placement.fill,
  };
  await edit(
    (p) => p.addBlock(block, where, sectionId: target is AddToSection ? target.sectionId : null),
  );
}

/// The block picker: modules that can go in one of [placements], by group.
Future<ModuleSpec?> pickModule(
  BuildContext context,
  ModuleRegistry modules,
  Set<Placement> placements,
) => showModalBottomSheet<ModuleSpec>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (ctx) {
    final scheme = Theme.of(ctx).colorScheme;
    final available = modules.all.where((m) => placements.any(m.canGo)).toList();
    return FractionallySizedBox(
      heightFactor: 0.8,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        children: [
          Text('ADD A BLOCK', style: CbType.heading(ctx, 16, scheme.onSurface)),
          for (final group in ModuleGroup.values)
            if (available.where((m) => m.group == group).toList() case final list
                when list.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 16, 0, 6),
                child: SectionLabel(group.label),
              ),
              for (final m in list)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: Icon(m.icon, color: scheme.primary),
                  title: Text(m.name),
                  subtitle: Text(m.description),
                  onTap: () => Navigator.pop(ctx, m),
                ),
            ],
        ],
      ),
    );
  },
);

/// A page's name, look and place in the tab bar; also duplicate and delete.
Future<void> editPageSettings(
  BuildContext context,
  WidgetRef ref,
  int layoutId,
  PageSpec page,
) async {
  final layouts = ref.read(layoutsProvider.notifier);
  Future<void> edit(Layout Function(Layout) change) => layouts.edit(layoutId, change);
  Future<void> editPage(PageSpec Function(PageSpec) change) =>
      edit((l) => l.updatePage(page.id, change));
  final pageCount = ref.read(activeLayoutProvider).value?.layout.pages.length ?? 1;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Typed names are saved when the sheet goes away, however it's closed.
    builder: (ctx) => _NameFields(
      title: page.title,
      heading: page.heading ?? '',
      onClose: (t, h) => unawaited(
        editPage(
          (p) => p.copyWith(
            title: t.trim().isEmpty ? p.title : t.trim().toUpperCase(),
            heading: () => h.trim().isEmpty ? null : h.trim(),
          ),
        ),
      ),
      builder: (title, heading) => Consumer(
        builder: (ctx, ref, _) {
          // Read the page live so each change shows in the sheet.
          final current = ref.watch(activeLayoutProvider).value?.layout.page(page.id) ?? page;
          final scheme = Theme.of(ctx).colorScheme;
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
            child: FractionallySizedBox(
              heightFactor: 0.88,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('PAGE', style: CbType.heading(ctx, 16, scheme.onSurface)),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.help_outline, size: 18),
                        label: const Text('how pages work'),
                        onPressed: () => showHelpSheet(
                          ctx,
                          title: HelpTopic.pages.title,
                          tips: HelpTopic.pages.tips,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const SectionLabel('Tab name'),
                  const SizedBox(height: 6),
                  TextField(
                    controller: title,
                    textCapitalization: TextCapitalization.characters,
                    onSubmitted: (v) => editPage(
                      (p) => p.copyWith(title: v.trim().isEmpty ? p.title : v.trim().toUpperCase()),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const SectionLabel('Header title'),
                  const SizedBox(height: 6),
                  TextField(
                    controller: heading,
                    decoration: const InputDecoration(hintText: 'same as the tab name'),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Show the header'),
                    value: current.showHeader,
                    onChanged: (v) => editPage((p) => p.copyWith(showHeader: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Glider before the title'),
                    value: current.showMark,
                    onChanged: current.showHeader
                        ? (v) => editPage((p) => p.copyWith(showMark: v))
                        : null,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Dot grid background'),
                    value: current.background == PageBackground.grid,
                    onChanged: (v) => editPage(
                      (p) => p.copyWith(background: v ? PageBackground.grid : PageBackground.plain),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const SectionLabel('Accent'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      KeyChip(
                        label: 'THEME',
                        tooltip: 'Use the theme\'s accent',
                        selected: current.accent == null,
                        onTap: () => editPage((p) => p.copyWith(accent: () => null)),
                      ),
                      for (final role in ThemeRole.values.where((r) => r != ThemeRole.primary))
                        _Swatch(
                          role: role,
                          selected: current.accent == role,
                          onTap: () => editPage((p) => p.copyWith(accent: () => role)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const SectionLabel('Icon'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final MapEntry(key: name, value: icon) in BlockIcons.all.entries)
                        Tooltip(
                          message: name.replaceAll('_', ' '),
                          child: Semantics(
                            button: true,
                            selected: current.icon == name,
                            label: '${name.replaceAll('_', ' ')} icon',
                            excludeSemantics: true,
                            child: InkWell(
                              onTap: () => editPage((p) => p.copyWith(icon: name)),
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: current.icon == name
                                      ? scheme.primaryContainer
                                      : CbColors.card(scheme),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: current.icon == name
                                        ? scheme.primary
                                        : scheme.outlineVariant,
                                  ),
                                ),
                                child: Icon(
                                  icon,
                                  size: 20,
                                  color: current.icon == name
                                      ? scheme.onPrimaryContainer
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const SectionLabel('Place'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.arrow_back, size: 16),
                          label: const Text('move left'),
                          onPressed: () => edit((l) => l.movePage(page.id, -1)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.arrow_forward, size: 16),
                          label: const Text('move right'),
                          onPressed: () => edit((l) => l.movePage(page.id, 1)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.ios_share),
                    title: const Text('Copy page as text'),
                    onTap: () {
                      Navigator.pop(ctx);
                      unawaited(copyAsText(context, page: current));
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.copy),
                    title: const Text('Duplicate page'),
                    onTap: () async {
                      Navigator.pop(ctx);
                      await edit((l) => l.duplicatePage(page.id));
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    enabled: pageCount > 1,
                    leading: Icon(Icons.delete_outline, color: pageCount > 1 ? scheme.error : null),
                    title: Text(
                      pageCount > 1 ? 'Delete page' : 'A layout needs at least one page',
                      style: TextStyle(color: pageCount > 1 ? scheme.error : null),
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      await edit((l) => l.removePage(page.id));
                      ref.read(selectedPageProvider.notifier).select(null);
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// Adds a page after [current]: blank, a copy, from a template, or
/// imported. Opens it.
Future<void> addPage(BuildContext context, WidgetRef ref, int layoutId, PageSpec current) async {
  final choice = await showModalBottomSheet<Future<void> Function()>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.add_box_outlined),
            title: const Text('Blank page'),
            onTap: () => Navigator.pop(ctx, () => _addPage(ref, layoutId, current, blankPage())),
          ),
          ListTile(
            leading: const Icon(Icons.copy),
            title: Text('Copy of ${current.title}'),
            onTap: () => Navigator.pop(
              ctx,
              () => _addPage(
                ref,
                layoutId,
                current,
                current.withFreshIds(title: '${current.title} 2'),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.dashboard_outlined),
            title: const Text('From a template'),
            onTap: () => Navigator.pop(ctx, () => addPageFrom(context, ref, layoutId, current)),
          ),
          ListTile(
            leading: const Icon(Icons.content_paste_go),
            title: const Text('Paste a page'),
            subtitle: const Text('copied as text from page settings'),
            onTap: () => Navigator.pop(
              ctx,
              () => addPageFrom(context, ref, layoutId, current, source: ImportSource.clipboard),
            ),
          ),
        ],
      ),
    ),
  );
  await choice?.call();
}

Future<void> _addPage(WidgetRef ref, int layoutId, PageSpec after, PageSpec page) async {
  await ref
      .read(layoutsProvider.notifier)
      .edit(layoutId, (l) => l.addPage(page, afterId: after.id));
  ref.read(selectedPageProvider.notifier).select(page.id);
}

class _Swatch extends StatelessWidget {
  final ThemeRole role;
  final bool selected;
  final VoidCallback onTap;

  const _Swatch({required this.role, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = roleColors(scheme, role);
    return Semantics(
      button: true,
      selected: selected,
      label: '${role.name} accent',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: c.main,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? scheme.onSurface : scheme.outlineVariant,
              width: selected ? 3 : 1,
            ),
          ),
          child: selected ? Icon(Icons.check, color: c.onMain, size: 20) : null,
        ),
      ),
    );
  }
}

/// Owns the page sheet's name fields, and hands back what was typed when
/// the sheet goes away (after its closing animation, not before).
class _NameFields extends StatefulWidget {
  final String title;
  final String heading;
  final void Function(String title, String heading) onClose;
  final Widget Function(TextEditingController title, TextEditingController heading) builder;

  const _NameFields({
    required this.title,
    required this.heading,
    required this.onClose,
    required this.builder,
  });

  @override
  State<_NameFields> createState() => _NameFieldsState();
}

class _NameFieldsState extends State<_NameFields> {
  late final _title = TextEditingController(text: widget.title);
  late final _heading = TextEditingController(text: widget.heading);

  @override
  void dispose() {
    widget.onClose(_title.text, _heading.text);
    _title.dispose();
    _heading.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_title, _heading);
}
