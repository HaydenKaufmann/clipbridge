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

  testWidgets('the credit fades in as the logo forms', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LifeSplash(random: Random(1), credit: 'Hayden Kaufmann', onDone: () {}),
      ),
    );
    double opacity() => tester
        .widget<Opacity>(
          find.ancestor(of: find.text('Hayden Kaufmann'), matching: find.byType(Opacity)),
        )
        .opacity;

    expect(find.text('Hayden Kaufmann'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600)); // still Game of Life
    expect(opacity(), 0);
    await tester.pump(const Duration(milliseconds: 700)); // 1.3 s: fading in
    expect(opacity(), inExclusiveRange(0, 1));
    await tester.pump(const Duration(milliseconds: 600)); // 1.9 s: logo complete
    expect(opacity(), 1);
  });

  testWidgets('no credit unless one is given', (tester) async {
    await pumpSplash(tester);
    await tester.pump(LifeSplash.total);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('can be removed mid-animation without leaking its ticker', (tester) async {
    await pumpSplash(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    // flutter_test fails the test if a ticker is still active here.
  });
}
