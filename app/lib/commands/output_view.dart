import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai/artifacts.dart' show aiExtensionPrefix;
import '../ai/chat_screen.dart' show openSourceChat;
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import 'command_outputs.dart';
import 'command_runner.dart';

/// The Output block: the app's latest run, as a report with the raw output
/// a tap away, and its earlier runs.
class OutputBlock extends ConsumerWidget {
  final String appId;
  final String appName;

  const OutputBlock({super.key, required this.appId, required this.appName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(commandOutputsProvider.select((s) => s[appId] ?? const []));
    final scheme = Theme.of(context).colorScheme;
    if (entries.isEmpty) {
      return _Card(
        child: Row(
          children: [
            Icon(Icons.terminal, size: 18, color: scheme.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Results show here when this app runs a command.',
                style: CbType.mono(12, scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );
    }
    return OutputView(
      appId: appId,
      appName: appName,
      entry: entries.first,
      earlier: entries.skip(1).toList(),
    );
  }
}

/// Shows run [entryId] of app [appId] in a sheet, live (for an app whose page
/// has no Output block).
Future<void> showOutputSheet(BuildContext context, String appId, String appName, int entryId) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final entry = ref
              .watch(commandOutputsProvider.select((s) => s[appId] ?? const []))
              .where((e) => e.id == entryId)
              .firstOrNull;
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: entry == null
                  ? const SizedBox(height: 80)
                  : OutputView(appId: appId, appName: appName, entry: entry),
            ),
          );
        },
      ),
    );

class _Card extends StatelessWidget {
  final Widget child;
  final Color? border;
  const _Card({required this.child, this.border});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: CbColors.card(scheme),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border ?? scheme.outlineVariant),
      ),
      child: child,
    );
  }
}

/// One run: status, how it ran, the report, the raw output, Send to chat.
class OutputView extends ConsumerStatefulWidget {
  final String appId;
  final String appName;
  final OutputEntry entry;
  final List<OutputEntry> earlier;

  const OutputView({
    super.key,
    required this.appId,
    required this.appName,
    required this.entry,
    this.earlier = const [],
  });

  @override
  ConsumerState<OutputView> createState() => _OutputViewState();
}

class _OutputViewState extends ConsumerState<OutputView> {
  /// Null: the default (shown when there's no report).
  bool? _raw;

