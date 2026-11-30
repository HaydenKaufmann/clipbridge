import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../library/library_item.dart';
import '../library/macro_step.dart';
import '../state/library_controller.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import '../widgets/key_picker.dart';
import 'ducky_import.dart';
import '../workspace/modules/block_feedback.dart';

/// Opens the editor for a new or existing item; returns the saved item.
Future<LibraryItem?> openLibraryEditor(BuildContext context, LibraryItem item) =>
    Navigator.of(context).push(
      MaterialPageRoute<LibraryItem>(
        fullscreenDialog: true,
        builder: (_) => LibraryEditor(initial: item),
      ),
    );

/// Edits a library item's name, category, kind, contents and notes.
class LibraryEditor extends ConsumerStatefulWidget {
  final LibraryItem initial;

  const LibraryEditor({super.key, required this.initial});

  @override
  ConsumerState<LibraryEditor> createState() => _LibraryEditorState();
}

class _LibraryEditorState extends ConsumerState<LibraryEditor> {
  late final _name = TextEditingController(text: widget.initial.name);
  late final _notes = TextEditingController(text: widget.initial.notes);
  late final _text = TextEditingController(text: _firstText(widget.initial.steps) ?? '');
  late int _categoryId = widget.initial.categoryId;
  late LibraryKind _kind = widget.initial.kind;
  late KeyStep? _shortcut = _firstKey(widget.initial.steps);
  late List<MacroStepRow> _steps = [
    for (final s in widget.initial.kind == LibraryKind.macro ? widget.initial.steps : <MacroStep>[])
      MacroStepRow(s),
  ];
  bool _saving = false;

  /// Macros and DuckyScript are folded away until asked for, or when the
  /// item already is a macro.
  late bool _advanced = widget.initial.kind == LibraryKind.macro;

  Future<void> _importDucky() async {
    final saved = await openDuckyImport(context, categoryId: _categoryId);
    if (saved != null && mounted) Navigator.of(context).pop(saved);
  }

