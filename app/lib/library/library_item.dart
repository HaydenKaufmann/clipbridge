import 'macro_step.dart';

enum LibraryKind {
  text('TEXT'),
  shortcut('KEY'),
  macro('MACRO');

  final String badge;
  const LibraryKind(this.badge);
}

/// A named group of library items. Sensitive categories are locked behind
/// Face ID (or the passcode) and never show their contents in previews.
class Category {
  /// Always exists; items from a deleted category move here.
  static const unsortedId = 1;

  final int id;
  final String name;
  final bool sensitive;

  const Category({required this.id, required this.name, this.sensitive = false});

  factory Category.fromRow(Map<String, Object?> r) => Category(
    id: r['id'] as int,
    name: r['name'] as String,
    sensitive: (r['sensitive'] as int) != 0,
  );

  Category copyWith({String? name, bool? sensitive}) =>
      Category(id: id, name: name ?? this.name, sensitive: sensitive ?? this.sensitive);
}

/// A saved piece of text, key shortcut or macro.
class LibraryItem {
  final int? id; // null until saved
  final int categoryId;
  final String name;
  final LibraryKind kind;
  final List<MacroStep> steps;
  final String notes;
  final DateTime? lastUsedAt;
  final int useCount;

  const LibraryItem({
    this.id,
    required this.categoryId,
    required this.name,
    required this.kind,
    required this.steps,
    this.notes = '',
    this.lastUsedAt,
    this.useCount = 0,
  });

  factory LibraryItem.text(String text, {int categoryId = Category.unsortedId, String? name}) =>
      LibraryItem(
        categoryId: categoryId,
        name: name ?? defaultName(text),
        kind: LibraryKind.text,
        steps: [TextStep(text)],
      );

  factory LibraryItem.fromRow(Map<String, Object?> r) => LibraryItem(
    id: r['id'] as int,
    categoryId: r['category_id'] as int,
    name: r['name'] as String,
    kind: LibraryKind.values.byName(r['kind'] as String),
    steps: MacroStep.decodeAll(r['steps'] as String),
    notes: r['notes'] as String,
    lastUsedAt: switch (r['last_used_at']) {
      final int t => DateTime.fromMillisecondsSinceEpoch(t),
      _ => null,
    },
    useCount: r['use_count'] as int,
  );

  /// The first few words of [text], as a starting name.
  static String defaultName(String text) {
    final oneLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return oneLine.length > 32 ? '${oneLine.substring(0, 31)}…' : oneLine;
  }

  /// The text of a text item.
  String? get text => kind == LibraryKind.text ? (steps.single as TextStep).text : null;

  /// One line describing what the item does, e.g. `⌘⇧4` or `⌘space → "Terminal" → ↵`.
  String get preview => switch (kind) {
    LibraryKind.text => text!.replaceAll(RegExp(r'\s+'), ' ').trim(),
    _ => steps.map((s) => s.label).join(' → '),
  };

  /// What full-text search looks at: the name, notes and any text it types.
  String get searchText => [
    name,
    notes,
    for (final s in steps)
      if (s is TextStep) s.text,
  ].where((s) => s.isNotEmpty).join('\n');

  LibraryItem copyWith({
    int? categoryId,
    String? name,
    LibraryKind? kind,
    List<MacroStep>? steps,
    String? notes,
  }) => LibraryItem(
    id: id,
    categoryId: categoryId ?? this.categoryId,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    steps: steps ?? this.steps,
    notes: notes ?? this.notes,
    lastUsedAt: lastUsedAt,
    useCount: useCount,
  );
}
