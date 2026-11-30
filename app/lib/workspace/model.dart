import 'dart:math';

import '../home/home_model.dart';

/// The user's app, as data: a [Layout] holds [PageSpec]s, a page holds
/// [Section]s, a section holds [BlockSpec]s. A block names a module from the
/// registry (`module_registry.dart`) and carries that module's settings.
///
/// Everything here is immutable and round-trips through JSON, which is also
/// the template and export format. Things this version doesn't know (a
/// module, a setting, a section type from a newer app) are kept as they are,
/// so loading and saving never loses them.

/// The JSON format version written by this app. Newer ones load as far as
/// they can. Format 1 (tabs of pages, before the home screen) isn't
/// migrated: it loads as [Layout.legacy] and the app starts it afresh.
const layoutFormat = 2;

final _random = Random.secure();

/// A short random id for a page, section or block, unique enough within a layout.
String newId() => List.generate(8, (_) => _chars[_random.nextInt(_chars.length)]).join();
const _chars = 'abcdefghijklmnopqrstuvwxyz0123456789';

/// Reads JSON defensively: a missing or wrongly typed value gives [fallback].
T _get<T>(Map<String, Object?> j, String key, T fallback) => switch (j[key]) {
  final T v => v,
  _ => fallback,
};

List<Map<String, Object?>> _maps(Object? list) => [
  if (list is List)
    for (final e in list)
      if (e is Map) e.cast<String, Object?>(),
];

/// A home screen setup: the [home] grid, the theme it's drawn in, and the
/// app [pages]. A user can have several, one per dongle if they like; see
/// `docs/design/modular-frontend.md`.
///
/// [pages] holds each app's page by app id: the user's own apps, and
/// built-in or store apps whose page the user changed (without one here,
/// such an app shows its default page).
class Layout {
  final String name;
  final ThemeSpec theme;
  final HomeSpec home;
  final List<PageSpec> pages;

  /// Read from format 1, from before the home screen; [home] is empty.
  final bool legacy;

  /// The built-in apps this layout has been offered. One that came with a
  /// later version gets its icon added once (see `offerNewApps`); after that
  /// it's the user's to keep or remove.
  final Set<String> seenApps;

  /// What a layout from before [seenApps] existed has seen: the first
  /// home screen's built-in apps.
  static const firstApps = {'keys_mouse', 'clipboard', 'library', 'chat', 'store', 'settings'};

  /// Which default home screen design this layout's [home] was last set
  /// from. When the bundled design changes, the default layout's home is
  /// reset to it once (see `LayoutController`). New layouts are current.
  final int homeVersion;

  /// The bundled default home screen's design version: 4 is page 1 filled
  /// by the trackpad (4×4) and the clipboard widget (4×2), page 2 Ask AI
  /// and the library at 4×2 each (2026-11-29; 3 had a 4×4 library, 2 had
  /// icons under a 4×1 clipboard row).
  static const currentHomeVersion = 5;

  Layout({
    required this.name,
    this.theme = const ThemeSpec(),
    HomeSpec? home,
    required this.pages,
    this.legacy = false,
    this.seenApps = firstApps,
    this.homeVersion = currentHomeVersion,
  }) : home = home ?? HomeSpec.empty;

  factory Layout.fromJson(Map<String, Object?> j) {
    final format = _get(j, 'format', 1);
    return Layout(
      name: _get(j, 'name', 'Layout'),
      theme: switch (j['theme']) {
        final Map<Object?, Object?> t => ThemeSpec.fromJson(t.cast()),
        _ => const ThemeSpec(),
      },
      home: switch (j['home']) {
        final Map<Object?, Object?> h => HomeSpec.fromJson(h.cast()),
        _ => null,
      },
      pages: [for (final p in _maps(j['pages'])) PageSpec.fromJson(p)],
      legacy: format < 2,
      seenApps: switch (j['seenApps']) {
        final List<Object?> l => {...l.whereType<String>()},
        _ => firstApps,
      },
      homeVersion: _get(j, 'homeVersion', 1),
    );
  }

  Map<String, Object?> toJson() => {
    'format': layoutFormat,
    'name': name,
    'theme': theme.toJson(),
    'home': home.toJson(),
    'seenApps': [...seenApps],
    'homeVersion': homeVersion,
    'pages': [for (final p in pages) p.toJson()],
  };

