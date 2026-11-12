import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/clipbridge_device.dart';
import 'dongle_controller.dart';
import 'history_controller.dart';

/// Text to type that came from outside the app: "Share → ClipBridge" or the
/// "Type on computer" shortcut. The iOS side holds it until the app takes it
/// (ios/Runner/IncomingText.swift).
class IncomingTextSource {
  static const _channel = MethodChannel('clipbridge/incoming');

  /// [onAvailable] runs when text arrives while the app is already running.
  void listen(void Function() onAvailable) => _channel.setMethodCallHandler((call) async {
    if (call.method == 'available') onAvailable();
  });

  void close() => _channel.setMethodCallHandler(null);

  /// The waiting text, or null. Taking it removes it from the iOS side.
  Future<String?> take() async {
    try {
      return await _channel.invokeMethod<String>('take');
    } on MissingPluginException {
      return null; // not on iOS
    }
  }
}

final incomingTextSourceProvider = Provider<IncomingTextSource>((ref) => IncomingTextSource());

enum IncomingPhase { waiting, sending, sent, failed }

/// One piece of incoming text on its way to the computer.
class IncomingSend {
  final String text;
  final IncomingPhase phase;
  final String? error;
  final bool kept; // the user saved it to history

  const IncomingSend(this.text, this.phase, {this.error, this.kept = false});

  bool get busy => phase == IncomingPhase.waiting || phase == IncomingPhase.sending;
}

final incomingTextProvider = NotifierProvider<IncomingTextController, IncomingSend?>(
  IncomingTextController.new,
);

/// Takes incoming text, waits for the dongle and sends it. The text is only
/// held in memory: it isn't logged, and it goes into history only if the user
/// taps "Keep in history".
class IncomingTextController extends Notifier<IncomingSend?> {
  static const connectTimeout = Duration(seconds: 30);

  Timer? _timeout;
  ProviderSubscription<bool>? _ready;
  bool _taking = false;

  @override
  IncomingSend? build() {
    final source = ref.watch(incomingTextSourceProvider);
    source.listen(() => unawaited(check()));
    ref.onDispose(() {
      source.close();
      _stopWaiting();
    });
    // Text that launched the app is already waiting.
    unawaited(Future.microtask(check));
    return null;
  }

  /// Picks up waiting text, unless the last one is still on its way.
  Future<void> check() async {
    if (_taking || (state?.busy ?? false)) return;
    _taking = true;
    try {
      final text = await ref.read(incomingTextSourceProvider).take();
      if (ref.mounted && text != null && text.isNotEmpty) _start(text);
    } finally {
      _taking = false;
    }
  }

  void _start(String text) {
    _stopWaiting();
    state = IncomingSend(text, IncomingPhase.waiting);
    _timeout = Timer(connectTimeout, _gaveUp);
    _ready = ref.listen(dongleProvider.select((s) => s.canSend), (_, canSend) {
      if (canSend) unawaited(_send());
    }, fireImmediately: true);
  }

  void _stopWaiting() {
    _timeout?.cancel();
    _ready?.close();
    _ready = null;
  }

  void _gaveUp() {
    final s = state;
    if (s == null || s.phase != IncomingPhase.waiting) return;
    _stopWaiting();
    final dongle = ref.read(dongleProvider);
    final error = switch (dongle) {
      DongleState(known: []) => 'Pair with a dongle first.',
      DongleState(connection: DongleConnection.bluetoothOff) => 'Turn on Bluetooth to send it.',
      DongleState(connection: DongleConnection.connected, checkingPairing: false) =>
        '${dongle.name} isn\'t paired with this phone.',
      _ => 'Couldn\'t reach ${dongle.targetName}.',
    };
    state = IncomingSend(s.text, IncomingPhase.failed, error: error);
  }

  Future<void> _send() async {
    final s = state;
    if (s == null || s.phase != IncomingPhase.waiting) return;
    _stopWaiting();
    state = IncomingSend(s.text, IncomingPhase.sending);
    try {
      await ref.read(dongleProvider.notifier).send(s.text);
      if (ref.mounted && state?.text == s.text) {
        state = IncomingSend(s.text, IncomingPhase.sent);
      }
    } catch (e) {
      if (!ref.mounted) return;
      final error = switch (e) {
        ClipBridgeWriteException(:final message) => message,
        StateError() => 'Lost the connection to the dongle.',
        _ => 'Couldn\'t send it: $e',
      };
      state = IncomingSend(s.text, IncomingPhase.failed, error: error);
    }
  }

  /// Tries a failed send again.
  void retry() {
    final s = state;
    if (s == null || s.phase != IncomingPhase.failed) return;
    ref.read(dongleProvider.notifier).reconnect();
    _start(s.text);
  }

  /// Saves the text to history, marked as sent if it was.
  Future<void> keep() async {
    final s = state;
    if (s == null || s.kept || s.busy) return;
    await ref.read(historyProvider.notifier).keep(s.text, sent: s.phase == IncomingPhase.sent);
    if (ref.mounted && state == s) {
      state = IncomingSend(s.text, s.phase, error: s.error, kept: true);
    }
  }

  /// Drops the text (cancelling it if it hasn't been sent), then looks for more.
  void dismiss() {
    if (state?.phase == IncomingPhase.sending) return; // can't take back a send in flight
    _stopWaiting();
    state = null;
    unawaited(check());
  }
}
