import 'package:flutter/material.dart';

/// The icons pages and buttons can use, by the name stored in a layout.
/// A fixed list (not any Material icon) so icon fonts can be tree-shaken and
/// names stay stable across versions.
class BlockIcons {
  static const fallback = Icons.crop_square;

  static const all = <String, IconData>{
    'page': Icons.crop_square,
    'remote': Icons.desktop_mac_outlined,
    'library': Icons.bookmarks_outlined,
    'clipboard': Icons.content_paste_outlined,
    'send': Icons.content_paste_go,
    'download': Icons.download_outlined,
    'edit': Icons.edit_outlined,
    'keyboard': Icons.keyboard_outlined,
    'mouse': Icons.mouse_outlined,
    'trackpad': Icons.touch_app_outlined,
    'terminal': Icons.terminal,
    'code': Icons.code,
    'play': Icons.play_arrow,
    'pause': Icons.pause,
    'skip_next': Icons.skip_next,
    'skip_previous': Icons.skip_previous,
    'volume_up': Icons.volume_up_outlined,
    'volume_down': Icons.volume_down_outlined,
    'mute': Icons.volume_off_outlined,
    'slideshow': Icons.slideshow,
    'screenshot': Icons.screenshot_monitor_outlined,
    'search': Icons.search,
    'lock': Icons.lock_outline,
    'star': Icons.star_outline,
    'bolt': Icons.bolt,
    'mail': Icons.mail_outline,
    'link': Icons.link,
    'window': Icons.web_asset,
    'undo': Icons.undo,
    'redo': Icons.redo,
    'copy': Icons.copy,
    'paste': Icons.content_paste,
    'command': Icons.keyboard_command_key,
    'text': Icons.text_fields,
    'macro': Icons.playlist_play,
    'home': Icons.home_outlined,
    'settings': Icons.tune,
  };

  static IconData of(String name) => all[name] ?? fallback;
}
