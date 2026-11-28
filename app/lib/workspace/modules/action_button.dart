import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../home/app_screen.dart';
import '../../home/apps.dart';
import '../../library/library_item.dart';
import '../../state/dongle_controller.dart';
import '../../state/library_controller.dart';
import '../../scripts/script_runner.dart';
import '../../store/extension_store.dart';
import '../../theme/cb_theme.dart';
import '../../widgets/cb_widgets.dart';
import '../../widgets/fit_text.dart';
import '../button_action.dart';
import '../icons.dart';
import '../model.dart';
import '../module_registry.dart';
import '../role_colors.dart';
import 'block_feedback.dart';
import 'clipboard_actions.dart';
import 'clipboard_buttons.dart';
import 'library_list.dart';

/// The settings an action button keeps, with their defaults.
///
/// - `action`: the [ButtonAction] as JSON (see `button_action.dart`)
/// - `label`: text on the button; empty means one made from the action
/// - `icon`: a name from [BlockIcons]; empty means one from the action
/// - `color`: a [ThemeRole] name (default primary)
/// - `filled`: a solid button rather than an outlined one (default false)
/// - `info`: what the button does and when to use it, shown when it's held
class ActionButtonSettings {
  final ButtonAction? action;
  final String label;
  final String info;
  final String icon;
  final ThemeRole color;
  final bool filled;

  const ActionButtonSettings({
    this.action,
    this.label = '',
    this.info = '',
    this.icon = '',
    this.color = ThemeRole.primary,
    this.filled = false,
  });

  factory ActionButtonSettings.of(BlockSettings s) => ActionButtonSettings(
    action: switch (s.map('action')) {
      final a? => ButtonAction.fromJson(a),
      null => null,
    },
    label: s.string('label', ''),
    info: s.string('info', ''),
    icon: s.string('icon', ''),
    color: ThemeRole.values.asNameMap()[s.string('color', '')] ?? ThemeRole.primary,
    filled: s.flag('filled', false),
  );

  /// Written over [base], so settings this version doesn't know are kept.
  BlockSettings writeTo(BlockSettings base) => BlockSettings(
    {
      ...base.raw,
      'action': action?.toJson(),
      'label': label.isEmpty ? null : label,
      'info': info.isEmpty ? null : info,
      'icon': icon.isEmpty ? null : icon,
      'color': color == ThemeRole.primary ? null : color.name,
      'filled': filled ? true : null,
    }..removeWhere((_, v) => v == null),
  );
}

/// The longest label a grid button [span] columns wide and [rows] rows tall
/// shows in full on a small phone, with its text at the smallest it shrinks
/// to. A one-column, one-row button shows only its icon; its label is read
/// out by screen readers.
int maxButtonLabel(int span, int rows) => switch ((span, rows)) {
  (1, 1) => 24,
  (1, _) => 12,
  (2, 1) => 15,
  (2, _) => 30,
  (3, 1) => 28,
  _ => 40,
};

/// What a button shows and does right now, worked out from its action and
/// the library, layout and lock state.
class _Resolved {
  final String label;
  final IconData icon;

  /// Why it can't do its job (deleted item or page, unknown action); shown
  /// on tap and to screen readers. Null when it works.
  final String? problem;

  /// Needs Face ID first (a sensitive category that's locked).
  final Category? locked;
  final Future<void> Function(BuildContext, WidgetRef)? run;

  const _Resolved({required this.label, required this.icon, this.problem, this.locked, this.run});
}

/// A button that does one thing: runs a library item or its own steps,
/// sends or gets the clipboard, opens the compose sheet, or opens a page.
///
/// A button for a sensitive library item asks for Face ID before running it
/// and never shows the item's name or text unless the user gave it a label.
class ActionButtonBlock extends ConsumerWidget {
  final BlockContext block;

  const ActionButtonBlock({super.key, required this.block});

