/// The splash's 5×7 block font, shared by the logo and the credit line.
class PixelFont {
  static const glyphWidth = 5;
  static const glyphHeight = 7;
  static const letterGap = 1;
  static const spaceWidth = 3;

  static const _glyphs = <String, List<String>>{
    'A': ['.###.', '#...#', '#...#', '#####', '#...#', '#...#', '#...#'],
    'B': ['####.', '#...#', '#...#', '####.', '#...#', '#...#', '####.'],
    'C': ['.###.', '#...#', '#....', '#....', '#....', '#...#', '.###.'],
    'D': ['####.', '#...#', '#...#', '#...#', '#...#', '#...#', '####.'],
    'E': ['#####', '#....', '#....', '####.', '#....', '#....', '#####'],
    'F': ['#####', '#....', '#....', '####.', '#....', '#....', '#....'],
    'G': ['.###.', '#...#', '#....', '#.###', '#...#', '#...#', '.###.'],
    'H': ['#...#', '#...#', '#...#', '#####', '#...#', '#...#', '#...#'],
    'I': ['.###.', '..#..', '..#..', '..#..', '..#..', '..#..', '.###.'],
    'K': ['#...#', '#..#.', '#.#..', '##...', '#.#..', '#..#.', '#...#'],
    'L': ['#....', '#....', '#....', '#....', '#....', '#....', '#####'],
    'M': ['#...#', '##.##', '#.#.#', '#.#.#', '#...#', '#...#', '#...#'],
    'N': ['#...#', '##..#', '#.#.#', '#..##', '#...#', '#...#', '#...#'],
    'P': ['####.', '#...#', '#...#', '####.', '#....', '#....', '#....'],
    'R': ['####.', '#...#', '#...#', '####.', '#.#..', '#..#.', '#...#'],
    'U': ['#...#', '#...#', '#...#', '#...#', '#...#', '#...#', '.###.'],
    'Y': ['#...#', '#...#', '.#.#.', '..#..', '..#..', '..#..', '..#..'],
  };

  /// Whether [text] (case-insensitive) can be drawn: letters above and spaces.
  static bool supports(String text) =>
      text.toUpperCase().split('').every((c) => c == ' ' || _glyphs.containsKey(c));

  static int _charWidth(String c) => c == ' ' ? spaceWidth : glyphWidth;

  /// Width of [text] in cells.
  static int width(String text) {
    final chars = text.toUpperCase().split('');
    if (chars.isEmpty) return 0;
    return chars.map(_charWidth).reduce((a, b) => a + b) + (chars.length - 1) * letterGap;
  }

  /// The lit cells of [text] as (x, y), with (0, 0) at its top-left.
  static List<(int, int)> cells(String text) {
    assert(supports(text), 'no glyph for some character in "$text"');
    final out = <(int, int)>[];
    var x0 = 0;
    for (final c in text.toUpperCase().split('')) {
      final glyph = _glyphs[c];
      if (glyph != null) {
        for (var y = 0; y < glyphHeight; y++) {
          for (var x = 0; x < glyphWidth; x++) {
            if (glyph[y][x] == '#') out.add((x0 + x, y));
          }
        }
      }
      x0 += _charWidth(c) + letterGap;
    }
    return out;
  }
}
