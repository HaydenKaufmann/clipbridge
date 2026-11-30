import '../remote/input_ops.dart';
import 'macro_step.dart';

/// A DuckyScript line ClipBridge can't import. [line] is 1-based; null when the
/// problem is the script as a whole.
class DuckyScriptException implements Exception {
  final int? line;
  final String reason;

  const DuckyScriptException(this.line, this.reason);

  String get message => line == null ? reason : 'Line $line: $reason';

  @override
  String toString() => message;
}

/// Converts between DuckyScript text and macro steps. Only the subset that maps
/// onto [MacroStep]s is understood: STRING, STRINGLN, DELAY, DEFAULT_DELAY,
/// REPEAT, REM, key presses with modifiers and media keys (MEDIA_*, or Hak5's MK_*). Anything else rejects the whole
/// script, so a half-understood payload is never saved.
class DuckyScript {
  /// Longest macro an import may produce, so a big REPEAT can't run away.
  static const maxSteps = 1000;

  static const _mods = {
    'CTRL': HidMod.ctrl,
    'CONTROL': HidMod.ctrl,
    'ALT': HidMod.alt,
    'OPTION': HidMod.alt,
    'SHIFT': HidMod.shift,
    'GUI': HidMod.gui,
    'WINDOWS': HidMod.gui,
    'COMMAND': HidMod.gui,
  };

  /// DuckyScript key names to [Keys.special] names. The first name for each key
  /// is the one [export] writes.
  static final _keys = {
    'ENTER': 'return',
    'ESCAPE': 'esc',
    'ESC': 'esc',
    'BACKSPACE': 'delete',
    'TAB': 'tab',
    'SPACE': 'space',
    'DELETE': 'fwd-delete',
    'DEL': 'fwd-delete',
    'LEFTARROW': 'left',
    'LEFT': 'left',
    'RIGHTARROW': 'right',
    'RIGHT': 'right',
    'UPARROW': 'up',
    'UP': 'up',
    'DOWNARROW': 'down',
    'DOWN': 'down',
    'HOME': 'home',
    'END': 'end',
    'PAGEUP': 'page-up',
    'PAGEDOWN': 'page-down',
    for (var i = 1; i <= 12; i++) 'F$i': 'f$i',
  };

  static final _keyNames = {for (final e in _keys.entries.toList().reversed) e.value: e.key};

  /// DuckyScript media key names to [MediaKeys.usages] names. The first name for
  /// each key is the one [export] writes; MK_* are Hak5 DuckyScript 3's names.
  static const _mediaKeys = {
    'MEDIA_PLAYPAUSE': 'play-pause',
    'MEDIA_PLAY_PAUSE': 'play-pause',
    'MK_PP': 'play-pause',
    'MEDIA_NEXT': 'next',
    'MEDIA_NEXT_TRACK': 'next',
    'MK_NEXT': 'next',
    'MEDIA_PREV': 'previous',
    'MEDIA_PREVIOUS': 'previous',
    'MEDIA_PREV_TRACK': 'previous',
    'MK_PREV': 'previous',
    'MEDIA_VOLUMEUP': 'volume-up',
    'MEDIA_VOLUME_UP': 'volume-up',
    'MK_VOLUP': 'volume-up',
    'MEDIA_VOLUMEDOWN': 'volume-down',
    'MEDIA_VOLUME_DOWN': 'volume-down',
    'MK_VOLDOWN': 'volume-down',
    'MEDIA_MUTE': 'mute',
    'MK_MUTE': 'mute',
  };

  static final _mediaKeyNames = {
    for (final e in _mediaKeys.entries.toList().reversed) e.value: e.key,
  };

