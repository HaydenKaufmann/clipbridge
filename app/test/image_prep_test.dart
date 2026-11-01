import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:clipbridge/media/image_prep.dart';

void main() {
  test('small PNG screenshots pass through unchanged', () async {
    final png = img.encodePng(img.Image(width: 400, height: 300));
    final out = await prepareImage(png);
    expect(out.mime, 'image/png');
    expect(out.bytes, same(png));
  });

  test('big noisy photos are shrunk and re-encoded as JPEG', () async {
    final r = Random(1);
    final photo = img.Image(width: 3000, height: 2000);
    for (final p in photo) {
      p.setRgb(r.nextInt(256), r.nextInt(256), r.nextInt(256));
    }
    final out = await prepareImage(img.encodePng(photo));
    expect((out.width, out.height), (maxImageSide, 1280));
    expect(out.mime, 'image/jpeg');
    expect(img.decodeJpg(out.bytes)!.width, maxImageSide);
  });
}
