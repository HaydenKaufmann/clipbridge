import 'package:flutter/material.dart';

import '../widgets/cb_widgets.dart';
import '../workspace/modules/help_topics.dart';
import '../workspace/modules/key_bar.dart';
import '../workspace/modules/live_keyboard.dart';
import '../workspace/modules/mouse_buttons.dart';
import '../workspace/modules/not_connected_notice.dart';
import '../workspace/modules/trackpad.dart';

/// Trackpad and live keyboard for the computer the dongle is plugged into.
class RemoteScreen extends StatelessWidget {
  const RemoteScreen({super.key});

  void _showHelp(BuildContext context) =>
      showHelpSheet(context, title: HelpTopic.remote.title, tips: HelpTopic.remote.tips);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScreenHeader(
              title: 'REMOTE',
              actions: [
                const LiveKeyboardButton(),
                HelpButton(onPressed: () => _showHelp(context)),
              ],
            ),
            const NotConnectedNotice(message: 'Connect to a paired dongle to use the trackpad.'),
            const LiveKeyboardCapture(),
            const KeyBar(),
            const Expanded(
              child: Padding(padding: EdgeInsets.fromLTRB(20, 4, 20, 0), child: Trackpad()),
            ),
            const Padding(padding: EdgeInsets.fromLTRB(20, 12, 20, 12), child: MouseButtons()),
          ],
        ),
      ),
    );
  }
}
