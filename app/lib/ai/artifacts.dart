import 'dart:convert';

import '../home/home_model.dart' show TileSize;
import '../scripts/script_engine.dart';
import '../store/extension_manifest.dart';
import '../workspace/button_action.dart';
import '../workspace/layout_check.dart';
import '../workspace/model.dart';
import '../workspace/module_registry.dart';
import '../workspace/modules/action_button.dart' show maxButtonLabel;
import 'chat_models.dart';
import 'chat_repository.dart';

/// What checking an extension artifact found. [manifest] is set when it can
/// be installed; [content] is the JSON to store (its id may have been fixed).
class ExtensionCheck {
  final ExtensionManifest? manifest;
  final String content;
  final List<String> problems;
  final List<String> notes;

  const ExtensionCheck({
    this.manifest,
    required this.content,
    this.problems = const [],
    this.notes = const [],
  });

  bool get ok => manifest != null && problems.isEmpty;
}

/// Ids of AI-made extensions start with this, so they never clash with (or
/// get mistaken for) a Store extension.
const aiExtensionPrefix = 'ai.';

/// The author every AI-made extension gets.
const aiAuthor = 'Made with AI';

/// Whether [m] was made in Chat (on any phone) rather than by a person.
bool madeInChat(ExtensionManifest m) => m.author == aiAuthor;

const maxExtensionBytes = 200 * 1024;
const maxSnippetBytes = 100 * 1024;

/// Commands with clashing ids or no text, and `cb.run` calls naming a
/// command the manifest doesn't list.
List<String> _commandProblems(ExtensionManifest m) {
  final problems = <String>[];
  final ids = <String>{};
  for (final c in m.commands) {
    if (!RegExp(r'^[a-z][a-z0-9_-]{0,31}$').hasMatch(c.id)) {
      problems.add('command "${c.id}": ids are lower case letters, digits, - and _.');
    }
    if (!ids.add(c.id)) problems.add('command "${c.id}": duplicate id');
    if (c.run.trim().isEmpty) problems.add('command "${c.id}": "run" is empty');
  }
  final script = m.script ?? '';
  for (final call in RegExp(r"""\bcb\s*\.\s*run\s*\(\s*['"`]([^'"`]+)['"`]""").allMatches(script)) {
    final id = call.group(1)!;
    if (!ids.contains(id)) {
      problems.add('The script runs command "$id", which "commands" doesn\'t list.');
    }
  }
  final usesCommands = RegExp(r'\bcb\s*\.\s*(run|shell|report)\b').hasMatch(script);
  if (usesCommands && !m.page.blocks.any((b) => b.module == 'output')) {
    problems.add(
      'The script runs commands or reports, but the page has no "output" block to '
      'show the results in.',
    );
  }
  return problems;
}

/// Button labels too long for their button: they'd shrink and still be cut off.
List<String> _labelProblems(ExtensionManifest m) {
  final grid = [
    for (final s in m.page.sections)
      if (s is GridSection) ...s.blocks,
    for (final w in m.widgets) ...w.blocks,
  ];
  return [
    for (final b in grid)
      if (b.module == 'action_button')
        if (b.settings.string('label', '') case final label
            when label.length > maxButtonLabel(b.span, b.rows))
          '${b.id}: the label "$label" is ${label.length} characters, but a button '
              '${b.span} column${b.span == 1 ? '' : 's'} wide and ${b.rows} row${b.rows == 1 ? '' : 's'} '
              'tall shows ${maxButtonLabel(b.span, b.rows)}. Shorten it, or make the button '
              'bigger; put the detail in its "info" or a "note" block.',
  ];
}