  PageSpec? page(String id) => pages.where((p) => p.id == id).firstOrNull;

  Layout copyWith({
    String? name,
    ThemeSpec? theme,
    HomeSpec? home,
    List<PageSpec>? pages,
    Set<String>? seenApps,
    int? homeVersion,
  }) => Layout(
    name: name ?? this.name,
    theme: theme ?? this.theme,
    home: home ?? this.home,
    pages: pages ?? this.pages,
    seenApps: seenApps ?? this.seenApps,
    homeVersion: homeVersion ?? this.homeVersion,
  );
}

/// One of a page's tabs: a named set of its sections. A page with tabs shows
/// a row of them under its header and one tab's sections at a time.
class PageTab {
  final String id;
  final String title;

  /// A name from the icon catalogue (`icons.dart`); empty for none.
  final String icon;

  const PageTab({required this.id, required this.title, this.icon = ''});

  factory PageTab.fromJson(Map<String, Object?> j) => PageTab(
    id: _get(j, 'id', '') == '' ? newId() : j['id']! as String,
    title: _get(j, 'title', 'TAB'),
    icon: _get(j, 'icon', ''),
  );

  Map<String, Object?> toJson() => {'id': id, 'title': title, if (icon.isNotEmpty) 'icon': icon};
}

/// The background drawn behind a page. Every page gets the dot grid unless
/// it asks for plain, so apps look alike.
enum PageBackground { plain, grid }

/// One page: a tab in the bar. Optional header (title, glider, small action
/// blocks), then sections top to bottom.
class PageSpec {
  final String id;

  /// The tab's label.
  final String title;

  /// The header's title, if not [title] (the clipboard page's tab says
  /// CLIPBOARD but its header says CLIPBRIDGE).
  final String? heading;

  /// A name from the icon catalogue (`icons.dart`).
  final String icon;

  /// Draws the title row with [headerActions] on the right.
  final bool showHeader;

  /// The glider mark before the title.
  final bool showMark;
  final List<BlockSpec> headerActions;
  final PageBackground background;

  /// Overrides the theme's accent on this page; null keeps it.
  final ThemeRole? accent;

  /// Tabs, each showing the sections whose [Section.tab] names it; sections
  /// naming no tab (or one that's gone) show on the first. Empty: no tabs.
  final List<PageTab> tabs;
  final List<Section> sections;

  const PageSpec({
    required this.id,
    required this.title,
    this.heading,
    this.icon = 'page',
    this.showHeader = true,
    this.showMark = false,
    this.headerActions = const [],
    this.background = PageBackground.grid,
    this.accent,
    this.tabs = const [],
    required this.sections,
  });

  factory PageSpec.fromJson(Map<String, Object?> j) => PageSpec(
    id: _get(j, 'id', '') == '' ? newId() : j['id']! as String,
    title: _get(j, 'title', 'PAGE'),
    heading: _get<String?>(j, 'heading', null),
    icon: _get(j, 'icon', 'page'),
    showHeader: _get(j, 'header', true),
    showMark: _get(j, 'mark', false),
    headerActions: [for (final b in _maps(j['actions'])) BlockSpec.fromJson(b)],
    background: PageBackground.values.asNameMap()[j['background']] ?? PageBackground.grid,
    accent: ThemeRole.values.asNameMap()[j['accent']],
    tabs: [for (final t in _maps(j['tabs'])) PageTab.fromJson(t)],
    sections: [for (final s in _maps(j['sections'])) Section.fromJson(s)],
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'heading': ?heading,
    'icon': icon,
    if (!showHeader) 'header': false,
    if (showMark) 'mark': true,
    if (headerActions.isNotEmpty) 'actions': [for (final b in headerActions) b.toJson()],
    if (background != PageBackground.grid) 'background': background.name,
    'accent': ?accent?.name,
    if (tabs.isNotEmpty) 'tabs': [for (final t in tabs) t.toJson()],
    'sections': [for (final s in sections) s.toJson()],
  };

  String get headingText => heading ?? title;

