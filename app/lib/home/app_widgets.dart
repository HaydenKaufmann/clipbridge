import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/dongle_controller.dart';
import '../state/history_controller.dart';
import '../theme/cb_theme.dart';
import '../widgets/status_card.dart';
import '../workspace/model.dart';
import '../workspace/module_registry.dart';
import '../workspace/modules/block_feedback.dart';
import '../workspace/modules/clipboard_actions.dart';
import '../workspace/modules/clipboard_buttons.dart';
import '../workspace/modules/key_bar.dart';
import '../workspace/modules/mouse_buttons.dart';
import '../workspace/modules/trackpad.dart';
import 'app_screen.dart';
import 'apps.dart';
import 'home_model.dart';

/// The home screen widgets of the built-in apps, and [BlocksTile], which
/// draws a store extension's widget from blocks. Each fills its tile; the
/// home screen draws the tile's frame.

class TrackpadTile extends StatelessWidget {
  final TileSize size;

  const TrackpadTile({super.key, required this.size});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Expanded(child: Trackpad()),
      // Big enough for buttons under the pad.
      if (size.h >= 2 && size.w == 4) ...[const SizedBox(height: 8), const MouseButtons()],
    ],
  );
}

class KeyBarTile extends StatelessWidget {
  const KeyBarTile({super.key});

  @override
  Widget build(BuildContext context) =>
      const Center(child: KeyBar(padding: EdgeInsets.symmetric(horizontal: 4)));
}

class SendTile extends StatelessWidget {
  final TileSize size;

  const SendTile({super.key, required this.size});

  @override
  Widget build(BuildContext context) => const SizedBox.expand(child: SendClipboardButton());
}

class ClipboardActionsTile extends StatelessWidget {
  final TileSize size;

  const ClipboardActionsTile({super.key, required this.size});

  @override
  Widget build(BuildContext context) {
    if (size.h == 1) return const Center(child: ClipboardActionRow());
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: SendClipboardButton()),
        SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [FetchClipboardButton(), SizedBox(width: 10), ComposeButton()],
        ),
      ],
    );
  }
}

/// Opens the Keyboard app, which puts the keyboard up to type live.
class TypeTile extends ConsumerWidget {
  final TileSize size;

  const TypeTile({super.key, required this.size});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final canSend = ref.watch(dongleProvider.select((s) => s.canSend));
    return SizedBox.expand(
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.primary,
          side: BorderSide(color: canSend ? scheme.primary : scheme.outlineVariant),
          textStyle: CbType.heading(context, 14),
        ),
        onPressed: () => unawaited(openApp(context, AppIds.keyboard, from: globalRectOf(context))),
        icon: const Icon(Icons.keyboard_outlined),
        label: Text(size.w >= 3 ? 'TYPE ON COMPUTER' : 'TYPE'),
      ),
    );
  }
}

/// The latest clips; tap one to send it again.
class RecentClipsTile extends ConsumerWidget {
  final TileSize size;

  const RecentClipsTile({super.key, required this.size});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final entries = ref.watch(historyProvider).value ?? const [];
    final show = switch (size) {
      TileSize.large => 8,
      _ => 3,
    };
    if (entries.isEmpty) {
      return Center(
        child: Text(
          'Nothing sent yet',
          textAlign: TextAlign.center,
          style: CbType.mono(12, scheme.onSurfaceVariant),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('RECENT', style: CbType.heading(context, 11, scheme.primary)),
        const SizedBox(height: 4),
        for (final e in entries.take(show))
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: () async {
                final message = await ref.read(clipboardActionsProvider.notifier).send(e.text);
                if (message != null && context.mounted) showBlockNotice(context, message);
              },
              child: Semantics(
                button: true,
                label: 'Send again: ${e.text}',
                excludeSemantics: true,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    e.text.replaceAll(RegExp(r'\s+'), ' '),
                    maxLines: size.w == 4 ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: CbType.mono(12, scheme.onSurface),
                  ),
                ),
              ),
            ),
          ),
        // Keep rows the same height when there are fewer clips than slots.
        for (var i = entries.length; i < show; i++) const Spacer(),
      ],
    );
  }
}

/// Which dongle is connected, and how; tap for the Dongles app.
class ConnectionTile extends ConsumerWidget {
  final TileSize size;

  const ConnectionTile({super.key, required this.size});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final s = ref.watch(dongleProvider);
    final summary = statusSummary(s);
    final tone = toneColor(scheme, summary.tone);
    final name = s.known.isEmpty ? 'No dongle yet' : s.name;
    return Semantics(
      button: true,
      label: '$name: ${summary.title}. Opens your dongles.',
      excludeSemantics: true,
      child: InkWell(
        onTap: () => unawaited(openApp(context, AppIds.dongles)),
        child: Row(
          children: [
            StatusDot(color: tone, glow: summary.tone == StatusTone.ready),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CbType.heading(context, 12, scheme.onSurface),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    s.known.isEmpty
                        ? 'tap to pair'
                        : size.h > 1
                        ? summary.title.toLowerCase()
                        : '${summary.title.toLowerCase()} · ${summary.detail}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CbType.mono(11, tone),
                  ),
                  if (size.h > 1 && s.known.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      summary.detail,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: CbType.mono(11, scheme.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Color toneColor(ColorScheme scheme, StatusTone tone) => switch (tone) {
  StatusTone.ready => scheme.primary,
  StatusTone.waiting => scheme.outline,
  StatusTone.attention => scheme.tertiary,
};

class StatusDot extends StatelessWidget {
  final Color color;
  final bool glow;
  final double size;

  const StatusDot({super.key, required this.color, this.glow = false, this.size = 10});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(2),
      boxShadow: glow ? CbColors.glow(Theme.of(context).colorScheme) : null,
    ),
  );
}

/// An extension's widget: its [blocks], in rows. Each block's `span` is in
/// the tile's own columns; a lone block fills the tile.
class BlocksTile extends ConsumerWidget {
  final List<BlockSpec> blocks;
  final PageSpec page;
  final TileSize size;

  const BlocksTile({super.key, required this.blocks, required this.page, required this.size});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final modules = ref.watch(moduleRegistryProvider);
    Widget one(BlockSpec b) {
      final m = modules[b.module];
      if (m == null) {
        return Center(
          child: Text(
            'needs a newer app',
            style: CbType.mono(11, Theme.of(context).colorScheme.error),
          ),
        );
      }
      return m.build(context, BlockContext(block: b, page: page, placement: Placement.grid));
    }

    if (blocks.length == 1) return one(blocks.single);

    final rows = <List<BlockSpec>>[];
    var used = size.w;
    for (final b in blocks) {
      final span = b.span.clamp(1, size.w);
      if (used + span > size.w) {
        rows.add([]);
        used = 0;
      }
      rows.last.add(b);
      used += span;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (j, b) in row.indexed) ...[
                  if (j > 0) const SizedBox(width: 8),
                  Expanded(flex: b.span.clamp(1, size.w), child: one(b)),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}
