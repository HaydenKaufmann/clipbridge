import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/history/clip_entry.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/screens/app_shell.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/history_controller.dart';
import 'package:clipbridge/state/library_controller.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/widgets/walkthrough.dart';

/// No Bluetooth in tests: sits in "searching".
class _IdleDongle extends DongleController {
  @override
  DongleState build() => const DongleState();
}

class _EmptyHistory extends HistoryController {
  @override
  Future<List<ClipEntry>> build() async => [];
}

class _EmptyLibrary extends LibraryController {
  @override
  Future<LibraryState> build() async => const LibraryState(
    categories: [Category(id: Category.unsortedId, name: 'Unsorted')],
    items: [],
  );
}

Future<void> _pump(WidgetTester tester, {Brightness brightness = Brightness.light}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongleProvider.overrideWith(_IdleDongle.new),
        historyProvider.overrideWith(_EmptyHistory.new),
        libraryProvider.overrideWith(_EmptyLibrary.new),
      ],
      child: MaterialApp(
        theme: brightness == Brightness.light ? CbTheme.light() : CbTheme.dark(),
        home: const AppShell(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('first launch shows the walkthrough, and finishing it is remembered', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pump(tester);

    expect(find.text('GETTING STARTED · 1/3'), findsOneWidget);
    await tester.tap(find.text('Next →'));
    await tester.pumpAndSettle();
    expect(find.text('GETTING STARTED · 2/3'), findsOneWidget);
    await tester.tap(find.text('Next →'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();

    expect(find.textContaining('GETTING STARTED'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(Walkthrough.seenKey), isTrue);
  });

  testWidgets('a returning user goes straight to the app', (tester) async {
    SharedPreferences.setMockInitialValues({Walkthrough.seenKey: true});
    await _pump(tester);
    expect(find.textContaining('GETTING STARTED'), findsNothing);
    expect(find.text('SEND CLIPBOARD'), findsOneWidget);
  });

  testWidgets('tabs switch screens, and the status card opens DONGLE', (tester) async {
    SharedPreferences.setMockInitialValues({Walkthrough.seenKey: true});
    await _pump(tester, brightness: Brightness.dark);

    await tester.tap(find.text('LIBRARY'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Save text, shortcuts and macros'), findsOneWidget);

    await tester.tap(find.text('REMOTE'));
    await tester.pumpAndSettle();
    expect(find.text('Connect to a paired dongle to use the trackpad.'), findsOneWidget);

    await tester.tap(find.text('CLIPBOARD'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SEARCHING…'));
    await tester.pumpAndSettle();
    expect(find.text('RECENT ACTIVITY'), findsOneWidget);
  });

  testWidgets('help explains the screen and can replay the walkthrough', (tester) async {
    SharedPreferences.setMockInitialValues({Walkthrough.seenKey: true});
    await _pump(tester);

    await tester.tap(find.byTooltip('Help and tips').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('SEND CLIPBOARD sends'), findsOneWidget);
    await tester.tap(find.text('replay getting started'));
    await tester.pumpAndSettle();
    expect(find.text('GETTING STARTED · 1/3'), findsOneWidget);
  });
}
