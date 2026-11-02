import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../history/clip_entry.dart';
import '../history/history_repository.dart';
import 'dongle_controller.dart';

final historyRepositoryProvider = FutureProvider<HistoryRepository>((ref) async {
  final repo = await HistoryRepository.openEncrypted(ref.read(keyStoreProvider));
  ref.onDispose(repo.close);
  return repo;
});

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

  Future<void> setPinned(ClipEntry e, bool pinned) async {
    await (await _repo).setPinned(e.id, pinned);
    ref.invalidateSelf();
  }

  Future<void> delete(ClipEntry e) async {
    await (await _repo).delete(e.id);
    ref.invalidateSelf();
  }

  /// Puts a deleted entry back (for the snackbar's Undo).
  Future<void> restore(ClipEntry e) async {
    final repo = await _repo;
    final restored = await repo.record(e.text);
    if (e.pinned) await repo.setPinned(restored.id, true);
    ref.invalidateSelf();
  }

  Future<void> clearUnpinned() async {
    await (await _repo).clearUnpinned();
    ref.invalidateSelf();
  }
}
