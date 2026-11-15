import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/library_controller.dart';
import '../widgets/cb_widgets.dart';
import '../workspace/modules/library_list.dart';

/// Saved text, shortcuts and macros, sorted into categories.
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  void _showHelp(BuildContext context) => showHelpSheet(
    context,
    title: 'LIBRARY',
    tips: const [
      (
        Icons.text_fields,
        'TEXT items send like the clipboard: pasted with the agent, typed without it.',
      ),
      (
        Icons.keyboard_command_key,
        'SHORTCUT items press one key combo on your computer, like ⌘⇧4.',
      ),
      (
        Icons.playlist_play,
        'MACRO items play keys, text and pauses in order: ⌘space → "Terminal" → ↵.',
      ),
      (
        Icons.file_open_outlined,
        'Import a DuckyScript as a macro from a file or the clipboard; you review the steps '
            'before saving. Copy a macro out again from its ⋯ menu.',
      ),
      (Icons.touch_app_outlined, 'Tap an item to send or play it. Tap ⋯ to edit, copy or delete.'),
      (Icons.label_outline, 'Hold a category chip to rename it, lock it or delete it.'),
      (
        Icons.lock_outline,
        'Sensitive categories need Face ID to open, and lock again when you leave the app.',
      ),
    ],
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(libraryProvider.select((l) => l.hasValue));

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'LIBRARY',
                actions: [
                  SquareIconButton(
                    tooltip: 'New item',
                    onPressed: loaded ? () => newLibraryItem(context, ref) : null,
                    child: const Icon(Icons.add),
                  ),
                  SquareIconButton(
                    tooltip: 'Import DuckyScript',
                    onPressed: loaded ? () => importDuckyScript(context, ref) : null,
                    child: const Icon(Icons.file_open_outlined),
                  ),
                  HelpButton(onPressed: () => _showHelp(context)),
                ],
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: LibrarySearchField(),
              ),
              const LibraryCategoryChips(),
              const Expanded(child: LibraryList()),
            ],
          ),
        ),
      ),
    );
  }
}
