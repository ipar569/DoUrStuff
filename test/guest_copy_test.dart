// The one-time copy of the guest profile into an account.
import 'dart:io';

import 'package:drift/native.dart';
import 'package:dourstuff/data/backup_codec.dart';
import 'package:dourstuff/data/local/account_task_repository.dart';
import 'package:dourstuff/data/local/database.dart'
    show AppDatabase, prepareSqlite;
import 'package:dourstuff/data/local/guest_copy.dart';
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/domain/account_task_validation.dart';
import 'package:dourstuff/domain/query.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter_test/flutter_test.dart';

import 'account_sync_worker_test.dart' show Client, FakeServer, start;
import 'account_task_repository_test.dart' show FixedClock;

void main() {
  late Directory dir;
  late FakeServer server;
  late AppDatabase guestFile;
  late LocalTaskRepository guest;
  final clients = <Client>[];
  final clock = FixedClock();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('guest-copy-');
    server = FakeServer()..detectConflicts = true;
    clock.now = start;
    guestFile = AppDatabase(
      NativeDatabase.memory(setup: (db) => prepareSqlite(db, null)),
    );
    await guestFile.initializeProfile('guest');
    guest = LocalTaskRepository(guestFile, clock: clock);
  });
  tearDown(() async {
    for (final client in clients) {
      await client.close();
    }
    clients.clear();
    await guestFile.close();
    await dir.delete(recursive: true);
  });

  Future<(Client, AccountTaskRepository)> client(String name) async {
    final c = Client(File('${dir.path}/$name.sqlite'), server);
    await c.open();
    clients.add(c);
    await c.sync();
    return (c, AccountTaskRepository(c.store, clock: clock));
  }

  Future<GuestSource> source() =>
      GuestSource.read(guestFile, guest.readWorkspace);

  Future<Task> only(AccountTaskRepository tasks, String title) async =>
      (await tasks.readWorkspace()).tasks.singleWhere((t) => t.title == title);

  test(
    'copies everything once and leaves the guest profile as it was',
    () async {
      final home = await guest.saveTag('Home');
      final work = await guest.saveTag('Work');
      final view = await guest.saveView(
        'At home',
        TaskQuery(tags: {home, work}),
      );
      await guest.setDefaultView(view);
      final full = await guest.saveTask(
        TaskDraft(
          title: 'Everything',
          description: 'Line one\nLine two',
          priority: TaskPriority.high,
          due: Due.date(CivilDate(2027, 3, 4)),
          estimateMinutes: 45,
          tagIds: [home, work],
          milestones: [
            const Milestone(title: 'First'),
            Milestone(title: 'Second', completedAt: start),
            const Milestone(title: 'Third'),
          ],
          reminders: const [
            ReminderRule(unit: ReminderUnit.minutes, value: 30, zone: 'UTC'),
          ],
        ),
      );
      final until = start.add(const Duration(days: 2));
      await guest.snoozeTask(full.id, until);
      clock.now = start.add(const Duration(hours: 1));
      final closed = await guest.saveTask(TaskDraft(title: 'Closed'));
      await guest.setCompleted(closed.id, completed: true);
      final gone = await guest.saveTask(TaskDraft(title: 'Deleted'));
      await guest.deleteTasks([gone.id]);
      final before = await guest.readWorkspace();

      final (a, tasks) = await client('a');
      // The account uses one of the names already.
      final accountHome = await tasks.saveTag('home');
      final from = await source();
      expect(await tasks.guestCopied(from.lineage), isFalse);

      final plan = await tasks.previewGuestCopy(from);
      expect(
        (plan.tasks, plan.tags, plan.mergedTags, plan.views),
        (2, 1, 1, 1),
      );
      expect((await tasks.readWorkspace()).tasks, isEmpty, reason: 'a preview');

      final steps = <(int, int)>[];
      final report = await tasks.copyGuest(
        from,
        progress: (n, total) => steps.add((n, total)),
      );
      expect(steps, [(0, 2), (1, 2), (2, 2)]);
      expect((report.tasks, report.tags, report.views), (2, 1, 1));
      expect([
        ...report.shortened,
        ...report.cleaned,
        ...report.notRepeating,
        ...report.refused,
      ], isEmpty);
      expect(await tasks.guestCopied(from.lineage), isTrue);

      await a.sync();
      expect(await tasks.conflicts(), isEmpty);
      expect((await a.store.syncState()).unreconciled, isFalse);
      final (_, other) = await client('b');
      for (final side in [tasks, other]) {
        final copied = await only(side, 'Everything');
        expect(copied.id, full.id);
        expect(copied.description, 'Line one\nLine two');
        expect(copied.priority, TaskPriority.high);
        expect('${copied.due.date}', '2027-03-04');
        expect(copied.estimateMinutes, 45);
        expect(copied.tags.map((t) => t.id), {accountHome, work});
        expect(copied.milestones.map((m) => (m.id, m.title)), [
          for (final m in full.milestones) (m.id, m.title),
        ]);
        expect(copied.milestones[1].completedAt, start);
        expect(copied.reminders.single.id, full.reminders.single.id);
        expect(copied.snoozedUntil, until);
        expect((await only(side, 'Closed')).completedAt, clock.now);
        final workspace = await side.readWorkspace();
        expect(workspace.tasks, hasLength(2));
        expect(workspace.defaultViewId, view);
        expect(workspace.views.single.query.tags, {accountHome, work});
      }
      expect((await only(tasks, 'Everything')).createdAt, start);

      final after = await guest.readWorkspace();
      expect(
        BackupCodec.encode(after, exportId: full.id, exportedAt: start),
        BackupCodec.encode(before, exportId: full.id, exportedAt: start),
      );
    },
  );

  test('a description over the account limit is shortened with a note, never '
      'silently', () async {
    const limit = maxAccountDescriptionUnits;
    // The cut would fall inside a character of two units.
    final long =
        '${'x' * (limit - GuestCopy.shortenedNote.length - 1)}😀'
        '${'tail ' * 1000}';
    await guest.saveTask(TaskDraft(title: 'Long', description: long));
    await guest.saveTask(TaskDraft(title: 'Exact', description: 'y' * limit));
    await guest.saveTask(TaskDraft(title: 'Bell', description: 'a\u0007b\tc'));
    final (a, tasks) = await client('a');
    final from = await source();
    final plan = await tasks.previewGuestCopy(from);
    expect(plan.shortened, ['Long']);
    expect(plan.cleaned, ['Bell']);
    final report = await tasks.copyGuest(from);
    expect(report.shortened, ['Long']);
    expect(report.tasks, 3);

    final copied = (await only(tasks, 'Long')).description;
    expect(copied.length, lessThanOrEqualTo(limit));
    expect(copied, endsWith(GuestCopy.shortenedNote));
    expect(accountDescriptionProblem(copied), isNull);
    expect(copied, startsWith('xxx'));
    expect((await only(tasks, 'Exact')).description, 'y' * limit);
    expect((await only(tasks, 'Bell')).description, 'a b\tc');
    expect(
      (await guest.readWorkspace()).tasks
          .singleWhere((t) => t.title == 'Long')
          .description,
      long,
    );
    await a.sync();
    expect((await a.store.syncState()).unreconciled, isFalse);
  });

  test('a repeating task continues from its open occurrence', () async {
    var task = await guest.saveTask(
      TaskDraft(
        title: 'Water',
        due: Due.date(CivilDate(2027, 1, 1)),
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily, count: 4),
        milestones: const [Milestone(title: 'Fill')],
        reminders: const [
          ReminderRule(unit: ReminderUnit.days, value: 1, zone: 'UTC'),
        ],
      ),
    );
    await guest.setCompleted(task.id, completed: true);
    final (a, tasks) = await client('a');
    final report = await tasks.copyGuest(await source());
    expect((report.tasks, report.repeating), (2, 1));

    Future<List<String>> shown(AccountTaskRepository side) async => [
      for (final t in (await side.readWorkspace()).tasks)
        '${t.due.date} ${t.status.name} '
            '${t.recurrence == null ? '-' : t.recurrence!.rule.count}',
    ]..sort();
    expect(await shown(tasks), ['2027-01-01 completed -', '2027-01-02 todo 3']);

    for (final day in ['2027-01-02', '2027-01-03', '2027-01-04']) {
      task = (await tasks.readWorkspace()).tasks.singleWhere(
        (t) => '${t.due.date}' == day,
      );
      expect(task.milestones.single.title, 'Fill');
      expect(task.reminders.single.key, 'days:1');
      await tasks.setCompleted(task.id, completed: true);
    }
    final all = (await tasks.readWorkspace()).tasks;
    expect(all, hasLength(4), reason: 'the total of the rule is kept');
    await a.sync();
    expect(await tasks.conflicts(), isEmpty);
    final (_, other) = await client('b');
    expect(await shown(other), await shown(tasks));
  });

  test(
    'an interrupted copy continues without copying anything twice',
    () async {
      final tag = await guest.saveTag('Tag');
      for (var i = 0; i < 6; i++) {
        await guest.saveTask(TaskDraft(title: 'Task $i', tagIds: [tag]));
      }
      final (a, first) = await client('a');
      final from = await source();
      // The app goes away after the third task.
      await expectLater(
        first.copyGuest(
          from,
          progress: (n, _) {
            if (n == 3) first.close();
          },
        ),
        throwsStateError,
      );
      final tasks = AccountTaskRepository(a.store, clock: clock);
      expect(await tasks.guestCopied(from.lineage), isFalse);
      final some = (await tasks.readWorkspace()).tasks.length;
      expect(some, inInclusiveRange(1, 5));
      // One of them is deleted in the account before the copy continues.
      final removed = (await tasks.readWorkspace()).tasks.first;
      await tasks.deleteTasks([removed.id]);
      await tasks.saveTag('Renamed', id: tag);

      final report = await tasks.copyGuest(from);
      expect(report.tasks, 6 - some);
      expect(report.existingTasks, some);
      final workspace = await tasks.readWorkspace();
      expect(workspace.tasks, hasLength(5));
      expect(workspace.tasks.any((t) => t.id == removed.id), isFalse);
      expect(workspace.tags.single.name, 'Renamed');
      expect(await tasks.guestCopied(from.lineage), isTrue);
      await a.sync();
      expect((await a.store.syncState()).unreconciled, isFalse);
    },
  );

  test('is refused before the account was downloaded', () async {
    await guest.createTask('Waiting');
    final c = Client(File('${dir.path}/new.sqlite'), server);
    await c.open();
    clients.add(c);
    final tasks = AccountTaskRepository(c.store, clock: clock);
    final from = await source();
    await expectLater(
      tasks.previewGuestCopy(from),
      throwsA(isA<GuestCopyNotReady>()),
    );
    await expectLater(tasks.copyGuest(from), throwsA(isA<GuestCopyNotReady>()));
    expect((await tasks.readWorkspace()).tasks, isEmpty);
  });

  test('a repeat an account cannot hold is copied as a plain task', () async {
    await guest.saveTask(
      TaskDraft(
        title: 'Many steps',
        due: Due.date(CivilDate(2027, 1, 1)),
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
        milestones: [
          for (var i = 0; i < 60; i++) Milestone(title: '$i ${'s' * 480}'),
        ],
      ),
    );
    final (a, tasks) = await client('a');
    final report = await tasks.copyGuest(await source());
    expect(report.notRepeating, ['Many steps']);
    final copied = await only(tasks, 'Many steps');
    expect(copied.recurrence, isNull);
    expect(copied.milestones, hasLength(60));
    expect(copied.milestones.first.title, startsWith('0 '));
    expect(copied.milestones.last.title, startsWith('59 '));
    await a.sync();
    expect((await a.store.syncState()).unreconciled, isFalse);
  });

  test(
    'a backup of an account with repeating tasks restores as a guest',
    () async {
      final (_, tasks) = await client('a');
      final task = await tasks.saveTask(
        TaskDraft(
          title: 'Weekly',
          due: Due.date(CivilDate(2027, 1, 1)),
          repeat: RecurrenceRule(frequency: RecurrenceFrequency.weekly),
        ),
      );
      await tasks.setCompleted(task.id, completed: true);
      final next = (await tasks.readWorkspace()).tasks.singleWhere(
        (t) => t.status.isOpen,
      );
      // A new schedule from here on: two segments.
      await tasks.saveTask(
        TaskDraft.from(next)
          ..repeat = RecurrenceRule(frequency: RecurrenceFrequency.daily),
        base: next,
        scope: RecurrenceScope.thisAndFuture,
      );
      final json = BackupCodec.encode(
        await tasks.readWorkspace(),
        exportId: task.id,
        exportedAt: start,
      );
      await guest.importBackup(BackupCodec.decode(json));
      final head = (await guest.readWorkspace()).tasks.singleWhere(
        (t) => t.status.isOpen,
      );
      expect(head.recurrence!.isHead, isTrue);
      await guest.setCompleted(head.id, completed: true);
      expect(
        (await guest.readWorkspace()).tasks
            .where((t) => t.status.isOpen)
            .map((t) => '${t.due.date}'),
        ['2027-01-09'],
      );
    },
  );
}
