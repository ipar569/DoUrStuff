import 'dart:io';

import 'package:dourstuff/data/backup_codec.dart';
import 'package:dourstuff/data/backup_files.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/domain/query.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late LocalTaskRepository repo;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.initializeProfile('guest');
    repo = LocalTaskRepository(db);
  });
  tearDown(() => db.close());

  Future<BackupDocument> backup() async => BackupCodec.decode(
    BackupCodec.encode(
      await repo.readWorkspace(),
      exportId: 'test',
      exportedAt: DateTime.now(),
    ),
  );
  Future<Task> read(String id) async =>
      (await repo.readWorkspace()).tasks.singleWhere((t) => t.id == id);

  /// One plain task backed up, then changed here in every field.
  Future<(Task, BackupDocument)> changed() async {
    final home = await repo.saveTag('Home');
    final original = await repo.saveTask(
      TaskDraft(
        title: 'Original',
        description: 'Old notes',
        priority: TaskPriority.high,
        status: TaskStatus.completed,
        due: Due.date(CivilDate(2027, 1, 2)),
        estimateMinutes: 15,
        tagIds: [home],
        milestones: [
          Milestone(title: 'One', completedAt: DateTime.now()),
          const Milestone(title: 'Two'),
        ],
        reminders: [
          ReminderRule(unit: ReminderUnit.days, value: 1, zone: 'UTC'),
        ],
      ),
    );
    final doc = await backup();
    final draft = TaskDraft.from(original)
      ..title = 'Changed'
      ..description = ''
      ..priority = TaskPriority.none
      ..status = TaskStatus.todo
      ..due = const Due.none()
      ..estimateMinutes = null
      ..tagIds = []
      ..reminders = []
      ..milestones = [original.milestones.last, const Milestone(title: 'New')];
    await repo.saveTask(draft, base: original);
    return (original, doc);
  }

  test('keep, the default, leaves a different task alone', () async {
    final (original, doc) = await changed();
    final plan = await repo.importBackup(doc);
    expect(plan.different, 1);
    expect((plan.replaced, plan.copied), (0, 0));
    expect((await read(original.id)).title, 'Changed');
  });

  test('replace gives the task the content of the backup once', () async {
    final (original, doc) = await changed();
    final plan = await repo.importBackup(
      doc,
      onDifferent: RestoreChoice.replace,
    );
    expect(plan.replaced, 1);
    final now = await read(original.id);
    expect(now.title, 'Original');
    expect(now.description, 'Old notes');
    expect(now.priority, TaskPriority.high);
    expect(now.status, TaskStatus.completed);
    expect(now.completedAt, original.completedAt);
    expect(now.due.date.toString(), '2027-01-02');
    expect(now.estimateMinutes, 15);
    expect(now.tags.single.name, 'Home');
    expect(now.reminders.single.value, 1);
    expect(now.milestones.map((m) => m.title), ['One', 'Two']);
    expect(now.milestones.first.completedAt, isNotNull);
    // The step that was still here keeps its identity.
    expect(now.milestones.last.id, original.milestones.last.id);
    // The same backup now has nothing left to change.
    final again = await repo.previewBackup(doc);
    expect((again.tasks.same, again.different), (1, 0));
  });

  test('copy adds a separate task and keeps the current one', () async {
    final (original, doc) = await changed();
    final plan = await repo.importBackup(doc, onDifferent: RestoreChoice.copy);
    expect(plan.copied, 1);
    final tasks = (await repo.readWorkspace()).tasks;
    expect(tasks.map((t) => t.title).toSet(), {'Original', 'Changed'});
    final copy = tasks.singleWhere((t) => t.title == 'Original');
    expect(copy.id, isNot(original.id));
    expect(copy.milestones.map((m) => m.title), ['One', 'Two']);
    expect(
      copy.milestones.map((m) => m.id).toSet().intersection({
        for (final m in original.milestones) m.id,
      }),
      isEmpty,
    );
    expect(copy.tags.single.name, 'Home');
    expect(copy.reminders, hasLength(1));
  });

  test('a deleted task stays deleted whatever is chosen', () async {
    final task = await repo.saveTask(TaskDraft(title: 'Gone'));
    final doc = await backup();
    await repo.deleteTasks([task.id]);
    for (final choice in RestoreChoice.values) {
      final plan = await repo.importBackup(doc, onDifferent: choice);
      expect(plan.tasks.deleted, 1);
      expect((await repo.readWorkspace()).tasks, isEmpty);
    }
  });

  test(
    'tag names and views: replace restores them, copy adds a view',
    () async {
      final home = await repo.saveTag('Home');
      final work = await repo.saveTag('Work');
      final view = await repo.saveView('Mine', TaskQuery(tags: {home}));
      final doc = await backup();
      await repo.saveTag('House', id: home);
      await repo.saveTag('Office', id: work);
      // Another tag took a name in the meantime.
      await repo.saveTag('Work');
      await repo.saveView('Renamed', TaskQuery(), id: view);

      final copied = await repo.importBackup(
        doc,
        onDifferent: RestoreChoice.copy,
      );
      expect(copied.copied, 1);
      var now = await repo.readWorkspace();
      expect(now.views.map((v) => v.name).toSet(), {'Mine', 'Renamed'});
      expect(now.tags.map((t) => t.name).toSet(), {'House', 'Office', 'Work'});

      final replaced = await repo.importBackup(
        doc,
        onDifferent: RestoreChoice.replace,
      );
      expect(replaced.replaced, 2, reason: 'one tag name and one view');
      now = await repo.readWorkspace();
      expect(now.views.singleWhere((v) => v.id == view).name, 'Mine');
      expect(now.tags.map((t) => t.name).toSet(), {'Home', 'Office', 'Work'});
    },
  );

  /// What a restore did equals what the preview for that choice said.
  void same(ImportPlan done, ImportPlan said) => expect(
    [
      done.added,
      done.different,
      done.replaced,
      done.copied,
      done.tags.added,
      done.tags.same,
    ],
    [
      said.added,
      said.different,
      said.replaced,
      said.copied,
      said.tags.added,
      said.tags.same,
    ],
  );

  for (final (a, c) in [('Zed', 'Alpha'), ('Alpha', 'Zed')]) {
    test('a renamed tag never takes over tasks of another: $a, $c', () async {
      // Elsewhere: tags A and C with a task each.
      final otherDb = AppDatabase(NativeDatabase.memory());
      addTearDown(otherDb.close);
      await otherDb.initializeProfile('guest');
      final other = LocalTaskRepository(otherDb);
      final tagA = await repo.saveTag(a);
      final before = await backup();
      await other.importBackup(before);
      final tagC = await other.saveTag(c);
      await other.saveTask(TaskDraft(title: 'Of A', tagIds: [tagA]));
      await other.saveTask(TaskDraft(title: 'Of C', tagIds: [tagC]));
      final doc = BackupCodec.decode(
        BackupCodec.encode(
          await other.readWorkspace(),
          exportId: 'test',
          exportedAt: DateTime.now(),
        ),
      );
      // Here A was given C's name.
      await repo.saveTag(c, id: tagA);
      final said = await repo.previewBackup(
        doc,
        onDifferent: RestoreChoice.replace,
      );
      expect((await repo.readWorkspace()).tags.single.name, c);
      same(
        await repo.importBackup(doc, onDifferent: RestoreChoice.replace),
        said,
      );
      final tasks = (await repo.readWorkspace()).tasks;
      String tagOf(String title) =>
          tasks.singleWhere((t) => t.title == title).tags.single.name;
      expect((tagOf('Of A'), tagOf('Of C')), (a, c));
    });
  }

  test('one rename can free the name another needs', () async {
    final one = await repo.saveTag('One');
    final two = await repo.saveTag('Two');
    final doc = await backup();
    await repo.saveTag('Three', id: two);
    await repo.saveTag('Two', id: one);
    final plan = await repo.importBackup(
      doc,
      onDifferent: RestoreChoice.replace,
    );
    expect(plan.replaced, 2);
    final tags = {
      for (final t in (await repo.readWorkspace()).tags) t.id: t.name,
    };
    expect(tags, {one: 'One', two: 'Two'});
  });

  test(
    'the preview of every choice is what is done, and writes nothing',
    () async {
      final (original, doc) = await changed();
      for (final (choice, titles) in [
        (RestoreChoice.keep, ['Changed']),
        (RestoreChoice.copy, ['Changed', 'Original']),
        (RestoreChoice.replace, ['Original', 'Original']),
      ]) {
        final before = (await repo.readWorkspace()).tasks.length;
        final said = await repo.previewBackup(doc, onDifferent: choice);
        expect((await read(original.id)).title, 'Changed');
        expect((await repo.readWorkspace()).tasks, hasLength(before));
        same(await repo.importBackup(doc, onDifferent: choice), said);
        final now = (await repo.readWorkspace()).tasks.map((t) => t.title);
        expect([...now]..sort(), titles, reason: choice.name);
      }
    },
  );

  test('replacing an occurrence keeps its series, place and status', () async {
    final first = await repo.saveTask(
      TaskDraft(
        title: 'Water',
        due: Due.date(CivilDate(2027, 1, 1)),
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
      ),
    );
    final doc = await backup();
    await repo.saveTask(
      TaskDraft.from(first)..title = 'Water all',
      base: first,
    );
    await repo.setCompleted(first.id, completed: true);
    final before = (await repo.readWorkspace()).tasks.length;
    final plan = await repo.importBackup(
      doc,
      onDifferent: RestoreChoice.replace,
    );
    expect(plan.replaced, 1);
    final now = await repo.readWorkspace();
    expect(now.tasks.length, before);
    final task = now.tasks.singleWhere((t) => t.id == first.id);
    expect(task.title, 'Water');
    expect(task.status, TaskStatus.completed);
    expect(task.recurrence!.ordinal, 0);
    expect(now.tasks.singleWhere((t) => t.id != first.id).status.isOpen, true);
  });

  test('a failed replace changes nothing', () async {
    final (original, doc) = await changed();
    await db.customStatement(
      "CREATE TRIGGER fail BEFORE INSERT ON outbox "
      "BEGIN SELECT RAISE(ABORT, 'injected'); END",
    );
    await expectLater(
      repo.importBackup(doc, onDifferent: RestoreChoice.replace),
      throwsA(anything),
    );
    expect((await read(original.id)).title, 'Changed');
  });

  test('progress counts every item once and ends at the total', () async {
    final (_, doc) = await changed();
    for (final choice in RestoreChoice.values) {
      final seen = <(int, int)>[];
      await repo.importBackup(
        doc,
        onDifferent: choice,
        onProgress: (done, total) => seen.add((done, total)),
      );
      expect(seen.last.$2, 2);
      expect(seen.map((s) => s.$1), [1, 2], reason: choice.name);
    }
  });

  test('an added extension never hits a file nobody was asked about', () async {
    final folder = await Directory.systemTemp.createTemp('dourstuff-test-');
    addTearDown(() => folder.delete(recursive: true));
    final chosen = '${folder.path}/mine';
    expect(await backupTarget('$chosen.json'), '$chosen.json');
    expect(await backupTarget(chosen), '$chosen.json');
    await File('$chosen.json').writeAsString('old');
    expect(await backupTarget(chosen), '$chosen-2.json');
    // Chosen with its extension, the dialog has asked.
    expect(await backupTarget('$chosen.json'), '$chosen.json');
  });

  test('a chosen file is replaced only when everything was written', () async {
    final folder = await Directory.systemTemp.createTemp('dourstuff-test-');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/mine.json');
    await file.writeAsString('old');
    await replaceFile(file, 'new');
    expect(await file.readAsString(), 'new');
    expect(folder.listSync(), hasLength(1));
    final blocked = File('${folder.path}/dir.json');
    await Directory(blocked.path).create();
    await expectLater(replaceFile(blocked, 'x'), throwsA(isA<IOException>()));
    expect(folder.listSync(), hasLength(2));
  });
}
