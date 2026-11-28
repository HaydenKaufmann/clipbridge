import '../home/home_model.dart';
import '../workspace/button_action.dart';
import '../workspace/model.dart';

/// What an extension may do on the computer it's connected to. Shown before
/// install; see [ExtensionManifest.permissions].
enum ExtensionPermission {
  typeText('Types text', 'Can type or paste text on your computer.'),
  pressKeys('Presses keys and shortcuts', 'Can press any key combination, like ⌘Q to quit an app.'),
  mouse('Moves the mouse', 'Can move the pointer, click and scroll.'),
  runDucky('Runs DuckyScript', 'Can import and play DuckyScript payloads.'),
  readClipboard(
    'Reads your computer\'s clipboard',
    'Can copy what\'s on your computer\'s clipboard onto this phone.',
  ),
  runScript('Runs its own script', 'Comes with JavaScript that decides what to send.'),
  runCommands(
    'Runs commands on your computer',
    'Can run the commands listed below in your computer\'s shell and read what they print. '
        'Anything else it asks you first, every time.',
  );

  final String title;
  final String detail;
  const ExtensionPermission(this.title, this.detail);
}

enum ExtensionCategory {
  productivity('Productivity'),
  media('Media'),
  developer('Developer'),
  presentation('Presentation'),
  utilities('Utilities');

  final String label;
  const ExtensionCategory(this.label);
}

/// A command an extension can run on the computer (docs/app-commands.md).
/// [run] is the exact text, with `{name}` placeholders filled (quoted for the
/// computer's shell) from what the script passes.
class CommandSpec {
  final String id;
  final String title;
  final String run;

  /// Where it starts (`~/code/web`); the agent's first allowed folder if empty.
  final String cwd;

  /// Seconds before it's stopped.
  final int timeout;

  const CommandSpec({
    required this.id,
    required this.title,
    required this.run,
    this.cwd = '',
    this.timeout = 300,
  });

  static final placeholder = RegExp(r'\{([A-Za-z_][A-Za-z0-9_]{0,31})\}');

  /// The placeholder names in [run], in order.
  List<String> get placeholders => [for (final m in placeholder.allMatches(run)) m.group(1)!];

  factory CommandSpec.fromJson(Map<String, Object?> j) => CommandSpec(
    id: _str(j, 'id', ''),
    title: _str(j, 'title', _str(j, 'id', 'Command')),
    run: _str(j, 'run', ''),
    cwd: _str(j, 'cwd', ''),
    timeout: switch (j['timeout']) {
      final num n => n.round().clamp(1, 3600),
      _ => 300,
    },
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'run': run,
    if (cwd.isNotEmpty) 'cwd': cwd,
    if (timeout != 300) 'timeout': timeout,
  };
}

/// A widget an extension puts on the home screen: [blocks] (the same blocks
/// a page uses) drawn inside the tile.
class ExtensionWidget {
  final String id;
  final String name;
  final String description;
  final List<TileSize> sizes;
  final List<BlockSpec> blocks;

  const ExtensionWidget({
    required this.id,
    required this.name,
    this.description = '',
    required this.sizes,
    required this.blocks,
  });

  factory ExtensionWidget.fromJson(Map<String, Object?> j) => ExtensionWidget(
    id: _str(j, 'id', 'widget'),
    name: _str(j, 'name', 'Widget'),
    description: _str(j, 'description', ''),
    sizes: [
      for (final s in _list(j['sizes']))
        if (TileSize.parse(s) case final size? when size != TileSize.icon) size,
    ],
    blocks: [
      for (final b in _list(j['blocks']))
        if (b is Map) BlockSpec.fromJson(b.cast()),
    ],
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    if (description.isNotEmpty) 'description': description,
    'sizes': [for (final s in sizes) s.label],
    'blocks': [for (final b in blocks) b.toJson()],
  };
}

class ChangelogEntry {
  final String version;
  final String notes;

  const ChangelogEntry(this.version, this.notes);
}

/// An extension, as published in the store's catalogue and kept once
/// installed. Declarative: an app [page] and home [widgets] built from the
/// app's blocks, plus an optional sandboxed [script] (`lib/scripts/`). The format is
/// small and plain JSON on purpose, so people (and, later, an assistant in
/// the app) can write one by hand. See `docs/extensions.md`.
class ExtensionManifest {
  final String id;
  final String name;
  final String version;
  final String author;
  final String summary;
  final String description;
  final ExtensionCategory category;

  /// A pixel icon name (`PixelIcons`) or a page icon name (`BlockIcons`).
  final String icon;
  final ThemeRole accent;
  final Set<ExtensionPermission> declaredPermissions;
  final List<ChangelogEntry> changelog;

  /// The page the app opens to. Its id is always the extension's [id].
  final PageSpec page;
  final List<ExtensionWidget> widgets;

  /// JavaScript run in a sandbox when a `script` button is tapped.
  final String? script;

  /// Commands it can run on the computer, approved at install.
  final List<CommandSpec> commands;

