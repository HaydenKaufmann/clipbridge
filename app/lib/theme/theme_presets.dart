import 'package:flutter/material.dart';

/// A built-in theme: a colour scheme for light and dark (or for one of them
/// only). Fonts, glow and the rest of the look come from [CbTheme].
class ThemePreset {
  final String id;
  final String name;
  final String description;

  /// If set, the preset is always drawn in this brightness, whatever the
  /// phone or the layout says (a green-on-black terminal has no light mode).
  final Brightness? only;
  final ColorScheme Function(Brightness) scheme;

  const ThemePreset({
    required this.id,
    required this.name,
    required this.description,
    this.only,
    required this.scheme,
  });

  /// The scheme to draw with when [requested] is wanted.
  ColorScheme schemeFor(Brightness requested) => scheme(only ?? requested);

  /// The default: the brown scheme of the brown custom colour, with a
  /// burgundy accent (the Store tile and other tertiary colours) instead of
  /// the olive yellow the brown seed would give.
  static final mahogany = ThemePreset(
    id: 'mahogany',
    name: 'Mahogany',
    description: 'Warm brown with a burgundy accent.',
    scheme: (b) {
      final base = ColorScheme.fromSeed(seedColor: const Color(0xFF6D4C41), brightness: b).copyWith(
        tertiaryFixed: const Color(0xFFFFD9DE),
        tertiaryFixedDim: const Color(0xFFFFB1BD),
        onTertiaryFixed: const Color(0xFF3E0414),
        onTertiaryFixedVariant: const Color(0xFF7A2A3C),
      );
      return b == Brightness.light
          ? base.copyWith(
              tertiary: const Color(0xFF8E2A3E),
              onTertiary: Colors.white,
              tertiaryContainer: const Color(0xFFFFD9DE),
              onTertiaryContainer: const Color(0xFF3E0414),
            )
          : base.copyWith(
              tertiary: const Color(0xFFFFB1BD),
              onTertiary: const Color(0xFF5C1126),
              tertiaryContainer: const Color(0xFF7A2A3C),
              onTertiaryContainer: const Color(0xFFFFD9DE),
            );
    },
  );

  /// The original ClipBridge look.
  static final pixelIndigo = ThemePreset(
    id: 'pixel_indigo',
    name: 'Pixel Indigo',
    description: 'The original look: indigo on white or black.',
    scheme: (b) => ColorScheme.fromSeed(seedColor: Colors.indigo, brightness: b),
  );

