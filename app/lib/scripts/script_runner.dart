import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ble/clipbridge_device.dart';
import '../state/dongle_controller.dart';
import '../store/extension_manifest.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import 'script_engine.dart';
import 'script_host.dart';

/// The script that's running, if any. One at a time, so two scripts never
/// type over each other. [key] says which button started it, so that button
/// shows it running and stops it when tapped again.
class ActiveScript {
  final String key;
  final String extensionName;
  final ScriptRun run;

  const ActiveScript({required this.key, required this.extensionName, required this.run});
}

class ActiveScriptController extends Notifier<ActiveScript?> {
  @override
  ActiveScript? build() => null;

  void start(ActiveScript s) => state = s;

  void finished(ScriptRun run) {
    if (state?.run == run) state = null;
  }
}

final activeScriptProvider = NotifierProvider<ActiveScriptController, ActiveScript?>(
  ActiveScriptController.new,
);

/// Extensions' `cb.storage`, in shared preferences, one entry per extension.
class PrefsScriptStorage implements ScriptStorage {
  static String keyFor(String extensionId) => 'ext_storage_v1_$extensionId';

  const PrefsScriptStorage();

  @override
  Future<Map<String, Object?>> load(String extensionId) async {
    final raw = (await SharedPreferences.getInstance()).getString(keyFor(extensionId));
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map).cast();
    } on Object {
      return {};
    }
  }

  @override
  Future<void> save(String extensionId, Map<String, Object?> values) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyFor(extensionId), jsonEncode(values));
  }
}

final scriptStorageProvider = Provider<ScriptStorage>((_) => const PrefsScriptStorage());

/// `cb.agent`, through the connected dongle.
class DongleAgentProbe implements AgentProbe {
  final ProviderContainer container;
  const DongleAgentProbe(this.container);

  @override
  Map<String, Object?> status() {
    final running = container.read(dongleProvider.notifier).agentRunning;
    return {'connected': running != null, 'agent': running ?? false};
  }

  @override
  Future<Map<String, Object?>> ping() async {
    final dongle = container.read(dongleProvider.notifier);
    if (dongle.agentRunning == null) throw const ScriptDenied('Not connected to a paired dongle.');
    try {
      final p = await dongle.pingAgent();
      return {
        'ms': p.roundTrip.inMilliseconds,
        'version': p.version,
        'os': p.os,
        'identity': p.identity,
      };
    } on ClipBridgeWriteException catch (e) {
      throw ScriptDenied(switch (e.code) {
        ClipBridgeWriteException.needsAgent => 'The agent isn\'t running on the computer.',
        ClipBridgeWriteException.usbNotConnected => 'The dongle isn\'t plugged into a computer.',
        ClipBridgeWriteException.transferFailed =>
          'The agent didn\'t answer. It may be an older version, or the dongle may need a '
              'firmware update.',
        _ => e.message,
      });
    } on StateError catch (e) {
      throw ScriptDenied(
        e.message == 'firmware too old'
            ? 'The dongle needs a firmware update to check the agent.'
            : 'Not connected to a paired dongle.',
      );
    }
  }
}

