import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../library/macro_step.dart';
import '../../screens/library_editor.dart';
import '../../state/layout_controller.dart';
import '../../state/library_controller.dart';
import '../../theme/cb_theme.dart';
import '../../widgets/cb_widgets.dart';
import '../../widgets/key_picker.dart';
import '../button_action.dart';
import '../icons.dart';
import '../model.dart';
import '../module_registry.dart';
import '../role_colors.dart';
import 'action_button.dart';
import 'library_list.dart';

/// Opens the settings for an action button. Returns the new settings, or
/// null if the sheet was dismissed without saving.
Future<BlockSettings?> editActionButton(BuildContext context, BlockSpec block) =>
    showModalBottomSheet<BlockSettings>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) =>
          FractionallySizedBox(heightFactor: 0.92, child: ActionButtonSettingsSheet(block: block)),
    );

enum _Kind {
  library('Library item', Icons.bookmarks_outlined),
  steps('Steps', Icons.playlist_play),
  send('Send clipboard', Icons.content_paste_go),
  fetch('Get clipboard', Icons.download_outlined),
  compose('Type to send', Icons.edit_outlined),
  page('Open a page', Icons.link);

  final String label;
  final IconData icon;
  const _Kind(this.label, this.icon);

  static _Kind? of(ButtonAction? a) => switch (a) {
    RunLibraryItem() => library,
    RunSteps() => steps,
    SendClipboard() => send,
    FetchClipboard() => fetch,
    Compose() => compose,
    OpenPage() => page,
    RunScript() || UnknownAction() || null => null,
  };
}

class ActionButtonSettingsSheet extends ConsumerStatefulWidget {
  final BlockSpec block;

  const ActionButtonSettingsSheet({super.key, required this.block});

  @override
  ConsumerState<ActionButtonSettingsSheet> createState() => _SheetState();
}

class _SheetState extends ConsumerState<ActionButtonSettingsSheet> {
  late final _initial = ActionButtonSettings.of(widget.block.settings);
  late _Kind? _kind = _Kind.of(_initial.action);
  late int? _itemId = switch (_initial.action) {
    RunLibraryItem(:final itemId) => itemId,
    _ => null,
  };
  late String? _pageId = switch (_initial.action) {
    OpenPage(:final pageId) => pageId,
    _ => null,
  };
  late final List<MacroStepRow> _steps = [
    if (_initial.action case RunSteps(:final steps))
      for (final s in steps) MacroStepRow(s),
  ];
  late final _label = TextEditingController(text: _initial.label)..addListener(_changed);
  late final _info = TextEditingController(text: _initial.info);
  late String _icon = _initial.icon;
  late ThemeRole _color = _initial.color;
  late bool _filled = _initial.filled;

  void _changed() => setState(() {});

  @override
  void dispose() {
    _label.dispose();
    _info.dispose();
    for (final r in _steps) {
      r.dispose();
    }
    super.dispose();
  }

  /// The action as chosen so far; an action this version doesn't know is
  /// kept until the user picks another.
  ButtonAction? get _action => switch (_kind) {
    _Kind.library => _itemId == null ? null : RunLibraryItem(_itemId!),
    _Kind.steps => RunSteps([
      for (final r in _steps)
        if (r.step case final s when s is! TextStep || s.text.isNotEmpty) s,
    ]),
    _Kind.send => const SendClipboard(),
    _Kind.fetch => const FetchClipboard(),
    _Kind.compose => const Compose(),
    _Kind.page => _pageId == null ? null : OpenPage(_pageId!),
    null => _initial.action,
  };

  ActionButtonSettings get _settings => ActionButtonSettings(
    action: _action,
    label: _label.text.trim(),
    info: _info.text.trim(),
    icon: _icon,
    color: _color,
    filled: _filled,
  );