  static final terminal = ThemePreset(
    id: 'terminal',
    name: 'Terminal',
    description: 'Phosphor green on black.',
    only: Brightness.dark,
    scheme: (_) =>
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF33FF66),
          brightness: Brightness.dark,
          dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
        ).copyWith(
          primary: const Color(0xFF3DFF72),
          onPrimary: const Color(0xFF00210A),
          primaryContainer: const Color(0xFF0B3D1A),
          onPrimaryContainer: const Color(0xFFA6FFBC),
          surface: const Color(0xFF030703),
          onSurface: const Color(0xFFC2F5CD),
          onSurfaceVariant: const Color(0xFF83C793),
          surfaceContainerLowest: const Color(0xFF000000),
          surfaceContainerLow: const Color(0xFF07100A),
          surfaceContainer: const Color(0xFF0C180F),
          surfaceContainerHigh: const Color(0xFF122016),
          surfaceContainerHighest: const Color(0xFF18291C),
          outline: const Color(0xFF3E7A4C),
          outlineVariant: const Color(0xFF1E3B26),
          inverseSurface: const Color(0xFFC2F5CD),
          onInverseSurface: const Color(0xFF032008),
          inversePrimary: const Color(0xFF006E2C),
          // Button colours that stay in the palette.
          secondary: const Color(0xFF9BE8B0),
          onSecondary: const Color(0xFF00210A),
          secondaryContainer: const Color(0xFF1C3A25),
          onSecondaryContainer: const Color(0xFFC2F5CD),
          tertiary: const Color(0xFF5CE1E6),
          onTertiary: const Color(0xFF002022),
          tertiaryContainer: const Color(0xFF0B3B3D),
          onTertiaryContainer: const Color(0xFFA8F6F8),
          error: const Color(0xFFFF6B5E),
          onError: const Color(0xFF2D0300),
          errorContainer: const Color(0xFF4A120D),
          onErrorContainer: const Color(0xFFFFC2BC),
        ),
  );

  static final amber = ThemePreset(
    id: 'amber',
    name: 'Amber',
    description: 'Warm amber on near-black, like an old monitor.',
    only: Brightness.dark,
    scheme: (_) =>
        ColorScheme.fromSeed(
          seedColor: const Color(0xFFFFB000),
          brightness: Brightness.dark,
          dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
        ).copyWith(
          primary: const Color(0xFFFFB627),
          onPrimary: const Color(0xFF2A1800),
          primaryContainer: const Color(0xFF4A3000),
          onPrimaryContainer: const Color(0xFFFFDDA6),
          surface: const Color(0xFF0B0805),
          onSurface: const Color(0xFFF7DDB4),
          onSurfaceVariant: const Color(0xFFCBAE84),
          surfaceContainerLowest: const Color(0xFF050302),
          surfaceContainerLow: const Color(0xFF15100A),
          surfaceContainer: const Color(0xFF1C160E),
          surfaceContainerHigh: const Color(0xFF241C12),
          surfaceContainerHighest: const Color(0xFF2E2418),
          outline: const Color(0xFF8A6E45),
          outlineVariant: const Color(0xFF3E3120),
          inverseSurface: const Color(0xFFF7DDB4),
          onInverseSurface: const Color(0xFF2A1B06),
          inversePrimary: const Color(0xFF7F5600),
          // Button colours that stay in the palette.
          secondary: const Color(0xFFE8C48A),
          onSecondary: const Color(0xFF2A1800),
          secondaryContainer: const Color(0xFF3B2C17),
          onSecondaryContainer: const Color(0xFFF7DDB4),
          tertiary: const Color(0xFFFF8A3D),
          onTertiary: const Color(0xFF2E1100),
          tertiaryContainer: const Color(0xFF4D2508),
          onTertiaryContainer: const Color(0xFFFFCFAE),
          error: const Color(0xFFFF6B5E),
          onError: const Color(0xFF2D0300),
          errorContainer: const Color(0xFF4A120D),
          onErrorContainer: const Color(0xFFFFC2BC),
        ),
  );

  static final paper = ThemePreset(
    id: 'paper',
    name: 'Paper',
    description: 'Ink on warm paper; calm and easy to read.',
    only: Brightness.light,
    scheme: (_) =>
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF7A4E2D),
          brightness: Brightness.light,
        ).copyWith(
          surface: const Color(0xFFF5EFE3),
          onSurface: const Color(0xFF2B2118),
          onSurfaceVariant: const Color(0xFF5E5045),
          surfaceContainerLowest: const Color(0xFFFFFCF5),
          surfaceContainerLow: const Color(0xFFEFE7D8),
          surfaceContainer: const Color(0xFFE9E0CF),
          surfaceContainerHigh: const Color(0xFFE2D8C5),
          surfaceContainerHighest: const Color(0xFFDBD0BB),
          outlineVariant: const Color(0xFFCFC2AC),
        ),
  );

  static final highContrast = ThemePreset(
    id: 'high_contrast',
    name: 'High Contrast',
    description: 'Black and white with strong outlines.',
    scheme: (b) => b == Brightness.light
        ? ColorScheme.fromSeed(seedColor: const Color(0xFF0033CC)).copyWith(
            primary: const Color(0xFF0030C0),
            onPrimary: Colors.white,
            primaryContainer: const Color(0xFF0030C0),
            onPrimaryContainer: Colors.white,
            surface: Colors.white,
            onSurface: Colors.black,
            onSurfaceVariant: const Color(0xFF1F1F1F),
            surfaceContainerLowest: Colors.white,
            surfaceContainerLow: const Color(0xFFF2F2F2),
            surfaceContainer: const Color(0xFFE6E6E6),
            surfaceContainerHigh: const Color(0xFFD9D9D9),
            surfaceContainerHighest: const Color(0xFFCCCCCC),
            outline: Colors.black,
            outlineVariant: const Color(0xFF4D4D4D),
            inverseSurface: Colors.black,
            onInverseSurface: Colors.white,
            inversePrimary: const Color(0xFFFFE14D),
          )
        : ColorScheme.fromSeed(
            seedColor: const Color(0xFFFFE14D),
            brightness: Brightness.dark,
          ).copyWith(
            primary: const Color(0xFFFFE14D),
            onPrimary: Colors.black,
            primaryContainer: const Color(0xFFFFE14D),
            onPrimaryContainer: Colors.black,
            surface: Colors.black,
            onSurface: Colors.white,
            onSurfaceVariant: const Color(0xFFE6E6E6),
            surfaceContainerLowest: Colors.black,
            surfaceContainerLow: const Color(0xFF0D0D0D),
            surfaceContainer: const Color(0xFF1A1A1A),
            surfaceContainerHigh: const Color(0xFF262626),
            surfaceContainerHighest: const Color(0xFF333333),
            outline: Colors.white,
            outlineVariant: const Color(0xFFB3B3B3),
            inverseSurface: Colors.white,
            onInverseSurface: Colors.black,
            inversePrimary: const Color(0xFF0030C0),
          ),
  );

  /// The built-in presets, in picker order.
  static final all = [mahogany, pixelIndigo, terminal, amber, paper, highContrast];

  /// The preset named [id]; the default (Mahogany) for an unknown name (e.g.
  /// one from a newer app).
  static ThemePreset byId(String id) => all.firstWhere((p) => p.id == id, orElse: () => mahogany);

  /// A user's own colour: a scheme generated from [seed], for light and dark.
  static ThemePreset custom(Color seed) => ThemePreset(
    id: 'custom',
    name: 'Custom',
    description: 'Generated from your colour.',
    scheme: (b) => ColorScheme.fromSeed(seedColor: seed, brightness: b),
  );
}
