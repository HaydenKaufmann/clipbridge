import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../workspace/model.dart';
import 'layout_controller.dart';

/// The theme the app is drawn in: the active layout's, or the default while
/// layouts load.
final appThemeProvider = Provider<ThemeSpec>(
  (ref) => ref.watch(activeLayoutProvider).value?.layout.theme ?? const ThemeSpec(),
);
