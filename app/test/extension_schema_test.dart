import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:clipbridge/store/extension_schema.dart';

/// `docs/extension.schema.json` is generated from the app; this keeps it in
/// step. After changing blocks, icons or keys, regenerate it with
/// `UPDATE_SCHEMA=1 flutter test test/extension_schema_test.dart` and copy it
/// to the catalogue repository.
void main() {
  final file = File('../docs/extension.schema.json');
  final schema = '${const JsonEncoder.withIndent('  ').convert(extensionSchema())}\n';

  test('docs/extension.schema.json matches the app', () {
    if (Platform.environment['UPDATE_SCHEMA'] == '1') file.writeAsStringSync(schema);
    expect(
      file.existsSync() ? file.readAsStringSync() : '',
      schema,
      reason: 'Run UPDATE_SCHEMA=1 flutter test test/extension_schema_test.dart',
    );
  });
}
