import 'dart:async';
import 'dart:convert';

import 'ai_http.dart';
import 'chat_models.dart';

/// Anthropic's Messages API, called directly with the user's key. There's no
/// official Dart SDK, so this speaks the HTTP API (streaming SSE).
class ClaudeProvider implements ChatProvider {
  static final base = Uri.parse('https://api.anthropic.com/v1/');
  static const apiVersion = '2026-10-21';
  static const fallbackBeta = 'server-side-fallback-2026-07-01';

  /// The models offered, with list prices ($ per million tokens). Anthropic's
  /// models endpoint doesn't give prices, so they live here.
  static const knownModels = [
    ModelInfo(
      id: 'claude-opus-5-5',
      name: 'Claude Opus 5.5',
      inputPrice: 4,
      outputPrice: 20,
      cacheReadPrice: 0.2,
      cacheWritePrice: 5,
      context: 1000000,
    ),
    ModelInfo(
      id: 'claude-sonnet-5-5',
      name: 'Claude Sonnet 5.5',
      inputPrice: 2,
      outputPrice: 10,
      cacheReadPrice: 0.1,
      cacheWritePrice: 2.5,
      context: 1000000,
    ),
    ModelInfo(
      id: 'claude-haiku-5-5',
      name: 'Claude Haiku 5.5',
      inputPrice: 0.1,
      outputPrice: 0.5,
      cacheReadPrice: 0.01,
      cacheWritePrice: 0.125,
      context: 1000000,
    ),
  ];

  static const defaultModel = 'claude-opus-5-5';

  final String apiKey;
  final AiHttp http;

  const ClaudeProvider(this.apiKey, {this.http = const IoAiHttp()});

  Map<String, String> get _headers => {
    'x-api-key': apiKey,
    'anthropic-version': apiVersion,
    'content-type': 'application/json',
  };

  /// Models whose refusals can be rescued by another model, server side.
  static bool _hasFallback(String model) =>
      model.startsWith('claude-opus-5') ||
      model.startsWith('claude-sonnet-5-5') ||
      model.startsWith('claude-fable');

  /// The request body for [r]; public for tests.
  static Map<String, Object?> body(ChatRequest r) => {
    'model': r.model,
    'max_tokens': r.maxTokens,
    'stream': true,
    'system': r.system,
    'messages': [for (final m in r.messages) ?_message(m)],
    if (r.tools.isNotEmpty)
      'tools': [
        for (final t in r.tools)
          {
            'name': t.name,
            'description': t.description,
            'input_schema': t.schema,
            'eager_input_streaming': true,
          },
      ],
    'thinking': {'type': 'adaptive', 'display': 'summarized'},
    'output_config': {'effort': r.effort.name},
    // Caches the tools, system prompt and conversation so far.
    'cache_control': {'type': 'ephemeral'},
    if (_hasFallback(r.model)) 'fallbacks': 'default',
  };

  static Map<String, Object?>? _message(ChatMessage m) {
    final raw = m.claudeContent;
    if (m.role == ChatRole.assistant && raw != null) return {'role': 'assistant', 'content': raw};
    final content = <Map<String, Object?>>[
      for (final p in m.parts)
        switch (p) {
          TextPart(:final text) when text.isNotEmpty => {'type': 'text', 'text': text},
          ToolCallPart(:final id, :final name, :final input) => {
            'type': 'tool_use',
            'id': id,
            'name': name,
            'input': input,
          },
          ToolResultPart(:final callId, :final content, :final isError) => {
            'type': 'tool_result',
            'tool_use_id': callId,
            'content': content,
            if (isError) 'is_error': true,
          },
          _ => const {},
        },
    ].where((b) => b.isNotEmpty).toList();
    if (content.isEmpty) return null;
    return {'role': m.role.name, 'content': content};
  }

  @override
  Stream<ChatEvent> send(ChatRequest r) async* {
    final res = await http.request(
      'POST',
      base.resolve('messages'),
      headers: {..._headers, if (_hasFallback(r.model)) 'anthropic-beta': fallbackBeta},
      body: jsonEncode(body(r)),
    );
    if (res.status != 200) throw await httpError(res, 'Anthropic');
    yield* decode(parseSse(res.body), r.model);
  }

