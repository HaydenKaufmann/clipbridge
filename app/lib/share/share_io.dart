import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../home/apps.dart';
import '../home/home_edits.dart';
import '../library/library_item.dart';
import '../library/library_repository.dart';
import '../state/layout_controller.dart';
import '../state/library_controller.dart';
import '../store/extension_manifest.dart';
import '../store/extension_store.dart';
import '../workspace/layout_edits.dart';
import '../workspace/model.dart';
import 'bundle.dart';

/// Building bundles from what's on this phone, and saving a bundle's
/// contents here. The screens are in share_screen.dart and import_review.dart.

/// Ids of the extensions the signed Store catalogue offers (empty while it loads).
Set<String> catalogueIds(Ref ref) => {
  for (final ExtensionManifest e
      in ref.watch(catalogueProvider).value?.catalogue.extensions ?? const <ExtensionManifest>[])
    e.id,
};

/// Your own extensions: made in Chat or imported from a file. Store ones
/// (and the ones that come with the app) aren't yours to share.
final mineExtensionsProvider = Provider<List<ExtensionManifest>>((ref) {
  final store = catalogueIds(ref);
  return [
    for (final m in ref.watch(installedExtensionsProvider).value ?? const <ExtensionManifest>[])
      if (!store.contains(m.id) &&
          !defaultExtensionIds.contains(m.id) &&
          !builtInExtensionIds.contains(m.id))
        m,
  ];
});

/// The apps you can export: your extensions, then the apps you built in the
/// layout in use.
final shareableAppsProvider = Provider<List<AppSpec>>((ref) {
  final catalog = ref.watch(appCatalogProvider);
  return [
    for (final m in ref.watch(mineExtensionsProvider)) ?catalog[m.id],
    for (final a in catalog.all)
      if (a.kind == AppKind.custom) a,
  ];
});

Future<LibraryRepository> _library(WidgetRef ref) =>
    ref.read(libraryRepositoryProvider).value != null
    ? Future.value(ref.read(libraryRepositoryProvider).value)
    : ref.read(libraryRepositoryProvider.future);

/// The installed extensions: as loaded, else once they load.
Future<List<ExtensionManifest>> _installed(WidgetRef ref) async =>
    ref.read(installedExtensionsProvider).value ??
    await ref.read(installedExtensionsProvider.future);

/// The saved layouts: as loaded, else once they load.
Future<LayoutsState> _layouts(WidgetRef ref) async =>
    ref.read(layoutsProvider).value ?? await ref.read(layoutsProvider.future);

/// [ids]'s library items as they travel, with their categories by name.
Future<List<BundledLibraryItem>> _bundleItems(WidgetRef ref, {Set<int>? ids}) async {
  if (ids != null && ids.isEmpty) return const [];
  final repo = await _library(ref);
  final cats = {for (final c in await repo.categories()) c.id: c};
  return [
    for (final i in await repo.items())
      if (ids == null || ids.contains(i.id))
        BundledLibraryItem(
          sourceId: i.id,
          category: cats[i.categoryId]?.name ?? 'Unsorted',
          sensitive: cats[i.categoryId]?.sensitive ?? false,
          item: i,
        ),
  ];
}

/// One app: an extension (or, for a Store one, its id), or a page you built
/// with the library items its buttons run.
Future<Bundle> bundleForApp(WidgetRef ref, AppSpec app) async {
  if (app.manifest case final m?) {
    final fromStore = ref.read(catalogueProvider).value?.catalogue.byId(m.id) != null;
    return fromStore
        ? Bundle(title: m.name, storeApps: [m.id])
        : Bundle(title: m.name, extensions: [m]);
  }
  final layout = ref.read(activeLayoutProvider).value?.layout;
  return bundleForPage(ref, (layout == null ? null : app.pageIn(layout)) ?? app.page!);
}

