import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/home/apps.dart';
import 'package:clipbridge/home/pixel_icons.dart';
import 'package:clipbridge/library/macro_step.dart';
import 'package:clipbridge/store/extension_manifest.dart';
import 'package:clipbridge/store/extension_store.dart';
import 'package:clipbridge/workspace/button_action.dart';
import 'package:clipbridge/workspace/icons.dart';
import 'package:clipbridge/workspace/layout_check.dart';
import 'package:clipbridge/workspace/layout_io.dart';
import 'package:clipbridge/workspace/model.dart';
import 'package:clipbridge/workspace/module_registry.dart';
import 'package:clipbridge/workspace/modules/action_button.dart';
import 'package:clipbridge/workspace/templates.dart';

import 'support/catalogue.dart';
import 'support/layouts.dart';

BlockSpec button(String id, ButtonAction action, {String label = ''}) => BlockSpec(
  id: id,
  module: 'action_button',
  span: 2,
  settings: ActionButtonSettings(action: action, label: label).writeTo(const BlockSettings({})),
);

ButtonAction? actionOf(BlockSpec b) => switch (b.settings.map('action')) {
  final a? => ButtonAction.fromJson(a),
  null => null,
};

/// Two pages; the first has a button opening the second, a steps button and
/// a library-item button.
final layout = Layout(
  name: 'Mine',
  theme: const ThemeSpec(preset: 'amber'),
  pages: [
    PageSpec(
      id: 'a',
      title: 'A',
      sections: [
        GridSection(
          id: 'g',
          blocks: [
            button('go', const OpenPage('b'), label: 'To B'),
            button(
              'steps',
              const RunSteps([KeyStep('c', mods: 8), TextStep('hello')]),
              label: 'Copy',
            ),
            button('item', const RunLibraryItem(7), label: 'Wi-Fi'),
          ],
        ),
      ],
    ),
    const PageSpec(id: 'b', title: 'B', sections: []),
  ],
);

