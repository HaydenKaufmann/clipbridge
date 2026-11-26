import 'dart:async';
import 'dart:convert';

import 'package:clipbridge/ai/ai_http.dart';
import 'package:clipbridge/ai/ai_settings.dart';
import 'package:clipbridge/ai/artifacts.dart';
import 'package:clipbridge/ai/chat_controller.dart';
import 'package:clipbridge/ai/chat_models.dart';
import 'package:clipbridge/ai/chat_repository.dart';
import 'package:clipbridge/ai/claude_provider.dart';
import 'package:clipbridge/ai/openrouter_provider.dart';
import 'package:clipbridge/data/app_database.dart';
import 'package:clipbridge/state/history_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Stream<List<int>> bytes(String s) => Stream.value(utf8.encode(s));

String sse(List<(String, Object)> events) =>
    events.map((e) => 'event: ${e.$1}\ndata: ${jsonEncode(e.$2)}\n\n').join();

Future<List<ChatEvent>> claude(String body) =>
    ClaudeProvider.decode(parseSse(bytes(body)), 'claude-opus-5-5').toList();

Future<List<ChatEvent>> openRouter(String body) =>
    OpenRouterProvider.decode(parseSse(bytes(body)), 'x/model').toList();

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
  'script': script ?? 'async function hello() { await cb.type("hello"); }',
};

