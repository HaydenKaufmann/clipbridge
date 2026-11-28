import 'package:clipbridge/ai/ai_settings.dart';
import 'package:clipbridge/ai/chat_controller.dart';
import 'package:clipbridge/ai/chat_repository.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

/// The Chat app with no keys and no chats, without the database or Keychain.
List<Override> offlineChat({Set<AiService> keys = const {}}) => [
  savedKeysProvider.overrideWith((_) async => keys),
  chatListProvider.overrideWith(_NoChats.new),
];

class _NoChats extends ChatList {
  @override
  Future<List<Chat>> build() async => const [];
}
