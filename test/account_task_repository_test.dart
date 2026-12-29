import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:dourstuff/app/account_preview.dart';
import 'package:dourstuff/app/app.dart';
import 'package:dourstuff/data/local/account_store.dart';
import 'package:dourstuff/data/local/account_task_repository.dart';
import 'package:dourstuff/data/local/database.dart'
    show AppDatabase, prepareSqlite;
import 'package:dourstuff/data/sync/account_sync_worker.dart';
import 'package:dourstuff/domain/account_sync.dart';
import 'package:dourstuff/domain/account_sync_rpc.dart';
import 'package:dourstuff/domain/ports.dart';
import 'package:dourstuff/domain/query.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'account_sync_worker_test.dart'
    show Client, FakeSchedule, FakeServer, epoch, id, owner, start;

final class FixedClock implements Clock {
  DateTime now = start;
  @override
  DateTime nowUtc() => now;
}

/// A token shaped like the local backend's, naming the synthetic [owner].
/// It is never verified in these tests and grants nothing anywhere.
String fakeToken([String? subject]) {
  String part(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({'sub': subject ?? owner})}.x';
}

/// The stores here run on a database isolate, so a stream delivery is real
/// time: wait for it, with a bound.
Future<void> until(bool Function() reached, String what) async {
  final give = DateTime.now().add(const Duration(seconds: 10));
  while (!reached()) {
    if (DateTime.now().isAfter(give)) fail('Never happened: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late Directory dir;
  late FakeServer server;
  final clients = <Client>[];
  final clock = FixedClock();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('account-read-model-');
    // Workers that read the real clock need a server at the real time: its
    // snapshots expire a day after the server's own time.
    server = FakeServer()..now = DateTime.now().toUtc();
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
    return (c, AccountTaskRepository(c.store, clock: clock));
  }

  Future<List<Map<String, Object?>>> operations(Client c) async => [
    for (final row
        in await c.db
            .customSelect(
              'SELECT envelope_json, transport_state FROM account_operations ORDER BY sequence',
            )
            .get())
      {
        ...jsonDecode(row.read<String>('envelope_json'))
            as Map<String, Object?>,
        'state': row.read<String>('transport_state'),
      },
  ];

  /// Every field of every operation the device wrote projects as applied.
  Future<void> expectAllApplied(Client c, String task) async {
    final projection = await c.store.projection(
      SyncEntity(SyncEntityKind.task, [task]),
    );
    for (final proposal in projection.proposals) {
      expect(
        {
          ...proposal.outcomes.values,
          ...proposal.projectedOutcomes.values.map((d) => d.name),
        },
        everyElement(anyOf('applied', 'equivalent')),
        reason: proposal.operation.command,
      );
    }
  }

  test('a profile without a snapshot is empty and refuses a task', () async {
    final (a, tasks) = await client('a');
    expect((await tasks.readWorkspace()).tasks, isEmpty);
    await expectLater(tasks.createTask('Too early'), throwsStateError);
    expect(await operations(a), isEmpty);
  });

  test('create, edit and status show at once and name what was seen', () async {
    final (a, tasks) = await client('a');
    await a.sync();
    final seen = <List<String>>[];
    final sub = tasks.watchWorkspace().listen(
      (w) => seen.add([for (final t in w.tasks) '${t.title}/${t.status.name}']),
    );
    await until(() => seen.isNotEmpty, 'first read');
    expect(seen, [<String>[]]);

    await tasks.createTask('  Water the plants ');
    await until(() => seen.last.isNotEmpty, 'created task shown');
    expect(seen.last, ['Water the plants/todo']);
    var task = (await tasks.readWorkspace()).tasks.single;
    expect(task.createdAt, start);
    expect(task.description, '');
    expect(task.due.kind, 'none');

    // Before any upload: the edit rests on the pending creation.
    clock.now = start.add(const Duration(minutes: 5));
    final draft = TaskDraft.from(task)
      ..title = 'Water all plants'
      ..description = 'Balcony first'
      ..priority = TaskPriority.high
      ..estimateMinutes = 15
      ..due = Due.date(CivilDate(2026, 12, 24));
    task = await tasks.saveTask(draft, base: task);
    expect(task.title, 'Water all plants');
    expect(task.description, 'Balcony first');
    expect(task.priority, TaskPriority.high);
    expect(task.estimateMinutes, 15);
    expect(task.due.date.toString(), '2026-12-24');
    expect(task.updatedAt, clock.now);
    var ops = await operations(a);
    expect(ops.map((o) => o['command']), ['task.create', 'task.edit']);
    final edit = ops[1]['patches'] as Map;
    expect(edit.keys, {
      'title',
      'description',
      'priority',
      'estimate_minutes',
      'due',
    });
    expect(edit['title']['base'], {
      'kind': 'predecessor',
      'operation_id': ops[0]['operation_id'],
      'sequence': 1,
      'value': 'Water the plants',
    });
    expect(edit['description']['base'], {'kind': 'absent'});

    await tasks.setCompleted(task.id, completed: true);
    await tasks.setCompleted(task.id, completed: true); // Already so.
    await until(
      () => seen.last.single == 'Water all plants/completed',
      'completion shown',
    );
    ops = await operations(a);
    expect(ops.map((o) => o['command']), [
      'task.create',
      'task.edit',
      'task.status',
    ]);
    expect((ops[2]['patches'] as Map)['status_group'], {
      'base': {
        'kind': 'predecessor',
        'operation_id': ops[0]['operation_id'],
        'sequence': 1,
        'value': {'status': 'todo', 'completed_at': null},
      },
      'value': {
        'status': 'completed',
        'completed_at': clock.now.millisecondsSinceEpoch,
      },
    });
    await expectAllApplied(a, task.id);

    expect(await a.sync(), SyncPhase.idle);
    expect((await operations(a)).map((o) => o['state']), [
      'acknowledged',
      'acknowledged',
      'acknowledged',
    ]);
    expect(seen.last, ['Water all plants/completed']);

    // After download: the edit rests on the accepted revision.
    task = (await tasks.readWorkspace()).tasks.single;
    await tasks.setCompleted(task.id, completed: false);
    final reopen = (await operations(a)).last['patches'] as Map;
    expect(reopen['status_group']['base']['kind'], 'observed');
    expect(reopen['status_group']['base']['revision'], 3);
    expect(reopen['status_group']['value'], {
      'status': 'todo',
      'completed_at': null,
    });
    await expectAllApplied(a, task.id);
    await sub.cancel();
  });

  test(
    'an acknowledged value not yet downloaded is based on its receipt',
    () async {
      final (a, tasks) = await client('a');
      await a.sync();
      await tasks.createTask('First');
      server.refuse = (call) =>
          call == 'pull' ? SyncFailureCode.unavailable : null;
      expect(await a.sync(), SyncPhase.retrying);
      expect((await operations(a)).single['state'], 'acknowledged');
      var task = (await tasks.readWorkspace()).tasks.single;
      expect(task.title, 'First');
      task = await tasks.saveTask(
        TaskDraft.from(task)..title = 'Second',
        base: task,
      );
      expect(task.title, 'Second');
      final base =
          ((await operations(a)).last['patches'] as Map)['title']['base']
              as Map;
      expect(base, {'kind': 'observed', 'revision': 1, 'value': 'First'});
      await expectAllApplied(a, task.id);
      server.refuse = null;
      expect(await a.sync(), SyncPhase.idle);
      expect((await tasks.readWorkspace()).tasks.single.title, 'Second');
    },
  );

  test('a second device sees changes without being asked to read', () async {
    final (a, first) = await client('a');
    final (b, second) = await client('b');
    await a.sync();
    await b.sync();
    final seen = <List<String>>[];
    final sub = second.watchWorkspace().listen(
      (w) => seen.add([for (final t in w.tasks) '${t.title}/${t.status.name}']),
    );
    await until(() => seen.isNotEmpty, 'first read');
    await first.createTask('Shared');
    await a.sync();
    expect((await second.readWorkspace()).tasks, isEmpty);
    expect(seen.last, isEmpty, reason: 'b has not synced yet');

    await b.sync();
    await until(() => seen.last.isNotEmpty, 'downloaded task shown');
    expect(seen.last, ['Shared/todo']);
    final downloaded = (await second.readWorkspace()).tasks.single;
    expect(downloaded.createdAt, AccountTaskRepository.unknownTime);
    expect(downloaded.updatedAt, AccountTaskRepository.unknownTime);

    await second.saveTask(
      TaskDraft.from(downloaded)..title = 'Shared and renamed',
      base: downloaded,
    );
    await second.setCompleted(downloaded.id, completed: true);
    final edited = (await second.readWorkspace()).tasks.single;
    expect(
      edited.createdAt,
      AccountTaskRepository.unknownTime,
      reason: 'an edit here is not a creation here',
    );
    expect(edited.updatedAt, start);
    await b.sync();
    await a.sync();
    final onA = (await first.readWorkspace()).tasks.single;
    expect(onA.title, 'Shared and renamed');
    expect(onA.status, TaskStatus.completed);
    expect(onA.completedAt, start);
    await until(
      () => seen.last.single == 'Shared and renamed/completed',
      'own changes shown',
    );
    await expectAllApplied(a, onA.id);
    await expectAllApplied(b, onA.id);
    await sub.cancel();
  });

  test(
    'an edit of a field that changed since the editor opened is refused',
    () async {
      final (a, tasks) = await client('a');
      await a.sync();
      await tasks.createTask('Original');
      final opened = (await tasks.readWorkspace()).tasks.single;
      await tasks.saveTask(
        TaskDraft.from(opened)..title = 'Newer',
        base: opened,
      );
      final before = (await operations(a)).length;

      await expectLater(
        tasks.saveTask(TaskDraft.from(opened)..title = 'Stale', base: opened),
        throwsStateError,
      );
      // A field the stale editor did not touch does not block its other edit.
      final saved = await tasks.saveTask(
        TaskDraft.from(opened)..priority = TaskPriority.low,
        base: opened,
      );
      expect(saved.title, 'Newer');
      expect(saved.priority, TaskPriority.low);
      final ops = await operations(a);
      expect(ops.length, before + 1);
      expect((ops.last['patches'] as Map).keys, ['priority']);

      // Saving with nothing changed writes nothing.
      await tasks.saveTask(TaskDraft.from(saved), base: saved);
      expect((await operations(a)).length, before + 1);

      // Status together with another field is one edit command.
      clock.now = start.add(const Duration(hours: 1));
      final both = await tasks.saveTask(
        TaskDraft.from(saved)
          ..status = TaskStatus.completed
          ..description = 'Done with notes',
        base: saved,
      );
      expect(both.status, TaskStatus.completed);
      expect(both.completedAt, clock.now);
      expect(both.description, 'Done with notes');
      final combined = (await operations(a)).last;
      expect(combined['command'], 'task.edit');
      expect((combined['patches'] as Map).keys, {
        'description',
        'status_group',
      });
      await expectAllApplied(a, both.id);
      expect(await a.sync(), SyncPhase.idle);
      expect(
        (await tasks.readWorkspace()).tasks.single.status,
        TaskStatus.completed,
      );
    },
  );

  test('what an account cannot store is refused, never dropped', () async {
    final (a, tasks) = await client('a');
    await a.sync();
    await tasks.createTask('Plain');
    final task = (await tasks.readWorkspace()).tasks.single;
    // A tag that does not exist fails the whole save: no task without it.
    await expectLater(
      tasks.saveTask(TaskDraft(title: 'Tagged', tagIds: [id(7)])),
      throwsStateError,
    );
    // A description over the account cap, or with a control character, is
    // refused with the reason, for a new task and an edit alike.
    for (final description in ['a' * 8001, 'bell\u0007']) {
      await expectLater(
        tasks.saveTask(TaskDraft(title: 'Long', description: description)),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('In an account'),
          ),
        ),
      );
      await expectLater(
        tasks.saveTask(
          TaskDraft.from(task)..description = description,
          base: task,
        ),
        throwsArgumentError,
      );
    }
    await expectLater(tasks.saveTag('  '), throwsArgumentError);
    await expectLater(tasks.deleteTag(id(9)), throwsStateError);
    await expectLater(tasks.setDefaultView(id(9)), throwsStateError);
    await expectLater(
      tasks.setCompleted(id(404), completed: true),
      throwsStateError,
    );
    expect((await operations(a)).length, 1);
    expect((await tasks.readWorkspace()).tasks.single.title, 'Plain');
  });

  test(
    'a description accepted before the cap does not block other edits',
    () async {
      final (a, aTasks) = await client('a');
      await a.sync();
      await aTasks.saveTask(TaskDraft(title: 'Old notes', description: 'x'));
      await a.sync();
      // As the server kept it from before the cap: accepted values stay.
      final long = 'a' * 9000;
      final key = server.shadows.keys.single;
      final shadow = server.shadows[key]!;
      server.shadows[key] = ShadowRecord(
        entity: shadow.entity,
        fields: {
          ...shadow.fields,
          'description': AcceptedField(
            shadow.fields['description']!.revision,
            long,
          ),
        },
      );
      // A new device downloads it in its first snapshot.
      final (b, tasks) = await client('b');
      await b.sync();
      final task = (await tasks.readWorkspace()).tasks.single;
      expect(task.description, long);
      final renamed = await tasks.saveTask(
        TaskDraft.from(task)..title = 'Renamed',
        base: task,
      );
      await tasks.setCompleted(task.id, completed: true);
      expect(renamed.description, long);
      // Changing the description itself is still checked.
      final now = (await tasks.readWorkspace()).tasks.single;
      await expectLater(
        tasks.saveTask(
          TaskDraft.from(now)..description = '${long}b',
          base: now,
        ),
        throwsArgumentError,
      );
      final sent = (await operations(b)).map((o) => o['command']).toList();
      expect(sent, ['task.edit', 'task.status']);
      await b.sync();
      expect(
        (await operations(b)).map((o) => o['state']),
        everyElement('acknowledged'),
      );
      // The server (whose value was changed above without a new revision, so
      // no other device is read here) has both edits and the description.
      final kept = server.shadows.values.single.fields;
      expect(
        (kept['title']!.value, kept['description']!.value),
        ('Renamed', long),
      );
      expect((kept['status_group']!.value as Map)['status'], 'completed');
    },
  );

  test(
    'tags, milestones, views, deletion and undo reach another device',
    () async {
      final (a, tasks) = await client('a');
      final (b, other) = await client('b');
      await a.sync();
      await b.sync();

      // Everything below is written before the first upload: children of
      // pending work name the operation that creates their parent.
      final home = await tasks.saveTag('  Home ');
      expect(await tasks.saveTag('home'), home, reason: 'same name, same tag');
      final work = await tasks.saveTag('Work');
      await expectLater(tasks.saveTag('HOME', id: work), throwsArgumentError);
      final task = await tasks.saveTask(
        TaskDraft(
          title: 'Plan trip',
          tagIds: [home],
          milestones: [
            const Milestone(title: 'Book'),
            const Milestone(title: 'Pack'),
          ],
        ),
      );
      expect([for (final t in task.tags) t.name], ['Home']);
      expect([for (final m in task.milestones) m.title], ['Book', 'Pack']);
      final view = await tasks.saveView(
        'Home things',
        TaskQuery(tags: {home}, statuses: {TaskStatus.todo}),
      );
      await tasks.setDefaultView(view);
      final pending = await operations(a);
      final byCommand = {for (final op in pending) op['command']: op};
      expect(
        (byCommand['task.tag']!['dependencies'] as List).length,
        2,
        reason: 'the task and the tag are both unsent',
      );
      expect(
        (byCommand['milestone.create']!['dependencies'] as List).length,
        1,
      );
      expect(
        (byCommand['preference.set']!['dependencies'] as List).length,
        1,
        reason: 'the view is unsent',
      );

      expect(await a.sync(), SyncPhase.idle);
      expect(await b.sync(), SyncPhase.idle);
      var seen = await other.readWorkspace();
      var copy = seen.tasks.single;
      expect([for (final t in copy.tags) t.name], ['Home']);
      expect([for (final m in copy.milestones) m.title], ['Book', 'Pack']);
      expect({for (final t in seen.tags) t.name}, {'Home', 'Work'});
      expect(seen.views.single.name, 'Home things');
      expect(seen.views.single.query.tags, {home});
      expect(seen.defaultViewId, view);

      // B edits: retag, complete one step, drop one, add and reorder.
      final book = copy.milestones.first;
      copy = await other.saveTask(
        TaskDraft.from(copy)
          ..tagIds = [work]
          ..milestones = [
            const Milestone(title: 'Insure'),
            Milestone(
              id: book.id,
              title: book.title,
              completedAt: clock.nowUtc(),
            ),
          ],
        base: copy,
      );
      expect([for (final t in copy.tags) t.name], ['Work']);
      expect([for (final m in copy.milestones) m.title], ['Insure', 'Book']);
      await other.saveTag('Office', id: work);
      await other.saveView('Home things', TaskQuery(tags: {home}), id: view);
      await other.setDefaultView(null);
      expect(await b.sync(), SyncPhase.idle);
      expect(await a.sync(), SyncPhase.idle);
      seen = await tasks.readWorkspace();
      final mine = seen.tasks.single;
      expect([for (final t in mine.tags) t.name], ['Office']);
      expect([for (final m in mine.milestones) m.title], ['Insure', 'Book']);
      expect(mine.milestones.last.completedAt, isNotNull);
      expect(seen.views.single.query.statuses, isEmpty);
      expect(seen.defaultViewId, isNull);

      // Deletion: undo waits for the server, then brings the task back.
      final receipt = await tasks.deleteTasks([mine.id]);
      expect((await tasks.readWorkspace()).tasks, isEmpty);
      await expectLater(tasks.restoreTasks(receipt), throwsStateError);
      expect(await a.sync(), SyncPhase.idle);
      await tasks.restoreTasks(receipt);
      expect((await tasks.readWorkspace()).tasks.single.title, 'Plan trip');
      expect(await a.sync(), SyncPhase.idle);
      expect(await b.sync(), SyncPhase.idle);
      expect((await other.readWorkspace()).tasks.single.title, 'Plan trip');

      // Deleting a tag or view removes it everywhere.
      await tasks.deleteTag(home);
      await tasks.deleteView(view);
      expect(await a.sync(), SyncPhase.idle);
      expect(await b.sync(), SyncPhase.idle);
      seen = await other.readWorkspace();
      expect([for (final t in seen.tags) t.name], ['Office']);
      expect(seen.views, isEmpty);
    },
  );

  test('a conflict is kept mine or theirs, and set-aside work too', () async {
    server.detectConflicts = true;
    final (a, tasks) = await client('a');
    final (b, other) = await client('b');
    await a.sync();
    await tasks.createTask('Shared');
    expect(await a.sync(), SyncPhase.idle);
    expect(await b.sync(), SyncPhase.idle);
    var mine = (await tasks.readWorkspace()).tasks.single;
    final theirs = (await other.readWorkspace()).tasks.single;
    await tasks.saveTask(
      TaskDraft.from(mine)
        ..title = 'From A'
        ..priority = TaskPriority.high,
      base: mine,
    );
    expect(await a.sync(), SyncPhase.idle);
    // B edits the same fields without having seen A's change.
    await other.saveTask(
      TaskDraft.from(theirs)
        ..title = 'From B'
        ..priority = TaskPriority.low,
      base: theirs,
    );
    expect(await b.sync(), SyncPhase.idle);
    expect(b.worker.status.unreconciled, isTrue);
    expect(await tasks.conflicts(), isEmpty, reason: "A's change was kept");
    var list = await other.conflicts();
    expect(
      {for (final c in list) c.field: (c.mine, c.theirs)},
      {'Title': ('From B', 'From A'), 'Priority': ('Low', 'High')},
    );
    expect(list.every((c) => c.canKeepMine), isTrue);
    expect(list.first.subject, 'Task "From A"');

    // Keep mine on the title. While the choice is in flight, with its
    // answer lost, new edits wait.
    final title = list.firstWhere((c) => c.field == 'Title');
    await other.keepMine(title.id);
    expect(await other.conflicts(), hasLength(1));
    var lose = true;
    server.dropAnswer = (call) => call == 'resolve' && lose;
    expect(await b.sync(), isNot(SyncPhase.idle));
    final open = (await other.readWorkspace()).tasks.single;
    await expectLater(
      other.saveTask(TaskDraft.from(open)..title = 'Blocked', base: open),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          AccountStore.choiceInFlight,
        ),
      ),
    );
    lose = false;
    expect(await b.sync(), SyncPhase.idle);
    expect((await other.readWorkspace()).tasks.single.title, 'From B');

    // Keep theirs on the priority.
    list = await other.conflicts();
    await other.keepTheirs(list.single.id);
    expect(await b.sync(), SyncPhase.idle);
    expect(await other.conflicts(), isEmpty);
    expect(b.worker.status.unreconciled, isFalse);
    expect(await a.sync(), SyncPhase.idle);
    mine = (await tasks.readWorkspace()).tasks.single;
    expect((mine.title, mine.priority), ('From B', TaskPriority.high));

    // A copy of the file is told its identity is behind: the work it had
    // not sent is set aside for review.
    await tasks.saveTask(TaskDraft.from(mine)..title = 'Set aside', base: mine);
    await tasks.saveTask(
      TaskDraft(title: 'Second set aside', description: 'Kept'),
    );
    var once = true;
    server.refuse = (call) {
      if (call != 'apply' || !once) return null;
      once = false;
      return SyncFailureCode.sequenceGap;
    };
    expect(await a.sync(), SyncPhase.idle);
    expect(a.worker.status.unreconciled, isTrue);
    list = await tasks.conflicts();
    expect(
      [for (final c in list) c.field],
      ['Title', 'Description, Deleted or not, Priority, Status, Title'],
    );
    expect(list.first.mine, 'Set aside');
    expect(list.first.theirs, 'From B');
    expect(list.last.theirs, 'Not there');
    await tasks.keepTheirs(list.first.id);
    await tasks.keepMine(list.last.id);
    expect(await tasks.conflicts(), isEmpty);
    expect(await a.sync(), SyncPhase.idle);
    expect(a.worker.status.unreconciled, isFalse);
    expect(await b.sync(), SyncPhase.idle);
    expect(
      {for (final t in (await other.readWorkspace()).tasks) t.title},
      {'From B', 'Second set aside'},
    );
  });

  test('kept set-aside work still names the pending work it needs', () async {
    final (a, tasks) = await client('a');
    final (b, other) = await client('b');
    await a.sync();
    final home = await tasks.saveTag('Home');
    expect(await a.sync(), SyncPhase.idle);
    // Not sent before the copy is found out: both are set aside.
    await tasks.saveTask(TaskDraft(title: 'Tagged', tagIds: [home]));
    var once = true;
    server.refuse = (call) {
      if (call != 'apply' || !once) return null;
      once = false;
      return SyncFailureCode.sequenceGap;
    };
    expect(await a.sync(), SyncPhase.idle);
    final list = await tasks.conflicts();
    expect(list, hasLength(2));
    final create = list.singleWhere((c) => c.field.contains('Deleted or not'));
    await tasks.keepMine(create.id);
    await tasks.keepMine(list.singleWhere((c) => c != create).id);
    // The tag and the set-aside originals keep their rows under the first
    // identity.
    final all = await operations(a);
    final pending = [
      for (final o in all)
        if (o['device_epoch'] != all.first['device_epoch']) o,
    ];
    expect(pending.map((o) => o['command']), ['task.create', 'task.tag']);
    expect(
      (pending.last['dependencies'] as List).map(
        (d) => (d as Map)['operation_id'],
      ),
      [pending.first['operation_id']],
      reason: 'the tag names the re-issued creation',
    );
    expect(await a.sync(), SyncPhase.idle);
    expect(await b.sync(), SyncPhase.idle);
    final seen = (await other.readWorkspace()).tasks.single;
    expect((seen.title, seen.tags.single.id), ('Tagged', home));
  });

  test('choices made together bind to what the earlier one changed', () async {
    server.detectConflicts = true;
    final (a, tasks) = await client('a');
    final (b, other) = await client('b');
    await a.sync();
    await tasks.createTask('Shared');
    expect(await a.sync(), SyncPhase.idle);
    expect(await b.sync(), SyncPhase.idle);
    final mine = (await tasks.readWorkspace()).tasks.single;
    final theirs = (await other.readWorkspace()).tasks.single;
    await tasks.saveTask(
      TaskDraft.from(mine)
        ..title = 'From A'
        ..priority = TaskPriority.high,
      base: mine,
    );
    expect(await a.sync(), SyncPhase.idle);
    await other.saveTask(
      TaskDraft.from(theirs)
        ..title = 'From B'
        ..priority = TaskPriority.low,
      base: theirs,
    );
    expect(await b.sync(), SyncPhase.idle);
    final list = await other.conflicts();
    // Both are chosen before anything is sent: the second must not carry
    // the record as it was before the first was accepted.
    await other.keepMine(list.firstWhere((c) => c.field == 'Title').id);
    await other.keepTheirs(list.firstWhere((c) => c.field == 'Priority').id);
    expect(await b.sync(), SyncPhase.idle);
    expect(await other.conflicts(), isEmpty);
    expect(b.worker.status.unreconciled, isFalse);
    expect(await a.sync(), SyncPhase.idle);
    final settled = (await tasks.readWorkspace()).tasks.single;
    expect((settled.title, settled.priority), ('From B', TaskPriority.high));
  });

  group('preview session', () {
    AccountPreviewConfig config({String? url, String? token}) =>
        AccountPreviewConfig(
          backend: Uri.parse(url ?? 'http://127.0.0.1:54321'),
          publishableKey: 'local-publishable-key',
          accessToken: token ?? fakeToken(),
          serverEpoch: epoch,
        );

    test('only the token asks for the preview', () {
      const url = 'http://127.0.0.1:54321', key = 'local-publishable-key';
      // A build's ordinary sync values, without a token: no preview.
      expect(
        AccountPreviewConfig.read(url: url, key: key, token: '', epoch: epoch),
        isNull,
      );
      expect(
        AccountPreviewConfig.read(url: '', key: '', token: '', epoch: ''),
        isNull,
      );
      expect(
        AccountPreviewConfig.read(
          url: url,
          key: key,
          token: fakeToken(),
          epoch: epoch,
        )!.owner,
        owner,
      );
      expect(
        () => AccountPreviewConfig.read(
          url: url,
          key: '',
          token: fakeToken(),
          epoch: epoch,
        ),
        throwsArgumentError,
      );
    });

    test('accepts only a local backend and a token naming an account', () {
      expect(config().owner, owner);
      expect(config(url: 'http://localhost:54321').owner, owner);
      expect(config(url: 'http://[::1]:54321').owner, owner);
      for (final url in [
        'https://project.example',
        'http://10.0.2.2:54321',
        'http://127.0.0.1@project.example',
        'https://127.0.0.1:54321',
      ]) {
        expect(() => config(url: url), throwsArgumentError, reason: url);
      }
      expect(() => config(token: ''), throwsArgumentError);
      for (final token in ['abc', 'a.b.c', fakeToken('not-a-uuid')]) {
        expect(
          () => config(token: token),
          throwsA(
            isA<ArgumentError>().having(
              (e) => '$e',
              'text',
              isNot(contains(token)),
            ),
          ),
        );
      }
    });

    test('a save starts an upload and the notice follows the worker', () async {
      final preview = await AccountPreview.open(
        dir,
        config(),
        transport: server,
        pollInterval: const Duration(hours: 1),
      );
      addTearDown(preview.close);
      expect(preview.notice.value, contains('Not synced yet.'));
      expect(server.calls, isEmpty);
      preview.worker.resume();
      await preview.worker.settled();
      await until(
        () => preview.notice.value.contains('Last sync completed.'),
        'completed pass shown',
      );
      expect(
        File(
          '${dir.path}/development-preview/'
          '${AccountStore.profileId(owner, backend: config().backend)}/tasks.sqlite',
        ).existsSync(),
        isTrue,
      );

      final shown = <String>[];
      void record() => shown.add(preview.notice.value);
      preview.notice.addListener(record);
      await preview.repository.createTask('Kicked');
      await until(() => server.shadows.isNotEmpty, 'upload after a save');
      await preview.worker.settled();
      expect(server.shadows.values.single.fields['title']!.value, 'Kicked');
      await pumpEventQueue();
      expect(
        shown,
        isEmpty,
        reason: 'a background pass does not rewrite the notice',
      );
      preview.notice.removeListener(record);

      // Hidden: nothing is scheduled, and the notice does not claim a sync.
      preview.worker.suspend();
      await until(
        () => preview.notice.value.endsWith('Sync is paused.'),
        'pause shown',
      );

      server.refuse = (_) => SyncFailureCode.authenticationRequired;
      preview.worker.resume();
      await preview.worker.settled();
      await until(
        () => preview.notice.value.contains('restart with a new access token'),
        'refusal shown',
      );
      expect(preview.notice.value, isNot(contains('Kicked')));
    });
  });

  testWidgets('the task screen shows an account profile and its notice', (
    tester,
  ) async {
    final server = FakeServer()..now = DateTime.now().toUtc();
    Future<(AccountStore, AccountSyncWorker)> open() async {
      final db = AppDatabase(
        NativeDatabase.memory(setup: (db) => prepareSqlite(db, null)),
      );
      addTearDown(db.close);
      await db.initializeProfile(AccountStore.profileId(owner));
      final store = await AccountStore.open(db, owner);
      final worker = AccountSyncWorker(
        store: store,
        transport: server,
        serverEpoch: epoch,
        schedule: FakeSchedule().call,
      );
      addTearDown(worker.close);
      return (store, worker);
    }

    Future<void> sync(AccountSyncWorker worker) async {
      worker.resume();
      await worker.settled();
    }

    final (storeA, workerA) = await open();
    final (storeB, workerB) = await open();
    await sync(workerA);
    await sync(workerB);
    final notice = ValueNotifier('Preview. Synced.');
    addTearDown(notice.dispose);
    await tester.pumpWidget(
      DoUrStuffApp(
        repository: AccountTaskRepository(storeB, onCommitted: workerB.kick),
        notice: notice,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Preview. Synced.'), findsOneWidget);

    // Another device creates a task; this screen is never asked to refresh.
    await AccountTaskRepository(storeA).createTask('From the other device');
    await sync(workerA);
    await tester.pumpAndSettle();
    expect(find.text('From the other device'), findsNothing);
    await sync(workerB);
    await tester.pumpAndSettle();
    expect(find.text('From the other device'), findsOneWidget);

    // Capture here and complete the downloaded task, which is listed first.
    // Each save kicks this device's worker.
    await tester.enterText(find.byKey(const ValueKey('capture')), 'Mine');
    await tester.tap(find.text('Add task'));
    await tester.pumpAndSettle();
    expect(find.text('Mine'), findsOneWidget);
    await workerB.settled();
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    await workerB.settled();
    await sync(workerA);
    final onA = (await AccountTaskRepository(storeA).readWorkspace()).tasks;
    expect(
      {for (final t in onA) t.title: t.status},
      {'From the other device': TaskStatus.completed, 'Mine': TaskStatus.todo},
    );

    notice.value = 'Preview. Syncing.';
    await tester.pumpAndSettle();
    expect(find.text('Preview. Syncing.'), findsOneWidget);

    // Both devices rename the same task: this one's change waits for a
    // choice, made on the screen.
    server.detectConflicts = true;
    final onB = AccountTaskRepository(storeB);
    final a = AccountTaskRepository(storeA);
    final seenByA = (await a.readWorkspace()).tasks.firstWhere(
      (t) => t.title == 'Mine',
    );
    final seenByB = (await onB.readWorkspace()).tasks.firstWhere(
      (t) => t.title == 'Mine',
    );
    await a.saveTask(TaskDraft.from(seenByA)..title = 'From A', base: seenByA);
    await sync(workerA);
    await onB.saveTask(
      TaskDraft.from(seenByB)..title = 'From B',
      base: seenByB,
    );
    await sync(workerB);
    await tester.pumpAndSettle();
    expect(find.text('1 change waits for your choice.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('review')));
    await tester.pumpAndSettle();
    expect(find.text('Task "From A" · Title'), findsOneWidget);
    expect(find.text('This device: From B'), findsOneWidget);
    expect(find.text('Kept now: From A'), findsOneWidget);
    await tester.tap(find.text('Keep mine'));
    await tester.pumpAndSettle();
    expect(find.text('Changes to review'), findsNothing);
    await workerB.settled();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('waiting')), findsNothing);
    expect(find.text('From B'), findsOneWidget);
    await sync(workerA);
    expect(
      (await a.readWorkspace()).tasks.map((t) => t.title),
      contains('From B'),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('undo of a skip, a move and a deletion in an account', (
    tester,
  ) async {
    final server = FakeServer()..now = DateTime.now().toUtc();
    Future<(AccountStore, AccountSyncWorker)> open() async {
      final db = AppDatabase(
        NativeDatabase.memory(setup: (db) => prepareSqlite(db, null)),
      );
      addTearDown(db.close);
      await db.initializeProfile(AccountStore.profileId(owner));
      final store = await AccountStore.open(db, owner);
      final worker = AccountSyncWorker(
        store: store,
        transport: server,
        serverEpoch: epoch,
        schedule: FakeSchedule().call,
      );
      addTearDown(worker.close);
      return (store, worker);
    }

    Future<void> sync(AccountSyncWorker worker) async {
      worker.resume();
      await worker.settled();
    }

    final (store, worker) = await open();
    await sync(worker);
    final repo = AccountTaskRepository(store, onCommitted: worker.kick);
    final now = DateTime.now();
    CivilDate day(int offset) =>
        CivilDate.of(DateTime(now.year, now.month, now.day + offset));
    final task = await repo.saveTask(
      TaskDraft(
        title: 'Water',
        due: Due.date(day(0)),
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
      ),
    );
    await worker.settled();
    await tester.pumpWidget(DoUrStuffApp(repository: repo));
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
      // Closing the read's stream ends on the real event loop, which the
      // test clock does not run; the message comes after two such reads.
      for (var turn = 0; turn < 4; turn++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
      }
    }

    Future<Task> only() async => (await repo.readWorkspace()).tasks.single;

    await tap(find.byTooltip('Task actions'));
    await tap(find.text('Skip this occurrence'));
    expect((await repo.readWorkspace()).tasks, hasLength(2));
    await tap(find.text('Undo'));
    expect((await only()).status, TaskStatus.todo);
    await worker.settled();

    await tap(find.byTooltip('Task actions'));
    await tap(find.text('Move to date…'));
    await tap(find.text('Tomorrow').last);
    expect((await only()).due.date.toString(), '${day(1)}');
    await tap(find.text('Undo'));
    expect((await only()).due.date.toString(), '${day(0)}');
    await worker.settled();

    // Offline: the reason is shown and Undo stays until it can work.
    worker.suspend();
    await tap(find.byTooltip('Task actions'));
    await tap(find.text('Delete task'));
    await tap(find.text('Delete this and stop repeating'));
    expect((await repo.readWorkspace()).tasks, isEmpty);
    await tap(find.text('Undo'));
    expect(
      find.text('Undo is available once the deletion has synced.'),
      findsOneWidget,
    );
    expect((await repo.readWorkspace()).tasks, isEmpty);
    await sync(worker);
    await tap(find.text('Undo'));
    expect((await only()).id, task.id);
    expect((await only()).recurrence!.isHead, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
