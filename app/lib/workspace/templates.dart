import 'dart:convert';

import 'package:flutter/services.dart';

import 'model.dart';

/// Layouts bundled with the app (`assets/templates/*.json`), in the same
/// format as a saved layout.
enum LayoutTemplate {
  /// Today's REMOTE, LIBRARY and CLIPBOARD tabs. Every install starts here.
  classic('classic');

  final String file;
  const LayoutTemplate(this.file);

  String get assetPath => 'assets/templates/$file.json';

  Future<Layout> load([AssetBundle? bundle]) async =>
      parse(await (bundle ?? rootBundle).loadString(assetPath));

  static Layout parse(String json) => Layout.fromJson((jsonDecode(json) as Map).cast());
}
