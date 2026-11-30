import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import '../workspace/modules/block_feedback.dart';
import 'ai_settings.dart';
import 'ai_settings_screen.dart';
import 'artifacts.dart';
import 'chat_controller.dart';
import 'chat_models.dart';
import 'chat_repository.dart';
import 'chat_messages.dart';

/// The Chat app: your chats, newest first.
class ChatsScreen extends ConsumerWidget {
  const ChatsScreen({super.key});

  Future<void> _new(BuildContext context, WidgetRef ref) async {
    final chat = await ref.read(chatListProvider.notifier).create();
    if (context.mounted) await openChat(context, chat.id);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final chats = ref.watch(chatListProvider);
    final keys = ref.watch(savedKeysProvider);
    final noKey = keys.value?.isEmpty ?? false;

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'ASK AI',
                actions: [
                  SquareIconButton(
                    tooltip: 'AI settings',
                    onPressed: () => openAiSettings(context),
                    child: const Icon(Icons.tune),
                  ),
                  SquareIconButton(
                    tooltip: 'New chat',
                    onPressed: noKey ? () => openAiSettings(context) : () => _new(context, ref),
                    child: const Icon(Icons.add),
                  ),
                  HelpButton(onPressed: () => _showHelp(context)),
                ],
              ),
              Expanded(
                // Before a key there's only the setup card, scrolled so large
                // text still fits.
                child: switch (chats) {
                  _ when noKey => ListView(children: const [_SetupCard()]),
                  AsyncData(:final value) when value.isEmpty => _Empty(
                    onStart: () => _new(context, ref),
                  ),
                  AsyncData(:final value) => ListView(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                    children: [
                      BlockGroup(
                        children: [
                          for (final c in value)
                            Dismissible(
                              key: ValueKey(c.id),
                              direction: DismissDirection.endToStart,
                              background: Container(
                                color: scheme.errorContainer,
                                alignment: Alignment.centerRight,
                                padding: const EdgeInsets.only(right: 20),
                                child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
                              ),
                              onDismissed: (_) => ref.read(chatListProvider.notifier).delete(c.id),
                              child: ListTile(
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                                title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                  '${c.model} · ${formatCost(c.cost)} · ${_ago(c.updatedAt)}',
                                ),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => openChat(context, c.id),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                  AsyncError(:final error) => ListView(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                    children: [
                      BlockCard(
                        child: TipRow(Icons.error_outline, 'Couldn\'t load your chats: $error'),
                      ),
                    ],
                  ),
                  _ => const Center(child: CircularProgressIndicator()),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showHelp(BuildContext context) => unawaited(
    showHelpSheet(
      context,
      title: 'ASK AI',
      tips: const [
        (
          Icons.auto_awesome_outlined,
          'Describe a tool, like "buttons for Zoom", and the AI makes it as an app for your home screen.',
        ),
        (
          Icons.key_outlined,
          'It uses your own API key, kept on this phone. Each chat shows its cost.',
        ),
        (Icons.swipe_left_outlined, 'Swipe a chat left to delete it.'),
      ],
    ),
  );

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }
}

/// Starts a new chat with [text] (from History or the Library) quoted in the
/// composer, for the user to say what they want done with it.
Future<void> askAiAbout(BuildContext context, WidgetRef ref, String text, {String? from}) async {
  const max = 20000;
  final quoted = text.length > max ? '${text.substring(0, max)}\n… (cut off)' : text;
  final chat = await ref.read(chatListProvider.notifier).create();
  if (!context.mounted) return;
  final fence = quoted.contains('```') ? '~~~' : '```';
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          ChatScreen(chatId: chat.id, draft: '${from ?? 'This'}:\n$fence\n$quoted\n$fence\n\n'),
    ),
  );
}

/// Opens chat [id]; with [message], sends it as soon as the chat has loaded.
Future<void> openChat(BuildContext context, int id, {String? message}) => Navigator.of(context)
    .push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(chatId: id, message: message),
      ),
    );

Future<void> openAiSettings(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AiSettingsScreen()));

class _SetupCard extends StatelessWidget {
  const _SetupCard();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: BlockCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('MAKE THINGS BY ASKING', style: CbType.heading(context, 16, scheme.onSurface)),
            const SizedBox(height: 8),
            Text(
              'Describe what you want and the AI makes it: an app for your home screen, or text '
              'to type on your computer. For example:',
              style: CbType.prose(12, scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            const TipRow(
              Icons.dashboard_customize_outlined,
              '"make me buttons for Zoom: mute, camera, share screen"',
            ),
            const TipRow(Icons.notes, '"write a polite out-of-office reply"'),
            const SizedBox(height: 14),
            const SectionLabel('To start'),
            const SizedBox(height: 6),
            const TipRow(
              Icons.looks_one_outlined,
              'Make an account with Claude (by Anthropic), or OpenRouter, which offers many AIs.',
            ),
            const TipRow(
              Icons.looks_two_outlined,
              'Make a key there and paste it here. We show you how.',
            ),
            const TipRow(
              Icons.looks_3_outlined,
              'You pay them as you go: short chats cost cents, long ones can reach dollars. '
              'You set a limit, and every chat shows its cost.',
            ),
            const SizedBox(height: 12),
            FilledButton(onPressed: () => openAiSettings(context), child: const Text('SET UP')),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final VoidCallback onStart;
  const _Empty({required this.onStart});

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
    children: [
      BlockCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const TipRow(Icons.chat_bubble_outline, 'No chats yet. Try:'),
            const TipRow(
              Icons.dashboard_customize_outlined,
              '"make me buttons for Zoom: mute, camera, share screen"',
            ),
            const TipRow(Icons.notes, '"a snippet with my git aliases"'),
            const SizedBox(height: 10),
            FilledButton(onPressed: onStart, child: const Text('NEW CHAT')),
          ],
        ),
      ),
    ],
  );
}

