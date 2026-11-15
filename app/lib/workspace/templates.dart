import 'dart:convert';

import 'package:flutter/services.dart';

import 'model.dart';

/// Layouts bundled with the app (`assets/templates/*.json`), in the same
/// format as a saved or exported layout. Each can start a new layout, or
/// lend one of its pages to the layout being edited.
enum LayoutTemplate {
  /// Today's REMOTE, LIBRARY and CLIPBOARD tabs. Every install starts here.
  classic('classic', 'Classic', 'REMOTE, LIBRARY and CLIPBOARD: the app as it came.'),
  clipboardOnly('clipboard_only', 'Clipboard only', 'One page: send, get and history.'),
  presenter(
    'presenter',
    'Presenter',
    'Big previous and next, play for Keynote or PowerPoint, black screen, and a pointer.',
  ),
  developer(
    'developer',
    'Developer',
    'Open Terminal, copy, paste, undo, save, find and screenshot buttons, with REMOTE and CLIPBOARD.',
  ),
  trackpad('trackpad', 'Trackpad', 'A full-screen trackpad with the key bar and mouse buttons.');

  final String file;
  final String title;
  final String description;
  const LayoutTemplate(this.file, this.title, this.description);

  String get assetPath => 'assets/templates/$file.json';

  Future<Layout> load([AssetBundle? bundle]) async =>
      parse(await (bundle ?? rootBundle).loadString(assetPath));

  static Layout parse(String json) => Layout.fromJson((jsonDecode(json) as Map).cast());
}