void main() {
  /// Checks [pages] the way a template is checked: modules this version has,
  /// icons in the catalogue, keys that exist.
  void checkPages(String where, List<PageSpec> pages) {
    expect(
      checkLayout(Layout(name: where, pages: pages), builtInModules),
      isEmpty,
      reason: where,
    );
    for (final p in pages) {
      expect(BlockIcons.all, contains(p.icon), reason: '$where ${p.id}');
      for (final b in p.blocks) {
        if (b.settings.string('icon', '') case final icon when icon.isNotEmpty) {
          expect(BlockIcons.all, contains(icon), reason: '$where ${b.id}');
        }
        if (actionOf(b) case RunSteps(:final steps)) {
          for (final s in steps.whereType<KeyStep>()) {
            expect(Keys.isValid(s.key), isTrue, reason: '$where ${b.id} ${s.key}');
          }
        }
      }
    }
  }

  group('templates', () {
    for (final t in LayoutTemplate.values) {
      test('${t.title} loads, checks clean, and saves unchanged', () {
        final l = LayoutTemplate.parse(File(t.assetPath).readAsStringSync());
        expect(l.home.tiles, isNotEmpty);
        checkPages(t.title, l.pages);
        final again = Layout.fromJson((jsonDecode(jsonEncode(l.toJson())) as Map).cast());
        expect(again.toJson(), l.toJson());
      });
    }
  });

  group('store catalogue', () {
    final catalogue = Catalogue.parse(bundledIndex);

    test('every entry reads, with a unique id', () {
      expect(catalogue.skipped, isEmpty);
      expect(catalogue.extensions, isNotEmpty);
      final ids = [for (final e in catalogue.extensions) e.id];
      expect(ids.toSet().length, ids.length);
      final builtIn = {for (final a in builtInApps) a.id};
      expect(
        ids.where((id) => builtIn.contains(id) && !builtInExtensionIds.contains(id)),
        isEmpty,
        reason: 'no clash with built-in apps, except extensions that became one',
      );
    });

    for (final e in catalogue.extensions) {
      test('${e.name}: page and widgets check clean and round-trip', () {
        checkPages(e.id, [
          e.page,
          // Each widget as a page: a lone fill-only block (a list) as a fill section.
          for (final w in e.widgets)
            PageSpec(
              id: '${e.id}-${w.id}',
              title: w.name,
              sections: [
                if (w.blocks.length == 1 &&
                    !builtInModules[w.blocks.single.module]!.canGo(Placement.grid))
                  FillSection(id: '${w.id}-fill', block: w.blocks.single)
                else
                  GridSection(id: '${w.id}-grid', blocks: w.blocks),
              ],
            ),
        ]);
        expect(e.page.id, e.id);
        expect(PixelIcons.has(e.icon) || BlockIcons.all.containsKey(e.icon), isTrue);
        for (final w in e.widgets) {
          expect(w.sizes, isNotEmpty, reason: w.id);
          expect(w.blocks, isNotEmpty, reason: w.id);
        }
        expect(e.permissions, containsAll(e.declaredPermissions));
        final again = ExtensionManifest.fromJson(
          (jsonDecode(jsonEncode(e.toJson())) as Map).cast(),
        );
        expect(again.toJson(), e.toJson());
      });
    }
  });

  group('export and import', () {
    test('a layout comes back with its ids, so home tiles and page links still match', () {
      final result = parseImport(exportLayout(layout));
      final back = (result.imported as ImportedLayout).layout;
      expect(back.name, 'Mine');
      expect(back.theme.preset, 'amber');
      expect(back.pages.map((p) => p.title), ['A', 'B']);
      expect(back.pages.map((p) => p.id), ['a', 'b']);
      final go = back.pages.first.blocks.firstWhere(
        (b) => b.settings.string('label', '') == 'To B',
      );
      expect((actionOf(go)! as OpenPage).pageId, back.pages[1].id);
      expect(checkLayout(back, builtInModules), isEmpty);
    });

    test('library-item buttons are reset (their numbers belong to the other phone)', () {
      final result = parseImport(exportLayout(layout));
      expect(result.resetButtons, 1);
      final item = (result.imported as ImportedLayout).layout.pages.first.blocks.firstWhere(
        (b) => b.settings.string('label', '') == 'Wi-Fi',
      );
      expect(actionOf(item), isNull, reason: 'shows "set me up"');
      expect(item.settings.string('label', ''), 'Wi-Fi', reason: 'its label and look are kept');
    });

    test('a page export imports as a page', () {
      final result = parseImport(exportPage(layout.pages.first));
      final page = (result.imported as ImportedPage).page;
      expect(page.title, 'A');
      expect(page.id, isNot('a'));
      expect(page.blocks, hasLength(3));
    });

    test('the review lists what buttons press and type, resets, and unknown blocks', () {
      final withUnknown = layout.copyWith(
        pages: [
          ...layout.pages,
          const PageSpec(
            id: 'c',
            title: 'C',
            sections: [
              GridSection(
                id: 'x',
                blocks: [BlockSpec(id: 'h', module: 'hologram')],
              ),
            ],
          ),
        ],
      );
      final notes = reviewImport(parseImport(exportLayout(withUnknown)), builtInModules);
      expect(
        notes.map((n) => (n.title, n.detail)),
        [
          ('"Copy" on A', '⌘C → "hello"'),
          ('1 button need setting up', contains('library items')),
          ('1 block need a newer ClipBridge', contains('kept')),
        ].map(
          (e) => isA<(String, String)>()
              .having((x) => x.$1, 'title', e.$1)
              .having((x) => x.$2, 'detail', e.$2),
        ),
      );
    });

    test('text that isn\'t a layout says what\'s wrong', () {
      expect(
        () => parseImport('hello'),
        throwsA(
          isA<FormatException>().having((e) => e.message, 'message', contains('isn\'t JSON')),
        ),
      );
      expect(() => parseImport('[1, 2]'), throwsFormatException);
      expect(
        () => parseImport('{"pages": []}'),
        throwsA(
          isA<FormatException>().having((e) => e.message, 'message', contains('no home screen')),
        ),
      );
      expect(() => parseImport('{"kind": "clipbridge-page"}'), throwsFormatException);
    });

    test('a layout from before the home screen gets an icon for each page', () {
      final old = classicLayout().toJson()
        ..['format'] = 1
        ..remove('home');
      final result = parseImport(jsonEncode(old));
      final layout = (result.imported as ImportedLayout).layout;
      expect(layout.home.tiles.map((t) => t.app), ['remote', 'library', 'clipboard']);
    });

    test('Classic survives a round trip with nothing to review', () {
      final result = parseImport(exportLayout(classicLayout()));
      expect(result.resetButtons, 0);
      expect(reviewImport(result, builtInModules), isEmpty);
    });
  });
}