  /// Turns Claude's stream events into [ChatEvent]s; public for tests.
  static Stream<ChatEvent> decode(Stream<SseEvent> events, String requested) async* {
    var model = requested;
    final blocks = <int, _Block>{};
    var stop = StopReason.other;
    var input = 0, output = 0, cacheRead = 0, cacheWrite = 0;
    void usage(Object? u) {
      if (u is! Map) return;
      int? n(String k) => (u[k] as num?)?.toInt();
      input = n('input_tokens') ?? input;
      output = n('output_tokens') ?? output;
      cacheRead = n('cache_read_input_tokens') ?? cacheRead;
      cacheWrite = n('cache_creation_input_tokens') ?? cacheWrite;
    }

    await for (final e in events) {
      final Object? data;
      try {
        data = jsonDecode(e.data);
      } on FormatException {
        continue;
      }
      if (data is! Map) continue;
      switch (data['type']) {
        case 'message_start':
          final msg = data['message'];
          if (msg is Map) {
            model = (msg['model'] as String?) ?? model;
            usage(msg['usage']);
          }
        case 'content_block_start':
          final i = (data['index'] as num).toInt();
          final block = (data['content_block'] as Map).cast<String, Object?>();
          blocks[i] = _Block(block);
          if (block['type'] == 'fallback') {
            if (block['to'] case {'model': final String to}) model = to;
          }
        case 'content_block_delta':
          final b = blocks[(data['index'] as num).toInt()];
          final delta = data['delta'];
          if (b == null || delta is! Map) continue;
          switch (delta['type']) {
            case 'text_delta':
              final t = '${delta['text']}';
              b.text.write(t);
              yield TextDelta(t);
            case 'thinking_delta':
              final t = '${delta['thinking']}';
              b.text.write(t);
              yield ThinkingDelta(t);
            case 'signature_delta':
              b.signature = '${delta['signature']}';
            case 'input_json_delta':
              b.json.write('${delta['partial_json']}');
              yield ToolInputDelta('${b.raw['id']}', '${b.raw['name']}', b.json.toString());
          }
        case 'content_block_stop':
          blocks[(data['index'] as num).toInt()]?.finish();
        case 'message_delta':
          final d = data['delta'];
          if (d is Map && d['stop_reason'] is String) stop = _stop(d['stop_reason'] as String);
          usage(data['usage']);
        case 'message_stop':
          final ordered = (blocks.keys.toList()..sort()).map((i) => blocks[i]!).toList();
          final parts = <ChatPart>[];
          for (final b in ordered) {
            switch (b.raw['type']) {
              case 'text':
                parts.add(TextPart('${b.raw['text']}'));
              case 'tool_use':
                parts.add(
                  ToolCallPart(
                    id: '${b.raw['id']}',
                    name: '${b.raw['name']}',
                    input: (b.raw['input'] as Map?)?.cast<String, Object?>() ?? const {},
                  ),
                );
            }
          }
          yield ChatDone(
            message: ChatMessage(
              role: ChatRole.assistant,
              parts: parts,
              claudeContent: [for (final b in ordered) b.raw],
              model: model,
            ),
            stop: stop,
            usage: Usage(
              input: input,
              output: output,
              cacheRead: cacheRead,
              cacheWrite: cacheWrite,
            ),
          );
          return;
        case 'error':
          final err = data['error'];
          final type = err is Map ? err['type'] : null;
          final message = err is Map ? '${err['message']}' : 'unknown error';
          throw ChatError(
            type == 'overloaded_error'
                ? 'Anthropic is overloaded right now. Try again in a moment.'
                : 'Anthropic stopped the answer: $message',
            retryable: type == 'overloaded_error' || type == 'api_error',
          );
      }
    }
    throw const ChatError('The answer was cut off. Try again.', retryable: true);
  }

  static StopReason _stop(String s) => switch (s) {
    'end_turn' || 'stop_sequence' => StopReason.endTurn,
    'tool_use' => StopReason.toolUse,
    'max_tokens' || 'model_context_window_exceeded' => StopReason.maxTokens,
    'refusal' => StopReason.refusal,
    'pause_turn' => StopReason.pauseTurn,
    _ => StopReason.other,
  };

  @override
  Future<List<ModelInfo>> models() async => knownModels;

  @override
  Future<void> checkKey() async {
    final res = await http.request('GET', base.resolve('models?limit=1'), headers: _headers);
    if (res.status != 200) throw await httpError(res, 'Anthropic');
    await res.body.drain<void>();
  }
}

/// A content block as it streams in.
class _Block {
  final Map<String, Object?> raw;
  final text = StringBuffer();
  final json = StringBuffer();
  String? signature;

  _Block(Map<String, Object?> start) : raw = {...start};

  void finish() {
    switch (raw['type']) {
      case 'text':
        raw['text'] = '${raw['text'] ?? ''}$text';
      case 'thinking':
        raw['thinking'] = '${raw['thinking'] ?? ''}$text';
        if (signature != null) raw['signature'] = signature;
      case 'tool_use':
        final s = json.toString().trim();
        Object? input;
        try {
          input = s.isEmpty ? const <String, Object?>{} : jsonDecode(s);
        } on FormatException {
          input = null;
        }
        // An input that didn't parse (cut off, or not JSON) is passed on so
        // the tool can answer with an error rather than run on half a request.
        raw['input'] = input is Map ? input : {'_invalid_json': s};
    }
  }
}
