// Alternate Flutter target for disposable native reminder checks only.
// The production main never imports this file. It uses synthetic tasks in
// its own database, never the guest profile, and the real planner,
// reconciler and OS notifier.
//
// Windows: pass a fresh fixture directory as the only argument.
// Android: the fixture is `reminder-probe` under the app's files directory.
// A `mode` file in the fixture selects the phase (default `schedule`):
//   schedule  two synthetic tasks, due in 2 minutes and in 1 hour, each with
//             a reminder at the due time; turns reminders on
//   complete  completes both tasks and reconciles
//   off       turns reminders off
// Each phase writes `result-<mode>.json` and exits.
import 'dart:convert';
import 'dart:io';

import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/reminder_reconciler.dart';
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/data/os_reminder_notifier.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final fixture = Directory(
    args.isNotEmpty
        ? args.single
        : '${(await getApplicationSupportDirectory()).path}/reminder-probe',
  );
  await fixture.create(recursive: true);
  final modeFile = File('${fixture.path}/mode');
  final mode = modeFile.existsSync()
      ? modeFile.readAsStringSync().trim()
      : 'schedule';
  final result = <String, Object?>{'mode': mode};
  try {
    final db = AppDatabase.file(File('${fixture.path}/probe.sqlite'));
    await db.initializeProfile('guest');
    final repo = LocalTaskRepository(db);
    final notifier = await OsReminderNotifier.open();
    if (notifier == null) throw StateError('No notifier on this platform.');
    final reminders = ReminderReconciler(
      database: db,
      readTasks: () async => (await repo.readWorkspace()).tasks,
      notifier: notifier,
    );
    final ReminderStatus status;
    switch (mode) {
      case 'schedule':
        final now = DateTime.now().toUtc();
        for (final (title, after) in [
          ('Synthetic reminder soon', const Duration(minutes: 2)),
          ('Synthetic reminder later', const Duration(hours: 1)),
        ]) {
          final at = now.add(after);
          String two(int v) => v.toString().padLeft(2, '0');
          await repo.saveTask(
            TaskDraft(
              title: title,
              due: Due.timed(
                instant: DateTime.utc(
                  at.year,
                  at.month,
                  at.day,
                  at.hour,
                  at.minute,
                ),
                zone: 'UTC',
                wallTime:
                    '${CivilDate.of(at)}T${two(at.hour)}:${two(at.minute)}',
              ),
              reminders: [
                const ReminderRule(
                  unit: ReminderUnit.minutes,
                  value: 0,
                  zone: 'UTC',
                ),
              ],
            ),
          );
        }
        status = await reminders.setEnabled(true);
      case 'complete':
        for (final task in (await repo.readWorkspace()).tasks) {
          await repo.setCompleted(task.id, completed: true);
        }
        status = await reminders.reconcile();
      case 'off':
        status = await reminders.setEnabled(false);
      default:
        throw StateError('Unknown mode.');
    }
    result['status'] = {
      'enabled': status.enabled,
      'permitted': status.permitted,
      'scheduled': status.scheduled,
      'eligible': status.eligible,
      'failed': status.failed,
    };
    // Synthetic data only: times and states, no titles.
    result['registrations'] = [
      for (final r
          in await db
              .customSelect(
                'SELECT os_id, scheduled_at, registration_state FROM device_notifications ORDER BY os_id',
              )
              .get())
        {
          'os_id': r.read<int>('os_id'),
          'at': DateTime.fromMillisecondsSinceEpoch(
            r.read<int>('scheduled_at'),
            isUtc: true,
          ).toIso8601String(),
          'state': r.read<String>('registration_state'),
        },
    ];
    // What the OS itself reports as waiting (null where it cannot say).
    result['os_pending'] = (await notifier.pendingIds())?.length;
    await db.close();
    // Android's plugin saves its restart list asynchronously; leave it time
    // before this short-lived process exits.
    await Future<void>.delayed(const Duration(seconds: 3));
  } on Object catch (e) {
    result['error'] = e.runtimeType.toString();
  }
  File('${fixture.path}/result-$mode.json')
      .writeAsStringSync(jsonEncode(result), flush: true);
  exit(result.containsKey('error') ? 1 : 0);
}
