import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/splash/life_splash.dart';

void main() {
  Future<int Function()> pumpSplash(WidgetTester tester) async {
    var done = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: LifeSplash(random: Random(1), onDone: () => done++),
      ),
    );
    return () => done;
  }

  testWidgets('finishes once, on time', (tester) async {
    final done = await pumpSplash(tester);
    await tester.pump(LifeSplash.total - const Duration(milliseconds: 100));
    expect(done(), 0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(done(), 1);
    await tester.pump(const Duration(seconds: 1));
    expect(done(), 1, reason: 'the ticker must stop after finishing');
  });

  testWidgets('a tap skips it', (tester) async {
    final done = await pumpSplash(tester);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byType(LifeSplash));
    expect(done(), 1);
    await tester.pump(LifeSplash.total);
    expect(done(), 1, reason: 'skipping must not fire onDone again');
  });

  test('the credit reveals left to right as the logo forms', () {
    const early = Duration(milliseconds: 600); // still Game of Life
    const mid = Duration(milliseconds: 1400); // partway through the sweep
    final done = LifeSplash.creditFadeIn + LifeSplash.creditSweep + LifeSplash.creditBlockFade;

    expect(LifeSplash.creditReveal(early, 0), 0);
    expect(LifeSplash.creditReveal(early, 1), 0);
    expect(LifeSplash.creditReveal(mid, 0), greaterThan(LifeSplash.creditReveal(mid, 1)));
    expect(LifeSplash.creditReveal(mid, 0), greaterThan(0));
    expect(LifeSplash.creditReveal(done, 0), 1);
    expect(LifeSplash.creditReveal(done, 1), 1);
    expect(done, lessThan(LifeSplash.total), reason: 'fully visible before the splash ends');
  });

  testWidgets('the credit is readable by VoiceOver', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: LifeSplash(random: Random(1), credit: 'Hayden Kaufmann', onDone: () {}),
      ),
    );
    expect(find.bySemanticsLabel('Hayden Kaufmann'), findsOneWidget);
    await tester.pump(LifeSplash.total);
    semantics.dispose();
  });

  testWidgets('no credit unless one is given', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpSplash(tester);
    expect(find.bySemanticsLabel('Hayden Kaufmann'), findsNothing);
    await tester.pump(LifeSplash.total);
    semantics.dispose();
  });

  testWidgets('can be removed mid-animation without leaking its ticker', (tester) async {
    await pumpSplash(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    // flutter_test fails the test if a ticker is still active here.
  });
}
