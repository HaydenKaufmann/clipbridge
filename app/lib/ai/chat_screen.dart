import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../library/library_item.dart';
import '../state/dongle_controller.dart';
import '../state/library_controller.dart';
import '../store/extension_store.dart';
import '../store/store_screen.dart' as store;
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import '../workspace/modules/block_feedback.dart';
import 'ai_settings.dart';
import 'ai_settings_screen.dart';
import 'artifacts.dart';
import 'chat_controller.dart';
import 'chat_models.dart';
import 'chat_repository.dart';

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
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScreenHeader(
              title: 'CHAT',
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
              ],
            ),
            if (noKey) const _SetupCard(),
            Expanded(
              child: switch (chats) {
                AsyncData(:final value) when value.isEmpty && !noKey => _Empty(
                  onStart: () => _new(context, ref),
                ),
                AsyncData(:final value) => ListView(
                  padding: const EdgeInsets.only(bottom: 24),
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
                          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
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
                AsyncError(:final error) => Center(child: Text('$error')),
                _ => const Center(child: CircularProgressIndicator()),
              },
            ),
          ],
        ),
      ),
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }
}

Future<void> openChat(BuildContext context, int id) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ChatScreen(chatId: id)));

Future<void> openAiSettings(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AiSettingsScreen()));

class _SetupCard extends StatelessWidget {
  const _SetupCard();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: CbColors.card(scheme),
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('MAKE THINGS BY ASKING', style: CbType.heading(context, 15, scheme.onSurface)),
          const SizedBox(height: 8),
          Text(
            'Describe a tool and the AI builds it as an extension for your home screen, or writes '
            'text and code you can type on your computer.\n\nIt uses your own Claude or OpenRouter '
            'API key, kept on this phone. You pay them for what you use.',
            style: CbType.mono(12, scheme.onSurfaceVariant).copyWith(height: 1.4),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: () => openAiSettings(context), child: const Text('SET UP')),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final VoidCallback onStart;
  const _Empty({required this.onStart});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Try "make me buttons for Zoom: mute, camera, share screen" or "a snippet with my '
              'git aliases".',
              textAlign: TextAlign.center,
              style: CbType.mono(12, scheme.onSurfaceVariant).copyWith(height: 1.4),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: onStart, child: const Text('NEW CHAT')),
          ],
        ),
      ),
    );
  }
}

/// One conversation.
class ChatScreen extends ConsumerStatefulWidget {
  final int chatId;

  /// Text to start the composer with, focused (when opened from an app the
  /// chat made, to say what went wrong).
  final String? draft;

  const ChatScreen({super.key, required this.chatId, this.draft});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  late final _input = TextEditingController(text: widget.draft);
  final _scroll = ScrollController();

  @override
  void dispose() {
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
      if (a?.messages.length != b.messages.length || a?.draft.length != b.draft.length) _toEnd();
    });
    final chat = s.chat;
    final results = {
      for (final m in s.messages)
        for (final r in m.toolResults) r.callId: r,
    };

    final items = <Widget>[
      for (final m in s.messages) ..._message(m, results, s.artifacts),
      if (s.busy && s.thinking.isNotEmpty && s.draft.isEmpty) _Thinking(text: s.thinking),
      if (s.draft.isNotEmpty) _AssistantText(text: s.draft),
      for (final t in s.draftTools.values) _DraftToolCard(tool: t),
      if (s.busy && s.draft.isEmpty && s.draftTools.isEmpty && s.thinking.isEmpty)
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
      if (m.text.isNotEmpty) yield _UserBubble(text: m.text);
      return;
    }
    for (final p in m.parts) {
      switch (p) {
        case TextPart(:final text) when text.trim().isNotEmpty:
          yield _AssistantText(text: text);
        case ToolCallPart():
          final result = results[p.id];
          final id = result == null ? null : artifactIdIn(result.content);
          final a = id == null ? null : artifacts[id];
          if (a != null && (p.name == ArtifactTools.create || p.name == ArtifactTools.update)) {
            yield ArtifactCard(artifact: a, chatId: widget.chatId);
          } else {
            yield _ToolNote(call: p, result: result);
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

class _UserBubble extends StatelessWidget {
  final String text;
  const _UserBubble({required this.text});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(top: 12, left: 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: SelectableText(text, style: TextStyle(color: scheme.onPrimaryContainer)),
      ),
    );
  }
}

/// The assistant's text: prose, with fenced code blocks drawn as code you
/// can copy or type on the computer.
class _AssistantText extends StatelessWidget {
  final String text;
  const _AssistantText({required this.text});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pieces = text.split('```');
    return Padding(
      padding: const EdgeInsets.only(top: 12, right: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, piece) in pieces.indexed)
            if (i.isOdd)
              _CodeBlock(
                code: piece.contains('\n') ? piece.substring(piece.indexOf('\n') + 1) : piece,
              )
            else if (piece.trim().isNotEmpty)
              SelectableText(
                piece.trim().replaceAll('**', ''),
                style: TextStyle(color: scheme.onSurface, height: 1.4),
              ),
        ],
      ),
    );
  }
}

