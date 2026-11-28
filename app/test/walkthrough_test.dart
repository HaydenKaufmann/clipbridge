import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/widgets/walkthrough.dart';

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
}
