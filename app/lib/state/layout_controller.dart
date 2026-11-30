import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../home/apps.dart';
import '../home/home_edits.dart';
import '../store/extension_store.dart';
import '../workspace/layout_repository.dart';
import '../workspace/model.dart';
import '../workspace/templates.dart';
import 'dongle_controller.dart';
import 'history_controller.dart';

final layoutRepositoryProvider = FutureProvider<LayoutRepository>(
  (ref) async => LayoutRepository(await ref.watch(appDatabaseProvider.future)),
);

/// Loads a bundled template. A provider so tests can supply templates
/// without the asset bundle.
final templateLoaderProvider = Provider<Future<Layout> Function(LayoutTemplate)>(
  (_) =>
      (t) => t.load(),
);

/// Loads the template a fresh install starts with.
final firstLayoutProvider = Provider<Future<Layout> Function()>(
  (ref) =>
      () => ref.read(templateLoaderProvider)(LayoutTemplate.standard),
);

/// Every saved layout and which dongle uses which.
class LayoutsState {
  /// Default first.
  final List<StoredLayout> layouts;

  /// Dongle id → layout id, for dongles that don't use the default.
  final Map<String, int> assignments;

  const LayoutsState({required this.layouts, required this.assignments});

  StoredLayout get defaultLayout =>
      layouts.firstWhere((l) => l.isDefault, orElse: () => layouts.first);

  StoredLayout? byId(int id) => layouts.where((l) => l.id == id).firstOrNull;

  /// The layout [dongleId] uses: its own, or the default.
  StoredLayout layoutFor(String? dongleId) => byId(assignments[dongleId] ?? -1) ?? defaultLayout;

  /// The dongles using layout [id] (not counting those on the default).
  Iterable<String> donglesUsing(int id) => [
    for (final MapEntry(:key, :value) in assignments.entries)
      if (value == id) key,
  ];

  LayoutsState copyWith({List<StoredLayout>? layouts, Map<String, int>? assignments}) =>
      LayoutsState(layouts: layouts ?? this.layouts, assignments: assignments ?? this.assignments);
}

final layoutsProvider = AsyncNotifierProvider<LayoutController, LayoutsState>(LayoutController.new);

/// The user's layouts. A fresh install (or an upgrade from before layouts)
/// gets the standard home screen as its default. Layouts from before the
/// home screen (format 1) start afresh from it, keeping their name and theme. Every change is saved at once and updates the state in place,
/// so pages don't flash a loading state on each edit.
class LayoutController extends AsyncNotifier<LayoutsState> {
  @override
  Future<LayoutsState> build() async {
    final repo = await ref.watch(layoutRepositoryProvider.future);
    var layouts = await repo.all();
    if (layouts.isEmpty) {
      await repo.insert(await ref.read(firstLayoutProvider)(), makeDefault: true);
      layouts = await repo.all();
    }
    if (layouts.any((l) => l.layout.legacy && !l.unreadable)) {
      final fresh = await ref.read(firstLayoutProvider)();
      for (final l in layouts) {
        if (l.layout.legacy && !l.unreadable) {
          await repo.update(l.id, fresh.copyWith(name: l.layout.name, theme: l.layout.theme));
        }
      }
      layouts = await repo.all();
    }
    // Built-in apps added since a layout was made get their icon, once; the
    // short-lived Keyboard app becomes the Keyboard widget, and History folds
    // into Clipboard, the system apps move to their fixed page, and retired
    // Store apps go.
    final builtIn = [
      for (final a in builtInApps)
        if (a.onHome) a.id,
    ];
    for (final l in layouts) {
      if (l.unreadable) continue;
      final offered = l.layout
          .retireKeyboardApp()
          .retireHistoryApp()
          .retireSystemApps(retiredSystemApps)
          .retireApps(retiredExtensionIds)
          .offerNewApps(builtIn);
      if (!identical(offered, l.layout)) await repo.update(l.id, offered);
    }
    layouts = await repo.all();
    // A new default home screen design: the default layout's home is reset
    // to it once, with any apps it showed that the new one doesn't added
    // after as icons. Other layouts keep theirs.
    if (layouts.any((l) => !l.unreadable && l.layout.homeVersion < Layout.currentHomeVersion)) {
      final fresh = await ref.read(firstLayoutProvider)();
      for (final l in layouts) {
        if (l.unreadable || l.layout.homeVersion >= Layout.currentHomeVersion) continue;
        var updated = l.layout.copyWith(homeVersion: Layout.currentHomeVersion);
        if (l.isDefault) {
          var home = fresh.home;
          for (final t in l.layout.home.tiles) {
            if (!home.tiles.any((n) => n.app == t.app)) home = home.addIcon(t.app);
          }
          updated = updated.copyWith(home: home);
        }
        await repo.update(l.id, updated);
      }
      layouts = await repo.all();
    }
    return LayoutsState(layouts: layouts, assignments: await repo.assignments());
  }

