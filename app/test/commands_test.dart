import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/ai/artifacts.dart';
import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/commands/command_outputs.dart';
import 'package:clipbridge/commands/command_runner.dart';
import 'package:clipbridge/commands/output_view.dart';
import 'package:clipbridge/scripts/script_engine.dart';
import 'package:clipbridge/scripts/script_host.dart';
import 'package:clipbridge/scripts/script_runner.dart';
import 'package:clipbridge/store/extension_manifest.dart';
import 'package:clipbridge/theme/cb_theme.dart';

/// A computer whose agent answers from [agent], and whose terminal "screen"
/// the clipboard returns.
class FakeComputer implements ComputerLink {
  final Map<String, Object?> Function(Map<String, Object?> request)? agent;
  final requests = <Map<String, Object?>>[];
  final typed = <String>[];
  String? Function(int copies)? screen;
  var copies = 0;

  FakeComputer({this.agent, this.screen});

  @override
  Future<Map<String, Object?>> agentRun(Map<String, Object?> request) async {
    requests.add(request);
    final a = agent;
    if (a == null) {
      throw ClipBridgeWriteException.code(ClipBridgeWriteException.transferFailed);
    }
    return a(request);
  }

  @override
  Future<void> sendInput(Uint8List ops) async => typed.add(latin1.decode(ops, allowInvalid: true));

  @override
  Future<String?> readClipboard() async => screen?.call(++copies);
}

Future<void> noPause(Duration _) async {}

/// An agent with the shell on that runs one job printing [chunks], then exits with [exit].
Map<String, Object?> Function(Map<String, Object?>) agentRunning(
  List<String> chunks, {
  int exit = 0,
  bool shell = true,
}) {
  var read = 0;
  return (r) => switch (r['op']) {
    'status' => {'ok': true, 'shell': shell, 'os': 'macos'},
    'start' => {'ok': true, 'job': 'j1'},
    'stop' => {'ok': true},
    'read' => () {
      final i = read++;
      final last = i >= chunks.length - 1;
      return {
        'ok': true,
        'out': i < chunks.length ? chunks[i] : '',
        'next': chunks.take(i + 1).join().length,
        'done': last,
        'exit': last ? exit : null,
        'secs': 1.5,
      };
    }(),
    _ => {'ok': false, 'error': 'bad-request'},
  };
}

