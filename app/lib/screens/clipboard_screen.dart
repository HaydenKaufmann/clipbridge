import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/navigation.dart';
import '../widgets/cb_widgets.dart';
import '../widgets/status_card.dart';
import '../widgets/walkthrough.dart';
import '../workspace/modules/help_topics.dart';
import '../workspace/modules/clipboard_buttons.dart';
import '../workspace/modules/history_list.dart';

/// The main tab: send what's on the phone's clipboard, and the history of what was sent.
class ClipboardScreen extends ConsumerWidget {
  const ClipboardScreen({super.key});

  void _showHelp(BuildContext context, WidgetRef ref) => showHelpSheet(
    context,
    title: HelpTopic.clipboard.title,
    tips: HelpTopic.clipboard.tips,
    onReplayWalkthrough: ref.read(walkthroughProvider.notifier).start,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'CLIPBRIDGE',
                showMark: true,
                actions: [HelpButton(onPressed: () => _showHelp(context, ref))],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: StatusCard(onOpenDetails: ref.read(shellOpenProvider.notifier).close),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: HistorySearchField(),
              ),
              const Expanded(child: HistoryList()),
            ],
          ),
        ),
      ),
      bottomNavigationBar: const SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TransferProgressBar(),
            Padding(padding: EdgeInsets.fromLTRB(20, 12, 20, 12), child: ClipboardActionRow()),
          ],
        ),
      ),
    );
  }
}
