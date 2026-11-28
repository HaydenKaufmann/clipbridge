import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/library_controller.dart';
import '../../widgets/cb_widgets.dart';
import '../../widgets/key_picker.dart';
import '../model.dart';
import 'help_topics.dart';
import 'key_bar.dart';

/// Settings sheets for the modules that have options. Each returns the new
/// settings, or null if dismissed. Settings a sheet doesn't know are kept.

Future<BlockSettings?> _sheet(BuildContext context, Widget Function(BuildContext) builder) =>
    showModalBottomSheet<BlockSettings>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: builder(ctx),
      ),
    );

/// A titled sheet body with a SAVE button.
class _SheetBody extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final VoidCallback onSave;

  const _SheetBody({required this.title, required this.children, required this.onSave});

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(title),
          const SizedBox(height: 12),
          ...children,
          const SizedBox(height: 16),
          FilledButton(onPressed: onSave, child: const Text('SAVE')),
        ],
      ),
    ),
  );
}

/// The not-connected notice's message.
Future<BlockSettings?> editNoticeMessage(BuildContext context, BlockSpec block) {
  final text = TextEditingController(text: block.settings.string('message', ''));
  return _sheet(
    context,
    (ctx) => _SheetBody(
      title: 'Not connected notice',
      onSave: () => Navigator.pop(ctx, block.settings.withValue('message', text.text.trim())),
      children: [
        TextField(
          controller: text,
          autofocus: true,
          maxLines: 3,
          minLines: 1,
          decoration: const InputDecoration(hintText: 'shown while no dongle is connected'),
        ),
      ],
    ),
  ).whenComplete(text.dispose);
}

/// A note's heading, text and command.
Future<BlockSettings?> editNote(BuildContext context, BlockSpec block) {
  final title = TextEditingController(text: block.settings.string('title', ''));
  final text = TextEditingController(text: block.settings.string('text', ''));
  final code = TextEditingController(text: block.settings.string('code', ''));
  BlockSettings save() {
    var s = block.settings;
    for (final (key, c) in [('title', title), ('text', text), ('code', code)]) {
      s = s.withValue(key, c.text.trim().isEmpty ? null : c.text.trim());
    }
    return s;
  }

  return _sheet(
    context,
    (ctx) => _SheetBody(
      title: 'Note',
      onSave: () => Navigator.pop(ctx, save()),
      children: [
        TextField(
          controller: title,
          decoration: const InputDecoration(labelText: 'Heading (optional)'),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: text,
          autofocus: true,
          maxLines: 6,
          minLines: 2,
          decoration: const InputDecoration(
            labelText: 'Text',
            hintText: 'what a button does, when to use it…',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: code,
          maxLines: 3,
          minLines: 1,
          decoration: const InputDecoration(labelText: 'Command (optional, tap to copy)'),
        ),
      ],
    ),
  ).whenComplete(() {
    title.dispose();
    text.dispose();
    code.dispose();
  });
}

/// Which modifiers and keys the key bar shows (in the bar's usual order).
Future<BlockSettings?> editKeyBar(BuildContext context, BlockSpec block) {
  final mods = {...block.settings.strings('mods') ?? KeyBar.allMods.map((m) => m.id)};
  final keys = {...block.settings.strings('keys') ?? KeyBar.allKeys.map((k) => k.id)};
  return _sheet(
    context,
    (ctx) => StatefulBuilder(
      builder: (ctx, setState) => _SheetBody(
        title: 'Key bar',
        onSave: () => Navigator.pop(
          ctx,
          block.settings
              .withValue('mods', [
                for (final m in KeyBar.allMods)
                  if (mods.contains(m.id)) m.id,
              ])
              .withValue('keys', [
                for (final k in KeyBar.allKeys)
                  if (keys.contains(k.id)) k.id,
              ]),
        ),
        children: [
          const SectionLabel('Modifiers'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final m in KeyBar.allMods)
                KeyChip(
                  label: m.label,
                  tooltip: m.name,
                  selected: mods.contains(m.id),
                  onTap: () =>
                      setState(() => mods.contains(m.id) ? mods.remove(m.id) : mods.add(m.id)),
                ),
            ],
          ),
          const SizedBox(height: 16),
          const SectionLabel('Keys'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final k in KeyBar.allKeys)
                KeyChip(
                  label: k.label,
                  tooltip: k.name,
                  selected: keys.contains(k.id),
                  onTap: () =>
                      setState(() => keys.contains(k.id) ? keys.remove(k.id) : keys.add(k.id)),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Whether the library list follows the category chips or always shows one category.
Future<BlockSettings?> editLibraryList(BuildContext context, BlockSpec block) {
  int? category = switch (block.settings.raw['category']) {
    final int id => id,
    _ => null,
  };
  return _sheet(
    context,
    (ctx) => Consumer(
      builder: (ctx, ref, _) {
        final categories = ref.watch(libraryProvider).value?.categories ?? const [];
        return StatefulBuilder(
          builder: (ctx, setState) => _SheetBody(
            title: 'Library list shows',
            onSave: () => Navigator.pop(ctx, block.settings.withValue('category', category)),
            children: [
              RadioGroup<int?>(
                groupValue: category,
                onChanged: (v) => setState(() => category = v),
                child: Column(
                  children: [
                    const RadioListTile<int?>(
                      value: null,
                      title: Text('the category picked in the chips'),
                      contentPadding: EdgeInsets.zero,
                    ),
                    for (final c in categories)
                      RadioListTile<int?>(
                        value: c.id,
                        title: Text(c.sensitive ? '🔒 ${c.name}' : c.name),
                        contentPadding: EdgeInsets.zero,
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// The help button's topic, and whether it can replay the walkthrough.
Future<BlockSettings?> editHelp(BuildContext context, BlockSpec block) {
  var topic =
      HelpTopic.values.asNameMap()[block.settings.string('topic', '')] ?? HelpTopic.clipboard;
  var walkthrough = block.settings.flag('walkthrough', false);
  return _sheet(
    context,
    (ctx) => StatefulBuilder(
      builder: (ctx, setState) => _SheetBody(
        title: 'Help',
        onSave: () => Navigator.pop(
          ctx,
          block.settings
              .withValue('topic', topic.name)
              .withValue('walkthrough', walkthrough ? true : null),
        ),
        children: [
          RadioGroup<HelpTopic>(
            groupValue: topic,
            onChanged: (v) => setState(() => topic = v!),
            child: Column(
              children: [
                for (final t in HelpTopic.values)
                  RadioListTile<HelpTopic>(
                    value: t,
                    title: Text('Tips on ${t.title.toLowerCase()}'),
                    contentPadding: EdgeInsets.zero,
                  ),
              ],
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Offer to replay getting started'),
            value: walkthrough,
            onChanged: (v) => setState(() => walkthrough = v),
          ),
        ],
      ),
    ),
  );
}
