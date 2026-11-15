import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../workspace/model.dart';

/// The theme the app is drawn in. For now always the default (Pixel Indigo);
/// once layouts are stored it follows the active layout's theme.
final appThemeProvider = NotifierProvider<AppTheme, ThemeSpec>(AppTheme.new);

class AppTheme extends Notifier<ThemeSpec> {
  @override
  ThemeSpec build() => const ThemeSpec();

  void set(ThemeSpec spec) => state = spec;
}
