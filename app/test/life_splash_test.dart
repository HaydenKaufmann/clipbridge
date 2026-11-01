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

  testWidgets('can be removed mid-animation without leaking its ticker', (tester) async {
    await pumpSplash(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    // flutter_test fails the test if a ticker is still active here.
  });
}
