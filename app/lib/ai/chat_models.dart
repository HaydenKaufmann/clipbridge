/// Provider-neutral chat types. Claude and OpenRouter each turn these into
/// their own request format; a chat can change provider or model midway.
library;

enum ChatRole { user, assistant }

sealed class ChatPart {
  const ChatPart();

  Map<String, Object?> toJson();

  static ChatPart? fromJson(Map<String, Object?> j) => switch (j['t']) {
    'text' => TextPart('${j['text'] ?? ''}'),
    'context' => ContextPart('${j['text'] ?? ''}'),
    'call' => ToolCallPart(
      id: '${j['id']}',
      name: '${j['name']}',
      input: (j['input'] as Map?)?.cast<String, Object?>() ?? const {},
    ),
    'result' => ToolResultPart(
      callId: '${j['id']}',
      content: '${j['content'] ?? ''}',
      isError: j['error'] == true,
    ),
    _ => null,
  };
}

class TextPart extends ChatPart {
  final String text;
  const TextPart(this.text);

  @override
  Map<String, Object?> toJson() => {'t': 'text', 'text': text};
}

/// What the app tells the model alongside the user's message (the dongle and
/// computer it's using). Sent like text, never shown as the user's words.
class ContextPart extends TextPart {
  const ContextPart(super.text);

  @override
  Map<String, Object?> toJson() => {'t': 'context', 'text': text};
}

/// The model asking to use a tool.
class ToolCallPart extends ChatPart {
  final String id;
  final String name;
  final Map<String, Object?> input;
  const ToolCallPart({required this.id, required this.name, required this.input});

  @override
  Map<String, Object?> toJson() => {'t': 'call', 'id': id, 'name': name, 'input': input};
}

/// What a tool call came to, sent back to the model.
class ToolResultPart extends ChatPart {
  final String callId;
  final String content;
  final bool isError;
  const ToolResultPart({required this.callId, required this.content, this.isError = false});

  @override
  Map<String, Object?> toJson() => {
    't': 'result',
    'id': callId,
    'content': content,
    if (isError) 'error': true,
  };
}

class ChatMessage {
  final ChatRole role;
  final List<ChatPart> parts;

  /// The assistant's content exactly as Claude sent it (thinking blocks,
  /// fallback blocks…), sent back unchanged to Claude. Other providers use [parts].
  final List<Object?>? claudeContent;

  /// The model that wrote it (assistant messages).
  final String? model;

  const ChatMessage({required this.role, required this.parts, this.claudeContent, this.model});

  ChatMessage.user(String text) : this(role: ChatRole.user, parts: [TextPart(text)]);

  /// What the user (or model) wrote, without the app's [ContextPart]s.
  String get text =>
      parts.whereType<TextPart>().where((p) => p is! ContextPart).map((p) => p.text).join();

  /// Everything the model reads as text, the app's context first.
  String get modelText => parts.whereType<TextPart>().map((p) => p.text).join('\n\n');
  Iterable<ToolCallPart> get toolCalls => parts.whereType<ToolCallPart>();
  Iterable<ToolResultPart> get toolResults => parts.whereType<ToolResultPart>();

  Map<String, Object?> toJson() => {
    'role': role.name,
    'parts': [for (final p in parts) p.toJson()],
    'claude': ?claudeContent,
    'model': ?model,
  };

  factory ChatMessage.fromJson(Map<String, Object?> j) => ChatMessage(
    role: j['role'] == 'assistant' ? ChatRole.assistant : ChatRole.user,
    parts: [
      for (final p in (j['parts'] as List?) ?? const [])
        if (p is Map) ?ChatPart.fromJson(p.cast()),
    ],
    claudeContent: j['claude'] as List?,
    model: j['model'] as String?,
  );
}

/// A tool the model may call. [schema] is a JSON Schema object.
class ToolDef {
  final String name;
  final String description;
  final Map<String, Object?> schema;
  const ToolDef({required this.name, required this.description, required this.schema});
}

/// How hard the model thinks: Quick, Normal or Deep.
enum Effort {
  low('Quick'),
  medium('Normal'),
  high('Deep');

  final String label;
  const Effort(this.label);
}

class ChatRequest {
  final String model;
  final String system;
  final List<ChatMessage> messages;
  final List<ToolDef> tools;
  final Effort effort;
  final int maxTokens;

  const ChatRequest({
    required this.model,
    required this.system,
    required this.messages,
    this.tools = const [],
    this.effort = Effort.medium,
    this.maxTokens = 32000,
  });
}

enum StopReason { endTurn, toolUse, maxTokens, refusal, pauseTurn, other }

class Usage {
  final int input;
  final int output;
  final int cacheRead;
  final int cacheWrite;

  /// The provider's own figure in dollars, when it says (OpenRouter does).
  final double? cost;

  const Usage({
    this.input = 0,
    this.output = 0,
    this.cacheRead = 0,
    this.cacheWrite = 0,
    this.cost,
  });

  static const zero = Usage();
}

sealed class ChatEvent {
  const ChatEvent();
}

class TextDelta extends ChatEvent {
  final String text;
  const TextDelta(this.text);
}

class ThinkingDelta extends ChatEvent {
  final String text;
  const ThinkingDelta(this.text);
}

/// A tool call taking shape: [partialJson] is everything streamed so far.
class ToolInputDelta extends ChatEvent {
  final String id;
  final String name;
  final String partialJson;
  const ToolInputDelta(this.id, this.name, this.partialJson);
}

class ChatDone extends ChatEvent {
  final ChatMessage message;
  final StopReason stop;
  final Usage usage;
  const ChatDone({required this.message, required this.stop, required this.usage});
}

/// A request that failed, with a message for the user.
class ChatError implements Exception {
  final String message;

  /// Worth trying again (rate limit, overloaded, network).
  final bool retryable;
  const ChatError(this.message, {this.retryable = false});

  @override
  String toString() => message;
}

/// A model and what it costs, in dollars per million tokens.
class ModelInfo {
  final String id;
  final String name;
  final double inputPrice;
  final double outputPrice;
  final double? cacheReadPrice;
  final double? cacheWritePrice;
  final int? context;

  const ModelInfo({
    required this.id,
    required this.name,
    required this.inputPrice,
    required this.outputPrice,
    this.cacheReadPrice,
    this.cacheWritePrice,
    this.context,
  });

  /// What [u] cost on this model. The provider's own figure wins.
  double cost(Usage u) =>
      u.cost ??
      (u.input * inputPrice +
              u.output * outputPrice +
              u.cacheRead * (cacheReadPrice ?? inputPrice) +
              u.cacheWrite * (cacheWritePrice ?? inputPrice)) /
          1e6;
}

/// Something that can answer a chat.
abstract interface class ChatProvider {
  Stream<ChatEvent> send(ChatRequest request);

  /// The models it offers that can use tools.
  Future<List<ModelInfo>> models();

  /// Throws a [ChatError] if the key doesn't work.
  Future<void> checkKey();
}