/// One conversation.
class ChatScreen extends ConsumerStatefulWidget {
  final int chatId;

  /// Text to start the composer with, focused (when opened from an app the
  /// chat made, to say what went wrong).
  final String? draft;

  /// A first message to send once the chat has loaded (from the home
  /// screen's Chat widget).
  final String? message;

  const ChatScreen({super.key, required this.chatId, this.draft, this.message});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  late final _input = TextEditingController(text: widget.draft);
  final _scroll = ScrollController();
  ProviderSubscription<ChatState>? _first;

  @override
  void initState() {
    super.initState();
    if (widget.message case final message?) {
      // The session loads asynchronously; send once it has the chat.
      _first = ref.listenManual(chatSessionProvider(widget.chatId), (_, s) {
        if (s.chat == null || s.busy) return;
        _first?.close();
        _first = null;
        unawaited(_session.send(message));
      }, fireImmediately: true);
    }
  }

  @override
  void dispose() {
    _first?.close();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  ChatSession get _session => ref.read(chatSessionProvider(widget.chatId).notifier);

  void _send() {
    final text = _input.text;
    if (text.trim().isEmpty) return;
    _input.clear();
    unawaited(_session.send(text));
  }

  void _toEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _pickModel(Chat chat) async {
    final service = AiService.values.asNameMap()[chat.service] ?? AiService.claude;
    final m = await pickModel(context, service, current: chat.model);
    if (m != null) await _session.setModel(service, m);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = ref.watch(chatSessionProvider(widget.chatId));
    ref.listen(chatSessionProvider(widget.chatId), (a, b) {
      if (a?.messages.length != b.messages.length ||
          a?.draft.length != b.draft.length ||
          a?.pendingAccess != b.pendingAccess) {
        _toEnd();
      }
    });
    final chat = s.chat;
    final results = {
      for (final m in s.messages)
        for (final r in m.toolResults) r.callId: r,
    };

    final items = <Widget>[
      for (final m in s.messages) ..._message(m, results, s.artifacts),
      if (s.busy && s.thinking.isNotEmpty && s.draft.isEmpty) Thinking(text: s.thinking),
      if (s.draft.isNotEmpty) AssistantText(text: s.draft),
      for (final t in s.draftTools.values) DraftToolCard(tool: t),
      if (s.pendingAccess case final access?)
        AccessCard(access: access, onAnswer: _session.answerAccess),
      if (s.busy &&
          s.pendingAccess == null &&
          s.draft.isEmpty &&
          s.draftTools.isEmpty &&
          s.thinking.isEmpty)
        const Padding(
          padding: EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          ),
        ),
      if (!s.busy && s.stop == StopReason.maxTokens)
        _Banner(
          text: 'The answer hit its length limit.',
          action: 'CONTINUE',
          onAction: () => _session.send('Continue.'),
        ),
      if (!s.busy && s.stop == StopReason.refusal)
        const _Banner(text: 'The model declined to answer that.'),
      if (s.error case final e?)
        _Banner(
          text: e.message,
          error: true,
          action: e.retryable ? 'TRY AGAIN' : null,
          onAction: _session.retry,
        ),
      if (s.overCap && chat != null)
        _Banner(
          text:
              'This chat has cost ${formatCost(chat.cost)}, past the ${formatCost(chat.costCap)} you set. Carry on?',
          action: 'ALLOW MORE',
          onAction: _session.allowMore,
        ),
    ];

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScreenHeader(
              title: (chat?.title ?? 'CHAT').toUpperCase(),
              leading: SquareIconButton(
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Icon(Icons.arrow_back),
              ),
              actions: [
                if (chat != null)
                  Tooltip(
                    message: 'What this chat has cost',
                    child: Text(formatCost(chat.cost), style: CbType.mono(13, scheme.primary)),
                  ),
              ],
            ),
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: items,
              ),
            ),
            if (chat != null)
              _Composer(
                controller: _input,
                busy: s.busy,
                model: chat.model,
                autofocus: widget.draft != null,
                onModel: () => _pickModel(chat),
                onSend: _send,
                onStop: _session.stop,
              ),
          ],
        ),
      ),
    );
  }

  Iterable<Widget> _message(
    ChatMessage m,
    Map<String, ToolResultPart> results,
    Map<int, Artifact> artifacts,
  ) sync* {
    if (m.role == ChatRole.user) {
      if (m.text.isNotEmpty) yield UserBubble(text: m.text);
      return;
    }
    for (final p in m.parts) {
      switch (p) {
        case TextPart(:final text) when text.trim().isNotEmpty:
          yield AssistantText(text: text);
        case ToolCallPart():
          final result = results[p.id];
          final id = result == null ? null : artifactIdIn(result.content);
          final a = id == null ? null : artifacts[id];
          if (a != null && (p.name == ArtifactTools.create || p.name == ArtifactTools.update)) {
            yield ArtifactCard(artifact: a, chatId: widget.chatId);
          } else {
            yield ToolNote(call: p, result: result);
          }
        default:
          break;
      }
    }
  }
}