/// Checks an extension the AI wrote, the way the Store's CI checks one:
/// it parses, its blocks exist and fit where they are, ids are unique, its
/// script parses and has every function its buttons call.
///
/// With [fromAi] false (an extension imported from a file) its id and
/// author are kept and the AI's house rules (a 4x1 widget) don't apply.
Future<ExtensionCheck> checkExtension(String json, {bool fromAi = true}) async {
  if (utf8.encode(json).length > maxExtensionBytes) {
    return ExtensionCheck(content: json, problems: ['It\'s over 200 KB.']);
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException catch (e) {
    return ExtensionCheck(content: json, problems: ['It isn\'t valid JSON: ${e.message}']);
  }
  if (decoded is! Map) {
    return ExtensionCheck(content: json, problems: ['It must be a JSON object (a manifest).']);
  }
  final map = decoded.cast<String, Object?>();
  final notes = <String>[];
  final id = '${map['id'] ?? ''}'.toLowerCase();
  if (fromAi && !id.startsWith(aiExtensionPrefix)) {
    final slug = id.replaceAll(RegExp(r'[^a-z0-9._-]+'), '-').replaceAll(RegExp(r'^[-._]+'), '');
    final fixed = '$aiExtensionPrefix${slug.isEmpty ? 'extension' : slug}';
    map['id'] = fixed.length > 64 ? fixed.substring(0, 64) : fixed;
    notes.add('The id became "${map['id']}": AI-made extension ids start with "ai.".');
  }
  if (fromAi) map['author'] = aiAuthor;
  final content = const JsonEncoder.withIndent('  ').convert(map);
  final ExtensionManifest m;
  try {
    m = ExtensionManifest.fromJson(map);
  } on FormatException catch (e) {
    return ExtensionCheck(content: content, problems: [e.message], notes: notes);
  } on Object catch (e) {
    return ExtensionCheck(content: content, problems: ['$e'], notes: notes);
  }

  final problems = <String>[
    for (final p in checkLayout(Layout(name: 'check', pages: [m.page]), builtInModules)) '$p',
  ];
  problems.addAll(_labelProblems(m));
  problems.addAll(_commandProblems(m));
  final ids = {for (final b in m.page.blocks) b.id};
  for (final w in m.widgets) {
    if (w.sizes.isEmpty) problems.add('widget ${w.id}: needs at least one size');
    if (w.blocks.isEmpty) problems.add('widget ${w.id}: has no blocks');
    for (final b in w.blocks) {
      if (builtInModules[b.module] == null) {
        problems.add('widget ${w.id}/${b.id}: unknown module "${b.module}"');
      }
      if (!ids.add(b.id)) problems.add('widget ${w.id}/${b.id}: duplicate id');
    }
    // A 4x1 widget is one row: its blocks must fit side by side in it.
    if (w.sizes.contains(TileSize.wide4)) {
      final span = w.blocks.fold(0, (sum, b) => sum + b.span);
      if (span > GridSection.columns || w.blocks.any((b) => b.rows > 1)) {
        problems.add(
          'widget ${w.id}: a 4x1 widget is one row, so its blocks\' spans must add up to '
          '4 or less, each one row tall.',
        );
      }
    }
  }
  // Every AI-made app can sit on the home screen as a single row.
  if (fromAi && !m.widgets.any((w) => w.sizes.contains(TileSize.wide4))) {
    problems.add(
      'Add a 4x1 widget ("sizes": ["4x1"]) with the app\'s one to four most-used buttons, '
      'so it fits on the home screen as one row.',
    );
  }

  final calls = {
    for (final b in [...m.page.blocks, for (final w in m.widgets) ...w.blocks])
      if (b.settings.map('action') case final a?)
        if (ButtonAction.fromJson(a) case RunScript(:final call)) call,
  };
  final script = m.script;
  if (script == null && calls.isNotEmpty) {
    problems.add('Buttons call ${calls.join(', ')}, but there is no "script".');
  } else if (script != null) {
    problems.addAll(await checkScript(script, calls));
  }
  return ExtensionCheck(manifest: m, content: content, problems: problems, notes: notes);
}

/// Loads [source] in the sandbox (with every `cb` call refused) and checks
/// that it parses and defines each of [calls] as a function.
Future<List<String>> checkScript(String source, Set<String> calls) async {
  final name = RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]{0,39}$');
  final bad = calls.where((c) => !name.hasMatch(c)).toList();
  final good = calls.where(name.hasMatch).toList();
  final probe = good.map((c) => 'typeof $c === "function" ? null : ${jsonEncode(c)}').join(', ');
  try {
    final missing = await ScriptRun.start(
      source: '$source\n;function __cbCheck() { return [$probe].filter(Boolean); }',
      function: '__cbCheck',
      host: const _RefuseAll(),
      busyLimit: const Duration(seconds: 3),
    ).result;
    return [
      for (final c in bad) 'A button calls "$c", which isn\'t a function name.',
      for (final c in (missing as List?) ?? const [])
        'A button calls $c(), which the script doesn\'t define.',
    ];
  } on ScriptFailure catch (f) {
    return ['Script: ${f.message}'];
  }
}