/// A page you built, as an app, with the library items its buttons run.
Future<Bundle> bundleForPage(WidgetRef ref, PageSpec page) async => Bundle(
  title: page.title,
  pages: [page],
  library: await _bundleItems(ref, ids: libraryItemsUsedBy([page])),
);

/// A layout with everything it uses: its pages, the extensions on its home
/// screen (Store ones by id) and the library items its buttons run.
Future<Bundle> bundleForLayout(WidgetRef ref, Layout layout) async {
  final (mine, store) = await _extensionsOn(ref, [layout]);
  return Bundle(
    title: layout.name,
    layouts: [layout],
    extensions: mine,
    storeApps: store,
    library: await _bundleItems(ref, ids: libraryItemsUsedBy(layout.pages)),
  );
}

/// [items] from the library.
Future<Bundle> bundleForLibrary(WidgetRef ref, List<LibraryItem> items) async {
  final ids = {for (final i in items) i.id!};
  return Bundle(
    title: items.length == 1 ? items.single.name : 'Library items',
    library: await _bundleItems(ref, ids: ids),
  );
}

/// Everything you'd want on a new phone: every layout, your extensions, the
/// Store apps you've installed (by id) and the whole library. Never keys.
Future<Bundle> bundleForEverything(WidgetRef ref) async {
  final layouts = [
    for (final l in (await _layouts(ref)).layouts)
      if (!l.unreadable) l.layout,
  ];
  final installed = await _installed(ref);
  final store = ref.read(catalogueProvider).value?.catalogue;
  bool fromStore(String id) => store?.byId(id) != null;
  return Bundle(
    title: 'ClipBridge backup',
    backup: true,
    layouts: layouts,
    extensions: [
      for (final m in installed)
        if (!fromStore(m.id) && !defaultExtensionIds.contains(m.id)) m,
    ],
    storeApps: [
      for (final m in installed)
        if (fromStore(m.id) && !defaultExtensionIds.contains(m.id)) m.id,
    ],
    library: await _bundleItems(ref),
  );
}

/// The installed extensions with a tile on [layouts]' home screens: yours,
/// and Store ones by id.
Future<(List<ExtensionManifest>, List<String>)> _extensionsOn(
  WidgetRef ref,
  List<Layout> layouts,
) async {
  final installed = await _installed(ref);
  final store = ref.read(catalogueProvider).value?.catalogue;
  final onHome = {for (final l in layouts) ...l.home.tiles.map((t) => t.app)};
  final mine = <ExtensionManifest>[];
  final fromStore = <String>[];
  for (final m in installed) {
    if (!onHome.contains(m.id) || defaultExtensionIds.contains(m.id)) continue;
    if (store?.byId(m.id) != null) {
      fromStore.add(m.id);
    } else {
      mine.add(m);
    }
  }
  return (mine, fromStore);
}

/// What to do with an extension the phone already has.
enum DuplicateChoice { replace, keepBoth }

/// What the import review decided.
class ImportPlan {
  /// Extensions to install, by id as they are in the bundle.
  final Set<String> extensions;

  /// For extensions already installed: replace, or install beside it.
  final Map<String, DuplicateChoice> duplicates;

  /// Store apps to install from the catalogue.
  final Set<String> storeApps;

  const ImportPlan({
    this.extensions = const {},
    this.duplicates = const {},
    this.storeApps = const {},
  });
}

/// What an import saved.
class ImportOutcome {
  final int layouts;
  final int apps;
  final int library;

  /// Buttons whose library item didn't come along.
  final int unsetButtons;

  const ImportOutcome({this.layouts = 0, this.apps = 0, this.library = 0, this.unsetButtons = 0});

  String get summary {
    String n(int count, String what) => '$count $what${count == 1 ? '' : 's'}';
    final parts = [
      if (layouts > 0) n(layouts, 'home screen'),
      if (apps > 0) n(apps, 'app'),
      if (library > 0) n(library, 'library item'),
    ];
    return parts.isEmpty ? 'Nothing new to import' : 'Imported ${parts.join(', ')}';
  }
}