  Future<LayoutRepository> get _repo => ref.read(layoutRepositoryProvider.future);

  Future<LayoutsState> get _current async => state.value ?? await future;

  void _set(LayoutsState s) => state = AsyncData(s);

  /// Undo history per layout id, most recent last; lost when the app closes.
  final _undo = <int, List<Layout>>{};
  static const undoLimit = 50;

  /// Whether layout [id] has an edit to undo.
  bool canUndo(int id) => _undo[id]?.isNotEmpty ?? false;

  /// Applies an edit-mode [change] to layout [id] and saves it, remembering
  /// the old version for [undo]. A change that returns the layout unchanged
  /// (e.g. moving the first block left) records nothing.
  Future<void> edit(int id, Layout Function(Layout) change) async {
    final before = (await _current).byId(id)?.layout;
    if (before == null) return;
    final after = change(before);
    if (identical(after, before) || _sameJson(after, before)) return;
    (_undo[id] ??= []).add(before);
    if (_undo[id]!.length > undoLimit) _undo[id]!.removeAt(0);
    await save(id, after);
  }

  /// Puts layout [id] back as it was before its last edit.
  Future<void> undo(int id) async {
    final stack = _undo[id];
    if (stack == null || stack.isEmpty) return;
    await save(id, stack.removeLast());
  }

  static bool _sameJson(Layout a, Layout b) => jsonEncode(a.toJson()) == jsonEncode(b.toJson());

  /// Saves [layout] over layout [id].
  Future<void> save(int id, Layout layout) async {
    final s = await _current;
    await (await _repo).update(id, layout);
    _set(
      s.copyWith(layouts: [for (final l in s.layouts) l.id == id ? l.copyWith(layout: layout) : l]),
    );
  }

  /// Adds a layout; returns it. With [makeDefault] it becomes the default.
  Future<StoredLayout> create(Layout layout, {bool makeDefault = false}) async {
    final s = await _current;
    final added = await (await _repo).insert(layout, makeDefault: makeDefault);
    _set(
      s.copyWith(
        layouts: [
          for (final l in s.layouts) added.isDefault ? l.copyWith(isDefault: false) : l,
          added,
        ],
      ),
    );
    return added;
  }

  Future<void> setDefault(int id) async {
    final s = await _current;
    await (await _repo).setDefault(id);
    _set(s.copyWith(layouts: [for (final l in s.layouts) l.copyWith(isDefault: l.id == id)]));
  }

  /// Deletes a layout that isn't the default; its dongles go back to the default.
  Future<void> delete(int id) async {
    final s = await _current;
    await (await _repo).delete(id);
    _set(
      LayoutsState(
        layouts: [
          for (final l in s.layouts)
            if (l.id != id) l,
        ],
        assignments: {...s.assignments}..removeWhere((_, v) => v == id),
      ),
    );
  }

  /// Gives a dongle its own layout, or (null) puts it back on the default.
  Future<void> assign(String dongleId, int? layoutId) async {
    final s = await _current;
    await (await _repo).assign(dongleId, layoutId);
    final assignments = {...s.assignments};
    if (layoutId == null) {
      assignments.remove(dongleId);
    } else {
      assignments[dongleId] = layoutId;
    }
    _set(s.copyWith(assignments: assignments));
  }
}

/// The layout on screen: the one for the dongle the app is using (or last
/// used), else the default. The shell offers to reset a layout that couldn't
/// be read; nothing is overwritten unless the user says so.
final activeLayoutProvider = Provider<AsyncValue<StoredLayout>>((ref) {
  final target = ref.watch(dongleProvider.select((d) => d.targetId));
  return ref.watch(layoutsProvider).whenData((s) => s.layoutFor(target));
});

/// Whether the active layout has an edit to undo.
final canUndoProvider = Provider<bool>((ref) {
  final id = ref.watch(activeLayoutProvider).value?.id;
  ref.watch(layoutsProvider); // every edit changes it
  return id != null && ref.read(layoutsProvider.notifier).canUndo(id);
});
