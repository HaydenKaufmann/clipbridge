import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the open app's page is in edit mode: blocks show their menus and
/// the page can be changed. Leaving the app leaves edit mode.
final editModeProvider = NotifierProvider<EditMode, bool>(EditMode.new);

class EditMode extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool on) => state = on;
}
