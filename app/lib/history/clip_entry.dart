/// One item in the clipboard history.
class ClipEntry {
  final int id;
  final String text;
  final DateTime createdAt;
  final DateTime lastUsedAt;
  final int sendCount;
  final bool pinned;

  const ClipEntry({
    required this.id,
    required this.text,
    required this.createdAt,
    required this.lastUsedAt,
    required this.sendCount,
    required this.pinned,
  });

  factory ClipEntry.fromRow(Map<String, Object?> row) => ClipEntry(
        id: row['id'] as int,
        text: row['text'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
        lastUsedAt: DateTime.fromMillisecondsSinceEpoch(row['last_used_at'] as int),
        sendCount: row['send_count'] as int,
        pinned: (row['pinned'] as int) != 0,
      );
}