/// An id like [base] that isn't in [taken]: "ai.zoom-2".
String freeId(String base, Set<String> taken) {
  if (!taken.contains(base)) return base;
  for (var n = 2; ; n++) {
    final id = '$base-$n';
    if (!taken.contains(id)) return id;
  }
}

/// Saves [bundle] as [plan] says: library items first (reusing one that's
/// already here, identical), then extensions, then apps into the layout in
/// use, then layouts, with buttons pointed at the library items' new ids.
Future<ImportOutcome> applyBundle(WidgetRef ref, Bundle bundle, ImportPlan plan) async {
  // Library: by category name, made if missing.
  final ids = <int, int>{};
  var newItems = 0;
  if (bundle.library.isNotEmpty) {
    final repo = await _library(ref);
    final cats = {for (final c in await repo.categories()) c.name.toLowerCase(): c};
    final existing = await repo.items();
    for (final b in bundle.library) {
      var cat = cats[b.category.toLowerCase()];
      if (cat == null) {
        cat = await repo.addCategory(b.category, sensitive: b.sensitive);
        cats[cat.name.toLowerCase()] = cat;
      }
      final same = existing.where(
        (e) =>
            e.categoryId == cat!.id &&
            e.name == b.item.name &&
            e.kind == b.item.kind &&
            e.preview == b.item.preview,
      );
      final saved = same.firstOrNull ?? await repo.save(b.item.copyWith(categoryId: cat.id));
      if (same.isEmpty) newItems++;
      if (b.sourceId case final from?) ids[from] = saved.id!;
    }
    ref.invalidate(libraryProvider);
  }

  var unset = 0;
  PageSpec fix(PageSpec p) {
    final (fixed, n) = remapLibraryButtons(p, ids);
    unset += n;
    return fixed;
  }

  // Extensions.
  final store = ref.read(installedExtensionsProvider.notifier);
  final installed = await _installed(ref);
  final taken = {for (final m in installed) m.id};
  var apps = 0;
  for (final m in bundle.extensions) {
    if (!plan.extensions.contains(m.id)) continue;
    var add = m;
    if (taken.contains(m.id) && plan.duplicates[m.id] == DuplicateChoice.keepBoth) {
      final id = freeId(m.id, taken);
      add = ExtensionManifest.fromJson({...m.toJson(), 'id': id, 'name': '${m.name} 2'});
    }
    await store.install(add);
    taken.add(add.id);
    apps++;
  }
  final catalogue = ref.read(catalogueProvider).value?.catalogue;
  for (final id in plan.storeApps) {
    if (taken.contains(id)) continue;
    if (catalogue?.byId(id) case final m?) {
      await store.install(m);
      apps++;
    }
  }

  // Apps you built: into the layout in use, each as a new app.
  if (bundle.pages.isNotEmpty) {
    final active = ref.read(activeLayoutProvider).value;
    if (active != null) {
      await ref.read(layoutsProvider.notifier).edit(active.id, (l) {
        var out = l;
        for (final p in bundle.pages) {
          final page = fix(p).withFreshIds(title: p.title);
          out = out.addPage(page).copyWith(home: out.home.addIcon(page.id));
        }
        return out;
      });
      apps += bundle.pages.length;
    }
  }

  // Layouts: each a new one beside what's here.
  for (final l in bundle.layouts) {
    final names = {for (final s in (await _layouts(ref)).layouts) s.layout.name.toLowerCase()};
    var name = l.name;
    for (var n = 2; names.contains(name.toLowerCase()); n++) {
      name = '${l.name} $n';
    }
    await ref
        .read(layoutsProvider.notifier)
        .create(l.copyWith(name: name, pages: [for (final p in l.pages) fix(p)]));
  }

  return ImportOutcome(
    layouts: bundle.layouts.length,
    apps: apps,
    library: newItems,
    unsetButtons: unset,
  );
}
