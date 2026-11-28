import 'dart:convert';

import 'package:flutter/services.dart';

import 'model.dart';

/// Home screen setups bundled with the app (`assets/templates/*.json`), in
/// the same format as a saved or exported layout.
enum LayoutTemplate {
  /// The trackpad (with its keyboard button) and the Ask AI box on the
  /// first page, and the built-in apps on the second. Every install starts
  /// here.
  standard('home', 'Standard', 'Trackpad and Ask AI up front; the apps on page two.');

  final String file;
  final String title;
  final String description;
  const LayoutTemplate(this.file, this.title, this.description);

  String get assetPath => 'assets/templates/$file.json';

  Future<Layout> load([AssetBundle? bundle]) async =>
      parse(await (bundle ?? rootBundle).loadString(assetPath));

  static Layout parse(String json) => Layout.fromJson((jsonDecode(json) as Map).cast());
}
