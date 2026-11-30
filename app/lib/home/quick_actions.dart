import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai/chat_screen.dart';
import '../ai/chat_controller.dart';
import '../workspace/modules/clipboard_actions.dart';
import '../state/dongle_controller.dart';
import '../workspace/modules/block_feedback.dart';
import '../workspace/modules/clipboard_buttons.dart';
import '../workspace/modules/library_list.dart';
import '../workspace/modules/remote_session.dart';
import 'app_screen.dart';
import 'apps.dart';

/// One of an app's own shortcuts, shown at the top of its hold menu, like
/// the quick actions on an iPhone icon. [run] gets the home screen's
/// context, after the menu has closed.
class QuickAction {
  final String label;
  final IconData icon;
  final void Function(BuildContext context, WidgetRef ref) run;

  const QuickAction({required this.label, required this.icon, required this.run});
}

/// Up to three shortcuts for built-in app [appId]; none for other apps.
List<QuickAction> quickActionsFor(String appId) => switch (appId) {
  AppIds.keysMouse => [
    QuickAction(
      label: 'Keyboard',
      icon: Icons.keyboard_outlined,
      run: (context, ref) {
        if (ref.read(dongleProvider).canSend) {
          ref.read(liveKeyboardProvider.notifier).set(true);
        } else {
          unawaited(openApp(context, AppIds.dongles));
        }
      },
    ),
  ],
  AppIds.clipboard => [
    QuickAction(
      label: 'Send',
      icon: Icons.content_paste_go,
      run: (context, ref) =>
          unawaited(_report(context, ref.read(clipboardActionsProvider.notifier).sendClipboard())),
    ),
    QuickAction(
      label: 'Get',
      icon: Icons.download_outlined,
      run: (context, ref) => unawaited(
        _report(context, ref.read(clipboardActionsProvider.notifier).fetchFromComputer()),
      ),
    ),
    QuickAction(
      label: 'Type',
      icon: Icons.edit_outlined,
      run: (context, ref) => unawaited(composeAndSend(context, ref)),
    ),
  ],
  AppIds.library => [
    QuickAction(
      label: 'New snippet',
      icon: Icons.add,
      run: (context, ref) => unawaited(newLibraryItem(context, ref)),
    ),
  ],
  AppIds.chat => [
    QuickAction(
      label: 'New chat',
      icon: Icons.add_comment_outlined,
      run: (context, ref) => unawaited(() async {
        final chat = await ref.read(chatListProvider.notifier).create();
        if (context.mounted) await openChat(context, chat.id);
      }()),
    ),
  ],
  _ => const [],
};

Future<void> _report(BuildContext context, Future<String?> action) async {
  final message = await action;
  if (message != null && context.mounted) showBlockNotice(context, message);
}
