import 'package:flutter/material.dart';

/// The tips a help block shows, by topic. A page's "?" button picks one.
enum HelpTopic {
  remote('REMOTE', [
    (Icons.pan_tool_alt_outlined, 'Drag one finger to move the pointer, two fingers to scroll.'),
    (Icons.touch_app_outlined, 'Tap to click. Tap with two fingers to right-click.'),
    (Icons.mouse_outlined, 'Hold LEFT while you drag on the pad to select or move things.'),
    (
      Icons.keyboard_outlined,
      'The keyboard button types live on your computer. Tap ⌘ ⌃ ⌥ ⇧ first for shortcuts like ⌘C.',
    ),
  ]),
  library('LIBRARY', [
    (
      Icons.text_fields,
      'TEXT items send like the clipboard: pasted with the agent, typed without it.',
    ),
    (Icons.keyboard_command_key, 'SHORTCUT items press one key combo on your computer, like ⌘⇧4.'),
    (
      Icons.playlist_play,
      'MACRO items play keys, text and pauses in order: ⌘space → "Terminal" → ↵.',
    ),
    (
      Icons.file_open_outlined,
      'Import a DuckyScript as a macro from a file or the clipboard; you review the steps '
          'before saving. Copy a macro out again from its ⋯ menu.',
    ),
    (Icons.touch_app_outlined, 'Tap an item to send or play it. Tap ⋯ to edit, copy or delete.'),
    (Icons.label_outline, 'Hold a category chip to rename it, lock it or delete it.'),
    (
      Icons.lock_outline,
      'Sensitive categories need Face ID to open, and lock again when you leave the app.',
    ),
  ]),
  clipboard('CLIPBOARD', [
    (
      Icons.content_paste_go,
      'SEND CLIPBOARD sends whatever your phone last copied: text or an image.',
    ),
    (
      Icons.download_outlined,
      'The arrow gets your computer\'s clipboard onto this phone. It needs the ClipBridge agent.',
    ),
    (Icons.edit_outlined, 'The pencil lets you type something to send instead.'),
    (
      Icons.touch_app_outlined,
      'Tap a history item to send it again. Hold it for more: copy, save, delete.',
    ),
    (
      Icons.bookmark_add_outlined,
      'Save the things you reuse to the LIBRARY, where you can name and sort them.',
    ),
    (Icons.swipe_left_outlined, 'Swipe an item left to delete it.'),
    (Icons.lock_outline, 'Everything is encrypted between this phone and your dongle.'),
  ]),
  pages('YOUR PAGES', [
    (
      Icons.dashboard_customize_outlined,
      'Hold an app\'s icon, then "Edit this app\'s page": add blocks, move or remove them, and set them up. DONE when you\'re finished.',
    ),
    (
      Icons.bolt,
      'Tool buttons do one thing: run a library item or your own keys and text, send or get the clipboard, or open an app.',
    ),
    (
      Icons.undo,
      'The bar at the bottom has undo, the theme, and the app\'s settings. Make apps of your own with + on the home screen.',
    ),
    (
      Icons.usb_rounded,
      'Each dongle can have its own home screen and theme: ⋯ beside it in Dongles, then Layout.',
    ),
    (
      Icons.ios_share,
      'Copy a layout as text to back it up or move it to another phone. Importing shows what its buttons press first.',
    ),
  ]);

  final String title;
  final List<(IconData, String)> tips;

  const HelpTopic(this.title, this.tips);
}
