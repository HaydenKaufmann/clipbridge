import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:clipbridge/history/clip_entry.dart';
import 'package:clipbridge/library/library_item.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/history_controller.dart';
import 'package:clipbridge/state/library_controller.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/welcome/welcome.dart';
import 'package:clipbridge/widgets/walkthrough.dart';
import 'package:clipbridge/workspace/model.dart';
import 'package:clipbridge/workspace/module_registry.dart';

class _NoDongle extends DongleController {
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

/// Every module's builder draws without throwing, in every place it can go,
/// with its default settings and with no dongle connected.
void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({
      Walkthrough.seenKey: true,
      WelcomeController.seenKey: true,
      HintsSeen.prefsKey: Hints.all,
    }),
  );

  for (final m in builtInModules.all) {
    for (final where in m.placements) {
      testWidgets('${m.id} builds in the ${where.name}', (tester) async {
        final block = m.newBlock();
        final page = PageSpec(id: 'p', title: 'P', sections: const []);
        final built = Builder(
          builder: (context) =>
              m.build(context, BlockContext(block: block, page: page, placement: where)),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              dongleProvider.overrideWith(_NoDongle.new),
              historyProvider.overrideWith(_EmptyHistory.new),
              libraryProvider.overrideWith(_EmptyLibrary.new),
            ],
            child: MaterialApp(
              theme: CbTheme.light(),
              home: Scaffold(
                body: switch (where) {
                  Placement.fill => Column(children: [Expanded(child: built)]),
                  Placement.header => Row(children: [built]),
                  Placement.grid => Column(
                    children: [
                      SizedBox(
                        height: m.height == BlockHeight.cell ? ModuleSpec.cellHeight : null,
                        width: m.square ? ModuleSpec.cellHeight : null,
                        child: built,
                      ),
                    ],
                  ),
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }
}
