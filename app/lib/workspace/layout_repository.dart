import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'model.dart';

/// A layout as saved: its row id and whether it's the default.
class StoredLayout {
  final int id;
  final Layout layout;
  final bool isDefault;

  /// The saved document couldn't be read; [layout] is an empty stand-in and
  /// saving over it is the only way to lose the original.
  final bool unreadable;

  const StoredLayout({
    required this.id,
    required this.layout,
    this.isDefault = false,
    this.unreadable = false,
  });

  StoredLayout copyWith({Layout? layout, bool? isDefault}) => StoredLayout(
    id: id,
    layout: layout ?? this.layout,
    isDefault: isDefault ?? this.isDefault,
    unreadable: layout == null && unreadable,
  );
}

/// Layouts and which dongle uses which, in the app database (see AppDatabase).
///
/// Keeps two rules: once any layout exists exactly one is the default, and an
/// assignment never points at a layout that's gone.
class LayoutRepository {
  final Database _db;

  LayoutRepository(this._db);

  /// Every layout, default first, then by name.
  Future<List<StoredLayout>> all() async {
    final rows = await _db.query('layouts', orderBy: 'is_default DESC, name COLLATE NOCASE, id');
    return [for (final r in rows) _fromRow(r)];
  }

  static StoredLayout _fromRow(Map<String, Object?> r) {
    final id = r['id']! as int;
    final isDefault = (r['is_default']! as int) != 0;
    try {
      final json = (jsonDecode(r['doc']! as String) as Map).cast<String, Object?>();
      return StoredLayout(id: id, layout: Layout.fromJson(json), isDefault: isDefault);
    } on Object catch (e) {
      debugPrint('Layout $id is unreadable: $e');
      return StoredLayout(
        id: id,
        layout: Layout(name: r['name']! as String, pages: const []),
        isDefault: isDefault,
        unreadable: true,
      );
    }
  }

  Map<String, Object?> _row(Layout layout) => {
    'name': layout.name,
    'format': layoutFormat,
    'doc': jsonEncode(layout.toJson()),
    'updated_at': DateTime.now().millisecondsSinceEpoch,
  };

  /// Saves a new layout. The first one, or one with [makeDefault], becomes the default.
  Future<StoredLayout> insert(Layout layout, {bool makeDefault = false}) =>
      _db.transaction((txn) async {
        final none = Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM layouts')) == 0;
        final isDefault = makeDefault || none;
        if (isDefault) await txn.update('layouts', {'is_default': 0});
        final id = await txn.insert('layouts', {..._row(layout), 'is_default': isDefault ? 1 : 0});
        return StoredLayout(id: id, layout: layout, isDefault: isDefault);
      });

  /// Replaces a layout's contents.
  Future<void> update(int id, Layout layout) =>
      _db.update('layouts', _row(layout), where: 'id = ?', whereArgs: [id]);

  /// Makes [id] the default (and no other).
  Future<void> setDefault(int id) => _db.transaction((txn) async {
    final found = await txn.query('layouts', columns: ['id'], where: 'id = ?', whereArgs: [id]);
    if (found.isEmpty) throw ArgumentError('No layout $id');
    await txn.update('layouts', {'is_default': 0});
    await txn.update('layouts', {'is_default': 1}, where: 'id = ?', whereArgs: [id]);
  });

  /// Deletes a layout; dongles that used it go back to the default. The
  /// default can't be deleted: make another the default first.
  Future<void> delete(int id) => _db.transaction((txn) async {
    final rows = await txn.query(
      'layouts',
      columns: ['is_default'],
      where: 'id = ?',
      whereArgs: [id],
    );
    if (rows.isEmpty) return;
    if ((rows.single['is_default']! as int) != 0) {
      throw ArgumentError('The default layout can\'t be deleted');
    }
    await txn.delete('dongle_layouts', where: 'layout_id = ?', whereArgs: [id]);
    await txn.delete('layouts', where: 'id = ?', whereArgs: [id]);
  });

  /// Which layout each dongle uses, for those that don't use the default.
  Future<Map<String, int>> assignments() async => {
    for (final r in await _db.query('dongle_layouts'))
      r['dongle_id']! as String: r['layout_id']! as int,
  };

  /// Gives [dongleId] its own layout, or (with null) puts it back on the default.
  Future<void> assign(String dongleId, int? layoutId) async {
    if (layoutId == null) {
      await _db.delete('dongle_layouts', where: 'dongle_id = ?', whereArgs: [dongleId]);
    } else {
      await _db.insert('dongle_layouts', {
        'dongle_id': dongleId,
        'layout_id': layoutId,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }
}
