import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/workspace/layout_check.dart';
import 'package:clipbridge/workspace/layout_edits.dart';
import 'package:clipbridge/workspace/model.dart';
import 'package:clipbridge/workspace/module_registry.dart';

import 'support/layouts.dart';

BlockSpec b(String id, [String module = 'compose']) => BlockSpec(id: id, module: module, span: 1);

/// The page as a short string: sections in order, blocks in each.
String shape(PageSpec p) => [
  if (p.headerActions.isNotEmpty) 'H(${p.headerActions.map((x) => x.id).join(',')})',
  for (final s in p.sections)
    switch (s) {
      GridSection(:final blocks, :final docked) =>
        '${docked ? 'D' : 'G'}(${blocks.map((x) => x.id).join(',')})',
      FillSection(:final block) => 'F(${block.id})',
      UnknownSection() => '?',
    },
].join(' ');

void main() {
  final page = PageSpec(
    id: 'p',
    title: 'P',
    headerActions: [b('h1', 'help'), b('h2', 'help')],
    sections: [
      GridSection(id: 'g1', blocks: [b('a'), b('b'), b('c')]),
      const FillSection(
        id: 'f1',
        block: BlockSpec(id: 'pad', module: 'trackpad'),
      ),
      GridSection(id: 'd1', blocks: [b('d')], docked: true),
    ],
  );

  test('shape', () => expect(shape(page), 'H(h1,h2) G(a,b,c) F(pad) D(d)'));

  group('adding', () {
    test('to the header, a section, or a new section above the docked ones', () {
      expect(
        shape(page.addBlock(b('x', 'help'), Placement.header)),
        'H(h1,h2,x) G(a,b,c) F(pad) D(d)',
      );
      expect(
        shape(page.addBlock(b('x'), Placement.grid, sectionId: 'g1')),
        'H(h1,h2) G(a,b,c,x) F(pad) D(d)',
      );
      final grid = page.addBlock(b('x'), Placement.grid);
      expect(shape(grid), 'H(h1,h2) G(a,b,c) F(pad) G(x) D(d)');
      final fill = page.addBlock(const BlockSpec(id: 'x', module: 'history_list'), Placement.fill);
      expect(shape(fill), 'H(h1,h2) G(a,b,c) F(pad) F(x) D(d)');
    });

    test('to a section that\'s gone makes a new one', () {
      expect(
        shape(page.addBlock(b('x'), Placement.grid, sectionId: 'gone')),
        'H(h1,h2) G(a,b,c) F(pad) G(x) D(d)',
      );
    });
  });

  test('removing a block drops a section it leaves empty', () {
    expect(shape(page.removeBlock('b')), 'H(h1,h2) G(a,c) F(pad) D(d)');
    expect(shape(page.removeBlock('d')), 'H(h1,h2) G(a,b,c) F(pad)');
    expect(shape(page.removeBlock('pad')), 'H(h1,h2) G(a,b,c) D(d)');
    expect(shape(page.removeBlock('h1')), 'H(h2) G(a,b,c) F(pad) D(d)');
    expect(shape(page.removeBlock('nope')), shape(page));
  });

  test('moving a block stays in its row and stops at the ends', () {
    expect(shape(page.moveBlock('a', 1)), 'H(h1,h2) G(b,a,c) F(pad) D(d)');
    expect(shape(page.moveBlock('c', 5)), 'H(h1,h2) G(a,b,c) F(pad) D(d)');
    expect(shape(page.moveBlock('h2', -1)), 'H(h2,h1) G(a,b,c) F(pad) D(d)');
  });

  test('moving a section never crosses the docked boundary', () {
    expect(shape(page.moveSection('f1', -1)), 'H(h1,h2) F(pad) G(a,b,c) D(d)');
    expect(shape(page.moveSection('f1', 1)), shape(page), reason: 'the docked section stays last');
    expect(shape(page.moveSection('d1', -2)), shape(page));
  });

  test('docking moves a section to the bottom; undocking moves it above the docked ones', () {
    final docked = page.setDocked('g1', true);
    expect(shape(docked), 'H(h1,h2) F(pad) D(d) D(a,b,c)');
    expect(checkLayout(Layout(name: 't', pages: [docked]), builtInModules), isEmpty);
    expect(shape(page.setDocked('d1', false)), 'H(h1,h2) G(a,b,c) F(pad) G(d)');
  });

  test('settings, sizes and flex change only the block named', () {
    final p = page
        .updateBlock('b', (x) => x.copyWith(span: 2, settings: const BlockSettings({'k': 1})))
        .setFlex('f1', 3);
    final grid = p.sections.first as GridSection;
    expect(grid.blocks[1].span, 2);
    expect(grid.blocks[1].settings.raw, {'k': 1});
    expect(grid.blocks[0].span, 1);
    expect((p.sections[1] as FillSection).flex, 3);
  });

  group('pages', () {
    final layout = classicLayout();

    test('removing your own app\'s page removes its home tiles; reset keeps them', () {
      final removed = layout.removePage('library');
      expect(removed.pages.map((p) => p.id), ['remote', 'clipboard']);
      expect(removed.home.tiles.map((t) => t.app), isNot(contains('library')));

      final reset = layout.resetPage('clipboard');
      expect(reset.page('clipboard'), isNull);
      expect(reset.home.hasIcon('clipboard'), isTrue);
    });

    test('add after, move, and duplicate with fresh ids', () {
      final added = layout.addPage(blankPage(title: 'X'), afterId: 'remote');
      expect(added.pages.map((p) => p.title), ['REMOTE', 'X', 'LIBRARY', 'CLIPBOARD']);
      expect(layout.movePage('clipboard', -2).pages.map((p) => p.id), [
        'clipboard',
        'remote',
        'library',
      ]);
      expect(layout.movePage('clipboard', 1).pages.map((p) => p.id), [
        'remote',
        'library',
        'clipboard',
      ]);

      final dup = layout.duplicatePage(layout.page('clipboard')!);
      expect(dup.pages.map((p) => p.title), ['REMOTE', 'LIBRARY', 'CLIPBOARD', 'CLIPBOARD 2']);
      expect(checkLayout(dup, builtInModules), isEmpty, reason: 'no duplicate ids');
      expect(
        shape(dup.pages[3]).split(' ').length,
        shape(dup.page('clipboard')!).split(' ').length,
      );
      expect(dup.home.hasIcon(dup.pages[3].id), isTrue, reason: 'a new app on the home screen');
    });

    test('unknown ids change nothing', () {
      expect(
        identical(layout.movePage('nope', 1).pages, layout.pages) ||
            layout.movePage('nope', 1).pages.length == 3,
        isTrue,
      );
    });
  });
}