  const ExtensionManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.author,
    required this.summary,
    this.description = '',
    this.category = ExtensionCategory.utilities,
    this.icon = 'star',
    this.accent = ThemeRole.primary,
    this.declaredPermissions = const {},
    this.changelog = const [],
    required this.page,
    this.widgets = const [],
    this.script,
    this.commands = const [],
  });

  CommandSpec? command(String id) => commands.where((c) => c.id == id).firstOrNull;

  factory ExtensionManifest.fromJson(Map<String, Object?> j) {
    final id = _str(j, 'id', '');
    if (!RegExp(r'^[a-z0-9][a-z0-9._-]{1,63}$').hasMatch(id)) {
      throw FormatException('"$id" isn\'t a valid extension id');
    }
    final page = switch (j['page']) {
      final Map<Object?, Object?> p => PageSpec.fromJson({...p.cast<String, Object?>(), 'id': id}),
      _ => throw const FormatException('An extension needs a page'),
    };
    return ExtensionManifest(
      id: id,
      name: _str(j, 'name', id),
      version: _str(j, 'version', '1.0.0'),
      author: _str(j, 'author', 'Unknown'),
      summary: _str(j, 'summary', ''),
      description: _str(j, 'description', ''),
      category: ExtensionCategory.values.asNameMap()[j['category']] ?? ExtensionCategory.utilities,
      icon: _str(j, 'icon', 'star'),
      accent: ThemeRole.values.asNameMap()[j['accent']] ?? ThemeRole.primary,
      declaredPermissions: {
        for (final p in _list(j['permissions'])) ?ExtensionPermission.values.asNameMap()[p],
      },
      changelog: [
        for (final c in _list(j['changelog']))
          if (c is Map) ChangelogEntry('${c['version'] ?? ''}', '${c['notes'] ?? ''}'),
      ],
      page: page,
      widgets: [
        for (final w in _list(j['widgets']))
          if (w is Map) ExtensionWidget.fromJson(w.cast()),
      ],
      script: j['script'] is String ? j['script']! as String : null,
      commands: [
        for (final c in _list(j['commands']))
          if (c is Map) CommandSpec.fromJson(c.cast()),
      ],
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'version': version,
    'author': author,
    'summary': summary,
    if (description.isNotEmpty) 'description': description,
    'category': category.name,
    'icon': icon,
    'accent': accent.name,
    'permissions': [for (final p in declaredPermissions) p.name],
    'changelog': [
      for (final c in changelog) {'version': c.version, 'notes': c.notes},
    ],
    'page': page.toJson(),
    'widgets': [for (final w in widgets) w.toJson()],
    'script': ?script,
    if (commands.isNotEmpty) 'commands': [for (final c in commands) c.toJson()],
  };

  /// Everything it can do: what it declares plus what its blocks show it
  /// does, so a manifest can't hide a capability by leaving it out.
  Set<ExtensionPermission> get permissions => {
    ...declaredPermissions,
    for (final b in [...page.blocks, for (final w in widgets) ...w.blocks]) ..._blockPermissions(b),
    if (script case final s?) ...scriptPermissions(s),
    if (commands.isNotEmpty) ExtensionPermission.runCommands,
  };

  /// What a script shows it does by the `cb` methods it mentions. The app
  /// also checks every call as the script runs, against [permissions], so a
  /// script that hides a call (`cb['ty' + 'pe']`) is refused rather than
  /// let through.
  static Set<ExtensionPermission> scriptPermissions(String script) {
    bool uses(String method) => RegExp(r'\bcb\s*\.\s*' + method + r'\b').hasMatch(script);
    return {
      ExtensionPermission.runScript,
      if (uses('type')) ExtensionPermission.typeText,
      if (uses('keys')) ExtensionPermission.pressKeys,
      if (uses('mouse')) ExtensionPermission.mouse,
      if (uses('ducky')) ExtensionPermission.runDucky,
      if (uses('run') || uses('shell')) ExtensionPermission.runCommands,
    };
  }

  static Iterable<ExtensionPermission> _blockPermissions(BlockSpec b) sync* {
    switch (b.module) {
      case 'trackpad' || 'mouse_buttons':
        yield ExtensionPermission.mouse;
      case 'keyboard_toggle' || 'keyboard_pad' || 'send_clipboard' || 'compose':
        yield ExtensionPermission.typeText;
      case 'key_bar':
        yield ExtensionPermission.pressKeys;
      case 'library_import':
        yield ExtensionPermission.runDucky;
      case 'fetch_clipboard':
        yield ExtensionPermission.readClipboard;
      case 'library_list':
        yield ExtensionPermission.typeText;
        yield ExtensionPermission.pressKeys;
      case 'action_button':
        if (b.settings.map('action') case final a?) {
          yield* switch (ButtonAction.fromJson(a)) {
            RunSteps(:final steps) => {
              for (final s in steps)
                ...switch (s.toJson()['t']) {
                  'text' => [ExtensionPermission.typeText],
                  'key' => [ExtensionPermission.pressKeys],
                  _ => <ExtensionPermission>[],
                },
            },
            RunLibraryItem() => [ExtensionPermission.typeText, ExtensionPermission.pressKeys],
            SendClipboard() || Compose() => [ExtensionPermission.typeText],
            FetchClipboard() => [ExtensionPermission.readClipboard],
            _ => const <ExtensionPermission>[],
          };
        }
    }
  }

  /// Whether [other] is a newer version of this one.
  bool olderThan(ExtensionManifest other) => compareVersions(version, other.version) < 0;
}

/// Compares dotted version numbers: `1.2.0` < `1.10.0`.
int compareVersions(String a, String b) {
  List<int> parts(String v) => [for (final p in v.split('.')) int.tryParse(p) ?? 0];
  final pa = parts(a), pb = parts(b);
  for (var i = 0; i < pa.length || i < pb.length; i++) {
    final x = i < pa.length ? pa[i] : 0, y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

String _str(Map<String, Object?> j, String key, String fallback) =>
    j[key] is String ? j[key]! as String : fallback;

List<Object?> _list(Object? v) => v is List ? v : const [];
