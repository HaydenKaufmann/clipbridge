import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../home/home_model.dart' show TileSize;
import '../theme/cb_theme.dart';
import 'ai_settings.dart';
import 'chat_controller.dart';
import 'chat_screen.dart';

/// The home screen's Chat widget: a prompt box. What's typed starts a new
/// chat and opens it; without an AI key, a tap opens AI setup instead. Two
/// rows tall, it also lists the latest chats to pick up again.
class ChatPromptTile extends ConsumerStatefulWidget {
  final TileSize size;

  const ChatPromptTile({super.key, this.size = TileSize.wide4});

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
    final field = TextField(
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
    );
    if (widget.size.h < 2) return Center(child: field);
    if (noKey) {
      // Before setup: what it does and one button, not an empty box.
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Describe a tool, like "buttons for Zoom", and the AI builds it as an app '
            'for your home screen.',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: CbType.mono(12, scheme.onSurfaceVariant).copyWith(height: 1.4),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: () => unawaited(openAiSettings(context)),
            icon: const Icon(Icons.chat_bubble_outline, size: 18),
            label: const Text('SET UP AI'),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _Recent(noKey: noKey)),
        const SizedBox(height: 8),
        field,
      ],
    );
  }
}

/// The two latest chats, to open again; or what the box is for.
class _Recent extends ConsumerWidget {
  final bool noKey;

  const _Recent({required this.noKey});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final chats = (ref.watch(chatListProvider).value ?? const []).take(2).toList();
    if (noKey || chats.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Text(
          'Describe a tool, like "buttons for Zoom", and the AI builds it as an app '
          'for your home screen.',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: CbType.mono(12, scheme.onSurfaceVariant).copyWith(height: 1.4),
        ),
      );
    }
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final c in chats)
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => unawaited(openChat(context, c.id)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              child: Row(
                children: [
                  Icon(Icons.history, size: 16, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      c.title.isEmpty ? 'New chat' : c.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: CbType.mono(13, scheme.onSurface),
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 16, color: scheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
