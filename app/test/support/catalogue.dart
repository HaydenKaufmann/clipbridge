import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import 'package:clipbridge/store/catalogue_signing.dart';
import 'package:clipbridge/store/extension_store.dart';

/// The bundled, signed catalogue snapshot, as shipped.
final bundledEnvelope = File('assets/store/catalogue.json').readAsStringSync();

/// The index inside the bundled snapshot (not checked here; see
/// `extensions_test.dart` for that).
final bundledIndex = utf8.decode(
  base64Decode((jsonDecode(bundledEnvelope) as Map)['payload'] as String),
);

/// A key pair for tests, so tests can sign their own catalogues.
final _testSeed = List<int>.generate(32, (i) => i + 1);
const testKeyId = 'test-key';

Future<Map<String, String>> testKeys() async {
  final pair = await Ed25519().newKeyPairFromSeed(_testSeed);
  final public = await pair.extractPublicKey();
  return {testKeyId: base64Encode(public.bytes)};
}

/// [index] in a catalogue envelope signed with the test key.
Future<String> signWithTestKey(String index, {String keyId = testKeyId}) async {
  final pair = await Ed25519().newKeyPairFromSeed(_testSeed);
  final payload = utf8.encode(index);
  final sig = await Ed25519().sign(payload, keyPair: pair);
  return jsonEncode({
    'format': 1,
    'keyId': keyId,
    'payload': base64Encode(payload),
    'signature': base64Encode(sig.bytes),
  });
}

/// The real catalogue offers nothing to install right now (its apps are
/// built in, come with the app, or are retired), so Store tests list this
/// one too: Shortcut Deck, from the drafts.
const sampleName = 'Shortcut Deck';
const sampleId = 'shortcut-deck';
Map<String, Object?> get sampleExtension =>
    (jsonDecode(File('test/support/extensions/$sampleId.json').readAsStringSync()) as Map).cast();

/// The bundled extensions plus [sampleExtension], as an index with
/// [sequence] (or just [extensions]).
String indexWith({required int sequence, List<Object?>? extensions}) {
  final root = (jsonDecode(bundledIndex) as Map).cast<String, Object?>();
  return jsonEncode({
    ...root,
    'sequence': sequence,
    'extensions': extensions ?? [...root['extensions']! as List, sampleExtension],
  });
}

/// The store offline, its bundled list [indexWith] signed with the test key.
Future<List<Override>> sampleStore() async {
  final keys = await testKeys();
  final bundled = await signWithTestKey(indexWith(sequence: 1));
  return [
    catalogueKeysProvider.overrideWithValue(keys),
    catalogueBundleProvider.overrideWithValue(() async => bundled),
    catalogueFetchProvider.overrideWithValue(
      () async => throw const CatalogueError('Offline in tests.'),
    ),
  ];
}

/// The store offline: the real bundled snapshot and keys, no network.
List<Override> offlineStore() => [
  catalogueBundleProvider.overrideWithValue(() async => bundledEnvelope),
  catalogueFetchProvider.overrideWithValue(
    () async => throw const CatalogueError('Offline in tests.'),
  ),
];
