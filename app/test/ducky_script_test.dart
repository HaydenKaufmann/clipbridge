import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/library/ducky_script.dart';
import 'package:clipbridge/library/macro_step.dart';
import 'package:clipbridge/remote/input_ops.dart';
import 'package:clipbridge/screens/ducky_import.dart';
import 'package:clipbridge/theme/cb_theme.dart';

/// The line and reason [script] is rejected with.
(int?, String) _error(String script) {
  try {
    DuckyScript.parse(script);
  } on DuckyScriptException catch (e) {
    return (e.line, e.reason);
  }
  fail('parsed without an error: $script');
}

void main() {
  group('parse', () {
    test('STRING types its text, spaces and all', () {
      expect(DuckyScript.parse('STRING hello world'), [const TextStep('hello world')]);
      expect(DuckyScript.parse('STRING   indented '), [const TextStep('  indented ')]);
      expect(DuckyScript.parse('STRING REM is just text'), [const TextStep('REM is just text')]);
    });

    test('STRINGLN adds a newline, and lines of text join into one step', () {
      expect(DuckyScript.parse('STRINGLN echo hi'), [const TextStep('echo hi\n')]);
      expect(DuckyScript.parse('STRINGLN'), [const TextStep('\n')]);
      expect(DuckyScript.parse('STRINGLN a\nSTRINGLN\nSTRING b'), [const TextStep('a\n\nb')]);
    });

    test('named keys', () {
      expect(DuckyScript.parse('ENTER\nTAB\nESC\nESCAPE\nSPACE\nBACKSPACE\nDELETE'), const [
        KeyStep('return'),
        KeyStep('tab'),
        KeyStep('esc'),
        KeyStep('esc'),
        KeyStep('space'),
        KeyStep('delete'),
        KeyStep('fwd-delete'),
      ]);
      expect(
        DuckyScript.parse('UP\nDOWN\nLEFT\nRIGHT\nUPARROW\nDOWNARROW\nLEFTARROW\nRIGHTARROW'),
        [
          for (final k in ['up', 'down', 'left', 'right', 'up', 'down', 'left', 'right'])
            KeyStep(k),
        ],
      );
      expect(DuckyScript.parse('HOME\nEND\nPAGEUP\nPAGEDOWN\nF1\nF12'), const [
        KeyStep('home'),
        KeyStep('end'),
        KeyStep('page-up'),
        KeyStep('page-down'),
        KeyStep('f1'),
        KeyStep('f12'),
      ]);
    });

    test('modifier combos', () {
      expect(DuckyScript.parse('GUI r'), [const KeyStep('r', mods: HidMod.gui)]);
      expect(DuckyScript.parse('GUI R'), [const KeyStep('r', mods: HidMod.gui)]);
      expect(DuckyScript.parse('CTRL ALT t'), [const KeyStep('t', mods: HidMod.ctrl | HidMod.alt)]);
      expect(DuckyScript.parse('CTRL-ALT DELETE'), [
        const KeyStep('fwd-delete', mods: HidMod.ctrl | HidMod.alt),
      ]);
      expect(DuckyScript.parse('SHIFT TAB'), [const KeyStep('tab', mods: HidMod.shift)]);
      expect(DuckyScript.parse('COMMAND SPACE'), [const KeyStep('space', mods: HidMod.gui)]);
      expect(DuckyScript.parse('WINDOWS d'), [const KeyStep('d', mods: HidMod.gui)]);
      expect(DuckyScript.parse('CONTROL c'), [const KeyStep('c', mods: HidMod.ctrl)]);
      expect(DuckyScript.parse('OPTION SHIFT GUI 4'), [
        const KeyStep('4', mods: HidMod.alt | HidMod.shift | HidMod.gui),
      ]);
      expect(DuckyScript.parse('GUI F5'), [const KeyStep('f5', mods: HidMod.gui)]);
    });

    test('DELAY waits, splitting anything over the 5 s cap', () {
      expect(DuckyScript.parse('DELAY 250'), [const WaitStep(Duration(milliseconds: 250))]);
      expect(DuckyScript.parse('DELAY 0'), [const WaitStep(Duration.zero)]);
      expect(DuckyScript.parse('DELAY 12000'), const [
        WaitStep(Duration(milliseconds: 5000)),
        WaitStep(Duration(milliseconds: 5000)),
        WaitStep(Duration(milliseconds: 2000)),
      ]);
    });

    test('REM, blank lines, indentation, CRLF and a BOM are ignored', () {
      expect(DuckyScript.parse('﻿REM open a terminal\r\n\r\n  GUI SPACE\r\n\tENTER\r\n'), const [
        KeyStep('space', mods: HidMod.gui),
        KeyStep('return'),
      ]);
    });

    test('DEFAULT_DELAY waits between every later command', () {
      expect(DuckyScript.parse('ENTER\nDEFAULT_DELAY 100\nTAB\nSTRING a\nSTRING b'), const [
        KeyStep('return'),
        WaitStep(Duration(milliseconds: 100)),
        KeyStep('tab'),
        WaitStep(Duration(milliseconds: 100)),
        TextStep('a'),
        WaitStep(Duration(milliseconds: 100)),
        TextStep('b'),
      ]);
      expect(DuckyScript.parse('DEFAULTDELAY 50\nTAB\nTAB'), const [
        KeyStep('tab'),
        WaitStep(Duration(milliseconds: 50)),
        KeyStep('tab'),
      ]);
      expect(DuckyScript.parse('DEFAULT_DELAY 10\nTAB\nDEFAULT_DELAY 0\nTAB'), const [
        KeyStep('tab'),
        KeyStep('tab'),
      ]);
    });

    test('REPEAT runs the previous command again', () {
      expect(DuckyScript.parse('DOWN\nREPEAT 2'), const [
        KeyStep('down'),
        KeyStep('down'),
        KeyStep('down'),
      ]);
      expect(DuckyScript.parse('STRING ab\nREM skipped\nREPEAT 2'), [const TextStep('ababab')]);
      expect(DuckyScript.parse('TAB\nDELAY 100\nREPEAT 1'), const [
        KeyStep('tab'),
        WaitStep(Duration(milliseconds: 100)),
        WaitStep(Duration(milliseconds: 100)),
      ]);
      expect(DuckyScript.parse('DEFAULT_DELAY 20\nTAB\nREPEAT 1'), const [
        KeyStep('tab'),
        WaitStep(Duration(milliseconds: 20)),
        KeyStep('tab'),
      ]);
    });

    test('media keys, by MEDIA_* or Hak5 MK_* names', () {
      expect(
        DuckyScript.parse(
          'MEDIA_PLAYPAUSE\nMK_NEXT\nMEDIA_PREV\nMK_VOLUP\n'
          'MEDIA_VOLUMEDOWN\nMK_MUTE\nREPEAT 1',
        ),
        const [
          MediaKeyStep('play-pause'),
          MediaKeyStep('next'),
          MediaKeyStep('previous'),
          MediaKeyStep('volume-up'),
          MediaKeyStep('volume-down'),
          MediaKeyStep('mute'),
          MediaKeyStep('mute'),
        ],
      );
    });

    test('a full payload', () {
      const script = '''
REM Open a terminal and list files
DEFAULT_DELAY 100
GUI SPACE
DELAY 500
STRINGLN Terminal
DELAY 1000
STRING ls -la
ENTER
''';
      expect(DuckyScript.parse(script), const [
        KeyStep('space', mods: HidMod.gui),
        WaitStep(Duration(milliseconds: 100)),
        WaitStep(Duration(milliseconds: 500)),
        WaitStep(Duration(milliseconds: 100)),
        TextStep('Terminal\n'),
        WaitStep(Duration(milliseconds: 100)),
        WaitStep(Duration(milliseconds: 1000)),
        WaitStep(Duration(milliseconds: 100)),
        TextStep('ls -la'),
        WaitStep(Duration(milliseconds: 100)),
        KeyStep('return'),
      ]);
    });
  });

  group('rejects', () {
    test('unsupported DuckyScript 3 features, with the line number', () {
      expect(_error('STRING ok\nVAR \$x = 1'), (2, 'variables aren\'t supported'));
      expect(_error('\$x = 2'), (1, 'variables aren\'t supported'));
      expect(_error('REM\nIF (\$x == 1) THEN'), (2, 'IF blocks aren\'t supported'));
      expect(_error('END_IF'), (1, 'IF blocks aren\'t supported'));
      expect(_error('WHILE TRUE'), (1, 'WHILE loops aren\'t supported'));
      expect(_error('FUNCTION go()'), (1, 'functions aren\'t supported'));
      expect(_error('ENTER\n\nATTACKMODE HID STORAGE').$1, 3);
      expect(_error('EXTENSION PASSIVE_WINDOWS_DETECT'), (1, 'extensions aren\'t supported'));
      expect(_error('DEFINE #X 1'), (1, 'DEFINE isn\'t supported'));
      expect(_error('HOLD a').$1, 1);
      expect(_error('REM_BLOCK').$1, 1);
      expect(_error('STRING'), (1, 'STRING needs text on the same line'));
      expect(_error('STRINGLN a\nEND_STRINGLN').$1, 2);
    });

    test('unknown commands and keys', () {
      expect(_error('LED_R'), (1, 'LED_R isn\'t a command ClipBridge can import'));
      expect(_error('string lowercase'), (1, 'string isn\'t a command ClipBridge can import'));
      expect(_error('a'), (1, 'a isn\'t a command ClipBridge can import'));
      expect(_error('GUI'), (1, 'a modifier on its own isn\'t supported; add a key'));
      expect(_error('CTRL ALT'), (1, 'a modifier on its own isn\'t supported; add a key'));
      expect(_error('GUI r t'), (1, 'only one key per line: r t'));
      expect(_error('ENTER ENTER'), (1, 'only one key per line: ENTER ENTER'));
      expect(_error('GUI PRINTSCREEN'), (1, 'PRINTSCREEN isn\'t a key ClipBridge can press'));
      expect(_error('CTRL é'), (1, 'é isn\'t a key ClipBridge can press'));
    });

    test('media keys with modifiers or extra words', () {
      expect(
        () => DuckyScript.parse('CTRL MEDIA_MUTE'),
        throwsA(isA<DuckyScriptException>().having((e) => e.reason, 'reason', contains('media'))),
      );
      expect(
        () => DuckyScript.parse('MEDIA_MUTE x'),
        throwsA(isA<DuckyScriptException>().having((e) => e.line, 'line', 1)),
      );
    });

    test('bad numbers', () {
      expect(_error('DELAY'), (1, 'DELAY needs a whole number of milliseconds'));
      expect(_error('DELAY 1.5'), (1, 'DELAY needs a whole number of milliseconds'));
      expect(_error('DELAY -5'), (1, 'DELAY needs a whole number of milliseconds'));
      expect(_error('DELAY \$wait'), (1, 'DELAY needs a whole number of milliseconds'));
      expect(_error('DELAY 60001'), (1, 'DELAY is limited to 60000 ms'));
      expect(_error('DEFAULT_DELAY x'), (1, 'DEFAULT_DELAY needs a whole number of milliseconds'));
      expect(_error('TAB\nREPEAT 0'), (2, 'REPEAT needs a whole number of times, 1 or more'));
      expect(_error('TAB\nREPEAT'), (2, 'REPEAT needs a whole number of times, 1 or more'));
      expect(_error('REPEAT 3'), (1, 'REPEAT has no command before it'));
      expect(_error('REM\nDEFAULT_DELAY 5\nREPEAT 3'), (3, 'REPEAT has no command before it'));
      expect(_error('TAB\nREPEAT 1001'), (2, 'REPEAT is limited to ${DuckyScript.maxSteps}'));
    });

    test('scripts that are too long or empty', () {
      expect(_error('TAB\nTAB\nREPEAT 999'), (
        3,
        'the macro would have more than ${DuckyScript.maxSteps} steps',
      ));
      expect(_error(''), (null, 'the script has no commands'));
      expect(_error('REM only a comment\nDEFAULT_DELAY 5\n'), (null, 'the script has no commands'));
    });

    test('the message names the line', () {
      expect(const DuckyScriptException(4, 'nope').message, 'Line 4: nope');
      expect(const DuckyScriptException(null, 'nope').message, 'nope');
    });
  });

  group('export', () {
    test('writes each step as a command', () {
      expect(
        DuckyScript.export(name: 'Open\tterminal', const [
          KeyStep('space', mods: HidMod.gui),
          WaitStep(Duration(milliseconds: 500)),
          TextStep('Terminal\n'),
          KeyStep('t', mods: HidMod.ctrl | HidMod.alt | HidMod.shift | HidMod.gui),
          KeyStep('fwd-delete'),
          KeyStep('up', mods: HidMod.shift),
          KeyStep('x'),
          TextStep('one\n\ntwo'),
        ]),
        'REM Open terminal\n'
        'GUI SPACE\n'
        'DELAY 500\n'
        'STRINGLN Terminal\n'
        'CTRL ALT SHIFT GUI t\n'
        'DELETE\n'
        'SHIFT UPARROW\n'
        'STRING x\n'
        'STRINGLN one\n'
        'STRINGLN\n'
        'STRING two\n',
      );
      expect(
        DuckyScript.export([for (final k in MediaKeys.usages.keys) MediaKeyStep(k)]),
        'MEDIA_PLAYPAUSE\nMEDIA_NEXT\nMEDIA_PREV\nMEDIA_VOLUMEUP\nMEDIA_VOLUMEDOWN\nMEDIA_MUTE\n',
      );
    });

    test('round-trips through parse', () {
      final macro = <MacroStep>[
        const KeyStep('space', mods: HidMod.gui),
        const WaitStep(Duration(milliseconds: 500)),
        const TextStep('Terminal'),
        const KeyStep('return'),
        const WaitStep(Duration(milliseconds: 5000)),
        const WaitStep(Duration.zero),
        const TextStep('  ssh me@host -p 22\n\n'),
        const KeyStep('c', mods: HidMod.ctrl),
        const TextStep('REM not a comment\nDELAY 5'),
        const KeyStep('4', mods: HidMod.shift | HidMod.gui),
        const KeyStep('-', mods: HidMod.gui),
        for (final k in Keys.special.keys) KeyStep(k, mods: HidMod.alt),
        for (final k in Keys.special.keys) KeyStep(k),
        for (final k in MediaKeys.usages.keys) MediaKeyStep(k),
        const TextStep('end'),
      ];
      expect(DuckyScript.parse(DuckyScript.export(macro, name: 'demo')), macro);
    });
  });

  test('title is the REM at the top', () {
    expect(DuckyScript.title('\nREM  Open terminal \nGUI SPACE'), 'Open terminal');
    expect(DuckyScript.title('REM\nREM second\nENTER'), 'second');
    expect(DuckyScript.title('ENTER\nREM later'), isNull);
    expect(DuckyScript.title('REMARK\nENTER'), isNull);
    expect(DuckyScript.title(DuckyScript.export(const [KeyStep('tab')], name: 'x')), 'x');
  });

  group('import screen', () {
    Future<void> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(theme: CbTheme.dark(), home: const DuckyImport(categoryId: 1)),
      );
    }

    FilledButton saveButton(WidgetTester tester) =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'CONTINUE TO SAVE'));

    testWidgets('shows the parsed steps for review', (tester) async {
      await pump(tester);
      expect(saveButton(tester).onPressed, isNull);

      await tester.enterText(find.byType(TextField), 'GUI SPACE\nDELAY 500\nSTRINGLN Terminal');
      await tester.pump();
      expect(find.text('3 STEPS · REVIEW'), findsOneWidget);
      expect(find.text('⌘space'), findsOneWidget);
      expect(find.text('wait 0.5 s'), findsOneWidget);
      expect(find.text('"Terminal↵"'), findsOneWidget);
      expect(saveButton(tester).onPressed, isNotNull);
    });

    testWidgets('an unsupported line blocks saving and names the line', (tester) async {
      await pump(tester);
      await tester.enterText(find.byType(TextField), 'ENTER\nATTACKMODE HID');
      await tester.pump();
      expect(find.textContaining('Line 2: ATTACKMODE'), findsOneWidget);
      expect(find.textContaining('REVIEW'), findsNothing);
      expect(saveButton(tester).onPressed, isNull);
    });
  });
}
