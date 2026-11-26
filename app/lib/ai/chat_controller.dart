import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/history_controller.dart' show appDatabaseProvider;
import '../store/extension_manifest.dart';
import '../store/extension_store.dart';
import 'ai_settings.dart';
import 'artifacts.dart';
import 'chat_models.dart';
import 'chat_prompt.dart';
import 'chat_repository.dart';

final chatRepositoryProvider = FutureProvider<ChatRepository>(
  (ref) async => ChatRepository(await ref.watch(appDatabaseProvider.future)),
);

/// Every chat, newest first.
class ChatList extends AsyncNotifier<List<Chat>> {
  @override
  Future<List<Chat>> build() async => (await ref.watch(chatRepositoryProvider.future)).chats();

  Future<Chat> create() async {
    final repo = await ref.read(chatRepositoryProvider.future);
    final settings = await ref.read(aiSettingsProvider.future);
    final chat = await repo.createChat(
      service: settings.service.name,
      model: settings.model,
      costCap: settings.costCap,
    );
    ref.invalidateSelf();
    return chat;
  }

  Future<void> delete(int id) async {
    await (await ref.read(chatRepositoryProvider.future)).deleteChat(id);
    ref.invalidateSelf();
  }

  void changed() => ref.invalidateSelf();
}

final chatListProvider = AsyncNotifierProvider<ChatList, List<Chat>>(ChatList.new);

/// The system prompt, with Store extensions as examples once the catalogue
/// is in.
final systemPromptProvider = FutureProvider<String>((ref) async {
  List<ExtensionManifest> examples = const [];
  try {
    final catalogue = (await ref.read(catalogueProvider.future)).catalogue;
    examples = [
      for (final id in ['dev-server', 'media-presenter']) ?catalogue.byId(id),
    ];
  } on Object {
    // Examples help but aren't needed.
  }
  return systemPrompt(examples: examples);
});

/// A tool call as it streams in.
class DraftTool {
  final String name;
  final String partialJson;
  const DraftTool(this.name, this.partialJson);
}

class ChatState {
  final Chat? chat;
  final List<ChatMessage> messages;
  final Map<int, Artifact> artifacts;

  /// The reply streaming in, not saved yet.
  final String draft;
  final String thinking;
  final Map<String, DraftTool> draftTools;

  final bool busy;
  final ChatError? error;

  /// The chat reached its cost cap and waits for the user to allow more.
  final bool overCap;

  /// Why the last answer stopped, when that's worth saying.
  final StopReason? stop;

  const ChatState({
    this.chat,
    this.messages = const [],
    this.artifacts = const {},
    this.draft = '',
    this.thinking = '',
    this.draftTools = const {},
    this.busy = false,
    this.error,
    this.overCap = false,
    this.stop,
  });

  ChatState copyWith({
    Chat? chat,
    List<ChatMessage>? messages,
    Map<int, Artifact>? artifacts,
    String? draft,
    String? thinking,
    Map<String, DraftTool>? draftTools,
    bool? busy,
    ChatError? Function()? error,
    bool? overCap,
    StopReason? Function()? stop,
  }) => ChatState(
    chat: chat ?? this.chat,
    messages: messages ?? this.messages,
    artifacts: artifacts ?? this.artifacts,
    draft: draft ?? this.draft,
    thinking: thinking ?? this.thinking,
    draftTools: draftTools ?? this.draftTools,
    busy: busy ?? this.busy,
    error: error == null ? this.error : error(),
    overCap: overCap ?? this.overCap,
    stop: stop == null ? this.stop : stop(),
  );
}

/// One chat: sends messages, streams answers, runs the tools the model asks
/// for, and keeps the running cost. Everything is saved as it happens.
class ChatSession extends Notifier<ChatState> {
  /// Model turns allowed for one message of the user's, so a model stuck
  /// calling tools can't run up a bill.
  static const maxRounds = 12;

  final int chatId;
  ChatSession(this.chatId);

  StreamSubscription<ChatEvent>? _stream;
  Completer<void>? _streamDone;
  bool _cancelled = false;

  @override
  ChatState build() {
    ref.onDispose(() => _stream?.cancel());
    unawaited(_load());
    return const ChatState(busy: true);
  }

  Future<ChatRepository> get _repo => ref.read(chatRepositoryProvider.future);

  Future<void> _load() async {
    final repo = await _repo;
    final chat = await repo.chat(chatId);
    final messages = await repo.messages(chatId);
    final artifacts = await repo.artifacts(chatId: chatId);
    state = state.copyWith(
      chat: chat,
      messages: messages,
      artifacts: {for (final a in artifacts) a.id: a},
      busy: false,
    );
  }

  Future<void> _add(ChatMessage m) async {
    await (await _repo).addMessage(chatId, m);
    state = state.copyWith(messages: [...state.messages, m]);
  }

  Future<void> _saveChat(Chat c) async {
    await (await _repo).updateChat(c);
    state = state.copyWith(chat: c);
    ref.read(chatListProvider.notifier).changed();
  }

  /// Sends the user's [text] and runs the conversation until the model is done.
  Future<void> send(String text) async {
    final chat = state.chat;
    if (state.busy || chat == null || text.trim().isEmpty) return;
    // Tool calls left unanswered (an answer cut off or stopped) need results first.
    final pending = _unanswered();
    await _add(
      ChatMessage(
        role: ChatRole.user,
        parts: [
          for (final c in pending)
            ToolResultPart(
              callId: c.id,
              content: 'Not run: the answer stopped first.',
              isError: true,
            ),
          TextPart(text.trim()),
        ],
      ),
    );
    if (state.messages.where((m) => m.role == ChatRole.user).length == 1) {
      await _saveChat(chat.copyWith(title: chatTitleFrom(text)));
    }
    await _run();
  }

