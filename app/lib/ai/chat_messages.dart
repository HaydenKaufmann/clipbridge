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
import 'artifacts.dart';
import 'chat_controller.dart';
import 'chat_models.dart';
import 'chat_repository.dart';
import 'context_tools.dart';

class UserBubble extends StatelessWidget {
  final String text;
  const UserBubble({super.key, required this.text});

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
class AssistantText extends StatelessWidget {
  final String text;
  const AssistantText({super.key, required this.text});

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
                style: CbType.prose(13, scheme.onSurface),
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
          label: const Text('copy'),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: text));
            if (context.mounted) showBlockNotice(context, 'Copied');
          },
        ),
        if (name != null)
          TextButton.icon(
            icon: const Icon(Icons.bookmark_add_outlined, size: 16),
            label: const Text('save'),
            onPressed: () async {
              await ref.read(libraryProvider.notifier).save(LibraryItem.text(text, name: name));
              if (context.mounted) showBlockNotice(context, 'Saved to your Library');
            },
          ),
        TextButton.icon(
          icon: const Icon(Icons.keyboard_alt_outlined, size: 16),
          label: const Text('send to computer'),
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

class Thinking extends StatelessWidget {
  final String text;
  const Thinking({super.key, required this.text});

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

class ToolNote extends StatelessWidget {
  final ToolCallPart call;
  final ToolResultPart? result;
  const ToolNote({super.key, required this.call, required this.result});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final what = switch (call.name) {
      ArtifactTools.list => 'Looked at your apps',
      ArtifactTools.read => 'Read an artifact',
      ArtifactTools.readExtension => 'Read the ${call.input['extension_id']} extension',
      ContextTools.readComputerClipboard => 'Read your computer\'s clipboard',
      ContextTools.readPhoneClipboard => 'Read this phone\'s clipboard',
      ContextTools.searchHistory => switch (call.input['query']) {
        final String q when q.trim().isNotEmpty => 'Looked in History for "${q.trim()}"',
        _ => 'Looked at your recent History',
      },
      ContextTools.checkComputer => 'Checked the computer',
      _ => 'Used ${call.name}',
    };
    final failed = result?.isError ?? false;
    final denied = result?.content.startsWith('The user didn\'t allow') ?? false;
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
          Expanded(
            child: Text(
              denied ? 'Not allowed: ${what[0].toLowerCase()}${what.substring(1)}' : what,
              style: CbType.mono(11, scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

class DraftToolCard extends StatelessWidget {
  final DraftTool tool;
  const DraftToolCard({super.key, required this.tool});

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

class _CardFrame extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  const _CardFrame({required this.child, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: BlockCard(onTap: onTap, padding: const EdgeInsets.all(12), child: child),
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
                      label: const Text('copy'),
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

/// The AI asks to read something of the user's; nothing is read until they
/// answer.
class AccessCard extends StatelessWidget {
  final ContextAccess access;
  final void Function(AccessAnswer) onAnswer;
  const AccessCard({super.key, required this.access, required this.onAnswer});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: BlockCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  switch (access) {
                    ContextAccess.computerClipboard => Icons.computer,
                    ContextAccess.phoneClipboard => Icons.content_paste,
                    ContextAccess.history => Icons.history,
                  },
                  size: 18,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'The AI wants to ${access.ask}.',
                    style: CbType.heading(context, 14, scheme.onSurface),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              access == ContextAccess.history
                  ? 'What it finds is sent to your AI provider.'
                  : 'Whatever is on it is sent to your AI provider, so check it isn\'t a password.',
              style: CbType.prose(12, scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: () => onAnswer(AccessAnswer.deny),
                  child: const Text('DON\'T ALLOW'),
                ),
                OutlinedButton(
                  onPressed: () => onAnswer(AccessAnswer.chat),
                  child: const Text('ALLOW IN THIS CHAT'),
                ),
                FilledButton(
                  onPressed: () => onAnswer(AccessAnswer.once),
                  child: const Text('ALLOW ONCE'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
