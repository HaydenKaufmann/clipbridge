import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/splash/life_grid.dart';
import 'package:clipbridge/splash/pixel_font.dart';
import 'package:clipbridge/splash/pixel_logo.dart';

Set<(int, int)> liveCells(LifeGrid g) => {
  for (var y = 0; y < g.rows; y++)
    for (var x = 0; x < g.cols; x++)
      if (g.alive(x, y)) (x, y),
};

LifeGrid withCells(int cols, int rows, Iterable<(int, int)> cells) {
  final g = LifeGrid(cols, rows);
  for (final (x, y) in cells) {
    g.set(x, y, true);
  }
  return g;
}

void main() {
  group('LifeGrid', () {
    test('a block is a still life', () {
      final block = {(2, 2), (3, 2), (2, 3), (3, 3)};
      final g = withCells(8, 8, block)..step();
      expect(liveCells(g), block);
    });

    test('a blinker oscillates with period 2', () {
      final horizontal = {(1, 2), (2, 2), (3, 2)};
      final vertical = {(2, 1), (2, 2), (2, 3)};
      final g = withCells(6, 6, horizontal)..step();
      expect(liveCells(g), vertical);
      g.step();
      expect(liveCells(g), horizontal);
    });

    test('a glider moves one cell diagonally every 4 generations', () {
      final glider = {(1, 0), (2, 1), (0, 2), (1, 2), (2, 2)};
      final g = withCells(10, 10, glider);
      for (var i = 0; i < 4; i++) {
        g.step();
      }
      expect(liveCells(g), {for (final (x, y) in glider) (x + 1, y + 1)});
    });

    test('the grid wraps around, so a glider survives crossing the edge', () {
      final glider = {(1, 0), (2, 1), (0, 2), (1, 2), (2, 2)};
      final g = withCells(6, 6, glider);
      for (var i = 0; i < 24; i++) {
        g.step(); // 6 cells diagonally: back where it started
      }
      expect(liveCells(g), glider);
    });

    test('a lone cell dies and an empty grid stays empty', () {
      final g = withCells(5, 5, {(2, 2)})..step();
      expect(g.population, 0);
      g.step();
      expect(g.population, 0);
    });

    test('random seeding is reproducible and roughly the requested density', () {
      final a = LifeGrid(50, 50)..seedRandom(Random(1), density: 0.3);
      final b = LifeGrid(50, 50)..seedRandom(Random(1), density: 0.3);
      expect(liveCells(a), liveCells(b));
      expect(a.population / 2500, closeTo(0.3, 0.05));
    });
  });

  group('PixelLogo', () {
    test('is 35 x 16 cells and fits a 40-column grid', () {
      expect(PixelLogo.width, 35);
      expect(PixelLogo.height, 16);
    });

    test('centres every lit cell inside the grid', () {
      const cols = 40, rows = 87;
      final cells = PixelLogo.centredIn(cols, rows);
      expect(cells.length, PixelLogo.cells().length);
      for (final i in cells) {
        expect(i, inInclusiveRange(0, cols * rows - 1));
      }
      final xs = cells.map((i) => i % cols), ys = cells.map((i) => i ~/ cols);
      // Centred to within a cell on both axes.
      expect((xs.reduce(min) - (cols - 1 - xs.reduce(max))).abs(), lessThanOrEqualTo(1));
      expect((ys.reduce(min) - (rows - 1 - ys.reduce(max))).abs(), lessThanOrEqualTo(1));
    });
  });

  group('PixelFont', () {
    test('has every letter of the logo and the credit', () {
      expect(PixelFont.supports('CLIP BRIDGE'), isTrue);
      expect(PixelFont.supports('Hayden Kaufmann'), isTrue);
      expect(PixelFont.supports('Hayden2'), isFalse);
    });

    test('measures text: 5-wide letters, 3-wide spaces, 1-cell gaps', () {
      expect(PixelFont.width('A'), 5);
      expect(PixelFont.width('AB'), 11);
      expect(PixelFont.width('A B'), 15);
      expect(PixelFont.width('Hayden Kaufmann'), 87);
      expect(PixelFont.width(''), 0);
    });

    test('every lit cell is inside the measured box', () {
      const text = 'Hayden Kaufmann';
      final cells = PixelFont.cells(text);
      expect(cells, isNotEmpty);
      for (final (x, y) in cells) {
        expect(x, inInclusiveRange(0, PixelFont.width(text) - 1));
        expect(y, inInclusiveRange(0, PixelFont.glyphHeight - 1));
      }
      // Case doesn't matter.
      expect(PixelFont.cells('hayden kaufmann'), cells);
    });
  });
}
