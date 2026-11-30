import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../workspace/model.dart';
import 'theme_presets.dart';

/// The app's look, built from a layout's [ThemeSpec]: a colour scheme from a
/// preset (or the user's own seed colour), the heading font (pixel or mono)
/// for headings and labels, and a monospace face for everything else. The
/// default spec gives the launch splash's indigo palette with pixel headings.
class CbFonts {
  static const pixel = 'Silkscreen';
  static const mono = 'JetBrainsMono';

  /// The platform's text face (SF on Apple, Roboto elsewhere).
  static String get system => switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.macOS => 'CupertinoSystemText',
    _ => 'Roboto',
  };
}

class CbTheme {
  /// The default look (Pixel Indigo, pixel headings).
  static ThemeData light() => build(const ThemeSpec(), Brightness.light);
  static ThemeData dark() => build(const ThemeSpec(), Brightness.dark);

  /// The preset [spec] names, or the user's seed colour if it has one.
  static ThemePreset presetOf(ThemeSpec spec) => switch (spec.seed) {
    final int seed => ThemePreset.custom(Color(seed)),
    null => ThemePreset.byId(spec.preset),
  };

  /// Whether the app is drawn light, dark or as the phone is set. A preset
  /// that only has one brightness always wins.
  static ThemeMode modeOf(ThemeSpec spec) => switch (presetOf(spec).only) {
    Brightness.light => ThemeMode.light,
    Brightness.dark => ThemeMode.dark,
    null => switch (spec.brightness) {
      ThemeBrightness.system => ThemeMode.system,
      ThemeBrightness.light => ThemeMode.light,
      ThemeBrightness.dark => ThemeMode.dark,
    },
  };

  /// The theme for [spec] when [brightness] is wanted. Give MaterialApp
  /// both brightnesses and [modeOf] to pick between them.
  static ThemeData build(ThemeSpec spec, Brightness brightness) {
    final scheme = presetOf(spec).schemeFor(brightness);
    final headings = CbHeadings.of(spec.headingFont);
    final base = ThemeData(colorScheme: scheme, useMaterial3: true);
    final text = base.textTheme.apply(
      fontFamily: CbFonts.mono,
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );
    final shape6 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(6));

    return base.copyWith(
      extensions: [headings],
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
          textStyle: CbType.button(15),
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
        titleTextStyle: headings.style(16, scheme.onSurface),
        contentTextStyle: CbType.prose(13, scheme.onSurface),
      ),
      listTileTheme: ListTileThemeData(iconColor: scheme.primary),
      // Chips and segments as framed blocks: card fill, thin border, small
      // corners, mono labels; the chosen one in the primary container.
      chipTheme: ChipThemeData(
        backgroundColor: CbColors.card(scheme),
        selectedColor: scheme.primaryContainer,
        side: BorderSide(color: scheme.outlineVariant),
        shape: shape6,
        showCheckmark: false,
        labelStyle: TextStyle(fontFamily: CbFonts.mono, fontSize: 12, color: scheme.onSurface),
        secondaryLabelStyle: TextStyle(
          fontFamily: CbFonts.mono,
          fontSize: 12,
          color: scheme.onPrimaryContainer,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(shape6),
          side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontFamily: CbFonts.mono, fontSize: 12),
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) =>
                s.contains(WidgetState.selected) ? scheme.primaryContainer : CbColors.card(scheme),
          ),
        ),
      ),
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

/// The face used for headings, tab labels, badges and big buttons: the
/// pixel font, or (for themes that want it plainer) bold mono.
class CbHeadings extends ThemeExtension<CbHeadings> {
  static const pixel = CbHeadings._(CbFonts.pixel, 1, null);
  static const mono = CbHeadings._(CbFonts.mono, 0.5, FontWeight.w700);

  final String family;
  final double letterSpacing;
  final FontWeight? weight;

  const CbHeadings._(this.family, this.letterSpacing, this.weight);

  static CbHeadings of(HeadingFont f) => switch (f) {
    HeadingFont.pixel => pixel,
    HeadingFont.mono => mono,
  };

  TextStyle style(double size, [Color? color]) => TextStyle(
    fontFamily: family,
    fontSize: size,
    letterSpacing: letterSpacing,
    fontWeight: weight,
    color: color,
  );

  @override
  CbHeadings copyWith() => this;

  @override
  CbHeadings lerp(CbHeadings? other, double t) => t < 0.5 || other == null ? this : other;
}

/// Text styles that aren't part of the Material text theme.
class CbType {
  /// The theme's heading face (see [CbHeadings]); pixel if the theme has none.
  static TextStyle heading(BuildContext context, double size, [Color? color]) =>
      (Theme.of(context).extension<CbHeadings>() ?? CbHeadings.pixel).style(size, color);

  /// Always the pixel font, whatever the theme (the splash and logo).
  static TextStyle pixel(double size, Color color) => CbHeadings.pixel.style(size, color);

  /// Buttons, badges and status words (SEND, LEFT, NO DONGLE): bold mono,
  /// lightly spaced, easier to read than the pixel face at button sizes.
  /// The pixel face is kept for short headings.
  static TextStyle button(double size, [Color? color]) => TextStyle(
    fontFamily: CbFonts.mono,
    fontSize: size,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.2,
    color: color,
  );

  /// Full sentences (tips, notes, empty states, chat replies): the phone's
  /// own text face, which reads faster than mono at length. One point up
  /// from the mono size it replaces, as the system face runs smaller.
  static TextStyle prose(double size, Color color, {FontWeight? weight}) => TextStyle(
    fontFamily: CbFonts.system,
    fontSize: size + 1,
    height: 1.4,
    color: color,
    fontWeight: weight,
  );

  static TextStyle mono(double size, Color color, {FontWeight? weight}) =>
      TextStyle(fontFamily: CbFonts.mono, fontSize: size, color: color, fontWeight: weight);
}
