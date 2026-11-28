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

/// The bundled extensions as an index with [sequence].
String indexWith({required int sequence, List<Object?>? extensions}) {
  final root = (jsonDecode(bundledIndex) as Map).cast<String, Object?>();
  return jsonEncode({...root, 'sequence': sequence, 'extensions': ?extensions});
}

/// The store offline: the real bundled snapshot and keys, no network.
List<Override> offlineStore() => [
  catalogueBundleProvider.overrideWithValue(() async => bundledEnvelope),
  catalogueFetchProvider.overrideWithValue(
    () async => throw const CatalogueError('Offline in tests.'),
  ),
];
