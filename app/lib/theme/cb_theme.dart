import 'package:flutter/material.dart';

/// The app's look: the launch splash's indigo palette (Material 3 from an
/// indigo seed, light and dark), the pixel font for headings and labels, and a
/// monospace face for everything else.
class CbFonts {
  static const pixel = 'Silkscreen';
  static const mono = 'JetBrainsMono';
}

class CbTheme {
  static const seed = Colors.indigo;

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
    final base = ThemeData(colorScheme: scheme, useMaterial3: true);
    final text = base.textTheme.apply(
      fontFamily: CbFonts.mono,
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );
    final shape6 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(6));

    return base.copyWith(
      scaffoldBackgroundColor: scheme.surface,
      textTheme: text,
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
      cardTheme: CardThemeData(
        color: CbColors.card(scheme),
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: shape6,
          minimumSize: const Size(64, 48),
          textStyle: const TextStyle(fontFamily: CbFonts.pixel, fontSize: 15, letterSpacing: 1),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: shape6,
          minimumSize: const Size(64, 44),
          foregroundColor: scheme.onSurface,
          side: BorderSide(color: scheme.outlineVariant),
          textStyle: const TextStyle(fontFamily: CbFonts.mono, fontSize: 13),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: shape6,
          textStyle: const TextStyle(fontFamily: CbFonts.mono, fontSize: 13),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: CbColors.card(scheme),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(6),
        ),
        textStyle: TextStyle(
          fontFamily: CbFonts.mono,
          fontSize: 12,
          color: scheme.onInverseSurface,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        waitDuration: const Duration(milliseconds: 400),
        showDuration: const Duration(seconds: 3),
        preferBelow: false,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: TextStyle(
          fontFamily: CbFonts.mono,
          fontSize: 13,
          color: scheme.onInverseSurface,
        ),
        actionTextColor: scheme.inversePrimary,
        shape: shape6,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        titleTextStyle: TextStyle(
          fontFamily: CbFonts.pixel,
          fontSize: 16,
          letterSpacing: 1,
          color: scheme.onSurface,
        ),
        contentTextStyle: TextStyle(
          fontFamily: CbFonts.mono,
          fontSize: 13,
          color: scheme.onSurface,
        ),
      ),
      listTileTheme: ListTileThemeData(iconColor: scheme.primary),
    );
  }
}

/// Colours the theme doesn't name directly, picked per brightness to match the mockups.
class CbColors {
  /// Card and input fill: white on the light ground, a step up from black on the dark one.
  static Color card(ColorScheme s) =>
      s.brightness == Brightness.dark ? s.surfaceContainerLow : s.surfaceContainerLowest;

  /// A slightly raised card (pinned items).
  static Color raised(ColorScheme s) =>
      s.brightness == Brightness.dark ? s.surfaceContainer : s.surfaceContainer;

  /// The faint cell grid behind screens.
  static Color grid(ColorScheme s) =>
      s.brightness == Brightness.dark ? s.surfaceContainer : s.surfaceContainerHigh;

  /// Inset areas such as the trackpad and the log.
  static Color inset(ColorScheme s) =>
      s.brightness == Brightness.dark ? s.surfaceContainerLowest : s.surfaceContainerLow;

  /// Soft glow around accent elements; dark mode only.
  static List<BoxShadow> glow(ColorScheme s, {double blur = 12, double alpha = 0.35}) =>
      s.brightness == Brightness.dark
      ? [
          BoxShadow(
            color: s.primary.withValues(alpha: alpha),
            blurRadius: blur,
          ),
        ]
      : const [];
}

/// Text styles that aren't part of the Material text theme.
class CbType {
  static TextStyle pixel(double size, Color color) =>
      TextStyle(fontFamily: CbFonts.pixel, fontSize: size, letterSpacing: 1, color: color);

  static TextStyle mono(double size, Color color, {FontWeight? weight}) =>
      TextStyle(fontFamily: CbFonts.mono, fontSize: size, color: color, fontWeight: weight);
}
