import 'dart:convert';

import 'package:clipbridge/ai/chat_repository.dart';
import 'package:clipbridge/ai/chat_messages.dart';
import 'package:clipbridge/ai/chat_screen.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/chat.dart';

Future<void> show(WidgetTester tester, Widget child, {bool connected = false}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dongleProvider.overrideWith(() => _Dongle(connected)), ...offlineChat()],
      child: MaterialApp(
        theme: CbTheme.light(),
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Artifact artifact(ArtifactKind kind, String content) =>
    Artifact(id: 1, kind: kind, title: 'Thing', content: content, updatedAt: DateTime(2026));

void main() {
  testWidgets('with no key, Chat explains itself and opens AI settings', (tester) async {
    await show(tester, const ChatsScreen());
    expect(find.text('MAKE THINGS BY ASKING'), findsOneWidget);
    await tester.tap(find.text('SET UP'));
    await tester.pumpAndSettle();
    expect(find.text('AI SETTINGS'), findsOneWidget);
    expect(find.text('SAVE AND TEST'), findsOneWidget);
  });

  final send = find.ancestor(of: find.text('send to computer'), matching: find.byType(TextButton));

  testWidgets('a snippet card copies and saves; sending needs the dongle', (tester) async {
    await show(
      tester,
      ArtifactCard(artifact: artifact(ArtifactKind.snippet, 'alias g=git'), chatId: 1),
    );
    expect(find.text('save'), findsOneWidget);
    expect(find.text('copy'), findsOneWidget);
    expect(tester.widget<TextButton>(send).onPressed, isNull);
  });

  testWidgets('a snippet card sends to the computer when connected', (tester) async {
    await show(
      tester,
      ArtifactCard(artifact: artifact(ArtifactKind.snippet, 'alias g=git'), chatId: 1),
      connected: true,
    );
    expect(tester.widget<TextButton>(send).onPressed, isNotNull);
  });

  testWidgets('an extension card that passes the checks installs with a warning', tags: 'js', (
    tester,
  ) async {
    final manifest = {
      'id': 'ai.hello',
      'name': 'Hello',
      'author': 'Made with AI',
      'summary': 'Types hello.',
      'page': {
        'title': 'HELLO',
        'sections': [
          {
            'id': 's',
            'type': 'grid',
            'blocks': [
              {
                'id': 'b',
                'module': 'action_button',
                'span': 4,
                'settings': {
                  'label': 'Hello',
                  'action': {
                    'type': 'steps',
                    'steps': [
                      {'t': 'text', 'v': 'hello'},
                    ],
                  },
                },
              },
            ],
          },
        ],
      },
      'widgets': [
        {
          'id': 'row',
          'name': 'Hello',
          'sizes': ['4x1'],
          'blocks': [
            {
              'id': 'w-b',
              'module': 'action_button',
              'span': 4,
              'settings': {
                'label': 'Hello',
                'action': {
                  'type': 'steps',
                  'steps': [
                    {'t': 'text', 'v': 'hello'},
                  ],
                },
              },
            },
          ],
        },
      ],
    };
    await show(
      tester,
      ArtifactCard(artifact: artifact(ArtifactKind.extension, jsonEncode(manifest)), chatId: 1),
    );
    // The check runs the sandbox in an isolate, so let real time pass.
    for (var i = 0; i < 20 && find.text('INSTALL').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    expect(find.text('Types hello.'), findsOneWidget);
    await tester.tap(find.text('INSTALL'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Made with AI, not from the Store'), findsOneWidget);
    expect(find.text('Types text'), findsOneWidget);
  });

  testWidgets('an extension card with problems lists them', tags: 'js', (tester) async {
    await show(
      tester,
      ArtifactCard(artifact: artifact(ArtifactKind.extension, '{"id": "x"'), chatId: 1),
    );
    for (var i = 0; i < 20 && find.textContaining('problem').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(find.textContaining('Has 1 problem'), findsOneWidget);
    expect(find.text('INSTALL'), findsNothing);
  });

  test('artifact ids are read from tool results', () {
    expect(artifactIdIn('Made extension 12 "X" (version 1).'), 12);
    expect(artifactIdIn('Updated snippet 3 "Y" (version 4).'), 3);
    expect(artifactIdIn('There\'s no artifact 3.'), isNull);
  });
}

class _Dongle extends DongleController {
  final bool connected;
  _Dongle(this.connected);

  @override
  DongleState build() => connected
      ? const DongleState(connection: DongleConnection.connected, paired: true)
      : const DongleState();
}