  @override
  void didUpdateWidget(OutputView old) {
    super.didUpdateWidget(old);
    if (old.entry.id != widget.entry.id) _raw = null;
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final scheme = Theme.of(context).colorScheme;
    final showRaw = _raw ?? e.report == null;
    final canChat = widget.appId.startsWith(aiExtensionPrefix) && e.status != RunStatus.running;
    final (statusText, statusColor) = switch (e.status) {
      RunStatus.running => ('RUNNING', scheme.primary),
      RunStatus.ok => ('OK', scheme.secondary),
      RunStatus.stopped => (e.timedOut ? 'TIMED OUT' : 'STOPPED', scheme.tertiary),
      RunStatus.failed => (
        e.error != null ? 'COULDN\'T RUN' : (e.exit == null ? 'FAILED' : 'FAILED · EXIT ${e.exit}'),
        scheme.error,
      ),
    };
    final reportStatus = e.report?.status;
    final border = e.failed || reportStatus == 'error'
        ? scheme.error
        : reportStatus == 'warn'
        ? scheme.tertiary
        : null;

    return _Card(
      border: border,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(e.title, style: CbType.heading(context, 12, scheme.onSurface)),
                ),
              ),
              const SizedBox(width: 8),
              if (e.status == RunStatus.running) ...[
                SizedBox.square(
                  dimension: 12,
                  child: CircularProgressIndicator(strokeWidth: 2, color: statusColor),
                ),
                const SizedBox(width: 6),
              ],
              Text(statusText, style: CbType.mono(11, statusColor, weight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            [
              if (e.mode == RunMode.agent) 'ran by the agent',
              if (e.mode == RunMode.typed) 'typed into the terminal (less reliable)',
              if (e.status != RunStatus.running && e.secs > 0) '${e.secs.toStringAsFixed(1)} s',
              _time(e.started),
            ].join(' · '),
            style: CbType.mono(11, scheme.onSurfaceVariant),
          ),
          if (e.command.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '\$ ${e.command}',
              style: CbType.mono(11, scheme.onSurfaceVariant),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (e.error case final err?) ...[
            const SizedBox(height: 8),
            Text(err, style: CbType.mono(12, scheme.error)),
          ],
          if (e.report case final r?) ...[const SizedBox(height: 10), _ReportView(report: r)],
          if (e.output.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                TextButton.icon(
                  style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
                  onPressed: () => setState(() => _raw = !showRaw),
                  icon: Icon(showRaw ? Icons.expand_less : Icons.expand_more, size: 18),
                  label: const Text('RAW OUTPUT'),
                ),
                const Spacer(),
                if (showRaw)
                  IconButton(
                    tooltip: 'Copy the output',
                    icon: const Icon(Icons.copy, size: 18),
                    onPressed: () => Clipboard.setData(ClipboardData(text: e.output)),
                  ),
              ],
            ),
            if (showRaw)
              _Raw(text: e.output, truncated: e.truncated, live: e.status == RunStatus.running),
          ],
          if (canChat || widget.earlier.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                if (widget.earlier.isNotEmpty)
                  TextButton(
                    style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
                    onPressed: _showEarlier,
                    child: Text('EARLIER (${widget.earlier.length})'),
                  ),
                if (canChat)
                  e.failed
                      ? FilledButton.icon(
                          style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
                          onPressed: _sendToChat,
                          icon: const Icon(Icons.chat_bubble_outline, size: 18),
                          label: const Text('SEND TO CHAT'),
                        )
                      : OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(minimumSize: const Size(44, 44)),
                          onPressed: _sendToChat,
                          icon: const Icon(Icons.chat_bubble_outline, size: 18),
                          label: const Text('SEND TO CHAT'),
                        ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  void _sendToChat() => unawaited(
    openSourceChat(context, ref, widget.appId, widget.appName, details: widget.entry.toChatText()),
  );

  void _showEarlier() => unawaited(
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: SectionLabel('Earlier runs'),
            ),
            for (final e in widget.earlier)
              ListTile(
                title: Text(e.title),
                subtitle: Text('${_status(e)} · ${_time(e.started)}'),
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(showOutputSheet(context, widget.appId, widget.appName, e.id));
                },
              ),
          ],
        ),
      ),
    ),
  );

  static String _status(OutputEntry e) => switch (e.status) {
    RunStatus.running => 'running',
    RunStatus.ok => 'ok',
    RunStatus.stopped => e.timedOut ? 'timed out' : 'stopped',
    RunStatus.failed => e.exit == null ? 'failed' : 'failed, exit ${e.exit}',
  };

  static String _time(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

class _Raw extends StatelessWidget {
  final String text;
  final bool truncated;
  final bool live;

  const _Raw({required this.text, required this.truncated, required this.live});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Very long output: show the end; Copy gets all the app kept.
    const shown = 20000;
    final cut = text.length > shown;
    final body = cut ? text.substring(text.length - shown) : text;
    return Container(
      constraints: const BoxConstraints(maxHeight: 280),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: SingleChildScrollView(
        // Follows the end while it's still running.
        reverse: live,
        padding: const EdgeInsets.all(8),
        child: SelectableText(
          '${cut || truncated ? '[… earlier output not shown …]\n' : ''}${_plain(body)}',
          style: CbType.mono(11, scheme.onSurface).copyWith(height: 1.35),
        ),
      ),
    );
  }

  /// Without terminal colour codes.
  static String _plain(String s) => s.replaceAll(RegExp(r'\x1B\[[0-9;?]*[A-Za-z]'), '');
}

class _ReportView extends StatelessWidget {
  final RunReport report;
  const _ReportView({required this.report});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mono = CbType.mono(12, scheme.onSurface).copyWith(height: 1.4);
    final dim = CbType.mono(12, scheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (report.title.isNotEmpty && report.summary.isNotEmpty)
          Text(report.title, style: CbType.mono(13, scheme.onSurface, weight: FontWeight.w700)),
        if (report.summary.isNotEmpty) Text(report.summary, style: mono),
        for (final s in report.sections) ...[
          const SizedBox(height: 10),
          if (s.title.isNotEmpty) ...[
            Text(s.title.toUpperCase(), style: CbType.heading(context, 11, scheme.primary)),
            const SizedBox(height: 4),
          ],
          for (final (k, v) in s.kv)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 2, child: Text(k, style: dim)),
                  const SizedBox(width: 8),
                  Expanded(flex: 3, child: Text(v, style: mono)),
                ],
              ),
            ),
          for (final l in s.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('• ', style: dim),
                  Expanded(child: Text(l, style: mono)),
                ],
              ),
            ),
          if (s.rows.isNotEmpty) _TableView(columns: s.columns, rows: s.rows),
        ],
      ],
    );
  }
}

class _TableView extends StatelessWidget {
  final List<String> columns;
  final List<List<String>> rows;
  const _TableView({required this.columns, required this.rows});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final width = [columns.length, for (final r in rows) r.length].reduce((a, b) => a > b ? a : b);
    Widget cell(String t, {bool head = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Text(
        t,
        style: head
            ? CbType.mono(11, scheme.onSurfaceVariant, weight: FontWeight.w700)
            : CbType.mono(12, scheme.onSurface),
      ),
    );
    List<String> pad(List<String> r) => [...r, for (var i = r.length; i < width; i++) ''];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        border: TableBorder(horizontalInside: BorderSide(color: scheme.outlineVariant)),
        children: [
          if (columns.isNotEmpty)
            TableRow(children: [for (final c in pad(columns)) cell(c, head: true)]),
          for (final r in rows) TableRow(children: [for (final c in pad(r)) cell(c)]),
        ],
      ),
    );
  }
}