void main() {
  group('the agent', () {
    test('says why it can\'t run commands, and whether typing them could work', () async {
      Future<CommandUnavailable> why(ComputerLink c) async {
        try {
          await CommandRunner(c, pause: noPause).agentShell();
        } on CommandUnavailable catch (e) {
          return e;
        }
        fail('expected it to be unavailable');
      }

      final off = await why(FakeComputer(agent: agentRunning([], shell: false)));
      expect(off.message, contains('shell enable'));
      expect(off.canType, true);
      final old = await why(FakeComputer());
      expect(old.message, contains('too old'));
      expect(old.canType, true);
      final none = await why(
        _Throwing(ClipBridgeWriteException.code(ClipBridgeWriteException.needsAgent)),
      );
      expect(none.message, contains('isn\'t running'));
      expect(none.canType, false);
      expect(
        (await CommandRunner(
          FakeComputer(agent: agentRunning([])),
          pause: noPause,
        ).agentShell()).os,
        'macos',
      );
    });

    test('runs a job, streaming its output, and reports the exit code', () async {
      final c = FakeComputer(agent: agentRunning(['one\n', 'two\n', 'three\n'], exit: 2));
      final seen = <String>[];
      final r = await CommandRunner(
        c,
        pause: noPause,
      ).runOnAgent('make test', cwd: '~/code', onOutput: seen.add);
      expect(seen, ['one\n', 'two\n', 'three\n']);
      expect((r.output, r.exit, r.ok, r.mode), ('one\ntwo\nthree\n', 2, false, RunMode.agent));
      expect(c.requests.first, {
        'op': 'start',
        'cmd': 'make test',
        'cwd': '~/code',
        'timeout': 300,
      });
      expect(c.requests.where((q) => q['op'] == 'read').map((q) => q['from']), [0, 4, 8]);
    });

    test('rides out a few dropped replies', () async {
      var drops = 2;
      final agent = agentRunning(['ok']);
      final c = FakeComputer(
        agent: (r) {
          if (r['op'] == 'read' && drops-- > 0) {
            throw ClipBridgeWriteException.code(ClipBridgeWriteException.transferFailed);
          }
          return agent(r);
        },
      );
      final r = await CommandRunner(c, pause: noPause).runOnAgent('x', onOutput: (_) {});
      expect(r.output, 'ok');
    });

    test('stopping sends stop to the agent, once', () async {
      final stop = StopSignal();
      var reads = 0;
      final c = FakeComputer(
        agent: (r) => switch (r['op']) {
          'start' => {'ok': true, 'job': 'j9'},
          'stop' => {'ok': true},
          _ => () {
            if (++reads == 2) stop.stop();
            return {'ok': true, 'out': '', 'next': 0, 'done': reads > 3, 'exit': null};
          }(),
        },
      );
      final r = await CommandRunner(
        c,
        pause: noPause,
      ).runOnAgent('sleep 9', onOutput: (_) {}, stop: stop);
      stop.stop();
      expect(c.requests.where((q) => q['op'] == 'stop'), [
        {'op': 'stop', 'job': 'j9'},
      ]);
      expect((r.stopped, r.ok), (true, false));
    });
  });

  group('placeholders', () {
    const spec = CommandSpec(id: 'log', title: 'Log', run: 'git -C {repo} log -n {count}');

    test('are quoted, so a value can\'t add a command', () {
      expect(
        fillCommand(spec, {'repo': "~/a b'; rm -rf ~", 'count': 3}, powershell: false),
        r"git -C '~/a b'\''; rm -rf ~' log -n '3'",
      );
      expect(
        fillCommand(spec, {'repo': "it's", 'count': 1}, powershell: true),
        "git -C 'it''s' log -n '1'",
      );
    });

    test('a missing value is refused', () {
      expect(
        () => fillCommand(spec, {'repo': 'x'}, powershell: false),
        throwsA(isA<ScriptDenied>().having((e) => e.message, 'message', contains('{count}'))),
      );
    });
  });

  group('typed fallback', () {
    test('the typed line never contains its own markers', () {
      for (final ps in [false, true]) {
        final line = CommandRunner.typedLine(
          'npm test',
          mark: 'cbX',
          shell: ShellInfo.forOs(ps ? 'windows' : 'macos'),
          cwd: '~/code/web',
        );
        expect(line, contains('npm test'));
        expect(line, isNot(contains('cbX-S')));
        expect(line, isNot(contains('cbX-E')));
      }
    });

    test('types it, copies the terminal until the end marker, and reads the exit code', () async {
      late FakeComputer c;
      c = FakeComputer(
        agent: (_) => {'ok': true},
        screen: (n) {
          final mark = RegExp(r'(cb\w+) -S').firstMatch(c.typed.first)!.group(1)!;
          final prompt = 'user@mac ~ % ${c.typed.first}\n';
          return n < 2
              ? '$prompt$mark-S\nbuilding…\n'
              : '$prompt$mark-S\nbuilding…\n3 passed\n$mark-E 0\nuser@mac ~ % ';
        },
      );
      final seen = <String>[];
      final r = await CommandRunner(
        c,
        pause: noPause,
      ).runTyped('npm test', shell: ShellInfo.forOs('macos'), onOutput: seen.add);
      expect((r.output, r.exit, r.mode), ('building…\n3 passed', 0, RunMode.typed));
      expect(seen.join(), 'building…\n3 passed');
    });

    test('times out with ctrl+c', () async {
      final c = FakeComputer(screen: (_) => 'nothing yet');
      final r = await CommandRunner(
        c,
        pause: noPause,
      ).runTyped('sleep 99', shell: ShellInfo.forOs('linux'), timeout: 0, onOutput: (_) {});
      expect((r.timedOut, r.ok), (true, false));
    });
  });

  group('reports', () {
    test('are read defensively and turn into text for the chat', () {
      final r = RunReport.fromJson({
        'title': 'Tests',
        'status': 'nonsense',
        'summary': 'x' * 5000,
        'sections': [
          {
            'title': 'Failures',
            'lines': ['a', 7],
            'kv': {'passed': 3},
            'table': {
              'columns': ['file', 'line'],
              'rows': [
                ['a.js', 3, 'extra'],
                'not a row',
              ],
            },
          },
          'not a section',
        ],
      });
      expect(r.status, 'info');
      expect(r.summary.length, 1000);
      expect(r.sections.single.lines, ['a', '7']);
      expect(r.sections.single.rows, [
        ['a.js', '3'],
      ]);
      expect(RunReport.looksLike({'title': 'x', 'summary': 'y'}), isTrue);
      expect(RunReport.looksLike('text'), isFalse);

      final e = OutputEntry(
        id: 1,
        title: 'Run tests',
        command: 'npm test',
        mode: RunMode.agent,
        started: DateTime(2026),
        status: RunStatus.failed,
        exit: 1,
        output: 'y' * 5000 + 'END',
        report: r,
      );
      final text = e.toChatText();
      expect(text, contains('failed (exit code 1) (agent)'));
      expect(text, contains('Command: npm test'));
      expect(text, contains('passed: 3'));
      expect(text, contains('Output (last 4 KB)'));
      expect(text, contains('END'));
    });

    test('outputs keep the last five runs, and a report goes on the run it follows', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final o = c.read(commandOutputsProvider.notifier);
      for (var i = 0; i < 7; i++) {
        o.start('ai.x', title: 'run $i');
      }
      expect(o.of('ai.x').map((e) => e.title), ['run 6', 'run 5', 'run 4', 'run 3', 'run 2']);
      final id = o.of('ai.x').first.id;
      o.append('ai.x', id, 'hi');
      o.finish(
        'ai.x',
        id,
        const CommandResult(mode: RunMode.agent, exit: 0, output: 'hi', secs: 1),
      );
      expect(o.report('ai.x', const RunReport(title: 'R'), entryId: id), id);
      expect(o.of('ai.x').first.report?.title, 'R');
      expect(o.of('ai.x').first.status, RunStatus.ok);
      final alone = o.report('ai.x', const RunReport(title: 'Alone', status: 'error'));
      expect(o.of('ai.x').first.id, alone);
      expect(o.of('ai.x').first.failed, isTrue);
    });
  });

  group('the Output block', () {
    Future<ProviderContainer> show(WidgetTester tester, String appId) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final c = ProviderContainer();
      addTearDown(c.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            theme: CbTheme.light(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: OutputBlock(appId: appId, appName: 'Dev'),
              ),
            ),
          ),
        ),
      );
      return c;
    }

    testWidgets('waits for a run, then shows the report, with raw output a tap away', (
      tester,
    ) async {
      final c = await show(tester, 'ai.dev');
      expect(find.textContaining('Results show here'), findsOneWidget);
      final o = c.read(commandOutputsProvider.notifier);
      final id = o.start('ai.dev', title: 'Run tests', command: 'npm test', mode: RunMode.agent);
      o.append('ai.dev', id, 'raw line\n');
      await tester.pump();
      expect(find.text('RUNNING'), findsOneWidget);
      expect(find.textContaining('raw line'), findsOneWidget, reason: 'no report yet: raw shows');

      o.finish(
        'ai.dev',
        id,
        const CommandResult(mode: RunMode.agent, exit: 1, output: 'raw line\n', secs: 2),
      );
      o.report(
        'ai.dev',
        const RunReport(
          title: 'Tests',
          status: 'error',
          summary: '1 failed',
          sections: [
            ReportSection(title: 'Failed', lines: ['login.test.js']),
          ],
        ),
        entryId: id,
      );
      await tester.pump();
      expect(find.text('FAILED · EXIT 1'), findsOneWidget);
      expect(find.text('1 failed'), findsOneWidget);
      expect(find.text('login.test.js'), findsOneWidget);
      expect(find.textContaining('raw line'), findsNothing, reason: 'behind RAW OUTPUT now');
      expect(find.widgetWithText(FilledButton, 'SEND TO CHAT'), findsOneWidget, reason: 'failed');

      await tester.tap(find.text('raw output'));
      await tester.pump();
      expect(find.textContaining('raw line'), findsOneWidget);
    });

    testWidgets('only AI-made apps offer Send to chat; it\'s plain when the run went fine', (
      tester,
    ) async {
      final c = await show(tester, 'shortcut-deck');
      final o = c.read(commandOutputsProvider.notifier);
      final id = o.start('shortcut-deck', title: 'X', command: 'ls', mode: RunMode.typed);
      o.finish(
        'shortcut-deck',
        id,
        const CommandResult(mode: RunMode.typed, exit: 0, output: 'a', secs: 1),
      );
      await tester.pump();
      expect(find.textContaining(RegExp('send to chat', caseSensitive: false)), findsNothing);
      expect(find.textContaining('less reliable'), findsOneWidget);

      final c2 = await show(tester, 'ai.ok');
      final o2 = c2.read(commandOutputsProvider.notifier);
      final id2 = o2.start('ai.ok', title: 'X', command: 'ls', mode: RunMode.agent);
      o2.finish(
        'ai.ok',
        id2,
        const CommandResult(mode: RunMode.agent, exit: 0, output: 'a', secs: 1),
      );
      await tester.pump();
      expect(find.widgetWithText(OutlinedButton, 'send to chat'), findsOneWidget);
    });
  });

  group('manifests', () {
    Map<String, Object?> manifest({
      List<Object?> commands = const [],
      String? script,
      bool output = true,
    }) => {
      'id': 'ai.dev',
      'name': 'Dev',
      'version': '1.0.0',
      'author': 'Made with AI',
      'summary': 's',
      'page': {
        'title': 'DEV',
        'sections': [
          {
            'id': 's',
            'type': 'grid',
            'blocks': [
              if (output) {'id': 'o', 'module': 'output'},
            ],
          },
        ],
      },
      'commands': commands,
      'script': ?script,
      'widgets': [
        {
          'id': 'row',
          'name': 'Row',
          'sizes': ['4x1'],
          'blocks': [
            {
              'id': 'w-note',
              'module': 'note',
              'settings': {'text': 'Hi'},
            },
          ],
        },
      ],
    };

    test('commands round-trip and ask for permission to run commands', () {
      final m = ExtensionManifest.fromJson(
        manifest(
          commands: [
            {'id': 'status', 'title': 'Git status', 'run': 'git status', 'timeout': 99999},
          ],
        ),
      );
      expect(m.command('status')?.timeout, 3600);
      expect(m.permissions, contains(ExtensionPermission.runCommands));
      expect(ExtensionManifest.fromJson(m.toJson()).commands.single.run, 'git status');
      expect(
        ExtensionManifest.fromJson(manifest()).permissions,
        isNot(contains(ExtensionPermission.runCommands)),
      );
    });

    test('the checks catch duplicate and empty commands', () async {
      final check = await checkExtension(
        jsonEncode(
          manifest(
            commands: [
              {'id': 'a', 'title': 'A', 'run': 'ls'},
              {'id': 'a', 'title': 'A2', 'run': ' '},
            ],
          ),
        ),
      );
      expect(check.problems, ['command "a": duplicate id', 'command "a": "run" is empty']);
    });
  });

  group('cb.run, cb.shell and cb.report', () {
    final m = ExtensionManifest.fromJson({
      'id': 'ai.dev',
      'name': 'Dev',
      'version': '1.0.0',
      'author': 'Made with AI',
      'summary': 's',
      'page': {'title': 'DEV', 'sections': <Object?>[]},
      'commands': [
        {'id': 'status', 'title': 'Status', 'run': 'git status'},
      ],
    });

    ExtensionScriptHost host(_Commands commands, _Prompts prompts, {ExtensionManifest? ext}) =>
        ExtensionScriptHost(
          extension: ext ?? m,
          sendInput: (_) async {},
          prompts: prompts,
          storage: _Storage(),
          commands: commands,
        );

    test('run listed commands; anything else is refused or asked about', () async {
      final commands = _Commands();
      final prompts = _Prompts(allow: false);
      final h = host(commands, prompts);
      expect(await h.call('run', ['status', <String, Object?>{}, <String, Object?>{}]), {
        'ok': true,
      });
      expect(commands.ran.single, 'status');
      await expectLater(
        h.call('run', ['deploy']),
        throwsA(isA<ScriptDenied>().having((e) => e.message, 'm', contains('no command "deploy"'))),
      );
      await expectLater(
        h.call('shell', ['rm -rf ~']),
        throwsA(isA<ScriptDenied>().having((e) => e.message, 'm', contains('didn\'t allow'))),
      );
      expect(prompts.asked.single, contains('rm -rf ~'));
      expect(commands.ran, ['status'], reason: 'not run');

      final yes = _Prompts(allow: true);
      await host(commands, yes).call('shell', ['ls -la']);
      expect(commands.ran.last, 'ls -la');
      await h.call('report', [
        {'title': 'Hi'},
      ]);
      expect(commands.reports.single['title'], 'Hi');
    });

    test('an app that listed no commands can\'t run any', () async {
      final none = ExtensionManifest.fromJson({...m.toJson(), 'commands': <Object?>[]});
      await expectLater(
        host(_Commands(), _Prompts(allow: true), ext: none).call('shell', ['ls']),
        throwsA(isA<ScriptDenied>().having((e) => e.message, 'm', contains('run commands'))),
      );
    });

    test('in the app, the agent runs it; without the shell it offers typing, once asked', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final prompts = _Prompts(allow: false);
      final app = AppCommandHost(
        container: c,
        extension: m,
        prompts: prompts,
        link: FakeComputer(agent: agentRunning(['hi\n'])),
      );
      final r = await app.run(spec: m.commands.single);
      expect((r['ok'], r['output'], r['mode']), (true, 'hi\n', 'agent'));
      expect(c.read(commandOutputsProvider)['ai.dev']!.single.status, RunStatus.ok);

      final off = AppCommandHost(
        container: c,
        extension: m,
        prompts: prompts,
        link: FakeComputer(agent: agentRunning([], shell: false)),
      );
      final r2 = await off.run(spec: m.commands.single);
      expect(r2['ok'], false);
      expect(prompts.asked.single, contains('much less reliable'));
      expect(c.read(commandOutputsProvider)['ai.dev']!.first.error, contains('shell enable'));
    });
  });
}

