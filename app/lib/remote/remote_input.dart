import 'dart:async';

import 'package:flutter/foundation.dart';

import 'input_ops.dart';

/// Turns trackpad gestures and key presses into input batches.
///
/// Pointer motion is accumulated and flushed at most every [frame]. A new
/// batch is only sent once the previous one has gone out, so a slow link adds
/// no backlog: the next batch simply carries more motion.
class RemoteInput {
  static const frame = Duration(milliseconds: 16);

  /// Phone points -> mouse counts. macOS adds its own acceleration on top.
  double sensitivity = 1.6;

  /// Finger travel (points) per scroll step.
  static const scrollStep = 18.0;

  final Future<void> Function(Uint8List ops) _send;
  Timer? _timer;
  bool _inFlight = false;

  double _dx = 0, _dy = 0, _scrollX = 0, _scrollY = 0;
  int _buttons = 0;
  bool _buttonsChanged = false;
  final _pending = InputBatch();

  RemoteInput(this._send);

  void dispose() {
    _timer?.cancel();
    if (_buttons != 0) {
      _buttons = 0;
      _buttonsChanged = true;
      unawaited(_flush());
    }
  }

  int get buttons => _buttons;

  void move(double dx, double dy) {
    _dx += dx * sensitivity;
    _dy += dy * sensitivity;
    _schedule();
  }

  /// Two-finger drag. Content follows the fingers when macOS "natural
  /// scrolling" is on (the default), and the opposite when it's off.
  void scroll(double dx, double dy) {
    _scrollX -= dx;
    _scrollY -= dy;
    _schedule();
  }

  void setButton(int button, bool down) {
    final next = down ? _buttons | button : _buttons & ~button;
    if (next == _buttons) return;
    _buttons = next;
    _buttonsChanged = true;
    _schedule(now: true);
  }

  void click(int button) {
    _pending
      ..mouse(buttons: _buttons | button)
      ..mouse(buttons: _buttons);
    _schedule(now: true);
  }

  void key(int keycode, {int mods = 0}) {
    _pending.key(keycode, mods: mods);
    _schedule(now: true);
  }

  void char(String c, {int mods = 0}) {
    _pending.char(c, mods: mods);
    _schedule(now: true);
  }

  void text(String s) {
    _pending.text(s);
    _schedule(now: true);
  }

  void _schedule({bool now = false}) {
    if (now) {
      _timer?.cancel();
      _timer = null;
      unawaited(_flush());
    } else {
      _timer ??= Timer(frame, () {
        _timer = null;
        unawaited(_flush());
      });
    }
  }

  Future<void> _flush() async {
    if (_inFlight) return; // picked up when the current send finishes

    final mx = _dx.truncate(), my = _dy.truncate();
    final wheel = (_scrollY / scrollStep).truncate();
    final pan = (_scrollX / scrollStep).truncate();
    if (mx != 0 || my != 0 || wheel != 0 || pan != 0 || _buttonsChanged) {
      _pending.mouse(buttons: _buttons, dx: mx, dy: my, wheel: wheel, pan: pan);
      _dx -= mx;
      _dy -= my;
      _scrollY -= wheel * scrollStep;
      _scrollX -= pan * scrollStep;
      _buttonsChanged = false;
    }
    if (_pending.isEmpty) return;

    _inFlight = true;
    try {
      await _send(_pending.take());
    } on Object catch (e) {
      // Input is best effort; a dropped frame isn't worth surfacing to the
      // user, but it's worth a line in the log.
      debugPrint('Dropped a remote input frame: $e');
    } finally {
      _inFlight = false;
    }
    if (!_pending.isEmpty || _dx.abs() >= 1 || _dy.abs() >= 1 || _buttonsChanged) {
      _schedule();
    }
  }
}
