import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/home/app_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/library/macro_step.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/library_controller.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/welcome/welcome.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/block_page.dart';
import 'package:clipbridge/workspace/button_action.dart';
import 'package:clipbridge/workspace/model.dart';
import 'package:clipbridge/workspace/module_registry.dart';
import 'package:clipbridge/workspace/modules/action_button.dart';
import 'package:clipbridge/workspace/modules/action_button_settings.dart';

import 'support/layouts.dart';

const _unsorted = Category(id: Category.unsortedId, name: 'Unsorted');
const _secrets = Category(id: 2, name: 'Secrets', sensitive: true);
const _terminal = LibraryItem(
  id: 10,
  categoryId: Category.unsortedId,
  name: 'Open Terminal',
  kind: LibraryKind.macro,
  steps: [KeyStep(' ', mods: 8), TextStep('Terminal'), KeyStep('return')],
);
const _wifi = LibraryItem(
  id: 11,
  categoryId: 2,
  name: 'Wi-Fi password',
  kind: LibraryKind.text,
  steps: [TextStep('hunter2')],
);

class _NoDongle extends DongleController {
  @override
  DongleState build() => const DongleState();
}

/// The library, recording what's run instead of sending it.
class _Library extends LibraryController {
  final ran = <LibraryItem>[];

  @override
  Future<LibraryState> build() async =>
      const LibraryState(categories: [_unsorted, _secrets], items: [_terminal, _wifi]);

  @override
  Future<void> run(LibraryItem item) async => ran.add(item);
}

/// Face ID that answers [allow], counting the times it's asked.
class _Auth implements DeviceAuth {
  final bool allow;
  int asked = 0;
  _Auth(this.allow);

  @override
  Future<bool> confirm(String reason) async {
    asked++;
    return allow;
  }
}

BlockSpec button(ButtonAction? action, {int span = 2, Map<String, Object?> extra = const {}}) =>
    BlockSpec(
      id: 'b',
      module: 'action_button',
      span: span,
      settings: BlockSettings({
        ...ActionButtonSettings(action: action).writeTo(const BlockSettings({})).raw,
        ...extra,
      }),
    );

_Library _library = _Library();
_Auth _auth = _Auth(true);

Future<ProviderContainer> pump(
  WidgetTester tester,
  BlockSpec b, {
  bool allowFaceId = true,
  Layout? layout,
}) async {
  SharedPreferences.setMockInitialValues({
    Walkthrough.seenKey: true,
    WelcomeController.seenKey: true,
    HintsSeen.prefsKey: Hints.all,
  });
  _library = _Library();
  _auth = _Auth(allowFaceId);
  final page = PageSpec(
    id: 'here',
    title: 'HERE',
    sections: [
      GridSection(id: 'g', blocks: [b]),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        dongleProvider.overrideWith(_NoDongle.new),
        libraryProvider.overrideWith(() => _library),
        deviceAuthProvider.overrideWithValue(_auth),
        activeLayout(
          layout ??
              Layout(
                name: 't',
                pages: [
                  page,
                  PageSpec(id: 'there', title: 'THERE', sections: const []),
                ],
              ),
        ),
      ],
      child: MaterialApp(
        theme: CbTheme.light(),
        home: BlockPage(page: page),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(BlockPage)));
}

Finder get theButton => find.byType(ActionButtonBlock);

