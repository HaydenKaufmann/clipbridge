import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'command_runner.dart';

/// A tidy summary of a run, made by the app's script with `cb.report`
/// (docs/app-commands.md). Built defensively: anything malformed is left out.
class RunReport {
  static const maxSections = 20;
  static const maxLines = 200;
  static const maxRows = 200;
  static const maxColumns = 8;
  static const maxText = 500;

  final String title;

  /// ok, warn, error or info.
  final String status;
  final String summary;
  final List<ReportSection> sections;

  const RunReport({
    this.title = '',
    this.status = 'info',
    this.summary = '',
    this.sections = const [],
  });

  /// Whether [v] looks like a report a script returned.
  static bool looksLike(Object? v) =>
      v is Map &&
      (v['sections'] is List || v['summary'] is String) &&
      (v['title'] is String || v['status'] is String);

  factory RunReport.fromJson(Map<Object?, Object?> j) => RunReport(
    title: _s(j['title'], 80),
    status: switch (j['status']) {
      final String s when const {'ok', 'warn', 'error', 'info'}.contains(s) => s,
      _ => 'info',
    },
    summary: _s(j['summary'], 1000),
    sections: [
      for (final s in (j['sections'] is List ? j['sections']! as List : const <Object?>[]).take(
        maxSections,
      ))
        if (s is Map) ReportSection.fromJson(s),
    ],
  );

  Map<String, Object?> toJson() => {
    'title': title,
    'status': status,
    'summary': summary,
    'sections': [for (final s in sections) s.toJson()],
  };

  /// Plain text, for sending to a chat.
  String toText() => [
    if (title.isNotEmpty) '$title (${status.toUpperCase()})',
    if (summary.isNotEmpty) summary,
    for (final s in sections) s.toText(),
  ].join('\n\n');
}

class ReportSection {
  final String title;
  final List<String> lines;
  final List<(String, String)> kv;
  final List<String> columns;
  final List<List<String>> rows;

  const ReportSection({
    this.title = '',
    this.lines = const [],
    this.kv = const [],
    this.columns = const [],
    this.rows = const [],
  });

  factory ReportSection.fromJson(Map<Object?, Object?> j) {
    final table = j['table'] is Map
        ? j['table']! as Map<Object?, Object?>
        : const <Object?, Object?>{};
    final columns = [
      for (final c
          in (table['columns'] is List ? table['columns']! as List : const <Object?>[]).take(
            RunReport.maxColumns,
          ))
        _s(c, 40),
    ];
    return ReportSection(
      title: _s(j['title'], 80),
      lines: [
        for (final l in (j['lines'] is List ? j['lines']! as List : const <Object?>[]).take(
          RunReport.maxLines,
        ))
          _s(l, RunReport.maxText),
      ],
      kv: [
        if (j['kv'] case final Map<Object?, Object?> m)
          for (final e in m.entries.take(RunReport.maxLines))
            (_s(e.key, 60), _s(e.value, RunReport.maxText)),
      ],
      columns: columns,
      rows: [
        for (final r in (table['rows'] is List ? table['rows']! as List : const <Object?>[]).take(
          RunReport.maxRows,
        ))
          if (r is List)
            [
              for (final c in r.take(columns.isEmpty ? RunReport.maxColumns : columns.length))
                _s(c, 200),
            ],
      ],
    );
  }

  Map<String, Object?> toJson() => {
    'title': title,
    if (lines.isNotEmpty) 'lines': lines,
    if (kv.isNotEmpty) 'kv': {for (final (k, v) in kv) k: v},
    if (columns.isNotEmpty || rows.isNotEmpty) 'table': {'columns': columns, 'rows': rows},
  };

  String toText() => [
    if (title.isNotEmpty) title,
    ...lines.map((l) => '- $l'),
    for (final (k, v) in kv) '$k: $v',
    if (columns.isNotEmpty) columns.join(' | '),
    for (final r in rows) r.join(' | '),
  ].join('\n');
}

String _s(Object? v, int max) {
  final s = v == null ? '' : (v is String ? v : '$v');
  return s.length > max ? '${s.substring(0, max - 1)}…' : s;
}

enum RunStatus { running, ok, failed, stopped }

/// One command an app ran (or a report it showed), for its Output block.
class OutputEntry {
  final int id;
  final String title;

  /// The exact command text; empty for a report on its own.
  final String command;
  final RunMode? mode;
  final DateTime started;
  final RunStatus status;
  final int? exit;
  final double secs;
  final String output;
  final bool truncated;
  final bool timedOut;
  final RunReport? report;

  /// Why it couldn't run at all.
  final String? error;

