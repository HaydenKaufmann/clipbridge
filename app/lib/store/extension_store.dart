import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../home/home_edits.dart';
import '../scripts/script_runner.dart';
import '../state/layout_controller.dart';
import '../workspace/model.dart';
import 'catalogue_signing.dart';
import 'extension_manifest.dart';

/// Extensions that are now built into the app under the same id. The store
/// doesn't offer them, and an old install of one is dropped: the built-in
/// app takes over its icon, widget and saved page.
const builtInExtensionIds = {'library'};

/// Extensions taken out of the store whose job the app now does itself
/// (DuckyScript Runner: import is in the Library). The store doesn't offer
/// them, and an old install of one goes quietly, tiles and saved page too;
/// what it saved in the Library stays.
const retiredExtensionIds = {'ducky'};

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

/// Downloads the live catalogue's envelope (a provider so tests don't touch
/// the network).
final catalogueFetchProvider = Provider<Future<String> Function()>(
  (_) =>
      () => downloadCatalogue(catalogueUrl),
);

/// The signed snapshot bundled with the app: what the store shows before it
/// has ever been online.
final catalogueBundleProvider = Provider<Future<String> Function()>(
  (_) =>
      () => rootBundle.loadString('assets/store/catalogue.json'),
);

/// Where the catalogue on show came from.
enum CatalogueOrigin {
  /// The snapshot that came with the app.
  bundled,

  /// The last one downloaded, saved on the phone.
  saved,

  /// Just downloaded.
  online,
}

class CatalogueState {
  final Catalogue catalogue;
  final CatalogueOrigin origin;

  /// When the store was last reached; null if never.
  final DateTime? checkedAt;

  /// Why the last check failed, for the user; null if it didn't.
  final String? problem;
  final bool checking;

  const CatalogueState({
    required this.catalogue,
    required this.origin,
    this.checkedAt,
    this.problem,
    this.checking = false,
  });

  CatalogueState copyWith({
    Catalogue? catalogue,
    CatalogueOrigin? origin,
    DateTime? checkedAt,
    String? Function()? problem,
    bool? checking,
  }) => CatalogueState(
    catalogue: catalogue ?? this.catalogue,
    origin: origin ?? this.origin,
    checkedAt: checkedAt ?? this.checkedAt,
    problem: problem != null ? problem() : this.problem,
    checking: checking ?? this.checking,
  );
}

final catalogueProvider = AsyncNotifierProvider<CatalogueController, CatalogueState>(
  CatalogueController.new,
);

/// The store's catalogue: the saved copy (or the bundled snapshot) at once,
/// then the live one when it can be reached. Only signed catalogues are
/// accepted, and never one older than the newest seen.
class CatalogueController extends AsyncNotifier<CatalogueState> {
  static const envelopeKey = 'catalogue_envelope_v1';
  static const sequenceKey = 'catalogue_sequence_v1';
  static const checkedKey = 'catalogue_checked_v1';

  /// How old a check can be before the store looks again on its own.
  static const staleAfter = Duration(hours: 6);

  @override
  Future<CatalogueState> build() async {
    final keys = ref.watch(catalogueKeysProvider);
    final prefs = await SharedPreferences.getInstance();
    final checked = switch (prefs.getInt(checkedKey)) {
      final ms? => DateTime.fromMillisecondsSinceEpoch(ms),
      null => null,
    };
    // Whichever is newer: the copy saved from the store, or the one that
    // came with the app (an app update can bring a newer one).
    final bundled = await _bundled(keys, checked);
    _bundledSequence = bundled.$2;
    var shown = bundled.$1;
    if (prefs.getString(envelopeKey) case final saved?) {
      try {
        final verified = await openCatalogue(saved, keys);
        if (verified.sequence >= bundled.$2) {
          shown = CatalogueState(
            catalogue: Catalogue.parse(verified.index),
            origin: CatalogueOrigin.saved,
            checkedAt: checked,
          );
        }
      } on Object catch (e) {
        debugPrint('Dropped the saved catalogue: $e');
        await prefs.remove(envelopeKey);
      }
    }
    if (checked == null || DateTime.now().difference(checked) > staleAfter) {
      // After build returns, so the saved list shows first.
      unawaited(Future.microtask(refresh));
    }
    return shown;
  }

  /// The bundled snapshot's sequence; nothing older is accepted from the
  /// store either, even on a fresh install.
  int _bundledSequence = 0;