/// The artifact id a create/update result names.
int? artifactIdIn(String result) =>
    int.tryParse(RegExp(r'^(?:Made|Updated) \w+ (\d+)').firstMatch(result)?.group(1) ?? '');

class _Composer extends StatelessWidget {
  final TextEditingController controller;
  final bool busy;
  final String model;
  final VoidCallback onModel;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final bool autofocus;

  const _Composer({
    required this.controller,
    required this.busy,
    this.autofocus = false,
    required this.model,
    required this.onModel,
    required this.onSend,
    required this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      decoration: BoxDecoration(
        color: CbColors.card(scheme),
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: busy ? null : onModel,
              icon: const Icon(Icons.auto_awesome, size: 16),
              label: Text(model, style: CbType.mono(11, scheme.primary)),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  autofocus: autofocus,
                  minLines: 1,
                  maxLines: 6,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(hintText: 'Ask for something'),
                ),
              ),
              const SizedBox(width: 8),
              busy
                  ? IconButton.filledTonal(
                      tooltip: 'Stop',
                      onPressed: onStop,
                      icon: const Icon(Icons.stop),
                    )
                  : IconButton.filled(
                      tooltip: 'Send',
                      onPressed: onSend,
                      icon: const Icon(Icons.arrow_upward),
                    ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  final String text;
  final bool error;
  final String? action;
  final VoidCallback? onAction;
  const _Banner({required this.text, this.error = false, this.action, this.onAction});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        border: Border.all(color: error ? scheme.error : scheme.outline),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: CbType.mono(12, error ? scheme.error : scheme.onSurface)),
          ),
          if (action case final a?) TextButton(onPressed: onAction, child: Text(a)),
        ],
      ),
    );
  }
}

/// Opens the chat that made AI-made extension [extensionId], with the
/// composer ready to say what went wrong with app [appName].
Future<void> openSourceChat(
  BuildContext context,
  WidgetRef ref,
  String extensionId,
  String appName, {
  String? details,
}) async {
  final repo = await ref.read(chatRepositoryProvider.future);
  final a = await repo.artifactForExtension(extensionId);
  final chatId = a?.chatId;
  if (!context.mounted) return;
  if (a == null || chatId == null || await repo.chat(chatId) == null) {
    if (context.mounted) {
      showBlockNotice(context, 'The chat that made this app was deleted.');
    }
    return;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ChatScreen(
        chatId: chatId,
        draft: details == null
            ? 'The "$appName" app (artifact ${a.id}) didn\'t work as expected: '
            : 'The "$appName" app (artifact ${a.id}) didn\'t work as expected.\n\n$details',
      ),
    ),
  );
}
