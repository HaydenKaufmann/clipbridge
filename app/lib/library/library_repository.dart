import 'package:sqflite_sqlcipher/sqflite.dart';

import '../history/history_repository.dart';
import 'library_item.dart';
import 'macro_step.dart';

/// Library categories and items, in the app database (see AppDatabase).
class LibraryRepository {
  final Database _db;

  LibraryRepository(this._db);

  /// Unsorted first, then alphabetical.
  Future<List<Category>> categories() async {
    final rows = await _db.query(
      'categories',
      orderBy: 'id = ${Category.unsortedId} DESC, name COLLATE NOCASE',
    );
    return rows.map(Category.fromRow).toList();
  }

  /// Throws if a category with that name (ignoring case) exists.
  Future<Category> addCategory(String name, {bool sensitive = false}) async {
    final id = await _db.insert('categories', {
      'name': name.trim(),
      'sensitive': sensitive ? 1 : 0,
    }, conflictAlgorithm: ConflictAlgorithm.abort);
    return Category(id: id, name: name.trim(), sensitive: sensitive);
  }

  Future<void> updateCategory(Category c) => _db.update(
    'categories',
    {'name': c.name.trim(), 'sensitive': c.sensitive ? 1 : 0},
    where: 'id = ?',
    whereArgs: [c.id],
  );

  /// Deletes a category; its items move to Unsorted, which can't be deleted.
  Future<void> deleteCategory(int id) async {
    if (id == Category.unsortedId) throw ArgumentError('Unsorted can\'t be deleted');
    await _db.transaction((txn) async {
      await txn.update(
        'library_items',
        {'category_id': Category.unsortedId},
        where: 'category_id = ?',
        whereArgs: [id],
      );
      await txn.delete('categories', where: 'id = ?', whereArgs: [id]);
    });
  }

  /// Items by category, then name. A non-empty [query] matches word prefixes
  /// in names, notes and typed text.
  Future<List<LibraryItem>> items({String query = ''}) async {
    final match = HistoryRepository.ftsQuery(query);
    final List<Map<String, Object?>> rows;
    if (match == null) {
      rows = await _db.query('library_items', orderBy: 'category_id, name COLLATE NOCASE');
    } else {
      rows = await _db.rawQuery(
        '''
        SELECT library_items.* FROM library_items
        JOIN library_fts ON library_fts.rowid = library_items.id
        WHERE library_fts MATCH ?
        ORDER BY library_items.category_id, library_items.name COLLATE NOCASE
      ''',
        [match],
      );
    }
    return rows.map(LibraryItem.fromRow).toList();
  }

  /// Inserts a new item or updates an existing one; returns it with its id.
  Future<LibraryItem> save(LibraryItem item) async {
    final values = {
      'category_id': item.categoryId,
      'name': item.name.trim(),
      'kind': item.kind.name,
      'steps': MacroStep.encodeAll(item.steps),
      'notes': item.notes.trim(),
      'search_text': item.searchText,
    };
    if (item.id case final id?) {
      await _db.update('library_items', values, where: 'id = ?', whereArgs: [id]);
      return item;
    }
    final id = await _db.insert('library_items', {
      ...values,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'last_used_at': item.lastUsedAt?.millisecondsSinceEpoch,
      'use_count': item.useCount,
    });
    final rows = await _db.query('library_items', where: 'id = ?', whereArgs: [id]);
    return LibraryItem.fromRow(rows.single);
  }

  Future<void> delete(int id) => _db.delete('library_items', where: 'id = ?', whereArgs: [id]);

  Future<void> markUsed(int id) => _db.rawUpdate(
    'UPDATE library_items SET use_count = use_count + 1, last_used_at = ? WHERE id = ?',
    [DateTime.now().millisecondsSinceEpoch, id],
  );
}
