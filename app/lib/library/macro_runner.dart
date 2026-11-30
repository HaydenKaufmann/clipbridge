import 'dart:typed_data';

import '../remote/input_ops.dart';
import 'library_item.dart';
import 'macro_step.dart';

/// A compiled macro: input batches to send, with pauses between them.
sealed class MacroSegment {}

class SendSegment extends MacroSegment {
  final Uint8List ops;
  SendSegment(this.ops);
}

class PauseSegment extends MacroSegment {
  final Duration duration;
  PauseSegment(this.duration);
}

/// Runs library items. Text items go through the normal send path, so they
/// paste in clipboard mode and are typed otherwise; shortcuts and macros are
/// always keystrokes. Media key steps need a dongle on protocol 5 or later
/// ([usesMediaKeys] says whether a macro has any); older ones reject the batch.
class MacroRunner {
  final Future<void> Function(String text) sendText;
  final Future<void> Function(Uint8List ops) sendInput;
  final Future<void> Function(Duration) pause;

  MacroRunner({
    required this.sendText,
    required this.sendInput,
    Future<void> Function(Duration)? pause,
  }) : pause = pause ?? Future<void>.delayed;

  Future<void> run(LibraryItem item) async {
    if (item.kind == LibraryKind.text) return sendText(item.text!);
    for (final segment in compile(item.steps)) {
      switch (segment) {
        case SendSegment(:final ops):
          await sendInput(ops);
        case PauseSegment(:final duration):
          await pause(duration);
      }
    }
  }

  /// Whether [steps] press any media keys, so callers can check the dongle first.
  static bool usesMediaKeys(List<MacroStep> steps) => steps.any((s) => s is MediaKeyStep);

  /// Groups consecutive keys and text into one batch; each wait splits them.
  static List<MacroSegment> compile(List<MacroStep> steps) {
    final out = <MacroSegment>[];
    final batch = InputBatch();
    void flush() {
      if (!batch.isEmpty) out.add(SendSegment(batch.take()));
    }

    for (final step in steps) {
      switch (step) {
        case KeyStep():
          step.addTo(batch);
        case MediaKeyStep():
          step.addTo(batch);
        case TextStep(:final text):
          batch.text(text);
        case WaitStep(:final duration):
          flush();
          final d = duration > WaitStep.max ? WaitStep.max : duration;
          if (d > Duration.zero) out.add(PauseSegment(d));
      }
    }
    flush();
    return out;
  }
}
