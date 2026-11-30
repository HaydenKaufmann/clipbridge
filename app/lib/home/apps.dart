import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai/chat_screen.dart';
import '../ai/chat_widget.dart';
import '../screens/dongles_screen.dart';
import '../share/share_screen.dart';
import '../state/layout_controller.dart';
import '../store/extension_manifest.dart';
import '../store/extension_store.dart';
import '../store/store_screen.dart';
import '../workspace/model.dart';
import 'app_widgets.dart';
import 'home_model.dart';
import 'settings_screen.dart';

/// Where an app comes from.
enum AppKind {
  /// Comes with the app and can't be removed: Dongles, Settings, Store.
  system,

  /// Comes with the app: Remote, Clipboard, Library.
  builtIn,

  /// Installed from the store.
  extension,

  /// Made by the user: a page of their own.
  custom,
}

/// What a widget's builder gets.
class TileContext {
  final AppSpec app;
  final HomeTile tile;

  /// The app's page as the active layout has it.
  final PageSpec? page;

  const TileContext({required this.app, required this.tile, this.page});

  TileSize get size => tile.size;
}

/// Something an app can show on the home screen at more than icon size.
class AppWidgetSpec {
  final String id;
  final String name;
  final String description;

  /// Sizes it can take, smallest first. Never [TileSize.icon].
  final List<TileSize> sizes;

  /// Takes every touch it gets (a trackpad), so swiping on it doesn't turn
  /// the home page; long-press its label for its menu.
  final bool capturesTouch;

  /// Only does anything with a dongle connected: without one the home
  /// screen dims it and shows how to connect one.
  final bool needsDongle;
  final Widget Function(BuildContext context, TileContext tile) build;

  const AppWidgetSpec({
    required this.id,
    required this.name,
    required this.description,
    required this.sizes,
    this.capturesTouch = false,
    this.needsDongle = false,
    required this.build,
  });
}

/// An app on the home screen. Either it opens a [page] made of blocks (the
/// user can change it, and the layout keeps the change), or a [screen] of
/// its own (the system apps).
class AppSpec {
  final String id;
  final String name;

  /// A pixel icon name, or a page icon name.
  final String icon;
  final ThemeRole accent;
  final AppKind kind;
  final PageSpec? page;
  final WidgetBuilder? screen;
  final List<AppWidgetSpec> widgets;

  /// Set for store apps.
  final ExtensionManifest? manifest;

  /// Whether it can have tiles on the editable home pages. The system apps
  /// (see [systemPageApps]) can't: they're always on the fixed page before
  /// the first one.
  final bool onHome;

  const AppSpec({
    required this.id,
    required this.name,
    required this.icon,
    this.accent = ThemeRole.primary,
    required this.kind,
    this.page,
    this.screen,
    this.widgets = const [],
    this.manifest,
    this.onHome = true,
  }) : assert((page == null) != (screen == null));

  /// Whether its tiles can be taken off the home screen.
  bool get removable => onHome;

  /// Its page as [layout] has it: the user's version, else the default.
  PageSpec? pageIn(Layout layout) => page == null ? null : layout.page(id) ?? page;

  AppWidgetSpec? widget(String id) => widgets.where((w) => w.id == id).firstOrNull;

  /// The widgets that come in [size].
  Iterable<AppWidgetSpec> widgetsFor(TileSize size) => widgets.where((w) => w.sizes.contains(size));

  /// Every size a tile of this app can be: icon, then its widgets' sizes.
  List<TileSize> get sizes => [
    TileSize.icon,
    for (final s in TileSize.values)
      if (s != TileSize.icon && widgets.any((w) => w.sizes.contains(s))) s,
  ];
}

/// The apps on the fixed page before the first home page, in order: always
/// there, and only there.
const systemPageApps = [AppIds.store, ...defaultExtensionIds, AppIds.share, AppIds.settings];

/// Apps that were on the system page once, whose tiles saved layouts lose.
/// Dongles left it for Share: the dongle bar at the top opens it.
const retiredSystemApps = [...systemPageApps, AppIds.dongles];

abstract final class AppIds {
  static const keysMouse = 'keys_mouse';
  static const clipboard = 'clipboard';

  /// Retired: History merged into Clipboard (see [RetiredApps]).
  static const history = 'history';
  static const dongles = 'dongles';
  static const share = 'share';
  static const settings = 'settings';
  static const store = 'store';
  static const chat = 'chat';

  /// Built in since it was the store's Library & Macros extension, under
  /// the same id so its icon, widget and any saved page carry over.
  static const library = 'library';
}

/// Every app the active layout can show: system and built-in apps,
/// installed extensions, then the user's own pages, by id.
class AppCatalog {
  final Map<String, AppSpec> byId;

