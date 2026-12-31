import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:flutter_timezone/flutter_timezone.dart';

import 'app/account_preview.dart';
import 'app/account_sign_in.dart';
import 'app/app.dart';
import 'app/app_requests.dart';
import 'app/appearance.dart';
import 'app/reminder_dialogs.dart' show localStamp;
import 'app/windows_sign_in_link.dart';
import 'data/local/reminder_reconciler.dart';
import 'data/os_reminder_notifier.dart';
import 'data/time_policy.dart';
import 'data/backup_files.dart';
import 'data/android_bridge.dart';
import 'data/local/database.dart';
import 'data/local/device_settings.dart';
import 'data/local/guest_copy.dart';
import 'data/local/task_repository.dart';
import 'data/sync/sync_build_config.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppDatabase? database;
  AccountSession? account;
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
    // The backend this build names, if any. Only a build that names one
    // offers sign-in; every other build runs as a guest. An unusable value is
    // reported by name only and never stops the app.
    final sync = SyncBuildConfig.fromEnvironment();
    if (sync.problem != null) {
      debugPrint('Sync not configured: ${sync.problem}');
    }
    final signIn = sync.config;
    final profileDirectory = Directory(
      path.join(directory.path, 'profiles', 'guest'),
    );
    await profileDirectory.create(recursive: true);
    database = AppDatabase.file(
      File(path.join(profileDirectory.path, 'tasks.sqlite')),
    );
    await database.initializeProfile('guest');
    final repository = LocalTaskRepository(database);
    final requests = AppRequests();
    final notifier = await OsReminderNotifier.open(
      onSelected: (selection) => requests.add(
        TaskRequest(
          selection.taskId,
          snooze: selection.snooze ? OsReminderNotifier.snoozeFor : null,
        ),
      ),
    );
    if (Platform.isAndroid) {
      AndroidShares.listen(
        (text, subject) => requests.add(SharedText(text, subject: subject)),
      ).ignore();
    }
    // Read before the first frame, so the app never flashes another theme.
    final appearance = Appearance(DeviceSettings(database));
    await appearance.load();
    final guest = database;
    final reminders = notifier == null
        ? null
        : ReminderReconciler(
            database: guest,
            readTasks: () async => (await repository.readWorkspace()).tasks,
            notifier: notifier,
            describe: (task) => task.due.date != null
                ? 'Due ${task.due.date}'
                : task.due.instant != null
                ? 'Due ${localStamp(task.due.instant!)}'
                : 'Reminder',
          );
    if (signIn != null) {
      try {
        account = AccountSession.open(
          directory,
          signIn,
          launch: (url) async {
            // Development builds register their own link by hand.
            if (Platform.isWindows && !kDebugMode) {
              await registerSignInLink(SignInBuild.current.redirect);
            }
            return launchUrl(url, mode: LaunchMode.externalApplication);
          },
          guest: () => GuestSource.read(guest, repository.readWorkspace),
          guestReminders: reminders,
        );
      } on Object catch (error) {
        // Never a token: the sign-in record holds none in the clear.
        debugPrint('Sign-in not started: $error');
      }
    }
    runApp(
      DoUrStuffApp(
        repository: repository,
        // Android's own app folder goes with the app, so there the user
        // always chooses the place.
        backupWriter: Platform.isAndroid ? null : writeBackupFile,
        backupReader: pickBackupFile,
        backupSaver: saveBackupAs,
        appearance: appearance,
        requests: requests,
        deviceZone: await _deviceZone(),
        reminders: reminders,
        account: account,
      ),
    );
    if (account != null) {
      final session = account;
      AppLifecycleListener(
        // Shown and hidden, as in the preview.
        onShow: () => session.shown(true),
        onHide: () => session.shown(false),
      );
      session.restore().ignore();
      // Also delivers the link a cold start was opened with.
      AppLinks().stringLinkStream.listen(
        (raw) => session.handleLink(raw).ignore(),
      );
    }
  } catch (_) {
    await account?.close();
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
