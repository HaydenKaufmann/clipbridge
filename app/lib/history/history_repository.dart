import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../crypto/key_store.dart';
import 'clip_entry.dart';

/// Clipboard history in SQLite, with an FTS5 index for search. On the phone
/// the database is encrypted with SQLCipher; see [openEncrypted].
class HistoryRepository {
  /// Oldest unpinned entries beyond this are pruned.
  static const maxUnpinned = 1000;

  /// The encrypted database. It will hold the library too, hence the name.
  static const fileName = 'clipbridge.db';

  /// The unencrypted database from before encryption at rest; imported once, then deleted.
  static const legacyFileName = 'history.db';

  final Database _db;

  HistoryRepository._(this._db);

  /// Opens the app's database, encrypted with a key that lives in the
  /// Keychain on this device only.
  static Future<HistoryRepository> openEncrypted(KeyStore keys) async {
    final dir = await databaseFactory.getDatabasesPath();
    final dbPath = p.join(dir, fileName);
    var key = await keys.databaseKey();
    if (key == null) {
      // The key never leaves this phone, so a database restored from a backup
      // onto another phone can't be read. Start a fresh one.
      if (await databaseFactory.databaseExists(dbPath)) {
        await databaseFactory.deleteDatabase(dbPath);
      }
      key = await keys.createDatabaseKey();
    }
    return open(path: dbPath, password: rawKey(key), legacyPath: p.join(dir, legacyFileName));
  }

  /// SQLCipher's raw-key form: the key is used as is, skipping the slow
  /// passphrase derivation (it's already 256 random bits).
  static String rawKey(List<int> key) =>
      "x'${key.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}'";

  /// Opens (or creates) the database at [path], keyed with [password] if given,
  /// and imports an unencrypted database found at [legacyPath].
  static Future<HistoryRepository> open({
    DatabaseFactory? factory,
    String? path,
    String? password,
    String? legacyPath,
  }) async {
    final f = factory ?? databaseFactory;
    final dbPath = path ?? p.join(await f.getDatabasesPath(), fileName);
    final db = await f.openDatabase(
      dbPath,
      options: SqlCipherOpenDatabaseOptions(version: 1, onCreate: _create, password: password),
    );
    final repo = HistoryRepository._(db);
    if (legacyPath != null && await f.databaseExists(legacyPath)) {
      try {
        await repo._importLegacy(f, legacyPath);
      } on Object catch (e) {
        // Don't lose the app's history over a bad old file; try again next launch.
        debugPrint('Importing $legacyPath failed: $e');
      }
    }
    return repo;
  }

  /// Copies every entry from the old unencrypted database, then deletes it.
  /// If anything fails the old file stays, and the import runs again next launch.
  Future<void> _importLegacy(DatabaseFactory f, String legacyPath) async {
    final legacy = await f.openDatabase(
      legacyPath,
      options: SqlCipherOpenDatabaseOptions(readOnly: true, singleInstance: false),
    );
    final List<Map<String, Object?>> rows;
    try {
      rows = await legacy.query('clips');
    } finally {
      await legacy.close();
    }
    await _db.transaction((txn) async {
      final batch = txn.batch();
      for (final r in rows) {
        batch.rawInsert(
          '''
          INSERT INTO clips(text, created_at, last_used_at, send_count, pinned)
          VALUES (?, ?, ?, ?, ?)
          ON CONFLICT(text) DO NOTHING
        ''',
          [r['text'], r['created_at'], r['last_used_at'], r['send_count'], r['pinned']],
        );
      }
      await batch.commit(noResult: true);
    });
    await f.deleteDatabase(legacyPath);
  }

  static Future<void> _create(Database db, int version) async {
    final batch = db.batch()
      ..execute('''
        CREATE TABLE clips(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          text TEXT NOT NULL UNIQUE,
          created_at INTEGER NOT NULL,
          last_used_at INTEGER NOT NULL,
          send_count INTEGER NOT NULL DEFAULT 0,
          pinned INTEGER NOT NULL DEFAULT 0
        )''')
      ..execute('CREATE INDEX clips_order ON clips(pinned DESC, last_used_at DESC)')
      // External-content FTS table kept in sync by triggers.
      ..execute('''
        CREATE VIRTUAL TABLE clips_fts USING fts5(
          text, content='clips', content_rowid='id',
          tokenize='unicode61 remove_diacritics 2'
        )''')
      ..execute('''
        CREATE TRIGGER clips_ai AFTER INSERT ON clips BEGIN
          INSERT INTO clips_fts(rowid, text) VALUES (new.id, new.text);
        END''')
      ..execute('''
        CREATE TRIGGER clips_ad AFTER DELETE ON clips BEGIN
          INSERT INTO clips_fts(clips_fts, rowid, text) VALUES ('delete', old.id, old.text);
        END''')
      ..execute('''
        CREATE TRIGGER clips_au AFTER UPDATE OF text ON clips BEGIN
          INSERT INTO clips_fts(clips_fts, rowid, text) VALUES ('delete', old.id, old.text);
          INSERT INTO clips_fts(rowid, text) VALUES (new.id, new.text);
        END''');
    await batch.commit(noResult: true);
  }

  Future<void> close() => _db.close();

  /// Adds [text] or, if it's already in history, moves it to the top.
  Future<ClipEntry> record(String text, {bool sent = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.rawInsert(
      '''
      INSERT INTO clips(text, created_at, last_used_at, send_count)
      VALUES (?, ?, ?, ?)
      ON CONFLICT(text) DO UPDATE SET
        last_used_at = excluded.last_used_at,
        send_count = send_count + excluded.send_count
    ''',
      [text, now, now, sent ? 1 : 0],
    );
    await _prune();
    final rows = await _db.query('clips', where: 'text = ?', whereArgs: [text]);
    return ClipEntry.fromRow(rows.single);
  }

  Future<void> markSent(int id) => _db.rawUpdate(
    'UPDATE clips SET send_count = send_count + 1, last_used_at = ? WHERE id = ?',
    [DateTime.now().millisecondsSinceEpoch, id],
  );

  Future<void> setPinned(int id, bool pinned) =>
      _db.update('clips', {'pinned': pinned ? 1 : 0}, where: 'id = ?', whereArgs: [id]);

  Future<void> delete(int id) => _db.delete('clips', where: 'id = ?', whereArgs: [id]);

  Future<void> clearUnpinned() => _db.delete('clips', where: 'pinned = 0');

  /// Pinned entries first, then most recently used. A non-empty [query] matches
  /// words starting with each search term ("pass" finds "password").
  Future<List<ClipEntry>> list({String query = '', int limit = 300}) async {
    final match = ftsQuery(query);
    final List<Map<String, Object?>> rows;
    if (match == null) {
      rows = await _db.query('clips', orderBy: 'pinned DESC, last_used_at DESC', limit: limit);
    } else {
      rows = await _db.rawQuery(
        '''
        SELECT clips.* FROM clips
        JOIN clips_fts ON clips_fts.rowid = clips.id
        WHERE clips_fts MATCH ?
        ORDER BY clips.pinned DESC, clips.last_used_at DESC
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
        DELETE FROM clips WHERE pinned = 0 AND id NOT IN (
          SELECT id FROM clips WHERE pinned = 0 ORDER BY last_used_at DESC LIMIT ?
        )''',
    [maxUnpinned],
  );
}
