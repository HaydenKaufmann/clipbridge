import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/ai/ai_settings.dart';
import 'package:clipbridge/ai/ai_settings_screen.dart';
import 'package:clipbridge/ai/chat_widget.dart';
import 'package:clipbridge/theme/cb_theme.dart';

import 'support/chat.dart';

Future<void> pump(WidgetTester tester, Set<AiService> keys) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: offlineChat(keys: keys),
      child: MaterialApp(
        theme: CbTheme.dark(),
        home: const Scaffold(
          body: Center(child: SizedBox(width: 360, height: 56, child: ChatPromptTile())),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('without a key, the Ask AI box leads to AI setup', (tester) async {
    await pump(tester, const {});
    expect(find.text('Set up AI to build tools by asking'), findsOneWidget);
    expect(find.byTooltip('Start chat'), findsNothing);
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(find.byType(AiSettingsScreen), findsOneWidget);
  });

  testWidgets('with a key, it takes a prompt', (tester) async {
    await pump(tester, const {AiService.claude});
    expect(find.text('Describe a tool to make…'), findsOneWidget);
    expect(find.byTooltip('Start chat'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'buttons for Zoom');
    expect(find.text('buttons for Zoom'), findsOneWidget);
  });
}