  const OutputEntry({
    required this.id,
    required this.title,
    this.command = '',
    this.mode,
    required this.started,
    this.status = RunStatus.running,
    this.exit,
    this.secs = 0,
    this.output = '',
    this.truncated = false,
    this.timedOut = false,
    this.report,
    this.error,
  });

  bool get failed => status == RunStatus.failed || error != null || report?.status == 'error';

  OutputEntry copyWith({
    RunMode? mode,
    RunStatus? status,
    int? Function()? exit,
    double? secs,
    String? output,
    bool? truncated,
    bool? timedOut,
    RunReport? report,
    String? error,
  }) => OutputEntry(
    id: id,
    title: title,
    command: command,
    mode: mode ?? this.mode,
    started: started,
    status: status ?? this.status,
    exit: exit != null ? exit() : this.exit,
    secs: secs ?? this.secs,
    output: output ?? this.output,
    truncated: truncated ?? this.truncated,
    timedOut: timedOut ?? this.timedOut,
    report: report ?? this.report,
    error: error ?? this.error,
  );

  /// What goes to the chat: the command, how it ended, the report and the
  /// output's last 4 KB.
  String toChatText({int tail = 4096}) {
    final out = output.length > tail ? '…${output.substring(output.length - tail)}' : output;
    final how = switch (status) {
      RunStatus.running => 'is still running',
      RunStatus.ok => 'succeeded',
      RunStatus.stopped => timedOut ? 'timed out' : 'was stopped',
      RunStatus.failed => 'failed${exit == null ? '' : ' (exit code $exit)'}',
    };
    return [
      if (command.isNotEmpty)
        'Running "$title" ${error != null ? 'couldn\'t start: $error' : how}'
            '${mode == null ? '' : ' (${mode!.name})'}.\nCommand: $command',
      if (report case final r?) 'Report:\n${r.toText()}',
      if (out.trim().isNotEmpty)
        'Output${out.length < output.length ? ' (last ${tail ~/ 1024} KB)' : ''}:\n```\n${out.trimRight()}\n```',
    ].join('\n\n');
  }
}

/// Each app's last few runs, newest first. Kept while the app is running.
class CommandOutputs extends Notifier<Map<String, List<OutputEntry>>> {
  static const keepRuns = 5;
  var _next = 0;

  @override
  Map<String, List<OutputEntry>> build() => const {};

  List<OutputEntry> of(String appId) => state[appId] ?? const [];

  /// Starts an entry for app [appId]; returns its id.
  int start(String appId, {required String title, String command = '', RunMode? mode}) {
    final e = OutputEntry(
      id: ++_next,
      title: title,
      command: command,
      mode: mode,
      started: DateTime.now(),
    );
    state = {
      ...state,
      appId: [e, ...of(appId)].take(keepRuns).toList(),
    };
    return e.id;
  }

  void update(String appId, int id, OutputEntry Function(OutputEntry) change) {
    state = {
      ...state,
      appId: [for (final e in of(appId)) e.id == id ? change(e) : e],
    };
  }

  void append(String appId, int id, String piece) => update(appId, id, (e) {
    final out = e.output + piece;
    final over = out.length > CommandRunner.keep;
    return e.copyWith(
      output: over ? out.substring(out.length - CommandRunner.keep) : out,
      truncated: e.truncated || over,
    );
  });

  void finish(String appId, int id, CommandResult r) => update(
    appId,
    id,
    (e) => e.copyWith(
      mode: r.mode,
      status: r.ok
          ? RunStatus.ok
          : (r.stopped || r.timedOut ? RunStatus.stopped : RunStatus.failed),
      exit: () => r.exit,
      secs: r.secs,
      output: r.output,
      truncated: r.truncated,
      timedOut: r.timedOut,
    ),
  );

  void fail(String appId, int id, String error) =>
      update(appId, id, (e) => e.copyWith(status: RunStatus.failed, error: error));

  /// Puts [report] on [entryId] if given (the run it describes), else on a
  /// new entry of its own.
  int report(String appId, RunReport report, {int? entryId}) {
    if (entryId != null && of(appId).any((e) => e.id == entryId)) {
      update(appId, entryId, (e) => e.copyWith(report: report));
      return entryId;
    }
    final id = start(appId, title: report.title.isEmpty ? 'Report' : report.title);
    update(
      appId,
      id,
      (e) => e.copyWith(
        report: report,
        status: report.status == 'error' ? RunStatus.failed : RunStatus.ok,
      ),
    );
    return id;
  }
}

final commandOutputsProvider = NotifierProvider<CommandOutputs, Map<String, List<OutputEntry>>>(
  CommandOutputs.new,
);