  String? get _cantSave => switch (_kind) {
    null when _initial.action == null => 'Pick what the button does.',
    _Kind.library when _itemId == null => 'Pick a library item.',
    _Kind.steps when (_action! as RunSteps).steps.isEmpty => 'Add at least one step.',
    _Kind.page when _pageId == null => 'Pick a page.',
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final preview = BlockSpec(
      id: widget.block.id,
      module: widget.block.module,
      span: 2,
      settings: _settings.writeTo(widget.block.settings),
    );
    final cantSave = _cantSave;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Row(
            children: [
              Expanded(
                child: Text('TOOL BUTTON', style: CbType.heading(context, 16, scheme.onSurface)),
              ),
              SizedBox(
                width: 180,
                height: ModuleSpec.cellHeight,
                child: ActionButtonBlock(
                  block: BlockContext(
                    block: preview,
                    page: const PageSpec(id: '', title: '', sections: []),
                    placement: Placement.grid,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            children: [
              const SectionLabel('Does'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final k in _Kind.values)
                    ChoiceChip(
                      showCheckmark: false,
                      avatar: Icon(k.icon, size: 16),
                      label: Text(k.label),
                      selected: _kind == k,
                      onSelected: (_) => setState(() => _kind = k),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              ...switch (_kind) {
                _Kind.library => [
                  _LibraryPicker(selected: _itemId, onPick: (id) => setState(() => _itemId = id)),
                ],
                _Kind.steps => [MacroStepsEditor(rows: _steps, onChanged: _changed)],
                _Kind.page => [
                  _PagePicker(selected: _pageId, onPick: (id) => setState(() => _pageId = id)),
                ],
                null when _initial.action is UnknownAction => [
                  Text(
                    'This button\'s action needs a newer ClipBridge. Pick another to replace it.',
                    style: CbType.mono(12, scheme.onSurfaceVariant),
                  ),
                ],
                _ => const <Widget>[],
              },
              const SizedBox(height: 20),
              const SectionLabel('Label'),
              const SizedBox(height: 8),
              TextField(
                controller: _label,
                decoration: const InputDecoration(
                  hintText: 'leave empty to name it after what it does',
                ),
              ),
              const SizedBox(height: 20),
              const SectionLabel('Explanation'),
              const SizedBox(height: 8),
              TextField(
                controller: _info,
                maxLines: 4,
                minLines: 1,
                decoration: const InputDecoration(
                  hintText: 'optional: shown when the button is held',
                ),
              ),
              const SizedBox(height: 20),
              const SectionLabel('Icon'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  KeyChip(
                    label: 'AUTO',
                    tooltip: 'Pick one from the action',
                    selected: _icon.isEmpty,
                    onTap: () => setState(() => _icon = ''),
                  ),
                  for (final MapEntry(key: name, value: icon) in BlockIcons.all.entries)
                    _IconChoice(
                      icon: icon,
                      name: name,
                      selected: _icon == name,
                      onTap: () => setState(() => _icon = name),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              const SectionLabel('Colour'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final role in ThemeRole.values)
                    _ColourChoice(
                      role: role,
                      selected: _color == role,
                      onTap: () => setState(() => _color = role),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Solid'),
                subtitle: const Text('filled with the colour, not outlined'),
                value: _filled,
                onChanged: (v) => setState(() => _filled = v),
              ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (cantSave != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      cantSave,
                      textAlign: TextAlign.center,
                      style: CbType.mono(12, scheme.onSurfaceVariant),
                    ),
                  ),
                FilledButton(
                  onPressed: cantSave != null
                      ? null
                      : () => Navigator.pop(context, _settings.writeTo(widget.block.settings)),
                  child: const Text('SAVE'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Library items by category; a locked sensitive category asks for Face ID
/// before showing its items.
class _LibraryPicker extends ConsumerWidget {
  final int? selected;
  final ValueChanged<int> onPick;

  const _LibraryPicker({required this.selected, required this.onPick});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final library = ref.watch(libraryProvider).value;
    final unlocked = ref.watch(unlockedCategoriesProvider);
    if (library == null) return const Center(child: CircularProgressIndicator());
    if (library.items.isEmpty) {
      return Text(
        'Your library is empty. Save something to it first.',
        style: CbType.mono(12, scheme.onSurfaceVariant),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final c in library.categories)
          if (library.items.where((i) => i.categoryId == c.id).toList() case final items
              when items.isNotEmpty) ...[
            Padding(padding: const EdgeInsets.fromLTRB(0, 8, 0, 6), child: SectionLabel(c.name)),
            if (c.sensitive && !unlocked.contains(c.id))
              OutlinedButton.icon(
                icon: const Icon(Icons.lock_outline, size: 16),
                label: const Text('unlock to choose'),
                onPressed: () => ref.read(unlockedCategoriesProvider.notifier).unlock(c),
              )
            else
              for (final item in items)
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                  selected: item.id == selected,
                  selectedTileColor: scheme.primaryContainer,
                  leading: LibraryKindBadge(kind: item.kind),
                  title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => onPick(item.id!),
                ),
          ],
      ],
    );
  }
}

/// The active layout's pages.
class _PagePicker extends ConsumerWidget {
  final String? selected;
  final ValueChanged<String> onPick;

  const _PagePicker({required this.selected, required this.onPick});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final pages = ref.watch(activeLayoutProvider).value?.layout.pages ?? const [];
    return Column(
      children: [
        for (final p in pages)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            selected: p.id == selected,
            selectedTileColor: scheme.primaryContainer,
            leading: Icon(BlockIcons.of(p.icon)),
            title: Text(p.title),
            onTap: () => onPick(p.id),
          ),
      ],
    );
  }
}

class _IconChoice extends StatelessWidget {
  final IconData icon;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  const _IconChoice({
    required this.icon,
    required this.name,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: name.replaceAll('_', ' '),
      child: Semantics(
        button: true,
        selected: selected,
        label: '${name.replaceAll('_', ' ')} icon',
        excludeSemantics: true,
        child: Material(
          color: selected ? scheme.primaryContainer : CbColors.card(scheme),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(color: selected ? scheme.primary : scheme.outlineVariant),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onTap,
            child: SizedBox.square(
              dimension: 44,
              child: Icon(
                icon,
                size: 20,
                color: selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ColourChoice extends StatelessWidget {
  final ThemeRole role;
  final bool selected;
  final VoidCallback onTap;

  const _ColourChoice({required this.role, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = roleColors(scheme, role);
    return Semantics(
      button: true,
      selected: selected,
      label: '${role.name} colour',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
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
