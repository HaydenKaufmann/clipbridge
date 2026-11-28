import 'dart:convert';

import 'package:flutter/services.dart';

import 'model.dart';

/// Home screen setups bundled with the app (`assets/templates/*.json`), in
/// the same format as a saved or exported layout.
enum LayoutTemplate {
  /// The trackpad (with its keyboard button) over the clipboard buttons on
  /// the first page; Ask AI over the library on the second. The system apps
  /// are on the fixed page before. Every install starts here.
  standard('home', 'Standard', 'Trackpad and clipboard, then Ask AI and your library.');

  final String file;
  final String title;
  final String description;
  const LayoutTemplate(this.file, this.title, this.description);

  String get assetPath => 'assets/templates/$file.json';

  Future<Layout> load([AssetBundle? bundle]) async =>
      parse(await (bundle ?? rootBundle).loadString(assetPath));

  static Layout parse(String json) => Layout.fromJson((jsonDecode(json) as Map).cast());
}
