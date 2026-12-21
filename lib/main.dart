import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'package:flutter_timezone/flutter_timezone.dart';

import 'app/account_preview.dart';
import 'app/app.dart';
import 'app/reminder_dialogs.dart' show localStamp;
import 'data/local/reminder_reconciler.dart';
import 'data/os_reminder_notifier.dart';
import 'data/time_policy.dart';
import 'data/backup_files.dart';
import 'data/local/database.dart';
import 'data/local/task_repository.dart';
import 'data/sync/sync_build_config.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppDatabase? database;
  try {
    final directory = await getApplicationSupportDirectory();
    final AccountPreviewConfig? config;
    try {
      config = AccountPreviewConfig.fromEnvironment();
    } on Object catch (error) {
      // Debug builds only; these messages never carry the token.
      debugPrint('Account preview not started: $error');
      rethrow;
    }
    if (config != null) {
      // Development only: a debug build pointed at the local test backend.
      final preview = await AccountPreview.open(directory, config);
      AppLifecycleListener(
        // Shown and hidden, not focus: regaining focus on a desktop must
        // not cut a retry delay short.
        onShow: preview.worker.resume,
        onHide: preview.worker.suspend,
      );
      runApp(
        DoUrStuffApp(
          repository: preview.repository,
          deviceZone: await _deviceZone(),
          notice: preview.notice,
        ),
      );
      preview.worker.resume();
      return;
    }
    // The backend this build names, if any. Sign-in is not offered yet, so
    // every build still runs as a guest; an unusable value is reported by
    // name only and never stops the app.
    final sync = SyncBuildConfig.fromEnvironment();
    if (sync.problem != null) {
      debugPrint('Sync not configured: ${sync.problem}');
    }
    final profileDirectory = Directory(
      path.join(directory.path, 'profiles', 'guest'),
    );
    await profileDirectory.create(recursive: true);
    database = AppDatabase.file(
      File(path.join(profileDirectory.path, 'tasks.sqlite')),
    );
    await database.initializeProfile('guest');
    final repository = LocalTaskRepository(database);
    final notifier = await OsReminderNotifier.open();
    runApp(
      DoUrStuffApp(
        repository: repository,
        backupWriter: writeBackupFile,
        backupReader: pickBackupFile,
        deviceZone: await _deviceZone(),
        reminders: notifier == null
            ? null
            : ReminderReconciler(
                database: database,
                readTasks: () async => (await repository.readWorkspace()).tasks,
                notifier: notifier,
                describe: (task) => task.due.date != null
                    ? 'Due ${task.due.date}'
                    : task.due.instant != null
                    ? 'Due ${localStamp(task.due.instant!)}'
                    : 'Reminder',
              ),
      ),
    );
  } catch (_) {
    await database?.close();
    runApp(const StorageFailureApp());
  }
}

/// This device's IANA zone, or UTC when the OS does not report one the
/// bundled zone rules know. Shown wherever it is used.
Future<String> _deviceZone() async {
  try {
    final zone = (await FlutterTimezone.getLocalTimezone()).identifier;
    return TimePolicy.zones.contains(zone) ? zone : 'UTC';
  } on Object {
    return 'UTC';
  }
}
