import '../library/macro_step.dart';

/// What an action button does when tapped. Stored as JSON in the button
/// block's `action` setting.
sealed class ButtonAction {
  const ButtonAction();

  /// Parses a stored action. Anything unrecognised becomes an
  /// [UnknownAction] that keeps the JSON, so it survives a save.
  factory ButtonAction.fromJson(Map<String, Object?> j) {
    try {
      return switch (j['type']) {
        'library' => switch (j['item']) {
          final int id => RunLibraryItem(id),
          _ => UnknownAction(j),
        },
        'steps' => switch (j['steps']) {
          final List<Object?> steps => RunSteps([
            for (final s in steps) MacroStep.fromJson((s! as Map).cast()),
          ]),
          _ => UnknownAction(j),
        },
        'send_clipboard' => const SendClipboard(),
        'fetch_clipboard' => const FetchClipboard(),
        'compose' => const Compose(),
        'script' => switch ((j['call'], j['args'])) {
          (final String call, null) => RunScript(call),
          (final String call, final List<Object?> args) => RunScript(call, args: args),
          _ => UnknownAction(j),
        },
        'open_page' => switch (j['page']) {
          final String page => OpenPage(page),
          _ => UnknownAction(j),
        },
        _ => UnknownAction(j),
      };
    } on Object {
      // A malformed step (e.g. from a newer app's step type).
      return UnknownAction(j);
    }
  }

  Map<String, Object?> toJson();
}

/// Runs a saved library item: sends text, presses a shortcut or plays a macro.
class RunLibraryItem extends ButtonAction {
  final int itemId;

  const RunLibraryItem(this.itemId);

  @override
  Map<String, Object?> toJson() => {'type': 'library', 'item': itemId};
}

/// Plays steps kept on the button itself, not in the library.
class RunSteps extends ButtonAction {
  final List<MacroStep> steps;

  const RunSteps(this.steps);

  @override
  Map<String, Object?> toJson() => {
    'type': 'steps',
    'steps': [for (final s in steps) s.toJson()],
  };
}

/// Sends whatever the phone last copied.
class SendClipboard extends ButtonAction {
  const SendClipboard();

  @override
  Map<String, Object?> toJson() => {'type': 'send_clipboard'};
}

/// Copies the computer's clipboard onto the phone.
class FetchClipboard extends ButtonAction {
  const FetchClipboard();

  @override
  Map<String, Object?> toJson() => {'type': 'fetch_clipboard'};
}

/// Opens the "type something to send" sheet.
class Compose extends ButtonAction {
  const Compose();

  @override
  Map<String, Object?> toJson() => {'type': 'compose'};
}

/// Switches to another page of the layout.
class OpenPage extends ButtonAction {
  final String pageId;

  const OpenPage(this.pageId);

  @override
  Map<String, Object?> toJson() => {'type': 'open_page', 'page': pageId};
}

/// Calls a function in the script of the extension whose page or widget the
/// button is on (see `lib/scripts/`). [args] are JSON values.
class RunScript extends ButtonAction {
  final String call;
  final List<Object?> args;

  const RunScript(this.call, {this.args = const []});

  @override
  Map<String, Object?> toJson() => {
    'type': 'script',
    'call': call,
    if (args.isNotEmpty) 'args': args,
  };
}

/// An action this version doesn't know; the button shows as unsupported.
class UnknownAction extends ButtonAction {
  final Map<String, Object?> raw;

  const UnknownAction(this.raw);

  @override
  Map<String, Object?> toJson() => raw;
}
