/// One item in the clipboard history.
class ClipEntry {
  final int id;
  final String text;
  final DateTime createdAt;
  final DateTime lastUsedAt;
  final int sendCount;

  /// Fetched from the computer's clipboard rather than sent to it.
  final bool fromComputer;

  const ClipEntry({
    required this.id,
    required this.text,
    required this.createdAt,
    required this.lastUsedAt,
    required this.sendCount,
    this.fromComputer = false,
  });

  factory ClipEntry.fromRow(Map<String, Object?> row) => ClipEntry(
    id: row['id'] as int,
    text: row['text'] as String,
    createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
    lastUsedAt: DateTime.fromMillisecondsSinceEpoch(row['last_used_at'] as int),
    sendCount: row['send_count'] as int,
    fromComputer: (row['from_computer'] as int? ?? 0) != 0,
  );
}
