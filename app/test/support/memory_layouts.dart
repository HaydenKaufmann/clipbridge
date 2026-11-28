import 'package:clipbridge/workspace/layout_repository.dart';
import 'package:clipbridge/workspace/model.dart';

/// Layouts kept in memory, for widget tests: database calls don't complete
/// under the widget-test clock. Follows the same rules as the real one.
class MemoryLayoutRepository implements LayoutRepository {
  final layouts = <int, (Layout, bool)>{};
  final dongles = <String, int>{};
  var _nextId = 1;

  @override
  Future<List<StoredLayout>> all() async => [
    for (final MapEntry(key: id, value: (layout, isDefault)) in layouts.entries)
      StoredLayout(id: id, layout: layout, isDefault: isDefault),
  ]..sort((a, b) => (b.isDefault ? 1 : 0) - (a.isDefault ? 1 : 0));

  @override
  Future<StoredLayout> insert(Layout layout, {bool makeDefault = false}) async {
    final isDefault = makeDefault || layouts.isEmpty;
    if (isDefault) layouts.updateAll((_, v) => (v.$1, false));
    final id = _nextId++;
    layouts[id] = (layout, isDefault);
    return StoredLayout(id: id, layout: layout, isDefault: isDefault);
  }

  @override
  Future<void> update(int id, Layout layout) async {
    if (layouts[id] case (_, final isDefault)) layouts[id] = (layout, isDefault);
  }

  @override
  Future<void> setDefault(int id) async => layouts.updateAll((k, v) => (v.$1, k == id));

  @override
  Future<void> delete(int id) async {
    if (layouts[id]?.$2 ?? false) throw ArgumentError('The default layout can\'t be deleted');
    layouts.remove(id);
    dongles.removeWhere((_, v) => v == id);
  }

  @override
  Future<Map<String, int>> assignments() async => {...dongles};

  @override
  Future<void> assign(String dongleId, int? layoutId) async =>
      layoutId == null ? dongles.remove(dongleId) : dongles[dongleId] = layoutId;
}
