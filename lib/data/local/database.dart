import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:uuid/uuid.dart';

part 'database.g.dart';

const localSchemaVersion = 4;

/// Called before Drift starts its migration transaction. VACUUM INTO includes
/// committed WAL contents, unlike copying just the main database file.
void prepareSqlite(sqlite.Database database, String? backupPath) {
  final version = database.userVersion;
  if (version > localSchemaVersion) {
    throw StateError('This database needs a newer DoUrStuff version.');
  }
  if (version > 0 && version < localSchemaVersion) {
    if (backupPath == null) throw StateError('A migration backup is required.');
    database.execute('VACUUM INTO ?', [backupPath]);
  }
  database.execute('PRAGMA foreign_keys = ON');
  database.execute('PRAGMA journal_mode = WAL');
  database.execute('PRAGMA synchronous = FULL');
  database.execute('PRAGMA busy_timeout = 5000');
}

@DriftDatabase(include: {'schema.drift'})
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  factory AppDatabase.file(
    File file, {
    ({String profileId, String ownerId})? account,
  }) {
    final existing = account != null && file.existsSync();
    final backup =
        '${file.path}.backup-${DateTime.now().microsecondsSinceEpoch}';
    return AppDatabase(
      NativeDatabase.createInBackground(
        file,
        setup: (database) {
          // Check on the connection that would back up and migrate the file.
          // Only an entirely new database may lack immutable metadata.
          if (account != null) {
            final version = database.userVersion;
            if (version == 0) {
              if (existing ||
                  database
                      .select('SELECT 1 FROM sqlite_master LIMIT 1')
                      .isNotEmpty) {
                throw StateError('Unidentified profile database.');
              }
            } else {
              final rows = database.select(
                'SELECT profile_id FROM profile_metadata',
              );
              if (rows.length != 1 ||
                  rows.single['profile_id'] != account.profileId) {
                throw StateError('Database belongs to a different profile.');
              }
              if (version >= 2 && version <= localSchemaVersion) {
                final owners = database.select(
                  'SELECT owner_id FROM account_state',
                );
                if (owners.any((row) => row['owner_id'] != account.ownerId)) {
                  throw StateError('Account profile owner mismatch.');
                }
              }
            }
          }
          prepareSqlite(database, backup);
        },
      ),
    );
  }

  @override
  int get schemaVersion => localSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) => migrator.createAll(),
    onUpgrade: (migrator, from, to) async {
      if (from < 1 || from > 3 || to != 4) {
        throw StateError('Unsupported migration $from -> $to; data preserved.');
      }
      await transaction(() async {
        for (final table in <TableInfo>[
          if (from == 1) ...[
            accountState,
            accountOperations,
            accountFieldOutcomes,
            accountOriginals,
            accountRecoveryArchive,
            accountRecords,
            accountSnapshot,
            accountSnapshotPages,
            accountSnapshotRecords,
          ],
          if (from <= 2) ...[accountCommandHistory, accountNotificationDirty],
          accountResolutions,
          accountDismissed,
        ]) {
          if ((await customSelect(
            'SELECT name FROM sqlite_master WHERE name=?',
            variables: [Variable(table.actualTableName)],
          ).get()).isNotEmpty) {
            throw StateError('Unexpected account schema; data preserved.');
          }
          await migrator.createTable(table);
        }
        for (final index in [
          accountOperationsEntity,
          accountCommandHistoryEntity,
        ]) {
          if ((await customSelect(
            'SELECT name FROM sqlite_master WHERE name=?',
            variables: [Variable(index.entityName)],
          ).get()).isNotEmpty) {
            throw StateError('Unexpected account schema; data preserved.');
          }
          await migrator.createIndex(index);
        }
        // Drift's later user_version write is outside this transaction. Commit
        // the marker with the DDL so interruption before beforeOpen completes
        // cannot leave an older marker pointing at already-committed tables.
        await customStatement('PRAGMA user_version = 4');
      });
    },
    beforeOpen: (_) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  Future<void> initializeProfile(String profileId) => transaction(() async {
    final existing = await customSelect('SELECT * FROM profile_metadata').get();
    if (existing.isEmpty) {
      const uuid = Uuid();
      await customStatement(
        'INSERT INTO profile_metadata '
        '(singleton, profile_id, lineage_id, device_epoch) VALUES (1, ?, ?, ?)',
        [profileId, uuid.v4(), uuid.v4()],
      );
      await customStatement(
        'INSERT INTO sync_checkpoint (singleton) VALUES (1)',
      );
    } else if (existing.single.read<String>('profile_id') != profileId) {
      throw StateError('Database belongs to a different profile.');
    }
  });
}
