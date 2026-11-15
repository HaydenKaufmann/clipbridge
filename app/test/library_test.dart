import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:clipbridge/data/app_database.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/library/library_repository.dart';
import 'package:clipbridge/library/macro_runner.dart';
import 'package:clipbridge/library/macro_step.dart';
import 'package:clipbridge/remote/input_ops.dart';

void main() {
  sqfliteFfiInit();

  group('steps', () {
    const macro = [
      KeyStep('space', mods: HidMod.gui),
      TextStep('Terminal'),
      WaitStep(Duration(milliseconds: 500)),
      KeyStep('return'),
      MediaKeyStep('play-pause'),
    ];

    test('round-trip through JSON', () {
      expect(MacroStep.decodeAll(MacroStep.encodeAll(macro)), macro);
    });

    test('media keys are stored as JSON t: media', () {
      expect(const MediaKeyStep('volume-up').toJson(), {'t': 'media', 'k': 'volume-up'});
      expect(MacroStep.fromJson({'t': 'media', 'k': 'mute'}), const MediaKeyStep('mute'));
      expect(MediaKeys.isValid('next'), isTrue);
      expect(MediaKeys.isValid('eject'), isFalse);
      expect(const MediaKeyStep('play-pause').label, '⏯');
    });

    test('labels read like menu shortcuts', () {
      expect(const KeyStep('4', mods: HidMod.gui | HidMod.shift).label, '⇧⌘4');
      expect(const KeyStep('c', mods: HidMod.ctrl).label, '⌃C');
      expect(const KeyStep('f5').label, 'F5');
      expect(const WaitStep(Duration(milliseconds: 1500)).label, 'wait 1.5 s');
      expect(const WaitStep(Duration(seconds: 2)).label, 'wait 2 s');
      expect(
        const LibraryItem(categoryId: 1, name: 'x', kind: LibraryKind.macro, steps: macro).preview,
        '⌘space → "Terminal" → wait 0.5 s → ↵ → ⏯',
      );
    });

    test('only sendable keys are valid', () {
      expect(Keys.isValid('a'), isTrue);
      expect(Keys.isValid('return'), isTrue);
      expect(Keys.isValid(' '), isFalse, reason: 'space is the named key');
      expect(Keys.isValid('é'), isFalse);
      expect(Keys.isValid('ab'), isFalse);
    });
  });

  group('macro runner', () {
    test('groups keys and text into one batch, split at each wait', () {
      final segments = MacroRunner.compile(const [
        KeyStep('space', mods: HidMod.gui),
        TextStep('hi'),
        WaitStep(Duration(milliseconds: 250)),
        KeyStep('return'),
      ]);

      final first = InputBatch()
        ..key(0x2C, mods: HidMod.gui)
        ..text('hi');
      final last = InputBatch()..key(HidKey.enter);
      expect(segments, hasLength(3));
      expect((segments[0] as SendSegment).ops, first.take());
      expect((segments[1] as PauseSegment).duration, const Duration(milliseconds: 250));
      expect((segments[2] as SendSegment).ops, last.take());
    });

    test('printable keys go as characters, so the dongle picks the keycode', () {
      final ops =
          (MacroRunner.compile(const [KeyStep('4', mods: HidMod.gui)]).single as SendSegment).ops;
      expect(ops, [0x02, HidMod.gui, 0x34]);
    });

    test('media keys compile to consumer ops in the same batch', () {
      final steps = [
        const KeyStep('return'),
        for (final k in MediaKeys.usages.keys) MediaKeyStep(k),
      ];
      final segments = MacroRunner.compile(steps);
      expect(segments, hasLength(1));
      expect((segments.single as SendSegment).ops, [
        0x01, 0x00, 0x28, //
        0x05, 0x00, 0xCD, 0x05, 0x00, 0xB5, 0x05, 0x00, 0xB6, //
        0x05, 0x00, 0xE9, 0x05, 0x00, 0xEA, 0x05, 0x00, 0xE2,
      ]);
      expect(MacroRunner.usesMediaKeys(steps), isTrue);
      expect(MacroRunner.usesMediaKeys(const [KeyStep('return')]), isFalse);
    });

    test('waits are capped', () {
      final s = MacroRunner.compile(const [WaitStep(Duration(minutes: 1))]).single as PauseSegment;
      expect(s.duration, WaitStep.max);
    });

    test('text items take the normal send path; macros send input and pause', () async {
      final log = <String>[];
      final runner = MacroRunner(
        sendText: (t) async => log.add('text $t'),
        sendInput: (Uint8List ops) async => log.add('input ${ops.length}'),
        pause: (d) async => log.add('pause ${d.inMilliseconds}'),
      );
      await runner.run(LibraryItem.text('hello'));
      await runner.run(
        const LibraryItem(
          categoryId: 1,
          name: 'm',
          kind: LibraryKind.macro,
          steps: [KeyStep('a'), WaitStep(Duration(milliseconds: 100)), KeyStep('b')],
        ),
      );
      expect(log, ['text hello', 'input 3', 'pause 100', 'input 3']);
    });
  });

  group('repository', () {
    late Database db;
    late LibraryRepository repo;

    setUp(() async {
      db = await AppDatabase.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
      repo = LibraryRepository(db);
    });
    tearDown(() => db.close());

    test('saves, updates and lists items by category then name', () async {
      final git = await repo.addCategory('git');
      await repo.save(LibraryItem.text('git status', categoryId: git.id, name: 'status'));
      final push = await repo.save(LibraryItem.text('git push', categoryId: git.id, name: 'push'));
      await repo.save(LibraryItem.text('hello'));
      await repo.save(push.copyWith(name: 'push it'));

      final items = await repo.items();
      expect(items.map((i) => i.name), ['hello', 'push it', 'status']);
    });

    test('search finds names, notes and typed text, but not other items', () async {
      await repo.save(
        const LibraryItem(
          categoryId: 1,
          name: 'open terminal',
          kind: LibraryKind.macro,
          steps: [
            KeyStep('space', mods: HidMod.gui),
            TextStep('Terminal'),
          ],
          notes: 'spotlight',
        ),
      );
      await repo.save(LibraryItem.text('ssh deploy@prod', name: 'prod box'));

      expect((await repo.items(query: 'term')).single.name, 'open terminal');
      expect((await repo.items(query: 'spot')).single.name, 'open terminal');
      expect((await repo.items(query: 'deploy')).single.name, 'prod box');
      expect(await repo.items(query: 'nothing'), isEmpty);
    });

    test('deleting a category moves its items to Unsorted', () async {
      final keys = await repo.addCategory('keys', sensitive: true);
      await repo.save(LibraryItem.text('sk-123', categoryId: keys.id, name: 'api key'));
      await repo.deleteCategory(keys.id);

      expect((await repo.items()).single.categoryId, Category.unsortedId);
      expect((await repo.categories()).map((c) => c.name), ['Unsorted']);
      expect(() => repo.deleteCategory(Category.unsortedId), throwsArgumentError);
    });

    test('category names are unique regardless of case', () async {
      await repo.addCategory('Git');
      expect(() => repo.addCategory('git'), throwsA(isA<DatabaseException>()));
    });

    test('use is counted', () async {
      final item = await repo.save(LibraryItem.text('x'));
      await repo.markUsed(item.id!);
      final again = (await repo.items()).single;
      expect(again.useCount, 1);
      expect(again.lastUsedAt, isNotNull);
    });
  });
}
