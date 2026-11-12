import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/ble/known_dongle.dart';
import 'package:clipbridge/history/clip_entry.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/history_controller.dart';
import 'package:clipbridge/state/incoming_text_controller.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/widgets/incoming_text_banner.dart';

class _FakeSource implements IncomingTextSource {
  final waiting = <String>[];
  void Function()? onAvailable;

  @override
  void listen(void Function() onAvailable) => this.onAvailable = onAvailable;

  @override
  void close() => onAvailable = null;

  @override
  Future<String?> take() async => waiting.isEmpty ? null : waiting.removeAt(0);
}

final _known = [KnownDongle(id: 'a', name: 'Desk', publicKey: '', lastConnected: DateTime(2026))];

/// No Bluetooth: [ready] flips it to connected and paired; sends are recorded.
class _FakeDongle extends DongleController {
  final sent = <String>[];
  Object? failWith;

  @override
  DongleState build() => DongleState(known: _known, targetId: 'a');

  void ready() => state = state.copyWith(connection: DongleConnection.connected, paired: true);

  @override
  Future<void> send(String text) async {
    if (failWith case final e?) throw e;
    sent.add(text);
  }

  @override
  void reconnect() {}
}

class _FakeHistory extends HistoryController {
  final kept = <(String, bool)>[];

  @override
  Future<List<ClipEntry>> build() async => [];

  @override
  Future<void> keep(String text, {required bool sent}) async => kept.add((text, sent));
}

void main() {
  late _FakeSource source;
  late ProviderContainer container;

  _FakeDongle dongle() => container.read(dongleProvider.notifier) as _FakeDongle;
  _FakeHistory history() => container.read(historyProvider.notifier) as _FakeHistory;
  IncomingSend? incoming() => container.read(incomingTextProvider);

  setUp(() {
    source = _FakeSource();
    container = ProviderContainer(
      overrides: [
        incomingTextSourceProvider.overrideWithValue(source),
        dongleProvider.overrideWith(_FakeDongle.new),
        historyProvider.overrideWith(_FakeHistory.new),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('text waiting at launch is sent once the dongle is ready, and not kept', () async {
    source.waiting.add('hello from Notes');
    container.read(incomingTextProvider);
    await settle();
    expect(incoming()?.phase, IncomingPhase.waiting);
    expect(dongle().sent, isEmpty);

    dongle().ready();
    await settle();
    expect(dongle().sent, ['hello from Notes']);
    expect(incoming()?.phase, IncomingPhase.sent);
    expect(history().kept, isEmpty);
  });

  test('text arriving while running is picked up; keep saves it as sent', () async {
    dongle().ready();
    container.read(incomingTextProvider);
    await settle();
    expect(incoming(), isNull);

    source.waiting.add('from a shortcut');
    source.onAvailable!();
    await settle();
    expect(dongle().sent, ['from a shortcut']);

    await container.read(incomingTextProvider.notifier).keep();
    expect(history().kept, [('from a shortcut', true)]);
    expect(incoming()?.kept, isTrue);
  });

  test('a rejected send fails with the dongle\'s message, and retry sends again', () async {
    dongle()
      ..ready()
      ..failWith = ClipBridgeWriteException.code(ClipBridgeWriteException.usbNotConnected);
    source.waiting.add('x');
    container.read(incomingTextProvider);
    await settle();
    expect(incoming()?.phase, IncomingPhase.failed);
    expect(incoming()?.error, contains('plugged into a computer'));

    dongle().failWith = null;
    container.read(incomingTextProvider.notifier).retry();
    await settle();
    expect(dongle().sent, ['x']);
  });

  test('cancel drops the text and picks up the next one', () async {
    source.waiting.addAll(['first', 'second']);
    container.read(incomingTextProvider);
    await settle();
    expect(incoming()?.text, 'first');

    container.read(incomingTextProvider.notifier).dismiss();
    await settle();
    expect(incoming()?.text, 'second');
    dongle().ready();
    await settle();
    expect(dongle().sent, ['second']);
  });

  testWidgets('the banner gives up when the dongle doesn\'t turn up', (tester) async {
    source.waiting.add('secret-ish text');
    // A container made in setUp lives outside the test's fake clock.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          incomingTextSourceProvider.overrideWithValue(source),
          dongleProvider.overrideWith(_FakeDongle.new),
          historyProvider.overrideWith(_FakeHistory.new),
        ],
        child: MaterialApp(
          theme: CbTheme.light(),
          home: const IncomingTextHost(child: SizedBox.expand()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('CONNECTING TO DESK…'), findsOneWidget);
    expect(find.text('CANCEL'), findsOneWidget);

    await tester.pump(IncomingTextController.connectTimeout);
    expect(find.text('NOT SENT'), findsOneWidget);
    expect(find.text('Couldn\'t reach Desk.'), findsOneWidget);
    expect(find.text('RETRY'), findsOneWidget);

    await tester.tap(find.text('DONE'));
    await tester.pump();
    expect(find.text('NOT SENT'), findsNothing);
  });
}
