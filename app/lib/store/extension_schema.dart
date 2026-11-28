import '../home/home_model.dart';
import '../home/pixel_icons.dart';
import '../library/macro_step.dart';
import '../workspace/icons.dart';
import '../workspace/model.dart';
import '../workspace/module_registry.dart';
import 'extension_manifest.dart';

/// The JSON Schema (draft 2020-12) for an extension manifest, built from the
/// app's own lists of blocks, icons, keys and sizes so it can't drift from
/// what the app accepts. Written to `docs/extension.schema.json` (see
/// `test/extension_schema_test.dart`) and copied to the public catalogue,
/// whose CI checks every extension against it.
///
/// Stricter than the app: no unknown fields, so a typo fails in CI instead
/// of being quietly kept.
Map<String, Object?> extensionSchema() {
  final icons = {...PixelIcons.glyphs.keys, ...BlockIcons.all.keys}.toList()..sort();
  final blockIcons = BlockIcons.all.keys.toList()..sort();
  final modules = [for (final m in builtInModules.all) m.id]..sort();
  final keys = Keys.special.keys.toList();
  final roles = [for (final r in ThemeRole.values) r.name];

  Map<String, Object?> str({int? min, int? max, String? pattern, String? description}) => {
    'type': 'string',
    'minLength': ?min,
    'maxLength': ?max,
    'pattern': ?pattern,
    'description': ?description,
  };
  Map<String, Object?> enumOf(List<String> values, [String? description]) => {
    'enum': values,
    'description': ?description,
  };
  Map<String, Object?> obj(
    Map<String, Object?> properties, {
    List<String> required = const [],
    String? description,
  }) => {
    'type': 'object',
    'description': ?description,
    'properties': properties,
    if (required.isNotEmpty) 'required': required,
    'additionalProperties': false,
  };
  Map<String, Object?> listOf(Object item, {int? min, int? max}) => {
    'type': 'array',
    'items': item,
    'minItems': ?min,
    'maxItems': ?max,
  };
  const ref = r'$ref';
  const id = {'type': 'string', 'pattern': r'^[A-Za-z0-9_-]{1,40}$'};

  return {
    r'$schema': 'https://json-schema.org/draft/2020-12/schema',
    r'$id': 'https://github.com/HaydenKaufmann/clipbridge-extensions/extension.schema.json',
    'title': 'ClipBridge extension',
    'description':
        'An app for the ClipBridge home screen: a page and widgets made of the '
        'app\'s blocks. See docs/extensions.md.',
    ...obj(
      {
        'id': str(
          pattern: r'^[a-z0-9][a-z0-9._-]{1,63}$',
          description: 'Unique, lower case; also the app and page id.',
        ),
        'name': str(min: 1, max: 32),
        'version': str(pattern: r'^[0-9]+(\.[0-9]+){0,3}$'),
        'author': str(min: 1, max: 64),
        'summary': str(min: 1, max: 120, description: 'One line for the store list.'),
        'description': str(max: 2000),
        'category': enumOf([for (final c in ExtensionCategory.values) c.name]),
        'icon': enumOf(icons, 'A pixel icon or a page icon.'),
        'accent': enumOf(roles),
        'permissions': listOf(enumOf([for (final p in ExtensionPermission.values) p.name])),
        'changelog': listOf(
          obj({'version': str(), 'notes': str(max: 500)}, required: ['version', 'notes']),
        ),
        'page': {ref: r'#/$defs/page'},
        'widgets': listOf({ref: r'#/$defs/widget'}, max: 8),
        'commands': listOf(
          obj(
            {
              'id': str(pattern: r'^[a-z][a-z0-9_-]{0,31}$'),
              'title': str(min: 1, max: 40),
              'run': str(
                min: 1,
                max: 2000,
                description:
                    'The exact command, run in the computer\'s shell. {name} placeholders are '
                    'filled (quoted) from the script\'s cb.run arguments.',
              ),
              'cwd': str(max: 300, description: 'Where it starts, e.g. ~/code/web.'),
              'timeout': {'type': 'integer', 'minimum': 1, 'maximum': 3600},
            },
            required: ['id', 'title', 'run'],
            description: 'A command the app can run on the computer, approved at install.',
          ),
          max: 32,
        ),
        'script': str(
          max: 65536,
          description:
              'JavaScript run in a sandbox when a "script" button is tapped; '
              'see docs/extensions.md for the cb API.',
        ),
      },
      required: ['id', 'name', 'version', 'author', 'summary', 'page'],
    ),
    r'$defs': {
      'page': obj(
        {
          'title': str(min: 1, max: 24),
          'heading': str(max: 32),
          'icon': enumOf(blockIcons),
          'header': {'type': 'boolean'},
          'mark': {'type': 'boolean'},
          'background': enumOf([for (final b in PageBackground.values) b.name]),
          'accent': enumOf(roles),
          'actions': listOf({ref: r'#/$defs/block'}, max: 4),
          'tabs': listOf(
            obj(
              {'id': id, 'title': str(min: 1, max: 16), 'icon': enumOf(blockIcons)},
              required: ['id', 'title'],
              description:
                  'A page within the app, shown as a tab under the header. Each '
                  'section names the tab it is on with "tab".',
            ),
            max: 8,
          ),
          'sections': listOf({ref: r'#/$defs/section'}, max: 32),
        },
        required: ['title', 'sections'],
      ),
      'section': {
        'oneOf': [
          obj(
            {
              'id': id,
              'tab': id,
              'type': {'const': 'grid'},
              'dock': {'type': 'boolean'},
              'blocks': listOf({ref: r'#/$defs/block'}, max: 24),
            },
            required: ['id', 'type', 'blocks'],
          ),
          obj(
            {
              'id': id,
              'tab': id,
              'type': {'const': 'fill'},
              'flex': {'type': 'integer', 'minimum': 1, 'maximum': 10},
              'block': {ref: r'#/$defs/block'},
            },
            required: ['id', 'type', 'block'],
          ),
        ],
      },
      'block': obj(
        {
          'id': id,
          'module': enumOf(modules),
          'span': {'type': 'integer', 'minimum': 1, 'maximum': 4},
          'rows': {'type': 'integer', 'minimum': 1, 'maximum': 2},
          'settings': {
            'type': 'object',
            'properties': {
              'label': str(
                max: 40,
                description:
                    'A button\'s label. Fits in full: 15 characters on a 2-column '
                    'button, 28 on 3, 40 on 4; 12 on a 1-column 2-row button, 30 on a 2-column '
                    '2-row one. A 1-column 1-row button shows only its icon.',
              ),
              'info': str(
                max: 400,
                description:
                    'A button\'s explanation, shown when it\'s held: what it does, '
                    'when to use it.',
              ),
              'title': str(max: 60, description: 'A note\'s heading.'),
              'text': str(max: 1000, description: 'A note\'s text.'),
              'code': str(max: 500, description: 'A command shown in a note; tap to copy.'),
              'icon': enumOf(blockIcons),
              'color': enumOf(roles),
              'filled': {'type': 'boolean'},
              'action': {ref: r'#/$defs/action'},
            },
          },
        },
        required: ['id', 'module'],
      ),
      'action': {
        'oneOf': [
          obj(
            {
              'type': {'const': 'steps'},
              'steps': listOf({ref: r'#/$defs/step'}, min: 1, max: 64),
            },
            required: ['type', 'steps'],
          ),
          for (final t in ['send_clipboard', 'fetch_clipboard', 'compose'])
            obj(
              {
                'type': {'const': t},
              },
              required: ['type'],
            ),
          obj(
            {
              'type': {'const': 'script'},
              'call': str(
                pattern: r'^[A-Za-z_$][A-Za-z0-9_$]{0,39}$',
                description: 'A function in the extension\'s script.',
              ),
              'args': {
                'type': 'array',
                'maxItems': 8,
                'description': 'JSON values passed to the function.',
              },
            },
            required: ['type', 'call'],
          ),
          obj(
            {
              'type': {'const': 'open_page'},
              'page': str(min: 1),
            },
            required: ['type', 'page'],
          ),
        ],
      },
      'step': {
        'oneOf': [
          obj(
            {
              't': {'const': 'text'},
              'v': str(max: 4000),
            },
            required: ['t', 'v'],
          ),
          obj(
            {
              't': {'const': 'key'},
              'k': {
                'anyOf': [
                  enumOf(keys),
                  str(pattern: r'^[ -~]$', description: 'One printable ASCII character.'),
                ],
              },
              'm': {
                'type': 'integer',
                'minimum': 0,
                'maximum': 15,
                'description': 'Modifiers: ctrl 1, shift 2, alt 4, cmd/win 8.',
              },
            },
            required: ['t', 'k'],
          ),
          obj(
            {
              't': {'const': 'wait'},
              'ms': {'type': 'integer', 'minimum': 0, 'maximum': 10000},
            },
            required: ['t', 'ms'],
          ),
        ],
      },
      'widget': obj(
        {
          'id': id,
          'name': str(min: 1, max: 32),
          'description': str(max: 200),
          'sizes': listOf(
            enumOf([
              for (final s in TileSize.values)
                if (s != TileSize.icon) s.label,
            ]),
            min: 1,
          ),
          'blocks': listOf({ref: r'#/$defs/block'}, min: 1, max: 16),
        },
        required: ['id', 'name', 'sizes', 'blocks'],
      ),
    },
  };
}
