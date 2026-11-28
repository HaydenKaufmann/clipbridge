import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';

/// Runs one call into an extension's JavaScript, in a sandbox:
///
/// - A fresh engine (JavaScriptCore on iOS and macOS, QuickJS on Android) in
///   its own isolate for every run, so nothing carries over between runs
///   except what the script keeps with `cb.storage`, and a script that never
///   returns can't freeze the app: it's abandoned.
/// - No network (no `fetch` or `XMLHttpRequest`), no timers, no modules. The
///   only way out is the frozen `cb` object, whose every method is a request
///   to the [ScriptHost], which decides whether to allow it.
///
/// Every `cb` method returns a promise, so scripts are written with `await`:
///
/// ```js
/// async function next() { await cb.keys('right'); }
/// ```
///
/// See `docs/extensions.md` for the API.
abstract interface class ScriptHost {
  /// Carries out `cb.<op>(...args)`; the result goes back to the script. A
  /// [ScriptDenied] or any other exception rejects the script's promise with
  /// the exception's message.
  Future<Object?> call(String op, List<Object?> args);
}

/// A request the host refuses, with a message the script (and user) sees.
class ScriptDenied implements Exception {
  final String message;
  const ScriptDenied(this.message);

  @override
  String toString() => message;
}

/// Why a run ended without a result.
class ScriptFailure implements Exception {
  final String message;
  const ScriptFailure(this.message);

  @override
  String toString() => message;
}

/// One run. [result] completes with what the function returned (as JSON
/// values), or with a [ScriptFailure].
class ScriptRun {
  /// How long the engine may compute without asking the host for anything
  /// before it's taken to be stuck (an endless loop) and abandoned.
  static const busyLimit = Duration(seconds: 5);

  /// Biggest script accepted.
  static const maxSource = 64 * 1024;

  static final _name = RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]{0,39}$');

  final _result = Completer<Object?>();
  final _fromWorker = ReceivePort();
  Isolate? _isolate;
  SendPort? _toWorker;
  Timer? _busy;
  Future<void> _queue = Future.value();
  bool _stopped = false;

  ScriptRun._();

  Future<Object?> get result => _result.future;
  bool get finished => _result.isCompleted;

  /// Starts calling [function] with [args] in [source]. Calls into [host]
  /// are carried out one at a time, in the order the script makes them.
  static ScriptRun start({
    required String source,
    required String function,
    List<Object?> args = const [],
    required ScriptHost host,
    Duration busyLimit = ScriptRun.busyLimit,
  }) {
    final run = ScriptRun._();
    if (source.length > maxSource) {
      run._fail('The script is too big.');
    } else if (!_name.hasMatch(function)) {
      run._fail('"$function" isn\'t a function name.');
    } else {
      unawaited(run._spawn(source, function, jsonEncode(args), host, busyLimit));
    }
    return run;
  }

  Future<void> _spawn(
    String source,
    String function,
    String args,
    ScriptHost host,
    Duration busyLimit,
  ) async {
    // Host calls not answered yet; while there are any the script is waiting
    // on the app (a prompt, a pause), not computing.
    var outstanding = 0;
    void busy() {
      _busy?.cancel();
      if (outstanding > 0) return;
      _busy = Timer(busyLimit, () => _fail('The script stopped responding, so it was stopped.'));
    }

    _fromWorker.listen((message) {
      if (finished) return;
      _busy?.cancel();
      switch (message) {
        case final SendPort port:
          _toWorker = port;
          busy();
          port.send({'source': source, 'function': function, 'args': args});
        case {'call': final int id, 'op': final String op, 'args': final List<Object?> a}:
          outstanding++;
          // In order, so keystrokes from Promise.all don't interleave.
          _queue = _queue.then((_) async {
            Map<String, Object?> reply;
            try {
              reply = {'settle': id, 'ok': true, 'value': jsonEncode(await host.call(op, a))};
            } on Object catch (e) {
              reply = {'settle': id, 'ok': false, 'value': jsonEncode('$e')};
            }
            if (finished) return;
            outstanding--;
            busy();
            _toWorker?.send(reply);
          });
        case {'done': final String value}:
          _finish(jsonDecode(value));
        case {'error': final String error}:
          _fail(error, workerEnding: true);
      }
    });
    try {
      _isolate = await Isolate.spawn(_worker, _fromWorker.sendPort, debugName: 'script');
      if (_stopped) _isolate!.kill(priority: Isolate.immediate);
    } on Object catch (e) {
      _fail('Couldn\'t start the script: $e');
    }
  }

  /// Stops the run; [result] fails with "Stopped".
  void stop() {
    _stopped = true;
    _fail('Stopped.');
  }

  void _finish(Object? value) {
    if (finished) return;
    _result.complete(value);
    _close(workerEnding: true);
  }

  /// [workerEnding]: the worker reported the failure itself and is shutting
  /// its engine down, so it's left to exit.
  void _fail(String message, {bool workerEnding = false}) {
    if (finished) return;
    _result.completeError(ScriptFailure(message));
    _close(workerEnding: workerEnding);
  }

  void _close({bool workerEnding = false}) {
    _busy?.cancel();
    _fromWorker.close();
    // Killing an isolate while it's inside the engine can crash the whole
    // process, so a worker that has finished disposes of its engine and
    // exits by itself. Only a stopped or stuck one is killed; a stuck engine
    // keeps its thread until the app quits, but nothing waits on it.
    if (!workerEnding) _isolate?.kill(priority: Isolate.immediate);
  }
}

