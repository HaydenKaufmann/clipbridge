import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../home/home_edits.dart';
import '../state/layout_controller.dart';
import '../workspace/model.dart';
import 'extension_manifest.dart';

/// The store's list of extensions.
class Catalogue {
  final List<ExtensionManifest> extensions;

  /// Entries that couldn't be read, by id (or position), for the store to mention.
  final List<String> skipped;

  const Catalogue(this.extensions, {this.skipped = const []});

  static Catalogue parse(String json) {
    final root = (jsonDecode(json) as Map).cast<String, Object?>();
    final out = <ExtensionManifest>[];
    final skipped = <String>[];
    for (final (i, e) in (root['extensions'] as List? ?? const []).indexed) {
      try {
        out.add(ExtensionManifest.fromJson((e as Map).cast()));
      } on Object catch (err) {
        skipped.add(e is Map && e['id'] is String ? e['id'] as String : '#$i');
        debugPrint('Skipped catalogue entry $i: $err');
      }
    }
    return Catalogue(out, skipped: skipped);
  }

  ExtensionManifest? byId(String id) => extensions.where((e) => e.id == id).firstOrNull;
}

/// Where the catalogue comes from. For now a sample bundled with the app;
/// the signed index from GitHub replaces this (see `docs/extensions.md`).
final catalogueSourceProvider = Provider<Future<String> Function()>(
  (_) =>
      () => rootBundle.loadString('assets/store/catalogue.json'),
);

final catalogueProvider = FutureProvider<Catalogue>(
  (ref) async => Catalogue.parse(await ref.watch(catalogueSourceProvider)()),
);

final installedExtensionsProvider =
    AsyncNotifierProvider<InstalledExtensions, List<ExtensionManifest>>(InstalledExtensions.new);

/// The extensions installed on this phone, shared by every layout. Kept as
/// their manifests, so they work offline and survive the catalogue changing.
class InstalledExtensions extends AsyncNotifier<List<ExtensionManifest>> {
  static const prefsKey = 'installed_extensions_v1';

  @override
  Future<List<ExtensionManifest>> build() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKey);
    if (raw == null) return const [];
    final out = <ExtensionManifest>[];
    for (final e in jsonDecode(raw) as List) {
      try {
        out.add(ExtensionManifest.fromJson((e as Map).cast()));
      } on Object catch (err) {
        debugPrint('Dropped an unreadable installed extension: $err');
      }
    }
    return out;
  }

  Future<void> _save(List<ExtensionManifest> list) async {
    state = AsyncData(list);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, jsonEncode([for (final e in list) e.toJson()]));
  }

  Future<List<ExtensionManifest>> get _current async => state.value ?? await future;

  /// Installs [m] (or updates it to this version). A new install puts its
  /// icon on every layout's home screen.
  Future<void> install(ExtensionManifest m) async {
    final list = await _current;
    final had = list.any((e) => e.id == m.id);
    await _save([for (final e in list) e.id == m.id ? m : e, if (!had) m]);
    if (!had) await _forEachLayout((l) => l.copyWith(home: l.home.addIcon(m.id)));
  }

  /// Removes it, its tiles from every home screen and any changes made to its page.
  Future<void> uninstall(String id) async {
    await _save([
      for (final e in await _current)
        if (e.id != id) e,
    ]);
    await _forEachLayout(
      (l) => l.copyWith(
        home: l.home.removeApp(id),
        pages: [
          for (final p in l.pages)
            if (p.id != id) p,
        ],
      ),
    );
  }

  Future<void> _forEachLayout(Layout Function(Layout) change) async {
    final layouts = ref.read(layoutsProvider.notifier);
    for (final l in (await ref.read(layoutsProvider.future)).layouts) {
      await layouts.save(l.id, change(l.layout));
    }
  }
}
