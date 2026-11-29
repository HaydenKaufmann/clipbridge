import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../remote/input_ops.dart' show MouseButton;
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
import '../workspace/modules/remote_session.dart';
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
      // Big enough for buttons under the pad: the mouse buttons, with the
      // keyboard between them, so the whole remote is one widget.
      if (size.h >= 2 && size.w == 4) ...[
        const SizedBox(height: 8),
        const IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: MouseButtonPad(button: MouseButton.left, label: 'LEFT'),
              ),
              SizedBox(width: 10),
              _KeyboardToggle(),
              SizedBox(width: 10),
              Expanded(
                child: MouseButtonPad(button: MouseButton.right, label: 'RIGHT'),
              ),
            ],
          ),
        ),
      ],
    ],
  );
}

/// The keyboard button between the trackpad's mouse buttons: types live on
/// the computer from the home screen. Without a dongle, opens Dongles. It
/// reacts to raw pointer events, like the mouse buttons beside it: the
/// trackpad widget claims every touch so swipes on it don't turn the page,
/// which a tap recognizer would lose to.
class _KeyboardToggle extends ConsumerStatefulWidget {
  const _KeyboardToggle();

  @override
  ConsumerState<_KeyboardToggle> createState() => _KeyboardToggleState();
}

class _KeyboardToggleState extends ConsumerState<_KeyboardToggle> {
  bool _down = false;

  void _activate() {
    final canSend = ref.read(dongleProvider).canSend;
    if (canSend) {
      ref.read(liveKeyboardProvider.notifier).toggle();
    } else {
      unawaited(openApp(context, AppIds.dongles));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final canSend = ref.watch(dongleProvider.select((s) => s.canSend));
    final open = ref.watch(liveKeyboardProvider);
    final on = canSend && open;
    return Semantics(
      button: true,
      toggled: canSend ? open : null,
      label: canSend ? 'Keyboard: type live on your computer' : 'Keyboard: connect a dongle first',
      excludeSemantics: true,
      onTap: _activate,
      child: Listener(
        onPointerDown: (_) => setState(() => _down = true),
        onPointerUp: (_) {
          if (!_down) return;
          setState(() => _down = false);
          _activate();
        },
        onPointerCancel: (_) => setState(() => _down = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          width: 64,
          decoration: BoxDecoration(
            color: on || _down ? scheme.primary : CbColors.card(scheme),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: on || _down ? scheme.primary : scheme.outlineVariant),
          ),
          child: Icon(
            on ? Icons.keyboard_hide_outlined : Icons.keyboard_outlined,
            color: on || _down
                ? scheme.onPrimary
                : (canSend ? scheme.primary : scheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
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
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // While a tile grows or shrinks into this size it's briefly smaller
      // than the full row needs: nothing while it's tiny, then just Send.
      if (box.maxWidth < 120 || box.maxHeight < 32) return const SizedBox.expand();
      if (box.maxWidth < 200 || box.maxHeight < 40) {
        return const SizedBox.expand(child: SendClipboardButton());
      }
      if (size.h == 1 || box.maxHeight < 110) return const Center(child: ClipboardActionRow());
      // As at the bottom of Clipboard: SEND CLIPBOARD, then GET and WRITE.
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: SendClipboardButton()),
          SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: FetchClipboardButton(labeled: true)),
              SizedBox(width: 10),
              Expanded(child: ComposeButton(labeled: true)),
            ],
          ),
        ],
      );
    },
  );
}

/// Puts the phone keyboard up to type live on the computer, without leaving
/// the home screen (which holds the keyboard field and the key bar above
/// the keyboard). Without a dongle, opens Dongles.
class KeyboardTile extends ConsumerWidget {
  final TileSize size;

  const KeyboardTile({super.key, required this.size});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final canSend = ref.watch(dongleProvider.select((s) => s.canSend));
    final open = ref.watch(liveKeyboardProvider);
    final wide = size.w >= 3;
    final label = switch ((canSend, open)) {
      (false, _) => wide ? 'CONNECT TO TYPE' : 'CONNECT',
      (true, true) => wide ? 'TYPING · TAP TO STOP' : 'TYPING',
      (true, false) => wide ? 'TYPE ON COMPUTER' : 'TYPE',
    };
    final style = ButtonStyle(
      textStyle: WidgetStatePropertyAll(CbType.button(14)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(6))),
    );
    void tap() {
      if (!canSend) {
        unawaited(openApp(context, AppIds.dongles));
      } else {
        ref.read(liveKeyboardProvider.notifier).toggle();
      }
    }

    return SizedBox.expand(
      child: Semantics(
        button: true,
        toggled: canSend ? open : null,
        label: canSend
            ? 'Keyboard: type live on your computer'
            : 'Keyboard: connect a dongle first',
        excludeSemantics: true,
        child: open
            ? FilledButton.icon(
                style: style,
                onPressed: tap,
                icon: const Icon(Icons.keyboard_hide_outlined),
                label: Text(label),
              )
            : OutlinedButton.icon(
                style: style.copyWith(
                  foregroundColor: WidgetStatePropertyAll(
                    canSend ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                  side: WidgetStatePropertyAll(
                    BorderSide(color: canSend ? scheme.primary : scheme.outlineVariant),
                  ),
                ),
                onPressed: tap,
                icon: const Icon(Icons.keyboard_outlined),
                label: Text(label),
              ),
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
      // What it's for, and the way to fill it.
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'What you send shows up here, to send again.',
                textAlign: TextAlign.center,
                style: CbType.mono(12, scheme.onSurfaceVariant).copyWith(height: 1.4),
              ),
              if (size.h > 1) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    final message = await ref
                        .read(clipboardActionsProvider.notifier)
                        .sendClipboard();
                    if (message != null && context.mounted) showBlockNotice(context, message);
                  },
                  icon: const Icon(Icons.content_paste_go, size: 18),
                  label: const Text('send clipboard'),
                ),
              ],
            ],
          ),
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

Color toneColor(ColorScheme scheme, StatusTone tone) => switch (tone) {
  StatusTone.ready => scheme.primary,
  StatusTone.waiting => scheme.onSurfaceVariant,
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
