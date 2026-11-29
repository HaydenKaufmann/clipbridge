import 'dart:convert';

import '../library/library_item.dart';
import '../library/macro_step.dart';
import '../store/extension_manifest.dart';
import '../workspace/button_action.dart';
import '../workspace/layout_edits.dart';
import '../workspace/layout_io.dart';
import '../workspace/model.dart';

/// A `.clipbridge` file: apps, layouts and library items to move between
/// layouts and phones, or keep on GitHub or in Notes. It's JSON, so it reads
/// as text anywhere.
///
/// What's inside is self-contained: a layout comes with the extensions on its
/// home screen and the library items its buttons run. Store extensions go by
/// id only ([storeApps]), to be fetched from the signed catalogue.

const bundleKind = 'clipbridge-bundle';
const bundleFormat = 1;

/// The biggest file read; a whole-phone backup is well under this.
const maxBundleBytes = 4 * 1024 * 1024;

/// A library item as it travels: the item, its category by name, and the id
/// it had where it came from (so buttons that ran it can be pointed at its
/// new copy).
class BundledLibraryItem {
  final int? sourceId;
  final String category;
  final bool sensitive;
  final LibraryItem item;

  const BundledLibraryItem({
    this.sourceId,
    required this.category,
    this.sensitive = false,
    required this.item,
  });

  factory BundledLibraryItem.fromJson(Map<String, Object?> j) => BundledLibraryItem(
    sourceId: j['id'] is int ? j['id']! as int : null,
    category: '${j['category'] ?? 'Unsorted'}',
    sensitive: j['sensitive'] == true,
    item: LibraryItem(
      categoryId: Category.unsortedId,
      name: '${j['name'] ?? ''}',
      kind: LibraryKind.values.asNameMap()[j['kind']] ?? LibraryKind.text,
      steps: [
        if (j['steps'] case final List<Object?> steps)
          for (final s in steps)
            if (s is Map) MacroStep.fromJson(s.cast()),
      ],
      notes: '${j['notes'] ?? ''}',
    ),
  );

  Map<String, Object?> toJson() => {
    if (sourceId != null) 'id': sourceId,
    'name': item.name,
    'kind': item.kind.name,
    'steps': [for (final s in item.steps) s.toJson()],
    if (item.notes.isNotEmpty) 'notes': item.notes,
    'category': category,
    if (sensitive) 'sensitive': true,
  };
}

class Bundle {
  /// What it is, for the review and the file name: "Zoom buttons", "Work".
  final String title;
  final List<Layout> layouts;

  /// Apps made in the page editor, added to the layout in use on import.
  final List<PageSpec> pages;
  final List<ExtensionManifest> extensions;

  /// Store extensions it uses, by id.
  final List<String> storeApps;
  final List<BundledLibraryItem> library;

  /// A whole-phone backup ("Everything").
  final bool backup;

  const Bundle({
    required this.title,
    this.layouts = const [],
    this.pages = const [],
    this.extensions = const [],
    this.storeApps = const [],
    this.library = const [],
    this.backup = false,
  });

  bool get isEmpty =>
      layouts.isEmpty &&
      pages.isEmpty &&
      extensions.isEmpty &&
      storeApps.isEmpty &&
      library.isEmpty;

  /// "1 home screen, 2 apps, 3 library items".
  String get summary {
    String n(int count, String what) => '$count $what${count == 1 ? '' : 's'}';
    final apps = pages.length + extensions.length;
    return [
      if (layouts.isNotEmpty) n(layouts.length, 'home screen'),
      if (apps > 0) n(apps, 'app'),
      if (storeApps.isNotEmpty) n(storeApps.length, 'Store app'),
      if (library.isNotEmpty) n(library.length, 'library item'),
    ].join(', ');
  }