  Future<(CatalogueState, int)> _bundled(Map<String, String> keys, DateTime? checked) async {
    try {
      final verified = await openCatalogue(await ref.read(catalogueBundleProvider)(), keys);
      return (
        CatalogueState(
          catalogue: Catalogue.parse(verified.index),
          origin: CatalogueOrigin.bundled,
          checkedAt: checked,
        ),
        verified.sequence,
      );
    } on Object catch (e) {
      return (
        CatalogueState(
          catalogue: const Catalogue([]),
          origin: CatalogueOrigin.bundled,
          checkedAt: checked,
          problem: '$e',
        ),
        0,
      );
    }
  }

  /// Looks for a newer catalogue. Keeps the one on show if the store can't
  /// be reached or sends something it shouldn't, and says why.
  Future<void> refresh() async {
    final current = state.value ?? await future;
    if (current.checking || !ref.mounted) return;
    state = AsyncData(current.copyWith(checking: true));
    try {
      final envelope = await ref.read(catalogueFetchProvider)();
      final verified = await openCatalogue(envelope, ref.read(catalogueKeysProvider));
      final prefs = await SharedPreferences.getInstance();
      final seen = prefs.getInt(sequenceKey) ?? 0;
      final newest = seen > _bundledSequence ? seen : _bundledSequence;
      if (verified.sequence < newest) {
        throw const CatalogueError(
          'The store sent an older catalogue than one already seen, so it was ignored.',
        );
      }
      final now = DateTime.now();
      await prefs.setString(envelopeKey, envelope);
      await prefs.setInt(sequenceKey, verified.sequence);
      await prefs.setInt(checkedKey, now.millisecondsSinceEpoch);
      if (!ref.mounted) return;
      state = AsyncData(
        CatalogueState(
          catalogue: Catalogue.parse(verified.index),
          origin: CatalogueOrigin.online,
          checkedAt: now,
        ),
      );
    } on Object catch (e) {
      if (!ref.mounted) return;
      state = AsyncData(current.copyWith(checking: false, problem: () => '$e'));
    }
  }

  /// Looks again if the last check is older than [age].
  Future<void> refreshIfOlderThan(Duration age) async {
    final current = state.value ?? await future;
    final at = current.checkedAt;
    if (at == null || DateTime.now().difference(at) > age) await refresh();
  }
}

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
        final m = ExtensionManifest.fromJson((e as Map).cast());
        if (!builtInExtensionIds.contains(m.id) && !retiredExtensionIds.contains(m.id)) {
          out.add(m);
        }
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
  /// icon on every layout's home screen (a default one is on the system
  /// page already).
  Future<void> install(ExtensionManifest m) async {
    final list = await _current;
    final had = list.any((e) => e.id == m.id);
    await _save([for (final e in list) e.id == m.id ? m : e, if (!had) m]);
    // Default ones live on the fixed system page instead.
    if (!had && !defaultExtensionIds.contains(m.id)) {
      await _forEachLayout((l) => l.copyWith(home: l.home.addIcon(m.id)));
    }
  }

  /// Removes it, its tiles from every home screen and any changes made to its page.
  Future<void> uninstall(String id) async {
    // Its cb.storage goes with it.
    await (await SharedPreferences.getInstance()).remove(PrefsScriptStorage.keyFor(id));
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

/// Store extensions every phone gets: installed once, on a new install or
/// the first launch of a version that adds one. They come with the app, so
/// they can't be uninstalled (only taken off Home) and the Store doesn't
/// list them; their updates still show there.
const defaultExtensionIds = ['computer-setup'];

/// Installs [defaultExtensionIds] not offered yet, from the verified
/// catalogue. One the catalogue doesn't have yet is tried again next time.
final defaultExtensionsProvider = FutureProvider<void>((ref) async {
  const key = 'default_extensions_offered_v1';
  try {
    final prefs = await SharedPreferences.getInstance();
    final offered = {...?prefs.getStringList(key)};
    final pending = defaultExtensionIds.where((id) => !offered.contains(id)).toList();
    if (pending.isEmpty) return;
    final catalogue = (await ref.read(catalogueProvider.future)).catalogue;
    final installed = await ref.read(installedExtensionsProvider.future);
    for (final id in pending) {
      final m = catalogue.byId(id);
      if (m == null) continue;
      if (!installed.any((e) => e.id == id)) {
        await ref.read(installedExtensionsProvider.notifier).install(m);
      }
      offered.add(id);
    }
    await prefs.setStringList(key, offered.toList());
  } on Object catch (e) {
    debugPrint('Couldn\'t install the default extensions: $e');
  }
});