  /// The tab section [s] shows on: the one it names, else the first.
  String? tabOf(Section s) {
    if (tabs.isEmpty) return null;
    return tabs.any((t) => t.id == s.tab) ? s.tab : tabs.first.id;
  }

  /// The sections on tab [tabId], in order; every section when there are no tabs.
  List<Section> sectionsOn(String? tabId) => tabs.isEmpty
      ? sections
      : [
          for (final s in sections)
            if (tabOf(s) == tabId) s,
        ];

  /// Every block on the page, header actions first.
  Iterable<BlockSpec> get blocks => [...headerActions, for (final s in sections) ...s.blocks];

  PageSpec copyWith({
    String? title,
    String? Function()? heading,
    String? icon,
    bool? showHeader,
    bool? showMark,
    List<BlockSpec>? headerActions,
    PageBackground? background,
    ThemeRole? Function()? accent,
    List<PageTab>? tabs,
    List<Section>? sections,
  }) => PageSpec(
    id: id,
    title: title ?? this.title,
    heading: heading != null ? heading() : this.heading,
    icon: icon ?? this.icon,
    showHeader: showHeader ?? this.showHeader,
    showMark: showMark ?? this.showMark,
    headerActions: headerActions ?? this.headerActions,
    background: background ?? this.background,
    accent: accent != null ? accent() : this.accent,
    tabs: tabs ?? this.tabs,
    sections: sections ?? this.sections,
  );
}

/// A horizontal band of a page.
sealed class Section {
  final String id;

  /// The id of the [PageTab] it's on, for a page with tabs.
  final String? tab;

  const Section(this.id, {this.tab});

  factory Section.fromJson(Map<String, Object?> j) {
    final id = _get(j, 'id', '') == '' ? newId() : j['id']! as String;
    final tab = _get<String?>(j, 'tab', null);
    return switch (j['type']) {
      'grid' => GridSection(
        id: id,
        blocks: [for (final b in _maps(j['blocks'])) BlockSpec.fromJson(b)],
        docked: _get(j, 'dock', false),
        tab: tab,
      ),
      'fill' => switch (j['block']) {
        final Map<Object?, Object?> b => FillSection(
          id: id,
          block: BlockSpec.fromJson(b.cast()),
          flex: _get<int>(j, 'flex', 1).clamp(1, 10),
          tab: tab,
        ),
        _ => UnknownSection(id, j, tab: tab),
      },
      _ => UnknownSection(id, j, tab: tab),
    };
  }

  Map<String, Object?> toJson();

  List<BlockSpec> get blocks;
}

/// Blocks laid out on a [columns]-wide grid, left to right, wrapping.
class GridSection extends Section {
  static const columns = 4;

  @override
  final List<BlockSpec> blocks;

  /// Pinned to the bottom edge of the page, below everything else; the
  /// phone keyboard covers it rather than pushing it up (the clipboard
  /// page's send row). Only a page's last sections can be docked.
  final bool docked;

  const GridSection({required String id, required this.blocks, this.docked = false, String? tab})
    : super(id, tab: tab);

  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'tab': ?tab,
    'type': 'grid',
    if (docked) 'dock': true,
    'blocks': [for (final b in blocks) b.toJson()],
  };
}

/// One block that takes a [flex] share of the height left over after the
/// page's other sections, e.g. the trackpad or a list.
class FillSection extends Section {
  final BlockSpec block;
  final int flex;

  const FillSection({required String id, required this.block, this.flex = 1, String? tab})
    : super(id, tab: tab);

  @override
  List<BlockSpec> get blocks => [block];

  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'tab': ?tab,
    'type': 'fill',
    'flex': flex,
    'block': block.toJson(),
  };
}

/// A section type from a newer app: shown as unsupported, saved back unchanged.
class UnknownSection extends Section {
  final Map<String, Object?> raw;

  const UnknownSection(super.id, this.raw, {super.tab});

  @override
  List<BlockSpec> get blocks => const [];

  @override
  Map<String, Object?> toJson() => {...raw, 'id': id};
}

/// One module placed on a page. [span] is in grid columns (1 to
/// [GridSection.columns]); [rows] is 1 or 2 cell heights for cell-sized
/// modules. Both are ignored where they don't apply (fill sections, header).
class BlockSpec {
  final String id;

