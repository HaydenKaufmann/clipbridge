// cb.agent runs in the JavaScript engine (see dart_test.yaml).
@Tags(['js'])
library;

import 'package:clipbridge/scripts/script_engine.dart';
import 'package:clipbridge/scripts/script_host.dart';
import 'package:clipbridge/store/extension_manifest.dart';
import 'package:flutter_test/flutter_test.dart';

class _Probe implements AgentProbe {
  final Object? fail;
  _Probe({this.fail});

  @override
  Map<String, Object?> status() => {'connected': true, 'agent': true};

  @override
  Future<Map<String, Object?>> ping() async {
    if (fail != null) throw fail!;
    return {
      'ms': 42,
      'version': '0.2.0',
      'os': 'macos',
      'identity': 'clipbridge-agent/0.2.0 macos/aarch64',
    };
  }
}

class _Prompts implements ScriptPrompts {
  @override
  Future<String?> ask(String e, String p, {String placeholder = '', String initial = ''}) async =>
      null;
  @override
  Future<String?> choose(String e, String p, List<String> c) async => null;
  @override
  Future<bool> confirm(String e, String p) async => false;
  @override
  void notify(String e, String m) {}
}

class _Storage implements ScriptStorage {
  @override
  Future<Map<String, Object?>> load(String id) async => {};
  @override
  Future<void> save(String id, Map<String, Object?> v) async {}
}

ExtensionManifest _manifest() => ExtensionManifest.fromJson({
  'id': 'probe',
  'page': {'title': 'P', 'sections': <Object>[]},
});

Future<Object?> runScript(String source, String fn, AgentProbe? probe) => ScriptRun.start(
  source: source,
  function: fn,
  host: ExtensionScriptHost(
    extension: _manifest(),
    sendInput: (_) async {},
    prompts: _Prompts(),
    storage: _Storage(),
    agent: probe,
  ),
).result;

void main() {
  group('cb.agent', () {
    test('status and ping reach the probe, with no permission needed', () async {
      expect(
        await runScript('async function f() { return await cb.agent.status(); }', 'f', _Probe()),
        {'connected': true, 'agent': true},
      );
      expect(
        await runScript(
          'async function f() { const p = await cb.agent.ping(); return p.ms + " " + p.os; }',
          'f',
          _Probe(),
        ),
        '42 macos',
      );
    });

    test('a failed ping rejects with its message; no probe means not connected', () async {
      expect(
        await runScript(
          'async function f() { try { await cb.agent.ping(); } catch (e) { return e.message; } }',
          'f',
          _Probe(fail: const ScriptDenied('The agent isn\'t running on the computer.')),
        ),
        'The agent isn\'t running on the computer.',
      );
      expect(await runScript('async function f() { return await cb.agent.status(); }', 'f', null), {
        'connected': false,
        'agent': false,
      });
    });
  });
}
