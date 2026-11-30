import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:clipbridge/data/app_database.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/layout_controller.dart';
import 'package:clipbridge/state/theme_controller.dart';
import 'package:clipbridge/workspace/layout_edits.dart';
import 'package:clipbridge/workspace/layout_repository.dart';
import 'package:clipbridge/workspace/model.dart';

import 'support/layouts.dart';

Layout named(String name, {String preset = ThemeSpec.defaultPreset}) => Layout(
  name: name,
  theme: ThemeSpec(preset: preset),
  pages: [PageSpec(id: name.toLowerCase(), title: name.toUpperCase(), sections: const [])],
);

/// No Bluetooth: just which dongle the app is aimed at.
class _Dongle extends DongleController {
  @override
  DongleState build() => const DongleState();

  void target(String? id) => state = DongleState(targetId: id);
}

void main() {
  sqfliteFfiInit();
  late Directory dir;
  late Database db;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cb_layouts');
    db = await AppDatabase.open(factory: databaseFactoryFfi, path: '${dir.path}/clipbridge.db');
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  group('repository', () {
    test('the first layout is the default; making another default moves it', () async {
      final repo = LayoutRepository(db);
      final a = await repo.insert(named('Work'));
      final b = await repo.insert(named('Home'));
      expect((a.isDefault, b.isDefault), (true, false));

      await repo.setDefault(b.id);
      expect(
        [for (final l in await repo.all()) (l.layout.name, l.isDefault)],
        [('Home', true), ('Work', false)],
      );
      final c = await repo.insert(named('Travel'), makeDefault: true);
      expect((await repo.all()).where((l) => l.isDefault).single.id, c.id);
    });

    test('layouts save and load unchanged', () async {
      final repo = LayoutRepository(db);
      final classic = classicLayout();
      final stored = await repo.insert(classic);
      expect((await repo.all()).single.layout.toJson(), classic.toJson());

      final renamed = classic.copyWith(
        name: 'Mine',
        theme: const ThemeSpec(preset: 'terminal'),
      );
      await repo.update(stored.id, renamed);
      expect((await repo.all()).single.layout.toJson(), renamed.toJson());
    });

    test('deleting a layout puts its dongles back on the default; the default stays', () async {
      final repo = LayoutRepository(db);
      final work = await repo.insert(named('Work'));
      final home = await repo.insert(named('Home'));
      await repo.assign('AA:01', home.id);
      await repo.assign('BB:02', home.id);
      await repo.assign('CC:03', work.id);

      await repo.delete(home.id);
      expect(await repo.assignments(), {'CC:03': work.id});
      expect(() => repo.delete(work.id), throwsArgumentError);
      expect((await repo.all()).single.layout.name, 'Work');

      await repo.assign('CC:03', null);
      expect(await repo.assignments(), isEmpty);
    });

    test('a layout that can\'t be read comes back as an empty stand-in, not an error', () async {
      final repo = LayoutRepository(db);
      final stored = await repo.insert(named('Work'));
      await db.update('layouts', {'doc': '{not json'}, where: 'id = ?', whereArgs: [stored.id]);
      final back = (await repo.all()).single;
      expect(back.unreadable, isTrue);
      expect(back.layout.name, 'Work');
      expect(back.layout.pages, isEmpty);
      expect(await db.query('layouts', columns: ['doc']), [
        {'doc': '{not json'},
      ], reason: 'the original is kept until the user resets it');
    });
  });

  group('controller', () {
    late _Dongle dongle;

    ProviderContainer container() {
      dongle = _Dongle();
      final c = ProviderContainer(
        overrides: [
          layoutRepositoryProvider.overrideWith((_) async => LayoutRepository(db)),
          firstLayoutProvider.overrideWithValue(() async => classicLayout()),
          dongleProvider.overrideWith(() => dongle),
        ],
      );
      addTearDown(c.dispose);
      // Keep the derived providers alive between reads.
      c.listen(activeLayoutProvider, (_, _) {});
      c.listen(appThemeProvider, (_, _) {});
      return c;
    }

    test('a fresh install (or an upgrade) starts on Classic, once', () async {
      final c = container();
      final s = await c.read(layoutsProvider.future);
      expect(s.layouts.single.layout.name, 'Classic');
      expect(s.defaultLayout.layout.pages.map((p) => p.title), ['REMOTE', 'LIBRARY', 'CLIPBOARD']);

      final again = container();
      expect((await again.read(layoutsProvider.future)).layouts, hasLength(1));
    });

    test('each dongle shows its own layout, and the theme follows', () async {
      final c = container();
      await c.read(layoutsProvider.future);
      final layouts = c.read(layoutsProvider.notifier);
      final work = await layouts.create(named('Work', preset: 'terminal'));
      await layouts.assign('AA:01', work.id);

      expect(c.read(activeLayoutProvider).value!.layout.name, 'Classic');
      dongle.target('AA:01');
      expect(c.read(activeLayoutProvider).value!.layout.name, 'Work');
      expect(c.read(appThemeProvider).preset, 'terminal');
      dongle.target('BB:02');
      expect(
        c.read(activeLayoutProvider).value!.layout.name,
        'Classic',
        reason: 'no layout of its own',
      );
      expect(c.read(appThemeProvider).preset, 'pixel_indigo', reason: 'Classic\'s own theme');
    });

    test('changes are saved, and shown without a loading state', () async {
      final c = container();
      final s = await c.read(layoutsProvider.future);
      final classic = s.defaultLayout;
      final states = <AsyncValue<LayoutsState>>[];
      c.listen(layoutsProvider, (_, next) => states.add(next));

      await c
          .read(layoutsProvider.notifier)
          .save(classic.id, classic.layout.copyWith(name: 'Mine'));
      expect(states.every((s) => s is AsyncData), isTrue);
      expect(c.read(activeLayoutProvider).value!.layout.name, 'Mine');
      expect((await LayoutRepository(db).all()).single.layout.name, 'Mine');
    });

    test('deleting the layout a dongle uses puts it back on the default', () async {
      final c = container();
      await c.read(layoutsProvider.future);
      final layouts = c.read(layoutsProvider.notifier);
      final work = await layouts.create(named('Work'));
      await layouts.assign('AA:01', work.id);
      dongle.target('AA:01');
      expect(c.read(activeLayoutProvider).value!.layout.name, 'Work');

      await layouts.delete(work.id);
      expect(c.read(activeLayoutProvider).value!.layout.name, 'Classic');
      expect(c.read(layoutsProvider).value!.assignments, isEmpty);
    });

    test('edits can be undone in order; an edit that changes nothing isn\'t recorded', () async {
      final c = container();
      final id = (await c.read(layoutsProvider.future)).defaultLayout.id;
      final layouts = c.read(layoutsProvider.notifier);
      String name() => c.read(activeLayoutProvider).value!.layout.name;
      expect(layouts.canUndo(id), isFalse);
      expect(c.read(canUndoProvider), isFalse);

      await layouts.edit(id, (l) => l.copyWith(name: 'One'));
      await layouts.edit(id, (l) => l.copyWith(name: 'Two'));
      await layouts.edit(id, (l) => l.movePage('remote', -1)); // already first: no change
      expect(c.read(canUndoProvider), isTrue);

      await layouts.undo(id);
      expect(name(), 'One');
      await layouts.undo(id);
      expect(name(), 'Classic');
      expect(layouts.canUndo(id), isFalse);
      expect(
        (await LayoutRepository(db).all()).single.layout.name,
        'Classic',
        reason: 'undo is saved too',
      );
    });

    test('a new default replaces the old one for dongles without their own', () async {
      final c = container();
      await c.read(layoutsProvider.future);
      final layouts = c.read(layoutsProvider.notifier);
      final home = await layouts.create(named('Home'));
      await layouts.setDefault(home.id);
      expect(c.read(activeLayoutProvider).value!.layout.name, 'Home');
      expect(c.read(layoutsProvider).value!.layouts.where((l) => l.isDefault), hasLength(1));
    });
  });

  test('upgrading a schema-3 database adds empty layout tables and keeps history', () async {
    final path = '${dir.path}/old.db';
    final old = await AppDatabase.open(factory: databaseFactoryFfi, path: path);
    await old.insert('clips', {'text': 'keep me', 'created_at': 1, 'last_used_at': 1});
    await old.execute('DROP TABLE layouts');
    await old.execute('DROP TABLE dongle_layouts');
    for (final t in ['chats', 'chat_messages', 'artifacts']) {
      await old.execute('DROP TABLE $t');
    }
    await old.setVersion(3);
    await old.close();

    final db4 = await AppDatabase.open(factory: databaseFactoryFfi, path: path);
    expect(await db4.getVersion(), AppDatabase.version);
    expect(await db4.query('layouts'), isEmpty);
    expect(await db4.query('chats'), isEmpty);
    expect(await db4.query('artifacts'), isEmpty);
    expect(await db4.query('dongle_layouts'), isEmpty);
    expect((await db4.query('clips')).single['text'], 'keep me');
    await db4.close();
  });
}
