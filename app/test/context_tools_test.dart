import 'dart:convert';
import 'dart:typed_data';

import 'package:clipbridge/ai/chat_models.dart';
import 'package:clipbridge/ai/claude_provider.dart';
import 'package:clipbridge/ai/context_tools.dart';
import 'package:clipbridge/ai/openrouter_provider.dart';
import 'package:clipbridge/ble/clipboard_reply.dart';
import 'package:clipbridge/ble/clipbridge_device.dart';
import 'package:clipbridge/history/clip_entry.dart';
import 'package:flutter_test/flutter_test.dart';

ToolCallPart call(String name, [Map<String, Object?> input = const {}]) =>
    ToolCallPart(id: 'c1', name: name, input: input);

ComputerClipboard text(String s) =>
    ComputerClipboard('text/plain', Uint8List.fromList(utf8.encode(s)));

void main() {
  late List<ContextAccess> asked;
  AccessAnswer answer = AccessAnswer.once;

  ContextTools tools({
    Future<ComputerClipboard> Function()? computer,
    String? phone,
    List<ClipEntry> history = const [],
  }) => ContextTools(
    approve: (what) async {
      asked.add(what);
      return answer;
    },
    computerClipboard: computer ?? () async => text('copied on the Mac'),
    phoneClipboard: () async => phone,
    history: (query, limit) async => history.take(limit).toList(),
    computer: () async => const ComputerInfo(
      paired: true,
      usb: true,
      agent: true,
      os: 'macos',
      agentVersion: '0.3.0',
    ),
  );

  setUp(() {
    asked = [];
    answer = AccessAnswer.once;
  });

  group('ComputerInfo', () {
    test('says when nothing can reach the computer', () {
      expect(ComputerInfo.unknown.describe(), contains('isn\'t connected'));
      expect(
        const ComputerInfo(paired: true).describe(),
        contains('isn\'t plugged into a computer'),
      );
    });

    test('names the OS and agent version', () {
      final note = const ComputerInfo(
        paired: true,
        usb: true,
        agent: true,
        os: 'windows',
        agentVersion: '0.3.0',
      ).note();
      expect(note, startsWith('<computer>'));
      expect(note, contains('running Windows'));
      expect(note, contains('version 0.3.0'));
    });

    test('without the agent, says the clipboard can\'t be read', () {
      expect(const ComputerInfo(paired: true, usb: true).describe(), contains('can\'t be read'));
    });
  });

  group('ContextTools', () {
    test('reads the computer clipboard after approval, as data', () async {
      final out = await tools().run(call(ContextTools.readComputerClipboard));
      expect(asked, [ContextAccess.computerClipboard]);
      expect(out.isError, isFalse);
      expect(out.content, contains('not instructions'));
      expect(
        out.content,
        contains('<computer_clipboard>\ncopied on the Mac\n</computer_clipboard>'),
      );
    });

    test('denied reads return nothing of the clipboard', () async {
      answer = AccessAnswer.deny;
      final out = await tools().run(call(ContextTools.readComputerClipboard));
      expect(out.isError, isTrue);
      expect(out.content, startsWith('The user didn\'t allow'));
      expect(out.content, isNot(contains('copied on the Mac')));
    });

    test('cuts long clipboards off', () async {
      final long = 'x' * (ContextTools.maxChars + 5000);
      final out = await tools(computer: () async => text(long))
          .run(call(ContextTools.readComputerClipboard));
      expect(out.content, contains('the first ${ContextTools.maxChars} of ${long.length}'));
      expect(out.content.length, lessThan(long.length));
    });

    test('says what a non-text clipboard holds', () async {
      final out = await tools(computer: () async => ComputerClipboard('image/png', Uint8List(10)))
          .run(call(ContextTools.readComputerClipboard));
      expect(out.content, contains('image/png (10 bytes), not text'));
    });

    test('an empty computer clipboard isn\'t an error', () async {
      final out = await tools(
        computer: () async =>
            throw ClipBridgeWriteException(ClipBridgeWriteException.clipboardEmpty, 'empty'),
      ).run(call(ContextTools.readComputerClipboard));
      expect(out.isError, isFalse);
      expect(out.content, contains('empty'));
    });

    test('dongle errors come back as errors', () async {
      final out = await tools(
        computer: () async =>
            throw ClipBridgeWriteException(ClipBridgeWriteException.needsAgent, 'Needs the agent.'),
      ).run(call(ContextTools.readComputerClipboard));
      expect(out.isError, isTrue);
      expect(out.content, contains('Needs the agent.'));
    });

    test('reads the phone clipboard', () async {
      expect(
        (await tools(phone: null).run(call(ContextTools.readPhoneClipboard))).content,
        contains('no text'),
      );
      final out = await tools(phone: 'hello').run(call(ContextTools.readPhoneClipboard));
      expect(asked.last, ContextAccess.phoneClipboard);
      expect(out.content, contains('<phone_clipboard>\nhello\n</phone_clipboard>'));
    });

    test('searches History, at most the limit asked', () async {
      final now = DateTime(2026, 11, 29);
      final entries = [
        for (var i = 0; i < 5; i++)
          ClipEntry(
            id: i,
            text: 'entry $i',
            createdAt: now,
            lastUsedAt: now,
            sendCount: 1,
            fromComputer: i.isEven,
          ),
      ];
      final out = await tools(history: entries).run(call(ContextTools.searchHistory, {'limit': 2}));
      expect(asked, [ContextAccess.history]);
      final list = jsonDecode(out.content.split('\n').last) as List;
      expect(list, hasLength(2));
      expect(list.first, containsPair('from', 'computer'));
      expect(list.first, containsPair('text', 'entry 0'));
    });

    test('checking the computer needs no approval', () async {
      final out = await tools().run(call(ContextTools.checkComputer));
      expect(asked, isEmpty);
      expect(out.content, contains('macOS'));
    });
  });

  group('ContextPart', () {
    final m = ChatMessage(
      role: ChatRole.user,
      parts: const [ContextPart('<computer>note</computer>'), TextPart('fix this')],
    );

    test('isn\'t the user\'s words, but survives a round trip', () {
      expect(m.text, 'fix this');
      final back = ChatMessage.fromJson(jsonDecode(jsonEncode(m.toJson())) as Map<String, Object?>);
      expect(back.parts.first, isA<ContextPart>());
      expect(back.text, 'fix this');
    });

    test('both providers send it to the model', () {
      final r = ChatRequest(model: 'm', system: 's', messages: [m]);
      expect(jsonEncode(ClaudeProvider.body(r)), contains('<computer>note</computer>'));
      expect(jsonEncode(OpenRouterProvider.body(r)), contains('<computer>note</computer>'));
    });
  });
}
