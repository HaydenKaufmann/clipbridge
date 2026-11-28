import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/cb_theme.dart';
import 'ai_settings.dart';
import 'chat_controller.dart';
import 'chat_screen.dart';

/// The home screen's Chat widget: a prompt box. What's typed starts a new
/// chat and opens it; without an AI key, a tap opens AI setup instead.
class ChatPromptTile extends ConsumerStatefulWidget {
  const ChatPromptTile({super.key});

  @override
  ConsumerState<ChatPromptTile> createState() => _ChatPromptTileState();
}

class _ChatPromptTileState extends ConsumerState<ChatPromptTile> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  bool _starting = false;

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final text = _input.text.trim();
    if (text.isEmpty || _starting) return;
    setState(() => _starting = true);
    try {
      final chat = await ref.read(chatListProvider.notifier).create();
      _input.clear();
      _focus.unfocus();
      if (mounted) await openChat(context, chat.id, message: text);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final noKey = ref.watch(savedKeysProvider).value?.isEmpty ?? false;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(6),
      borderSide: BorderSide(color: scheme.outlineVariant),
    );
    return Center(
      child: TextField(
        controller: _input,
        focusNode: _focus,
        readOnly: noKey,
        onTap: noKey ? () => unawaited(openAiSettings(context)) : null,
        textInputAction: TextInputAction.send,
        onSubmitted: (_) => unawaited(_start()),
        style: CbType.mono(14, scheme.onSurface),
        decoration: InputDecoration(
          isDense: true,
          hintText: noKey ? 'Set up AI to build tools by asking' : 'Describe a tool to make…',
          hintStyle: CbType.mono(13, scheme.onSurfaceVariant),
          prefixIcon: Icon(Icons.chat_bubble_outline, size: 18, color: scheme.primary),
          suffixIcon: noKey
              ? Icon(Icons.chevron_right, color: scheme.onSurfaceVariant)
              : IconButton(
                  tooltip: 'Start chat',
                  onPressed: _starting ? null : () => unawaited(_start()),
                  icon: Icon(Icons.arrow_upward, color: scheme.primary),
                ),
          filled: true,
          fillColor: CbColors.card(scheme),
          enabledBorder: border,
          border: border,
          focusedBorder: border.copyWith(borderSide: BorderSide(color: scheme.primary)),
        ),
      ),
    );
  }
}
