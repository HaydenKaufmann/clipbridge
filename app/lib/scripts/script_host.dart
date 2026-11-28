import 'dart:convert';
import 'dart:typed_data';

import '../library/ducky_script.dart';
import '../library/macro_runner.dart';
import '../library/macro_step.dart';
import '../remote/input_ops.dart';
import '../store/extension_manifest.dart';
import 'script_engine.dart';

/// The prompts a script can show. Each names the extension asking, so a
/// script can't pass its question off as the app's.
abstract interface class ScriptPrompts {
  Future<String?> ask(String extension, String prompt, {String placeholder, String initial});
  Future<String?> choose(String extension, String prompt, List<String> choices);
  Future<bool> confirm(String extension, String prompt);
  void notify(String extension, String message);
}

/// What `cb.agent` reports about the desktop agent.
abstract interface class AgentProbe {
  /// `{connected, agent}`: whether a paired dongle is connected, and whether
  /// it reports the agent running.
  Map<String, Object?> status();

  /// Asks the agent to answer: `{ms, version, os, identity}`. Throws a
  /// message for the script when it can't.
  Future<Map<String, Object?>> ping();
}

/// Runs an extension's commands on the computer and shows the results
/// (docs/app-commands.md); see `lib/commands/`.
abstract interface class CommandHost {
  /// Runs listed command [spec] with [args] for its placeholders, or (when
  /// [spec] is null) [text], which the user has just approved. [mode] is
  /// `auto`, `agent` or `typed`. Resolves to what `cb.run` returns.
  Future<Map<String, Object?>> run({
    CommandSpec? spec,
    String? text,
    Map<String, Object?> args,
    String mode,
  });

  /// Shows a report (`cb.report`, or an object a function returns).
  void report(Map<Object?, Object?> report);
}

/// An extension's own small key-value store on the phone.
abstract interface class ScriptStorage {
  Future<Map<String, Object?>> load(String extensionId);
  Future<void> save(String extensionId, Map<String, Object?> values);
}

/// What `cb` does for one extension's script: checks each call against the
/// extension's permissions and the limits below, then sends it to the
/// computer, shows a prompt or touches the extension's storage.
class ExtensionScriptHost implements ScriptHost {
  static const maxText = 4000;
  static const maxCombos = 32;
  static const maxWait = Duration(seconds: 10);
  static const maxMove = 2000;
  static const maxScroll = 50;
  static const maxStorageBytes = 64 * 1024;
  static const maxPrompt = 300;
  static const maxChoices = 50;

  final ExtensionManifest extension;

  /// Sends input ops to the dongle; throws [StateError] when not connected.
  final Future<void> Function(Uint8List ops) sendInput;
  final ScriptPrompts prompts;
  final ScriptStorage storage;
  final Future<void> Function(Duration) pause;
  final AgentProbe? agent;
  final CommandHost? commands;

  /// Whether the dongle understands media keys (protocol 4); older firmware
  /// rejects a whole batch that has one. Unknown (null) counts as yes.
  final bool Function()? canSendMediaKeys;

  Map<String, Object?>? _values;

  ExtensionScriptHost({
    required this.extension,
    required this.sendInput,
    required this.prompts,
    required this.storage,
    this.agent,
    this.commands,
    this.canSendMediaKeys,
    Future<void> Function(Duration)? pause,
  }) : pause = pause ?? Future<void>.delayed;

