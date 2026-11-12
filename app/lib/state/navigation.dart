import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Which bottom tab is showing; screens switch it.
final selectedTabProvider = NotifierProvider<SelectedTab, int>(SelectedTab.new);

class SelectedTab extends Notifier<int> {
  /// The tabs, in bar order. DONGLE isn't a page: it goes back to the dongle list.
  static const remote = 0, library = 1, clipboard = 2, dongle = 3;

  @override
  int build() => remote;

  void select(int tab) => state = tab;
}

/// Whether the tabs are showing (true) or the dongle list the app opens on (false).
final shellOpenProvider = NotifierProvider<ShellOpen, bool>(ShellOpen.new);

class ShellOpen extends Notifier<bool> {
  @override
  bool build() => false;

  /// Shows the tabs, on REMOTE.
  void open() {
    ref.read(selectedTabProvider.notifier).select(SelectedTab.remote);
    state = true;
  }

  /// Back to the dongle list. The connection stays up until another dongle is picked.
  void close() => state = false;
}