  List<ToolCallPart> _unanswered() {
    final last = state.messages.lastOrNull;
    if (last == null || last.role != ChatRole.assistant) return const [];
    return last.toolCalls.toList();
  }

  /// Tries the last request again after an error.
  Future<void> retry() async {
    if (state.busy || state.messages.lastOrNull?.role != ChatRole.user) return;
    await _run();
  }

  /// Lets the chat spend up to another cap's worth, and carries on.
  Future<void> allowMore() async {
    final chat = state.chat;
    if (chat == null) return;
    final step = (await ref.read(aiSettingsProvider.future)).costCap;
    await _saveChat(chat.copyWith(costCap: chat.cost + step));
    state = state.copyWith(overCap: false);
    if (state.messages.lastOrNull?.role == ChatRole.user) await _run();
  }

  /// Stops the answer streaming in. Nothing of it is kept.
  Future<void> stop() async {
    _cancelled = true;
    await _stream?.cancel();
    _stream = null;
    _streamDone?.complete();
    state = state.copyWith(draft: '', thinking: '', draftTools: const {}, busy: false);
  }

  /// Uses [service] and [model] from the next message on.
  Future<void> setModel(AiService service, String model) async {
    final chat = state.chat;
    if (chat == null) return;
    await _saveChat(chat.copyWith(service: service.name, model: model));
  }

  Future<void> _run() async {
    _cancelled = false;
    state = state.copyWith(busy: true, error: () => null, stop: () => null);
    try {
      for (var round = 0; round < maxRounds && !_cancelled; round++) {
        final chat = state.chat!;
        if (chat.cost >= chat.costCap) {
          state = state.copyWith(overCap: true);
          return;
        }
        final done = await _ask(chat);
        if (done == null) return; // stopped
        state = state.copyWith(stop: () => done.stop);
        if (done.stop == StopReason.pauseTurn) continue;
        if (done.stop != StopReason.toolUse || done.message.toolCalls.isEmpty) return;
        await _runTools(done.message.toolCalls.toList());
      }
    } on ChatError catch (e) {
      state = state.copyWith(error: () => e);
    } on Object catch (e) {
      state = state.copyWith(error: () => ChatError('Something went wrong: $e'));
    } finally {
      state = state.copyWith(busy: false, draft: '', thinking: '', draftTools: const {});
    }
  }

  /// One request to the model; saves its answer and what it cost.
  Future<ChatDone?> _ask(Chat chat) async {
    final service = AiService.values.asNameMap()[chat.service] ?? AiService.claude;
    final key = await ref.read(aiKeysProvider).read(service);
    if (key == null || key.isEmpty) {
      throw ChatError('Add your ${service.label} API key in AI settings first.');
    }
    final settings = await ref.read(aiSettingsProvider.future);
    final request = ChatRequest(
      model: chat.model,
      system: await ref.read(systemPromptProvider.future),
      messages: state.messages,
      tools: ArtifactTools.defs,
      effort: settings.effort,
    );
    final provider = ref.read(chatProviderFactory)(service, key);

    ChatDone? done;
    final finished = _streamDone = Completer<void>();
    final tools = <String, DraftTool>{};
    _stream = provider
        .send(request)
        .listen(
          (e) {
            switch (e) {
              case TextDelta(:final text):
                state = state.copyWith(draft: state.draft + text);
              case ThinkingDelta(:final text):
                state = state.copyWith(thinking: state.thinking + text);
              case ToolInputDelta(:final id, :final name, :final partialJson):
                tools[id] = DraftTool(name, partialJson);
                state = state.copyWith(draftTools: {...tools});
              case ChatDone():
                done = e;
            }
          },
          onError: (Object e) {
            if (!finished.isCompleted) finished.completeError(e);
          },
          onDone: () {
            if (!finished.isCompleted) finished.complete();
          },
          cancelOnError: true,
        );
    await finished.future;
    _stream = null;
    final answer = done;
    if (_cancelled || answer == null) return null;

    List<ModelInfo> known = const [];
    try {
      known = await ref.read(aiModelsProvider(service).future);
    } on Object {
      // Priced from the built-in list instead.
    }
    final cost = priceOf(chat.model, known).cost(answer.usage);
    await _add(answer.message);
    await _saveChat(state.chat!.copyWith(cost: state.chat!.cost + cost));
    state = state.copyWith(draft: '', thinking: '', draftTools: const {});
    return answer;
  }

  Future<void> _runTools(List<ToolCallPart> calls) async {
    final repo = await _repo;
    final tools = ArtifactTools(
      repo,
      installed: () async => {
        for (final m in await ref.read(installedExtensionsProvider.future)) m.id: m,
      },
    );
    final results = <ChatPart>[];
    for (final call in calls) {
      final out = ArtifactTools.handles(call.name)
          ? await tools.run(call, chatId: chatId)
          : ToolOutcome('There\'s no tool called ${call.name}.', isError: true);
      results.add(out.resultFor(call));
      if (out.artifactId case final id?) {
        final a = await repo.artifact(id);
        if (a != null) state = state.copyWith(artifacts: {...state.artifacts, id: a});
      }
    }
    await _add(ChatMessage(role: ChatRole.user, parts: results));
  }

  /// Saves the user's undo of an artifact.
  Future<void> undoArtifact(Artifact a) async {
    final back = await (await _repo).undoArtifact(a);
    if (back != null) state = state.copyWith(artifacts: {...state.artifacts, back.id: back});
  }
}

final chatSessionProvider = NotifierProvider.autoDispose.family<ChatSession, ChatState, int>(
  ChatSession.new,
);
