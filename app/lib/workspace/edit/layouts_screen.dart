import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ble/known_dongle.dart';
import '../../state/dongle_controller.dart';
import '../../home/apps.dart';
import '../../home/home_edits.dart';
import '../../home/home_model.dart';
import '../../state/layout_controller.dart';
import '../../theme/cb_theme.dart';
import '../../widgets/cb_widgets.dart';
import '../layout_repository.dart';
import '../model.dart';
import '../modules/block_feedback.dart';
import '../templates.dart';
import 'theme_picker.dart';

/// Opens the home screens list (layouts, in the code).
Future<void> openLayouts(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LayoutsScreen()));

/// Every layout: which is the default, which dongles use each, and what can
/// be done with it. Pages are edited on the phone's tabs (hold a tab); this
/// is for the layouts themselves.
class LayoutsScreen extends ConsumerWidget {
  const LayoutsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(layoutsProvider);
    final known = ref.watch(dongleProvider.select((d) => d.known));
    final activeId = ref.watch(activeLayoutProvider).value?.id;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'HOME SCREENS',
                leading: SquareIconButton(
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Icon(Icons.arrow_back),
                ),
                actions: [
                  SquareIconButton(
                    tooltip: 'New home screen',
                    onPressed: state.hasValue ? () => newLayout(context, ref) : null,
                    child: const Icon(Icons.add),
                  ),
                  HelpButton(
                    onPressed: () => showHelpSheet(
                      context,
                      title: 'HOME SCREENS',
                      tips: const [
                        (
                          Icons.layers_outlined,
                          'Each home screen has its own apps and colours. Tap one to use it.',
                        ),
                        (
                          Icons.usb,
                          'With more than one dongle, each can show its own home screen.',
                        ),
                        (
                          Icons.ios_share,
                          'To back one up or move it to another phone, use the Share app.',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Expanded(
                child: switch (state) {
                  AsyncValue(value: final s?) => ListView(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                    children: [
                      Text(
                        'Keep more than one home screen, each with its own apps and colours. '
                        'Tap one to use it.',
                        style: CbType.mono(12, scheme.onSurfaceVariant).copyWith(height: 1.4),
                      ),
                      const SizedBox(height: 14),
                      for (final l in s.layouts)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _LayoutCard(
                            stored: l,
                            onScreen: l.id == activeId,
                            manyDongles: known.length > 1,
                            usedBy: [
                              for (final id in s.donglesUsing(l.id))
                                known.where((d) => d.id == id).firstOrNull?.name ??
                                    'a forgotten dongle',
                            ],
                            onTap: () => _actions(context, ref, l),
                          ),
                        ),
                    ],
                  ),
                  AsyncError(:final error) => Center(
                    child: Text('Couldn\'t load your home screens: $error'),
                  ),
                  _ => const Center(child: CircularProgressIndicator()),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _actions(BuildContext context, WidgetRef ref, StoredLayout l) async {
    final layouts = ref.read(layoutsProvider.notifier);
    final dongle = ref.read(dongleProvider);
    final current = dongle.current;
    final s = ref.read(layoutsProvider).value!;
    final usedHere = s.layoutFor(dongle.targetId).id == l.id;
    // With one dongle (or none) there's only "the one in use"; the default
    // and per-dongle choices only matter with more.
    final manyDongles = dongle.known.length > 1;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        void close(Future<void> Function() then) {
          Navigator.pop(ctx);
          unawaited(then());
        }

        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      l.layout.name.toUpperCase(),
                      style: CbType.heading(ctx, 14, scheme.onSurface),
                    ),
                  ),
                ),
                if (!usedHere && !manyDongles)
                  ListTile(
                    leading: const Icon(Icons.check_circle_outline),
                    title: const Text('Use this one'),
                    onTap: () => close(() async {
                      await layouts.setDefault(l.id);
                      if (dongle.targetId case final id?) await layouts.assign(id, null);
                    }),
                  ),
                if (!usedHere && manyDongles && current != null)
                  ListTile(
                    leading: const Icon(Icons.usb_rounded),
                    title: Text('Use on ${current.name}'),
                    onTap: () => close(() => layouts.assign(current.id, l.isDefault ? null : l.id)),
                  ),
                ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: const Text('Theme'),
                  onTap: () => close(() => editTheme(context, l.id)),
                ),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Rename'),
                  onTap: () => close(() => _rename(context, ref, l)),
                ),
                ListTile(
                  leading: const Icon(Icons.copy),
                  title: const Text('Duplicate'),
                  onTap: () =>
                      close(() => layouts.create(l.layout.copyWith(name: '${l.layout.name} copy'))),
                ),
                if (!l.isDefault && manyDongles)
                  ListTile(
                    leading: const Icon(Icons.star_outline),
                    title: const Text('Make default'),
                    subtitle: const Text('for dongles that haven\'t picked one'),
                    onTap: () => close(() => layouts.setDefault(l.id)),
                  ),
                if (!l.isDefault)
                  ListTile(
                    leading: Icon(Icons.delete_outline, color: scheme.error),
                    title: Text('Delete', style: TextStyle(color: scheme.error)),
                    onTap: () => close(() => _confirmDelete(context, ref, l)),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref, StoredLayout l) async {
    final name = await askName(context, title: 'RENAME', initial: l.layout.name);
    if (name == null) return;
    await ref.read(layoutsProvider.notifier).edit(l.id, (x) => x.copyWith(name: name));
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref, StoredLayout l) async {
    final users = ref.read(layoutsProvider).value?.donglesUsing(l.id).length ?? 0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('DELETE ${l.layout.name.toUpperCase()}?'),
        content: Text(
          users == 0
              ? 'Its apps and buttons go with it. This can\'t be undone.'
              : 'Its apps and buttons go with it, and the ${users == 1 ? 'dongle' : '$users dongles'} '
                    'using it go back to the default. This can\'t be undone.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          DangerButton(label: 'DELETE', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(layoutsProvider.notifier).delete(l.id);
    if (context.mounted) showBlockNotice(context, 'Deleted ${l.layout.name}');
  }
}

/// Asks for a name; null if cancelled or left empty.
Future<String?> askName(BuildContext context, {required String title, String initial = ''}) async {
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(title: title, initial: initial),
  );
  final trimmed = name?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}

/// Owns its text field's controller, so it lives until the dialog has
/// finished animating away.
class _NameDialog extends StatefulWidget {
  final String title;
  final String initial;

  const _NameDialog({required this.title, required this.initial});

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _text,
      autofocus: true,
      onSubmitted: (v) => Navigator.pop(context, v),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(context, _text.text), child: const Text('SAVE')),
    ],
  );
}

