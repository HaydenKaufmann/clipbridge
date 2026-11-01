import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

class PreparedImage {
  final Uint8List bytes;
  final String mime;
  final int width;
  final int height;

  const PreparedImage(this.bytes, this.mime, this.width, this.height);
}

/// Longest side after resizing. Plenty for pasting into documents and chats.
const maxImageSide = 1920;

/// Above this, a PNG is re-encoded as JPEG. Screenshots usually stay under it
/// (and stay sharp); photos usually don't.
const maxPngBytes = 1536 * 1024;

/// Shrinks a clipboard image so it crosses BLE in seconds, not minutes.
/// Uses the platform decoder for resizing; JPEG encoding runs off the UI thread.
Future<PreparedImage> prepareImage(Uint8List encoded) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(encoded);
  final desc = await ui.ImageDescriptor.encoded(buffer);
  final scale = min(1.0, maxImageSide / max(desc.width, desc.height));
  final w = max(1, (desc.width * scale).round());
  final h = max(1, (desc.height * scale).round());

  if (scale == 1.0 && encoded.length <= maxPngBytes && _isPng(encoded)) {
    desc.dispose();
    buffer.dispose();
    return PreparedImage(encoded, 'image/png', w, h);
  }

  final codec = await desc.instantiateCodec(targetWidth: w, targetHeight: h);
  final image = (await codec.getNextFrame()).image;
  try {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png != null && png.lengthInBytes <= maxPngBytes) {
      return PreparedImage(png.buffer.asUint8List(), 'image/png', w, h);
    }
    final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final jpeg = await compute(_encodeJpeg, (rgba!.buffer.asUint8List(), w, h));
    return PreparedImage(jpeg, 'image/jpeg', w, h);
  } finally {
    image.dispose();
    codec.dispose();
    desc.dispose();
    buffer.dispose();
  }
}

bool _isPng(Uint8List b) =>
    b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47;

Uint8List _encodeJpeg((Uint8List, int, int) args) {
  final (rgba, w, h) = args;
  final image = img.Image.fromBytes(width: w, height: h, bytes: rgba.buffer, numChannels: 4);
  return img.encodeJpg(image, quality: 85);
}
