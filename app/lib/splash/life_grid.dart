import 'dart:math';
import 'dart:typed_data';

/// Conway's Game of Life on a wrap-around (toroidal) grid.
///
/// Rules: a live cell with 2 or 3 live neighbours survives; a dead cell with
/// exactly 3 comes alive; everything else dies or stays dead.
class LifeGrid {
  final int cols;
  final int rows;
  Uint8List _cells;
  Uint8List _next;

  LifeGrid(this.cols, this.rows)
    : assert(cols > 0 && rows > 0),
      _cells = Uint8List(cols * rows),
      _next = Uint8List(cols * rows);

  int index(int x, int y) => y * cols + x;

  bool alive(int x, int y) => _cells[index(x % cols, y % rows)] == 1;

  bool aliveAt(int i) => _cells[i] == 1;

  void set(int x, int y, bool alive) => _cells[index(x % cols, y % rows)] = alive ? 1 : 0;

  int get population => _cells.fold(0, (sum, c) => sum + c);

  /// Fills the grid at random with roughly [density] of the cells alive.
  void seedRandom(Random random, {double density = 0.3}) {
    for (var i = 0; i < _cells.length; i++) {
      _cells[i] = random.nextDouble() < density ? 1 : 0;
    }
  }

  /// Advances one generation.
  void step() {
    for (var y = 0; y < rows; y++) {
      final up = (y - 1 + rows) % rows, down = (y + 1) % rows;
      for (var x = 0; x < cols; x++) {
        final left = (x - 1 + cols) % cols, right = (x + 1) % cols;
        final n =
            _cells[up * cols + left] +
            _cells[up * cols + x] +
            _cells[up * cols + right] +
            _cells[y * cols + left] +
            _cells[y * cols + right] +
            _cells[down * cols + left] +
            _cells[down * cols + x] +
            _cells[down * cols + right];
        final i = y * cols + x;
        _next[i] = (n == 3 || (n == 2 && _cells[i] == 1)) ? 1 : 0;
      }
    }
    final t = _cells;
    _cells = _next;
    _next = t;
  }
}
