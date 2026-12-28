import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:drift/drift.dart' show MigrationStrategy;
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dourstuff/data/local/database.dart';
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'generated/schema.dart';

void main() {
  test('fresh schema matches the generated v4 contract', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.initializeProfile('guest');
    await db.validateDatabaseSchema();
  });

  test(
    'opening the committed v1 snapshot preserves existing task data',
    () async {
      final verifier = SchemaVerifier(GeneratedHelper());
      final fixture = await verifier.schemaAt(1);
      fixture.rawDatabase.execute(
        "INSERT INTO tasks (id,title,created_at,updated_at) VALUES ('fixture','Retained task',1,1)",
      );
      final db = AppDatabase(fixture.newConnection());
      addTearDown(db.close);
      await verifier.migrateAndValidate(db, 4);
      await db.initializeProfile('guest');
      expect(
        (await LocalTaskRepository(db).watchTasks().first).single.title,
        'Retained task',
      );
    },
  );

  test(
    'v1 file upgrade backs up WAL and preserves every legacy table byte',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'account-upgrade-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final fixture = await SchemaVerifier(GeneratedHelper()).schemaAt(1);
      final file = File('${directory.path}/retained.sqlite');
      fixture.rawDatabase.execute('VACUUM INTO ?', [file.path]);
      fixture.rawDatabase.close();
      final raw = sqlite.sqlite3.open(file.path);
      seedLegacy(raw);
      final before = legacyRows(raw);
      raw.execute('PRAGMA journal_mode=WAL');
      raw.execute("INSERT INTO device_preferences VALUES ('wal-only','true')");
      before['device_preferences'] = jsonEncode(
        raw
            .select('SELECT * FROM device_preferences')
            .map((r) => Map.of(r))
            .toList(),
      );
      // Keep this connection open so committed WAL data cannot be omitted.
      final db = AppDatabase.file(file);
      await db.initializeProfile('guest');
      await db.validateDatabaseSchema();
      await db.close();
      raw.close();
      final upgraded = sqlite.sqlite3.open(file.path);
      expect(upgraded.userVersion, 4);
      expect(legacyRows(upgraded), before);
      expect(upgraded.select('SELECT * FROM account_operations'), isEmpty);
      upgraded.close();
      final backup = directory.listSync().whereType<File>().singleWhere(
        (f) => f.path.contains('.backup-'),
      );
      final retained = sqlite.sqlite3.open(backup.path);
      expect(retained.userVersion, 1);
      expect(legacyRows(retained), before);
      retained.close();
    },
  );

  test(
    'late migration failure rolls back DDL and preserves v1 plus backup',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'account-rollback-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final fixture = await SchemaVerifier(GeneratedHelper()).schemaAt(1);
      final file = File('${directory.path}/failed.sqlite');
      fixture.rawDatabase.execute('VACUUM INTO ?', [file.path]);
      fixture.rawDatabase.close();
      final raw = sqlite.sqlite3.open(file.path);
      seedLegacy(raw);
      final before = legacyRows(raw);
      raw.execute('CREATE TABLE account_snapshot_pages (unexpected TEXT)');
      raw.close();
      final db = AppDatabase.file(file);
      await expectLater(db.initializeProfile('guest'), throwsA(anything));
      await db.close();
      final retained = sqlite.sqlite3.open(file.path);
      expect(retained.userVersion, 1);
      expect(legacyRows(retained), before);
      expect(
        retained.select(
          "SELECT name FROM sqlite_master WHERE name='account_state'",
        ),
        isEmpty,
      );
      retained.close();
      expect(
        directory.listSync().where((f) => f.path.contains('.backup-')),
        hasLength(1),
      );
    },
  );

  test(
    'failure after migration commit leaves version and schema reopenable',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'account-version-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final fixture = await SchemaVerifier(GeneratedHelper()).schemaAt(1);
      final file = File('${directory.path}/retained.sqlite');
      fixture.rawDatabase.execute('VACUUM INTO ?', [file.path]);
      fixture.rawDatabase.close();
      final raw = sqlite.sqlite3.open(file.path);
      seedLegacy(raw);
      final before = legacyRows(raw);
      raw.close();
      final backup = '${file.path}.backup';
      final interrupted = FailAfterUpgradeDatabase(
        NativeDatabase(
          file,
          setup: (database) => prepareSqlite(database, backup),
        ),
      );
      try {
        await expectLater(
          interrupted.initializeProfile('guest'),
          throwsStateError,
        );
      } finally {
        await interrupted.close();
      }
      final check = sqlite.sqlite3.open(file.path);
      try {
        expect(check.userVersion, 4);
        expect(legacyRows(check), before);
        expect(
          check.select(
            "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE 'account_%'",
          ),
          hasLength(13),
        );
      } finally {
        check.close();
      }
      final reopened = AppDatabase.file(file);
      try {
        await reopened.initializeProfile('guest');
        await reopened.validateDatabaseSchema();
      } finally {
        await reopened.close();
      }
      final retained = sqlite.sqlite3.open(backup);
      try {
        expect(retained.userVersion, 1);
        expect(legacyRows(retained), before);
      } finally {
        retained.close();
      }
    },
  );

  test('backup failure prevents any upgrade or source alteration', () async {
    final directory = await Directory.systemTemp.createTemp('account-backup-');
    addTearDown(() => directory.delete(recursive: true));
    final fixture = await SchemaVerifier(GeneratedHelper()).schemaAt(1);
    final raw = fixture.rawDatabase;
    seedLegacy(raw);
    final before = legacyRows(raw);
    final occupied = File('${directory.path}/backup.sqlite')
      ..writeAsStringSync('existing backup');
    expect(() => prepareSqlite(raw, occupied.path), throwsA(anything));
    expect(raw.userVersion, 1);
    expect(legacyRows(raw), before);
    expect(occupied.readAsStringSync(), 'existing backup');
    raw.close();
  });

  for (final fail in [false, true]) {
    test('v2 retained account data survives the upgrade (failure=$fail)', () async {
      final directory = await Directory.systemTemp.createTemp('account-v3-');
      addTearDown(() => directory.delete(recursive: true));
      final fixture = await SchemaVerifier(GeneratedHelper()).schemaAt(2);
      final file = File('${directory.path}/account.sqlite');
      fixture.rawDatabase.execute('VACUUM INTO ?', [file.path]);
      fixture.rawDatabase.close();
      final raw = sqlite.sqlite3.open(file.path);
      seedLegacy(raw);
      for (final sql in [
        "INSERT INTO account_state VALUES(1,'owner',7,'epoch',15,'{\"device\":3}',1)",
        "INSERT INTO account_operations VALUES('op','device',4,'entity',' { \"original\": true } ','identity','epoch','reconcile',NULL,NULL)",
        "INSERT INTO account_originals VALUES('op','device',4,'identity')",
        "INSERT INTO account_field_outcomes VALUES('op','title','held',NULL,'candidate')",
        "INSERT INTO account_recovery_archive VALUES('candidate','op','title',' { \"retained\": true } ')",
        "INSERT INTO account_records VALUES('records','entity',' { \"shadow\": true } ')",
        "INSERT INTO account_records VALUES('history','event','{}')",
        "INSERT INTO account_records VALUES('resolutions','closed','{}')",
        "INSERT INTO account_snapshot VALUES(1,' { \"manifest\": true } ',1,1,99)",
        "INSERT INTO account_snapshot_pages VALUES(0,' { \"page\": true } ')",
        "INSERT INTO account_snapshot_records VALUES('records','staged','{}')",
      ]) {
        raw.execute(sql);
      }
      final before = allRows(raw);
      if (fail) {
        raw.execute(
          'CREATE TABLE account_notification_dirty (unexpected TEXT)',
        );
      }
      raw.close();
      final db = AppDatabase.file(file);
      if (fail) {
        await expectLater(db.initializeProfile('guest'), throwsA(anything));
      } else {
        await db.initializeProfile('guest');
        await db.validateDatabaseSchema();
      }
      await db.close();
      final check = sqlite.sqlite3.open(file.path);
      expect(check.userVersion, fail ? 2 : 4);
      for (final entry in before.entries) {
        expect(allRows(check)[entry.key], entry.value, reason: entry.key);
      }
      if (fail) {
        expect(
          check.select(
            "SELECT name FROM sqlite_master WHERE name='account_command_history'",
          ),
          isEmpty,
        );
      }
      check.close();
      final backup = directory.listSync().whereType<File>().singleWhere(
        (f) => f.path.contains('.backup-'),
      );
      final retained = sqlite.sqlite3.open(backup.path);
      expect(retained.userVersion, 2);
      for (final entry in before.entries) {
        expect(allRows(retained)[entry.key], entry.value);
      }
      retained.close();
    });

    test(
      'v3 retained account data survives v4 upgrade (failure=$fail)',
      () async {
        final directory = await Directory.systemTemp.createTemp('account-v4-');
        addTearDown(() => directory.delete(recursive: true));
        final fixture = await SchemaVerifier(GeneratedHelper()).schemaAt(3);
        final file = File('${directory.path}/account.sqlite');
        fixture.rawDatabase.execute('VACUUM INTO ?', [file.path]);
        fixture.rawDatabase.close();
        final raw = sqlite.sqlite3.open(file.path);
        seedLegacy(raw);
        for (final sql in [
          "INSERT INTO account_state VALUES(1,'owner',7,'epoch',15,'{\"device\":3}',1)",
          "INSERT INTO account_operations VALUES('op','device',4,'entity',' { \"original\": true } ','identity','epoch','pending',NULL,NULL)",
          "INSERT INTO account_originals VALUES('op','device',4,'identity')",
          "INSERT INTO account_records VALUES('recovery','candidate',' { \"retained\": true } ')",
          "INSERT INTO account_command_history VALUES('op','entity',5,'{}',' { \"after\": 1 } ')",
          "INSERT INTO account_notification_dirty VALUES('entity',3)",
        ]) {
          raw.execute(sql);
        }
        final before = allRows(raw);
        if (fail) {
          raw.execute('CREATE TABLE account_dismissed (unexpected TEXT)');
        }
        raw.close();
        final db = AppDatabase.file(file);
        if (fail) {
          await expectLater(db.initializeProfile('guest'), throwsA(anything));
        } else {
          await db.initializeProfile('guest');
          await db.validateDatabaseSchema();
        }
        await db.close();
        final check = sqlite.sqlite3.open(file.path);
        expect(check.userVersion, fail ? 3 : 4);
        for (final entry in before.entries) {
          expect(allRows(check)[entry.key], entry.value, reason: entry.key);
        }
        expect(
          check.select(
            "SELECT name FROM sqlite_master WHERE name='account_resolutions'",
          ),
          fail ? isEmpty : hasLength(1),
        );
        check.close();
        final backup = directory.listSync().whereType<File>().singleWhere(
          (f) => f.path.contains('.backup-'),
        );
        final retained = sqlite.sqlite3.open(backup.path);
        expect(retained.userVersion, 3);
        for (final entry in before.entries) {
          expect(allRows(retained)[entry.key], entry.value);
        }
        retained.close();
      },
    );
  }
}

