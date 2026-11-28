import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/modules/history_list.dart';

void main() {
  // The card once gave Material both a shape and a borderRadius in dark
  // mode, which asserts: the first launch opened on a red error screen.
  for (final (name, theme) in [('light', CbTheme.light()), ('dark', CbTheme.dark())]) {
    testWidgets('the walkthrough card shows in the $name theme', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: theme,
            home: const Scaffold(body: Stack(children: [WalkthroughCard()])),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(Walkthrough.steps.first), findsOneWidget);
    });
  }

  testWidgets('the empty history doesn\'t repeat the walkthrough\'s first step', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: CbTheme.dark(),
          home: const Scaffold(
            body: Stack(children: [EmptyHistory(searching: false), WalkthroughCard()]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(container.read(walkthroughProvider), 0);
    expect(find.textContaining('Text you send shows up here'), findsNothing);

    container.read(walkthroughProvider.notifier).finish();
    await tester.pumpAndSettle();
    expect(find.textContaining('Text you send shows up here'), findsOneWidget);
  });
}
