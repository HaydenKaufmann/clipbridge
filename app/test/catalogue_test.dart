import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/store/catalogue_signing.dart';
import 'package:clipbridge/store/extension_store.dart';
import 'package:clipbridge/store/store_screen.dart';
import 'package:clipbridge/theme/cb_theme.dart';

import 'support/catalogue.dart';

/// Swaps one character in the middle of the payload.
String tamper(String envelope) {
  final m = (jsonDecode(envelope) as Map).cast<String, Object?>();
  final payload = utf8
      .decode(base64Decode(m['payload']! as String))
      .replaceFirst('Library', 'L1brary');
  return jsonEncode({...m, 'payload': base64Encode(utf8.encode(payload))});
}

void main() {
  group('signatures', () {
    test('the bundled snapshot is signed with the app\'s own key', () async {
      final v = await openCatalogue(bundledEnvelope, trustedCatalogueKeys);
      expect(v.keyId, 'cb-catalogue-1');
      expect(v.sequence, greaterThan(0));
      expect(Catalogue.parse(v.index).extensions, isNotEmpty);
    });

    test('a changed payload, an unknown key or junk is refused', () async {
      final keys = await testKeys();
      final good = await signWithTestKey(indexWith(sequence: 5));
      expect((await openCatalogue(good, keys)).sequence, 5);

      Future<void> refused(String envelope, String why) => expectLater(
        openCatalogue(envelope, keys),
        throwsA(isA<CatalogueError>().having((e) => e.message, 'message', contains(why))),
      );
      await refused(tamper(good), 'tampered');
      await refused(await signWithTestKey(indexWith(sequence: 5), keyId: 'other'), 'trust');
      await refused('not json', 'isn\'t a store catalogue');
      // Signed fine, but by a key the app trusts under another name? Still refused.
      await expectLater(openCatalogue(good, trustedCatalogueKeys), throwsA(isA<CatalogueError>()));
    });

    test('downloads only over HTTPS', () async {
      await expectLater(
        downloadCatalogue(Uri.parse('http://example.com/catalogue.json')),
        throwsA(isA<CatalogueError>()),
      );
    });
  });

  group('controller', () {
    late Map<String, String> keys;
    late String Function() online;
    var fetches = 0;

    setUpAll(() async => keys = await testKeys());

    Future<ProviderContainer> container({Map<String, Object> prefs = const {}}) async {
      SharedPreferences.setMockInitialValues(prefs);
      fetches = 0;
      final bundled = await signWithTestKey(indexWith(sequence: 10));
      final c = ProviderContainer(
        overrides: [
          catalogueKeysProvider.overrideWithValue(keys),
          catalogueBundleProvider.overrideWithValue(() async => bundled),
          catalogueFetchProvider.overrideWithValue(() async {
            fetches++;
            return online();
          }),
        ],
      );
      addTearDown(c.dispose);
      c.listen(catalogueProvider, (_, _) {});
      return c;
    }

    Future<CatalogueState> settled(ProviderContainer c) async {
      await c.read(catalogueProvider.future);
      // Let the background check finish.
      for (var i = 0; i < 20 && (c.read(catalogueProvider).value?.checking ?? true); i++) {
        await Future<void>.delayed(Duration.zero);
      }
      await pumpEventQueue();
      return c.read(catalogueProvider).value!;
    }

    test('shows the bundled snapshot, then the live one, and saves it', () async {
      final live = await signWithTestKey(
        indexWith(
          sequence: 20,
          extensions: [((jsonDecode(bundledIndex) as Map)['extensions'] as List).first],
        ),
      );
      online = () => live;
      final c = await container();
      final s = await settled(c);
      expect(fetches, 1);
      expect(s.origin, CatalogueOrigin.online);
      expect(s.catalogue.extensions, hasLength(1));
      expect(s.problem, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(CatalogueController.envelopeKey), live);
      expect(prefs.getInt(CatalogueController.sequenceKey), 20);
    });

    test('offline, it keeps the list it has and says why', () async {
      online = () => throw const CatalogueError('Couldn\'t reach the store.');
      final c = await container();
      final s = await settled(c);
      expect(s.origin, CatalogueOrigin.bundled);
      expect(s.catalogue.extensions, isNotEmpty);
      expect(s.problem, contains('Couldn\'t reach'));
    });

    test('a saved catalogue is used next time, without checking again so soon', () async {
      final saved = await signWithTestKey(indexWith(sequence: 30));
      online = () => throw StateError('should not fetch');
      final c = await container(
        prefs: {
          CatalogueController.envelopeKey: saved,
          CatalogueController.sequenceKey: 30,
          CatalogueController.checkedKey: DateTime.now().millisecondsSinceEpoch,
        },
      );
      final s = await settled(c);
      expect(s.origin, CatalogueOrigin.saved);
      expect(fetches, 0);
    });

    test('an older catalogue than one already seen is ignored', () async {
      online = () => throw StateError('replaced below');
      final c = await container(prefs: {CatalogueController.sequenceKey: 50});
      await settled(c);
      final older = await signWithTestKey(indexWith(sequence: 40));
      online = () => older;
      await c.read(catalogueProvider.notifier).refresh();
      final s = c.read(catalogueProvider).value!;
      expect(s.origin, CatalogueOrigin.bundled);
      expect(s.problem, contains('older catalogue'));
    });

    test('a newer bundled snapshot (after an app update) beats an older saved copy', () async {
      final saved = await signWithTestKey(indexWith(sequence: 5));
      online = () => throw StateError('should not fetch');
      final c = await container(
        prefs: {
          CatalogueController.envelopeKey: saved,
          CatalogueController.sequenceKey: 5,
          CatalogueController.checkedKey: DateTime.now().millisecondsSinceEpoch,
        },
      );
      expect((await settled(c)).origin, CatalogueOrigin.bundled);
    });

    test('even on a fresh install, nothing older than the bundled snapshot is accepted', () async {
      final older = await signWithTestKey(indexWith(sequence: 9));
      online = () => older;
      final c = await container();
      final s = await settled(c);
      expect(s.origin, CatalogueOrigin.bundled);
      expect(s.problem, contains('older catalogue'));
      // The same sequence as the bundle is fine: it's what a release ships.
      final same = await signWithTestKey(indexWith(sequence: 10));
      online = () => same;
      await c.read(catalogueProvider.notifier).refresh();
      expect(c.read(catalogueProvider).value!.origin, CatalogueOrigin.online);
    });

    test('a tampered download is refused; a tampered saved copy is dropped', () async {
      final good = await signWithTestKey(indexWith(sequence: 60));
      online = () => tamper(good);
      final c = await container(prefs: {CatalogueController.envelopeKey: tamper(good)});
      final s = await settled(c);
      expect(s.origin, CatalogueOrigin.bundled, reason: 'the saved copy didn\'t check out');
      expect(s.problem, contains('tampered'));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(CatalogueController.envelopeKey), isNull);
    });
  });

  group('store screen', () {
    Future<void> pump(WidgetTester tester, Future<String> Function() fetch) async {
      SharedPreferences.setMockInitialValues({});
      final keys = await tester.runAsync(testKeys);
      final bundled = await tester.runAsync(() => signWithTestKey(indexWith(sequence: 1)));
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            catalogueKeysProvider.overrideWithValue(keys!),
            catalogueBundleProvider.overrideWithValue(() async => bundled!),
            catalogueFetchProvider.overrideWithValue(fetch),
          ],
          child: MaterialApp(theme: CbTheme.light(), home: const StoreScreen()),
        ),
      );
      // Signature checks run on real async work, outside the test clock.
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
    }

    testWidgets('says when it\'s up to date', (tester) async {
      final live = (await tester.runAsync(() => signWithTestKey(indexWith(sequence: 2))))!;
      await pump(tester, () async => live);
      expect(find.textContaining('Up to date'), findsOneWidget);
      expect(find.text('DuckyScript Runner'), findsOneWidget);
    });

    testWidgets('offline, it shows the list that came with the app and says so', (tester) async {
      await pump(tester, () async => throw const CatalogueError('Couldn\'t reach the store.'));
      expect(find.textContaining('Showing the list that came with the app'), findsOneWidget);
      expect(find.text('DuckyScript Runner'), findsOneWidget);
    });
  });
}