  /// Why some well-known DuckyScript features are refused.
  static const _unsupported = {
    'VAR': 'variables aren\'t supported',
    'DEFINE': 'DEFINE isn\'t supported',
    'IF': 'IF blocks aren\'t supported',
    'ELSE': 'IF blocks aren\'t supported',
    'END_IF': 'IF blocks aren\'t supported',
    'WHILE': 'WHILE loops aren\'t supported',
    'END_WHILE': 'WHILE loops aren\'t supported',
    'FUNCTION': 'functions aren\'t supported',
    'END_FUNCTION': 'functions aren\'t supported',
    'RETURN': 'functions aren\'t supported',
    'ATTACKMODE': 'ATTACKMODE isn\'t supported; ClipBridge is always a keyboard',
    'EXTENSION': 'extensions aren\'t supported',
    'END_EXTENSION': 'extensions aren\'t supported',
    'HOLD': 'HOLD and RELEASE aren\'t supported; write the combo on one line, e.g. GUI r',
    'RELEASE': 'HOLD and RELEASE aren\'t supported; write the combo on one line, e.g. GUI r',
    'REM_BLOCK': 'REM_BLOCK isn\'t supported; start each comment line with REM',
    'END_REM': 'REM_BLOCK isn\'t supported; start each comment line with REM',
    'END_STRING': 'STRING blocks aren\'t supported; put the text on the STRING line',
    'END_STRINGLN': 'STRINGLN blocks aren\'t supported; put the text on the STRINGLN line',
  };

