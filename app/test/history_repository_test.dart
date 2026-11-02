import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:clipbridge/data/app_database.dart';
import 'package:clipbridge/history/history_repository.dart';

void main() {
  sqfliteFfiInit();
  late Database db;
  late HistoryRepository repo;

  setUp(() async {
    db = await AppDatabase.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    repo = HistoryRepository(db);
  });

  tearDown(() => db.close());

  test('recording the same text again moves it to the top instead of duplicating', () async {
    await repo.record('first');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    await repo.record('second');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    final again = await repo.record('first', sent: true);

    final all = await repo.list();
    expect(all.map((e) => e.text), ['first', 'second']);
    expect(again.sendCount, 1);
  });

  test('most recently used comes first', () async {
    final a = await repo.record('older');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    await repo.record('newer');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    await repo.markSent(a.id);

    expect((await repo.list()).map((e) => e.text), ['older', 'newer']);
  });

  test('search matches word prefixes and survives punctuation', () async {
    await repo.record('my password is hunter2');
    await repo.record('meeting at 3pm');
    await repo.record('Café on Main St.');

    expect((await repo.list(query: 'pass')).map((e) => e.text), ['my password is hunter2']);
    expect((await repo.list(query: 'meet 3')).map((e) => e.text), ['meeting at 3pm']);
    expect((await repo.list(query: 'cafe')).map((e) => e.text), ['Café on Main St.']);
    expect(await repo.list(query: '"'), hasLength(3), reason: 'punctuation-only query lists all');
    expect(await repo.list(query: 'nothing'), isEmpty);
  });

  test('deleted entries leave the search index', () async {
    final e = await repo.record('secret token');
    await repo.delete(e.id);
    expect(await repo.list(query: 'secret'), isEmpty);
  });

  test('clear empties history', () async {
    await repo.record('one');
    await repo.record('two');
    await repo.clear();
    expect(await repo.list(), isEmpty);
    expect(await repo.list(query: 'one'), isEmpty);
  });

  test('text from the computer is marked, and the latest use decides', () async {
    await repo.record('from mac', fromComputer: true);
    expect((await repo.list()).single.fromComputer, isTrue);
    await repo.record('from mac', sent: true);
    final e = (await repo.list()).single;
    expect((e.fromComputer, e.sendCount), (false, 1));
  });
}
