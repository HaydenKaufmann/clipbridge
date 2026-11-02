import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/ble/clipboard_reply.dart';

List<int> _frame(int type, int offset, List<int> bytes) => [
  type,
  (offset >> 24) & 0xff,
  (offset >> 16) & 0xff,
  (offset >> 8) & 0xff,
  offset & 0xff,
  ...bytes,
];

void main() {
  final id = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);

  test('joins the parts in order and returns the reply at the last one', () {
    final a = ReplyAssembler(id);
    expect(a.add(_frame(ReplyAssembler.part, 0, [10, 11])), isNull);
    expect(a.add(_frame(ReplyAssembler.part, 2, [12])), isNull);
    expect(a.add(_frame(ReplyAssembler.last, 3, [13, 14])), [10, 11, 12, 13, 14]);
  });

  test('a missing part is an error', () {
    final a = ReplyAssembler(id)..add(_frame(ReplyAssembler.part, 0, [1, 2]));
    expect(() => a.add(_frame(ReplyAssembler.last, 5, [3])), throwsFormatException);
  });

  test('error frames count only for this request', () {
    final a = ReplyAssembler(id);
    expect(a.add([ReplyAssembler.error, 9, 9, 9, 9, 9, 9, 9, 9, 0x8C]), isNull);
    expect(
      () => a.add([ReplyAssembler.error, ...id, 0x8C]),
      throwsA(isA<ReplyError>().having((e) => e.code, 'code', 0x8C)),
    );
  });

  test('opening checks the request id and splits type from data', () async {
    final a = ReplyAssembler(id);
    final mime = utf8.encode('text/plain');
    final payload = Uint8List.fromList([...id, mime.length, ...mime, ...utf8.encode('hi')]);
    final clip = await a.open((_) async => payload, Uint8List(0));
    expect((clip.mime, clip.text), ('text/plain', 'hi'));

    final other = Uint8List.fromList([...List.filled(8, 0), mime.length, ...mime]);
    await expectLater(a.open((_) async => other, Uint8List(0)), throwsFormatException);
  });
}
