import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/home/apps.dart';
import 'package:clipbridge/home/home_edits.dart';
import 'package:clipbridge/home/home_model.dart';
import 'package:clipbridge/library/macro_step.dart';
import 'package:clipbridge/workspace/button_action.dart';
import 'package:clipbridge/workspace/icons.dart';
import 'package:clipbridge/workspace/layout_check.dart';
import 'package:clipbridge/workspace/model.dart';
import 'package:clipbridge/workspace/module_registry.dart';
import 'package:clipbridge/workspace/modules/key_bar.dart';
import 'package:clipbridge/workspace/templates.dart';

/// Saves and loads, as the database and export will (through a JSON string).
Layout roundTrip(Layout l) => Layout.fromJson((jsonDecode(jsonEncode(l.toJson())) as Map).cast());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Standard template', () {
    late Layout standard;
    setUpAll(() async => standard = await LayoutTemplate.standard.load());

    test('is trackpad and clipboard, then Ask AI and the library', () {
      expect(standard.legacy, isFalse);
      expect(standard.pages, isEmpty, reason: 'built-in apps bring their own pages');
      final apps = buildCatalog(layout: standard);
      for (final t in standard.home.tiles) {
        final app = apps[t.app];
        expect(app, isNotNull, reason: t.app);
        expect(app!.onHome, isTrue, reason: '${t.app} can go on the home screen');
        if (t.widget case final w?) {
          expect(app.widget(w)?.sizes, contains(t.size), reason: '${t.app} $w');
        }
      }
      String tiles(int page) => [
        for (final t in standard.home.pages[page].tiles)
          '${t.app}/${t.widget} ${t.size.w}x${t.size.h}',
      ].join(', ');
      expect(standard.home.pages, hasLength(2));
      expect(
        tiles(0),
        'keys_mouse/trackpad 4x4, clipboard/actions 4x1, library/null 1x1, chat/null 1x1',
      );
      expect(standard.homeVersion, Layout.currentHomeVersion);
      expect(tiles(1), 'chat/prompt 4x2, library/items 4x4');
      for (final p in standard.home.pages) {
        expect(HomeGrid.pack(p.tiles).overflow, isEmpty);
      }
      // Nothing gets added on top of it on first launch.
      expect(
        standard.offerNewApps([
          for (final a in builtInApps)
            if (a.onHome) a.id,
        ]),
        same(standard),
      );
      expect(standard.theme.preset, ThemeSpec.defaultPreset);
    });

    test('built-in app pages use only modules this version has', () {
      final pages = [for (final a in builtInApps) ?a.page];
      expect(checkLayout(Layout(name: 'b', pages: pages), builtInModules), isEmpty);
      for (final p in pages) {
        expect(BlockIcons.all, contains(p.icon), reason: p.id);
      }
    });

    test('saves and loads unchanged', () {
      expect(roundTrip(standard).toJson(), standard.toJson());
    });

    test('a format 1 layout loads as legacy', () {
      final old = Layout.fromJson({'format': 1, 'name': 'Old', 'pages': []});
      expect(old.legacy, isTrue);
    });
  });

  group('things this version doesn\'t know', () {
    final json = {
      'format': 1,
      'name': 'From the future',
      'theme': {'preset': 'neon', 'sparkle': true},
      'pages': [
        {
          'id': 'p',
          'title': 'P',
          'sections': [
            {'id': 'w', 'type': 'wheel', 'segments': 6},
            {
              'id': 'g',
              'type': 'grid',
              'blocks': [
                {
                  'id': 'b',
                  'module': 'hologram',
                  'span': 2,
                  'settings': {'depth': 3},
                },
                {
                  'id': 'k',
                  'module': 'key_bar',
                  'settings': {
                    'mods': ['cmd'],
                    'vibrate': 'lots',
                  },
                },
              ],
            },
          ],
        },
      ],
    };

    test('survive a save', () {
      final saved = roundTrip(Layout.fromJson(json)).toJson();
      final page = (saved['pages']! as List).single as Map;
      final sections = page['sections'] as List;
      expect(sections[0], {'id': 'w', 'type': 'wheel', 'segments': 6});
      final blocks = (sections[1] as Map)['blocks'] as List;
      expect(blocks[0], {
        'id': 'b',
        'module': 'hologram',
        'span': 2,
        'settings': {'depth': 3},
      });
      expect((blocks[1] as Map)['settings'], {
        'mods': ['cmd'],
        'vibrate': 'lots',
      });
      // An unknown preset name is kept; it falls back when the theme is built.
      expect((saved['theme']! as Map)['preset'], 'neon');
    });

    test('are reported by the checker, not thrown', () {
      final problems = checkLayout(Layout.fromJson(json), builtInModules);
      expect(problems.map((p) => p.toString()), [
        'p/w: unknown section type',
        'p/b: unknown module "hologram"',
      ]);
    });

    test('unknown button actions and step types are kept', () {
      final future = {'type': 'teleport', 'to': 'mars'};
      expect(ButtonAction.fromJson(future).toJson(), future);
      final badStep = {
        'type': 'steps',
        'steps': [
          {'t': 'hum', 'hz': 440},
        ],
      };
      final action = ButtonAction.fromJson(badStep);
      expect(action, isA<UnknownAction>());
      expect(action.toJson(), badStep);
    });
  });

  group('malformed values fall back', () {
    test('sizes are clamped, missing ids are made up, wrong types ignored', () {
      final l = Layout.fromJson({
        'name': 7,
        'pages': [
          {
            'title': ['not', 'a', 'string'],
            'background': 'lava',
            'accent': 'chartreuse',
            'sections': [
              {
                'type': 'grid',
                'blocks': [
                  {'module': 'send_clipboard', 'span': 9, 'rows': 0},
                  'not a block',
                ],
              },
              {
                'type': 'fill',
                'flex': 99,
                'block': {'module': 'trackpad'},
              },
              {'type': 'fill'},
            ],
          },
        ],
      });
      expect(l.name, 'Layout');
      final page = l.pages.single;
      expect(page.title, 'PAGE');
      expect(page.id, hasLength(8));
      expect(page.background, PageBackground.plain);
      expect(page.accent, isNull);
      final grid = page.sections[0] as GridSection;
      expect(grid.blocks, hasLength(1));
      expect(grid.blocks.single.span, GridSection.columns);
      expect(grid.blocks.single.rows, 1);
      expect(grid.blocks.single.id, isNotEmpty);
      expect((page.sections[1] as FillSection).flex, 10);
      expect(page.sections[2], isA<UnknownSection>(), reason: 'a fill with no block');
    });

    test('settings getters use the fallback for bad values', () {
      const s = BlockSettings({
        'n': 'five',
        'big': 50,
        'f': 1,
        'list': ['a', 2, 'b'],
        'x': 3,
      });
      expect(s.integer('n', 5), 5);
      expect(s.integer('big', 1, min: 1, max: 10), 10);
      expect(s.number('f', 0.5), 1.0);
      expect(s.flag('f', true), isTrue);
      expect(s.string('x', 'd'), 'd');
      expect(s.strings('list'), ['a', 'b']);
      expect(s.strings('missing'), isNull);
      expect(s.withValue('x', null).raw.containsKey('x'), isFalse);
    });
  });

  test('button actions round-trip', () {
    final actions = <ButtonAction>[
      const RunLibraryItem(12),
      const RunSteps([
        KeyStep(' ', mods: 8),
        TextStep('Terminal'),
        WaitStep(Duration(milliseconds: 500)),
      ]),
      const SendClipboard(),
      const FetchClipboard(),
      const Compose(),
      const OpenPage('remote'),
    ];
    for (final a in actions) {
      final back = ButtonAction.fromJson((jsonDecode(jsonEncode(a.toJson())) as Map).cast());
      expect(back.runtimeType, a.runtimeType);
      expect(back.toJson(), a.toJson());
    }
  });

  group('checker', () {
    PageSpec page(String id, List<Section> sections, {List<BlockSpec> actions = const []}) =>
        PageSpec(id: id, title: id, headerActions: actions, sections: sections);

    test('catches misplaced blocks, bad widths, duplicate ids and dead page links', () {
      final layout = Layout(
        name: 'bad',
        pages: [
          page(
            'a',
            [
              const GridSection(
                id: 'g',
                blocks: [
                  BlockSpec(id: 'pad', module: 'trackpad'),
                  BlockSpec(id: 'send', module: 'send_clipboard', span: 1),
                  BlockSpec(
                    id: 'go',
                    module: 'send_clipboard',
                    span: 2,
                    settings: BlockSettings({
                      'action': {'type': 'open_page', 'page': 'nowhere'},
                    }),
                  ),
                ],
              ),
              const FillSection(
                id: 'g',
                block: BlockSpec(id: 'pad', module: 'history_list'),
              ),
            ],
            actions: [const BlockSpec(id: 'hist', module: 'history_list')],
          ),
          page('a', const []),
        ],
      );
      expect(checkLayout(layout, builtInModules).map((p) => p.toString()), [
        'a/hist: history_list can\'t go in the header',
        'a/pad: trackpad can\'t go in the grid',
        'a/send: send_clipboard can\'t be 1 columns wide',
        'a/go: opens a page that isn\'t in the layout',
        'a/g: duplicate id',
        'a/pad: duplicate id',
        'a: duplicate page id',
      ]);
    });
  });

  group('registry', () {
    test('every module\'s new block is valid somewhere it can go', () {
      for (final m in builtInModules.all) {
        expect(m.placements, isNotEmpty, reason: m.id);
        expect(m.spans, isNotEmpty, reason: m.id);
        final b = m.newBlock();
        final where = m.placements.first;
        final section = switch (where) {
          Placement.fill => FillSection(id: 's', block: b),
          _ => GridSection(id: 's', blocks: [b]),
        };
        final layout = Layout(
          name: 't',
          pages: [
            PageSpec(
              id: 'p',
              title: 'P',
              headerActions: where == Placement.header ? [b] : const [],
              sections: where == Placement.header ? const [] : [section],
            ),
          ],
        );
        expect(checkLayout(layout, builtInModules), isEmpty, reason: m.id);
      }
    });

    test('key bar ids match the macro key names, and pick in the given order', () {
      for (final k in KeyBar.allKeys) {
        expect(Keys.special[k.id], k.code, reason: k.id);
      }
      expect(KeyBar.modsById(['shift', 'nope', 'cmd']).map((m) => m.id), ['shift', 'cmd']);
      expect(KeyBar.keysById(['return', 'esc']).map((k) => k.name), ['Return', 'Escape']);
    });
  });
}
