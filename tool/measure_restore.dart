// Measures restore of a large synthetic backup into a file-backed SQLite
// database opened with the app's own settings (WAL, synchronous FULL).
// A measurement, not a gate. Run: flutter test tool/measure_restore.dart
// It writes only synthetic data to a new `dourstuff-measure*` directory under
// the system temp directory and deletes it afterwards. A run that is killed
// leaves that directory behind: delete it by hand.
import 'dart:io';

import 'package:drift/native.dart';
import 'package:dourstuff/data/backup_codec.dart';
import 'package:dourstuff/data/local/database.dart'
    show AppDatabase, prepareSqlite;
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

void main() {
  for (final size in [500, 2000, 5000]) {
    test('restore $size tasks', () async {
      const uuid = Uuid();
      final at = DateTime.utc(2026, 12, 1);
      final tags = [for (var i = 0; i < 20; i++) Tag(uuid.v4(), 'Tag $i')];
      final workspace = Workspace(
        [
          for (var i = 0; i < size; i++)
            Task(
              id: uuid.v4(),
              title: 'Synthetic task $i',
              description: 'Synthetic description ' * 4,
              status: i.isEven ? TaskStatus.todo : TaskStatus.completed,
              completedAt: i.isEven ? null : at,
              priority: TaskPriority.values[i % 4],
              createdAt: at,
              updatedAt: at,
              due: Due.date(CivilDate(2027, 1 + i % 12, 1 + i % 28)),
              tags: [tags[i % 20], tags[(i + 7) % 20]],
              milestones: [
                for (var s = 0; s < 3; s++)
                  Milestone(id: uuid.v4(), title: 'Step $s'),
              ],
            ),
        ],
        tags,
        const [],
        null,
      );
      final text = BackupCodec.encode(workspace, exportId: 'm', exportedAt: at);
      final dir = await Directory.systemTemp.createTemp('dourstuff-measure');
      final db = AppDatabase(
        NativeDatabase(
          File('${dir.path}/measure.sqlite'),
          setup: (raw) => prepareSqlite(raw, null),
        ),
      );
      addTearDown(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
      await db.initializeProfile('guest');
      final repo = LocalTaskRepository(db);
      final watch = Stopwatch()..start();
      final doc = BackupCodec.decode(text);
      final decode = watch.elapsedMilliseconds;
      watch.reset();
      await repo.previewBackup(doc);
      final preview = watch.elapsedMilliseconds;
      watch.reset();
      final plan = await repo.importBackup(doc);
      final restore = watch.elapsedMilliseconds;
      watch.reset();
      await repo.previewBackup(doc);
      final again = watch.elapsedMilliseconds;
      // One ordinary command afterwards, which still searches the journal.
      watch.reset();
      await repo.saveTask(TaskDraft(title: 'Synthetic after restore'));
      final add = watch.elapsedMilliseconds;
      final journal = await db
          .customSelect('SELECT COUNT(*) AS n FROM outbox')
          .getSingle();
      expect(plan.tasks.added, size);
      // ignore: avoid_print
      print(
        'MEASURE tasks=$size file=${(text.length / 1024).round()}KiB '
        'decode=${decode}ms preview=${preview}ms restore=${restore}ms '
        'preview_after=${again}ms add_task_after=${add}ms journal_rows=${journal.read<int>('n')}',
      );
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}
