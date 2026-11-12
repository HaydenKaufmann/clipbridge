import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sqflite_sqlcipher/sqflite.dart';

import '../data/app_database.dart';
import '../history/clip_entry.dart';
import '../history/history_repository.dart';
import 'dongle_controller.dart';

/// The encrypted app database, shared by history and the library.
final appDatabaseProvider = FutureProvider<Database>((ref) async {
  final db = await AppDatabase.openEncrypted(ref.read(keyStoreProvider));
  ref.onDispose(db.close);
  return db;
});

final historyRepositoryProvider = FutureProvider<HistoryRepository>(
  (ref) async => HistoryRepository(await ref.watch(appDatabaseProvider.future)),
);

final searchQueryProvider = NotifierProvider<SearchQuery, String>(SearchQuery.new);

class SearchQuery extends Notifier<String> {
  @override
  String build() => '';

  void set(String query) => state = query;
}

final historyProvider = AsyncNotifierProvider<HistoryController, List<ClipEntry>>(
  HistoryController.new,
);

/// The visible history list (filtered by the search box) and the actions on it.
class HistoryController extends AsyncNotifier<List<ClipEntry>> {
  @override
  Future<List<ClipEntry>> build() async {
    final repo = await ref.watch(historyRepositoryProvider.future);
    return repo.list(query: ref.watch(searchQueryProvider));
  }

  Future<HistoryRepository> get _repo => ref.read(historyRepositoryProvider.future);

  /// Saves [text] to history, then sends it. History keeps it even if sending
  /// fails, so it can be resent once the dongle is back.
  Future<void> send(String text) async {
    final repo = await _repo;
    final entry = await repo.record(text);
    try {
      await ref.read(dongleProvider.notifier).send(text);
      await repo.markSent(entry.id);
    } finally {
      ref.invalidateSelf();
    }
  }

  /// Records text sent from outside the app, when the user asks to keep it.
  Future<void> keep(String text, {required bool sent}) async {
    await (await _repo).record(text, sent: sent);
    ref.invalidateSelf();
  }

  /// Records text fetched from the computer's clipboard.
  Future<void> addFromComputer(String text) async {
    await (await _repo).record(text, fromComputer: true);
    ref.invalidateSelf();
  }

  Future<void> delete(ClipEntry e) async {
    await (await _repo).delete(e.id);
    ref.invalidateSelf();
  }

  /// Puts a deleted entry back (for the snackbar's Undo).
  Future<void> restore(ClipEntry e) async {
    await (await _repo).record(e.text);
    ref.invalidateSelf();
  }

  Future<void> clear() async {
    await (await _repo).clear();
    ref.invalidateSelf();
  }
}
