import 'package:sqflite_sqlcipher/sqflite.dart';

import 'clip_entry.dart';

/// Clipboard history, with an FTS5 index for search. The table lives in the
/// app database (see AppDatabase).
class HistoryRepository {
  /// Oldest entries beyond this are pruned. (Things worth keeping go in the library.)
  static const maxEntries = 1000;

  final Database _db;

  HistoryRepository(this._db);

  /// Adds [text] or, if it's already in history, moves it to the top.
  /// [fromComputer] marks text fetched from the computer; the latest use decides.
  Future<ClipEntry> record(String text, {bool sent = false, bool fromComputer = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.rawInsert(
      '''
      INSERT INTO clips(text, created_at, last_used_at, send_count, from_computer)
      VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(text) DO UPDATE SET
        last_used_at = excluded.last_used_at,
        send_count = send_count + excluded.send_count,
        from_computer = excluded.from_computer
    ''',
      [text, now, now, sent ? 1 : 0, fromComputer ? 1 : 0],
    );
    await _prune();
    final rows = await _db.query('clips', where: 'text = ?', whereArgs: [text]);
    return ClipEntry.fromRow(rows.single);
  }

  Future<void> markSent(int id) => _db.rawUpdate(
    'UPDATE clips SET send_count = send_count + 1, last_used_at = ? WHERE id = ?',
    [DateTime.now().millisecondsSinceEpoch, id],
  );

  Future<void> delete(int id) => _db.delete('clips', where: 'id = ?', whereArgs: [id]);

  Future<void> clear() => _db.delete('clips');

  /// Most recently used first. A non-empty [query] matches
  /// words starting with each search term ("pass" finds "password").
  Future<List<ClipEntry>> list({String query = '', int limit = 300}) async {
    final match = ftsQuery(query);
    final List<Map<String, Object?>> rows;
    if (match == null) {
      rows = await _db.query('clips', orderBy: 'last_used_at DESC', limit: limit);
    } else {
      rows = await _db.rawQuery(
        '''
        SELECT clips.* FROM clips
        JOIN clips_fts ON clips_fts.rowid = clips.id
        WHERE clips_fts MATCH ?
        ORDER BY clips.last_used_at DESC
        LIMIT ?
      ''',
        [match, limit],
      );
    }
    return rows.map(ClipEntry.fromRow).toList();
  }

  /// Builds an FTS5 MATCH expression: every term quoted and prefix-matched.
  /// Returns null when there is nothing to search for.
  static String? ftsQuery(String query) {
    final terms = query
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), ''))
        .where((t) => t.isNotEmpty)
        .map((t) => '"$t"*')
        .toList();
    return terms.isEmpty ? null : terms.join(' ');
  }

  Future<void> _prune() => _db.rawDelete(
    '''
        DELETE FROM clips WHERE id NOT IN (
          SELECT id FROM clips ORDER BY last_used_at DESC LIMIT ?
        )''',
    [maxEntries],
  );
}
