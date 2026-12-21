import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'task_home.dart';
export 'task_home.dart';
import 'theme.dart';
import 'backup_dialog.dart';
export 'theme.dart';

import '../data/local/reminder_reconciler.dart';
import '../domain/task.dart';

class DoUrStuffApp extends StatelessWidget {
  const DoUrStuffApp({
    super.key,
    required this.repository,
    this.backupWriter,
    this.backupReader,
    this.reminders,
    this.deviceZone = 'UTC',
    this.notice,
  });
  final TaskRepository repository;
  final ValueListenable<String>? notice;
  final BackupWriter? backupWriter;
  final BackupReader? backupReader;
  final ReminderReconciler? reminders;
  final String deviceZone;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'DoUrStuff',
    debugShowCheckedModeBanner: false,
    theme: buildDarkTheme(),
    home: TaskHome(
      repository: repository,
      backupWriter: backupWriter,
      backupReader: backupReader,
      reminders: reminders,
      deviceZone: deviceZone,
      notice: notice,
    ),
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
