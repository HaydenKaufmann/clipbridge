import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:clipbridge/data/app_database.dart';
import 'package:clipbridge/history/history_repository.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/library/library_repository.dart';
import 'package:clipbridge/library/macro_step.dart';

/// A database as schema 1 left it: history only, pins in the clips table.
Future<void> _makeSchema1(String path, List<(String, int, bool)> rows) async {
  final db = await databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: 1,
      onCreate: (db, _) => db.execute('''
        CREATE TABLE clips(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          text TEXT NOT NULL UNIQUE,
          created_at INTEGER NOT NULL,
          last_used_at INTEGER NOT NULL,
          send_count INTEGER NOT NULL DEFAULT 0,
          pinned INTEGER NOT NULL DEFAULT 0
        )'''),
    ),
  );
  for (final (i, (text, sends, pinned)) in rows.indexed) {
    await db.insert('clips', {
      'text': text,
      'created_at': 1000 + i,
      'last_used_at': 2000 + i,
      'send_count': sends,
      'pinned': pinned ? 1 : 0,
    });
  }
  await db.close();
}

void main() {
  sqfliteFfiInit();
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('cb_db'));
  tearDown(() => dir.delete(recursive: true));

  group('importing the old unencrypted history', () {
    test('copies every entry, moves pins to the library, then deletes the old file', () async {
      final legacyPath = '${dir.path}/history.db';
      await _makeSchema1(legacyPath, [
        ('git push origin main', 6, true),
        ('ssh pi@raspberrypi.local', 2, false),
      ]);

      final db = await AppDatabase.open(
        factory: databaseFactoryFfi,
        path: '${dir.path}/clipbridge.db',
        legacyPath: legacyPath,
      );
      addTearDown(db.close);

      final history = await HistoryRepository(db).list();
      expect(history.map((e) => (e.text, e.sendCount, e.lastUsedAt.millisecondsSinceEpoch)), [
        ('ssh pi@raspberrypi.local', 2, 2001),
        ('git push origin main', 6, 2000),
      ]);
      expect((await HistoryRepository(db).list(query: 'raspberry')).single.text, contains('pi@'));

      final pinned = (await LibraryRepository(db).items()).single;
      expect(pinned.text, 'git push origin main');
      expect(pinned.categoryId, Category.unsortedId);
      expect(pinned.useCount, 6);
      expect(File(legacyPath).existsSync(), isFalse);
    });

    test('a broken old file is kept for next time, and the app still opens', () async {
      final legacyPath = '${dir.path}/history.db';
      File(legacyPath).writeAsStringSync('not a database');

      final db = await AppDatabase.open(
        factory: databaseFactoryFfi,
        path: '${dir.path}/clipbridge.db',
        legacyPath: legacyPath,
      );
      addTearDown(db.close);

      expect(await HistoryRepository(db).list(), isEmpty);
      expect(File(legacyPath).existsSync(), isTrue);
    });
  });

  test('upgrading a schema-1 database adds the library and turns pins into items', () async {
    final path = '${dir.path}/clipbridge.db';
    await _makeSchema1(path, [('kubectl get pods -A', 3, true), ('just text', 1, false)]);

    final db = await AppDatabase.open(factory: databaseFactoryFfi, path: path);
    addTearDown(db.close);

    final library = LibraryRepository(db);
    expect((await library.categories()).single.name, 'Unsorted');
    final item = (await library.items()).single;
    expect((item.name, item.kind), ('kubectl get pods -A', LibraryKind.text));
    expect(item.steps, [const TextStep('kubectl get pods -A')]);
    // The pin is gone from history, but the entry stays there.
    expect(
      (await HistoryRepository(db).list()).map((e) => e.text),
      contains('kubectl get pods -A'),
    );
    expect(await db.query('clips', where: 'pinned = 1'), isEmpty);
    // Schema 3 adds the from-computer mark; old rows weren't fetched.
    expect((await HistoryRepository(db).list()).every((e) => !e.fromComputer), isTrue);
  });

  test('reopening doesn\'t move the same pins twice', () async {
    final path = '${dir.path}/clipbridge.db';
    await _makeSchema1(path, [('once', 1, true)]);
    await (await AppDatabase.open(factory: databaseFactoryFfi, path: path)).close();
    final db = await AppDatabase.open(factory: databaseFactoryFfi, path: path);
    addTearDown(db.close);
    expect(await LibraryRepository(db).items(), hasLength(1));
  });

  test('the database key is passed to SQLCipher as a raw key', () {
    expect(AppDatabase.rawKey([0x00, 0x0f, 0xab]), "x'000fab'");
  });
}
