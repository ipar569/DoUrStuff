import 'dart:convert';

import 'package:drift/drift.dart';

import 'database.dart' show AppDatabase;

/// Choices for this installation only. They are kept in the guest profile's
/// file, are never journalled or synced, and are not part of a backup.
final class DeviceSettings {
  const DeviceSettings(this._database);
  final AppDatabase _database;

  /// The stored value, or null when there is none or it cannot be read.
  Future<Object?> read(String key) async {
    final row = await _database
        .customSelect(
          'SELECT value_json FROM device_preferences WHERE "key" = ?',
          variables: [Variable(key)],
        )
        .getSingleOrNull();
    if (row == null) return null;
    try {
      return jsonDecode(row.read<String>('value_json'));
    } on FormatException {
      return null;
    }
  }

  Future<void> write(String key, Object? value) => _database.customStatement(
    'INSERT INTO device_preferences("key", value_json) VALUES (?, ?) '
    'ON CONFLICT("key") DO UPDATE SET value_json = excluded.value_json',
    [key, jsonEncode(value)],
  );
}
