import 'dart:async';
import 'dart:convert';

import 'ai_http.dart';
import 'chat_models.dart';

/// OpenRouter's OpenAI-style chat completions API: one key, many models.
class OpenRouterProvider implements ChatProvider {
  static final base = Uri.parse('https://openrouter.ai/api/v1/');
  static const defaultModel = 'anthropic/claude-sonnet-5.5';

  final String apiKey;
  final AiHttp http;

  const OpenRouterProvider(this.apiKey, {this.http = const IoAiHttp()});

  Map<String, String> get _headers => {
    'authorization': 'Bearer $apiKey',
    'content-type': 'application/json',
    'x-title': 'ClipBridge',
  };

  /// The request body for [r]; public for tests.
  static Map<String, Object?> body(ChatRequest r) => {
    'model': r.model,
    'max_tokens': r.maxTokens,
    'stream': true,
    'usage': {'include': true},
    'reasoning': {'effort': r.effort.name},
    'messages': [
      {'role': 'system', 'content': r.system},
      for (final m in r.messages) ..._messages(m),
    ],
    if (r.tools.isNotEmpty)
      'tools': [
        for (final t in r.tools)
          {
            'type': 'function',
            'function': {'name': t.name, 'description': t.description, 'parameters': t.schema},
          },
      ],
  };

  static Iterable<Map<String, Object?>> _messages(ChatMessage m) sync* {
    if (m.role == ChatRole.assistant) {
      final calls = m.toolCalls.toList();
      yield {
        'role': 'assistant',
        'content': m.text,
        if (calls.isNotEmpty)
          'tool_calls': [
            for (final c in calls)
              {
                'id': c.id,
                'type': 'function',
                'function': {'name': c.name, 'arguments': jsonEncode(c.input)},
              },
          ],
      };
      return;
    }
    // Tool results are messages of their own, before any text.
    for (final r in m.toolResults) {
      yield {
        'role': 'tool',
        'tool_call_id': r.callId,
        'content': r.isError ? 'Error: ${r.content}' : r.content,
      };
    }
    if (m.modelText.isNotEmpty) yield {'role': 'user', 'content': m.modelText};
  }

  @override
  Stream<ChatEvent> send(ChatRequest r) async* {
    final res = await http.request(
      'POST',
      base.resolve('chat/completions'),
      headers: _headers,
      body: jsonEncode(body(r)),
    );
    if (res.status != 200) throw await httpError(res, 'OpenRouter');
    yield* decode(parseSse(res.body), r.model);
  }

