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

  test('what the preview cannot store is refused, never dropped', () async {
    final (a, tasks) = await client('a');
    await a.sync();
    await tasks.createTask('Plain');
    final task = (await tasks.readWorkspace()).tasks.single;
    for (final draft in [
      TaskDraft(title: 'Tagged', tagIds: [id(7)]),
      TaskDraft(
        title: 'Stepped',
        milestones: [const Milestone(title: 'One')],
      ),
      TaskDraft(
        title: 'Repeating',
        due: Due.date(CivilDate(2026, 12, 24)),
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
      ),
    ]) {
      await expectLater(tasks.saveTask(draft), throwsArgumentError);
    }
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
    await expectLater(tasks.deleteTasks([task.id]), throwsUnsupportedError);
    await expectLater(tasks.saveTag('Home'), throwsUnsupportedError);
    await expectLater(tasks.snoozeTask(task.id, null), throwsUnsupportedError);
    await expectLater(
      tasks.setCompleted(id(404), completed: true),
      throwsStateError,
    );
    expect((await operations(a)).length, 1);
    expect((await tasks.readWorkspace()).tasks.single.title, 'Plain');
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
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