  _Resolved _resolve(WidgetRef ref, ActionButtonSettings s) {
    String label(String fallback) => s.label.isNotEmpty ? s.label : fallback;
    IconData icon(String fallback) => BlockIcons.of(s.icon.isNotEmpty ? s.icon : fallback);

    switch (s.action) {
      case null:
        return _Resolved(
          label: label('Set me up'),
          icon: icon('bolt'),
          problem: 'This button has no action yet.',
        );
      case RunLibraryItem(:final itemId):
        final library = ref.watch(libraryProvider).value;
        final item = library?.items.where((i) => i.id == itemId).firstOrNull;
        if (library == null) return _Resolved(label: label('…'), icon: icon('library'));
        if (item == null) {
          return _Resolved(
            label: label('Missing item'),
            icon: icon('library'),
            problem: 'Its library item was deleted.',
          );
        }
        final category = library.category(item.categoryId);
        final open = ref.watch(
          unlockedCategoriesProvider.select((u) => !category.sensitive || u.contains(category.id)),
        );
        // A sensitive item's name stays hidden; the user's own label is theirs to show.
        final shown = label(category.sensitive ? category.name : item.name);
        return _Resolved(
          label: shown,
          icon: icon(switch (item.kind) {
            LibraryKind.text => category.sensitive ? 'lock' : 'text',
            LibraryKind.shortcut => 'command',
            LibraryKind.macro => 'macro',
          }),
          locked: open ? null : category,
          run: (context, ref) => runLibraryItem(context, ref, item, displayName: shown),
        );
      case RunSteps(:final steps):
        if (steps.isEmpty) {
          return _Resolved(
            label: label('No steps'),
            icon: icon('macro'),
            problem: 'This button has no steps yet.',
          );
        }
        return _Resolved(
          label: label(steps.map((st) => st.label).join(' → ')),
          icon: icon('macro'),
          run: (context, ref) => runLibraryItem(
            context,
            ref,
            LibraryItem(
              categoryId: Category.unsortedId,
              name: label('Steps'),
              kind: LibraryKind.macro,
              steps: steps,
            ),
          ),
        );
      case SendClipboard():
        return _Resolved(
          label: label('Send clipboard'),
          icon: icon('send'),
          run: (context, ref) =>
              _report(context, ref.read(clipboardActionsProvider.notifier).sendClipboard()),
        );
      case FetchClipboard():
        return _Resolved(
          label: label('Get clipboard'),
          icon: icon('download'),
          run: (context, ref) =>
              _report(context, ref.read(clipboardActionsProvider.notifier).fetchFromComputer()),
        );
      case Compose():
        return _Resolved(label: label('Type to send'), icon: icon('edit'), run: composeAndSend);
      case OpenPage(:final pageId):
        final app = ref.watch(appCatalogProvider)[pageId];
        if (app == null) {
          return _Resolved(
            label: label('Missing app'),
            icon: icon('link'),
            problem: 'Its app was deleted or uninstalled.',
          );
        }
        return _Resolved(
          label: label(app.name),
          icon: icon(BlockIcons.all.containsKey(app.icon) ? app.icon : 'link'),
          run: (context, ref) => openApp(context, pageId),
        );
      case RunScript(:final call, :final args):
        final installed = ref.watch(installedExtensionsProvider).value;
        final ext = installed?.where((e) => e.id == block.page.id).firstOrNull;
        if (installed == null) return _Resolved(label: label('…'), icon: icon('code'));
        if (ext?.script == null) {
          return _Resolved(
            label: label('Script'),
            icon: icon('code'),
            problem: 'This button runs an extension\'s script, so it only works on that extension\'s page.',
          );
        }
        return _Resolved(
          label: label(call),
          icon: icon('bolt'),
          run: (context, ref) =>
              runExtensionScript(context, extension: ext!, call: call, args: args, key: _scriptKey),
        );
      case UnknownAction():
        return _Resolved(
          label: label('Unsupported'),
          icon: icon('page'),
          problem: 'This button needs a newer version of ClipBridge.',
        );
    }
  }

  /// Which button started a running script.
  String get _scriptKey => '${block.page.id}/${block.block.id}';

  static Future<void> _report(BuildContext context, Future<String?> action) async {
    final message = await action;
    if (message != null && context.mounted) showBlockNotice(context, message);
  }

