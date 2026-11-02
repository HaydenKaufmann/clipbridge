import 'pixel_font.dart';

/// "CLIP / BRIDGE" in the splash's pixel font: the shape the Game of Life settles into.
class PixelLogo {
  static const lineGap = 2;
  static const lines = ['CLIP', 'BRIDGE'];

  /// Width and height of the logo in cells.
  static int get width => lines.map(PixelFont.width).reduce((a, b) => a > b ? a : b);
  static int get height => lines.length * (PixelFont.glyphHeight + lineGap) - lineGap;

  /// The lit cells, as (x, y) in logo coordinates, each line centred.
  static List<(int, int)> cells() {
    final out = <(int, int)>[];
    for (var l = 0; l < lines.length; l++) {
      final x0 = (width - PixelFont.width(lines[l])) ~/ 2;
      final y0 = l * (PixelFont.glyphHeight + lineGap);
      for (final (x, y) in PixelFont.cells(lines[l])) {
        out.add((x0 + x, y0 + y));
      }
    }
    return out;
  }

  /// The lit cells placed in the centre of a [cols] × [rows] grid, as flat indices.
  static Set<int> centredIn(int cols, int rows) {
    final ox = (cols - width) ~/ 2, oy = (rows - height) ~/ 2;
    return {for (final (x, y) in cells()) (oy + y) * cols + ox + x};
  }
}
