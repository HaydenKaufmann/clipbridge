import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../ble/clipbridge_device.dart';
import '../remote/input_ops.dart';
import '../scripts/script_engine.dart' show ScriptDenied;
import '../scripts/script_host.dart';
import '../store/extension_manifest.dart';

/// How a command ran (docs/app-commands.md).
enum RunMode {
  /// The desktop agent ran it and the phone read its output. Reliable.
  agent('AGENT'),

  /// The dongle typed it into the terminal in front, and the phone copied
  /// the terminal back through the clipboard. Much less reliable.
  typed('TYPED');

  final String label;
  const RunMode(this.label);
}

/// What the phone needs from the computer to run commands; the dongle in
/// the app, a fake in tests.
abstract interface class ComputerLink {
  /// One `x-cb/run` request to the agent. Throws [ClipBridgeWriteException]
  /// or [StateError] (not connected) when it can't be asked.
  Future<Map<String, Object?>> agentRun(Map<String, Object?> request);

  /// Keyboard input for the computer. Throws [StateError] when not connected.
  Future<void> sendInput(Uint8List ops);

  /// The computer's clipboard text (needs the agent), or null if it isn't text.
  Future<String?> readClipboard();
}

/// Why a command can't run the reliable way, and whether typing it is an option.
class CommandUnavailable implements Exception {
  final String message;

  /// Typing it into a terminal could still work (the agent is there to read
  /// the clipboard back, but it can't run commands itself).
  final bool canType;

  const CommandUnavailable(this.message, {this.canType = false});

  @override
  String toString() => message;
}

/// What the computer told us about its shell.
class ShellInfo {
  final String os;
  final bool powershell;

  const ShellInfo({required this.os, required this.powershell});

  static ShellInfo forOs(String os) => ShellInfo(os: os, powershell: os == 'windows');
}

class CommandResult {
  final RunMode mode;
  final int? exit;
  final String output;

  /// Output from the start was dropped (more than the app keeps).
  final bool truncated;
  final double secs;
  final bool timedOut;
  final bool stopped;

  const CommandResult({
    required this.mode,
    required this.exit,
    required this.output,
    this.truncated = false,
    required this.secs,
    this.timedOut = false,
    this.stopped = false,
  });

  bool get ok => exit == 0 && !timedOut && !stopped;

  Map<String, Object?> toScript({int maxOutput = 64 * 1024}) {
    final cut = output.length > maxOutput;
    return {
      'ok': ok,
      'exit': exit,
      'output': cut ? output.substring(output.length - maxOutput) : output,
      'truncated': truncated || cut,
      'mode': mode.name,
      'secs': secs,
      'timedOut': timedOut,
      'stopped': stopped,
    };
  }
}

/// Lets a running command be stopped from the outside.
class StopSignal {
  bool _stopped = false;
  final _listeners = <void Function()>[];

  bool get stopped => _stopped;

  void stop() {
    if (_stopped) return;
    _stopped = true;
    for (final l in [..._listeners]) {
      l();
    }
  }

  void onStop(void Function() f) => _listeners.add(f);
}

/// Quotes [value] so the shell sees it as one plain word.
String quoteFor(String value, {required bool powershell}) =>
    powershell ? "'${value.replaceAll("'", "''")}'" : "'${value.replaceAll("'", r"'\''")}'";

/// [spec]'s command with its `{placeholders}` filled from [args], each
/// quoted, so a value can't add a command of its own.
String fillCommand(CommandSpec spec, Map<String, Object?> args, {required bool powershell}) =>
    spec.run.replaceAllMapped(CommandSpec.placeholder, (m) {
      final name = m.group(1)!;
      final v = args[name];
      if (v == null) throw ScriptDenied('cb.run("${spec.id}") needs a value for {$name}.');
      return quoteFor('$v', powershell: powershell);
    });

/// Runs commands on the computer, through the agent or, as a fallback, by
/// typing into a terminal.
class CommandRunner {
  /// Output the app keeps per run; older output is dropped from the start.
  static const keep = 256 * 1024;
  static const pollEvery = Duration(milliseconds: 500);

  final ComputerLink link;
  final Future<void> Function(Duration) pause;

  CommandRunner(this.link, {Future<void> Function(Duration)? pause})
    : pause = pause ?? Future<void>.delayed;