  @override
  Future<Object?> call(String op, List<Object?> args) async {
    switch (op) {
      case 'type':
        _need(ExtensionPermission.typeText);
        final text = _text(args, 0, 'cb.type', max: maxText);
        return _send((b) => b.text(text));
      case 'keys':
        _need(ExtensionPermission.pressKeys);
        if (args.isEmpty || args.length > maxCombos) {
          throw const ScriptDenied('cb.keys takes 1 to $maxCombos key combinations.');
        }
        final steps = [for (final (i, _) in args.indexed) parseCombo(_text(args, i, 'cb.keys'))];
        return _send((b) {
          for (final s in steps) {
            s.addTo(b);
          }
        });
      case 'wait':
        final ms = _number(args, 0, 'cb.wait');
        await pause(Duration(milliseconds: ms.clamp(0, maxWait.inMilliseconds).round()));
        return null;
      case 'ducky':
        _need(ExtensionPermission.runDucky);
        final List<MacroStep> steps;
        try {
          steps = DuckyScript.parse(_text(args, 0, 'cb.ducky', max: 20000));
        } on DuckyScriptException catch (e) {
          throw ScriptDenied('DuckyScript: ${e.message}');
        }
        if (MacroRunner.usesMediaKeys(steps) && !(canSendMediaKeys?.call() ?? true)) {
          throw const ScriptDenied(
            'This DuckyScript presses media keys, which need newer dongle firmware. Update it from Dongles.',
          );
        }
        for (final segment in MacroRunner.compile(steps)) {
          switch (segment) {
            case SendSegment(:final ops):
              await _sendOps(ops);
            case PauseSegment(:final duration):
              await pause(duration);
          }
        }
        return null;
      case 'mouse.move':
        _need(ExtensionPermission.mouse);
        final dx = _number(args, 0, 'cb.mouse.move').clamp(-maxMove, maxMove).round();
        final dy = _number(args, 1, 'cb.mouse.move').clamp(-maxMove, maxMove).round();
        return _send((b) => b.mouse(dx: dx, dy: dy));
      case 'mouse.click':
        _need(ExtensionPermission.mouse);
        final button = switch (_text(args, 0, 'cb.mouse.click')) {
          'left' => MouseButton.left,
          'right' => MouseButton.right,
          'middle' => MouseButton.middle,
          final b => throw ScriptDenied('cb.mouse.click: "$b" isn\'t left, right or middle.'),
        };
        return _send(
          (b) => b
            ..mouse(buttons: button)
            ..mouse(),
        );
      case 'mouse.scroll':
        _need(ExtensionPermission.mouse);
        // Positive scrolls down, like a web page's scroll delta; HID's wheel is the other way.
        final lines = _number(args, 0, 'cb.mouse.scroll').clamp(-maxScroll, maxScroll).round();
        return _send((b) => b.mouse(wheel: -lines));
      case 'storage.get':
        return (await _storage)[_text(args, 0, 'cb.storage.get', max: 100)];
      case 'storage.set':
        final key = _text(args, 0, 'cb.storage.set', max: 100);
        final values = {...await _storage, key: args.length > 1 ? args[1] : null};
        if (utf8.encode(jsonEncode(values)).length > maxStorageBytes) {
          throw const ScriptDenied('cb.storage is full (64 KB).');
        }
        await storage.save(extension.id, _values = values);
        return null;
      case 'storage.remove':
        final values = {...await _storage}..remove(_text(args, 0, 'cb.storage.remove', max: 100));
        await storage.save(extension.id, _values = values);
        return null;
      case 'ask':
        final options = args.length > 1 && args[1] is Map
            ? (args[1]! as Map).cast<String, Object?>()
            : const <String, Object?>{};
        return prompts.ask(
          extension.name,
          _text(args, 0, 'cb.ask', max: maxPrompt),
          placeholder: _short(options['placeholder']),
          initial: _short(options['initial'], max: maxText),
        );
      case 'choose':
        final choices = args.length > 1 && args[1] is List
            ? [for (final c in args[1]! as List) '$c']
            : const <String>[];
        if (choices.isEmpty || choices.length > maxChoices) {
          throw const ScriptDenied('cb.choose needs 1 to $maxChoices choices.');
        }
        return prompts.choose(extension.name, _text(args, 0, 'cb.choose', max: maxPrompt), [
          for (final c in choices) _short(c, max: 100),
        ]);
      case 'confirm':
        return prompts.confirm(extension.name, _text(args, 0, 'cb.confirm', max: maxPrompt));
      case 'agent.status':
        return agent?.status() ?? const {'connected': false, 'agent': false};
      case 'agent.ping':
        final probe = agent;
        if (probe == null) throw const ScriptDenied('Not connected to a paired dongle.');
        return probe.ping();
      case 'run':
        _need(ExtensionPermission.runCommands);
        final id = _text(args, 0, 'cb.run', max: 64);
        final spec = extension.command(id);
        if (spec == null) {
          throw ScriptDenied('${extension.name} has no command "$id" (its manifest lists them).');
        }
        return _commands.run(
          spec: spec,
          args: args.length > 1 && args[1] is Map ? (args[1]! as Map).cast() : const {},
          mode: _mode(args, 2),
        );
      case 'shell':
        _need(ExtensionPermission.runCommands);
        final text = _text(args, 0, 'cb.shell', max: maxText);
        final ok = await prompts.confirm(extension.name, 'Run this on your computer?\n\n$text');
        if (ok != true) throw const ScriptDenied('Not run: you didn\'t allow it.');
        return _commands.run(text: text, mode: _mode(args, 1));
      case 'report':
        final r = args.isNotEmpty ? args[0] : null;
        if (r is! Map) throw const ScriptDenied('cb.report needs an object.');
        _commands.report(r);
        return null;
      case 'notify':
        prompts.notify(extension.name, _text(args, 0, 'cb.notify', max: maxPrompt));
        return null;
      default:
        throw ScriptDenied('cb.$op isn\'t available in this version of ClipBridge.');
    }
  }

