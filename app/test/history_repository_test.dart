import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:clipbridge/history/history_repository.dart';

void main() {
  sqfliteFfiInit();
  late HistoryRepository repo;

  setUp(() async {
    repo = await HistoryRepository.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
  });

  tearDown(() => repo.close());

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

  test('pinned entries come first', () async {
    final a = await repo.record('pin me');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    await repo.record('newer');
    await repo.setPinned(a.id, true);

    final all = await repo.list();
    expect(all.first.text, 'pin me');
    expect(all.first.pinned, isTrue);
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

  test('clearUnpinned keeps pins', () async {
    final keep = await repo.record('keep');
    await repo.record('drop');
    await repo.setPinned(keep.id, true);
    await repo.clearUnpinned();
    expect((await repo.list()).map((e) => e.text), ['keep']);
  });
}
