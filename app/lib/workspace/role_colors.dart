import 'package:flutter/material.dart';

import 'model.dart';

/// The colours for a [ThemeRole] in a scheme: the accent itself, text on
/// it, a softer container, and text on that. Picking by role keeps buttons
/// readable whatever the theme or light/dark (see `theme_test.dart`).
typedef RoleColors = ({Color main, Color onMain, Color container, Color onContainer});

RoleColors roleColors(ColorScheme s, ThemeRole role) => switch (role) {
  ThemeRole.primary => (
    main: s.primary,
    onMain: s.onPrimary,
    container: s.primaryContainer,
    onContainer: s.onPrimaryContainer,
  ),
  ThemeRole.secondary => (
    main: s.secondary,
    onMain: s.onSecondary,
    container: s.secondaryContainer,
    onContainer: s.onSecondaryContainer,
  ),
  ThemeRole.tertiary => (
    main: s.tertiary,
    onMain: s.onTertiary,
    container: s.tertiaryContainer,
    onContainer: s.onTertiaryContainer,
  ),
  ThemeRole.error => (
    main: s.error,
    onMain: s.onError,
    container: s.errorContainer,
    onContainer: s.onErrorContainer,
  ),
  ThemeRole.neutral => (
    main: s.onSurface,
    onMain: s.surface,
    container: s.surfaceContainerHighest,
    onContainer: s.onSurface,
  ),
};

/// [s] with [role] as its primary colours, for a page with its own accent.
ColorScheme withAccent(ColorScheme s, ThemeRole role) {
  if (role == ThemeRole.primary) return s;
  final c = roleColors(s, role);
  return s.copyWith(
    primary: c.main,
    onPrimary: c.onMain,
    primaryContainer: c.container,
    onPrimaryContainer: c.onContainer,
  );
}
