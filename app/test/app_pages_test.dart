import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:clipbridge/ai/artifacts.dart';
import 'package:clipbridge/ai/chat_repository.dart';
import 'package:clipbridge/history/clip_entry.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/data/app_database.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/history_controller.dart';
import 'package:clipbridge/state/library_controller.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/welcome/welcome.dart';
import 'package:clipbridge/widgets/fit_text.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/block_page.dart';
import 'package:clipbridge/workspace/layout_check.dart';
import 'package:clipbridge/workspace/layout_edits.dart';
import 'package:clipbridge/workspace/model.dart';
import 'package:clipbridge/workspace/module_registry.dart';
import 'package:clipbridge/workspace/modules/action_button.dart';

class _Dongle extends DongleController {
  @override
  DongleState build() => const DongleState();
}

class _EmptyHistory extends HistoryController {
  @override
  Future<List<ClipEntry>> build() async => [];
}

class _EmptyLibrary extends LibraryController {
  @override
  Future<LibraryState> build() async => const LibraryState(
    categories: [Category(id: Category.unsortedId, name: 'Unsorted')],
    items: [],
  );
}

Future<void> pump(WidgetTester tester, Widget home) async {
  SharedPreferences.setMockInitialValues({
    Walkthrough.seenKey: true,
    WelcomeController.seenKey: true,
    HintsSeen.prefsKey: Hints.all,
  });
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        dongleProvider.overrideWith(_Dongle.new),
        historyProvider.overrideWith(_EmptyHistory.new),
        libraryProvider.overrideWith(_EmptyLibrary.new),
      ],
      child: MaterialApp(theme: CbTheme.light(), home: home),
    ),
  );
  await tester.pumpAndSettle();
}

BlockSpec button(String id, String label, {int span = 2, int rows = 1, String info = ''}) =>
    BlockSpec(
      id: id,
      module: 'action_button',
      span: span,
      rows: rows,
      settings: BlockSettings({
        'label': label,
        'info': ?(info.isEmpty ? null : info),
        'action': {
          'type': 'steps',
          'steps': [
            {'t': 'text', 'v': 'x'},
          ],
        },
      }),
    );

BlockSpec note(String id, {String title = '', String text = '', String code = ''}) => BlockSpec(
  id: id,
  module: 'note',
  settings: BlockSettings({'title': title, 'text': text, 'code': code}),
);

const tabs = [PageTab(id: 'git', title: 'GIT', icon: 'code'), PageTab(id: 'npm', title: 'NPM')];

PageSpec tabbed() => PageSpec(
  id: 'ai.dev',
  title: 'DEV',
  tabs: tabs,
  sections: [
    GridSection(id: 's1', tab: 'git', blocks: [button('b1', 'Status')]),
    GridSection(id: 's2', tab: 'npm', blocks: [button('b2', 'Install')]),
    // No tab: shows on the first.
    GridSection(id: 's3', blocks: [button('b3', 'Pull')]),
  ],
);

String manifest(PageSpec page) => jsonEncode({
  'id': 'ai.test',
  'name': 'Test',
  'version': '1.0.0',
  'author': 'Made with AI',
  'summary': 'A test.',
  'page': page.toJson(),
  // AI-made apps need a 4x1 widget; this one says hi.
  'widgets': [
    {
      'id': 'row',
      'name': 'Row',
      'sizes': ['4x1'],
      'blocks': [
        {
          'id': 'w-note',
          'module': 'note',
          'settings': {'text': 'Hi'},
        },
      ],
    },
  ],
});

