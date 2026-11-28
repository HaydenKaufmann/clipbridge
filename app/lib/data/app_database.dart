import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../crypto/key_store.dart';
import '../library/library_item.dart';
import '../library/macro_step.dart';

/// The app's one SQLite database: history, the library and the user's
/// layouts. On the phone it is encrypted with SQLCipher; see [openEncrypted].
///
/// Schema versions: 1 = history, 2 = adds the library, 3 = marks history from
/// the computer, 4 = adds layouts and which dongle uses which, 5 = adds AI
/// chats and the artifacts they make.
class AppDatabase {
  static const fileName = 'clipbridge.db';
  static const version = 5;

  /// The unencrypted database from before encryption at rest; imported once, then deleted.
  static const legacyFileName = 'history.db';

  /// Opens the app's database, encrypted with a key that lives in the
  /// Keychain on this device only.
  static Future<Database> openEncrypted(KeyStore keys) async {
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

  /// Opens (or creates and upgrades) the database at [path], keyed with
  /// [password] if given, and imports an unencrypted history found at [legacyPath].
  static Future<Database> open({
    DatabaseFactory? factory,
    required String path,
    String? password,
    String? legacyPath,
  }) async {
    final f = factory ?? databaseFactory;
    final db = await f.openDatabase(
      path,
      options: SqlCipherOpenDatabaseOptions(
        version: version,
        onCreate: (db, _) async {
          await _createHistory(db);
          await _createLibrary(db);
          await _createLayouts(db);
          await _createChats(db);
        },
        onUpgrade: (db, from, _) async {
          if (from < 2) await _createLibrary(db);
          if (from < 3) {
            await db.execute(
              'ALTER TABLE clips ADD COLUMN from_computer INTEGER NOT NULL DEFAULT 0',
            );
          }
          if (from < 4) await _createLayouts(db);
          if (from < 5) await _createChats(db);
        },
        password: password,
      ),
    );
    if (legacyPath != null && await f.databaseExists(legacyPath)) {
      try {
        await _importLegacy(db, f, legacyPath);
      } on Object catch (e) {
        // Don't lose the app's history over a bad old file; try again next launch.
        debugPrint('Importing $legacyPath failed: $e');
      }
    }
    await _movePinsToLibrary(db);
    return db;
  }

  /// Copies every entry from the old unencrypted database, then deletes it.
  /// If anything fails the old file stays, and the import runs again next launch.
  static Future<void> _importLegacy(Database db, DatabaseFactory f, String legacyPath) async {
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
    await db.transaction((txn) async {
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

  /// Pinned history entries became library items in Unsorted. Runs on every
  /// open, so pins brought in by the legacy import move too.
  static Future<void> _movePinsToLibrary(Database db) async {
    final pinned = await db.query('clips', where: 'pinned = 1', orderBy: 'last_used_at DESC');
    if (pinned.isEmpty) return;
    await db.transaction((txn) async {
      for (final r in pinned) {
        final item = LibraryItem.text(r['text'] as String);
        await txn.insert('library_items', {
          'category_id': Category.unsortedId,
          'name': item.name,
          'kind': item.kind.name,
          'steps': MacroStep.encodeAll(item.steps),
          'notes': '',
          'search_text': item.searchText,
          'created_at': r['created_at'],
          'last_used_at': r['last_used_at'],
          'use_count': r['send_count'],
        });
      }
      await txn.update('clips', {'pinned': 0}, where: 'pinned = 1');
    });
  }

  static Future<void> _createHistory(Database db) async {
    final batch = db.batch()
      ..execute('''
        CREATE TABLE clips(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          text TEXT NOT NULL UNIQUE,
          created_at INTEGER NOT NULL,
          last_used_at INTEGER NOT NULL,
          send_count INTEGER NOT NULL DEFAULT 0,
          pinned INTEGER NOT NULL DEFAULT 0, -- from schema 1; pins now move to the library
          from_computer INTEGER NOT NULL DEFAULT 0 -- fetched from the computer, not sent to it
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

  static Future<void> _createLibrary(Database db) async {
    final batch = db.batch()
      ..execute('''
        CREATE TABLE categories(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE COLLATE NOCASE,
          sensitive INTEGER NOT NULL DEFAULT 0
        )''')
      ..insert('categories', {'id': Category.unsortedId, 'name': 'Unsorted'})
      // steps: JSON list of MacroStep. search_text: name, notes and typed text.
      ..execute('''
        CREATE TABLE library_items(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          category_id INTEGER NOT NULL REFERENCES categories(id),
          name TEXT NOT NULL,
          kind TEXT NOT NULL,
          steps TEXT NOT NULL,
          notes TEXT NOT NULL DEFAULT '',
          search_text TEXT NOT NULL,
          created_at INTEGER NOT NULL,
          last_used_at INTEGER,
          use_count INTEGER NOT NULL DEFAULT 0
        )''')
      ..execute('CREATE INDEX library_by_category ON library_items(category_id, name)')
      ..execute('''
        CREATE VIRTUAL TABLE library_fts USING fts5(
          search_text, content='library_items', content_rowid='id',
          tokenize='unicode61 remove_diacritics 2'
        )''')
      ..execute('''
        CREATE TRIGGER library_ai AFTER INSERT ON library_items BEGIN
          INSERT INTO library_fts(rowid, search_text) VALUES (new.id, new.search_text);
        END''')
      ..execute('''
        CREATE TRIGGER library_ad AFTER DELETE ON library_items BEGIN
          INSERT INTO library_fts(library_fts, rowid, search_text)
            VALUES ('delete', old.id, old.search_text);
        END''')
      ..execute('''
        CREATE TRIGGER library_au AFTER UPDATE OF search_text ON library_items BEGIN
          INSERT INTO library_fts(library_fts, rowid, search_text)
            VALUES ('delete', old.id, old.search_text);
          INSERT INTO library_fts(rowid, search_text) VALUES (new.id, new.search_text);
        END''');
    await batch.commit(noResult: true);
  }

  /// Layouts are created empty; the app adds the Classic one on first use
  /// (it comes from an asset, which this layer doesn't load).
  static Future<void> _createChats(Database db) async {
    final batch = db.batch()
      // One AI conversation. cost is its running total in dollars; cost_cap is
      // where it next asks before going on.
      ..execute('''
        CREATE TABLE chats(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          title TEXT NOT NULL,
          service TEXT NOT NULL,
          model TEXT NOT NULL,
          cost REAL NOT NULL DEFAULT 0,
          cost_cap REAL NOT NULL,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )''')
      // doc: a ChatMessage as JSON (lib/ai/chat_models.dart), in order by seq.
      ..execute('''
        CREATE TABLE chat_messages(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          chat_id INTEGER NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
          seq INTEGER NOT NULL,
          doc TEXT NOT NULL
        )''')
      ..execute('CREATE INDEX chat_messages_order ON chat_messages(chat_id, seq)')
      // Something the AI made (lib/ai/artifacts.dart). Kept when its chat is
      // deleted; content is the current version, history the earlier ones (JSON list).
      ..execute('''
        CREATE TABLE artifacts(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          chat_id INTEGER,
          kind TEXT NOT NULL,
          title TEXT NOT NULL,
          content TEXT NOT NULL,
          version INTEGER NOT NULL DEFAULT 1,
          history TEXT NOT NULL DEFAULT '[]',
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )''');
    await batch.commit(noResult: true);
  }

  static Future<void> _createLayouts(Database db) async {
    final batch = db.batch()
      // doc: the layout as JSON (lib/workspace/model.dart), format: its version.
      // name mirrors doc's name for listing. Exactly one row has is_default = 1
      // once any exist; LayoutRepository keeps it that way.
      ..execute('''
        CREATE TABLE layouts(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          is_default INTEGER NOT NULL DEFAULT 0,
          format INTEGER NOT NULL,
          doc TEXT NOT NULL,
          updated_at INTEGER NOT NULL
        )''')
      // Which layout a dongle (KnownDongle.id) uses; no row means the default.
      // Rows for a deleted layout are removed with it, in LayoutRepository.
      ..execute('''
        CREATE TABLE dongle_layouts(
          dongle_id TEXT PRIMARY KEY,
          layout_id INTEGER NOT NULL REFERENCES layouts(id)
        )''');
    await batch.commit(noResult: true);
  }
}