/// Makes a new layout from a template, a blank page, a copy of one, or an
/// import; returns it.
Future<StoredLayout?> newLayout(BuildContext context, WidgetRef ref) async {
  final s = ref.read(layoutsProvider).value;
  if (s == null) return null;

  /// Asks for a name, then saves [layout] under it.
  Future<StoredLayout?> named(Future<Layout> Function() load, String suggested) async {
    final layout = await load();
    if (!context.mounted) return null;
    final name = await askName(context, title: 'NAME IT', initial: suggested);
    if (name == null) return null;
    return ref.read(layoutsProvider.notifier).create(layout.copyWith(name: name));
  }

  // Each choice is what to do once the sheet has closed.
  final choice = await showModalBottomSheet<Future<StoredLayout?> Function()>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      Widget label(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
        child: Text(text, style: CbType.heading(ctx, 11, scheme.primary)),
      );
      return FractionallySizedBox(
        heightFactor: 0.85,
        child: ListView(
          children: [
            label('START FROM A READY-MADE ONE'),
            for (final t in LayoutTemplate.values)
              ListTile(
                leading: const Icon(Icons.dashboard_outlined),
                title: Text(t.title),
                subtitle: Text(t.description),
                onTap: () => Navigator.pop(
                  ctx,
                  () => named(
                    () => ref.read(templateLoaderProvider)(t),
                    t == LayoutTemplate.standard ? '' : t.title,
                  ),
                ),
              ),
            ListTile(
              leading: const Icon(Icons.add_box_outlined),
              title: const Text('Blank'),
              subtitle: const Text('just Store and Settings to start'),
              onTap: () => Navigator.pop(
                ctx,
                () => named(
                  () async => Layout(
                    name: '',
                    home: HomeSpec.empty.addIcon(AppIds.store).addIcon(AppIds.settings),
                    pages: const [],
                    seenApps: {for (final a in builtInApps) a.id},
                  ),
                  '',
                ),
              ),
            ),
            label('COPY ONE OF YOURS'),
            for (final l in s.layouts)
              ListTile(
                leading: const Icon(Icons.copy),
                title: Text('Copy ${l.layout.name}'),
                onTap: () =>
                    Navigator.pop(ctx, () => named(() async => l.layout, '${l.layout.name} copy')),
              ),
          ],
        ),
      );
    },
  );
  return choice?.call();
}

