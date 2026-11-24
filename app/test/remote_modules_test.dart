import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/remote/input_ops.dart';
import 'package:clipbridge/remote/remote_input.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/workspace/modules/key_bar.dart';
import 'package:clipbridge/workspace/modules/live_keyboard.dart';
import 'package:clipbridge/workspace/modules/remote_session.dart';

/// The remote blocks share their input stream and sticky modifiers through
/// providers, so they keep working when placed apart.
void main() {
  test('sticky modifiers apply once, then clear', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final sticky = c.read(stickyModsProvider.notifier);

    sticky
      ..toggle(HidMod.gui)
      ..toggle(HidMod.shift)
      ..toggle(HidMod.shift);
    expect(c.read(stickyModsProvider), HidMod.gui);
    expect(sticky.take(), HidMod.gui);
    expect(c.read(stickyModsProvider), 0);
    expect(sticky.take(), 0);
  });

  group('blocks on one page', () {
    late List<Uint8List> sent;

    Future<ProviderContainer> pump(WidgetTester tester, Widget child) async {
      sent = [];
      final container = ProviderContainer(
        overrides: [
          remoteInputProvider.overrideWith((ref) {
            final input = RemoteInput((ops) async => sent.add(ops));
            ref.onDispose(input.dispose);
            return input;
          }),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: CbTheme.light(),
            home: Scaffold(body: child),
          ),
        ),
      );
      return container;
    }

    testWidgets('a modifier on the key bar applies to the next key, then clears', (tester) async {
      final c = await pump(tester, const KeyBar());

      await tester.tap(find.text('⌘'));
      await tester.pump();
      expect(c.read(stickyModsProvider), HidMod.gui);

      await tester.tap(find.text('esc'));
      await tester.pump();
      expect(sent, [
        [0x01, HidMod.gui, HidKey.escape],
      ]);
      expect(c.read(stickyModsProvider), 0);
    });

    testWidgets('the key bar\'s modifiers apply to the live keyboard too', (tester) async {
      final c = await pump(tester, const Column(children: [LiveKeyboardCapture(), KeyBar()]));

      await tester.tap(find.text('⌘'));
      await tester.pump();
      // Type 'c' into the capture field, after its zero-width sentinel.
      final field = tester.widget<TextField>(find.byType(TextField));
      field.onChanged!('${field.controller!.text}c');
      await tester.pump();

      expect(sent, [
        [0x02, HidMod.gui, 0x63],
      ]);
      expect(c.read(stickyModsProvider), 0);
    });

    testWidgets('the live keyboard follows its flag and reports when dismissed', (tester) async {
      final c = await pump(tester, const LiveKeyboardCapture());
      FocusNode focus() => tester.widget<TextField>(find.byType(TextField)).focusNode!;

      c.read(liveKeyboardProvider.notifier).set(true);
      await tester.pump();
      expect(focus().hasFocus, isTrue);

      // iOS dismissing the keyboard (swipe down) drops focus; the flag follows.
      focus().unfocus();
      await tester.pump();
      expect(c.read(liveKeyboardProvider), isFalse);
    });
  });
}
