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

  /// Shows the tabs, on the first one (REMOTE in the Classic layout).
  void open() {
    ref.read(selectedTabProvider.notifier).select(SelectedTab.remote);
    ref.read(selectedPageProvider.notifier).select(null);
    state = true;
  }

  /// Back to the dongle list. The connection stays up until another dongle is picked.
  void close() => state = false;
}

/// The page showing in a layout-driven shell, by page id; null is the first
/// page. An id that isn't in the layout (a deleted page) also means the first.
final selectedPageProvider = NotifierProvider<SelectedPage, String?>(SelectedPage.new);

class SelectedPage extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? pageId) => state = pageId;
}
