import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'firmware_image.dart';

/// Where the app finds signed firmware (.cbfw): bundled with the app, or the
/// latest GitHub Release. See docs/development.md#firmware-updates.
class FirmwareSources {
  static const bundledDir = 'assets/firmware/';
  static const releasesApi =
      'https://api.github.com/repos/HaydenKaufmann/clipbridge/releases/latest';

  /// Twice the 3 MB app slot: anything bigger isn't firmware.
  static const _maxDownload = 6 * 1024 * 1024;

  /// The newest .cbfw bundled in assets/firmware/, if any (by name, so name them by version).
  static Future<FirmwareImage?> bundled({AssetBundle? bundle}) async {
    final b = bundle ?? rootBundle;
    final manifest = await AssetManifest.loadFromAssetBundle(b);
    final files =
        manifest.listAssets().where((a) => a.startsWith(bundledDir) && a.endsWith('.cbfw')).toList()
          ..sort();
    if (files.isEmpty) return null;
    final data = await b.load(files.last);
    return FirmwareImage.parse(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      source: 'bundled · ${files.last.substring(bundledDir.length)}',
    );
  }

  /// The .cbfw attached to the latest GitHub Release.
  static Future<FirmwareImage> latestRelease({HttpClient? client}) async {
    final http = client ?? HttpClient();
    try {
      final release = jsonDecode(utf8.decode(await _get(http, Uri.parse(releasesApi))));
      final (tag, url) = releaseAsset(release);
      return await FirmwareImage.parse(await _get(http, url), source: 'GitHub release $tag');
    } finally {
      if (client == null) http.close();
    }
  }

  /// The tag and .cbfw download URL from a GitHub "latest release" response.
  static (String, Uri) releaseAsset(Object? release) {
    if (release is! Map) throw const FormatException('unexpected reply from GitHub');
    final assets = release['assets'];
    if (assets is List) {
      for (final a in assets) {
        if (a is Map && '${a['name']}'.endsWith('.cbfw') && a['browser_download_url'] is String) {
          return ('${release['tag_name']}', Uri.parse(a['browser_download_url'] as String));
        }
      }
    }
    throw FormatException('release ${release['tag_name']} has no signed firmware (.cbfw)');
  }

  static Future<List<int>> _get(HttpClient http, Uri url) async {
    final req = await http.getUrl(url);
    req.headers
      ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json, application/octet-stream')
      ..set(HttpHeaders.userAgentHeader, 'ClipBridge-app');
    final res = await req.close();
    if (res.statusCode == 404) {
      throw const HttpException(
        'No release found. (Releases of a private repository aren\'t visible to the app.)',
      );
    }
    if (res.statusCode != 200) throw HttpException('GitHub returned ${res.statusCode}', uri: url);
    final out = BytesBuilder(copy: false);
    await for (final chunk in res) {
      out.add(chunk);
      if (out.length > _maxDownload) throw const HttpException('download too large');
    }
    return out.takeBytes();
  }
}
