import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:clipbridge/data/app_database.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/library/library_repository.dart';
import 'package:clipbridge/library/macro_step.dart';
import 'package:clipbridge/share/bundle.dart';
import 'package:clipbridge/share/share_io.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/layout_controller.dart';
import 'package:clipbridge/state/library_controller.dart';
import 'package:clipbridge/store/extension_store.dart';
import 'package:clipbridge/workspace/button_action.dart';
import 'package:clipbridge/workspace/layout_edits.dart';
import 'package:clipbridge/workspace/model.dart';

import 'layout_io_test.dart' show actionOf, button;
import 'share_bundle_test.dart' show manifest;
import 'support/catalogue.dart';
import 'support/layouts.dart';
import 'support/memory_layouts.dart';

class _NoDongle extends DongleController {
  @override
  DongleState build() => const DongleState();
}

/// A page whose one button runs library item [id].
PageSpec _page(int id) => PageSpec(
  id: 'mine',
  title: 'MINE',
  sections: [
    GridSection(
      id: 'g',
      blocks: [button('wifi', RunLibraryItem(id), label: 'Wi-Fi')],
    ),
  ],
);

const _wifi = BundledLibraryItem(
  sourceId: 7,
  category: 'Home',
  item: LibraryItem(
    categoryId: 1,
    name: 'Wi-Fi',
    kind: LibraryKind.text,
    steps: [TextStep('hunter2')],
  ),
);

void main() {
  sqfliteFfiInit();
  late Database db;
  late LibraryRepository library;
  late MemoryLayoutRepository layouts;
  late WidgetRef ref;

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    layouts = MemoryLayoutRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dongleProvider.overrideWith(_NoDongle.new),
          libraryRepositoryProvider.overrideWith((_) async => library),
          layoutRepositoryProvider.overrideWith((_) async => layouts),
          firstLayoutProvider.overrideWithValue(() async => classicLayout()),
          templatesFromDisk(),
          ...offlineStore(),
        ],
        child: Consumer(
          builder: (_, r, _) {
            ref = r;
            r.watch(activeLayoutProvider);
            r.watch(installedExtensionsProvider);
            r.watch(catalogueProvider);
            return const SizedBox();
          },
        ),
      ),
    );
    // Let the layouts, installed extensions and Store catalogue load.
    for (var i = 0; i < 40; i++) {
      if (ref.read(activeLayoutProvider).hasValue &&
          ref.read(installedExtensionsProvider).hasValue &&
          ref.read(catalogueProvider).hasValue) {
        break;
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    ref.read(catalogueProvider); // keep it alive
  }

  /// Runs [work] under fake time, letting real time pass between pumps so
  /// the database (real IO) can answer.
  Future<T> settle<T>(WidgetTester tester, Future<T> Function() work) async {
    T? result;
    var done = false;
    Object? error;
    unawaited(
      work().then(
        (r) {
          result = r;
          done = true;
        },
        onError: (Object e) {
          error = e;
          done = true;
        },
      ),
    );
    for (var i = 0; i < 200 && !done; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    if (error != null) throw error!;
    expect(done, isTrue, reason: 'it finished');
    return result as T;
  }

  setUp(() async {
    db = await AppDatabase.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    library = LibraryRepository(db);
  });
  tearDown(() => db.close());

  testWidgets('an import brings its library items, apps and extensions, wired up', (tester) async {
    await pump(tester);
    final bundle = Bundle(
      title: 'From a friend',
      pages: [_page(7)],
      extensions: [manifest],
      library: const [_wifi],
    );

    final outcome = await settle(
      tester,
      () => applyBundle(ref, bundle, const ImportPlan(extensions: {'ai.zoom'})),
    );
    await tester.pump();
    expect(outcome.library, 1);
    expect(outcome.apps, 2);
    expect(outcome.unsetButtons, 0);

    final items = await settle(tester, library.items);
    final wifi = items.single;
    expect(wifi.name, 'Wi-Fi');
    final cats = await settle(tester, library.categories);
    expect(cats.firstWhere((c) => c.id == wifi.categoryId).name, 'Home');

    final layout = ref.read(activeLayoutProvider).value!.layout;
    final page = layout.pages.firstWhere((p) => p.title == 'MINE');
    expect(page.id, isNot('mine'), reason: 'a new app, beside any it came from');
    expect(
      actionOf(page.blocks.single),
      isA<RunLibraryItem>().having((a) => a.itemId, 'item', wifi.id),
      reason: 'the button runs the copy here, not item 7 from the other phone',
    );
    expect(layout.home.tiles.map((t) => t.app), containsAll([page.id, 'ai.zoom']));
    expect(ref.read(installedExtensionsProvider).value!.map((m) => m.id), contains('ai.zoom'));
    expect(ref.read(mineExtensionsProvider).map((m) => m.id), ['ai.zoom']);
  });

  testWidgets('importing again reuses library items and can keep both apps', (tester) async {
    await pump(tester);
    final bundle = Bundle(title: 'Again', extensions: [manifest], library: const [_wifi]);
    await settle(tester, () => applyBundle(ref, bundle, const ImportPlan(extensions: {'ai.zoom'})));
    final again = await settle(
      tester,
      () => applyBundle(
        ref,
        bundle,
        const ImportPlan(
          extensions: {'ai.zoom'},
          duplicates: {'ai.zoom': DuplicateChoice.keepBoth},
        ),
      ),
    );
    await tester.pump();
    expect(again.library, 0, reason: 'the same item isn\'t added twice');
    expect(await settle(tester, library.items), hasLength(1));
    final installed = ref.read(installedExtensionsProvider).value!;
    expect(installed.map((m) => m.id), containsAll(['ai.zoom', 'ai.zoom-2']));
    expect(installed.firstWhere((m) => m.id == 'ai.zoom-2').name, 'Zoom 2');
  });

  testWidgets('a layout exports with the extensions and library items it uses', (tester) async {
    await pump(tester);
    final item = await settle(tester, () => library.save(LibraryItem.text('hi', name: 'Hi')));
    await settle(tester, () async {
      await ref.read(installedExtensionsProvider.notifier).install(manifest);
      final active = ref.read(activeLayoutProvider).value!;
      await ref.read(layoutsProvider.notifier).edit(active.id, (l) => l.addPage(_page(item.id!)));
    });
    await tester.pump();

    final layout = ref.read(activeLayoutProvider).value!.layout;
    final bundle = await settle(tester, () => bundleForLayout(ref, layout));
    expect(bundle.layouts.single.name, layout.name);
    expect(bundle.extensions.map((m) => m.id), ['ai.zoom'], reason: 'on its home screen');
    expect(bundle.library.single.item.name, 'Hi');
    expect(bundle.library.single.sourceId, item.id);

    final everything = await settle(tester, () => bundleForEverything(ref));
    expect(everything.backup, isTrue);
    expect(everything.extensions.map((m) => m.id), ['ai.zoom']);
    expect(everything.library, hasLength(1));
  });
}