  /// Whether the agent can run commands, and on what. Throws
  /// [CommandUnavailable] saying why not.
  Future<ShellInfo> agentShell() async {
    final Map<String, Object?> s;
    try {
      s = await link.agentRun({'op': 'status'});
    } on StateError {
      throw const CommandUnavailable('Not connected to a paired dongle.');
    } on ClipBridgeWriteException catch (e) {
      throw switch (e.code) {
        ClipBridgeWriteException.needsAgent => const CommandUnavailable(
          'The ClipBridge agent isn\'t running on the computer. Install it with Computer Setup.',
        ),
        ClipBridgeWriteException.usbNotConnected => const CommandUnavailable(
          'The dongle isn\'t plugged into a computer.',
        ),
        _ => const CommandUnavailable(
          'The agent or the dongle\'s firmware is too old to run commands (it needs agent '
          '0.3.0 and the latest firmware).',
          canType: true,
        ),
      };
    } on FormatException {
      throw const CommandUnavailable('The agent sent a reply this app doesn\'t understand.');
    }
    if (s['shell'] != true) {
      throw const CommandUnavailable(
        'The shell is off on this computer. Run `clipbridge-agent shell enable` there to let '
        'apps run commands.',
        canType: true,
      );
    }
    return ShellInfo.forOs('${s['os'] ?? ''}');
  }

  /// Runs [command] through the agent, calling [onOutput] with each new piece.
  Future<CommandResult> runOnAgent(
    String command, {
    String cwd = '',
    int timeout = 300,
    required void Function(String) onOutput,
    StopSignal? stop,
  }) async {
    final watch = Stopwatch()..start();
    final start = await _ask({
      'op': 'start',
      'cmd': command,
      if (cwd.isNotEmpty) 'cwd': cwd,
      'timeout': timeout,
    });
    final job = start['job'];
    var stopSent = false;
    var finished = false;
    stop?.onStop(() {
      if (stopSent || finished) return;
      stopSent = true;
      unawaited(_ask({'op': 'stop', 'job': job}).then((_) {}, onError: (_) {}));
    });

    final out = StringBuffer();
    var dropped = false;
    var from = 0;
    var failures = 0;
    while (true) {
      final Map<String, Object?> r;
      try {
        r = await _ask({'op': 'read', 'job': job, 'from': from});
        failures = 0;
      } on CommandUnavailable {
        // A dropped BLE write or a slow reply: try again a few times.
        if (++failures > 5) rethrow;
        await pause(const Duration(seconds: 1));
        continue;
      }
      final piece = '${r['out'] ?? ''}';
      if (r['skipped'] case final num n when n > 0) {
        dropped = true;
        out.write('\n[… ${n.round()} bytes of output were dropped …]\n');
      }
      if (piece.isNotEmpty) {
        out.write(piece);
        onOutput(piece);
      }
      from = (r['next'] as num?)?.round() ?? from + piece.length;
      if (r['done'] == true) {
        finished = true;
        final text = out.toString();
        return CommandResult(
          mode: RunMode.agent,
          exit: (r['exit'] as num?)?.round(),
          output: text.length > keep ? text.substring(text.length - keep) : text,
          truncated: dropped || text.length > keep,
          secs: (r['secs'] as num?)?.toDouble() ?? watch.elapsedMilliseconds / 1000,
          timedOut: r['timedOut'] == true,
          stopped: stopSent && r['timedOut'] != true,
        );
      }
      // Keep reading straight away while there's a lot to fetch.
      if (piece.length < 16 * 1024) await pause(pollEvery);
    }
  }

  Future<Map<String, Object?>> _ask(Map<String, Object?> request) async {
    final Map<String, Object?> r;
    try {
      r = await link.agentRun(request);
    } on StateError {
      throw const CommandUnavailable('Lost the dongle.');
    } on ClipBridgeWriteException catch (e) {
      throw CommandUnavailable('The agent didn\'t answer (${e.message}).');
    } on FormatException {
      throw const CommandUnavailable('The agent sent a reply this app doesn\'t understand.');
    }
    if (r['ok'] != true) {
      throw CommandUnavailable('${r['message'] ?? r['error'] ?? 'The agent refused.'}');
    }
    return r;
  }

