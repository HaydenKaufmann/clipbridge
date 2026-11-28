// Runs extension scripts in the JavaScript engine (see dart_test.yaml).
@Tags(['js'])
library;

import 'dart:async';

import 'package:clipbridge/scripts/script_engine.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records calls and answers from [answers] (op → value or function).
class FakeHost implements ScriptHost {
  final calls = <String>[];
  final Map<String, Object? Function(List<Object?>)> answers;
  FakeHost([this.answers = const {}]);

  @override
  Future<Object?> call(String op, List<Object?> args) async {
    calls.add('$op ${args.join(',')}'.trim());
    final a = answers[op];
    return a == null ? null : a(args);
  }
}

Future<Object?> run(String source, String fn, {ScriptHost? host, List<Object?> args = const []}) =>
    ScriptRun.start(source: source, function: fn, args: args, host: host ?? FakeHost()).result;

Matcher fails(Pattern message) =>
    throwsA(isA<ScriptFailure>().having((f) => f.message, 'message', contains(message)));

void main() {
  test('calls a function with arguments and returns its result', () async {
    expect(await run('function add(a, b) { return a + b; }', 'add', args: [2, 3]), 5);
    expect(await run('const f = async () => ({ok: [1, "x"]});', 'f'), {
      'ok': [1, 'x'],
    });
    expect(await run('function f() {}', 'f'), isNull);
  });

  test('cb calls reach the host in order and get answers', () async {
    final host = FakeHost({'storage.get': (a) => 'v-${a[0]}', 'confirm': (_) => true});
    final out = await run(
      '''
      async function go(word) {
        await cb.type(word);
        await cb.keys('cmd+space', 'return');
        await Promise.all([cb.mouse.move(3, -4), cb.mouse.click(), cb.wait(10)]);
        const v = await cb.storage.get('k');
        const yes = await cb.confirm('sure?');
        return [v, yes];
      }''',
      'go',
      host: host,
      args: ['hi'],
    );
    expect(out, ['v-k', true]);
    expect(host.calls, [
      'type hi',
      'keys cmd+space,return',
      'mouse.move 3,-4',
      'mouse.click left',
      'wait 10',
      'storage.get k',
      'confirm sure?',
    ]);
  });

  test('a refused call rejects in the script, which can catch it', () async {
    final host = FakeHost({'type': (_) => throw const ScriptDenied('No typing.')});
    expect(
      await run(
        'async function f() { try { await cb.type("x"); } catch (e) { return e.message; } }',
        'f',
        host: host,
      ),
      'No typing.',
    );
    await expectLater(
      run('async function f() { await cb.type("x"); }', 'f', host: host),
      fails('No typing.'),
    );
  });

  test('no network, timers or bridge; cb and console are frozen', () async {
    expect(
      await run('''function f() {
          return [typeof fetch, typeof XMLHttpRequest, typeof WebSocket, typeof setTimeout,
                  typeof sendMessage, typeof require, Object.isFrozen(cb), Object.isFrozen(cb.storage)];
        }''', 'f'),
      ['undefined', 'undefined', 'undefined', 'undefined', 'undefined', 'undefined', true, true],
    );
    expect(
      await run(
        'function f() { "use strict"; try { cb.type = 1; } catch (e) { return "no"; } return "yes"; }',
        'f',
      ),
      'no',
    );
  });

  test('errors say what went wrong', () async {
    await expectLater(run('function f( {', 'f'), fails('has an error'));
    await expectLater(run('function g() {}', 'f'), fails('no function by that name'));
    await expectLater(run('function f() { throw new Error("boom"); }', 'f'), fails('boom'));
    await expectLater(run('function f() {}', 'f(); evil'), fails('isn\'t a function name'));
    await expectLater(run('x' * (ScriptRun.maxSource + 1), 'f'), fails('too big'));
  });

  test('an endless loop is abandoned, and the next run still works', () async {
    final stuck = ScriptRun.start(
      source: 'function f() { while (true) {} }',
      function: 'f',
      host: FakeHost(),
      busyLimit: const Duration(milliseconds: 500),
    );
    await expectLater(stuck.result, fails('stopped responding'));
    expect(await run('function f() { return 1; }', 'f'), 1);
  });

  test('a promise that never settles is abandoned too', () async {
    final run = ScriptRun.start(
      source: 'async function f() { await new Promise(() => {}); }',
      function: 'f',
      host: FakeHost(),
      busyLimit: const Duration(milliseconds: 300),
    );
    await expectLater(run.result, fails('stopped responding'));
  });

  test('waiting on the host is not being stuck', () async {
    final host = _SlowHost(const Duration(milliseconds: 600));
    final out = await ScriptRun.start(
      source: 'async function f() { await Promise.all([cb.wait(1), cb.wait(2)]); return "ok"; }',
      function: 'f',
      host: host,
      busyLimit: const Duration(milliseconds: 300),
    ).result;
    expect(out, 'ok');
  });

  test('stop ends a run and the host hears no more', () async {
    final gate = Completer<void>();
    final host = FakeHost({
      'ask': (_) {
        gate.complete();
        return 'x';
      },
    });
    final r = ScriptRun.start(
      source: 'async function f() { await cb.ask("q"); await cb.type("after"); }',
      function: 'f',
      host: host,
    );
    await gate.future;
    r.stop();
    await expectLater(r.result, fails('Stopped'));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(host.calls, ['ask q,{}']);
  });
}

class _SlowHost implements ScriptHost {
  final Duration delay;
  _SlowHost(this.delay);

  @override
  Future<Object?> call(String op, List<Object?> args) => Future.delayed(delay);
}
