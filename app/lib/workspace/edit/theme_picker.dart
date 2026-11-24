import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/layout_controller.dart';
import '../../theme/cb_theme.dart';
import '../../theme/theme_presets.dart';
import '../../widgets/cb_widgets.dart';
import '../model.dart';

/// Seed colours offered for a custom theme. Any seed gives a readable scheme
/// (`ColorScheme.fromSeed`); these just make picking quick.
const customSeeds = [
  0xFFE53935, // red
  0xFFF4511E, // deep orange
  0xFFFFB300, // amber
  0xFF7CB342, // light green
  0xFF00897B, // teal
  0xFF039BE5, // light blue
  0xFF3949AB, // indigo
  0xFF8E24AA, // purple
  0xFFD81B60, // pink
  0xFF6D4C41, // brown
  0xFF546E7A, // blue grey
  0xFF212121, // near black
];

/// Opens the theme picker for layout [layoutId]. Every pick is applied (and
/// saved, and undoable) straight away, so the app behind shows it.
Future<void> editTheme(BuildContext context, int layoutId) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => FractionallySizedBox(heightFactor: 0.85, child: ThemePicker(layoutId: layoutId)),
);

class ThemePicker extends ConsumerWidget {
  final int layoutId;

  const ThemePicker({super.key, required this.layoutId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stored = ref.watch(layoutsProvider).value?.byId(layoutId);
    if (stored == null) return const Center(child: CircularProgressIndicator());
    final theme = stored.layout.theme;
    final preset = CbTheme.presetOf(theme);
    final scheme = Theme.of(context).colorScheme;
    final phone = MediaQuery.platformBrightnessOf(context);

    void set(ThemeSpec Function(ThemeSpec) change) => ref
        .read(layoutsProvider.notifier)
        .edit(layoutId, (l) => l.copyWith(theme: change(l.theme)));

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        Text(
          'THEME · ${stored.layout.name.toUpperCase()}',
          style: CbType.heading(context, 16, scheme.onSurface),
        ),
        const SizedBox(height: 16),
        const SectionLabel('Look'),
        const SizedBox(height: 8),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.5,
          children: [
            for (final p in ThemePreset.all)
              _PresetCard(
                name: p.name,
                scheme: p.schemeFor(_shown(theme, p, phone)),
                headings: CbHeadings.of(theme.headingFont),
                selected: theme.seed == null && preset.id == p.id,
                onTap: () => set(
                  (t) =>
                      ThemeSpec(preset: p.id, brightness: t.brightness, headingFont: t.headingFont),
                ),
              ),
          ],
        ),
        const SizedBox(height: 20),
        const SectionLabel('Or your own colour'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final seed in customSeeds)
              Semantics(
                button: true,
                selected: theme.seed == seed,
                label: 'Colour ${seed.toRadixString(16).substring(2)}',
                excludeSemantics: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: () => set(
                    (t) => ThemeSpec(
                      preset: t.preset,
                      seed: seed,
                      brightness: t.brightness,
                      headingFont: t.headingFont,
                    ),
                  ),
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Color(seed),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: theme.seed == seed ? scheme.onSurface : scheme.outlineVariant,
                        width: theme.seed == seed ? 3 : 1,
                      ),
                    ),
                    child: theme.seed == seed
                        ? const Icon(Icons.check, color: Colors.white, size: 20)
                        : null,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 20),
        const SectionLabel('Light or dark'),
        const SizedBox(height: 8),
        SegmentedButton<ThemeBrightness>(
          segments: const [
            ButtonSegment(
              value: ThemeBrightness.system,
              label: Text('Phone'),
              icon: Icon(Icons.brightness_auto_outlined),
            ),
            ButtonSegment(
              value: ThemeBrightness.light,
              label: Text('Light'),
              icon: Icon(Icons.light_mode_outlined),
            ),
            ButtonSegment(
              value: ThemeBrightness.dark,
              label: Text('Dark'),
              icon: Icon(Icons.dark_mode_outlined),
            ),
          ],
          selected: {theme.brightness},
          onSelectionChanged: preset.only != null
              ? null
              : (v) => set(
                  (t) => ThemeSpec(
                    preset: t.preset,
                    seed: t.seed,
                    brightness: v.single,
                    headingFont: t.headingFont,
                  ),
                ),
        ),
        if (preset.only case final only?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '${preset.name} is always ${only.name}.',
              style: CbType.mono(12, scheme.onSurfaceVariant),
            ),
          ),
        const SizedBox(height: 20),
        const SectionLabel('Headings'),
        const SizedBox(height: 8),
        SegmentedButton<HeadingFont>(
          segments: [
            ButtonSegment(
              value: HeadingFont.pixel,
              label: Text('PIXEL', style: CbHeadings.pixel.style(13)),
            ),
            ButtonSegment(
              value: HeadingFont.mono,
              label: Text('MONO', style: CbHeadings.mono.style(13)),
            ),
          ],
          selected: {theme.headingFont},
          onSelectionChanged: (v) => set(
            (t) => ThemeSpec(
              preset: t.preset,
              seed: t.seed,
              brightness: t.brightness,
              headingFont: v.single,
            ),
          ),
        ),
      ],
    );
  }

  /// The brightness a preset card previews: the preset's own if it has
  /// only one, else what the layout asks for, else the phone's.
  static Brightness _shown(ThemeSpec t, ThemePreset p, Brightness phone) =>
      p.only ??
      switch (t.brightness) {
        ThemeBrightness.light => Brightness.light,
        ThemeBrightness.dark => Brightness.dark,
        ThemeBrightness.system => phone,
      };
}

/// A small picture of a preset: its page, a card, a heading and a button.
class _PresetCard extends StatelessWidget {
  final String name;
  final ColorScheme scheme;
  final CbHeadings headings;
  final bool selected;
  final VoidCallback onTap;

  const _PresetCard({
    required this.name,
    required this.scheme,
    required this.headings,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final outer = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: '$name theme',
      excludeSemantics: true,
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: selected ? outer.primary : outer.outlineVariant,
            width: selected ? 3 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  name.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: headings.style(11, scheme.onSurface),
                ),
                const Spacer(),
                Container(
                  height: 18,
                  decoration: BoxDecoration(
                    color: CbColors.card(scheme),
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text('> grep', style: CbType.mono(9, scheme.onSurfaceVariant)),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 18,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    for (final c in [scheme.secondary, scheme.tertiary])
                      Container(
                        width: 18,
                        height: 18,
                        margin: const EdgeInsets.only(left: 4),
                        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
