/// "CLIP / BRIDGE" in a 5×7 pixel font: the shape the Game of Life settles into.
class PixelLogo {
  static const glyphWidth = 5;
  static const glyphHeight = 7;
  static const letterGap = 1;
  static const lineGap = 2;
  static const lines = ['CLIP', 'BRIDGE'];

  static const _glyphs = <String, List<String>>{
    'B': ['####.', '#...#', '#...#', '####.', '#...#', '#...#', '####.'],
    'C': ['.###.', '#...#', '#....', '#....', '#....', '#...#', '.###.'],
    'D': ['####.', '#...#', '#...#', '#...#', '#...#', '#...#', '####.'],
    'E': ['#####', '#....', '#....', '####.', '#....', '#....', '#####'],
    'G': ['.###.', '#...#', '#....', '#.###', '#...#', '#...#', '.###.'],
    'I': ['.###.', '..#..', '..#..', '..#..', '..#..', '..#..', '.###.'],
    'L': ['#....', '#....', '#....', '#....', '#....', '#....', '#####'],
    'P': ['####.', '#...#', '#...#', '####.', '#....', '#....', '#....'],
    'R': ['####.', '#...#', '#...#', '####.', '#.#..', '#..#.', '#...#'],
  };

  static int lineWidth(String line) => line.length * (glyphWidth + letterGap) - letterGap;

  /// Width and height of the logo in cells.
  static int get width => lines.map(lineWidth).reduce((a, b) => a > b ? a : b);
  static int get height => lines.length * (glyphHeight + lineGap) - lineGap;

  /// The lit cells, as (x, y) in logo coordinates, each line centred.
  static List<(int, int)> cells() {
    final out = <(int, int)>[];
    for (var l = 0; l < lines.length; l++) {
      final line = lines[l];
      final x0 = (width - lineWidth(line)) ~/ 2;
      final y0 = l * (glyphHeight + lineGap);
      for (var c = 0; c < line.length; c++) {
        final glyph = _glyphs[line[c]]!;
        for (var y = 0; y < glyphHeight; y++) {
          for (var x = 0; x < glyphWidth; x++) {
            if (glyph[y][x] == '#') out.add((x0 + c * (glyphWidth + letterGap) + x, y0 + y));
          }
        }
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