class _Throwing implements ComputerLink {
  final Object error;
  _Throwing(this.error);

  @override
  Future<Map<String, Object?>> agentRun(Map<String, Object?> request) async => throw error;
  @override
  Future<String?> readClipboard() async => null;
  @override
  Future<void> sendInput(Uint8List ops) async {}
}

class _Commands implements CommandHost {
  final ran = <String>[];
  final reports = <Map<Object?, Object?>>[];

  @override
  Future<Map<String, Object?>> run({
    CommandSpec? spec,
    String? text,
    Map<String, Object?> args = const {},
    String mode = 'auto',
  }) async {
    ran.add(spec?.id ?? text!);
    return {'ok': true};
  }

  @override
  void report(Map<Object?, Object?> report) => reports.add(report);
}

class _Prompts implements ScriptPrompts {
  final bool allow;
  final asked = <String>[];
  _Prompts({required this.allow});

  @override
  Future<String?> ask(String e, String p, {String placeholder = '', String initial = ''}) async =>
      null;
  @override
  Future<String?> choose(String e, String p, List<String> choices) async => choices.first;
  @override
  Future<bool> confirm(String e, String p) async {
    asked.add(p);
    return allow;
  }

  @override
  void notify(String e, String m) {}
}

class _Storage implements ScriptStorage {
  final values = <String, Map<String, Object?>>{};
  @override
  Future<Map<String, Object?>> load(String id) async => values[id] ?? {};
  @override
  Future<void> save(String id, Map<String, Object?> v) async => values[id] = v;
}