  static String? _firstText(List<MacroStep> steps) =>
      steps.whereType<TextStep>().map((s) => s.text).firstOrNull;
  static KeyStep? _firstKey(List<MacroStep> steps) => steps.whereType<KeyStep>().firstOrNull;

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    _text.dispose();
    for (final r in _steps) {
      r.dispose();
    }
    super.dispose();
  }

  /// Switching kind carries over what fits: text into a macro's first step, and so on.
  void _setKind(LibraryKind k) {
    if (k == _kind) return;
    setState(() {
      if (k == LibraryKind.macro && _steps.isEmpty) {
        _steps = [
          if (_kind == LibraryKind.text && _text.text.isNotEmpty)
            MacroStepRow(TextStep(_text.text)),
          if (_kind == LibraryKind.shortcut && _shortcut != null) MacroStepRow(_shortcut!),
        ];
      } else if (_kind == LibraryKind.macro) {
        final steps = _currentSteps();
        if (k == LibraryKind.text && _text.text.isEmpty) _text.text = _firstText(steps) ?? '';
        if (k == LibraryKind.shortcut) _shortcut ??= _firstKey(steps);
      }
      _kind = k;
    });
  }

  List<MacroStep> _currentSteps() => [for (final r in _steps) r.step];

  /// The item as edited, or an error message if it can't be saved yet.
  (LibraryItem?, String?) _build() {
    final name = _name.text.trim();
    final List<MacroStep> steps;
    switch (_kind) {
      case LibraryKind.text:
        if (_text.text.isEmpty) return (null, 'Type the text to send.');
        steps = [TextStep(_text.text)];
      case LibraryKind.shortcut:
        if (_shortcut == null) return (null, 'Pick a key for the shortcut.');
        steps = [_shortcut!];
      case LibraryKind.macro:
        steps = _currentSteps();
        if (steps.isEmpty) return (null, 'Add at least one step.');
        if (steps.any((s) => s is TextStep && s.text.isEmpty)) {
          return (null, 'A text step is empty.');
        }
    }
    final fallbackName = switch (_kind) {
      LibraryKind.text => LibraryItem.defaultName(_text.text),
      _ => steps.map((s) => s.label).join(' → '),
    };
    return (
      widget.initial.copyWith(
        name: name.isEmpty ? fallbackName : name,
        categoryId: _categoryId,
        kind: _kind,
        steps: steps,
        notes: _notes.text,
      ),
      null,
    );
  }

  Future<void> _save() async {
    final (item, error) = _build();
    if (item == null) {
      showBlockNotice(context, error!);
      return;
    }
    setState(() => _saving = true);
    try {
      final saved = await ref.read(libraryProvider.notifier).save(item);
      if (mounted) Navigator.of(context).pop(saved);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickCategory(List<Category> categories) async {
    final created = await showCategorySheet(context, ref);
    if (created != null) setState(() => _categoryId = created.id);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final categories = ref.watch(libraryProvider).value?.categories ?? const [];
    final isNew = widget.initial.id == null;

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: isNew ? 'NEW ITEM' : 'EDIT ITEM',
                leading: SquareIconButton(
                  tooltip: 'Cancel',
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Icon(Icons.close),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  children: [
                    const SectionLabel('Name'),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _name,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(hintText: 'e.g. deploy to staging'),
                    ),
                    const SizedBox(height: 16),
                    const SectionLabel('Category'),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final c in categories)
                          KeyChip(
                            label: c.sensitive ? '🔒 ${c.name}' : c.name,
                            tooltip: c.name,
                            selected: c.id == _categoryId,
                            onTap: () => setState(() => _categoryId = c.id),
                          ),
                        KeyChip(
                          label: '+ new',
                          tooltip: 'New category',
                          selected: false,
                          onTap: () => _pickCategory(categories),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const SectionLabel('Kind'),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        for (final (k, label, tip) in [
                          (LibraryKind.text, 'TEXT', 'Sends text, like the clipboard does'),
                          (LibraryKind.shortcut, 'SHORTCUT', 'Presses one key combo, like ⌘⇧4'),
                          if (_advanced)
                            (LibraryKind.macro, 'MACRO', 'Plays keys, text and pauses in order'),
                        ])
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(left: k == LibraryKind.text ? 0 : 6),
                              child: KeyChip(
                                label: label,
                                tooltip: tip,
                                selected: _kind == k,
                                onTap: () => _setKind(k),
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (!_advanced)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () => setState(() => _advanced = true),
                          child: const Text('more: macros and DuckyScript'),
                        ),
                      )
                    else if (widget.initial.id == null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          icon: const Icon(Icons.file_open_outlined, size: 16),
                          onPressed: _importDucky,
                          label: const Text('import a DuckyScript instead'),
                        ),
                      ),
                    const SizedBox(height: 16),
                    switch (_kind) {
                      LibraryKind.text => _TextEditor(controller: _text),
                      LibraryKind.shortcut => KeyPicker(
                        value: _shortcut,
                        onChanged: (k) => setState(() => _shortcut = k),
                      ),
                      LibraryKind.macro => MacroStepsEditor(
                        rows: _steps,
                        onChanged: () => setState(() {}),
                      ),
                    },
                    const SizedBox(height: 16),
                    const SectionLabel('Notes'),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _notes,
                      minLines: 1,
                      maxLines: 4,
                      decoration: const InputDecoration(hintText: 'optional; searchable'),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  border: Border(top: BorderSide(color: scheme.outlineVariant)),
                ),
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: _saving ? null : _save,
                  child: const Text('SAVE'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TextEditor extends StatelessWidget {
  final TextEditingController controller;

  const _TextEditor({required this.controller});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SectionLabel('Text'),
      const SizedBox(height: 6),
      TextField(
        controller: controller,
        minLines: 3,
        maxLines: 10,
        autocorrect: false,
        style: CbType.mono(14, Theme.of(context).colorScheme.onSurface),
        decoration: const InputDecoration(hintText: 'what gets sent'),
      ),
    ],
  );
}

/// One editable macro step; text steps keep their own controller.
class MacroStepRow {
  static int _nextId = 0;

