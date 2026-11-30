import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../home/app_screen.dart';
import '../home/apps.dart';
import '../state/dongle_controller.dart';
import '../state/library_controller.dart';
import '../state/navigation.dart';
import '../widgets/cb_widgets.dart';
import '../widgets/status_card.dart';
import '../widgets/walkthrough.dart';
import '../commands/output_view.dart';
import 'model.dart';
import 'modules/action_button.dart';
import 'modules/agent_status.dart';
import 'modules/action_button_settings.dart';
import 'modules/block_settings_editors.dart';
import 'modules/clipboard_buttons.dart';
import 'modules/help_topics.dart';
import 'modules/history_list.dart';
import 'modules/key_bar.dart';
import 'modules/library_list.dart';
import 'modules/live_keyboard.dart';
import 'modules/mouse_buttons.dart';
import 'modules/not_connected_notice.dart';
import 'modules/note_block.dart';
import 'modules/trackpad.dart';

/// Where a block can be put.
enum Placement {
  /// In a grid section.
  grid,

  /// Alone in a fill section, taking a share of the leftover height.
  fill,

  /// As a small square button in the page header.
  header,
}

/// How tall a block is in a grid section.
enum BlockHeight {
  /// [cellHeight] per row of the block's `rows`. A one-column block of a
  /// module with `square` set is a square of that size, and the row's other
  /// blocks share the rest of the width.
  cell,

  /// Its own natural height, e.g. a search box or the key bar. Always the
  /// full width of the grid.
  natural,
}

/// Groups in the block picker.
enum ModuleGroup {
  remote('Remote'),
  clipboard('Clipboard'),
  library('Library'),
  page('Other'),

  /// Builder pieces most people never need; the picker folds them away.
  advanced('Advanced');

  final String label;
  const ModuleGroup(this.label);
}

/// What a module's builder gets: the block, the page it's on, and where.
class BlockContext {
  final BlockSpec block;
  final PageSpec page;
  final Placement placement;

  const BlockContext({required this.block, required this.page, required this.placement});

  BlockSettings get settings => block.settings;
}

/// A kind of block. The builder draws it to fill the space the page gives
/// it; the page adds the spacing between blocks.
class ModuleSpec {
  static const cellHeight = 54.0;

  final String id;
  final String name;
  final String description;
  final IconData icon;
  final ModuleGroup group;
  final Set<Placement> placements;

  /// The grid widths (in columns) it can take; the first is the default.
  /// Natural-height modules always take the full width.
  final List<int> spans;
  final BlockHeight height;

  /// A one-column cell block is drawn square (see [BlockHeight.cell]).
  final bool square;

  /// Needs the page's hidden live-keyboard field (the page adds one).
  final bool usesLiveKeyboard;

  /// Draws to the screen edges and handles its own side padding (lists and
  /// horizontal scrollers); the page doesn't inset it.
  final bool bleed;

  /// When the block is shown at all; while this is false the page leaves it
  /// out entirely, spacing included. Null means always.
  final bool Function(WidgetRef ref, BlockContext block)? shownWhen;

  /// Settings a new block starts with.
  final Map<String, Object?> defaultSettings;

  /// Opens this module's settings and returns the new ones, or null if
  /// dismissed. Null for modules with nothing to set.
  final Future<BlockSettings?> Function(BuildContext context, BlockSpec block)? editSettings;

  /// A new block opens its settings straight away, and isn't added if
  /// they're dismissed (a tool button with no action does nothing).
  final bool setUpWhenAdded;
  final Widget Function(BuildContext context, BlockContext block) build;

  const ModuleSpec({
    required this.id,
    required this.name,
    required this.description,
    required this.icon,
    required this.group,
    required this.placements,
    this.spans = const [GridSection.columns],
    this.height = BlockHeight.natural,
    this.square = false,
    this.usesLiveKeyboard = false,
    this.bleed = false,
    this.shownWhen,
    this.defaultSettings = const {},
    this.editSettings,
    this.setUpWhenAdded = false,
    required this.build,
  });