  /// Types [command] into the terminal in front, then reads its output back
  /// by selecting all, copying and fetching the computer's clipboard, until
  /// the end marker it typed after the command shows up.
  ///
  /// Much less reliable than [runOnAgent]: the terminal has to be in front
  /// and focused, nobody may type meanwhile, and it replaces the computer's
  /// clipboard.
  Future<CommandResult> runTyped(
    String command, {
    required ShellInfo shell,
    String cwd = '',
    int timeout = 300,
    required void Function(String) onOutput,
    StopSignal? stop,
    Random? random,
  }) async {
    final watch = Stopwatch()..start();
    final mark = 'cb${(random ?? Random.secure()).nextInt(1 << 30).toRadixString(36)}';
    await _type(typedLine(command, mark: mark, shell: shell, cwd: cwd), enter: true);

    var shown = 0;
    while (true) {
      await pause(const Duration(milliseconds: 1500));
      final timedOut = watch.elapsed.inSeconds >= timeout;
      if (stop?.stopped == true || timedOut) {
        await _keys(['ctrl+c']);
        final partial = _between(await _copyTerminal(shell), mark)?.$1 ?? '';
        return CommandResult(
          mode: RunMode.typed,
          exit: null,
          output: partial,
          secs: watch.elapsedMilliseconds / 1000,
          timedOut: timedOut,
          stopped: !timedOut,
        );
      }
      final found = _between(await _copyTerminal(shell), mark);
      if (found == null) continue;
      final (text, exit) = found;
      if (text.length > shown) {
        onOutput(text.substring(shown));
        shown = text.length;
      }
      if (exit != null) {
        return CommandResult(
          mode: RunMode.typed,
          exit: exit,
          output: text.length > keep ? text.substring(text.length - keep) : text,
          truncated: text.length > keep,
          secs: watch.elapsedMilliseconds / 1000,
        );
      }
    }
  }

  /// The line typed for [command]: start marker, the command, end marker
  /// with its exit code. The markers are printed as two halves, so the
  /// typed line itself (which the terminal echoes) never contains them.
  static String typedLine(
    String command, {
    required String mark,
    required ShellInfo shell,
    String cwd = '',
  }) {
    final ps = shell.powershell;
    final cd = switch (cwd) {
      '' => '',
      final c when c == '~' => 'cd ~; ',
      final c when c.startsWith('~/') => 'cd ~/${quoteFor(c.substring(2), powershell: ps)}; ',
      final c => 'cd ${quoteFor(c, powershell: ps)}; ',
    };
    if (ps) {
      return '$cd'
          "Write-Output ('$mark'+'-S'); $command; "
          r'$cbx = if ($?) {0} elseif ($LASTEXITCODE) {$LASTEXITCODE} else {1}; '
          "Write-Output ('$mark'+'-E '+\$cbx)";
    }
    return '$cd'
        "printf '\\n%s%s\\n' $mark -S; $command; "
        "printf '\\n%s%s %s\\n' $mark -E \$?";
  }

  /// The output between [mark]'s start and end markers in [screen], and the
  /// exit code once the end marker is there; null before the start shows.
  static (String, int?)? _between(String? screen, String mark) {
    if (screen == null) return null;
    final start = screen.lastIndexOf('$mark-S');
    if (start < 0) return null;
    var body = screen.substring(start + mark.length + 2);
    if (body.startsWith('\r')) body = body.substring(1);
    if (body.startsWith('\n')) body = body.substring(1);
    final end = RegExp('\\r?\\n?${RegExp.escape(mark)}-E (-?\\d+)').firstMatch(body);
    if (end == null) return (body.trimRight(), null);
    return (body.substring(0, end.start), int.parse(end.group(1)!));
  }

  Future<String?> _copyTerminal(ShellInfo shell) async {
    // Terminal on a Mac: ⌘A ⌘C. Windows Terminal and Linux terminals: ctrl+shift+A/C.
    await _keys(shell.os == 'macos' ? ['cmd+a', 'cmd+c'] : ['ctrl+shift+a', 'ctrl+shift+c']);
    await pause(const Duration(milliseconds: 400));
    try {
      return await link.readClipboard();
    } on Object {
      return null;
    }
  }

  Future<void> _type(String text, {bool enter = false}) async {
    final b = InputBatch()..text(text);
    if (enter) ExtensionScriptHost.parseCombo('return').addTo(b);
    await _send(b);
  }

  Future<void> _keys(List<String> combos) async {
    final b = InputBatch();
    for (final c in combos) {
      ExtensionScriptHost.parseCombo(c).addTo(b);
    }
    await _send(b);
  }

  Future<void> _send(InputBatch b) async {
    try {
      await link.sendInput(b.take());
    } on StateError {
      throw const CommandUnavailable('Not connected to a paired dongle.');
    }
  }
}