class _RefuseAll implements ScriptHost {
  const _RefuseAll();

  @override
  Future<Object?> call(String op, List<Object?> args) async =>
      throw const ScriptDenied('Scripts can\'t call cb while loading.');
}

/// What running a tool came to.
class ToolOutcome {
  final String content;
  final bool isError;

  /// The artifact it made or changed, for the chat to show as a card.
  final int? artifactId;

  const ToolOutcome(this.content, {this.isError = false, this.artifactId});

  ToolResultPart resultFor(ToolCallPart call) =>
      ToolResultPart(callId: call.id, content: content, isError: isError);
}

/// The tools that make and read artifacts. None of them touch the computer,
/// so none need approval: an artifact does nothing until the user opens,
/// installs or saves it.
class ArtifactTools {
  final ChatRepository repo;

  /// Installed extensions by id, for read_extension.
  final Future<Map<String, ExtensionManifest>> Function() installed;

  ArtifactTools(this.repo, {required this.installed});

  static const create = 'create_artifact';
  static const update = 'update_artifact';
  static const list = 'list_artifacts';
  static const read = 'read_artifact';
  static const readExtension = 'read_extension';

  static final defs = <ToolDef>[
    const ToolDef(
      name: create,
      description:
          'Make something the user can open in ClipBridge. kind "extension": content is an '
          'extension manifest as JSON (see the schema in your instructions); the user can install '
          'it on their home screen. kind "snippet": content is text or code they can save to their '
          'Library and type on the computer. The result says whether the extension passed the '
          'checks; fix any problems with update_artifact.',
      schema: {
        'type': 'object',
        'properties': {
          'kind': {
            'type': 'string',
            'enum': ['extension', 'snippet'],
          },
          'title': {'type': 'string', 'description': 'A short name, shown on the card.'},
          'content': {'type': 'string', 'description': 'The manifest JSON, or the snippet text.'},
        },
        'required': ['kind', 'title', 'content'],
        'additionalProperties': false,
      },
    ),
    const ToolDef(
      name: update,
      description:
          'Replace an artifact\'s whole content (the previous version is kept for undo). Send the '
          'complete new content, not a diff.',
      schema: {
        'type': 'object',
        'properties': {
          'id': {'type': 'integer'},
          'title': {'type': 'string'},
          'content': {'type': 'string'},
        },
        'required': ['id', 'content'],
        'additionalProperties': false,
      },
    ),
    const ToolDef(
      name: list,
      description:
          'List the artifacts made in this chat and the extensions the user has installed.',
      schema: {'type': 'object', 'properties': {}, 'additionalProperties': false},
    ),
    const ToolDef(
      name: read,
      description: 'Read an artifact\'s current content.',
      schema: {
        'type': 'object',
        'properties': {
          'id': {'type': 'integer'},
        },
        'required': ['id'],
        'additionalProperties': false,
      },
    ),
    const ToolDef(
      name: readExtension,
      description:
          'Read an installed extension\'s manifest, e.g. to make a changed copy of it as a new '
          'extension artifact.',
      schema: {
        'type': 'object',
        'properties': {
          'extension_id': {'type': 'string'},
        },
        'required': ['extension_id'],
        'additionalProperties': false,
      },
    ),
  ];