  const AppCatalog(this.byId);

  AppSpec? operator [](String id) => byId[id];

  Iterable<AppSpec> get all => byId.values;
}

final appCatalogProvider = Provider<AppCatalog>((ref) {
  final layout = ref.watch(activeLayoutProvider).value?.layout;
  final installed = ref.watch(installedExtensionsProvider).value ?? const [];
  return buildCatalog(layout: layout, installed: installed);
});

AppCatalog buildCatalog({Layout? layout, List<ExtensionManifest> installed = const []}) {
  final apps = <String, AppSpec>{for (final a in builtInApps) a.id: a};
  for (final m in installed) {
    apps.putIfAbsent(m.id, () => extensionApp(m));
  }
  for (final p in layout?.pages ?? const <PageSpec>[]) {
    apps.putIfAbsent(
      p.id,
      () => AppSpec(
        id: p.id,
        name: p.title,
        icon: p.icon,
        accent: p.accent ?? ThemeRole.primary,
        kind: AppKind.custom,
        page: p,
      ),
    );
  }
  return AppCatalog(apps);
}

AppSpec extensionApp(ExtensionManifest m) => AppSpec(
  id: m.id,
  name: m.name,
  icon: m.icon,
  accent: m.accent,
  kind: AppKind.extension,
  page: m.page,
  manifest: m,
  onHome: !defaultExtensionIds.contains(m.id),
  widgets: [
    for (final w in m.widgets)
      AppWidgetSpec(
        id: w.id,
        name: w.name,
        description: w.description,
        sizes: w.sizes,
        capturesTouch: w.blocks.any((b) => b.module == 'trackpad'),
        build: (_, t) => BlocksTile(blocks: w.blocks, page: t.page ?? m.page, size: t.size),
      ),
  ],
);

PageSpec _page(Map<String, Object?> json) => PageSpec.fromJson(json);

final _libraryPage = _page({
  'id': AppIds.library,
  'title': 'LIBRARY',
  'icon': 'library',
  'background': 'grid',
  'actions': [
    {'id': 'lib-new', 'module': 'library_new'},
    {
      'id': 'lib-help',
      'module': 'help',
      'settings': {'topic': 'library'},
    },
  ],
  'sections': [
    {
      'id': 'lib-top',
      'type': 'grid',
      'blocks': [
        {'id': 'lib-search', 'module': 'library_search'},
        {'id': 'lib-chips', 'module': 'library_chips'},
      ],
    },
    {
      'id': 'lib-items',
      'type': 'fill',
      'flex': 1,
      'block': {'id': 'lib-list', 'module': 'library_list'},
    },
  ],
});