void main() {
  testWidgets('runs a library item, named after it', (tester) async {
    await pump(tester, button(const RunLibraryItem(10)));
    expect(find.text('Open Terminal'), findsOneWidget);
    await tester.tap(theButton);
    await tester.pumpAndSettle();
    expect(_library.ran.map((i) => i.id), [10]);
    expect(find.text('Played Open Terminal'), findsOneWidget);
  });

  group('a sensitive item', () {
    testWidgets('never shows its name or text, and asks for Face ID first', (tester) async {
      await pump(tester, button(const RunLibraryItem(11)));
      expect(find.text('Secrets'), findsOneWidget, reason: 'its category stands in');
      expect(find.textContaining('Wi-Fi'), findsNothing);
      expect(find.textContaining('hunter2'), findsNothing);

      await tester.tap(theButton);
      await tester.pumpAndSettle();
      expect(_auth.asked, 1);
      expect(_library.ran.map((i) => i.id), [11]);

      await tester.tap(theButton);
      await tester.pumpAndSettle();
      expect(_auth.asked, 1, reason: 'stays unlocked until the app is hidden');
      expect(
        find.textContaining('Wi-Fi'),
        findsNothing,
        reason: 'even when unlocked, or in the notice',
      );
      expect(find.text('Sent Secrets'), findsOneWidget);
    });

    testWidgets('doesn\'t run when Face ID fails', (tester) async {
      await pump(tester, button(const RunLibraryItem(11)), allowFaceId: false);
      await tester.tap(theButton);
      await tester.pumpAndSettle();
      expect(_library.ran, isEmpty);
      expect(find.text('Couldn\'t unlock Secrets.'), findsOneWidget);
    });

    testWidgets('shows the label the user gave it', (tester) async {
      await pump(tester, button(const RunLibraryItem(11), extra: {'label': 'Home Wi-Fi'}));
      expect(find.text('Home Wi-Fi'), findsOneWidget);
    });
  });

  testWidgets('a deleted library item shows as missing and does nothing', (tester) async {
    await pump(tester, button(const RunLibraryItem(99)));
    expect(find.text('Missing item'), findsOneWidget);
    await tester.tap(theButton);
    await tester.pumpAndSettle();
    expect(_library.ran, isEmpty);
    expect(find.text('Its library item was deleted.'), findsOneWidget);
  });

  testWidgets('plays its own steps as a macro', (tester) async {
    const steps = [
      KeyStep('c', mods: 8),
      WaitStep(Duration(milliseconds: 250)),
      KeyStep('v', mods: 8),
    ];
    await pump(tester, button(const RunSteps(steps), extra: {'label': 'Copy paste'}));
    await tester.tap(theButton);
    await tester.pumpAndSettle();
    expect(_library.ran.single.kind, LibraryKind.macro);
    expect(_library.ran.single.steps, steps);
    expect(_library.ran.single.id, isNull, reason: 'not a library item, so no use count');
  });

  testWidgets('opens another app; a deleted one shows as missing', (tester) async {
    await pump(tester, button(const OpenPage('there')));
    expect(find.text('THERE'), findsOneWidget);
    await tester.tap(theButton);
    await tester.pumpAndSettle();
    expect(find.byType(AppScreen), findsOneWidget);
    expect(find.text('THERE'), findsWidgets, reason: 'its page\'s header');

    await pump(tester, button(const OpenPage('gone')));
    expect(find.text('Missing app'), findsOneWidget);
  });

  testWidgets('an action from a newer app shows as unsupported', (tester) async {
    await pump(tester, button(const UnknownAction({'type': 'teleport'})));
    expect(find.text('Unsupported'), findsOneWidget);
    await tester.tap(theButton);
    await tester.pumpAndSettle();
    expect(find.text('This button needs a newer version of ClipBridge.'), findsOneWidget);
  });

  testWidgets('one column wide is icon only; the label moves to the tooltip', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await pump(tester, button(const SendClipboard(), span: 1));
    expect(find.text('Send clipboard'), findsNothing);
    expect(find.byTooltip('Send clipboard'), findsOneWidget);
    // A quarter of a phone's grid: (390 - 2 × 20 gutter - 3 × 10 gap) / 4.
    expect(tester.getSize(theButton), const Size(80, 54));
  });

  test('settings round-trip and keep what this version doesn\'t know', () {
    const s = ActionButtonSettings(
      action: OpenPage('p'),
      label: 'Go',
      icon: 'star',
      color: ThemeRole.tertiary,
      filled: true,
    );
    final written = s.writeTo(const BlockSettings({'glow': 'extra'}));
    expect(written.raw['glow'], 'extra');
    final back = ActionButtonSettings.of(written);
    expect(
      (back.label, back.icon, back.color, back.filled),
      ('Go', 'star', ThemeRole.tertiary, true),
    );
    expect(back.action!.toJson(), s.action!.toJson());
    expect(
      const ActionButtonSettings().writeTo(const BlockSettings({})).raw,
      isEmpty,
      reason: 'defaults aren\'t stored',
    );
  });

  group('settings sheet', () {
    Future<BlockSettings?> edit(
      WidgetTester tester,
      BlockSpec b,
      Future<void> Function() actions,
    ) async {
      await pump(tester, b);
      late Future<BlockSettings?> result;
      result = editActionButton(tester.element(find.byType(BlockPage)), b);
      await tester.pumpAndSettle();
      await actions();
      return result;
    }

    testWidgets('builds a steps button with a label, colour and solid fill', (tester) async {
      final settings = await edit(tester, button(null, extra: {'glow': 'extra'}), () async {
        expect(find.text('Pick what the button does.'), findsOneWidget);
        await tester.tap(find.text('Steps'));
        await tester.pumpAndSettle();
        expect(find.text('Add at least one step.'), findsOneWidget);
        await tester.ensureVisible(find.text('text'));
        await tester.tap(find.text('text'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'text to type'), 'git status');
        await tester.enterText(
          find.widgetWithText(TextField, 'leave empty to name it after what it does'),
          'Status',
        );
        final sheetElement = find
            .ancestor(
              of: find.widgetWithText(TextField, 'leave empty to name it after what it does'),
              matching: find.byType(Scrollable),
            )
            .evaluate()
            .first;
        final sheet = find.byElementPredicate((e) => e == sheetElement);
        await tester.scrollUntilVisible(find.text('Solid'), 200, scrollable: sheet);
        await tester.tap(find.bySemanticsLabel('tertiary colour'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Solid'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('SAVE'));
        await tester.pumpAndSettle();
      });
      final s = ActionButtonSettings.of(settings!);
      expect(s.action, isA<RunSteps>());
      expect((s.action! as RunSteps).steps, [const TextStep('git status')]);
      expect((s.label, s.color, s.filled), ('Status', ThemeRole.tertiary, true));
      expect(settings.raw['glow'], 'extra', reason: 'unknown settings survive an edit');
    });

    testWidgets('picks a library item; a locked category asks before listing', (tester) async {
      final settings = await edit(tester, button(null), () async {
        await tester.tap(find.text('Library item'));
        await tester.pumpAndSettle();
        expect(find.text('Wi-Fi password'), findsNothing);
        await tester.tap(find.text('unlock to choose'));
        await tester.pumpAndSettle();
        expect(_auth.asked, 1);
        await tester.tap(find.text('Wi-Fi password'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('SAVE'));
        await tester.pumpAndSettle();
      });
      expect(
        ActionButtonSettings.of(settings!).action!.toJson(),
        const RunLibraryItem(11).toJson(),
      );
    });

    testWidgets('dismissing saves nothing; an unknown action is kept until replaced', (
      tester,
    ) async {
      final unknown = button(const UnknownAction({'type': 'teleport', 'to': 'mars'}));
      final settings = await edit(tester, unknown, () async {
        expect(find.textContaining('needs a newer ClipBridge'), findsWidgets);
        await tester.tap(find.text('SAVE'));
        await tester.pumpAndSettle();
      });
      expect(settings!.map('action'), {'type': 'teleport', 'to': 'mars'});

      final dismissed = await edit(tester, unknown, () async {
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
      });
      expect(dismissed, isNull);
    });
  });

  testWidgets('a page accent recolours everything on the page', (tester) async {
    late ColorScheme inside;
    await tester.pumpWidget(
      MaterialApp(
        theme: CbTheme.light(),
        home: ProviderScope(
          overrides: [
            moduleRegistryProvider.overrideWithValue(
              ModuleRegistry([
                ModuleSpec(
                  id: 'probe',
                  name: 'probe',
                  description: '',
                  icon: Icons.circle,
                  group: ModuleGroup.page,
                  placements: const {Placement.grid},
                  build: (context, _) {
                    inside = Theme.of(context).colorScheme;
                    return const SizedBox(height: 10);
                  },
                ),
              ]),
            ),
          ],
          child: const BlockPage(
            page: PageSpec(
              id: 'p',
              title: 'P',
              accent: ThemeRole.tertiary,
              sections: [
                GridSection(
                  id: 'g',
                  blocks: [BlockSpec(id: 'x', module: 'probe')],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final theme = CbTheme.light().colorScheme;
    expect(inside.primary, theme.tertiary);
    expect(inside.onPrimary, theme.onTertiary);
  });
}