/// Picks the layout dongle [d] uses: the default, or one of its own.
Future<void> pickLayoutFor(BuildContext context, WidgetRef ref, KnownDongle d) async {
  final s = ref.read(layoutsProvider).value;
  if (s == null) return;
  final current = s.assignments[d.id];
  final picked = await showModalBottomSheet<int>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: SectionLabel('Home screen for ${d.name}'),
          ),
          RadioGroup<int>(
            groupValue: current ?? -1,
            onChanged: (v) => Navigator.pop(ctx, v),
            child: Column(
              children: [
                RadioListTile<int>(
                  value: -1,
                  title: Text('The default (${s.defaultLayout.layout.name})'),
                ),
                for (final l in s.layouts.where((l) => !l.isDefault))
                  RadioListTile<int>(value: l.id, title: Text(l.layout.name)),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('A new one for this dongle'),
            onTap: () => Navigator.pop(ctx, -2),
          ),
        ],
      ),
    ),
  );
  if (picked == null || !context.mounted) return;
  final layouts = ref.read(layoutsProvider.notifier);
  if (picked == -2) {
    final made = await newLayout(context, ref);
    if (made != null) await layouts.assign(d.id, made.id);
    return;
  }
  await layouts.assign(d.id, picked == -1 ? null : picked);
}

class _LayoutCard extends StatelessWidget {
  final StoredLayout stored;
  final bool onScreen;
  final bool manyDongles;
  final List<String> usedBy;
  final VoidCallback onTap;

  const _LayoutCard({
    required this.stored,
    required this.onScreen,
    required this.manyDongles,
    required this.usedBy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final preset = CbTheme.presetOf(stored.layout.theme);
    final swatch = preset.schemeFor(Theme.of(context).brightness);
    // Which dongles use it only matters with more than one.
    final who = [
      if (manyDongles && stored.isDefault) 'default',
      if (manyDongles && usedBy.isNotEmpty) 'used by ${usedBy.join(', ')}',
    ].join(' · ');

    return Material(
      color: onScreen ? CbColors.raised(scheme) : CbColors.card(scheme),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: onScreen ? scheme.primary : CbColors.grid(scheme)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              // The layout's theme at a glance.
              Column(
                children: [
                  for (final c in [swatch.primary, swatch.secondary, swatch.tertiary])
                    Container(
                      width: 12,
                      height: 12,
                      margin: const EdgeInsets.only(bottom: 3),
                      decoration: BoxDecoration(
                        color: c,
                        borderRadius: BorderRadius.circular(2),
                        border: Border.all(color: scheme.outlineVariant),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            stored.layout.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CbType.mono(14, scheme.onSurface, weight: FontWeight.w700),
                          ),
                        ),
                        if (onScreen) ...[
                          const SizedBox(width: 8),
                          Text('IN USE', style: CbType.heading(context, 9, scheme.primary)),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${preset.name} colours${who.isEmpty ? '' : ' · $who'}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: CbType.mono(11, scheme.onSurfaceVariant).copyWith(height: 1.4),
                    ),
                  ],
                ),
              ),
              Icon(Icons.more_horiz, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
