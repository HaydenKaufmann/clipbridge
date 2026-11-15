import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the tabs are showing (true) or the dongle list the app opens on (false).
final shellOpenProvider = NotifierProvider<ShellOpen, bool>(ShellOpen.new);

class ShellOpen extends Notifier<bool> {
  @override
  bool build() => false;

  /// Shows the tabs, on the first one (REMOTE in the Classic layout).
  void open() {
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
