import 'package:clipbridge/ai/ai_settings.dart';
import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/workspace/model.dart' show ThemeSpec;
import 'package:clipbridge/welcome/first_time_hint.dart';
import 'package:clipbridge/welcome/welcome.dart';
import 'package:clipbridge/welcome/welcome_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> frames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> show(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.light,
  bool reduceMotion = false,
  DongleState dongle = const DongleState(),
  Set<AiService> keys = const {},
}) async {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  if (reduceMotion) {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongleProvider.overrideWith(() => _Dongle(dongle)),
        savedKeysProvider.overrideWith((_) async => keys),
      ],
      child: MaterialApp(theme: CbTheme.build(const ThemeSpec(), brightness), home: child),
    ),
  );
  await frames(tester);
}

Future<void> checkGuidelines(WidgetTester tester, String where) async {
  for (final (name, g) in [
    ('44 pt tap targets', iOSTapTargetGuideline),
    ('labelled tap targets', labeledTapTargetGuideline),
    ('text contrast', textContrastGuideline),
  ]) {
    await expectLater(tester, meetsGuideline(g), reason: '$where: $name');
  }
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('every welcome page meets the guidelines (${brightness.name})', (tester) async {
      final handle = tester.ensureSemantics();
      var done = false;
      await show(tester, WelcomeScreen(onDone: () => done = true), brightness: brightness);
      for (var page = 1; page <= 6; page++) {
        // Long pages fade their bottom edge for scrolling: check them
        // scrolled to the end, where every line left on screen is clear.
        final scrolls = find.descendant(
          of: find.byType(SingleChildScrollView),
          matching: find.byType(Scrollable),
        );
        for (final s in tester.stateList<ScrollableState>(scrolls)) {
          s.position.jumpTo(s.position.maxScrollExtent);
        }
        await tester.pump();
        await checkGuidelines(tester, 'welcome page $page');
        if (page < 6) {
          await tester.tap(find.text(page == 1 ? 'SHOW ME' : 'NEXT'));
          await frames(tester);
        }
      }
      expect(find.text('SET UP'), findsOneWidget);
      await tester.tap(find.text('DONE'));
      expect(done, isTrue);
      handle.dispose();
    });
  }

  testWidgets('back goes back, even from the last page; skip finishes', (tester) async {
    var done = false;
    await show(tester, WelcomeScreen(onDone: () => done = true));
    await tester.tap(find.text('SHOW ME'));
    await frames(tester);
    expect(find.text('HOW IT WORKS'), findsOneWidget);
    await tester.tap(find.text('back'));
    await frames(tester);
    expect(find.text('WELCOME TO CLIPBRIDGE'), findsOneWidget);
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await frames(tester);
    expect(find.text('HOW IT WORKS'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text('NEXT'));
      await frames(tester);
    }
    expect(find.text('SET UP'), findsOneWidget);
    expect(find.text('skip'), findsNothing);
    await tester.tap(find.text('back'));
    await frames(tester);
    expect(find.text('YOUR DATA'), findsOneWidget);
    await tester.tap(find.text('skip'));
    expect(done, isTrue);
  });

  group('setup checklist', () {
    Future<void> toSetup(
      WidgetTester tester, {
      DongleState dongle = const DongleState(),
      Set<AiService> keys = const {},
    }) async {
      await show(
        tester,
        WelcomeScreen(onDone: () {}),
        dongle: dongle,
        keys: keys,
      );
      await tester.tap(find.text('SHOW ME'));
      await frames(tester);
      for (var i = 0; i < 4; i++) {
        await tester.tap(find.text('NEXT'));
        await frames(tester);
      }
      expect(find.text('SET UP'), findsOneWidget);
    }

    const connected = DongleState(connection: DongleConnection.connected, paired: true);

    testWidgets('on a first launch it\'s looking for the dongle; the agent waits', (tester) async {
      await toSetup(tester);
      expect(find.textContaining('Looking for your dongle'), findsOneWidget);
      expect(find.text('Pair a dongle first.'), findsOneWidget);
      expect(find.textContaining('Add your Claude or OpenRouter key'), findsOneWidget);
    });

    testWidgets('with Bluetooth off it says so', (tester) async {
      await toSetup(tester, dongle: const DongleState(connection: DongleConnection.bluetoothOff));
      expect(find.textContaining('Bluetooth is off'), findsOneWidget);
    });

    testWidgets('a dongle found but not paired asks to pair', (tester) async {
      await toSetup(tester, dongle: const DongleState(connection: DongleConnection.connected));
      expect(find.textContaining('Tap to pair it'), findsOneWidget);
    });

    testWidgets('paired, agent running and a key saved are all ticked', (tester) async {
      await toSetup(
        tester,
        dongle: connected.copyWith(status: DeviceStatus(1, true, 1, 0)),
        keys: {AiService.claude},
      );
      expect(find.textContaining('Paired with'), findsOneWidget);
      expect(find.text('The agent is running on your computer.'), findsOneWidget);
      expect(find.textContaining('Your key is saved'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNWidgets(3));
    });

    testWidgets('a step opens over the welcome, and back returns to the checklist', (tester) async {
      await toSetup(tester);
      await tester.tap(find.text('SET UP AI'));
      await frames(tester);
      expect(find.text('AI SETTINGS'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await frames(tester);
      expect(find.text('SET UP'), findsOneWidget);
    });
  });

  testWidgets('with Reduce Motion the pages are still and complete', (tester) async {
    await show(tester, WelcomeScreen(onDone: () {}), reduceMotion: true);
    await tester.tap(find.text('SHOW ME'));
    await tester.pump();
    expect(find.text('HOW IT WORKS'), findsOneWidget);
    expect(find.text('Your computer'), findsOneWidget);
    // Nothing loops, so it settles (this would time out otherwise).
    await tester.pumpAndSettle();
  });

  group('first-time hints', () {
    Widget screen() => const FirstTimeHint(
      id: Hints.store,
      title: 'EXTENSIONS',
      text: 'A hint.',
      child: Scaffold(body: Center(child: Text('the screen'))),
    );

    testWidgets('show until dismissed, and stay dismissed', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await show(tester, screen());
      expect(find.text('EXTENSIONS'), findsOneWidget);
      await tester.tap(find.text('got it'));
      await frames(tester);
      expect(find.text('EXTENSIONS'), findsNothing);
      expect((await SharedPreferences.getInstance()).getStringList(HintsSeen.prefsKey), [
        Hints.store,
      ]);
    });

    testWidgets('a dismissed hint doesn\'t show, and the screen still fills its space', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        HintsSeen.prefsKey: [Hints.store],
      });
      await show(tester, screen());
      expect(find.text('EXTENSIONS'), findsNothing);
      expect(tester.getSize(find.byType(Scaffold)), const Size(390, 844));
    });

    testWidgets('the hint card meets the guidelines', (tester) async {
      final handle = tester.ensureSemantics();
      SharedPreferences.setMockInitialValues({});
      await show(tester, screen(), brightness: Brightness.dark);
      await checkGuidelines(tester, 'hint');
      handle.dispose();
    });
  });
}

class _Dongle extends DongleController {
  final DongleState initial;
  _Dongle(this.initial);

  @override
  DongleState build() => initial;
}
