// Runs extension scripts in the JavaScript engine (see dart_test.yaml).
@Tags(['js'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:clipbridge/library/macro_step.dart';
import 'package:clipbridge/remote/input_ops.dart';
import 'package:clipbridge/scripts/script_engine.dart';
import 'package:clipbridge/scripts/script_host.dart';
import 'package:clipbridge/scripts/script_runner.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/store/extension_manifest.dart';
import 'package:clipbridge/store/extension_store.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/welcome/welcome.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/block_page.dart';
import 'package:clipbridge/workspace/button_action.dart';
import 'package:clipbridge/workspace/modules/action_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/layouts.dart';

ExtensionManifest manifest({
  String? script,
  List<String> permissions = const [],
  List<Map<String, Object?>> buttons = const [],
}) => ExtensionManifest.fromJson({
  'id': 'demo',
  'name': 'Demo',
  'version': '1.0.0',
  'author': 'Test',
  'summary': 'A demo.',
  'permissions': permissions,
  'page': {
    'title': 'DEMO',
    'sections': [
      {
        'id': 'g',
        'type': 'grid',
        'blocks': [
          for (final (i, action) in buttons.indexed)
            {
              'id': 'b$i',
              'module': 'action_button',
              'span': 4,
              'settings': {'action': action, 'label': 'Button $i'},
            },
        ],
      },
    ],
  },
  'script': ?script,
});

class _Prompts implements ScriptPrompts {
  final log = <String>[];

  @override
  Future<String?> ask(
    String extension,
    String prompt, {
    String placeholder = '',
    String initial = '',
  }) async {
    log.add('ask $extension: $prompt [$placeholder|$initial]');
    return 'typed';
  }

  @override
  Future<String?> choose(String extension, String prompt, List<String> choices) async {
    log.add('choose $prompt ${choices.join('/')}');
    return choices.last;
  }

  @override
  Future<bool> confirm(String extension, String prompt) async {
    log.add('confirm $prompt');
    return false;
  }

  @override
  void notify(String extension, String message) => log.add('notify $message');
}

class _Storage implements ScriptStorage {
  final saved = <String, Map<String, Object?>>{};

  @override
  Future<Map<String, Object?>> load(String id) async => {...?saved[id]};

  @override
  Future<void> save(String id, Map<String, Object?> values) async => saved[id] = values;
}

void main() {
  group('the host', () {
    late List<Uint8List> sent;
    late List<Duration> paused;
    late _Prompts prompts;
    late _Storage storage;
    bool connected = true;

    ExtensionScriptHost host(ExtensionManifest m) {
      sent = [];
      paused = [];
      prompts = _Prompts();
      storage = _Storage();
      connected = true;
      return ExtensionScriptHost(
        extension: m,
        sendInput: (ops) async {
          if (!connected) throw StateError('no');
          sent.add(ops);
        },
        prompts: prompts,
        storage: storage,
        pause: (d) async => paused.add(d),
      );
    }

    Uint8List ops(void Function(InputBatch) build) {
      final b = InputBatch();
      build(b);
      return b.take();
    }

    Matcher denied(Pattern message) =>
        throwsA(isA<ScriptDenied>().having((d) => d.message, 'message', contains(message)));

    test('types, presses keys and uses the mouse when the script shows it does', () async {
      final h = host(manifest(script: 'cb.type(); cb.keys(); cb.mouse.move();'));
      await h.call('type', ['hello']);
      await h.call('keys', ['cmd+shift+4', 'return']);
      await h.call('mouse.move', [5, -3]);
      await h.call('mouse.click', ['right']);
      await h.call('mouse.scroll', [3]);
      expect(sent, [
        ops((b) => b.text('hello')),
        ops(
          (b) => b
            ..char('4', mods: HidMod.gui | HidMod.shift)
            ..key(HidKey.enter),
        ),
        ops((b) => b.mouse(dx: 5, dy: -3)),
        ops(
          (b) => b
            ..mouse(buttons: MouseButton.right)
            ..mouse(),
        ),
        ops((b) => b.mouse(wheel: -3)),
      ]);
    });

    test('refuses what the extension didn\'t ask for', () async {
      final h = host(manifest(script: '// nothing'));
      await expectLater(h.call('type', ['x']), denied('permission to type text'));
      await expectLater(h.call('keys', ['a']), denied('permission to press keys'));
      await expectLater(h.call('mouse.click', ['left']), denied('use the mouse'));
      await expectLater(h.call('ducky', ['STRING x']), denied('run DuckyScript'));
      expect(sent, isEmpty);
      // Declared works too.
      final declared = host(manifest(script: '//', permissions: ['typeText']));
      await declared.call('type', ['x']);
      expect(sent, hasLength(1));
    });

    test('checks arguments and limits', () async {
      final h = host(manifest(script: 'cb.type cb.keys cb.mouse'));
      await expectLater(h.call('type', [3]), denied('needs text'));
      await expectLater(h.call('type', ['x' * 4001]), denied('at most 4000'));
      await expectLater(h.call('keys', []), denied('1 to 32'));
      await expectLater(h.call('keys', ['hyper+a']), denied('isn\'t a modifier'));
      await expectLater(h.call('keys', ['cmd+banana']), denied('isn\'t a key'));
      await expectLater(h.call('mouse.click', ['side']), denied('left, right or middle'));
      await expectLater(h.call('mouse.move', [double.nan, 1]), denied('needs a number'));
      await expectLater(h.call('fetch', ['x']), denied('cb.fetch isn\'t available'));
      await h.call('wait', [60000]);
      expect(paused, [ExtensionScriptHost.maxWait]);
    });

    test('says when there is no dongle', () async {
      final h = host(manifest(script: 'cb.type'));
      connected = false;
      await expectLater(h.call('type', ['x']), denied('Not connected'));
    });

    test('key combinations', () {
      KeyStep k(String c) => ExtensionScriptHost.parseCombo(c);
      expect(k('ctrl+c'), const KeyStep('c', mods: HidMod.ctrl));
      expect(k('Command+Option+Esc'), const KeyStep('esc', mods: HidMod.gui | HidMod.alt));
      expect(k('enter'), const KeyStep('return'));
      expect(k('F5'), const KeyStep('f5'));
      expect(k('cmd+space'), const KeyStep('space', mods: HidMod.gui));
      expect(k('cmd++'), const KeyStep('+', mods: HidMod.gui));
      expect(k('+'), const KeyStep('+'));
      expect(k('ArrowLeft'), const KeyStep('left'));
    });

    test('plays DuckyScript with its delays', () async {
      final h = host(manifest(script: 'cb.ducky'));
      await h.call('ducky', ['STRING hi\nDELAY 200\nENTER']);
      expect(sent, [ops((b) => b.text('hi')), ops((b) => b.key(HidKey.enter))]);
      expect(paused, [const Duration(milliseconds: 200)]);
      await expectLater(h.call('ducky', ['ATTACKMODE HID']), denied('DuckyScript'));
    });

    test('DuckyScript media keys need a dongle that understands them', () async {
      final m = manifest(script: 'cb.ducky');
      final old = ExtensionScriptHost(
        extension: m,
        sendInput: (ops) async => sent.add(ops),
        prompts: _Prompts(),
        storage: _Storage(),
        canSendMediaKeys: () => false,
      );
      sent = [];
      await expectLater(old.call('ducky', ['MEDIA_PLAYPAUSE']), denied('media keys'));
      expect(sent, isEmpty, reason: 'nothing half-sent');

      final h = host(m);
      await h.call('ducky', ['MEDIA_PLAYPAUSE']);
      expect(sent, hasLength(1));
    });

    test('storage is per extension, persists and has a limit', () async {
      final h = host(manifest(script: ''));
      expect(await h.call('storage.get', ['k']), isNull);
      await h.call('storage.set', [
        'k',
        {'a': 1},
      ]);
      expect(await h.call('storage.get', ['k']), {'a': 1});
      expect(storage.saved['demo'], {
        'k': {'a': 1},
      });
      await h.call('storage.remove', ['k']);
      expect(storage.saved['demo'], isEmpty);
      await expectLater(h.call('storage.set', ['big', 'x' * 70000]), denied('full'));
    });

    test('prompts carry the extension\'s name and answers come back', () async {
      final h = host(manifest(script: ''));
      expect(
        await h.call('ask', [
          'Name?',
          {'placeholder': 'p', 'initial': 'i'},
        ]),
        'typed',
      );
      expect(
        await h.call('choose', [
          'Which?',
          ['a', 'b'],
        ]),
        'b',
      );
      expect(await h.call('confirm', ['Sure?']), isFalse);
      await h.call('notify', ['Done']);
      await expectLater(h.call('choose', ['Which?', <String>[]]), denied('1 to 50'));
      expect(prompts.log, [
        'ask Demo: Name? [p|i]',
        'choose Which? a/b',
        'confirm Sure?',
        'notify Done',
      ]);
    });
  });

  group('manifests', () {
    test('a script\'s permissions come from the cb methods it uses', () {
      expect(
        manifest(script: 'async function f() { await cb . keys("a"); await cb.mouse.click(); }')
            .permissions,
        {ExtensionPermission.runScript, ExtensionPermission.pressKeys, ExtensionPermission.mouse},
      );
      expect(manifest(script: 'const typed = 1; // cbtype').permissions, {
        ExtensionPermission.runScript,
      });
      expect(manifest().permissions, isEmpty);
    });

    test('the script action round-trips', () {
      final a = ButtonAction.fromJson({
        'type': 'script',
        'call': 'next',
        'args': [1, 'x'],
      });
      expect(a, isA<RunScript>().having((r) => r.call, 'call', 'next'));
      expect(a.toJson(), {
        'type': 'script',
        'call': 'next',
        'args': [1, 'x'],
      });
      expect(const RunScript('go').toJson(), {'type': 'script', 'call': 'go'});
      expect(ButtonAction.fromJson({'type': 'script'}), isA<UnknownAction>());
    });
  });

  group('a script button', () {
    late _Dongle dongle;

    Future<void> pump(WidgetTester tester, ExtensionManifest m, {bool ready = true}) async {
      SharedPreferences.setMockInitialValues({
        Walkthrough.seenKey: true,
        WelcomeController.seenKey: true,
        HintsSeen.prefsKey: Hints.all,
        InstalledExtensions.prefsKey: jsonEncode([m.toJson()]),
      });
      dongle = _Dongle(ready: ready);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [dongleProvider.overrideWith(() => dongle), activeLayout(standardLayout())],
          child: MaterialApp(
            theme: CbTheme.light(),
            home: Scaffold(body: BlockPage(page: m.page)),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    /// Lets the script's isolate run, then draws what it did.
    Future<void> settle(WidgetTester tester, [int ms = 1500]) async {
      for (var i = 0; i < ms ~/ 50; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        // Moves the test clock too, so sheets animate.
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('runs its function, which types on the computer and reports back', (tester) async {
      await pump(
        tester,
        manifest(
          script: 'async function hello(name) { await cb.type("hi " + name); return "Said hi"; }',
          buttons: [
            {
              'type': 'script',
              'call': 'hello',
              'args': ['you'],
            },
          ],
        ),
      );
      await tester.tap(find.byType(ActionButtonBlock));
      await settle(tester);
      expect(dongle.sent, [(InputBatch()..text('hi you')).take()]);
      expect(find.text('Said hi'), findsOneWidget);
    });

    testWidgets('asks with a sheet headed by the extension\'s name', (tester) async {
      await pump(
        tester,
        manifest(
          script: 'async function go() { const n = await cb.ask("Your name?"); if (n) await cb.type(n); }',
          buttons: [
            {'type': 'script', 'call': 'go'},
          ],
        ),
      );
      await tester.tap(find.byType(ActionButtonBlock));
      await settle(tester, 800);
      expect(find.text('DEMO ASKS'), findsOneWidget);
      expect(find.text('Your name?'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Ada');
      await tester.tap(find.text('OK'));
      await settle(tester, 800);
      expect(dongle.sent, [(InputBatch()..text('Ada')).take()]);
      expect(find.text('DEMO ASKS'), findsNothing);
    });

    testWidgets('while it runs, its button says so and a second tap stops it', (tester) async {
      await pump(
        tester,
        manifest(
          script: 'async function go() { await cb.wait(10000); await cb.type("late"); }',
          buttons: [
            {'type': 'script', 'call': 'go'},
          ],
        ),
      );
      await tester.tap(find.byType(ActionButtonBlock));
      await settle(tester, 500);
      final container = ProviderScope.containerOf(tester.element(find.byType(BlockPage)));
      expect(container.read(activeScriptProvider)?.key, 'demo/b0');
      expect(find.bySemanticsLabel(RegExp('running, tap to stop')), findsOneWidget);
      await tester.tap(find.byType(ActionButtonBlock));
      await settle(tester, 300);
      expect(container.read(activeScriptProvider), isNull);
      expect(find.text('Stopped Demo.'), findsOneWidget);
      // The wait it was in ends, and nothing more is sent.
      await tester.pump(const Duration(seconds: 11));
      await settle(tester, 200);
      expect(dongle.sent, isEmpty);
    });

    testWidgets('stopping closes the prompt it left open', (tester) async {
      await pump(
        tester,
        manifest(
          script: 'async function go() { await cb.ask("Still there?"); }',
          buttons: [
            {'type': 'script', 'call': 'go'},
          ],
        ),
      );
      await tester.tap(find.byType(ActionButtonBlock));
      await settle(tester, 800);
      expect(find.text('Still there?'), findsOneWidget);
      final container = ProviderScope.containerOf(tester.element(find.byType(BlockPage)));
      container.read(activeScriptProvider)!.run.stop();
      await settle(tester, 600);
      expect(find.text('Still there?'), findsNothing);
      expect(container.read(activeScriptProvider), isNull);
    });

    testWidgets('a script error is reported with the extension\'s name', (tester) async {
      await pump(
        tester,
        manifest(
          script: 'async function go() { await cb.type("x"); }',
          buttons: [
            {'type': 'script', 'call': 'go'},
          ],
        ),
        ready: false,
      );
      await tester.tap(find.byType(ActionButtonBlock));
      await settle(tester);
      expect(find.text('Demo: Not connected to a paired dongle.'), findsOneWidget);
    });

    testWidgets('outside its extension it says why it can\'t run', (tester) async {
      await pump(
        tester,
        manifest(
          buttons: [
            {'type': 'script', 'call': 'go'},
          ],
        ),
      );
      await tester.tap(find.byType(ActionButtonBlock));
      await tester.pumpAndSettle();
      expect(find.textContaining('only works on that extension'), findsOneWidget);
    });
  });
}

class _Dongle extends DongleController {
  final sent = <Uint8List>[];
  final bool ready;
  _Dongle({this.ready = true});

  @override
  DongleState build() => ready
      ? const DongleState(connection: DongleConnection.connected, paired: true)
      : const DongleState();

  @override
  Future<void> sendInput(Uint8List ops) async => sent.add(ops);
}
