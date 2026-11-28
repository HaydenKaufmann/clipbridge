import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../remote/remote_input.dart';
import '../../state/dongle_controller.dart';

/// State the remote-control blocks share, so a trackpad, key bar and keyboard
/// can sit anywhere on a page (or on different pages) and still act as one.

/// The one input stream to the dongle: pointer motion is batched in here, so
/// every block must use the same instance.
final remoteInputProvider = Provider<RemoteInput>((ref) {
  final input = RemoteInput(ref.read(dongleProvider.notifier).sendInput);
  ref.onDispose(input.dispose);
  return input;
});

/// Sticky modifiers (HidMod bits): they apply to the next key, then clear,
/// like iOS shift. Set from the key bar, used by any key sent after.
final stickyModsProvider = NotifierProvider<StickyMods, int>(StickyMods.new);

class StickyMods extends Notifier<int> {
  @override
  int build() => 0;

  void toggle(int bit) => state ^= bit;

  /// The modifiers to apply to the key being sent; clears them.
  int take() {
    final m = state;
    if (m != 0) state = 0;
    return m;
  }
}

/// Whether the live keyboard should be up. Buttons flip it; the hidden
/// capture field follows it and reports back when iOS dismisses the keyboard.
final liveKeyboardProvider = NotifierProvider<LiveKeyboard, bool>(LiveKeyboard.new);

class LiveKeyboard extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool open) => state = open;

  void toggle() => state = !state;
}