  /// A new block of this module with its default size and settings.
  BlockSpec newBlock() => BlockSpec(
    id: newId(),
    module: id,
    span: height == BlockHeight.natural ? GridSection.columns : spans.first,
    settings: BlockSettings(defaultSettings),
  );

  bool canGo(Placement p) => placements.contains(p);
}

/// The modules the app knows, by id.
class ModuleRegistry {
  final Map<String, ModuleSpec> _byId;

  ModuleRegistry(Iterable<ModuleSpec> modules) : _byId = {for (final m in modules) m.id: m};

  /// The module for [id], or null if this version doesn't have it (the page
  /// shows such blocks as unsupported and keeps them).
  ModuleSpec? operator [](String id) => _byId[id];

  Iterable<ModuleSpec> get all => _byId.values;

  Iterable<ModuleSpec> placeableIn(Placement p) => all.where((m) => m.canGo(p));
}

final moduleRegistryProvider = Provider<ModuleRegistry>((_) => builtInModules);

final builtInModules = ModuleRegistry([
  // Remote
  ModuleSpec(
    id: 'trackpad',
    name: 'Trackpad',
    description: 'Move, click and scroll on your computer.',
    icon: Icons.touch_app_outlined,
    group: ModuleGroup.remote,
    placements: const {Placement.fill},
    build: (_, _) => const Trackpad(),
  ),
  ModuleSpec(
    id: 'mouse_buttons',
    name: 'Mouse buttons',
    description: 'LEFT and RIGHT; hold to drag.',
    icon: Icons.mouse_outlined,
    group: ModuleGroup.remote,
    placements: const {Placement.grid},
    build: (_, _) => const MouseButtons(),
  ),
  ModuleSpec(
    id: 'key_bar',
    name: 'Key bar',
    description: 'Sticky ⌘ ⌃ ⌥ ⇧ and keys like esc, tab and the arrows.',
    icon: Icons.keyboard_command_key,
    group: ModuleGroup.remote,
    placements: const {Placement.grid},
    build: (_, b) => KeyBar(
      mods: switch (b.settings.strings('mods')) {
        final ids? => KeyBar.modsById(ids),
        null => KeyBar.allMods,
      },
      keys: switch (b.settings.strings('keys')) {
        final ids? => KeyBar.keysById(ids),
        null => KeyBar.allKeys,
      },
      padding: const EdgeInsets.fromLTRB(20, 0, 14, 0),
    ),
    bleed: true,
    editSettings: editKeyBar,
  ),
  ModuleSpec(
    id: 'keyboard_toggle',
    name: 'Keyboard',
    description: 'Shows the phone keyboard and types live on your computer.',
    icon: Icons.keyboard_outlined,
    group: ModuleGroup.remote,
    placements: const {Placement.header, Placement.grid},
    spans: const [1],
    height: BlockHeight.cell,
    square: true,
    usesLiveKeyboard: true,
    build: (_, _) => const LiveKeyboardButton(),
  ),
  ModuleSpec(
    id: 'keyboard_pad',
    name: 'Typing pad',
    description: 'A big area that shows the phone keyboard to type live on your computer.',
    icon: Icons.keyboard_alt_outlined,
    group: ModuleGroup.remote,
    placements: const {Placement.fill},
    usesLiveKeyboard: true,
    build: (_, _) => const KeyboardPad(),
  ),
  ModuleSpec(
    id: 'agent_status',
    name: 'Agent status',
    description: 'Whether the desktop agent is running on the computer; tap it to test it.',
    icon: Icons.lan_outlined,
    group: ModuleGroup.advanced,
    placements: const {Placement.grid},
    spans: const [4, 2],
    height: BlockHeight.cell,
    build: (_, _) => const AgentStatus(),
  ),
  ModuleSpec(
    id: 'connect_notice',
    name: 'Not connected notice',
    description: 'A note that shows only while no dongle is connected.',
    icon: Icons.info_outline,
    group: ModuleGroup.advanced,
    placements: const {Placement.grid},
    defaultSettings: const {'message': 'Connect to a paired dongle to use this page.'},
    shownWhen: (ref, _) => !ref.watch(dongleProvider.select((s) => s.canSend)),
    editSettings: editNoticeMessage,
    build: (_, b) => NotConnectedNotice(
      message: b.settings.string('message', 'Connect to a paired dongle to use this page.'),
      padding: EdgeInsets.zero,
    ),
  ),

  // Clipboard
  ModuleSpec(
    id: 'send_clipboard',
    name: 'Send clipboard',
    description: 'Sends whatever your phone last copied: text or an image.',
    icon: Icons.content_paste_go,
    group: ModuleGroup.clipboard,
    placements: const {Placement.grid},
    spans: const [2, 3, 4],
    height: BlockHeight.cell,
    build: (_, _) => const SendClipboardButton(),
  ),
  ModuleSpec(
    id: 'fetch_clipboard',
    name: 'Get computer clipboard',
    description: 'Copies your computer\'s clipboard onto this phone (needs the agent).',
    icon: Icons.download_outlined,
    group: ModuleGroup.clipboard,
    placements: const {Placement.grid, Placement.header},
    spans: const [1, 2, 3, 4],
    height: BlockHeight.cell,
    square: true,
    build: (_, b) => FetchClipboardButton(
      size: b.placement == Placement.header ? 44 : 54,
      labeled: b.placement == Placement.grid && b.block.span >= 2,
    ),
  ),
  ModuleSpec(
    id: 'compose',
    name: 'Type to send',
    description: 'Type something on the phone and send it.',
    icon: Icons.edit_outlined,
    group: ModuleGroup.clipboard,
    placements: const {Placement.grid, Placement.header},
    spans: const [1, 2, 3, 4],
    height: BlockHeight.cell,
    square: true,
    build: (_, b) => ComposeButton(
      size: b.placement == Placement.header ? 44 : 54,
      labeled: b.placement == Placement.grid && b.block.span >= 2,
    ),
  ),
  ModuleSpec(
    id: 'transfer_progress',
    name: 'Transfer progress',
    description: 'A thin bar while something is being sent.',
    icon: Icons.linear_scale,
    group: ModuleGroup.advanced,
    placements: const {Placement.grid},
    bleed: true,
    shownWhen: (ref, _) => ref.watch(dongleProvider.select((s) => s.progress)) != null,
    build: (_, _) => const TransferProgressBar(),
  ),
  ModuleSpec(
    id: 'history_search',
    name: 'History search',
    description: 'Filters the history lists on every page.',
    icon: Icons.search,
    group: ModuleGroup.clipboard,
    placements: const {Placement.grid},
    build: (_, _) => const HistorySearchField(),
  ),
  ModuleSpec(
    id: 'history_list',
    name: 'History',
    description: 'What you\'ve sent: tap to send again, hold for more.',
    icon: Icons.history,
    group: ModuleGroup.clipboard,
    placements: const {Placement.fill},
    bleed: true,
    build: (_, _) => const HistoryList(),
  ),

  // Library
  ModuleSpec(
    id: 'library_search',
    name: 'Library search',
    description: 'Filters the library lists on every page.',
    icon: Icons.search,
    group: ModuleGroup.library,
    placements: const {Placement.grid},
    build: (_, _) => const LibrarySearchField(),
  ),
  ModuleSpec(
    id: 'library_chips',
    name: 'Categories',
    description: 'Pick which category the library list shows; hold one to edit it.',
    icon: Icons.label_outline,
    group: ModuleGroup.library,
    placements: const {Placement.grid},
    bleed: true,
    build: (_, _) => const LibraryCategoryChips(padding: EdgeInsets.fromLTRB(20, 0, 14, 0)),
  ),
  ModuleSpec(
    id: 'library_list',
    name: 'Library',
    description: 'Saved text, shortcuts and macros: tap to send or play.',
    icon: Icons.bookmarks_outlined,
    group: ModuleGroup.library,
    placements: const {Placement.fill},
    bleed: true,
    // `category`: show only this category id instead of following the chips.
    editSettings: editLibraryList,
    build: (_, b) => LibraryList(category: _category(b)),
  ),
  ModuleSpec(
    id: 'library_new',
    name: 'New library item',
    description: 'Adds an item, or imports a DuckyScript, into the selected category.',
    icon: Icons.add,
    group: ModuleGroup.library,
    placements: const {Placement.header},
    build: (_, _) => const _LibraryHeaderButton(import: false),
  ),
  ModuleSpec(
    id: 'library_import',
    name: 'Import DuckyScript',
    description: 'Imports a DuckyScript as a macro.',
    icon: Icons.file_open_outlined,
    group: ModuleGroup.advanced,
    placements: const {Placement.header},
    build: (_, _) => const _LibraryHeaderButton(import: true),
  ),

  // Page
  ModuleSpec(
    id: 'action_button',
    name: 'Button',
    description: 'One tap: a library item or your own steps, the clipboard, or another page.',
    icon: Icons.bolt,
    group: ModuleGroup.page,
    placements: const {Placement.grid, Placement.header},
    spans: const [1, 2, 3, 4],
    height: BlockHeight.cell,
    square: true,
    editSettings: editActionButton,
    setUpWhenAdded: true,
    build: (_, b) => ActionButtonBlock(block: b),
  ),
  ModuleSpec(
    id: 'output',
    name: 'Output',
    description: 'What this app\'s commands printed: a tidy report, the raw output, earlier runs.',
    icon: Icons.terminal,
    group: ModuleGroup.advanced,
    placements: const {Placement.grid},
    build: (_, b) => OutputBlock(appId: b.page.id, appName: b.page.title),
  ),
  ModuleSpec(
    id: 'note',
    name: 'Note',
    description: 'Text that explains: what a button does, its command, when to use it.',
    icon: Icons.notes,
    group: ModuleGroup.page,
    placements: const {Placement.grid},
    defaultSettings: const {'text': 'A note about this page.'},
    editSettings: editNote,
    build: (_, b) => NoteBlock(
      title: b.settings.string('title', ''),
      text: b.settings.string('text', ''),
      code: b.settings.string('code', ''),
    ),
  ),
  ModuleSpec(
    id: 'status_card',
    name: 'Dongle status',
    description: 'Which dongle is connected and how; tap for the dongle list.',
    icon: Icons.usb_rounded,
    group: ModuleGroup.page,
    placements: const {Placement.grid},
    build: (context, _) =>
        StatusCard(onOpenDetails: () => unawaited(openApp(context, AppIds.dongles))),
  ),
  ModuleSpec(
    id: 'help',
    name: 'Help',
    description: 'A "?" button with tips on a topic.',
    icon: Icons.help_outline,
    group: ModuleGroup.page,
    placements: const {Placement.header},
    defaultSettings: const {'topic': 'clipboard'},
    editSettings: editHelp,
    build: (_, b) => _HelpBlock(
      topic: HelpTopic.values.asNameMap()[b.settings.string('topic', '')] ?? HelpTopic.clipboard,
      walkthrough: b.settings.flag('walkthrough', false),
    ),
  ),
]);

int? _category(BlockContext b) => switch (b.settings.raw['category']) {
  final int id => id,
  _ => null,
};

class _LibraryHeaderButton extends ConsumerWidget {
  final bool import;

  const _LibraryHeaderButton({required this.import});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(libraryProvider.select((l) => l.hasValue));
    return SquareIconButton(
      tooltip: import ? 'Import DuckyScript' : 'Add to library',
      onPressed: !loaded
          ? null
          : () => import ? importDuckyScript(context, ref) : addToLibrary(context, ref),
      child: Icon(import ? Icons.file_open_outlined : Icons.add),
    );
  }
}

class _HelpBlock extends ConsumerWidget {
  final HelpTopic topic;
  final bool walkthrough;

  const _HelpBlock({required this.topic, required this.walkthrough});

  @override
  Widget build(BuildContext context, WidgetRef ref) => HelpButton(
    onPressed: () => showHelpSheet(
      context,
      title: topic.title,
      tips: topic.tips,
      onReplayWalkthrough: walkthrough ? ref.read(walkthroughProvider.notifier).start : null,
      onEditPage: () => ref.read(editModeProvider.notifier).set(true),
    ),
  );
}
