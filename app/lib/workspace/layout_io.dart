import 'dart:convert';

import 'button_action.dart';
import 'layout_check.dart';
import 'layout_edits.dart';
import '../home/home_edits.dart';
import '../home/home_model.dart';
import 'model.dart';
import 'module_registry.dart';

/// Exporting and importing layouts and pages as JSON text, to copy between
/// phones or share. The format is the saved format plus a `kind` marker.

const _layoutKind = 'clipbridge-layout';
const _pageKind = 'clipbridge-page';

String exportLayout(Layout layout) =>
    const JsonEncoder.withIndent('  ').convert({'kind': _layoutKind, ...layout.toJson()});

String exportPage(PageSpec page) =>
    const JsonEncoder.withIndent('  ')
        .convert({'kind': _pageKind, 'format': layoutFormat, 'page': page.toJson()});

/// What a piece of imported text turned out to be.
sealed class Imported {
  const Imported();
}

class ImportedLayout extends Imported {
  final Layout layout;
  const ImportedLayout(this.layout);
}

class ImportedPage extends Imported {
  final PageSpec page;
  const ImportedPage(this.page);
}

/// What [parseImport] read, ready to save, and how many library-item
/// buttons it reset.
class ImportResult {
  final Imported imported;
  final int resetButtons;
  const ImportResult(this.imported, this.resetButtons);
}

/// Reads exported text. Throws a [FormatException] with a message for the
/// user if it isn't a ClipBridge layout or page.
///
/// What comes back is ready to save on this phone: fresh ids (so it can sit
/// beside what's there), and buttons that ran a library item reset, since
/// item numbers belong to the phone that made the export and could mean a
/// different item here.
ImportResult parseImport(String text) {
  final Object? json;
  try {
    json = jsonDecode(text.trim());
  } on FormatException {
    throw const FormatException('That isn\'t a ClipBridge layout: it isn\'t JSON.');
  }
  if (json is! Map) throw const FormatException('That isn\'t a ClipBridge layout.');
  final map = json.cast<String, Object?>();
  final page = map['page'];
  var reset = 0;
  PageSpec safe(PageSpec p) => _mapActions(p, (a) {
    if (a is! RunLibraryItem) return a;
    reset++;
    return null;
  });

  if (map['kind'] == _pageKind || (page is Map && map['pages'] == null)) {
    if (page is! Map) throw const FormatException('That page export is missing its page.');
    final imported = ImportedPage(safe(PageSpec.fromJson(page.cast())).withFreshIds());
    return ImportResult(imported, reset);
  }
  if (map['home'] is! Map && (map['pages'] is! List || (map['pages']! as List).isEmpty)) {
    throw const FormatException('That isn\'t a ClipBridge layout: it has no home screen or pages.');
  }
  final layout = _fromOlderApp(Layout.fromJson(map));
  final imported = ImportedLayout(layout.copyWith(pages: [for (final p in layout.pages) safe(p)]));
  return ImportResult(imported, reset);
}

/// Ids only need to be unique within a layout, and an import becomes a
/// layout of its own, so they're kept: tiles and app pages still match. A
/// layout from before the home screen gets one with an icon per page.
Layout _fromOlderApp(Layout l) {
  if (!l.legacy) return l;
  var home = HomeSpec.empty;
  for (final p in l.pages) {
    home = home.addIcon(p.id);
  }
  return l.copyWith(home: home);
}

PageSpec _mapActions(PageSpec page, ButtonAction? Function(ButtonAction) change) {
  var p = page;
  for (final b in page.blocks) {
    final raw = b.settings.map('action');
    if (raw == null) continue;
    final before = ButtonAction.fromJson(raw);
    final after = change(before);
    if (identical(after, before)) continue;
    p = p.updateBlock(
      b.id,
      (x) => x.copyWith(settings: x.settings.withValue('action', after?.toJson())),
    );
  }
  return p;
}

/// Something to show the user before an import is saved.
class ImportNote {
  final String title;
  final String detail;
  const ImportNote(this.title, this.detail);
}

/// What the user should look at before saving an import: every button that
/// presses keys or types (a label can say "Copy" and do something else),
/// buttons whose library item was reset, and blocks this version can't show.
List<ImportNote> reviewImport(ImportResult result, ModuleRegistry modules) {
  final layout = switch (result.imported) {
    ImportedLayout(:final layout) => layout,
    ImportedPage(:final page) => Layout(name: '', pages: [page]),
  };
  final notes = <ImportNote>[
    for (final page in layout.pages)
      for (final b in page.blocks)
        if (b.module == 'action_button')
          if (b.settings.map('action') case final raw?)
            if (ButtonAction.fromJson(raw) case RunSteps(:final steps))
              ImportNote(
                '${switch (b.settings.string('label', '')) {
                  '' => 'A button',
                  final l => '"$l"',
                }} on ${page.title}',
                steps.map((s) => s.label).join(' → '),
              ),
  ];
  if (result.resetButtons case final n when n > 0) {
    notes.add(
      ImportNote(
        '$n button${n == 1 ? '' : 's'} need setting up',
        'They ran library items from where this came from. Pick an item from this phone\'s library for each.',
      ),
    );
  }
  final unknown = checkLayout(layout, modules).where((p) => p.message.startsWith('unknown')).length;
  if (unknown > 0) {
    notes.add(
      ImportNote(
        '$unknown block${unknown == 1 ? '' : 's'} need a newer ClipBridge',
        'They\'re kept, and show once the app is updated.',
      ),
    );
  }
  return notes;
}
