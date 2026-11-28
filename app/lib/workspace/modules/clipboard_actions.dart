import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pasteboard/pasteboard.dart';

import '../../ble/clipbridge_device.dart';
import '../../media/image_prep.dart';
import '../../state/dongle_controller.dart';
import '../../state/history_controller.dart';

/// Sending to and getting from the computer's clipboard, shared by every
/// clipboard block. The state is whether a transfer is under way; while it
/// is, all the blocks' buttons are disabled and new requests are ignored.
///
/// Each action returns the message to show the user, or null for none.
final clipboardActionsProvider = NotifierProvider<ClipboardActions, bool>(ClipboardActions.new);

class ClipboardActions extends Notifier<bool> {
  @override
  bool build() => false;

  bool get busy => state;

  static String errorText(Object e) => switch (e) {
    ArgumentError(:final message) => '$message',
    StateError() => 'Not connected to a paired dongle. Saved to history.',
    ClipBridgeWriteException(:final message) => message,
    _ => '$e',
  };

  /// Sends [text] (pasted in clipboard mode, typed otherwise) and keeps it in history.
  Future<String?> send(String text) async {
    if (text.trim().isEmpty || state) return null;
    state = true;
    try {
      await ref.read(historyProvider.notifier).send(text);
      final toClipboard = ref.read(dongleProvider).status?.clipboardMode ?? false;
      return toClipboard ? 'Copied to your computer\'s clipboard' : 'Typed on your computer';
    } catch (e) {
      return errorText(e);
    } finally {
      state = false;
    }
  }

  /// Sends whatever the phone last copied: text, or failing that an image.
  Future<String?> sendClipboard() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (text.isNotEmpty) return send(text);
    final image = await Pasteboard.image;
    if (image == null || image.isEmpty) {
      return 'Your phone\'s clipboard is empty. Copy some text or an image first.';
    }
    return sendImage(image);
  }

  /// Images aren't kept in history; they go straight to the computer.
  Future<String?> sendImage(Uint8List encoded) async {
    if (state) return null;
    state = true;
    try {
      final prepared = await prepareImage(encoded);
      await ref.read(dongleProvider.notifier).sendPayload(prepared.mime, prepared.bytes);
      return 'Image (${prepared.width}×${prepared.height}) copied to your computer\'s clipboard';
    } catch (e) {
      return errorText(e);
    } finally {
      state = false;
    }
  }

  /// Copies the computer's clipboard onto this phone (needs the desktop agent).
  Future<String?> fetchFromComputer() async {
    if (state) return null;
    final dongle = ref.read(dongleProvider.notifier);
    if (!ref.read(dongleProvider).canSend) return 'Not connected to a paired dongle.';
    if (!dongle.canFetch) {
      return 'Update the dongle\'s firmware to get your computer\'s clipboard.';
    }
    state = true;
    try {
      final clip = await dongle.fetchFromComputer();
      final text = clip.text;
      if (text == null || text.isEmpty) {
        return 'Your computer\'s clipboard has nothing this phone can take.';
      }
      await Clipboard.setData(ClipboardData(text: text));
      await ref.read(historyProvider.notifier).addFromComputer(text);
      return 'Copied your computer\'s clipboard to this phone';
    } on ClipBridgeWriteException catch (e) {
      return e.code == ClipBridgeWriteException.needsAgent
          ? 'Start the ClipBridge agent on your computer to get its clipboard.'
          : e.message;
    } catch (e) {
      return errorText(e);
    } finally {
      state = false;
    }
  }
}