  Future<void> _tap(BuildContext context, WidgetRef ref, _Resolved r) async {
    if (r.problem case final p?) return showBlockNotice(context, p);
    if (r.locked case final c?) {
      if (!await ref.read(unlockedCategoriesProvider.notifier).unlock(c)) {
        if (context.mounted) showBlockNotice(context, 'Couldn\'t unlock ${c.name}.');
        return;
      }
    }
    unawaited(HapticFeedback.selectionClick());
    if (context.mounted) await r.run?.call(context, ref);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ActionButtonSettings.of(block.settings);
    final r = _resolve(ref, s);
    final usesClipboard =
        s.action is SendClipboard || s.action is FetchClipboard || s.action is Compose;
    final running =
        s.action is RunScript &&
        ref.watch(activeScriptProvider.select((a) => a?.key == _scriptKey));
    // A running script's button stays tappable: a tap stops it.
    final busy = usesClipboard && ref.watch(clipboardActionsProvider);
    final spinning = busy || running;
    final scheme = Theme.of(context).colorScheme;
    final colors = roleColors(scheme, s.color);
    final dim = r.problem != null;
    // Without a dongle to send to, a filled button stops looking like the
    // thing to tap next. It still works: a tap explains what's missing.
    final needsDongle = switch (s.action) {
      Compose() || OpenPage() || UnknownAction() || null => false,
      _ => true,
    };
    final offline = needsDongle && !ref.watch(dongleProvider.select((d) => d.canSend));
    final filled = s.filled && !offline;
    final tooltip = [
      r.label,
      if (r.locked != null) 'locked',
      if (running) 'running, tap to stop',
      ?r.problem,
    ].join(' · ');
    void onTap() => unawaited(_tap(context, ref, r));

    if (block.placement == Placement.header) {
      return SquareIconButton(
        tooltip: tooltip,
        onPressed: busy ? null : onTap,
        child: Icon(r.icon, color: dim ? scheme.outlineVariant : colors.main),
      );
    }

    final fg = dim ? scheme.onSurfaceVariant : (filled ? colors.onMain : colors.main);
    final bg = filled && !dim ? colors.main : CbColors.card(scheme);
    final tall = block.block.rows > 1;

    final hasInfo = s.info.isNotEmpty;
    void explain() => unawaited(_explain(context, r.label, s.info));

    final button = Semantics(
      button: true,
      enabled: !busy,
      label: tooltip,
      hint: hasInfo ? 'Hold for an explanation' : null,
      onLongPress: hasInfo ? explain : null,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          boxShadow: filled && !dim && !spinning ? CbColors.glow(scheme) : null,
        ),
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(color: filled && !dim ? colors.main : scheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: busy ? null : onTap,
            onLongPress: hasInfo ? explain : null,
            child: LayoutBuilder(
              builder: (context, box) {
                final iconOnly = box.maxWidth < 90 && !tall;
                final icon = spinning
                    ? SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                      )
                    : Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Icon(r.icon, color: fg, size: tall ? 28 : 20),
                          if (r.locked != null || dim)
                            Positioned(
                              right: -6,
                              bottom: -4,
                              child: Icon(
                                dim ? Icons.error_outline : Icons.lock,
                                size: 12,
                                color: dim ? scheme.error : fg,
                              ),
                            ),
                        ],
                      );
                final text = FitText(
                  r.label,
                  maxLines: tall ? 2 : 1,
                  textAlign: tall ? TextAlign.center : TextAlign.start,
                  style: CbType.heading(context, 12, fg),
                );
                final content = Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: iconOnly
                      ? Center(child: icon)
                      : tall
                      ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [icon, const SizedBox(height: 8), text],
                        )
                      : Row(
                          children: [
                            icon,
                            const SizedBox(width: 10),
                            Flexible(child: text),
                          ],
                        ),
                );
                if (!hasInfo) return content;
                // A mark that there's an explanation to hold for.
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    content,
                    Positioned(
                      top: 4,
                      right: 4,
                      child: Icon(Icons.info_outline, size: 11, color: fg.withValues(alpha: 0.7)),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    // Holding shows the explanation instead of the tooltip.
    return hasInfo ? button : Tooltip(message: tooltip, child: button);
  }

  static Future<void> _explain(BuildContext context, String label, String info) {
    unawaited(HapticFeedback.mediumImpact());
    return showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(label, style: CbType.heading(ctx, 14, scheme.primary)),
                const SizedBox(height: 10),
                Text(info, style: CbType.mono(13, scheme.onSurface).copyWith(height: 1.45)),
              ],
            ),
          ),
        );
      },
    );
  }
}
