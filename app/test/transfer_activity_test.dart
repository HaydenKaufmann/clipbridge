import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/live_activity/transfer_activity.dart';

void main() {
  late List<String> calls;
  TransferActivityReporter reporter() => TransferActivityReporter(
    (method, args) async => calls.add('$method ${args.values.join(',')}'),
    every: Duration.zero,
  );

  setUp(() => calls = []);

  testWidgets('a quick send never shows', (tester) async {
    final r = reporter();
    r.onProgress(0, 'Work Mac');
    r.onProgress(1, 'Work Mac');
    r.onProgress(null, 'Work Mac');
    await tester.pump(const Duration(seconds: 2));
    expect(calls, isEmpty);
  });

  testWidgets('a long send starts, updates, and ends as sent', (tester) async {
    final r = reporter();
    r.onProgress(0.1, 'Work Mac');
    await tester.pump(const Duration(seconds: 1));
    expect(calls, ['start Work Mac', 'update 0.1']);
    r.onProgress(0.5, 'Work Mac');
    r.onProgress(1, 'Work Mac');
    r.onProgress(null, 'Work Mac');
    expect(calls.skip(2), ['update 0.5', 'update 1.0', 'end sent']);
  });

  testWidgets('a send that stops short ends as stopped', (tester) async {
    final r = reporter();
    r.onProgress(0.3, 'Work Mac');
    await tester.pump(const Duration(seconds: 1));
    r.onProgress(null, 'Work Mac');
    expect(calls.last, 'end stopped');
  });
}