  Map<String, Object?> toJson() => {
    'kind': bundleKind,
    'format': bundleFormat,
    'title': title,
    if (backup) 'backup': true,
    if (layouts.isNotEmpty) 'layouts': [for (final l in layouts) l.toJson()],
    if (pages.isNotEmpty) 'pages': [for (final p in pages) p.toJson()],
    if (extensions.isNotEmpty) 'extensions': [for (final e in extensions) e.toJson()],
    if (storeApps.isNotEmpty) 'storeApps': storeApps,
    if (library.isNotEmpty) 'library': [for (final i in library) i.toJson()],
  };

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// A file name for it: "zoom-buttons.clipbridge".
  String get fileName {
    final slug = title
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return '${slug.isEmpty ? 'clipbridge' : slug}.clipbridge';
  }

  /// Reads a `.clipbridge` file, or text from an older ClipBridge: a layout
  /// or page export, or a bare extension manifest. Throws a
  /// [FormatException] with a message for the user if it's none of those.
  static Bundle decode(String text) {
    final Object? json;
    try {
      json = jsonDecode(text.trim());
    } on FormatException {
      throw const FormatException('That isn\'t a ClipBridge file: it isn\'t JSON.');
    }
    if (json is! Map) throw const FormatException('That isn\'t a ClipBridge file.');
    final map = json.cast<String, Object?>();

    if (map['kind'] == bundleKind) {
      final format = map['format'];
      if (format is int && format > bundleFormat) {
        throw const FormatException('That file is from a newer ClipBridge. Update the app first.');
      }
      List<Map<String, Object?>> list(String key) => [
        if (map[key] case final List<Object?> l)
          for (final e in l)
            if (e is Map) e.cast<String, Object?>(),
      ];
      try {
        return Bundle(
          title: '${map['title'] ?? 'Import'}',
          backup: map['backup'] == true,
          layouts: [for (final l in list('layouts')) Layout.fromJson(l)],
          pages: [for (final p in list('pages')) PageSpec.fromJson(p)],
          extensions: [for (final e in list('extensions')) ExtensionManifest.fromJson(e)],
          storeApps: [
            if (map['storeApps'] case final List<Object?> ids)
              for (final id in ids)
                if (id is String) id,
          ],
          library: [for (final i in list('library')) BundledLibraryItem.fromJson(i)],
        );
      } on FormatException catch (e) {
        throw FormatException('That ClipBridge file is damaged: ${e.message}');
      }
    }

    // A bare extension manifest, e.g. copied from a chat or a GitHub repo.
    if (map['id'] is String && map['page'] is Map && map['name'] is String) {
      try {
        final m = ExtensionManifest.fromJson(map);
        return Bundle(title: m.name, extensions: [m]);
      } on FormatException catch (e) {
        throw FormatException('That extension can\'t be read: ${e.message}');
      }
    }

    // A layout or page from Copy as text. Its library buttons were never
    // exported with items, so they come in unset (see parseImport).
    final old = parseImport(text);
    return switch (old.imported) {
      ImportedLayout(:final layout) => Bundle(title: layout.name, layouts: [layout]),
      ImportedPage(:final page) => Bundle(title: page.title, pages: [page]),
    };
  }
}

/// The library item ids [pages]' buttons run.
Set<int> libraryItemsUsedBy(Iterable<PageSpec> pages) => {
  for (final p in pages)
    for (final b in p.blocks)
      if (b.settings.map('action') case final raw?)
        if (ButtonAction.fromJson(raw) case RunLibraryItem(:final itemId)) itemId,
};

/// [page] with each button that runs a library item pointed at its new id
/// in [ids]; one whose item didn't come along is unset. Returns the page and
/// how many buttons were unset.
(PageSpec, int) remapLibraryButtons(PageSpec page, Map<int, int> ids) {
  var p = page;
  var unset = 0;
  for (final b in page.blocks) {
    final raw = b.settings.map('action');
    if (raw == null) continue;
    if (ButtonAction.fromJson(raw) case RunLibraryItem(:final itemId)) {
      final to = ids[itemId];
      if (to == itemId) continue;
      if (to == null) unset++;
      p = p.updateBlock(
        b.id,
        (x) => x.copyWith(
          settings: x.settings.withValue('action', to == null ? null : RunLibraryItem(to).toJson()),
        ),
      );
    }
  }
  return (p, unset);
}