class _CodeBlock extends ConsumerWidget {
  final String code;
  const _CodeBlock({required this.code});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final text = code.trimRight();
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: CbColors.inset(scheme),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(10),
            child: SelectableText(text, style: CbType.mono(12, scheme.onSurface)),
          ),
          _TextActions(text: text, name: null),
        ],
      ),
    );
  }
}

/// Copy, type on the computer, and (with [name]) save to the Library.
class _TextActions extends ConsumerWidget {
  final String text;
  final String? name;
  const _TextActions({required this.text, required this.name});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canSend = ref.watch(dongleProvider.select((d) => d.canSend));
    return Wrap(
      alignment: WrapAlignment.end,
      children: [
        TextButton.icon(
          icon: const Icon(Icons.copy, size: 16),
          label: const Text('COPY'),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: text));
            if (context.mounted) showBlockNotice(context, 'Copied');
          },
        ),
        if (name != null)
          TextButton.icon(
            icon: const Icon(Icons.bookmark_add_outlined, size: 16),
            label: const Text('SAVE'),
            onPressed: () async {
              await ref.read(libraryProvider.notifier).save(LibraryItem.text(text, name: name));
              if (context.mounted) showBlockNotice(context, 'Saved to your Library');
            },
          ),
        TextButton.icon(
          icon: const Icon(Icons.keyboard_alt_outlined, size: 16),
          label: const Text('SEND TO COMPUTER'),
          onPressed: !canSend
              ? null
              : () async {
                  try {
                    await ref.read(dongleProvider.notifier).send(text);
                  } on Object catch (e) {
                    if (context.mounted) showBlockNotice(context, 'Couldn\'t send: $e');
                  }
                },
        ),
      ],
    );
  }
}

class _Thinking extends StatelessWidget {
  final String text;
  const _Thinking({required this.text});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final last = text.trim().split('\n').last;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(
        'Thinking… $last',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: CbType.mono(11, scheme.onSurfaceVariant),
      ),
    );
  }
}

class _ToolNote extends StatelessWidget {
  final ToolCallPart call;
  final ToolResultPart? result;
  const _ToolNote({required this.call, required this.result});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final what = switch (call.name) {
      ArtifactTools.list => 'Looked at your artifacts and extensions',
      ArtifactTools.read => 'Read an artifact',
      ArtifactTools.readExtension => 'Read the ${call.input['extension_id']} extension',
      _ => 'Used ${call.name}',
    };
    final failed = result?.isError ?? false;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Icon(
            failed ? Icons.error_outline : Icons.check,
            size: 14,
            color: failed ? scheme.error : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Expanded(child: Text(what, style: CbType.mono(11, scheme.onSurfaceVariant))),
        ],
      ),
    );
  }
}

class _DraftToolCard extends StatelessWidget {
  final DraftTool tool;
  const _DraftToolCard({required this.tool});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = RegExp(r'"title"\s*:\s*"((?:[^"\\]|\\.)*)"')
        .firstMatch(tool.partialJson)
        ?.group(1);
    final making = tool.name == ArtifactTools.create || tool.name == ArtifactTools.update;
    return _CardFrame(
      child: Row(
        children: [
          const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              making
                  ? 'Making ${title ?? 'something'}… ${(tool.partialJson.length / 1024).toStringAsFixed(1)} KB'
                  : 'Using ${tool.name}…',
              style: CbType.mono(12, scheme.onSurface),
            ),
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

class _CardFrame extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  const _CardFrame({required this.child, this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: CbColors.card(scheme),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(padding: const EdgeInsets.all(12), child: child),
        ),
      ),
    );
  }
}

