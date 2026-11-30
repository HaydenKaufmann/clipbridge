// Checking and saving extension artifacts runs their scripts in the
// JavaScript engine (see dart_test.yaml).
@Tags(['js'])
library;

import 'dart:convert';

import 'package:clipbridge/ai/artifacts.dart';
import 'package:clipbridge/ai/chat_models.dart';
import 'package:clipbridge/ai/chat_repository.dart';
import 'package:clipbridge/data/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<ChatRepository> memoryRepo() async {
  final db = await AppDatabase.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
  addTearDown(db.close);
  return ChatRepository(db);
}

/// A small extension that passes the checks.
Map<String, Object?> goodExtension({String? script, String call = 'hello'}) => {
  'id': 'greeter',
  'name': 'Greeter',
  'summary': 'Says hello.',
  'page': {
    'title': 'GREETER',
    'sections': [
      {
        'id': 'main',
        'type': 'grid',
        'blocks': [
          {
            'id': 'hi',
            'module': 'action_button',
            'span': 4,
            'settings': {
              'label': 'Hello',
              'icon': 'play',
              'action': {'type': 'script', 'call': call},
            },
          },
        ],
      },
    ],
  },
  'widgets': [
    {
      'id': 'row',
      'name': 'Greeter',
      'sizes': ['4x1'],
      'blocks': [
        {
          'id': 'w-hi',
          'module': 'action_button',
          'span': 4,
          'settings': {
            'label': 'Hello',
            'icon': 'play',
            'action': {'type': 'script', 'call': call},
          },
        },
      ],
    },
  ],
  'script': script ?? 'async function hello() { await cb.type("hello"); }',
};

void main() {
  sqfliteFfiInit();

  group('extension checks', () {
    test('a script that runs commands lists them and has an Output block', () async {
      final ext = goodExtension(
        script: "async function hello() { const r = await cb.run('test'); cb.report({title: 'T', summary: r.output}); }",
      );
      var check = await checkExtension(jsonEncode(ext));
      expect(check.problems, [
        'The script runs command "test", which "commands" doesn\'t list.',
        contains('no "output" block'),
      ]);
      final page = ext['page']! as Map<String, Object?>;
      final grid = (page['sections']! as List).first as Map<String, Object?>;
      (grid['blocks']! as List).add({'id': 'out', 'module': 'output'});
      ext['commands'] = [
        {'id': 'test', 'title': 'Run tests', 'run': 'npm test'},
      ];
      check = await checkExtension(jsonEncode(ext));
      expect(check.problems, isEmpty);
      expect(check.manifest!.permissions.map((p) => p.name), contains('runCommands'));
    });

    test('a good extension passes, gets an ai. id and its author', () async {
      final check = await checkExtension(jsonEncode(goodExtension()));
      expect(check.problems, isEmpty);
      expect(check.ok, isTrue);
      expect(check.manifest!.id, 'ai.greeter');
      expect(check.manifest!.author, 'Made with AI');
      expect(check.notes.single, contains('ai.greeter'));
      expect(
        check.manifest!.permissions.map((p) => p.name),
        containsAll(['runScript', 'typeText']),
      );
    });

    test('finds bad JSON, unknown blocks, missing functions and script errors', () async {
      expect((await checkExtension('{nope')).problems.single, contains('valid JSON'));
      final unknown = goodExtension();
      ((((unknown['page']! as Map)['sections'] as List).first as Map)['blocks'] as List).add({
        'id': 'x',
        'module': 'teleporter',
      });
      expect((await checkExtension(jsonEncode(unknown))).problems.join(), contains('teleporter'));
      expect(
        (await checkExtension(jsonEncode(goodExtension(call: 'missing')))).problems.join(),
        contains('missing()'),
      );
      expect(
        (await checkExtension(jsonEncode(goodExtension(script: 'function hello( {')))).problems
            .join(),
        contains('has an error'),
      );
    });
  });

  group('artifact tools', () {
    test('make, fix and undo an extension; save a snippet', () async {
      final repo = await memoryRepo();
      final chat = await repo.createChat(service: 'claude', model: 'm', costCap: 1);
      final tools = ArtifactTools(repo, installed: () async => {});
      ToolCallPart call(String name, Map<String, Object?> input) =>
          ToolCallPart(id: 'c', name: name, input: input);

      final bad = await tools.run(
        call('create_artifact', {
          'kind': 'extension',
          'title': 'Greeter',
          'content': jsonEncode(goodExtension(call: 'missing')),
        }),
        chatId: chat.id,
      );
      expect(bad.isError, isTrue);
      expect(bad.content, contains('missing()'));
      final id = bad.artifactId!;

      final fixed = await tools.run(
        call('update_artifact', {'id': id, 'content': jsonEncode(goodExtension())}),
        chatId: chat.id,
      );
      expect(fixed.isError, isFalse);
      expect(fixed.content, startsWith('Updated extension $id'));
      expect((await repo.artifact(id))!.version, 2);

      final undone = await repo.undoArtifact((await repo.artifact(id))!);
      expect(undone!.content, contains('missing'));

      final snippet = await tools.run(
        call('create_artifact', {'kind': 'snippet', 'title': 'Aliases', 'content': 'alias g=git'}),
        chatId: chat.id,
      );
      expect(snippet.isError, isFalse);
      final listed = jsonDecode(
        (await tools.run(call('list_artifacts', {}), chatId: chat.id)).content,
      );
      expect(((listed as Map)['artifacts'] as List).length, 2);
      expect(
        (await tools.run(call('create_artifact', {'_invalid_json': '{'}), chatId: chat.id)).isError,
        isTrue,
      );
    });
  });
}
