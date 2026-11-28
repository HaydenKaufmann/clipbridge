import 'dart:convert';
import 'dart:typed_data';

import 'package:clipbridge/home/apps.dart';
import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/state/dongle_controller.dart';
import 'package:clipbridge/state/layout_controller.dart';
import 'package:clipbridge/store/extension_manifest.dart';
import 'package:clipbridge/store/extension_store.dart';
import 'package:clipbridge/theme/cb_theme.dart';
import 'package:clipbridge/workspace/layout_check.dart';
import 'package:clipbridge/workspace/model.dart';
import 'package:clipbridge/workspace/module_registry.dart';
import 'package:clipbridge/workspace/modules/agent_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/catalogue.dart';
import 'support/layouts.dart';
import 'support/memory_layouts.dart';

/// The bundled catalogue's extensions.
List<ExtensionManifest> bundled() => [
  for (final e in (jsonDecode(bundledIndex) as Map)['extensions'] as List)
    ExtensionManifest.fromJson((e as Map).cast()),
];

void main() {
  test('a pong says the agent\'s version and OS', () {
    final p = AgentPing.parse(' clipbridge-agent/0.2.0 windows/x86_64\n', Duration.zero);
    expect(
      (p.identity, p.version, p.os),
      ('clipbridge-agent/0.2.0 windows/x86_64', '0.2.0', 'windows'),
    );
  });

  test('Computer Setup is in the bundled catalogue, checks out, and is a default', () {
    final m = bundled().singleWhere((e) => e.id == 'computer-setup');
    expect(defaultExtensionIds, contains(m.id));
    expect(checkLayout(Layout(name: 't', pages: [m.page]), builtInModules), isEmpty);
    expect(m.page.blocks.map((b) => b.module), contains('agent_status'));
    expect(m.widgets.single.blocks.single.module, 'agent_status');
    expect(m.script, contains('cb.agent.ping'));
  });

  group('default extensions', () {
    late ProviderContainer c;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final repo = MemoryLayoutRepository();
      await repo.insert(standardLayout());
      c = ProviderContainer(
        overrides: [
          ...offlineStore(),
          layoutRepositoryProvider.overrideWith((_) async => repo),
          templatesFromDisk(),
        ],
      );
      addTearDown(c.dispose);
    });

    Future<List<String>> installed() async => [
      for (final m in await c.read(installedExtensionsProvider.future)) m.id,
    ];

    test('are installed once, on the system page, and not put back after uninstalling', () async {
      await c.read(defaultExtensionsProvider.future);
      expect(await installed(), ['computer-setup']);
      final layout = (await c.read(layoutsProvider.future)).layouts.first.layout;
      expect(layout.home.hasIcon('computer-setup'), isFalse, reason: 'it lives on the system page');
      expect(systemPageApps, contains('computer-setup'));

      await c.read(installedExtensionsProvider.notifier).uninstall('computer-setup');
      c.invalidate(defaultExtensionsProvider);
      await c.read(defaultExtensionsProvider.future);
      expect(await installed(), isEmpty);
    });
  });

  group('agent status block', () {
    Future<void> show(WidgetTester tester, DongleState state, {Object? pingError}) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [dongleProvider.overrideWith(() => _Dongle(state, pingError))],
          child: MaterialApp(
            theme: CbTheme.light(),
            home: const Scaffold(body: SizedBox(height: 54, child: AgentStatus())),
          ),
        ),
      );
      await tester.pump();
    }

    const connected = DongleState(connection: DongleConnection.connected, paired: true);

    testWidgets('shows not connected', (tester) async {
      await show(tester, const DongleState());
      expect(find.text('NOT CONNECTED'), findsOneWidget);
    });

    testWidgets('shows no agent when the dongle is typing', (tester) async {
      await show(tester, connected.copyWith(status: DeviceStatus(1, true, 0, 0)));
      expect(find.text('NO AGENT'), findsOneWidget);
    });

    testWidgets('tapping a running agent pings it and says how it went', (tester) async {
      await show(tester, connected.copyWith(status: DeviceStatus(1, true, 1, 0)));
      expect(find.text('AGENT RUNNING'), findsOneWidget);
      await tester.tap(find.byType(AgentStatus));
      await tester.pumpAndSettle();
      expect(find.textContaining('answered in'), findsOneWidget);
      expect(find.textContaining('version 0.2.0 on macOS'), findsOneWidget);
    });

    testWidgets('a ping with no agent says so', (tester) async {
      await show(
        tester,
        connected.copyWith(status: DeviceStatus(1, true, 1, 0)),
        pingError: ClipBridgeWriteException.code(ClipBridgeWriteException.needsAgent),
      );
      await tester.tap(find.byType(AgentStatus));
      await tester.pumpAndSettle();
      expect(find.text('The agent isn\'t running on the computer.'), findsOneWidget);
    });
  });
}

class _Dongle extends DongleController {
  final DongleState initial;
  final Object? pingError;
  _Dongle(this.initial, this.pingError);

  @override
  DongleState build() => initial;

  @override
  Future<AgentPing> pingAgent() async {
    if (pingError != null) throw pingError!;
    return AgentPing.parse(
      'clipbridge-agent/0.2.0 macos/aarch64',
      const Duration(milliseconds: 42),
    );
  }

  @override
  Future<void> sendInput(Uint8List ops) async {}
}