final builtInApps = <AppSpec>[
  AppSpec(
    id: AppIds.keysMouse,
    name: 'Remote',
    icon: 'mouse',
    kind: AppKind.builtIn,
    page: _page({
      'id': AppIds.keysMouse,
      'title': 'REMOTE',
      'icon': 'remote',
      'actions': [
        {'id': 'km-keyboard', 'module': 'keyboard_toggle', 'span': 1},
        {
          'id': 'km-help',
          'module': 'help',
          'settings': {'topic': 'remote'},
        },
      ],
      'sections': [
        {
          'id': 'km-top',
          'type': 'grid',
          'blocks': [
            {
              'id': 'km-notice',
              'module': 'connect_notice',
              'settings': {'message': 'Connect to a paired dongle to use the trackpad.'},
            },
            {'id': 'km-keys', 'module': 'key_bar'},
          ],
        },
        {
          'id': 'km-pad',
          'type': 'fill',
          'flex': 1,
          'block': {'id': 'km-trackpad', 'module': 'trackpad'},
        },
        {
          'id': 'km-bottom',
          'type': 'grid',
          'blocks': [
            {'id': 'km-buttons', 'module': 'mouse_buttons'},
          ],
        },
      ],
    }),
    widgets: [
      AppWidgetSpec(
        id: 'trackpad',
        name: 'Trackpad',
        description: 'Move and click without opening the app.',
        sizes: const [TileSize.small, TileSize.medium, TileSize.large],
        capturesTouch: true,
        needsDongle: true,
        build: (_, t) => TrackpadTile(size: t.size),
      ),
      AppWidgetSpec(
        id: 'keyboard',
        name: 'Keyboard',
        description: 'Type live on your computer, right from the home screen.',
        sizes: const [TileSize.wide2, TileSize.wide3, TileSize.wide4],
        build: (_, t) => KeyboardTile(size: t.size),
      ),
      AppWidgetSpec(
        id: 'keys',
        name: 'Key bar',
        description: 'Sticky modifiers, esc, tab and the arrows.',
        sizes: const [TileSize.wide4],
        needsDongle: true,
        build: (_, _) => const KeyBarTile(),
      ),
    ],
  ),
  AppSpec(
    id: AppIds.clipboard,
    name: 'Clipboard',
    icon: 'clipboard',
    kind: AppKind.builtIn,
    page: _page({
      'id': AppIds.clipboard,
      'title': 'CLIPBOARD',
      'icon': 'clipboard',
      'background': 'grid',
      'actions': [
        {
          'id': 'cb-help',
          'module': 'help',
          'settings': {'topic': 'clipboard', 'walkthrough': true},
        },
      ],
      'sections': [
        {
          'id': 'cb-top',
          'type': 'grid',
          'blocks': [
            {'id': 'cb-search', 'module': 'history_search'},
          ],
        },
        {
          'id': 'cb-history',
          'type': 'fill',
          'flex': 1,
          'block': {'id': 'cb-list', 'module': 'history_list'},
        },
        {
          'id': 'cb-bottom',
          'type': 'grid',
          'dock': true,
          'blocks': [
            {'id': 'cb-progress', 'module': 'transfer_progress'},
            // Two rows: SEND CLIPBOARD, then GET and WRITE.
            {'id': 'cb-send', 'module': 'send_clipboard', 'span': 4},
            {'id': 'cb-fetch', 'module': 'fetch_clipboard', 'span': 2},
            {'id': 'cb-compose', 'module': 'compose', 'span': 2},
          ],
        },
      ],
    }),
    widgets: [
      AppWidgetSpec(
        id: 'send',
        name: 'Send clipboard',
        description: 'One tap sends what your phone last copied.',
        sizes: const [TileSize.wide2, TileSize.wide3, TileSize.wide4, TileSize.small],
        needsDongle: true,
        build: (_, t) => SendTile(size: t.size),
      ),
      AppWidgetSpec(
        id: 'actions',
        name: 'Send, get and type',
        description: 'Send your clipboard, get the computer\'s, or type something.',
        sizes: const [TileSize.wide4, TileSize.medium],
        needsDongle: true,
        build: (_, t) => ClipboardActionsTile(size: t.size),
      ),
      AppWidgetSpec(
        id: 'recent',
        name: 'Recent',
        description: 'Your latest clips; tap one to send it again.',
        sizes: const [TileSize.small, TileSize.medium, TileSize.large],
        build: (_, t) => RecentClipsTile(size: t.size),
      ),
    ],
  ),
  AppSpec(
    id: AppIds.library,
    name: 'Library',
    icon: 'bookmark',
    kind: AppKind.builtIn,
    page: _libraryPage,
    widgets: [
      AppWidgetSpec(
        id: 'items',
        name: 'Library',
        description: 'Your saved snippets, shortcuts and macros; tap to send.',
        sizes: const [TileSize.medium, TileSize.large],
        build: (_, t) => BlocksTile(
          blocks: [
            BlockSpec.fromJson(const {'id': 'w-lib', 'module': 'library_list'}),
          ],
          page: t.page ?? _libraryPage,
          size: t.size,
        ),
      ),
    ],
  ),
  AppSpec(
    id: AppIds.chat,
    name: 'Ask AI',
    icon: 'chat',
    kind: AppKind.system,
    screen: (_) => const ChatsScreen(),
    widgets: [
      AppWidgetSpec(
        id: 'prompt',
        name: 'Ask AI',
        description: 'Describe a tool and start a chat right from the home screen.',
        sizes: const [TileSize.wide4, TileSize.medium],
        build: (_, t) => ChatPromptTile(size: t.size),
      ),
    ],
  ),
  AppSpec(
    id: AppIds.dongles,
    name: 'Dongles',
    icon: 'dongle',
    accent: ThemeRole.secondary,
    kind: AppKind.system,
    screen: (_) => const DonglesScreen(),
    onHome: false,
  ),
  AppSpec(
    id: AppIds.share,
    name: 'Share',
    icon: 'share',
    accent: ThemeRole.secondary,
    kind: AppKind.system,
    screen: (_) => const ShareScreen(),
    onHome: false,
  ),
  AppSpec(
    id: AppIds.store,
    name: 'Store',
    icon: 'store',
    accent: ThemeRole.tertiary,
    kind: AppKind.system,
    screen: (_) => const StoreScreen(),
    onHome: false,
  ),
  AppSpec(
    id: AppIds.settings,
    name: 'Settings',
    icon: 'gear',
    accent: ThemeRole.neutral,
    kind: AppKind.system,
    screen: (_) => const SettingsScreen(),
    onHome: false,
  ),
];
