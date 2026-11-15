import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import 'package:clipbridge/state/layout_controller.dart';
import 'package:clipbridge/workspace/layout_repository.dart';
import 'package:clipbridge/workspace/model.dart';
import 'package:clipbridge/workspace/templates.dart';

/// The Classic template, read from disk (bundle loads don't complete under
/// the widget-test clock).
Layout classicLayout() =>
    LayoutTemplate.parse(File(LayoutTemplate.classic.assetPath).readAsStringSync());

/// Shows [layout] (Classic by default) without touching the database.
Override activeLayout([Layout? layout]) => activeLayoutProvider.overrideWithValue(
  AsyncData(StoredLayout(id: 1, layout: layout ?? classicLayout(), isDefault: true)),
);

/// Loads bundled templates from disk instead of the asset bundle.
Override templatesFromDisk() => templateLoaderProvider.overrideWithValue(
  (t) async => LayoutTemplate.parse(File(t.assetPath).readAsStringSync()),
);