void main() {
  sqfliteFfiInit();

  group('SSE', () {
    test('splits events, joins data lines and skips comments', () async {
      final events = await parseSse(
        bytes(': keep-alive\n\nevent: a\ndata: 1\ndata: 2\n\ndata: plain\n\ndata: last'),
      ).toList();
      expect(
        [for (final e in events) '${e.event}=${e.data}'],
        ['a=1\n2', 'message=plain', 'message=last'],
      );
    });
  });

  group('Claude', () {
    test('streams text, thinking and a tool call, and keeps the raw blocks', () async {
      final events = await claude(
        sse([
          (
            'message_start',
            {
              'type': 'message_start',
              'message': {
                'model': 'claude-opus-5-5',
                'usage': {'input_tokens': 10, 'cache_read_input_tokens': 1000, 'output_tokens': 1},
              },
            },
          ),
          (
            'content_block_start',
            {
              'type': 'content_block_start',
              'index': 0,
              'content_block': {'type': 'thinking', 'thinking': ''},
            },
          ),
          (
            'content_block_delta',
            {
              'type': 'content_block_delta',
              'index': 0,
              'delta': {'type': 'thinking_delta', 'thinking': 'Hmm'},
            },
          ),
          (
            'content_block_delta',
            {
              'type': 'content_block_delta',
              'index': 0,
              'delta': {'type': 'signature_delta', 'signature': 'sig'},
            },
          ),
          ('content_block_stop', {'type': 'content_block_stop', 'index': 0}),
          (
            'content_block_start',
            {
              'type': 'content_block_start',
              'index': 1,
              'content_block': {'type': 'text', 'text': ''},
            },
          ),
          (
            'content_block_delta',
            {
              'type': 'content_block_delta',
              'index': 1,
              'delta': {'type': 'text_delta', 'text': 'Making it.'},
            },
          ),
          ('content_block_stop', {'type': 'content_block_stop', 'index': 1}),
          (
            'content_block_start',
            {
              'type': 'content_block_start',
              'index': 2,
              'content_block': {
                'type': 'tool_use',
                'id': 't1',
                'name': 'list_artifacts',
                'input': <String, Object?>{},
              },
            },
          ),
          (
            'content_block_delta',
            {
              'type': 'content_block_delta',
              'index': 2,
              'delta': {'type': 'input_json_delta', 'partial_json': '{"a":'},
            },
          ),
          (
            'content_block_delta',
            {
              'type': 'content_block_delta',
              'index': 2,
              'delta': {'type': 'input_json_delta', 'partial_json': ' 1}'},
            },
          ),
          ('content_block_stop', {'type': 'content_block_stop', 'index': 2}),
          ('ping', {'type': 'ping'}),
          (
            'message_delta',
            {
              'type': 'message_delta',
              'delta': {'stop_reason': 'tool_use'},
              'usage': {'output_tokens': 50},
            },
          ),
          ('message_stop', {'type': 'message_stop'}),
        ]),
      );
      expect(events.whereType<ThinkingDelta>().single.text, 'Hmm');
      expect(events.whereType<TextDelta>().single.text, 'Making it.');
      expect(events.whereType<ToolInputDelta>().last.partialJson, '{"a": 1}');
      final done = events.last as ChatDone;
      expect(done.stop, StopReason.toolUse);
      expect(done.usage.input, 10);
      expect(done.usage.output, 50);
      expect(done.usage.cacheRead, 1000);
      expect(done.message.text, 'Making it.');
      expect(done.message.toolCalls.single.input, {'a': 1});
      expect(done.message.claudeContent, [
        {'type': 'thinking', 'thinking': 'Hmm', 'signature': 'sig'},
        {'type': 'text', 'text': 'Making it.'},
        {
          'type': 'tool_use',
          'id': 't1',
          'name': 'list_artifacts',
          'input': {'a': 1},
        },
      ]);
    });

    test('a cut-off tool input is passed on as invalid, not run', () async {
      final events = await claude(
        sse([
          (
            'content_block_start',
            {
              'type': 'content_block_start',
              'index': 0,
              'content_block': {
                'type': 'tool_use',
                'id': 't',
                'name': 'x',
                'input': <String, Object?>{},
              },
            },
          ),
          (
            'content_block_delta',
            {
              'type': 'content_block_delta',
              'index': 0,
              'delta': {'type': 'input_json_delta', 'partial_json': '{"content": "abc'},
            },
          ),
          ('content_block_stop', {'type': 'content_block_stop', 'index': 0}),
          (
            'message_delta',
            {
              'type': 'message_delta',
              'delta': {'stop_reason': 'max_tokens'},
            },
          ),
          ('message_stop', {'type': 'message_stop'}),
        ]),
      );
      final done = events.last as ChatDone;
      expect(done.stop, StopReason.maxTokens);
      expect(done.message.toolCalls.single.input, contains('_invalid_json'));
    });

    test('errors: overloaded is retryable, a stream that ends early fails', () async {
      await expectLater(
        claude(
          sse([
            (
              'error',
              {
                'type': 'error',
                'error': {'type': 'overloaded_error', 'message': 'busy'},
              },
            ),
          ]),
        ),
        throwsA(isA<ChatError>().having((e) => e.retryable, 'retryable', isTrue)),
      );
      await expectLater(
        claude(
          sse([
            ('ping', {'type': 'ping'}),
          ]),
        ),
        throwsA(isA<ChatError>().having((e) => e.message, 'message', contains('cut off'))),
      );
    });

    test('request: raw assistant content, tool results, caching and fallbacks', () {
      final body = ClaudeProvider.body(
        const ChatRequest(
          model: 'claude-opus-5-5',
          system: 'sys',
          effort: Effort.high,
          messages: [
            ChatMessage(role: ChatRole.user, parts: [TextPart('hi')]),
            ChatMessage(
              role: ChatRole.assistant,
              parts: [TextPart('ignored when raw is kept')],
              claudeContent: [
                {'type': 'thinking', 'thinking': '', 'signature': 's'},
              ],
            ),
            ChatMessage(
              role: ChatRole.user,
              parts: [ToolResultPart(callId: 't1', content: 'nope', isError: true)],
            ),
          ],
          tools: [
            ToolDef(name: 'x', description: 'd', schema: {'type': 'object'}),
          ],
        ),
      );
      expect(body['messages'], [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'hi'},
          ],
        },
        {
          'role': 'assistant',
          'content': [
            {'type': 'thinking', 'thinking': '', 'signature': 's'},
          ],
        },
        {
          'role': 'user',
          'content': [
            {'type': 'tool_result', 'tool_use_id': 't1', 'content': 'nope', 'is_error': true},
          ],
        },
      ]);
      expect(body['cache_control'], {'type': 'ephemeral'});
      expect(body['output_config'], {'effort': 'high'});
      expect(body['fallbacks'], 'default');
      expect((body['tools']! as List).single, containsPair('eager_input_streaming', true));
      final haiku = ClaudeProvider.body(
        const ChatRequest(model: 'claude-haiku-5-5', system: '', messages: []),
      );
      expect(haiku.containsKey('fallbacks'), isFalse);
    });

    test('a refused key says so', () async {
      final provider = ClaudeProvider(
        'bad',
        http: _Http((_, _) => AiResponse(401, bytes('{"error":{"message":"invalid x-api-key"}}'))),
      );
      await expectLater(
        provider.checkKey(),
        throwsA(
          isA<ChatError>().having((e) => e.message, 'message', contains('refused your API key')),
        ),
      );
    });
  });

  group('OpenRouter', () {
    test('streams text and tool calls split across chunks, with usage and cost', () async {
      String chunk(Map<String, Object?> j) => 'data: ${jsonEncode(j)}\n\n';
      final events = await openRouter(
        ': OPENROUTER PROCESSING\n\n'
        '${chunk({
          'model': 'x/model-v2',
          'choices': [
            {
              'delta': {'content': 'Sure.'},
            },
          ],
        })}'
        '${chunk({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'c1',
                    'function': {'name': 'create_artifact', 'arguments': '{"kind":'},
                  },
                ],
              },
            },
          ],
        })}'
        '${chunk({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'function': {'arguments': '"snippet"}'},
                  },
                ],
              },
              'finish_reason': 'tool_calls',
            },
          ],
        })}'
        '${chunk({
          'choices': <Object>[],
          'usage': {
            'prompt_tokens': 120,
            'completion_tokens': 30,
            'prompt_tokens_details': {'cached_tokens': 100},
            'cost': 0.0123,
          },
        })}'
        'data: [DONE]\n\n',
      );
      final done = events.last as ChatDone;
      expect(done.stop, StopReason.toolUse);
      expect(done.message.model, 'x/model-v2');
      expect(done.message.text, 'Sure.');
      final call = done.message.toolCalls.single;
      expect((call.id, call.name), ('c1', 'create_artifact'));
      expect(call.input, {'kind': 'snippet'});
      expect((done.usage.input, done.usage.cacheRead, done.usage.output), (20, 100, 30));
      expect(done.usage.cost, 0.0123);
    });

    test('request: system first, tool calls and results in OpenAI form', () {
      final body = OpenRouterProvider.body(
        const ChatRequest(
          model: 'm',
          system: 'sys',
          messages: [
            ChatMessage(role: ChatRole.user, parts: [TextPart('hi')]),
            ChatMessage(
              role: ChatRole.assistant,
              parts: [ToolCallPart(id: 'c1', name: 'list_artifacts', input: {})],
            ),
            ChatMessage(
              role: ChatRole.user,
              parts: [
                ToolResultPart(callId: 'c1', content: '[]'),
                TextPart('next'),
              ],
            ),
          ],
        ),
      );
      expect(body['messages'], [
        {'role': 'system', 'content': 'sys'},
        {'role': 'user', 'content': 'hi'},
        {
          'role': 'assistant',
          'content': '',
          'tool_calls': [
            {
              'id': 'c1',
              'type': 'function',
              'function': {'name': 'list_artifacts', 'arguments': '{}'},
            },
          ],
        },
        {'role': 'tool', 'tool_call_id': 'c1', 'content': '[]'},
        {'role': 'user', 'content': 'next'},
      ]);
    });

    test('lists only models that can use tools, priced per million', () {
      final models = OpenRouterProvider.parseModels(
        jsonEncode({
          'data': [
            {
              'id': 'a/tools',
              'name': 'Tools',
              'pricing': {'prompt': '0.000003', 'completion': '0.000015'},
              'supported_parameters': ['tools', 'temperature'],
            },
            {
              'id': 'b/plain',
              'name': 'Plain',
              'pricing': {'prompt': '0', 'completion': '0'},
              'supported_parameters': ['temperature'],
            },
          ],
        }),
      );
      expect(models.single.id, 'a/tools');
      expect(models.single.inputPrice, closeTo(3, 1e-9));
      expect(models.single.outputPrice, closeTo(15, 1e-9));
    });
  });

  test('cost: from usage and prices, or the provider\'s own figure', () {
    final opus = ClaudeProvider.knownModels.first;
    expect(
      opus.cost(const Usage(input: 1000000, output: 100000, cacheRead: 1000000)),
      closeTo(4 + 2 + 0.2, 1e-9),
    );
    expect(opus.cost(const Usage(input: 999, cost: 0.5)), 0.5);
    expect(formatCost(0.0042), '\$0.004');
    expect(formatCost(1.234), '\$1.23');
  });

  group('extension checks', () {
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

  group('chat session', () {
    late ProviderContainer c;
    late _ScriptedProvider ai;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final db = await AppDatabase.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
      addTearDown(db.close);
      ai = _ScriptedProvider();
      c = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((_) async => db),
          aiKeysProvider.overrideWithValue(const _Keys()),
          chatProviderFactory.overrideWithValue((_, _) => ai),
          systemPromptProvider.overrideWith((_) async => 'sys'),
          aiModelsProvider.overrideWith((_, _) async => ClaudeProvider.knownModels),
        ],
      );
      addTearDown(c.dispose);
    });

    Future<ChatSession> open({double cap = 100}) async {
      await c.read(aiSettingsProvider.future);
      await c.read(aiSettingsProvider.notifier).setCostCap(cap);
      final chat = await c.read(chatListProvider.notifier).create();
      final sub = c.listen(chatSessionProvider(chat.id), (_, _) {});
      addTearDown(sub.close);
      while (c.read(chatSessionProvider(chat.id)).chat == null) {
        await Future<void>.delayed(Duration.zero);
      }
      return c.read(chatSessionProvider(chat.id).notifier);
    }

    test('runs the tools the model asks for, then finishes, and keeps the cost', () async {
      ai.turns.addAll([
        _turn([
          const TextPart('Here.'),
          const ToolCallPart(
            id: 't1',
            name: 'create_artifact',
            input: {'kind': 'snippet', 'title': 'Hi', 'content': 'hello'},
          ),
        ], StopReason.toolUse),
        _turn([const TextPart('Done.')], StopReason.endTurn),
      ]);
      final session = await open();
      await session.send('make a snippet');
      final s = session.state;
      expect(s.error, isNull);
      expect(s.busy, isFalse);
      expect(
        [for (final m in s.messages) m.role],
        [ChatRole.user, ChatRole.assistant, ChatRole.user, ChatRole.assistant],
      );
      expect(s.messages[2].toolResults.single.content, startsWith('Made snippet'));
      expect(s.artifacts.values.single.content, 'hello');
      expect(s.chat!.title, 'make a snippet');
      // Two requests of 1M input tokens on Opus 5.5 at $4.
      expect(s.chat!.cost, closeTo(8, 1e-9));
      // The second request carried the tool result.
      expect(ai.requests.last.messages.last.toolResults.single.callId, 't1');
      // Saved, so reopening shows the same.
      final repo = await c.read(chatRepositoryProvider.future);
      expect((await repo.messages(s.chat!.id)).length, 4);
    });

    test('stops at the cost cap until the user allows more', () async {
      ai.turns.addAll([
        _turn([
          const ToolCallPart(id: 't1', name: 'list_artifacts', input: {}),
        ], StopReason.toolUse),
        _turn([const TextPart('ok')], StopReason.endTurn),
      ]);
      final session = await open(cap: 1);
      await session.send('go');
      // The first request cost $4, past the $1 cap, so it asks before the second.
      expect(session.state.overCap, isTrue);
      expect(ai.requests, hasLength(1));
      await session.allowMore();
      expect(ai.requests, hasLength(2));
      expect(session.state.messages.last.text, 'ok');
    });

    test('a new message answers tool calls left hanging', () async {
      ai.turns.addAll([
        _turn([
          const ToolCallPart(id: 't9', name: 'create_artifact', input: {'_invalid_json': '{'}),
        ], StopReason.maxTokens),
        _turn([const TextPart('ok')], StopReason.endTurn),
      ]);
      final session = await open();
      await session.send('first');
      expect(session.state.stop, StopReason.maxTokens);
      await session.send('again');
      final sent = ai.requests.last.messages.last;
      expect(sent.toolResults.single.callId, 't9');
      expect(sent.text, 'again');
    });

    test('a failed request shows the error and can be tried again', () async {
      ai.turns.addAll([
        null,
        _turn([const TextPart('ok')], StopReason.endTurn),
      ]);
      final session = await open();
      await session.send('hi');
      expect(session.state.error?.retryable, isTrue);
      await session.retry();
      expect(session.state.error, isNull);
      expect(session.state.messages.last.text, 'ok');
    });
  });
}

