import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'task_home.dart';
export 'task_home.dart';
import 'theme.dart';
import 'backup_dialog.dart';
export 'theme.dart';

import '../data/local/reminder_reconciler.dart';
import '../domain/task.dart';
import 'account_sign_in.dart';

class DoUrStuffApp extends StatelessWidget {
  const DoUrStuffApp({
    super.key,
    required this.repository,
    this.backupWriter,
    this.backupReader,
    this.reminders,
    this.deviceZone = 'UTC',
    this.notice,
    this.account,
  });
  final TaskRepository repository;
  final ValueListenable<String>? notice;

  /// Development sign-in, when this build has it. While an account profile
  /// is open the task screen shows its tasks instead of [repository].
  final AccountSession? account;
  final BackupWriter? backupWriter;
  final BackupReader? backupReader;
  final ReminderReconciler? reminders;
  final String deviceZone;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'DoUrStuff',
    debugShowCheckedModeBanner: false,
    theme: buildDarkTheme(),
    home: switch (account) {
      null => TaskHome(
        repository: repository,
        backupWriter: backupWriter,
        backupReader: backupReader,
        reminders: reminders,
        deviceZone: deviceZone,
        notice: notice,
      ),
      final account => ListenableBuilder(
        listenable: account,
        builder: (context, _) {
          final profile = account.profile;
          final menu = AccountMenu(session: account);
          // A new screen per profile: nothing typed for one is kept for
          // the other.
          return profile == null
              ? TaskHome(
                  key: const ValueKey('guest'),
                  repository: repository,
                  backupWriter: backupWriter,
                  backupReader: backupReader,
                  reminders: reminders,
                  deviceZone: deviceZone,
                  notice: account.guestNotice,
                  accountAction: menu,
                )
              : TaskHome(
                  key: ValueKey(profile.session.generation),
                  repository: profile.tasks,
                  backupWriter: backupWriter,
                  reminders: account.reminders,
                  deviceZone: deviceZone,
                  inAccount: true,
                  notice: account.accountNotice,
                  accountAction: menu,
                );
        },
      ),
    },
  );
}

class StorageFailureApp extends StatelessWidget {
  const StorageFailureApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: buildDarkTheme(),
    home: const Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.storage_outlined, size: 40),
                SizedBox(height: 16),
                Text('Your task storage could not be opened.'),
                SizedBox(height: 8),
                Text(
                  'Your existing data has been kept. Check available disk space '
                  'and reopen the app. If you recently updated, use the newest '
                  'DoUrStuff version. Do not clear app data.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
