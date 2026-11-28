import 'dart:convert';

import 'package:sqflite_sqlcipher/sqflite.dart';

import 'chat_models.dart';

class Chat {
  final int id;
  final String title;
  final String service;
  final String model;
  final double cost;
  final double costCap;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Chat({
    required this.id,
    required this.title,
    required this.service,
    required this.model,
    this.cost = 0,
    required this.costCap,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Chat.fromRow(Map<String, Object?> r) => Chat(
    id: r['id'] as int,
    title: r['title'] as String,
    service: r['service'] as String,
    model: r['model'] as String,
    cost: (r['cost'] as num).toDouble(),
    costCap: (r['cost_cap'] as num).toDouble(),
    createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
  );

  Chat copyWith({String? title, String? service, String? model, double? cost, double? costCap}) =>
      Chat(
        id: id,
        title: title ?? this.title,
        service: service ?? this.service,
        model: model ?? this.model,
        cost: cost ?? this.cost,
        costCap: costCap ?? this.costCap,
        createdAt: createdAt,
        updatedAt: DateTime.now(),
      );
}

enum ArtifactKind {
  extension('Extension'),
  snippet('Snippet');

  final String label;
  const ArtifactKind(this.label);
}

/// Something the AI made. [content] is an extension manifest's JSON, or a
/// snippet's text. Each change keeps the version before in [history].
class Artifact {
  final int id;
  final int? chatId;
  final ArtifactKind kind;
  final String title;
  final String content;
  final int version;
  final List<String> history;
  final DateTime updatedAt;

  const Artifact({
    required this.id,
    this.chatId,
    required this.kind,
    required this.title,
    required this.content,
    this.version = 1,
    this.history = const [],
    required this.updatedAt,
  });

  factory Artifact.fromRow(Map<String, Object?> r) => Artifact(
    id: r['id'] as int,
    chatId: r['chat_id'] as int?,
    kind: ArtifactKind.values.asNameMap()[r['kind']] ?? ArtifactKind.snippet,
    title: r['title'] as String,
    content: r['content'] as String,
    version: r['version'] as int,
    history: [for (final h in jsonDecode(r['history'] as String) as List) '$h'],
    updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
  );
}

/// Chats, their messages and the artifacts they made, in the app's database.
class ChatRepository {
  /// Earlier versions kept per artifact.
  static const keepVersions = 10;

  final Database _db;
  ChatRepository(this._db);

  Future<List<Chat>> chats() async => [
    for (final r in await _db.query('chats', orderBy: 'updated_at DESC')) Chat.fromRow(r),
  ];

  Future<Chat?> chat(int id) async {
    final rows = await _db.query('chats', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Chat.fromRow(rows.first);
  }

  Future<Chat> createChat({
    required String service,
    required String model,
    required double costCap,
    String title = 'New chat',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = await _db.insert('chats', {
      'title': title,
      'service': service,
      'model': model,
      'cost': 0,
      'cost_cap': costCap,
      'created_at': now,
      'updated_at': now,
    });
    return (await chat(id))!;
  }

  Future<void> updateChat(Chat c) => _db.update(
    'chats',
    {
      'title': c.title,
      'service': c.service,
      'model': c.model,
      'cost': c.cost,
      'cost_cap': c.costCap,
      'updated_at': c.updatedAt.millisecondsSinceEpoch,
    },
    where: 'id = ?',
    whereArgs: [c.id],
  );

  /// Deletes a chat and its messages; its artifacts stay.
  Future<void> deleteChat(int id) => _db.transaction((tx) async {
    await tx.delete('chat_messages', where: 'chat_id = ?', whereArgs: [id]);
    await tx.update('artifacts', {'chat_id': null}, where: 'chat_id = ?', whereArgs: [id]);
    await tx.delete('chats', where: 'id = ?', whereArgs: [id]);
  });

  Future<List<ChatMessage>> messages(int chatId) async => [
    for (final r in await _db.query(
      'chat_messages',
      where: 'chat_id = ?',
      whereArgs: [chatId],
      orderBy: 'seq',
    ))
      ChatMessage.fromJson((jsonDecode(r['doc'] as String) as Map).cast()),
  ];

  Future<void> addMessage(int chatId, ChatMessage m) async {
    final rows = await _db.rawQuery(
      'SELECT COALESCE(MAX(seq), -1) + 1 AS next FROM chat_messages WHERE chat_id = ?',
      [chatId],
    );
    await _db.insert('chat_messages', {
      'chat_id': chatId,
      'seq': rows.first['next'] as int,
      'doc': jsonEncode(m.toJson()),
    });
  }

  Future<List<Artifact>> artifacts({int? chatId}) async => [
    for (final r in await _db.query(
      'artifacts',
      where: chatId == null ? null : 'chat_id = ?',
      whereArgs: chatId == null ? null : [chatId],
      orderBy: 'updated_at DESC',
    ))
      Artifact.fromRow(r),
  ];

  /// The extension artifact whose manifest has id [extensionId] (the newest,
  /// if several do): what an installed AI-made app was made from.
  Future<Artifact?> artifactForExtension(String extensionId) async {
    for (final a in await artifacts()) {
      if (a.kind != ArtifactKind.extension) continue;
      try {
        if (jsonDecode(a.content) case {'id': final String id} when id == extensionId) return a;
      } on FormatException {
        continue;
      }
    }
    return null;
  }

  Future<Artifact?> artifact(int id) async {
    final rows = await _db.query('artifacts', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Artifact.fromRow(rows.first);
  }

  Future<Artifact> createArtifact({
    int? chatId,
    required ArtifactKind kind,
    required String title,
    required String content,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = await _db.insert('artifacts', {
      'chat_id': chatId,
      'kind': kind.name,
      'title': title,
      'content': content,
      'version': 1,
      'history': '[]',
      'created_at': now,
      'updated_at': now,
    });
    return (await artifact(id))!;
  }

  /// Replaces [a]'s content, keeping the old version for undo.
  Future<Artifact> updateArtifact(Artifact a, {String? title, required String content}) async {
    final history = [...a.history, a.content];
    await _db.update(
      'artifacts',
      {
        'title': title ?? a.title,
        'content': content,
        'version': a.version + 1,
        'history': jsonEncode(history.sublist((history.length - keepVersions).clamp(0, 1 << 30))),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [a.id],
    );
    return (await artifact(a.id))!;
  }

  /// Goes back to the version before; null if there isn't one.
  Future<Artifact?> undoArtifact(Artifact a) async {
    if (a.history.isEmpty) return null;
    await _db.update(
      'artifacts',
      {
        'content': a.history.last,
        'version': a.version + 1,
        'history': jsonEncode(a.history.sublist(0, a.history.length - 1)),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [a.id],
    );
    return artifact(a.id);
  }

  Future<void> deleteArtifact(int id) => _db.delete('artifacts', where: 'id = ?', whereArgs: [id]);
}