  /// Parses [script] into macro steps, or throws [DuckyScriptException] naming
  /// the first line it can't handle.
  static List<MacroStep> parse(String script) {
    final steps = <MacroStep>[];
    var defaultDelay = 0;
    List<MacroStep>? last; // the previous command's steps, for REPEAT

    void add(int line, List<MacroStep> command) {
      if (defaultDelay > 0 && steps.isNotEmpty) _addWait(steps, defaultDelay);
      for (final s in command) {
        // Lines of text run together, so a multi-line string comes back as one step.
        if (s is TextStep && steps.lastOrNull is TextStep) {
          steps.add(TextStep((steps.removeLast() as TextStep).text + s.text));
        } else {
          steps.add(s);
        }
      }
      if (steps.length > maxSteps) {
        throw DuckyScriptException(line, 'the macro would have more than $maxSteps steps');
      }
    }

    final lines = script.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final n = i + 1;
      var raw = lines[i];
      if (raw.endsWith('\r')) raw = raw.substring(0, raw.length - 1);
      if (i == 0 && raw.startsWith('﻿')) raw = raw.substring(1);
      final line = raw.trimLeft();
      if (line.trim().isEmpty) continue;

      final space = line.indexOf(RegExp(r'\s'));
      final command = space < 0 ? line : line.substring(0, space);
      final arg = space < 0 ? '' : line.substring(space + 1);

      switch (command) {
        case 'REM':
          continue;
        case 'STRING':
          if (arg.isEmpty) {
            throw DuckyScriptException(n, 'STRING needs text on the same line');
          }
          add(n, last = [TextStep(arg)]);
        case 'STRINGLN':
          add(n, last = [TextStep('$arg\n')]);
        case 'DELAY':
          final ms = _millis(n, command, arg);
          final waits = <MacroStep>[];
          _addWait(waits, ms);
          add(n, last = waits);
        case 'DEFAULT_DELAY' || 'DEFAULTDELAY':
          defaultDelay = _millis(n, command, arg);
        case 'REPEAT':
          final times = _count(n, arg);
          if (last == null) throw DuckyScriptException(n, 'REPEAT has no command before it');
          for (var r = 0; r < times; r++) {
            add(n, last);
          }
        default:
          final media = _mediaKeys[command];
          if (media != null) {
            if (arg.trim().isNotEmpty) {
              throw DuckyScriptException(n, '$command takes no modifiers or keys after it');
            }
            add(n, last = [MediaKeyStep(media)]);
          } else {
            add(n, last = [_keyLine(n, line)]);
          }
      }
    }
    if (steps.isEmpty) throw const DuckyScriptException(null, 'the script has no commands');
    return steps;
  }

  /// The text of a REM line at the top of [script], e.g. the name [export]
  /// writes there, or null if it doesn't start with one.
  static String? title(String script) {
    for (final raw in script.split('\n')) {
      final line = raw.replaceFirst('\uFEFF', '').trim();
      if (line.isEmpty || line == 'REM') continue;
      if (!line.startsWith(RegExp(r'REM\s'))) return null;
      final text = line.substring(4).trim();
      if (text.isNotEmpty) return text;
    }
    return null;
  }

  /// Writes [steps] as DuckyScript, with [name] as a REM header if given.
  /// [parse] reads it back to the same steps, except that neighbouring text
  /// steps join into one and a lone character key comes back as text.
  static String export(List<MacroStep> steps, {String? name}) {
    final out = <String>[
      if (name != null && name.trim().isNotEmpty) 'REM ${name.replaceAll(RegExp(r'\s+'), ' ')}',
    ];
    for (final step in steps) {
      switch (step) {
        case TextStep(:final text):
          final parts = text.replaceAll('\r\n', '\n').split('\n');
          for (var p = 0; p < parts.length - 1; p++) {
            out.add(parts[p].isEmpty ? 'STRINGLN' : 'STRINGLN ${parts[p]}');
          }
          if (parts.last.isNotEmpty) out.add('STRING ${parts.last}');
        case KeyStep(:final key, :final mods):
          final name = _keyNames[key];
          if (name == null && mods == 0) {
            out.add('STRING $key');
            continue;
          }
          out.add(
            [
              for (final (bit, _, _) in Keys.modOrder)
                if (mods & bit != 0) _modName(bit),
              name ?? key,
            ].join(' '),
          );
        case WaitStep(:final duration):
          out.add('DELAY ${duration.inMilliseconds}');
        case MediaKeyStep(:final key):
          out.add(_mediaKeyNames[key] ?? 'REM unknown media key $key');
      }
    }
    return '${out.join('\n')}\n';
  }

  static String _modName(int bit) => switch (bit) {
    HidMod.ctrl => 'CTRL',
    HidMod.alt => 'ALT',
    HidMod.shift => 'SHIFT',
    _ => 'GUI',
  };

  /// Waits longer than [WaitStep.max] become several waits, so none is cut short.
  static void _addWait(List<MacroStep> steps, int ms) {
    final maxMs = WaitStep.max.inMilliseconds;
    do {
      final chunk = ms > maxMs ? maxMs : ms;
      steps.add(WaitStep(Duration(milliseconds: chunk)));
      ms -= chunk;
    } while (ms > 0);
  }

  static final _digits = RegExp(r'^\d{1,9}$');

  static int _millis(int line, String command, String arg) {
    if (!_digits.hasMatch(arg.trim())) {
      throw DuckyScriptException(line, '$command needs a whole number of milliseconds');
    }
    final ms = int.parse(arg.trim());
    if (ms > 60000) throw DuckyScriptException(line, '$command is limited to 60000 ms');
    return ms;
  }

  static int _count(int line, String arg) {
    final n = _digits.hasMatch(arg.trim()) ? int.parse(arg.trim()) : 0;
    if (n < 1) throw DuckyScriptException(line, 'REPEAT needs a whole number of times, 1 or more');
    if (n > maxSteps) throw DuckyScriptException(line, 'REPEAT is limited to $maxSteps');
    return n;
  }

  /// A key press: `ENTER`, `GUI r`, `CTRL ALT t`, `CTRL-SHIFT ESC`.
  static KeyStep _keyLine(int line, String text) {
    final tokens = [
      for (final t in text.trim().split(RegExp(r'\s+')))
        // DuckyScript 1 joins some modifiers with a dash.
        if (t.contains('-') && t.split('-').every(_mods.containsKey)) ...t.split('-') else t,
    ];
    final first = tokens.first;
    if (!_mods.containsKey(first) && !_keys.containsKey(first)) {
      final why = _unsupported[first];
      if (why != null) throw DuckyScriptException(line, why);
      if (first.startsWith(r'$')) throw DuckyScriptException(line, 'variables aren\'t supported');
      throw DuckyScriptException(line, '$first isn\'t a command ClipBridge can import');
    }

    var mods = 0;
    final keys = <String>[];
    for (final t in tokens) {
      final mod = _mods[t];
      if (mod != null && keys.isEmpty) {
        mods |= mod;
      } else {
        keys.add(t);
      }
    }
    if (keys.isEmpty) {
      throw DuckyScriptException(line, 'a modifier on its own isn\'t supported; add a key');
    }
    if (keys.length > 1) {
      throw DuckyScriptException(line, 'only one key per line: ${keys.join(' ')}');
    }
    final k = keys.single;
    if (_mediaKeys.containsKey(k)) {
      throw DuckyScriptException(line, 'media keys can\'t be combined with modifiers');
    }
    final special = _keys[k];
    if (special != null) return KeyStep(special, mods: mods);
    // Letters in a combo are the key, not a capital: `GUI R` is ⌘R; add SHIFT for ⇧.
    final char = k.length == 1 ? k.toLowerCase() : k;
    if (mods != 0 && char.length == 1 && Keys.isValid(char)) {
      return KeyStep(char, mods: mods);
    }
    throw DuckyScriptException(line, '$k isn\'t a key ClipBridge can press');
  }
}