ChatDone? _turn(List<ChatPart> parts, StopReason stop) => ChatDone(
  message: ChatMessage(role: ChatRole.assistant, parts: parts, model: 'claude-opus-5-5'),
  stop: stop,
  usage: const Usage(input: 1000000),
);

/// Answers each request with the next of [turns]; null fails it.
class _ScriptedProvider implements ChatProvider {
  final turns = <ChatDone?>[];
  final requests = <ChatRequest>[];

  @override
  Stream<ChatEvent> send(ChatRequest request) async* {
    requests.add(request);
    final next = turns.removeAt(0);
    if (next == null) throw const ChatError('busy', retryable: true);
    if (next.message.text.isNotEmpty) yield TextDelta(next.message.text);
    yield next;
  }

  @override
  Future<List<ModelInfo>> models() async => ClaudeProvider.knownModels;

  @override
  Future<void> checkKey() async {}
}

class _Keys implements AiKeys {
  const _Keys();

  @override
  Future<String?> read(AiService s) async => 'key';

  @override
  Future<void> write(AiService s, String key) async {}

  @override
  Future<void> delete(AiService s) async {}
}

class _Http implements AiHttp {
  final AiResponse Function(String method, Uri url) answer;
  _Http(this.answer);

  @override
  Future<AiResponse> request(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    String? body,
  }) async => answer(method, url);
}
