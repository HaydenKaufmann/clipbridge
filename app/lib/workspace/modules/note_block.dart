import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/cb_theme.dart';
import 'block_feedback.dart';

/// Text that explains, and does nothing else: what a button does, the
/// command behind it, when to use it.
///
/// Settings: `title` (optional heading), `text` (the explanation) and
/// `code` (an optional command, shown in a box; tap it to copy).
class NoteBlock extends StatelessWidget {
  final String title;
  final String text;
  final String code;

  const NoteBlock({super.key, this.title = '', this.text = '', this.code = ''});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: CbColors.card(scheme),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title.isNotEmpty)
            Semantics(
              header: true,
              child: Text(title, style: CbType.heading(context, 12, scheme.primary)),
            ),
          if (title.isNotEmpty && (text.isNotEmpty || code.isNotEmpty)) const SizedBox(height: 6),
          if (text.isNotEmpty)
            Text(text, style: CbType.mono(12, scheme.onSurface).copyWith(height: 1.4)),
          if (code.isNotEmpty) ...[if (text.isNotEmpty) const SizedBox(height: 8), _Code(code)],
        ],
      ),
    );
  }
}

class _Code extends StatelessWidget {
  final String code;
  const _Code(this.code);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Command: $code. Tap to copy.',
      excludeSemantics: true,
      child: Material(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: code));
            if (context.mounted) showBlockNotice(context, 'Copied.');
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Expanded(child: Text(code, style: CbType.mono(12, scheme.onSurface))),
                  const SizedBox(width: 8),
                  Icon(Icons.copy, size: 16, color: scheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
