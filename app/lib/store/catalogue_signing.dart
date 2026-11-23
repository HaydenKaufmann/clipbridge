import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The store's catalogue arrives as a signed envelope:
///
/// ```json
/// {"format": 1, "keyId": "cb-catalogue-1",
///  "payload": "<base64 of the index JSON>", "signature": "<base64 Ed25519>"}
/// ```
///
/// The signature covers the payload bytes. The index inside is
/// `{"format": 1, "sequence": <unix seconds>, "extensions": [...]}`. The app
/// only trusts keys built into it ([trustedCatalogueKeys]), and refuses an
/// index with a lower sequence than one it has already accepted, so an old
/// (validly signed) catalogue can't be replayed to bring back something that
/// was taken down. See `docs/extensions.md`.

/// Public keys the app accepts catalogues from, by key id. More than one so
/// the key can be rotated: ship the new key in an app update, then switch CI.
const trustedCatalogueKeys = <String, String>{
  'cb-catalogue-1': '52CJ0Ls1UhGmxJChIo4f3PaypdW+o4qUP5pDAwFBm78=',
};

/// The trusted keys, by id (a provider so tests can use their own).
final catalogueKeysProvider = Provider<Map<String, String>>((_) => trustedCatalogueKeys);

/// Where the live catalogue is published: the `dist` branch of the public
/// catalogue repository, written by its CI.
final catalogueUrl = Uri.parse(
  'https://raw.githubusercontent.com/HaydenKaufmann/clipbridge-extensions/dist/catalogue.json',
);

/// Something wrong with a catalogue, said for the user.
class CatalogueError implements Exception {
  final String message;
  const CatalogueError(this.message);

  @override
  String toString() => message;
}

/// An envelope whose signature checked out.
class VerifiedCatalogue {
  /// The index JSON.
  final String index;
  final int sequence;
  final String keyId;

  const VerifiedCatalogue({required this.index, required this.sequence, required this.keyId});
}

/// Checks [envelope]'s signature against [keys] and returns what's inside.
/// Throws [CatalogueError] if it isn't a catalogue, the key isn't trusted or
/// the signature doesn't match.
Future<VerifiedCatalogue> openCatalogue(String envelope, Map<String, String> keys) async {
  final Map<String, Object?> root;
  final List<int> payload, signature;
  try {
    root = (jsonDecode(envelope) as Map).cast();
    payload = base64Decode(root['payload']! as String);
    signature = base64Decode(root['signature']! as String);
  } on Object {
    throw const CatalogueError('That isn\'t a store catalogue.');
  }
  final keyId = root['keyId'];
  final key = keyId is String ? keys[keyId] : null;
  if (key == null) {
    throw const CatalogueError('The catalogue is signed with a key this app doesn\'t trust.');
  }

  final ok = await Ed25519().verify(
    payload,
    signature: Signature(
      signature,
      publicKey: SimplePublicKey(base64Decode(key), type: KeyPairType.ed25519),
    ),
  );
  if (!ok) {
    throw const CatalogueError(
      'The catalogue\'s signature doesn\'t match: it may have been tampered with.',
    );
  }

  final index = utf8.decode(payload);
  final sequence = switch (jsonDecode(index)) {
    {'sequence': final int s} => s,
    _ => throw const CatalogueError('The catalogue has no sequence number.'),
  };
  return VerifiedCatalogue(index: index, sequence: sequence, keyId: keyId as String);
}

/// Downloads the envelope at [url]: HTTPS only, at most [maxBytes], and
/// giving up after [timeout].
Future<String> downloadCatalogue(
  Uri url, {
  int maxBytes = 4 * 1024 * 1024,
  Duration timeout = const Duration(seconds: 15),
}) async {
  if (url.scheme != 'https') throw const CatalogueError('The store has to be reached over HTTPS.');
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(url).timeout(timeout);
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      throw CatalogueError('The store answered ${response.statusCode}.');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeout)) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) throw const CatalogueError('The catalogue is too big.');
    }
    return utf8.decode(bytes.takeBytes());
  } on CatalogueError {
    rethrow;
  } on TimeoutException {
    throw const CatalogueError('The store didn\'t answer in time.');
  } on Object {
    throw const CatalogueError('Couldn\'t reach the store. Check your connection.');
  } finally {
    client.close(force: true);
  }
}
