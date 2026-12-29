import 'dart:convert';
import 'dart:io';

import 'package:dourstuff/data/local/account_task_repository.dart';
import 'package:dourstuff/data/time_policy.dart';
import 'package:dourstuff/domain/account_sync_rpc.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter_test/flutter_test.dart';

import 'account_sync_worker_test.dart' show Client, FakeServer, start;
import 'account_task_repository_test.dart' show FixedClock;

void main() {
  late Directory dir;
  late FakeServer server;
  final clients = <Client>[];
  final clock = FixedClock();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('account-recurrence-');
    server = FakeServer()..detectConflicts = true;
    clock.now = start;
  });
  tearDown(() async {
    for (final client in clients) {
      await client.close();
    }
    clients.clear();
    await dir.delete(recursive: true);
  });

  Future<(Client, AccountTaskRepository)> client(String name) async {
    final c = Client(File('${dir.path}/$name.sqlite'), server);
    await c.open();
    clients.add(c);
    await c.sync();
    return (c, AccountTaskRepository(c.store, clock: clock));
  }

  Future<List<Task>> all(AccountTaskRepository tasks) async =>
      (await tasks.readWorkspace()).tasks.toList()
        ..sort((a, b) => '${a.due.date}'.compareTo('${b.due.date}'));

  Future<List<String>> shown(AccountTaskRepository tasks) async => [
    for (final t in await all(tasks))
      '${t.title} ${t.due.date} ${t.status.name}',
  ];

  Future<List<String>> commands(Client c) async => [
    for (final row
        in await c.db
            .customSelect(
              'SELECT envelope_json FROM account_operations ORDER BY sequence',
            )
            .get())
      (jsonDecode(row.read<String>('envelope_json')) as Map)['command']
          as String,
  ];

  /// Nothing this client wrote was set aside, here or by the server.
  Future<void> clean(Client c, AccountTaskRepository tasks) async {
    expect(await tasks.conflicts(), isEmpty);
    expect((await c.store.syncState()).unreconciled, isFalse);
  }

  TaskDraft daily({int? count, String title = 'Water'}) => TaskDraft(
    title: title,
    description: 'Balcony',
    priority: TaskPriority.high,
    due: Due.date(CivilDate(2027, 1, 1)),
    milestones: const [
      Milestone(title: 'Fill'),
      Milestone(title: 'Pour'),
    ],
    repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily, count: count),
    reminders: const [
      ReminderRule(unit: ReminderUnit.minutes, value: 30, zone: 'UTC'),
      ReminderRule(unit: ReminderUnit.days, value: 1, zone: 'UTC'),
    ],
  );

  test('completing creates the next occurrence with its content', () async {
    final (a, tasks) = await client('a');
    final tag = await tasks.saveTag('Home');
    var task = await tasks.saveTask(daily()..tagIds.add(tag));
    expect(task.recurrence!.isHead, isTrue);
    expect(task.recurrence!.ordinal, 0);
    expect(task.reminders.map((r) => r.key), ['minutes:30', 'days:1']);

    await tasks.setCompleted(task.id, completed: true);
    final list = await all(tasks);
    expect(await shown(tasks), [
      'Water 2027-01-01 completed',
      'Water 2027-01-02 todo',
    ]);
    final next = list.last;
    expect(next.description, 'Balcony');
    expect(next.priority, TaskPriority.high);
    expect(next.milestones.map((m) => m.title), ['Fill', 'Pour']);
    expect(next.milestones.every((m) => m.completedAt == null), isTrue);
    expect(next.tags.single.id, tag);
    expect(next.reminders.map((r) => r.key), ['minutes:30', 'days:1']);
    expect(next.recurrence!.ordinal, 1);
    expect(next.recurrence!.isHead, isTrue);
    expect(list.first.recurrence!.isHead, isFalse);

    // The same on a second device, with nothing set aside.
    await a.sync();
    final (b, other) = await client('b');
    expect(await shown(other), await shown(tasks));
    final copy = (await all(other)).last;
    expect(copy.milestones.map((m) => m.title), ['Fill', 'Pour']);
    expect(copy.reminders.map((r) => r.id), next.reminders.map((r) => r.id));
    expect(copy.recurrence!.toJson(), next.recurrence!.toJson());
    await clean(a, tasks);
    await clean(b, other);
  });

  test('reopening hides an untouched next occurrence, and only that', () async {
    final (a, tasks) = await client('a');
    final task = await tasks.saveTask(daily());
    await tasks.setCompleted(task.id, completed: true);
    await tasks.setCompleted(task.id, completed: false);
    expect(await shown(tasks), ['Water 2027-01-01 todo']);
    expect((await all(tasks)).single.recurrence!.isHead, isTrue);
    await a.sync();
    expect(await shown(tasks), ['Water 2027-01-01 todo']);
    final (_, other) = await client('b');
    expect(await shown(other), ['Water 2027-01-01 todo']);

    // Completing again shows the same one; it is not generated twice.
    final before = (await commands(a)).length;
    await tasks.setCompleted(task.id, completed: true);
    expect((await commands(a)).length, before + 1);
    expect(await shown(tasks), [
      'Water 2027-01-01 completed',
      'Water 2027-01-02 todo',
    ]);

    // Once its step is done it is somebody's work and stays.
    final next = (await all(tasks)).last;
    final step = next.milestones.first;
    await tasks.saveTask(
      TaskDraft.from(next)
        ..milestones[0] = Milestone(
          id: step.id,
          title: step.title,
          completedAt: start,
        ),
      base: next,
    );
    await tasks.setCompleted(task.id, completed: false);
    expect(await shown(tasks), [
      'Water 2027-01-01 todo',
      'Water 2027-01-02 todo',
    ]);
    await clean(a, tasks);
  });

  test('a next occurrence that lost a step stays when the one before is '
      'reopened', () async {
    final (a, tasks) = await client('a');
    final task = await tasks.saveTask(
      daily()
        ..milestones = [
          const Milestone(title: 'One'),
          const Milestone(title: 'Two'),
        ],
    );
    await tasks.setCompleted(task.id, completed: true);
    final next = (await all(tasks)).last;
    await tasks.saveTask(
      TaskDraft.from(next)..milestones = [next.milestones.first],
      base: next,
    );
    await tasks.setCompleted(task.id, completed: false);
    expect((await all(tasks)).map((t) => t.id), [task.id, next.id]);
    await a.sync();
    expect((await all(tasks)).last.milestones.single.title, 'One');
    await clean(a, tasks);
  });

  test('a next occurrence whose tags changed stays when the one before is '
      'reopened', () async {
    final (a, tasks) = await client('a');
    final home = await tasks.saveTag('Home');
    final task = await tasks.saveTask(daily()..tagIds.add(home));
    await tasks.setCompleted(task.id, completed: true);
    await tasks.setCompleted(task.id, completed: false);
    expect(await all(tasks), hasLength(1), reason: 'its tag was generated');
    await a.sync();
    expect(await all(tasks), hasLength(1));

    for (final wanted in [
      <String>[],
      [home, await tasks.saveTag('Garden')],
    ]) {
      await tasks.setCompleted(task.id, completed: true);
      final next = (await all(tasks)).last;
      await tasks.saveTask(TaskDraft.from(next)..tagIds = wanted, base: next);
      await tasks.setCompleted(task.id, completed: false);
      expect(await all(tasks), hasLength(2));
      await a.sync();
      expect(await all(tasks), hasLength(2));
      // As it was generated again.
      final now = (await all(tasks)).last;
      await tasks.saveTask(TaskDraft.from(now)..tagIds = [home], base: now);
      expect(await all(tasks), hasLength(1));
    }

    await clean(a, tasks);
  });

  test('two devices generate the same occurrence once', () async {
    final (a, tasks) = await client('a');
    final task = await tasks.saveTask(daily());
    await a.sync();
    final (b, other) = await client('b');

    await tasks.setCompleted(task.id, completed: true);
    await other.setCompleted(task.id, completed: true);
    final nextId = (await all(tasks)).last.id;
    expect((await all(other)).last.id, nextId);
    await a.sync();
    // Changed on one device before the other's copy arrives.
    final next = (await all(tasks)).last;
    await tasks.saveTask(
      TaskDraft.from(next)..title = 'Water twice',
      base: next,
    );
    await a.sync();
    await b.sync();
    await a.sync();
    expect(await shown(tasks), [
      'Water 2027-01-01 completed',
      'Water twice 2027-01-02 todo',
    ]);
    expect(await shown(other), await shown(tasks));
    await clean(a, tasks);
    await clean(b, other);
  });

  test('a generation waiting to be sent adopts what was downloaded', () async {
    final (a, tasks) = await client('a');
    final task = await tasks.saveTask(daily());
    await a.sync();
    final (b, other) = await client('b');
    await tasks.setCompleted(task.id, completed: true);
    await a.sync();
    final next = (await all(tasks)).last;
    await tasks.saveTask(
      TaskDraft.from(next)..title = 'Water twice',
      base: next,
    );
    await a.sync();

    await other.setCompleted(task.id, completed: true);
    // Its changes are refused for now, so it only downloads.
    server.refuse = (call) =>
        call == 'apply' ? SyncFailureCode.unavailable : null;
    await b.sync();
    expect((await all(other)).last.title, anyOf('Water', 'Water twice'));
    server.refuse = null;
    await b.sync();
    expect((await all(other)).last.title, 'Water twice');
    await clean(b, other);
  });

  test('rules end by count, skip advances, and ending keeps tasks', () async {
    final (a, tasks) = await client('a');
    final task = await tasks.saveTask(daily(count: 2));
    await tasks.skipOccurrence(task.id);
    expect(await shown(tasks), [
      'Water 2027-01-01 cancelled',
      'Water 2027-01-02 todo',
    ]);
    expect((await all(tasks)).first.recurrence!.skipReason, 'skipped');
    await expectLater(tasks.skipOccurrence(task.id), throwsStateError);
    await tasks.setCompleted((await all(tasks)).last.id, completed: true);
    expect(await shown(tasks), hasLength(2));

    final running = await tasks.saveTask(daily(title: 'Run'));
    final ended = await tasks.saveTask(
      TaskDraft.from(running)..repeat = null,
      base: running,
      scope: RecurrenceScope.thisAndFuture,
    );
    expect(ended.recurrence, isNull);
    await tasks.setCompleted(running.id, completed: true);
    expect((await all(tasks)).where((t) => t.title == 'Run'), hasLength(1));
    await a.sync();
    await clean(a, tasks);
  });

  test('this and future changes the series; this one only does not', () async {
    final (a, tasks) = await client('a');
    var task = await tasks.saveTask(daily());
    task = await tasks.saveTask(
      TaskDraft.from(task)..title = 'Only today',
      base: task,
    );
    await tasks.setCompleted(task.id, completed: true);
    var next = (await all(tasks)).last;
    expect(next.title, 'Water');

    // The rule and the content change from here on.
    next = await tasks.saveTask(
      TaskDraft.from(next)
        ..title = 'Water less'
        ..repeat = RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          interval: 3,
        ),
      base: next,
      scope: RecurrenceScope.thisAndFuture,
    );
    expect(next.recurrence!.ordinal, 0);
    expect(next.recurrence!.isHead, isTrue);
    await tasks.setCompleted(next.id, completed: true);
    expect(await shown(tasks), [
      'Only today 2027-01-01 completed',
      'Water less 2027-01-02 completed',
      'Water less 2027-01-05 todo',
    ]);
    // Only the newest occurrence may change the future.
    final old = (await all(tasks)).first;
    await expectLater(
      tasks.saveTask(
        TaskDraft.from(old)..title = 'No',
        base: old,
        scope: RecurrenceScope.thisAndFuture,
      ),
      throwsArgumentError,
    );
    await a.sync();
    await clean(a, tasks);
    final (_, other) = await client('b');
    expect(await shown(other), await shown(tasks));
  });

  test('a future change replaces an occurrence waiting out of sight', () async {
    final (a, tasks) = await client('a');
    final task = await tasks.saveTask(daily());
    await tasks.setCompleted(task.id, completed: true);
    await tasks.setCompleted(task.id, completed: false);
    final open = (await all(tasks)).single;
    await tasks.saveTask(
      TaskDraft.from(open)..title = 'Water all',
      base: open,
      scope: RecurrenceScope.thisAndFuture,
    );
    await tasks.setCompleted(task.id, completed: true);
    expect(await shown(tasks), [
      'Water all 2027-01-01 completed',
      'Water all 2027-01-02 todo',
    ]);
    await a.sync();
    await clean(a, tasks);
    expect(await shown(tasks), hasLength(2));
  });

  test('a series moved on elsewhere continues in its new segment', () async {
    final (a, tasks) = await client('a');
    final task = await tasks.saveTask(daily());
    await a.sync();
    final (b, other) = await client('b');
    final open = (await all(tasks)).single;
    await tasks.saveTask(
      TaskDraft.from(open)
        ..repeat = RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          interval: 2,
        ),
      base: open,
      scope: RecurrenceScope.thisAndFuture,
    );
    await other.setCompleted(task.id, completed: true);
    await a.sync();
    await b.sync();
    // The other device's occurrence of the old rule exists; closing it
    // continues the rule that runs now instead of the one it came from.
    final stale = (await all(other)).last;
    expect('${stale.due.date}', '2027-01-02');
    await other.setCompleted(stale.id, completed: true);
    expect((await shown(other)).last, 'Water 2027-01-03 todo');
    await b.sync();
    await clean(b, other);
  });

  test('reminders added on two devices coexist, one of each offset', () async {
    final (a, tasks) = await client('a');
    final task = await tasks.saveTask(
      TaskDraft(title: 'Call', due: Due.date(CivilDate(2027, 1, 1))),
    );
    await a.sync();
    final (b, other) = await client('b');
    ReminderRule before(int minutes) =>
        ReminderRule(unit: ReminderUnit.minutes, value: minutes, zone: 'UTC');
    Future<void> add(AccountTaskRepository to, List<int> minutes) async {
      final base = (await all(to)).single;
      await to.saveTask(
        TaskDraft.from(base)..reminders.addAll(minutes.map(before)),
        base: base,
      );
    }

    await add(tasks, [0, 10, 20]);
    await add(other, [10, 30, 40, 50]);
    await a.sync();
    await b.sync();
    await a.sync();
    final here = (await all(tasks)).single.reminders;
    final there = (await all(other)).single.reminders;
    expect(here, hasLength(5));
    expect(here.map((r) => r.id), there.map((r) => r.id));

    // Removing the offset both added removes both copies.
    if (here.any((r) => r.value == 10)) {
      final base = (await all(tasks)).single;
      final saved = await tasks.saveTask(
        TaskDraft.from(base)..reminders.removeWhere((r) => r.value == 10),
        base: base,
      );
      expect(saved.reminders.any((r) => r.value == 10), isFalse);
    }
    await a.sync();
    await clean(a, tasks);
    expect(task.id, (await all(tasks)).single.id);
  });

  test(
    'snooze replicates, ends with the open spell and is versioned',
    () async {
      final (a, tasks) = await client('a');
      final task = await tasks.saveTask(
        TaskDraft(title: 'Call', due: Due.date(CivilDate(2027, 1, 1))),
      );
      final until = start.add(const Duration(hours: 2));
      await tasks.snoozeTask(task.id, until);
      await a.sync();
      final (b, other) = await client('b');
      expect((await all(other)).single.snoozedUntil, until);
      await expectLater(
        tasks.snoozeTask(task.id, start.subtract(const Duration(minutes: 1))),
        throwsArgumentError,
      );
      await other.setCompleted(task.id, completed: true);
      expect((await all(other)).single.snoozedUntil, isNull);
      await expectLater(other.snoozeTask(task.id, until), throwsStateError);
      await other.setCompleted(task.id, completed: false);
      expect((await all(other)).single.snoozedUntil, isNull);
      await b.sync();
      await a.sync();
      expect((await all(tasks)).single.snoozedUntil, isNull);
      await clean(a, tasks);
      await clean(b, other);
    },
  );

  test('two snoozes conflict and the choice is described', () async {
    final (a, tasks) = await client('a');
    final task = await tasks.saveTask(
      TaskDraft(title: 'Call', due: Due.date(CivilDate(2027, 1, 1))),
    );
    await a.sync();
    await tasks.snoozeTask(task.id, start.add(const Duration(hours: 1)));
    await a.sync();
    final (b, other) = await client('b');
    await tasks.snoozeTask(task.id, start.add(const Duration(hours: 2)));
    await other.snoozeTask(task.id, start.add(const Duration(hours: 3)));
    await a.sync();
    await b.sync();
    final conflict = (await other.conflicts()).single;
    expect(conflict.subject, 'Task "Call"');
    expect(conflict.field, 'Snooze');
    expect(conflict.mine, startsWith('Until '));
    expect(conflict.canKeepMine, isTrue);
    await other.keepMine(conflict.id);
    await b.sync();
    expect(
      (await all(other)).single.snoozedUntil,
      start.add(const Duration(hours: 3)),
    );
    await clean(b, other);
  });

  test('version 3 envelopes say so; earlier commands keep version 2', () async {
    final (a, tasks) = await client('a');
    final task = await tasks.saveTask(daily());
    await tasks.setCompleted(task.id, completed: true);
    final versions = <String, int>{};
    for (final row
        in await a.db
            .customSelect('SELECT envelope_json FROM account_operations')
            .get()) {
      final json = jsonDecode(row.read<String>('envelope_json')) as Map;
      versions[json['command'] as String] = json['protocol_version'] as int;
    }
    // Sent only when the new steps' random IDs do not already sort that way.
    versions.remove('task.milestone_order');
    expect(versions, {
      'task.create': 2,
      'milestone.create': 2,
      'task.status': 2,
      'reminder.create': 3,
      'series.create': 3,
      'task.occurrence': 3,
      'task.generate': 3,
      'milestone.generate': 3,
      'reminder.generate': 3,
    });
  });

  test('timed repeats keep their wall time across a clock change', () async {
    final (_, tasks) = await client('a');
    final task = await tasks.saveTask(
      TaskDraft(
        title: 'Stand-up',
        due: TimePolicy.resolve('2027-04-03', '09:00', 'Pacific/Auckland'),
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
      ),
    );
    await tasks.setCompleted(task.id, completed: true);
    final next = (await tasks.readWorkspace()).tasks.singleWhere(
      (t) => t.status.isOpen,
    );
    expect(next.due.wallTime, '2027-04-04T09:00');
    expect(
      next.due.instant!.difference(task.due.instant!),
      const Duration(hours: 25),
    );
  });

  test('a template too large for one operation is refused whole', () async {
    final (a, tasks) = await client('a');
    await expectLater(
      tasks.saveTask(
        TaskDraft(
          title: 'Big',
          due: Due.date(CivilDate(2027, 1, 1)),
          milestones: [
            for (var i = 0; i < 60; i++) Milestone(title: '$i ${'x' * 450}'),
          ],
          repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
        ),
      ),
      throwsArgumentError,
    );
    expect(await commands(a), isEmpty);
  });
}