  final int id = _nextId++;
  MacroStep _step;
  final TextEditingController? text;

  MacroStepRow(this._step)
    : text = _step is TextStep ? TextEditingController(text: _step.text) : null;

  MacroStep get step => text != null ? TextStep(text!.text) : _step;
  set step(MacroStep s) => _step = s;

  void dispose() => text?.dispose();
}

/// Edits a list of macro steps in place: add keys, text and waits, drag to
/// reorder, remove. Used by the library editor and the tool button settings.
/// The caller owns [rows] (and disposes them) and rebuilds on [onChanged].
class MacroStepsEditor extends StatelessWidget {
  static const _waits = [100, 250, 500, 1000, 2000, 3000, 5000];

  final List<MacroStepRow> rows;
  final VoidCallback onChanged;

  const MacroStepsEditor({super.key, required this.rows, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    Future<void> addKey() async {
      final k = await pickKey(context);
      if (k != null) {
        rows.add(MacroStepRow(k));
        onChanged();
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Steps · drag to reorder'),
        const SizedBox(height: 6),
        if (rows.isEmpty)
          InsetBox(
            padding: const EdgeInsets.all(14),
            child: Text(
              'e.g. type your email → press Tab → type your name',
              style: CbType.mono(12, scheme.onSurfaceVariant),
            ),
          )
        else
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorderItem: (from, to) {
              rows.insert(to, rows.removeAt(from));
              onChanged();
            },
            children: [
              for (final (i, r) in rows.indexed)
                Padding(
                  key: ValueKey(r.id),
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Material(
                    color: CbColors.card(scheme),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                      side: BorderSide(color: scheme.outlineVariant),
                    ),
                    child: Row(
                      children: [
                        ReorderableDragStartListener(
                          index: i,
                          child: Tooltip(
                            message: 'Drag to reorder',
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                              child: Icon(
                                Icons.drag_indicator,
                                size: 20,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                        Text(
                          '${i + 1}',
                          style: CbType.heading(context, 11, scheme.onSurfaceVariant),
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: _stepEditor(context, r)),
                        IconButton(
                          tooltip: 'Remove step',
                          icon: Icon(Icons.close, size: 18, color: scheme.onSurfaceVariant),
                          onPressed: () {
                            rows.removeAt(i).dispose();
                            onChanged();
                          },
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: addKey,
                icon: const Icon(Icons.keyboard_command_key, size: 16),
                label: const Text('key'),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  rows.add(MacroStepRow(const TextStep('')));
                  onChanged();
                },
                icon: const Icon(Icons.text_fields, size: 16),
                label: const Text('text'),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  rows.add(MacroStepRow(const WaitStep(Duration(milliseconds: 500))));
                  onChanged();
                },
                icon: const Icon(Icons.hourglass_empty, size: 16),
                label: const Text('wait'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _stepEditor(BuildContext context, MacroStepRow r) {
    final scheme = Theme.of(context).colorScheme;
    return switch (r.step) {
      TextStep() => TextField(
        controller: r.text,
        autocorrect: false,
        style: CbType.mono(13, scheme.onSurface),
        decoration: const InputDecoration(
          hintText: 'text to type',
          isDense: true,
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: EdgeInsets.symmetric(vertical: 12),
        ),
      ),
      final KeyStep k => InkWell(
        onTap: () async {
          final picked = await pickKey(context, initial: k);
          if (picked != null) {
            r.step = picked;
            onChanged();
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              Text(k.label, style: CbType.mono(15, scheme.primary, weight: FontWeight.w700)),
              const SizedBox(width: 8),
              Text('tap to change', style: CbType.mono(11, scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
      // Media keys come from DuckyScript import for now; the modular frontend adds buttons.
      final MediaKeyStep m => DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: m.key,
          style: CbType.mono(13, scheme.onSurface),
          dropdownColor: scheme.surfaceContainerHigh,
          items: [
            for (final k in {...MediaKeys.usages.keys, m.key})
              DropdownMenuItem(value: k, child: Text('media ${MediaKeys.label(k)}')),
          ],
          onChanged: (k) {
            if (k == null) return;
            r.step = MediaKeyStep(k);
            onChanged();
          },
        ),
      ),
      final WaitStep w => DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: w.duration.inMilliseconds,
          style: CbType.mono(13, scheme.onSurface),
          dropdownColor: scheme.surfaceContainerHigh,
          items: [
            // An imported wait can be any length; list it with the presets.
            for (final ms in ({..._waits, w.duration.inMilliseconds}.toList()..sort()))
              DropdownMenuItem(
                value: ms,
                child: Text(WaitStep(Duration(milliseconds: ms)).label),
              ),
          ],
          onChanged: (ms) {
            if (ms == null) return;
            r.step = WaitStep(Duration(milliseconds: ms));
            onChanged();
          },
        ),
      ),
    };
  }
}

/// Creates a category, or edits [existing]: name, the sensitive lock, delete.
/// Returns the new or updated category, or null if cancelled or deleted.
Future<Category?> showCategorySheet(
  BuildContext context,
  WidgetRef ref, {
  Category? existing,
}) async {
  final name = TextEditingController(text: existing?.name ?? '');
  var sensitive = existing?.sensitive ?? false;
  final messenger = ScaffoldMessenger.of(context);
  final result = await showModalBottomSheet<Category>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        final scheme = Theme.of(ctx).colorScheme;
        final library = ref.read(libraryProvider.notifier);

        Future<void> save() async {
          final n = name.text.trim();
          if (n.isEmpty) return;
          try {
            final Category saved;
            if (existing == null) {
              saved = await library.addCategory(n, sensitive: sensitive);
              // You just made it; no need to unlock it straight away.
              if (sensitive) ref.read(unlockedCategoriesProvider.notifier).markOpen(saved.id);
            } else {
              saved = existing.copyWith(name: n, sensitive: sensitive);
              await library.updateCategory(saved);
            }
            if (ctx.mounted) Navigator.pop(ctx, saved);
          } on Object {
            messenger.notice('There\'s already a category called $n.');
          }
        }

        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(ctx).viewInsets.bottom + 16),
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  existing == null ? 'NEW CATEGORY' : 'EDIT CATEGORY',
                  style: CbType.heading(context, 16, scheme.onSurface),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: name,
                  autofocus: existing == null,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(hintText: 'e.g. git, servers, keys'),
                  onSubmitted: (_) => save(),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: sensitive,
                  title: Text('Sensitive', style: CbType.mono(14, scheme.onSurface)),
                  subtitle: Text(
                    'Locked behind Face ID; contents hidden in previews.',
                    style: CbType.mono(12, scheme.onSurfaceVariant),
                  ),
                  onChanged: (v) async {
                    // Taking the lock off needs the same check as opening it.
                    if (!v && existing != null && existing.sensitive) {
                      final ok = await ref
                          .read(unlockedCategoriesProvider.notifier)
                          .unlock(existing);
                      if (!ok) return;
                    }
                    setSheet(() => sensitive = v);
                  },
                ),
                const SizedBox(height: 8),
                FilledButton(onPressed: save, child: const Text('SAVE')),
                if (existing != null && existing.id != Category.unsortedId) ...[
                  const SizedBox(height: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: scheme.error,
                      side: BorderSide(color: scheme.error),
                    ),
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: ctx,
                        builder: (d) => AlertDialog(
                          title: Text('DELETE ${existing.name.toUpperCase()}?'),
                          content: const Text('Its items move to Unsorted.'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(d, false),
                              child: const Text('Cancel'),
                            ),
                            DangerButton(label: 'DELETE', onPressed: () => Navigator.pop(d, true)),
                          ],
                        ),
                      );
                      if (ok != true) return;
                      // Its items land in Unsorted, unlocked, so check first.
                      final unlocked = await ref
                          .read(unlockedCategoriesProvider.notifier)
                          .unlock(existing);
                      if (!unlocked) return;
                      await library.deleteCategory(existing);
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
                    child: const Text('delete category'),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );
  // The controller is left to the GC: the sheet may still be animating closed.
  return result;
}
