import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../library/macro_step.dart';
import '../../home/apps.dart';
import '../../home/home_edits.dart';
import '../../home/home_model.dart';
import '../../state/layout_controller.dart';
import '../../theme/cb_theme.dart';
import '../button_action.dart';
import '../layout_edits.dart';
import '../layout_io.dart';
import '../layout_repository.dart';
import '../model.dart';
import '../module_registry.dart';
import '../modules/block_feedback.dart';

/// Copying layouts and pages out as text, and bringing them (or templates) in.

/// The biggest file read as a layout; real ones are a few kilobytes.
const _maxBytes = 512 * 1024;

/// Copies [layout] (or one [page]) to the phone clipboard as text. Warns
/// first if any button types text, since whoever gets the copy sees it.
Future<void> copyAsText(BuildContext context, {Layout? layout, PageSpec? page}) async {
  final pages = layout?.pages ?? [page!];
  final typesText = pages
      .expand((p) => p.blocks)
      .map((b) => b.settings.map('action'))
      .nonNulls
      .map(ButtonAction.fromJson)
      .any((a) => a is RunSteps && a.steps.any((s) => s is TextStep));
  if (typesText) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('BUTTONS TYPE TEXT'),
        content: const Text(
          'Some buttons type text, and the copy includes it. Library items aren\'t included.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('COPY ANYWAY')),
        ],
      ),
    );
    if (ok != true) return;
  }
  await Clipboard.setData(
    ClipboardData(text: layout != null ? exportLayout(layout) : exportPage(page!)),
  );
  if (context.mounted) {
    showBlockNotice(
      context,
      'Copied. Paste it into ClipBridge on another phone, or keep it as a backup.',
    );
  }
}

/// Where imported text comes from.
enum ImportSource { clipboard, file }

/// Reads text from [source]; null (after saying why) if there's nothing usable.
Future<String?> _readImport(BuildContext context, ImportSource source) async {
  switch (source) {
    case ImportSource.clipboard:
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (text == null || text.trim().isEmpty) {
        if (context.mounted) showBlockNotice(context, 'The phone clipboard has no text.');
        return null;
      }
      return text;
    case ImportSource.file:
      final XFile? file;
      try {
        file = await openFile(
          acceptedTypeGroups: const [
            XTypeGroup(
              label: 'Layout',
              extensions: ['json', 'txt'],
              uniformTypeIdentifiers: ['public.json', 'public.text'],
            ),
          ],
        );
      } on PlatformException catch (e) {
        if (context.mounted) {
          showBlockNotice(context, 'Couldn\'t open the file picker: ${e.message}');
        }
        return null;
      }
      if (file == null) return null;
      if (await file.length() > _maxBytes) {
        if (context.mounted) showBlockNotice(context, 'That file is too big to be a layout.');
        return null;
      }
      try {
        return utf8.decode(await file.readAsBytes());
      } on FormatException {
        if (context.mounted) showBlockNotice(context, 'That isn\'t a text file.');
        return null;
      }
  }
}

/// Reads and checks an import; null (after saying why) if it isn't one.
Future<ImportResult?> readImport(BuildContext context, ImportSource source) async {
  final text = await _readImport(context, source);
  if (text == null || !context.mounted) return null;
  try {
    return parseImport(text);
  } on FormatException catch (e) {
    showBlockNotice(context, e.message);
    return null;
  }
}

/// Shows what an import will add and what to check; true to go ahead.
Future<bool> confirmImport(
  BuildContext context,
  ImportResult result,
  ModuleRegistry modules,
) async {
  final notes = reviewImport(result, modules);
  final (what, pages) = switch (result.imported) {
    ImportedLayout(:final layout) => ('layout "${layout.name}"', layout.pages),
    ImportedPage(:final page) => ('page', [page]),
  };
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return AlertDialog(
        title: Text('IMPORT THIS ${what.split(' ').first.toUpperCase()}?'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              Text(
                'A $what with ${pages.map((p) => p.title).join(', ')}.',
                style: CbType.mono(13, scheme.onSurface),
              ),
              if (notes.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Check what its buttons do before you use them:',
                  style: CbType.mono(13, scheme.onSurface, weight: FontWeight.w700),
                ),
                for (final n in notes)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          n.title,
                          style: CbType.mono(12, scheme.onSurface, weight: FontWeight.w700),
                        ),
                        Text(n.detail, style: CbType.mono(12, scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('IMPORT')),
        ],
      );
    },
  );
  return ok ?? false;
}

/// Imports a whole layout (a page export becomes a one-page layout). Returns it.
Future<StoredLayout?> importLayout(BuildContext context, WidgetRef ref, ImportSource source) async {
  final result = await readImport(context, source);
  if (result == null || !context.mounted) return null;
  if (!await confirmImport(context, result, ref.read(moduleRegistryProvider))) return null;
  final layout = switch (result.imported) {
    ImportedLayout(:final layout) => layout,
    ImportedPage(:final page) => Layout(
      name: page.title,
      pages: [page],
      home: HomeSpec.empty.addIcon(page.id),
    ),
  };
  final saved = await ref.read(layoutsProvider.notifier).create(layout);
  if (context.mounted) showBlockNotice(context, 'Imported ${layout.name}');
  return saved;
}

/// Reads a page to start a new app from: imported, or (without [source])
/// a copy of an app's page. Fresh ids, so it's a new app.
Future<PageSpec?> pickAppPage(BuildContext context, WidgetRef ref, {ImportSource? source}) async {
  if (source != null) {
    final result = await readImport(context, source);
    if (result == null || !context.mounted) return null;
    if (!await confirmImport(context, result, ref.read(moduleRegistryProvider))) return null;
    return switch (result.imported) {
      ImportedPage(:final page) => page.withFreshIds(),
      ImportedLayout(:final layout) => layout.pages.firstOrNull?.withFreshIds(),
    };
  }
  final layout = ref.read(activeLayoutProvider).value?.layout;
  final apps = [
    for (final a in ref.read(appCatalogProvider).all)
      if (layout != null ? a.pageIn(layout) : a.page case final page?) (a, page),
  ];
  final picked = await showModalBottomSheet<PageSpec>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return FractionallySizedBox(
        heightFactor: 0.75,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          children: [
            Text('START FROM AN APP', style: CbType.heading(ctx, 16, scheme.onSurface)),
            const SizedBox(height: 8),
            for (final (app, page) in apps)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text(app.name),
                subtitle: Text(_describe(page), maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(ctx, page),
              ),
          ],
        ),
      );
    },
  );
  return picked?.withFreshIds(title: picked.title);
}

/// "trackpad, key bar, 4 buttons" for a page.
String _describe(PageSpec p) {
  final names = <String, int>{};
  for (final b in p.blocks) {
    final name = builtInModules[b.module]?.name.toLowerCase() ?? 'block';
    names[name] = (names[name] ?? 0) + 1;
  }
  return [
    for (final MapEntry(:key, :value) in names.entries)
      if (key != 'help') value == 1 ? key : '$value ${key}s',
  ].join(', ');
}
