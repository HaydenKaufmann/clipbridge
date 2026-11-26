import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the user chose at the end of the welcome.
enum WelcomeAction { pair, agent, chat, home }

/// Whether the welcome has been seen. Everyone sees it once, existing users
/// included; Settings can replay it.
class WelcomeController extends AsyncNotifier<bool> {
  static const seenKey = 'welcome_seen_v1';

  @override
  Future<bool> build() async => (await SharedPreferences.getInstance()).getBool(seenKey) ?? false;

  Future<void> finish() async {
    state = const AsyncData(true);
    await (await SharedPreferences.getInstance()).setBool(seenKey, true);
  }
}

final welcomeProvider = AsyncNotifierProvider<WelcomeController, bool>(WelcomeController.new);

/// One-off hints, each shown the first time its screen opens.
abstract final class Hints {
  static const chat = 'chat';
  static const store = 'store';
  static const computerSetup = 'computer-setup';
  static const editHome = 'edit-home';

  static const all = [chat, store, computerSetup, editHome];
}

/// The ids of hints already dismissed.
class HintsSeen extends AsyncNotifier<Set<String>> {
  static const prefsKey = 'hints_seen_v1';

  @override
  Future<Set<String>> build() async => {
    ...?(await SharedPreferences.getInstance()).getStringList(prefsKey),
  };

  Future<void> dismiss(String id) async {
    final next = {...(state.value ?? const <String>{}), id};
    state = AsyncData(next);
    await (await SharedPreferences.getInstance()).setStringList(prefsKey, next.toList());
  }

  /// Shows every hint again (after replaying the welcome).
  Future<void> reset() async {
    state = const AsyncData({});
    unawaited((await SharedPreferences.getInstance()).remove(prefsKey));
  }
}

final hintsSeenProvider = AsyncNotifierProvider<HintsSeen, Set<String>>(HintsSeen.new);
