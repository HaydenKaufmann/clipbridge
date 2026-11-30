import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/theme/theme_presets.dart';
import 'package:clipbridge/widgets/cb_widgets.dart';
import 'package:clipbridge/workspace/model.dart';
import 'package:clipbridge/workspace/role_colors.dart';

/// WCAG contrast ratio between two opaque colours.
double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
}

/// The text/background pairs the app draws, with the ratio each needs:
/// 4.5 for text, 3 for accents and icons (WCAG AA).
Map<String, (Color, Color, double)> pairs(ColorScheme s) => {
  'text on page': (s.onSurface, s.surface, 4.5),
  'secondary text on page': (s.onSurfaceVariant, s.surface, 4.5),
  'text on card': (s.onSurface, CbColors.card(s), 4.5),
  'secondary text on card': (s.onSurfaceVariant, CbColors.card(s), 4.5),
  'text on raised card': (s.onSurface, CbColors.raised(s), 4.5),
  'text on inset (trackpad legend, log)': (s.onSurfaceVariant, CbColors.inset(s), 4.5),
  'accent on page': (s.primary, s.surface, 3),
  'accent icon on card': (s.primary, CbColors.card(s), 3),
  'button text': (s.onPrimary, s.primary, 4.5),
  'pressed key text': (s.onPrimaryContainer, s.primaryContainer, 4.5),
  'snack bar text': (s.onInverseSurface, s.inverseSurface, 4.5),
  'snack bar action': (s.inversePrimary, s.inverseSurface, 3),
  'error text on card': (s.error, CbColors.card(s), 4.5),
  // Tool buttons in every colour, solid (text on the colour) and outlined
  // (the colour on a card).
  for (final role in ThemeRole.values) ...{
    'solid ${role.name} button': (roleColors(s, role).onMain, roleColors(s, role).main, 4.5),
    'outlined ${role.name} button': (roleColors(s, role).main, CbColors.card(s), 4.5),
  },
};

void main() {
  group('the default theme is today\'s look', () {
    for (final b in Brightness.values) {
      test(b.name, () {
        final t = CbTheme.build(const ThemeSpec(), b);
        final today = ColorScheme.fromSeed(seedColor: Colors.indigo, brightness: b);
        expect(t.colorScheme, today);
        expect(t.extension<CbHeadings>(), CbHeadings.pixel);
        final button = t.filledButtonTheme.style!.textStyle!.resolve({})!;
        // Buttons are bold mono; the pixel face is for headings.
        expect(
          (button.fontFamily, button.fontSize, button.fontWeight),
          (CbFonts.mono, 15, FontWeight.w700),
        );
        expect(t.textTheme.bodyMedium!.fontFamily, CbFonts.mono);
        expect(
          CbTheme.light().colorScheme,
          CbTheme.build(const ThemeSpec(), Brightness.light).colorScheme,
        );
      });
    }

    test('follows the phone\'s light/dark setting', () {
      expect(CbTheme.modeOf(const ThemeSpec()), ThemeMode.system);
    });
  });

  group('every preset is readable', () {
    for (final p in ThemePreset.all) {
      for (final b in p.only == null ? Brightness.values : [p.only!]) {
        test('${p.name} (${b.name})', () {
          final s = CbTheme.build(ThemeSpec(preset: p.id), b).colorScheme;
          expect(s.brightness, b);
          for (final MapEntry(key: what, value: (fg, bg, need)) in pairs(s).entries) {
            final ratio = contrast(fg, bg);
            expect(ratio, greaterThanOrEqualTo(need), reason: '$what: ${ratio.toStringAsFixed(2)}');
          }
        });
      }
    }

    test('so are colours generated from a seed', () {
      for (final seed in [0xFFE53935, 0xFF00897B, 0xFFFDD835, 0xFF8E24AA, 0xFF795548]) {
        for (final b in Brightness.values) {
          final s = CbTheme.build(ThemeSpec(seed: seed), b).colorScheme;
          for (final MapEntry(key: what, value: (fg, bg, need)) in pairs(s).entries) {
            expect(contrast(fg, bg), greaterThanOrEqualTo(need), reason: '$seed ${b.name} $what');
          }
        }
      }
    });
  });

  group('picking a theme', () {
    test('one-brightness presets ignore the requested brightness', () {
      const spec = ThemeSpec(preset: 'terminal', brightness: ThemeBrightness.light);
      expect(CbTheme.modeOf(spec), ThemeMode.dark);
      expect(CbTheme.build(spec, Brightness.light).colorScheme.brightness, Brightness.dark);
      expect(CbTheme.modeOf(const ThemeSpec(preset: 'paper')), ThemeMode.light);
    });

    test('a layout can pin light or dark', () {
      expect(CbTheme.modeOf(const ThemeSpec(brightness: ThemeBrightness.dark)), ThemeMode.dark);
      expect(CbTheme.modeOf(const ThemeSpec(brightness: ThemeBrightness.light)), ThemeMode.light);
    });

    test('an unknown preset falls back to Pixel Indigo; a seed wins over the preset', () {
      expect(CbTheme.presetOf(const ThemeSpec(preset: 'neon')).id, 'pixel_indigo');
      final custom = CbTheme.build(
        const ThemeSpec(preset: 'terminal', seed: 0xFFE53935),
        Brightness.light,
      );
      expect(custom.colorScheme, ColorScheme.fromSeed(seedColor: const Color(0xFFE53935)));
    });

    testWidgets('mono headings reach the widgets', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: CbTheme.build(const ThemeSpec(headingFont: HeadingFont.mono), Brightness.light),
          home: const Scaffold(body: ScreenHeader(title: 'REMOTE')),
        ),
      );
      final style = tester.widget<Text>(find.text('REMOTE')).style!;
      expect(style.fontFamily, CbFonts.mono);
      expect(style.fontWeight, FontWeight.w700);
    });
  });
}
