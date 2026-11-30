import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/library/macro_step.dart';
import 'package:clipbridge/share/bundle.dart';
import 'package:clipbridge/share/share_io.dart';
import 'package:clipbridge/store/extension_manifest.dart';
import 'package:clipbridge/workspace/button_action.dart';
import 'package:clipbridge/workspace/layout_io.dart';
import 'package:clipbridge/workspace/model.dart';

import 'layout_io_test.dart' show actionOf, layout;

final manifest = ExtensionManifest.fromJson({
  'id': 'ai.zoom',
  'name': 'Zoom',
  'version': '1.2.0',
  'author': 'Me',
  'summary': 'Meeting buttons',
  'page': {
    'title': 'ZOOM',
    'sections': [
      {
        'id': 'g',
        'type': 'grid',
        'blocks': [
          {
            'id': 'mute',
            'module': 'action_button',
            'settings': {
              'label': 'Mute',
              'action': {
                'type': 'steps',
                'steps': [
                  {'t': 'key', 'k': 'a', 'm': 9},
                ],
              },
            },
          },
        ],
      },
    ],
  },
});

const wifi = BundledLibraryItem(
  sourceId: 7,
  category: 'Home',
  item: LibraryItem(
    categoryId: 1,
    name: 'Wi-Fi',
    kind: LibraryKind.text,
    steps: [TextStep('hunter2')],
    notes: 'guest network',
  ),
);

void main() {
  test('a bundle survives the trip through a file', () {
    final bundle = Bundle(
      title: 'Work things',
      layouts: [layout],
      pages: [layout.pages.last],
      extensions: [manifest],
      storeApps: const ['duckyscript'],
      library: const [wifi],
    );
    final back = Bundle.decode(bundle.encode());

    expect(back.title, 'Work things');
    expect(back.layouts.single.name, 'Mine');
    expect(back.layouts.single.pages.map((p) => p.id), ['a', 'b']);
    expect(back.pages.single.id, 'b');
    expect(back.extensions.single.id, 'ai.zoom');
    expect(back.extensions.single.version, '1.2.0');
    expect(back.storeApps, ['duckyscript']);
    final item = back.library.single;
    expect(item.sourceId, 7);
    expect(item.category, 'Home');
    expect(item.item.name, 'Wi-Fi');
    expect(item.item.text, 'hunter2');
    expect(item.item.notes, 'guest network');
    expect(back.summary, '1 home screen, 2 apps, 1 Store app, 1 library item');
    expect(back.backup, isFalse);
  });

  test('the file is marked and named', () {
    final bundle = Bundle(title: 'Zoom Buttons!', extensions: [manifest]);
    final json = jsonDecode(bundle.encode()) as Map;
    expect(json['kind'], bundleKind);
    expect(json['format'], bundleFormat);
    expect(json.containsKey('layouts'), isFalse, reason: 'empty parts are left out');
    expect(bundle.fileName, 'zoom-buttons.clipbridge');
    expect(const Bundle(title: '***').fileName, 'clipbridge.clipbridge');
  });

  test('older exports and bare manifests still import', () {
    expect(Bundle.decode(exportLayout(layout)).layouts.single.name, 'Mine');
    final page = Bundle.decode(exportPage(layout.pages.first)).pages.single;
    expect(page.title, 'A');
    // Copy as text never carried library items, so those buttons come unset.
    expect(actionOf(page.blocks.last), isNull);

    final bare = Bundle.decode(jsonEncode(manifest.toJson()));
    expect(bare.extensions.single.id, 'ai.zoom');
    expect(bare.title, 'Zoom');
  });

  test('says why when it can\'t read a file', () {
    expect(() => Bundle.decode('not json'), throwsA(isA<FormatException>()));
    expect(() => Bundle.decode('[1, 2]'), throwsA(isA<FormatException>()));
    expect(
      () => Bundle.decode(jsonEncode({'kind': bundleKind, 'format': bundleFormat + 1})),
      throwsA(
        isA<FormatException>().having((e) => e.message, 'message', contains('newer ClipBridge')),
      ),
    );
  });

  test('library buttons follow their items to new ids', () {
    final page = layout.pages.first;
    expect(libraryItemsUsedBy(layout.pages), {7});

    final (moved, unset) = remapLibraryButtons(page, {7: 42});
    expect(unset, 0);
    expect(actionOf(moved.blocks.last), isA<RunLibraryItem>().having((a) => a.itemId, 'id', 42));

    final (lost, n) = remapLibraryButtons(page, const {});
    expect(n, 1);
    expect(actionOf(lost.blocks.last), isNull);
    // Other buttons are untouched.
    expect(actionOf(lost.blocks.first), isA<OpenPage>());
  });

  test('a copy kept beside the original gets a free id', () {
    expect(freeId('ai.zoom', {'ai.other'}), 'ai.zoom');
    expect(freeId('ai.zoom', {'ai.zoom'}), 'ai.zoom-2');
    expect(freeId('ai.zoom', {'ai.zoom', 'ai.zoom-2'}), 'ai.zoom-3');
  });

  test('a layout-only bundle is not empty; a bare one is', () {
    expect(const Bundle(title: 'x').isEmpty, isTrue);
    expect(Bundle(title: 'x', layouts: [layout]).isEmpty, isFalse);
    expect(PageSpec.fromJson(layout.pages.last.toJson()).id, 'b');
  });
}