  static bool handles(String tool) => defs.any((d) => d.name == tool);

  Future<ToolOutcome> run(ToolCallPart call, {required int chatId}) async {
    final input = call.input;
    if (input.containsKey('_invalid_json')) {
      return const ToolOutcome(
        'Your tool input wasn\'t valid JSON (it may have been cut off). Send it again.',
        isError: true,
      );
    }
    String? str(String k) => input[k] is String ? input[k]! as String : null;
    int? integer(String k) => (input[k] as num?)?.toInt();
    switch (call.name) {
      case create:
        final kind = ArtifactKind.values.asNameMap()[str('kind')];
        final title = str('title')?.trim() ?? '';
        final content = str('content');
        if (kind == null || content == null) {
          return const ToolOutcome(
            'Needs kind (extension or snippet), title and content.',
            isError: true,
          );
        }
        return _save(chatId, kind, title.isEmpty ? kind.label : _short(title), content);
      case update:
        final id = integer('id');
        final content = str('content');
        final a = id == null ? null : await repo.artifact(id);
        if (a == null || content == null) {
          return ToolOutcome('There\'s no artifact $id.', isError: true);
        }
        return _save(chatId, a.kind, _short(str('title')?.trim() ?? a.title), content, existing: a);
      case list:
        final mine = await repo.artifacts(chatId: chatId);
        final ext = await installed();
        return ToolOutcome(
          jsonEncode({
            'artifacts': [
              for (final a in mine)
                {'id': a.id, 'kind': a.kind.name, 'title': a.title, 'version': a.version},
            ],
            'installed_extensions': [
              for (final m in ext.values) {'id': m.id, 'name': m.name, 'summary': m.summary},
            ],
          }),
        );
      case read:
        final id = integer('id');
        final a = id == null ? null : await repo.artifact(id);
        if (a == null) return ToolOutcome('There\'s no artifact $id.', isError: true);
        return ToolOutcome(a.content);
      case readExtension:
        final m = (await installed())[str('extension_id')];
        if (m == null) {
          return ToolOutcome('No installed extension "${str('extension_id')}".', isError: true);
        }
        return ToolOutcome(jsonEncode(m.toJson()));
      default:
        return ToolOutcome('There\'s no tool called ${call.name}.', isError: true);
    }
  }

  Future<ToolOutcome> _save(
    int chatId,
    ArtifactKind kind,
    String title,
    String content, {
    Artifact? existing,
  }) async {
    var stored = content;
    final report = StringBuffer();
    var problems = false;
    switch (kind) {
      case ArtifactKind.snippet:
        if (utf8.encode(content).length > maxSnippetBytes) {
          return const ToolOutcome('A snippet can be 100 KB at most.', isError: true);
        }
      case ArtifactKind.extension:
        final check = await checkExtension(content);
        stored = check.content;
        for (final n in check.notes) {
          report.writeln('Note: $n');
        }
        if (check.ok) {
          report.writeln(
            'It passed the checks; the user can install it. Permissions it will ask for: '
            '${check.manifest!.permissions.map((p) => p.name).join(', ')}.',
          );
        } else {
          problems = true;
          report.writeln('It has problems, so it can\'t be installed yet. Fix them with $update:');
          for (final p in check.problems) {
            report.writeln('- $p');
          }
        }
    }
    final a = existing == null
        ? await repo.createArtifact(chatId: chatId, kind: kind, title: title, content: stored)
        : await repo.updateArtifact(existing, title: title, content: stored);
    final verb = existing == null ? 'Made' : 'Updated';
    return ToolOutcome(
      '$verb ${kind.name} ${a.id} "${a.title}" (version ${a.version}).\n$report'.trim(),
      isError: problems,
      artifactId: a.id,
    );
  }

  static String _short(String s) => s.length > 60 ? '${s.substring(0, 59)}…' : s;
}