  /// The module's id in the registry, e.g. `trackpad`.
  final String module;
  final int span;
  final int rows;
  final BlockSettings settings;

  const BlockSpec({
    required this.id,
    required this.module,
    this.span = GridSection.columns,
    this.rows = 1,
    this.settings = const BlockSettings({}),
  });

  factory BlockSpec.fromJson(Map<String, Object?> j) => BlockSpec(
    id: _get(j, 'id', '') == '' ? newId() : j['id']! as String,
    module: _get(j, 'module', ''),
    span: _get<int>(j, 'span', GridSection.columns).clamp(1, GridSection.columns),
    rows: _get<int>(j, 'rows', 1).clamp(1, 2),
    settings: switch (j['settings']) {
      final Map<Object?, Object?> s => BlockSettings(s.cast()),
      _ => const BlockSettings({}),
    },
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'module': module,
    if (span != GridSection.columns) 'span': span,
    if (rows != 1) 'rows': rows,
    if (settings.raw.isNotEmpty) 'settings': settings.raw,
  };

  BlockSpec copyWith({int? span, int? rows, BlockSettings? settings}) => BlockSpec(
    id: id,
    module: module,
    span: span ?? this.span,
    rows: rows ?? this.rows,
    settings: settings ?? this.settings,
  );
}

/// A block's settings as stored: plain JSON values. Modules read them through
/// the typed getters, which fall back to a default for anything missing or
/// malformed, so a bad value never breaks a page. Keys a module doesn't know
/// are kept.
class BlockSettings {
  final Map<String, Object?> raw;

  const BlockSettings(this.raw);

  String string(String key, String fallback) => _get(raw, key, fallback);

  String? optionalString(String key) => _get<String?>(raw, key, null);

  bool flag(String key, bool fallback) => _get(raw, key, fallback);

  int integer(String key, int fallback, {int? min, int? max}) {
    final v = _get(raw, key, fallback);
    return v.clamp(min ?? v, max ?? v);
  }

  double number(String key, double fallback, {double? min, double? max}) {
    final v = switch (raw[key]) {
      final num n => n.toDouble(),
      _ => fallback,
    };
    return v.clamp(min ?? v, max ?? v);
  }

  /// A list of strings; null if the setting is missing or not a list.
  List<String>? strings(String key) => switch (raw[key]) {
    final List<Object?> l => [
      for (final e in l)
        if (e is String) e,
    ],
    _ => null,
  };

  Map<String, Object?>? map(String key) => switch (raw[key]) {
    final Map<Object?, Object?> m => m.cast(),
    _ => null,
  };

  BlockSettings withValue(String key, Object? value) =>
      BlockSettings({...raw, key: value}..removeWhere((_, v) => v == null));
}

/// A colour picked by role, not value, so it follows the theme and light/dark.
enum ThemeRole { primary, secondary, tertiary, error, neutral }

enum ThemeBrightness { system, light, dark }

enum HeadingFont { pixel, mono }

/// How a layout looks. [preset] names a built-in theme; [seed] (ARGB), if
/// set, replaces its colours with a generated scheme. The look itself is
/// built from this in step 3 of the plan.
class ThemeSpec {
  static const defaultPreset = 'mahogany';

  final String preset;
  final int? seed;
  final ThemeBrightness brightness;
  final HeadingFont headingFont;

  const ThemeSpec({
    this.preset = defaultPreset,
    this.seed,
    this.brightness = ThemeBrightness.system,
    this.headingFont = HeadingFont.pixel,
  });

  factory ThemeSpec.fromJson(Map<String, Object?> j) => ThemeSpec(
    preset: _get(j, 'preset', defaultPreset),
    seed: _get<int?>(j, 'seed', null),
    brightness: ThemeBrightness.values.asNameMap()[j['brightness']] ?? ThemeBrightness.system,
    headingFont: HeadingFont.values.asNameMap()[j['headingFont']] ?? HeadingFont.pixel,
  );

  Map<String, Object?> toJson() => {
    'preset': preset,
    'seed': ?seed,
    if (brightness != ThemeBrightness.system) 'brightness': brightness.name,
    if (headingFont != HeadingFont.pixel) 'headingFont': headingFont.name,
  };
}