/// Runs [call] in [extension]'s script, or stops it if the button [key]
/// started is still running. Says how it went in a notice: a string the
/// function returns, or what went wrong.
Future<void> runExtensionScript(
  BuildContext context, {
  required ExtensionManifest extension,
  required String call,
  List<Object?> args = const [],
  required String key,
}) async {
  // Held for the whole run: the button may scroll away or its page close.
  final container = ProviderScope.containerOf(context);
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  void notice(String message) {
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  final active = container.read(activeScriptProvider);
  if (active != null) {
    if (active.key == key) return active.run.stop();
    return notice('${active.extensionName} is running a script. Tap its button to stop it.');
  }
  final source = extension.script;
  if (source == null) return notice('${extension.name} has no script.');

  final prompts = SheetScriptPrompts(navigator, messenger);
  final host = ExtensionScriptHost(
    extension: extension,
    sendInput: (ops) async {
      if (!container.read(dongleProvider).canSend) throw StateError('not connected');
      await container.read(dongleProvider.notifier).sendInput(ops);
    },
    prompts: prompts,
    storage: container.read(scriptStorageProvider),
    agent: DongleAgentProbe(container),
  );
  final run = ScriptRun.start(source: source, function: call, args: args, host: host);
  final scripts = container.read(activeScriptProvider.notifier)
    ..start(ActiveScript(key: key, extensionName: extension.name, run: run));
  try {
    final out = await run.result;
    if (out is String && out.trim().isNotEmpty) notice(_clip(out));
  } on ScriptFailure catch (f) {
    notice(
      f.message == 'Stopped.'
          ? 'Stopped ${extension.name}.'
          : '${extension.name}: ${_clip(f.message)}',
    );
  } finally {
    prompts.dismiss();
    scripts.finished(run);
  }
}

String _clip(String s) => s.length > 300 ? '${s.substring(0, 299)}…' : s;

/// Script prompts as bottom sheets headed with the extension's name.
class SheetScriptPrompts implements ScriptPrompts {
  final NavigatorState navigator;
  final ScaffoldMessengerState messenger;

  SheetScriptPrompts(this.navigator, this.messenger);

  /// The prompt on screen, if any.
  Route<Object?>? _open;

  /// Closes the prompt a finished or stopped script left open.
  void dismiss() {
    final route = _open;
    _open = null;
    if (route != null && route.isActive && navigator.mounted) navigator.removeRoute(route);
  }

  Future<T?> _sheet<T>(String extension, String prompt, Widget Function(BuildContext) body) async {
    if (!navigator.mounted) return null;
    final route = ModalBottomSheetRoute<T>(
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(ctx).viewInsets.bottom + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionLabel('$extension asks'),
              const SizedBox(height: 8),
              Text(prompt, style: CbType.mono(14, scheme.onSurface).copyWith(height: 1.4)),
              const SizedBox(height: 12),
              Flexible(child: body(ctx)),
            ],
          ),
        );
      },
    );
    _open = route;
    try {
      return await navigator.push(route);
    } finally {
      if (_open == route) _open = null;
    }
  }

  @override
  Future<String?> ask(
    String extension,
    String prompt, {
    String placeholder = '',
    String initial = '',
  }) => _sheet<String>(
    extension,
    prompt,
    (ctx) => _AskField(placeholder: placeholder, initial: initial),
  );

  @override
  Future<String?> choose(String extension, String prompt, List<String> choices) => _sheet<String>(
    extension,
    prompt,
    (ctx) => ListView(
      shrinkWrap: true,
      children: [
        for (final c in choices)
          ListTile(
            title: Text(c),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.pop(ctx, c),
          ),
      ],
    ),
  );

  @override
  Future<bool> confirm(String extension, String prompt) async =>
      await _sheet<bool>(
        extension,
        prompt,
        (ctx) => _Buttons(ok: 'CONTINUE', onOk: () => Navigator.pop(ctx, true)),
      ) ??
      false;

  @override
  void notify(String extension, String message) {
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$extension: $message')));
  }
}

/// The text field of an ask sheet; owns its controller, which has to outlive
/// the sheet's closing animation.
class _AskField extends StatefulWidget {
  final String placeholder;
  final String initial;

  const _AskField({required this.placeholder, required this.initial});

  @override
  State<_AskField> createState() => _AskFieldState();
}

class _AskFieldState extends State<_AskField> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          hintText: widget.placeholder.isEmpty ? null : widget.placeholder,
        ),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      const SizedBox(height: 12),
      _Buttons(ok: 'OK', onOk: () => Navigator.pop(context, _controller.text)),
    ],
  );
}

class _Buttons extends StatelessWidget {
  final String ok;
  final VoidCallback onOk;

  const _Buttons({required this.ok, required this.onOk});

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('CANCEL')),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: FilledButton(onPressed: onOk, child: Text(ok)),
      ),
    ],
  );
}