/// Something the AI made, with what you can do with it.
class ArtifactCard extends ConsumerWidget {
  final Artifact artifact;
  final int chatId;
  const ArtifactCard({super.key, required this.artifact, required this.chatId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final a = artifact;
    return _CardFrame(
      onTap: () => _showContent(context, a),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                a.kind == ArtifactKind.extension ? Icons.widgets_outlined : Icons.notes,
                color: scheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(a.title, style: CbType.heading(context, 14, scheme.onSurface)),
                    Text(
                      '${a.kind.label.toUpperCase()} · VERSION ${a.version}',
                      style: CbType.mono(10, scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (a.history.isNotEmpty)
                IconButton(
                  tooltip: 'Undo the last change',
                  icon: const Icon(Icons.undo, size: 18),
                  onPressed: () => ref.read(chatSessionProvider(chatId).notifier).undoArtifact(a),
                ),
            ],
          ),
          const SizedBox(height: 8),
          switch (a.kind) {
            ArtifactKind.snippet => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  a.content,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: CbType.mono(11, scheme.onSurfaceVariant),
                ),
                _TextActions(text: a.content, name: a.title),
              ],
            ),
            ArtifactKind.extension => _ExtensionStatus(artifact: a),
          },
        ],
      ),
    );
  }

  static void _showContent(BuildContext context, Artifact a) => unawaited(
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.8,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
                child: Row(
                  children: [
                    Expanded(child: SectionLabel(a.title)),
                    TextButton.icon(
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('COPY'),
                      onPressed: () => Clipboard.setData(ClipboardData(text: a.content)),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: SelectableText(a.content, style: CbType.mono(11, scheme.onSurface)),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Whether an extension artifact passes the checks, and its Install button.
class _ExtensionStatus extends ConsumerStatefulWidget {
  final Artifact artifact;
  const _ExtensionStatus({required this.artifact});

  @override
  ConsumerState<_ExtensionStatus> createState() => _ExtensionStatusState();
}

class _ExtensionStatusState extends ConsumerState<_ExtensionStatus> {
  late Future<ExtensionCheck> _check = checkExtension(widget.artifact.content);

  @override
  void didUpdateWidget(_ExtensionStatus old) {
    super.didUpdateWidget(old);
    if (old.artifact.content != widget.artifact.content) {
      _check = checkExtension(widget.artifact.content);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final installed = ref.watch(installedExtensionsProvider).value ?? const [];
    return FutureBuilder(
      future: _check,
      builder: (context, snap) {
        final check = snap.data;
        if (check == null) {
          return Text('Checking…', style: CbType.mono(11, scheme.onSurfaceVariant));
        }
        if (!check.ok) {
          return Text(
            'Has ${check.problems.length} problem${check.problems.length == 1 ? '' : 's'}; '
            'the AI is asked to fix ${check.problems.length == 1 ? 'it' : 'them'}.\n'
            '${check.problems.take(3).map((p) => '• $p').join('\n')}',
            style: CbType.mono(11, scheme.error),
          );
        }
        final m = check.manifest!;
        final current = installed.where((e) => e.id == m.id).firstOrNull;
        final same = current != null && jsonEncode(current.toJson()) == jsonEncode(m.toJson());
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (m.summary.isNotEmpty)
              Text(m.summary, style: CbType.mono(11, scheme.onSurfaceVariant)),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: same
                  ? null
                  : () => store.install(
                      context,
                      ref,
                      m,
                      warning:
                          'Made with AI, not from the Store. Check what it can do before you '
                          'install it.',
                    ),
              child: Text(
                same
                    ? 'INSTALLED'
                    : current == null
                    ? 'INSTALL'
                    : 'UPDATE',
              ),
            ),
          ],
        );
      },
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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('The chat that made this app was deleted.')));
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
