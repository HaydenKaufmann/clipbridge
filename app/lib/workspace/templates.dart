import 'dart:convert';

import 'package:flutter/services.dart';

import 'model.dart';

/// Home screen setups bundled with the app (`assets/templates/*.json`), in
/// the same format as a saved or exported layout.
enum LayoutTemplate {
  /// Connection, send clipboard, trackpad and recent clips widgets, and the
  /// built-in apps. Every install starts here.
  standard(
    'home',
    'Standard',
    'The built-in apps, with connection, send, trackpad and recent widgets.',
  );

  final String file;
  final String title;
  final String description;
  const LayoutTemplate(this.file, this.title, this.description);

  String get assetPath => 'assets/templates/$file.json';

  Future<Layout> load([AssetBundle? bundle]) async =>
      parse(await (bundle ?? rootBundle).loadString(assetPath));

  static Layout parse(String json) => Layout.fromJson((jsonDecode(json) as Map).cast());
}