Map<String, String> allRows(sqlite.Database db) => {
  for (final row in db.select(
    "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
  ))
    row['name'] as String: jsonEncode(
      db
          .select('SELECT * FROM ${row['name']} ORDER BY rowid')
          .map((r) => Map.of(r))
          .toList(),
    ),
};

/// Pinned Drift writes user_version only after this callback returns. Throwing
/// here reproduces interruption after migration COMMIT but before that write.
class FailAfterUpgradeDatabase extends AppDatabase {
  FailAfterUpgradeDatabase(super.executor);

  @override
  MigrationStrategy get migration {
    final original = super.migration;
    return MigrationStrategy(
      onCreate: original.onCreate,
      onUpgrade: original.onUpgrade,
      beforeOpen: (details) async {
        if (details.hadUpgrade) {
          throw StateError('Injected post-commit failure');
        }
        await original.beforeOpen?.call(details);
      },
    );
  }
}

Map<String, String> legacyRows(sqlite.Database db) => {
  for (final table in db.select(
    "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'account_%' ORDER BY name",
  ))
    table['name'] as String: jsonEncode(
      db
          .select('SELECT * FROM ${table['name']} ORDER BY rowid')
          .map((r) => Map.of(r))
          .toList(),
    ),
};

void seedLegacy(sqlite.Database db) {
  for (final sql in [
    "INSERT INTO profile_metadata VALUES(1,'guest','lineage','epoch',42)",
    "INSERT INTO sync_checkpoint VALUES(1,'legacy-epoch',7,'token',2,123)",
    "INSERT INTO tasks(id,title,created_at,updated_at,deleted_at) VALUES('t','Original',1,2,3)",
    "INSERT INTO tags VALUES('tag','Tag','tag',NULL)",
    "INSERT INTO task_tags VALUES('t','tag',1)",
    "INSERT INTO milestones VALUES('m','t','Step',0,NULL,NULL)",
    "INSERT INTO recurrence_series VALUES('s','{}',NULL)",
    "INSERT INTO recurrence_segments VALUES('seg','s','{}',1,'retained',NULL)",
    "INSERT INTO occurrence_state VALUES('occ','seg',1,'slot','{}',NULL)",
    "INSERT INTO reminder_rules VALUES('rem','t',NULL,'{}',NULL)",
    "INSERT INTO snoozes VALUES('t',123,1,100)",
    "INSERT INTO saved_views VALUES('v','View',1,'{}',NULL)",
    "INSERT INTO shared_preferences VALUES('default','null')",
    "INSERT INTO sync_shadow VALUES('opaque',' { \"old\": true } ','{}',9)",
    "INSERT INTO outbox VALUES('op',41,'t',' { \"protocol_version\": 1 } ','conflict',2,99,1)",
    "INSERT INTO conflicts VALUES('c','t','null','\"local\"','\"server\"',NULL)",
    "INSERT INTO history VALUES('h','t','op','edit',1,' { \"keep\": true } ')",
    "INSERT INTO tombstones VALUES('t','task',NULL,3)",
    "INSERT INTO notification_dirty VALUES('t',5)",
    "INSERT INTO device_notifications VALUES('n',1,1,2,'f','scheduled')",
    "INSERT INTO import_journal VALUES('old-lineage','old-id','t','batch','pending')",
  ]) {
    db.execute(sql);
  }
}
