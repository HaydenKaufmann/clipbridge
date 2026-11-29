import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../state/library_controller.dart';
import '../workspace/modules/block_feedback.dart';
import 'bundle.dart';

/// Getting `.clipbridge` files out (the share sheet) and in (the file picker,
/// or iOS opening one in the app).

/// The type iOS knows `.clipbridge` files by (ios/Runner/Info.plist).
const clipbridgeFileType = 'com.haydenkaufmann.clipbridge.bundle';

/// Asks before a bundle carries items from Face ID-locked library
/// categories: leave them out, or (after Face ID) include them. Null if
/// cancelled.
Future<Bundle?> confirmSensitive(BuildContext context, WidgetRef ref, Bundle bundle) async {
  final locked = bundle.library.where((i) => i.sensitive).toList();
  if (locked.isEmpty) return bundle;
  final include = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('INCLUDE LOCKED ITEMS?'),
      content: Text(
        '${locked.length} library item${locked.length == 1 ? ' is' : 's are'} in a locked '
        'category. Anyone with the file can read ${locked.length == 1 ? 'it' : 'them'}.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Leave out')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('INCLUDE')),
      ],
    ),
  );
  if (include == null) return null;
  final keep = include && await ref.read(deviceAuthProvider).confirm('Include locked items');
  if (include && !keep) return null;
  return Bundle(
    title: bundle.title,
    backup: bundle.backup,
    layouts: bundle.layouts,
    pages: bundle.pages,
    extensions: bundle.extensions,
    storeApps: bundle.storeApps,
    library: [
      for (final i in bundle.library)
        if (keep || !i.sensitive) i,
    ],
  );
}

/// Opens the share sheet with [bundle] as a `.clipbridge` file: AirDrop,
/// Files, Notes, Mail, a GitHub app.
Future<void> shareBundle(BuildContext context, WidgetRef ref, Bundle bundle) async {
  final ready = await confirmSensitive(context, ref, bundle);
  if (ready == null || !context.mounted) return;
  final box = context.findRenderObject();
  final origin = box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
  final dir = await Directory.systemTemp.createTemp('share');
  final file = File('${dir.path}/${ready.fileName}');
  await file.writeAsString(ready.encode());
  try {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/json')],
        subject: ready.title,
        sharePositionOrigin: origin,
      ),
    );
  } on PlatformException catch (e) {
    if (context.mounted) showBlockNotice(context, 'Couldn\'t open the share sheet: ${e.message}');
  }
}

/// Picks a `.clipbridge` (or older `.json`) file and reads it. Null (after
/// saying why) if nothing usable was picked.
Future<Bundle?> pickBundle(BuildContext context) async {
  final XFile? file;
  try {
    file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'ClipBridge',
          extensions: ['clipbridge', 'json', 'txt'],
          uniformTypeIdentifiers: [clipbridgeFileType, 'public.json', 'public.text'],
        ),
      ],
    );
  } on PlatformException catch (e) {
    if (context.mounted) showBlockNotice(context, 'Couldn\'t open the file picker: ${e.message}');
    return null;
  }
  if (file == null || !context.mounted) return null;
  if (await file.length() > maxBundleBytes) {
    if (context.mounted) showBlockNotice(context, 'That file is too big to be a ClipBridge file.');
    return null;
  }
  final String text;
  try {
    text = utf8.decode(await file.readAsBytes());
  } on FormatException {
    if (context.mounted) showBlockNotice(context, 'That isn\'t a text file.');
    return null;
  }
  if (!context.mounted) return null;
  return decodeOrSay(context, text);
}

/// Reads ClipBridge text from the phone clipboard: the fallback for a file
/// pasted as text from Notes or a gist.
Future<Bundle?> pasteBundle(BuildContext context) async {
  final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
  if (!context.mounted) return null;
  if (text == null || text.trim().isEmpty) {
    showBlockNotice(context, 'The phone clipboard has no text.');
    return null;
  }
  return decodeOrSay(context, text);
}

/// [text] as a bundle, or null after saying what's wrong with it.
Bundle? decodeOrSay(BuildContext context, String text) {
  try {
    final b = Bundle.decode(text);
    if (b.isEmpty) {
      showBlockNotice(context, 'That file is empty.');
      return null;
    }
    return b;
  } on FormatException catch (e) {
    showBlockNotice(context, e.message);
    return null;
  }
}

/// A `.clipbridge` file iOS opened in the app (from Files, Mail, AirDrop).
/// The iOS side reads it and holds the text until it's taken
/// (ios/Runner/IncomingFile.swift).
class IncomingFileSource {
  static const _channel = MethodChannel('clipbridge/file');

  /// [onAvailable] runs when a file arrives while the app is running.
  void listen(void Function() onAvailable) => _channel.setMethodCallHandler((call) async {
    if (call.method == 'available') onAvailable();
  });

  void close() => _channel.setMethodCallHandler(null);

  /// The waiting file's text, or null. Taking it removes it.
  Future<String?> take() async {
    try {
      return await _channel.invokeMethod<String>('take');
    } on MissingPluginException {
      return null; // not on iOS
    }
  }
}

final incomingFileSourceProvider = Provider<IncomingFileSource>((ref) => IncomingFileSource());