  void _need(ExtensionPermission p) {
    if (!extension.permissions.contains(p)) {
      throw ScriptDenied(
        '${extension.name} didn\'t ask for permission to ${switch (p) {
          ExtensionPermission.typeText => 'type text',
          ExtensionPermission.pressKeys => 'press keys',
          ExtensionPermission.mouse => 'use the mouse',
          ExtensionPermission.runDucky => 'run DuckyScript',
          ExtensionPermission.readClipboard => 'read the clipboard',
          ExtensionPermission.runScript => 'run scripts',
          ExtensionPermission.runCommands => 'run commands',
        }}.',
      );
    }
  }

  CommandHost get _commands => commands ?? (throw const ScriptDenied('Commands can\'t run here.'));

  static String _mode(List<Object?> args, int i) {
    final o = i < args.length && args[i] is Map ? args[i]! as Map : const <Object?, Object?>{};
    return switch (o['mode']) {
      'agent' => 'agent',
      'typed' => 'typed',
      _ => 'auto',
    };
  }

  Future<Map<String, Object?>> get _storage async => _values ??= await storage.load(extension.id);

  Future<Object?> _send(void Function(InputBatch) build) async {
    final batch = InputBatch();
    build(batch);
    await _sendOps(batch.take());
    return null;
  }

  Future<void> _sendOps(Uint8List ops) async {
    try {
      await sendInput(ops);
    } on StateError {
      throw const ScriptDenied('Not connected to a paired dongle.');
    }
  }

  static String _text(List<Object?> args, int i, String what, {int max = 200}) {
    final v = i < args.length ? args[i] : null;
    if (v is! String) throw ScriptDenied('$what needs text.');
    if (v.length > max) throw ScriptDenied('$what: at most $max characters.');
    return v;
  }

  static num _number(List<Object?> args, int i, String what) {
    final v = i < args.length ? args[i] : null;
    if (v is! num || v.isNaN || v.isInfinite) throw ScriptDenied('$what needs a number.');
    return v;
  }

  static String _short(Object? v, {int max = 100}) {
    final s = v is String ? v : '';
    return s.length > max ? s.substring(0, max) : s;
  }

  static const _mods = {
    'cmd': HidMod.gui,
    'command': HidMod.gui,
    'gui': HidMod.gui,
    'win': HidMod.gui,
    'super': HidMod.gui,
    'meta': HidMod.gui,
    'ctrl': HidMod.ctrl,
    'control': HidMod.ctrl,
    'alt': HidMod.alt,
    'option': HidMod.alt,
    'opt': HidMod.alt,
    'shift': HidMod.shift,
  };

  static const _aliases = {
    'enter': 'return',
    'escape': 'esc',
    'backspace': 'delete',
    'del': 'fwd-delete',
    'forward-delete': 'fwd-delete',
    'pageup': 'page-up',
    'pagedown': 'page-down',
    'arrowleft': 'left',
    'arrowright': 'right',
    'arrowup': 'up',
    'arrowdown': 'down',
  };

  /// Reads a key combination like `cmd+shift+4`, `ctrl+c`, `return` or `f5`.
  /// Modifiers: cmd (also command, win, super, meta), ctrl, alt (option),
  /// shift. Keys: one printable character or a name from [Keys.special].
  static KeyStep parseCombo(String combo) {
    var c = combo.trim();
    var key = '';
    // A combination ending in the + key itself, like "cmd++".
    if (c.endsWith('++') || c == '+') {
      key = '+';
      c = c.substring(0, c.length - (c == '+' ? 1 : 2));
    }
    final parts = c.isEmpty ? <String>[] : c.split('+');
    if (key.isEmpty) {
      if (parts.isEmpty) throw ScriptDenied('"$combo" isn\'t a key.');
      key = parts.removeLast();
    }
    var mods = 0;
    for (final p in parts) {
      mods |=
          _mods[p.trim().toLowerCase()] ??
          (throw ScriptDenied('"$p" isn\'t a modifier (in "$combo").'));
    }
    if (key.length > 1) key = _aliases[key.toLowerCase()] ?? key.toLowerCase();
    if (key == ' ') key = 'space';
    if (!Keys.isValid(key)) {
      throw ScriptDenied('"$key" isn\'t a key ClipBridge knows (in "$combo").');
    }
    return KeyStep(key, mods: mods);
  }
}
