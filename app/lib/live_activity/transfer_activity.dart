import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/dongle_controller.dart';

/// Turns transfer progress into the iOS Live Activity (Dynamic Island and
/// Lock Screen): started once a send has run for [startAfter] (a quick send
/// never flashes it), updated at most every [every], and ended with "Sent"
/// or, if it stopped short, "Didn't finish". [call] reaches the native side.
class TransferActivityReporter {
  final Future<void> Function(String method, Map<String, Object?> args) call;
  final Duration startAfter;
  final Duration every;

  TransferActivityReporter(
    this.call, {
    this.startAfter = const Duration(milliseconds: 800),
    this.every = const Duration(milliseconds: 300),
  });

  Timer? _pending;
  bool _started = false;
  double _last = 0;
  DateTime _lastSent = DateTime.fromMillisecondsSinceEpoch(0);
  String _dongle = '';

  /// The latest progress (null when no transfer is running) and the name
  /// of the dongle it goes to.
  void onProgress(double? progress, String dongle) {
    if (progress == null) {
      _pending?.cancel();
      _pending = null;
      if (_started) unawaited(call('end', {'phase': _last >= 0.999 ? 'sent' : 'stopped'}));
      _started = false;
      _last = 0;
      return;
    }
    _last = progress;
    _dongle = dongle;
    if (!_started) {
      _pending ??= Timer(startAfter, () {
        _pending = null;
        _started = true;
        unawaited(call('start', {'dongle': _dongle}));
        _send();
      });
      return;
    }
    if (progress >= 1 || DateTime.now().difference(_lastSent) >= every) _send();
  }

  void _send() {
    _lastSent = DateTime.now();
    unawaited(call('update', {'progress': _last}));
  }

  void dispose() => _pending?.cancel();
}

const _channel = MethodChannel('clipbridge/live_activity');

Future<void> _native(String method, Map<String, Object?> args) async {
  if (kIsWeb || !Platform.isIOS) return;
  try {
    await _channel.invokeMethod<void>(method, args);
  } on MissingPluginException {
    // Tests and older builds have no native side.
  } on PlatformException {
    // Live Activities off, or the system said no: the app carries on.
  }
}

/// Watches the dongle's transfers for as long as the app runs; the app's
/// root reads it once.
final transferActivityProvider = Provider<TransferActivityReporter>((ref) {
  final reporter = TransferActivityReporter(_native);
  ref.listen(dongleProvider.select((s) => (s.progress, s.name)), (prev, next) {
    reporter.onProgress(next.$1, next.$2);
    // A short buzz as a send lands, wherever it was started from.
    final was = prev?.$1;
    if (next.$1 == null && was != null && was >= 0.999) {
      unawaited(HapticFeedback.mediumImpact());
    }
  });
  ref.onDispose(reporter.dispose);
  return reporter;
});
