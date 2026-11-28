import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import 'package:clipbridge/state/layout_controller.dart';
import 'package:clipbridge/workspace/layout_repository.dart';
import 'package:clipbridge/workspace/model.dart';
import 'package:clipbridge/workspace/templates.dart';

/// The bundled starting home screen, read from disk (bundle loads don't
/// complete under the widget-test clock).
Layout standardLayout() =>
    LayoutTemplate.parse(File(LayoutTemplate.standard.assetPath).readAsStringSync());

/// The three pages the app had before the home screen (REMOTE, LIBRARY and
/// CLIPBOARD, ids `remote`, `library`, `clipboard`) with an icon for each on
/// the home screen: a layout with real pages for page-level tests.
Layout classicLayout() =>
    LayoutTemplate.parse(File('test/support/classic.json').readAsStringSync());

/// Shows [layout] (Classic by default) without touching the database.
Override activeLayout([Layout? layout]) => activeLayoutProvider.overrideWithValue(
  AsyncData(StoredLayout(id: 1, layout: layout ?? classicLayout(), isDefault: true)),
);

/// Loads bundled templates from disk instead of the asset bundle.
Override templatesFromDisk() => templateLoaderProvider.overrideWithValue(
  (t) async => LayoutTemplate.parse(File(t.assetPath).readAsStringSync()),
);

/// Shows home screen page [index] (the standard layout keeps its app icons
/// on the second page).
Future<void> showHomePage(WidgetTester tester, int index) async {
  tester.widget<PageView>(find.byType(PageView)).controller!.jumpToPage(index);
  await tester.pumpAndSettle();
}
