import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import '../library/library_item.dart';
import '../library/library_repository.dart';
import '../library/macro_runner.dart';
import 'dongle_controller.dart';
import 'history_controller.dart';

final libraryRepositoryProvider = FutureProvider<LibraryRepository>(
  (ref) async => LibraryRepository(await ref.watch(appDatabaseProvider.future)),
);

final librarySearchProvider = NotifierProvider<LibrarySearch, String>(LibrarySearch.new);

class LibrarySearch extends Notifier<String> {
  @override
  String build() => '';

  void set(String query) => state = query;
}

class LibraryState {
  final List<Category> categories;
  final List<LibraryItem> items;

  const LibraryState({required this.categories, required this.items});

  Category category(int id) => categories.firstWhere(
    (c) => c.id == id,
    orElse: () => categories.firstWhere((c) => c.id == Category.unsortedId),
  );
}

final libraryProvider = AsyncNotifierProvider<LibraryController, LibraryState>(
  LibraryController.new,
);

/// Categories and items (filtered by the library search box), and the actions on them.
class LibraryController extends AsyncNotifier<LibraryState> {
  @override
  Future<LibraryState> build() async {
    final repo = await ref.watch(libraryRepositoryProvider.future);
    final query = ref.watch(librarySearchProvider);
    return LibraryState(
      categories: await repo.categories(),
      items: await repo.items(query: query),
    );
  }

  Future<LibraryRepository> get _repo => ref.read(libraryRepositoryProvider.future);

  /// Sends a text item, or plays a shortcut or macro on the computer.
  /// Library sends don't go into history.
  Future<void> run(LibraryItem item) async {
    final dongle = ref.read(dongleProvider.notifier);
    if (!ref.read(dongleProvider).canSend) {
      throw StateError('Not connected to a paired dongle.');
    }
    // Older firmware rejects a whole batch that has a media key in it.
    if (MacroRunner.usesMediaKeys(item.steps) && !ref.read(dongleProvider).canSendMediaKeys) {
      throw StateError(
        'This macro uses media keys, which need newer dongle firmware. Update it from Dongles.',
      );
    }
    await MacroRunner(sendText: dongle.send, sendInput: dongle.sendInput).run(item);
    if (item.id case final id?) await (await _repo).markUsed(id);
    ref.invalidateSelf();
  }

  Future<LibraryItem> save(LibraryItem item) async {
    final saved = await (await _repo).save(item);
    ref.invalidateSelf();
    return saved;
  }

  Future<void> delete(LibraryItem item) async {
    if (item.id case final id?) await (await _repo).delete(id);
    ref.invalidateSelf();
  }

  /// Puts a deleted item back (for the snackbar's Undo).
  Future<void> restore(LibraryItem item) async {
    await (await _repo).save(
      LibraryItem(
        categoryId: item.categoryId,
        name: item.name,
        kind: item.kind,
        steps: item.steps,
        notes: item.notes,
        lastUsedAt: item.lastUsedAt,
        useCount: item.useCount,
      ),
    );
    ref.invalidateSelf();
  }

  Future<Category> addCategory(String name, {bool sensitive = false}) async {
    final c = await (await _repo).addCategory(name, sensitive: sensitive);
    ref.invalidateSelf();
    return c;
  }

  Future<void> updateCategory(Category c) async {
    await (await _repo).updateCategory(c);
    ref.invalidateSelf();
  }

  Future<void> deleteCategory(Category c) async {
    await (await _repo).deleteCategory(c.id);
    ref.read(unlockedCategoriesProvider.notifier).lock(c.id);
    ref.invalidateSelf();
  }
}

/// Sensitive categories unlocked since the app was last in the foreground.
final unlockedCategoriesProvider = NotifierProvider<UnlockedCategories, Set<int>>(
  UnlockedCategories.new,
);

class UnlockedCategories extends Notifier<Set<int>> {
  @override
  Set<int> build() => const {};

  bool isOpen(Category c) => !c.sensitive || state.contains(c.id);

  /// Asks for Face ID (or the passcode) and unlocks [c] if it succeeds.
  Future<bool> unlock(Category c) async {
    if (isOpen(c)) return true;
    final ok = await ref.read(deviceAuthProvider).confirm('Unlock ${c.name}');
    if (ok) state = {...state, c.id};
    return ok;
  }

  /// Opens [id] without asking, e.g. a category the user just created.
  void markOpen(int id) => state = {...state, id};

  void lock(int id) => state = {...state}..remove(id);

  void lockAll() => state = const {};
}

final deviceAuthProvider = Provider<DeviceAuth>((ref) => DeviceAuth());

/// Face ID / Touch ID, falling back to the device passcode.
class DeviceAuth {
  final _auth = LocalAuthentication();

  /// True if the user confirmed. A phone with no passcode at all has nothing
  /// to lock with, so it's let through.
  Future<bool> confirm(String reason) async {
    try {
      if (!await _auth.isDeviceSupported()) return true;
      return await _auth.authenticate(localizedReason: reason);
    } on LocalAuthException catch (e) {
      debugPrint('Device auth failed: ${e.code} ${e.description}');
      return false;
    } on PlatformException catch (e) {
      debugPrint('Device auth failed: ${e.code} ${e.message}');
      return false;
    }
  }
}
