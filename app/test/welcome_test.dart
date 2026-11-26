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
      WelcomeAction? chosen;
      await show(tester, WelcomeScreen(onDone: (a) => chosen = a), brightness: brightness);
      for (var page = 1; page <= 6; page++) {
        await checkGuidelines(tester, 'welcome page $page');
        if (page < 6) {
          await tester.tap(find.text(page == 1 ? 'SHOW ME' : 'NEXT'));
          await frames(tester);
        }
      }
      await tester.tap(find.text('TRY CHAT'));
      expect(chosen, WelcomeAction.chat);
      handle.dispose();
    });
  }

  testWidgets('back goes back, skip goes home, swiping turns pages', (tester) async {
    WelcomeAction? chosen;
    await show(tester, WelcomeScreen(onDone: (a) => chosen = a));
    await tester.tap(find.text('SHOW ME'));
    await frames(tester);
    expect(find.text('HOW IT WORKS'), findsOneWidget);
    await tester.tap(find.text('BACK'));
    await frames(tester);
    expect(find.text('WELCOME TO CLIPBRIDGE'), findsOneWidget);
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await frames(tester);
    expect(find.text('HOW IT WORKS'), findsOneWidget);
    await tester.tap(find.text('SKIP'));
    expect(chosen, WelcomeAction.home);
  });

  testWidgets('with Reduce Motion the pages are still and complete', (tester) async {
    await show(tester, WelcomeScreen(onDone: (_) {}), reduceMotion: true);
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
      await tester.tap(find.text('GOT IT'));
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