  /// Turns OpenRouter's stream into [ChatEvent]s; public for tests.
  static Stream<ChatEvent> decode(Stream<SseEvent> events, String requested) async* {
    var model = requested;
    final text = StringBuffer();
    final calls = <int, _Call>{};
    var stop = StopReason.other;
    var usage = Usage.zero;
    var finished = false;

    ChatDone done() => ChatDone(
      message: ChatMessage(
        role: ChatRole.assistant,
        parts: [
          if (text.isNotEmpty) TextPart(text.toString()),
          for (final i in calls.keys.toList()..sort()) calls[i]!.part(),
        ],
        model: model,
      ),
      stop: stop,
      usage: usage,
    );

    await for (final e in events) {
      if (e.data.trim() == '[DONE]') {
        if (!finished) throw const ChatError('The answer was cut off. Try again.', retryable: true);
        yield done();
        return;
      }
      final Object? data;
      try {
        data = jsonDecode(e.data);
      } on FormatException {
        continue;
      }
      if (data is! Map) continue;
      if (data['error'] case final Object err) {
        final message = err is Map ? '${err['message']}' : '$err';
        throw ChatError('OpenRouter stopped the answer: $message', retryable: true);
      }
      model = (data['model'] as String?) ?? model;
      if (data['usage'] case final Map<Object?, Object?> u) {
        int n(String k) => (u[k] as num?)?.toInt() ?? 0;
        final details = u['prompt_tokens_details'];
        final cached = details is Map ? (details['cached_tokens'] as num?)?.toInt() ?? 0 : 0;
        usage = Usage(
          input: n('prompt_tokens') - cached,
          output: n('completion_tokens'),
          cacheRead: cached,
          cost: (u['cost'] as num?)?.toDouble(),
        );
      }
      final choices = data['choices'];
      if (choices is! List || choices.isEmpty || choices.first is! Map) continue;
      final choice = choices.first as Map;
      final delta = choice['delta'];
      if (delta is Map) {
        if (delta['reasoning'] case final String r when r.isNotEmpty) yield ThinkingDelta(r);
        if (delta['content'] case final String t when t.isNotEmpty) {
          text.write(t);
          yield TextDelta(t);
        }
        if (delta['tool_calls'] case final List<Object?> list) {
          for (final c in list.whereType<Map<Object?, Object?>>()) {
            final i = (c['index'] as num?)?.toInt() ?? calls.length;
            final call = calls[i] ??= _Call();
            if (c['id'] case final String id when id.isNotEmpty) call.id = id;
            if (c['function'] case final Map<Object?, Object?> f) {
              if (f['name'] case final String n when n.isNotEmpty) call.name = n;
              if (f['arguments'] case final String a) call.args.write(a);
            }
            yield ToolInputDelta(call.id, call.name, call.args.toString());
          }
        }
      }
      if (choice['finish_reason'] case final String reason) {
        finished = true;
        stop = switch (reason) {
          'stop' => StopReason.endTurn,
          'tool_calls' => StopReason.toolUse,
          'length' => StopReason.maxTokens,
          'content_filter' => StopReason.refusal,
          _ => StopReason.other,
        };
      }
    }
    if (!finished) throw const ChatError('The answer was cut off. Try again.', retryable: true);
    yield done();
  }

  @override
  Future<List<ModelInfo>> models() async {
    final res = await http.request('GET', base.resolve('models'), headers: _headers);
    if (res.status != 200) throw await httpError(res, 'OpenRouter');
    return parseModels(await res.text());
  }

  /// The models in OpenRouter's list that can use tools; public for tests.
  static List<ModelInfo> parseModels(String json) {
    final data = (jsonDecode(json) as Map)['data'];
    double price(Object? perToken) => (double.tryParse('$perToken') ?? 0) * 1e6;
    return [
      for (final m
          in data is List
              ? data.whereType<Map<Object?, Object?>>()
              : const <Map<Object?, Object?>>[])
        if ((m['supported_parameters'] as List?)?.contains('tools') ?? false)
          ModelInfo(
            id: '${m['id']}',
            name: '${m['name'] ?? m['id']}',
            inputPrice: price((m['pricing'] as Map?)?['prompt']),
            outputPrice: price((m['pricing'] as Map?)?['completion']),
            cacheReadPrice: (m['pricing'] as Map?)?['input_cache_read'] == null
                ? null
                : price((m['pricing'] as Map)['input_cache_read']),
            context: (m['context_length'] as num?)?.toInt(),
          ),
    ];
  }

  @override
  Future<void> checkKey() async {
    final res = await http.request('GET', base.resolve('key'), headers: _headers);
    if (res.status != 200) throw await httpError(res, 'OpenRouter');
    await res.body.drain<void>();
  }
}

class _Call {
  String id = '';
  String name = '';
  final args = StringBuffer();

  ToolCallPart part() {
    final s = args.toString().trim();
    Object? input;
    try {
      input = s.isEmpty ? const <String, Object?>{} : jsonDecode(s);
    } on FormatException {
      input = null;
    }
    return ToolCallPart(
      id: id.isEmpty ? 'call_${identityHashCode(this)}' : id,
      name: name,
      input: input is Map ? input.cast() : {'_invalid_json': s},
    );
  }
}