void main() {
  group('button labels', () {
    test('shrink to fit before they are cut off', () {
      const style = TextStyle(fontSize: 12);
      expect(FitText.sizeFor('Go', style, maxWidth: 100, maxLines: 1, minSize: 9), 12);
      final shrunk = FitText.sizeFor(
        'Restart server',
        style,
        maxWidth: 140,
        maxLines: 1,
        minSize: 9,
      );
      expect(shrunk, lessThan(12));
      expect(shrunk, greaterThanOrEqualTo(9));
      expect(
        FitText.sizeFor('x' * 200, style, maxWidth: 50, maxLines: 1, minSize: 9),
        9,
        reason: 'never below the smallest',
      );
    });

    test('the limits grow with the button', () {
      expect(maxButtonLabel(2, 1), lessThan(maxButtonLabel(3, 1)));
      expect(maxButtonLabel(3, 1), lessThan(maxButtonLabel(4, 1)));
      expect(maxButtonLabel(1, 2), lessThan(maxButtonLabel(2, 2)));
    });

    test('an AI-made app needs a 4x1 widget that fits in one row', () async {
      final page = PageSpec(
        id: 'p',
        title: 'P',
        sections: [
          GridSection(id: 's', blocks: [button('ok', 'Restart')]),
        ],
      );
      final none = (jsonDecode(manifest(page)) as Map<String, Object?>)..remove('widgets');
      final missing = await checkExtension(jsonEncode(none));
      expect(missing.problems.single, contains('Add a 4x1 widget'));

      final tooWide = (jsonDecode(manifest(page)) as Map<String, Object?>)
        ..['widgets'] = [
          {
            'id': 'row',
            'name': 'Row',
            'sizes': ['4x1'],
            'blocks': [
              {
                'id': 'w1',
                'module': 'note',
                'span': 4,
                'settings': {'text': 'a'},
              },
              {
                'id': 'w2',
                'module': 'note',
                'span': 2,
                'settings': {'text': 'b'},
              },
            ],
          },
        ];
      final wide = await checkExtension(jsonEncode(tooWide));
      expect(wide.problems.single, contains('a 4x1 widget is one row'));
    });

    test('an AI-made app with a label too long for its button fails the checks', () async {
      final page = PageSpec(
        id: 'p',
        title: 'P',
        sections: [
          GridSection(
            id: 's',
            blocks: [button('ok', 'Restart'), button('long', 'Restart the development server now')],
          ),
        ],
      );
      final check = await checkExtension(manifest(page));
      expect(check.ok, isFalse);
      expect(check.problems.single, contains('long: the label'));
      expect(check.problems.single, contains('"info"'));
    });
  });

  group('notes and explanations', () {
    testWidgets('a note shows its text, and tapping its command copies it', (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (
        call,
      ) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pump(
        tester,
        BlockPage(
          page: PageSpec(
            id: 'p',
            title: 'P',
            sections: [
              GridSection(
                id: 's',
                blocks: [
                  note('n', title: 'DEPLOY', text: 'Ships main to staging.', code: 'make deploy'),
                ],
              ),
            ],
          ),
        ),
      );
      expect(find.text('DEPLOY'), findsOneWidget);
      expect(find.text('Ships main to staging.'), findsOneWidget);
      await tester.tap(find.text('make deploy'));
      await tester.pump();
      expect(copied, ['make deploy']);
    });

    testWidgets('holding a button with an explanation shows it', (tester) async {
      await pump(
        tester,
        BlockPage(
          page: PageSpec(
            id: 'p',
            title: 'P',
            sections: [
              GridSection(
                id: 's',
                blocks: [button('b', 'Deploy', info: 'Runs make deploy; use it after merging.')],
              ),
            ],
          ),
        ),
      );
      expect(find.byIcon(Icons.info_outline), findsOneWidget, reason: 'marked as explained');
      await tester.longPress(find.text('Deploy'));
      await tester.pumpAndSettle();
      expect(find.text('Runs make deploy; use it after merging.'), findsOneWidget);
    });

    test('notes are in the registry and allowed in AI-made apps', () async {
      expect(builtInModules['note'], isNotNull);
      final check = await checkExtension(
        manifest(
          PageSpec(
            id: 'p',
            title: 'P',
            sections: [
              GridSection(
                id: 's',
                blocks: [note('n', text: 'Hi')],
              ),
            ],
          ),
        ),
      );
      expect(check.problems, isEmpty);
    });
  });

  group('tabs', () {
    test('round-trip through JSON; untabbed sections go on the first tab', () {
      final page = PageSpec.fromJson(
        jsonDecode(jsonEncode(tabbed().toJson())) as Map<String, Object?>,
      );
      expect(page.tabs.map((t) => t.title), ['GIT', 'NPM']);
      expect(page.sectionsOn('git').map((s) => s.id), ['s1', 's3']);
      expect(page.sectionsOn('npm').map((s) => s.id), ['s2']);
      expect(PageSpec(id: 'x', title: 'X', sections: tabbed().sections).sectionsOn(null).length, 3);
    });

    test('edits keep a section on its tab, and new sections go on the tab given', () {
      var page = tabbed().updateBlock(
        'b2',
        (b) => b.copyWith(settings: b.settings.withValue('label', 'Ci')),
      );
      expect(page.sections[1].tab, 'npm');
      page = page.removeBlock('b1').addBlock(button('b4', 'Test'), Placement.grid, tab: 'npm');
      expect(page.sectionsOn('npm').expand((s) => s.blocks).map((b) => b.id), ['b2', 'b4']);
      expect(page.withFreshIds().sections.map((s) => s.tab), page.sections.map((s) => s.tab));
    });

    test('the checks catch an unknown tab and an empty one', () {
      final bad = tabbed().copyWith(
        tabs: [
          ...tabs,
          const PageTab(id: 'empty', title: 'EMPTY'),
        ],
        sections: [
          ...tabbed().sections,
          GridSection(id: 's9', tab: 'nope', blocks: [button('b9', 'X')]),
        ],
      );
      final problems = checkLayout(Layout(name: 'l', pages: [bad]), builtInModules);
      expect(problems.map((p) => p.message), [
        'tab "EMPTY" has no sections',
        'is on tab "nope", which the page doesn\'t have',
      ]);
    });

    testWidgets('show as a row under the header; tapping or swiping changes page', (tester) async {
      await pump(tester, BlockPage(page: tabbed()));
      expect(find.text('GIT'), findsOneWidget);
      expect(find.text('Status'), findsOneWidget);
      expect(find.text('Pull'), findsOneWidget);
      expect(find.text('Install'), findsNothing);

      await tester.tap(find.text('NPM'));
      await tester.pumpAndSettle();
      expect(find.text('Install'), findsOneWidget);
      expect(find.text('Status'), findsNothing);

      await tester.fling(find.byType(PageView), const Offset(300, 0), 1000);
      await tester.pumpAndSettle();
      expect(find.text('Status'), findsOneWidget);
      expect(find.bySemanticsLabel('GIT, tab 1 of 2'), findsOneWidget);
    });
  });

  test('an installed AI-made app finds the artifact (and chat) it was made from', () async {
    sqfliteFfiInit();
    final db = await AppDatabase.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(db.close);
    final repo = ChatRepository(db);
    final chat = await repo.createChat(service: 'claude', model: 'm', costCap: 1);
    final made = await repo.createArtifact(
      chatId: chat.id,
      kind: ArtifactKind.extension,
      title: 'Test',
      content: manifest(tabbed()),
    );
    await repo.createArtifact(kind: ArtifactKind.snippet, title: 'S', content: 'not json {');
    final found = await repo.artifactForExtension('ai.test');
    expect((found?.id, found?.chatId), (made.id, chat.id));
    expect(await repo.artifactForExtension('ai.other'), isNull);
  });
}