/// Sets up `cb` and takes away what scripts mustn't use. `__cb_send` is the
/// engine's message bridge, captured and then deleted.
const _prelude = r'''
(function () {
  const send = globalThis.sendMessage;
  for (const name of ['sendMessage', 'setTimeout', 'clearTimeout', 'setInterval', 'clearInterval',
                      'fetch', 'XMLHttpRequest', 'WebSocket', 'importScripts', 'require']) {
    try { delete globalThis[name]; } catch (e) {}
    try { if (name in globalThis) globalThis[name] = undefined; } catch (e) {}
  }
  for (const k of Object.keys(globalThis)) {
    if (k.startsWith('__NATIVE_FLUTTER_JS__')) { try { delete globalThis[k]; } catch (e) {} }
  }
  const pending = new Map();
  let next = 1;
  function call(op, args) {
    const id = next++;
    return new Promise((resolve, reject) => {
      pending.set(id, { resolve, reject });
      send('cb', JSON.stringify({ call: id, op, args }));
    });
  }
  function settle(id, ok, value) {
    const p = pending.get(id);
    if (!p) return;
    pending.delete(id);
    if (ok) p.resolve(value); else p.reject(new Error(value));
  }
  function report(key, value) { send('cb', JSON.stringify({ [key]: value })); }
  function start(fn, args) {
    if (typeof fn !== 'function') return report('error', 'The script has no function by that name.');
    Promise.resolve()
      .then(() => fn(...args))
      .then(
        (v) => {
          let out;
          try { out = JSON.stringify(v === undefined ? null : v); } catch (e) { out = 'null'; }
          report('done', out === undefined ? 'null' : out);
        },
        (e) => report('error', String((e && e.message) || e)),
      );
  }
  const str = (v) => String(v);
  const cb = Object.freeze({
    type: (text) => call('type', [str(text)]),
    keys: (...combos) => call('keys', combos.map(str)),
    wait: (ms) => call('wait', [Number(ms)]),
    ducky: (script) => call('ducky', [str(script)]),
    mouse: Object.freeze({
      move: (dx, dy) => call('mouse.move', [Number(dx), Number(dy)]),
      click: (button) => call('mouse.click', [str(button || 'left')]),
      scroll: (dy) => call('mouse.scroll', [Number(dy)]),
    }),
    storage: Object.freeze({
      get: (key) => call('storage.get', [str(key)]),
      set: (key, value) => call('storage.set', [str(key), value === undefined ? null : value]),
      remove: (key) => call('storage.remove', [str(key)]),
    }),
    ask: (prompt, options) => call('ask', [str(prompt), options || {}]),
    choose: (prompt, choices) => call('choose', [str(prompt), Array.from(choices || [], str)]),
    confirm: (prompt) => call('confirm', [str(prompt)]),
    notify: (message) => call('notify', [str(message)]),
    run: (id, args, options) => call('run', [str(id), args || {}, options || {}]),
    shell: (command, options) => call('shell', [str(command), options || {}]),
    report: (report) => call('report', [report || {}]),
    agent: Object.freeze({
      status: () => call('agent.status', []),
      ping: () => call('agent.ping', []),
    }),
  });
  const log = (...a) => send('cb', JSON.stringify({ log: a.map(str).join(' ') }));
  Object.defineProperty(globalThis, 'cb', { value: cb, writable: false, configurable: false });
  Object.defineProperty(globalThis, 'console', {
    value: Object.freeze({ log, info: log, warn: log, error: log }),
    writable: false,
    configurable: false,
  });
  Object.defineProperty(globalThis, '__cbHost', {
    value: Object.freeze({ settle, start }),
    writable: false,
    configurable: false,
  });
})();
''';

/// The isolate: one engine, driven by messages from [ScriptRun].
void _worker(SendPort out) {
  final inbox = ReceivePort();
  final rt = getJavascriptRuntime(xhr: false);
  var ending = false;

  /// Disposes of the engine and ends the isolate, once nothing of it is on
  /// the stack (never from inside one of its callbacks).
  void end() {
    inbox.close();
    rt.dispose();
    Isolate.exit();
  }

  void drain() {
    // QuickJS runs promise jobs here; JavaScriptCore already has.
    for (var i = 0; i < 100000 && !ending && rt.executePendingJob() > 0; i++) {}
    if (ending) end();
  }

  void fail(String message) {
    out.send({'error': message});
    ending = true;
  }

  rt.onMessage('cb', (Object? message) {
    switch (message) {
      case {'call': final int id, 'op': final String op, 'args': final List<Object?> args}:
        out.send({'call': id, 'op': op, 'args': args});
      case {'done': final String value}:
        out.send({'done': value});
        ending = true;
      case {'error': final String error}:
        fail(error);
      case {'log': final String line}:
        debugPrint('[script] $line');
    }
    return null;
  });

  final prelude = rt.evaluate(_prelude);
  if (prelude.isError) {
    fail('The script engine couldn\'t start: ${prelude.stringResult}');
    return end();
  }

  inbox.listen((message) {
    switch (message) {
      case {
        'source': final String source,
        'function': final String function,
        'args': final String args,
      }:
        final loaded = rt.evaluate(source);
        if (loaded.isError) {
          fail('The script has an error: ${loaded.stringResult}');
          return end();
        }
        // [function] was checked to be a plain identifier.
        final started = rt.evaluate(
          '__cbHost.start((typeof $function === "function") ? $function : undefined, $args)',
        );
        if (started.isError) {
          fail('The script has an error: ${started.stringResult}');
          return end();
        }
        drain();
      case {'settle': final int id, 'ok': final bool ok, 'value': final String value}:
        rt.evaluate('__cbHost.settle($id, $ok, $value)');
        drain();
    }
  });
  out.send(inbox.sendPort);
}
