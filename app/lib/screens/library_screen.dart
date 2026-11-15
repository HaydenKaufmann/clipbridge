import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/library_controller.dart';
import '../widgets/cb_widgets.dart';
import '../workspace/modules/help_topics.dart';
import '../workspace/modules/library_list.dart';

/// Saved text, shortcuts and macros, sorted into categories.
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  void _showHelp(BuildContext context) =>
      showHelpSheet(context, title: HelpTopic.library.title, tips: HelpTopic.library.tips);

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
