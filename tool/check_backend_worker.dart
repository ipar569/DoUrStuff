// Two synthetic clients, each a real SQLite account store with its own sync
// worker, exchange a task with the local test backend. Run only by
// tool/test_backend_worker.py, which supplies a synthetic account through the
// environment. Prints states and counts, never tokens or task content.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dourstuff/data/local/account_store.dart';
import 'package:dourstuff/data/local/account_task_repository.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/sync/account_sync_worker.dart';
import 'package:dourstuff/data/sync/supabase_sync_transport.dart';
import 'package:dourstuff/domain/account_sync.dart';
import 'package:dourstuff/domain/account_sync_rpc.dart';
import 'package:dourstuff/domain/query.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:uuid/uuid.dart';

import 'check_backend_transport.dart' show check, env;

/// Asks tool/test_backend_worker.py to change the local backend, and waits
/// for its one-line answer.
final _answers = StreamIterator(
  stdin.transform(utf8.decoder).transform(const LineSplitter()),
);
Future<String> ask(String step) async {
  stdout.writeln('STEP $step');
  await stdout.flush();
  if (!await _answers.moveNext()) throw StateError('No answer for $step.');
  return _answers.current;
}

/// Passes calls to the real transport, and can lose or hold the answer of an
/// upload after the server has committed it.
final class Faulty implements AccountSyncTransport {
  Faulty(this.inner);
  final AccountSyncTransport inner;
  var applies = 0;
  var dropNextApply = false;
  Completer<void>? committed, release;

  @override
  Future<SyncReply<RegisteredDevice>> registerDevice(
    RegisterDeviceRequest request,
  ) => inner.registerDevice(request);

  @override
  Future<SyncReply<ApplyResult>> apply(ApplyRequest request) async {
    applies++;
    final reply = await inner.apply(request);
    if (dropNextApply || release != null) {
      check(reply is SyncSuccess<ApplyResult>, 'server accepted the upload');
    }
    if (dropNextApply) {
      dropNextApply = false;
      return const SyncFailure(SyncFailureCode.unavailable);
    }
    if (release case final hold?) {
      committed!.complete();
      await hold.future;
    }
    return reply;
  }

  @override
  Future<SyncReply<RecoveryPullResult>> pullWithRecovery(PullRequest request) =>
      inner.pullWithRecovery(request);

  @override
  Future<SyncReply<SnapshotManifest>> beginSnapshotWithRecovery(
    BeginSnapshotRequest request,
  ) => inner.beginSnapshotWithRecovery(request);

  @override
  Future<SyncReply<RecoverySnapshotPage>> readSnapshotPageWithRecovery(
    SnapshotPageRequest request,
  ) => inner.readSnapshotPageWithRecovery(request);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

final class Client {
  Client(this.file, this.backend, this.owner, this.epoch, this.transport);

  /// The same file, opened by a build for another server epoch.
  Client rebuilt(String epoch) =>
      Client(file, backend, owner, epoch, transport);
  final File file;
  final Uri backend;
  final String owner, epoch;
  final AccountSyncTransport transport;
  late AppDatabase db;
  late AccountStore store;
  late AccountSyncWorker worker;

  Future<void> open() async {
    db = AppDatabase.file(file);
    await db.initializeProfile(AccountStore.profileId(owner, backend: backend));
    store = await AccountStore.open(db, owner, backend: backend);
    worker = AccountSyncWorker(
      store: store,
      transport: transport,
      serverEpoch: epoch,
      pollInterval: null,
    );
  }

  Future<void> close() async {
    await worker.close();
    await db.close();
  }

  Future<SyncPhase> sync() async {
    worker.resume();
    await worker.settled();
    return worker.status.phase;
  }

  Future<List<String>> states() async => [
    for (final row
        in await db
            .customSelect(
              'SELECT transport_state FROM account_operations ORDER BY sequence',
            )
            .get())
      row.read<String>('transport_state'),
  ];

  Future<void> create(SyncEntity task, String title) => store.commitCommand(
    operationId: const Uuid().v4(),
    entity: task,
    command: 'task.create',
    patches: {
      for (final entry in {
        'title': title,
        'priority': 'none',
        'existence': true,
        'status_group': {'status': 'todo', 'completed_at': null},
      }.entries)
        entry.key: FieldPatch(const AbsentBase(), entry.value),
    },
    occurredAtUtc: DateTime.now().toUtc(),
  );

  Future<void> edit(SyncEntity task, String group, Object? value) async =>
      store.commitCommand(
        operationId: const Uuid().v4(),
        entity: task,
        command: 'task.edit',
        patches: {group: await observed(task, group, value)},
        occurredAtUtc: DateTime.now().toUtc(),
      );

  Future<String> device() async => (await store.syncState()).deviceEpoch;

  Future<FieldPatch> observed(
    SyncEntity entity,
    String group,
    Object? value,
  ) async {
    final field = (await store.projection(entity)).accepted!.fields[group]!;
    return FieldPatch(ObservedBase(field.revision, field.value), value);
  }
}

Future<void> main(List<String> args) async {
  if (args.length != 1) throw ArgumentError('Expected a work directory.');
  final backend = Uri.parse(env('DOURSTUFF_SYNC_URL'));
  // This writes synthetic tasks, so it only ever talks to the local stack.
  if (backend.scheme != 'http' ||
      !(backend.host == '127.0.0.1' || backend.host == 'localhost')) {
    throw ArgumentError('Only the local test backend is allowed.');
  }
  final owner = env('DOURSTUFF_SYNC_OWNER');
  final epoch = env('DOURSTUFF_SYNC_EPOCH');
  final token = env('DOURSTUFF_SYNC_TOKEN');
  SupabaseSyncTransport wire(String value) => SupabaseSyncTransport(
    backend: backend,
    publishableKey: env('DOURSTUFF_SYNC_KEY'),
    accessToken: () async => value,
  );
  final real = wire(token), denied = wire('not-a-valid-token');
  final faulty = Faulty(real);
  final dir = Directory(args.single);
  Client client(String name, AccountSyncTransport transport) => Client(
    File('${dir.path}/$name.sqlite'),
    backend,
    owner,
    epoch,
    transport,
  );
  var a = client('client-a', faulty);
  final b = client('client-b', real);
  final open = <Client>[];
  try {
    const uuid = Uuid();
    final task = SyncEntity(SyncEntityKind.task, [uuid.v4()]);
    final now = DateTime.now().toUtc();

    await a.open();
    open.add(a);
    check(await a.sync() == SyncPhase.idle, 'first client bootstraps');
    final base = (await a.store.checkpoint())!.revision;

    // A creates a task. The server commits it and the answer is lost.
    await a.store.commitCommand(
      operationId: uuid.v4(),
      entity: task,
      command: 'task.create',
      patches: {
        for (final entry in {
          'title': 'First title',
          'priority': 'none',
          'existence': true,
          'status_group': {'status': 'todo', 'completed_at': null},
        }.entries)
          entry.key: FieldPatch(const AbsentBase(), entry.value),
      },
      occurredAtUtc: now,
    );
    faulty.dropNextApply = true;
    a.worker.kick();
    await a.worker.settled();
    check(a.worker.status.phase == SyncPhase.retrying, 'lost answer retries');
    check((await a.states()).single == 'pending', 'still pending locally');
    check(await a.sync() == SyncPhase.idle, 'retry completes');
    check((await a.states()).single == 'acknowledged', 'create acknowledged');
    check(faulty.applies == 2, 'create was sent twice');
    check(
      (await a.store.checkpoint())!.revision == base + 1,
      'two sends made one revision',
    );

    // A renames it. The server commits, and the process ends before the
    // answer is stored: the worker is closed inside the call and the file
    // opened again.
    await a.store.commitCommand(
      operationId: uuid.v4(),
      entity: task,
      command: 'task.edit',
      patches: {'title': await a.observed(task, 'title', 'Second title')},
      occurredAtUtc: now,
    );
    faulty
      ..committed = Completer()
      ..release = Completer();
    a.worker.kick();
    await faulty.committed!.future;
    final closing = a.close();
    faulty.release!.complete();
    await closing;
    open.remove(a);
    faulty
      ..committed = null
      ..release = null;
    await a.open();
    open.add(a);
    check(
      (await a.states()).join(',') == 'acknowledged,pending',
      'rename still pending after the crash',
    );
    check(await a.sync() == SyncPhase.idle, 'restart completes');
    check(
      (await a.states()).join(',') == 'acknowledged,acknowledged',
      'rename acknowledged after restart',
    );
    check(faulty.applies == 4, 'rename was sent twice');
    check(
      (await a.store.checkpoint())!.revision == base + 2,
      'crash and resend made one revision',
    );

    // B is a second device. It starts from a snapshot that holds the task,
    // then completes it.
    await b.open();
    open.add(b);
    check(await b.sync() == SyncPhase.idle, 'second client bootstraps');
    var seenByB = await b.store.projection(task);
    check(seenByB.visible, 'second client sees the task');
    check(seenByB.values['title'] == 'Second title', 'second client title');
    await b.store.commitCommand(
      operationId: uuid.v4(),
      entity: task,
      command: 'task.status',
      patches: {
        'status_group': await b.observed(task, 'status_group', {
          'status': 'completed',
          'completed_at': now.millisecondsSinceEpoch,
        }),
      },
      occurredAtUtc: now,
    );
    b.worker.kick();
    await b.worker.settled();
    check(b.worker.status.phase == SyncPhase.idle, 'second client uploads');

    // A downloads and converges.
    check(await a.sync() == SyncPhase.idle, 'first client downloads');
    final seenByA = await a.store.projection(task);
    seenByB = await b.store.projection(task);
    for (final (name, seen) in [('first', seenByA), ('second', seenByB)]) {
      check(seen.values['title'] == 'Second title', '$name client title');
      check(
        (seen.values['status_group'] as Map)['status'] == 'completed',
        '$name client status',
      );
      check(seen.unresolvedRecovery.isEmpty, '$name client recovery');
    }
    check(
      await a.store.checkpoint() == await b.store.checkpoint(),
      'both clients at the same revision',
    );
    check(
      (await a.store.checkpoint())!.revision == base + 3,
      'three commands made three revisions',
    );

    // A refused session halts the worker with the work kept.
    final c = client('client-c', denied);
    await c.open();
    open.add(c);
    check(await c.sync() == SyncPhase.signInRequired, 'bad token halts');
    check(await c.store.checkpoint() == null, 'nothing installed without it');

    // D is a copy of A's file, as after restoring an old backup of the
    // device. A then uploads more, so the server knows their shared device
    // identity further than the copy does.
    await a.close();
    open.remove(a);
    final d = client('client-d', real);
    await a.file.copy(d.file.path);
    await a.open();
    open.add(a);
    final later = SyncEntity(SyncEntityKind.task, [uuid.v4()]);
    await a.create(later, 'Later');
    check(await a.sync() == SyncPhase.idle, 'first client uploads more');
    await d.open();
    open.add(d);
    final copied = await d.device();
    check(copied == await a.device(), 'the copy shares the identity');
    // The copy commits before it learns this: that work is set aside.
    final setAside = SyncEntity(SyncEntityKind.task, [uuid.v4()]);
    await d.create(setAside, 'Set aside');
    final dPhase = await d.sync();
    check(
      dPhase == SyncPhase.idle,
      'copy recovers (${d.worker.status.phase.name} '
      '${d.worker.status.failure?.name} ${d.worker.status.fault})',
    );
    var state = await d.store.syncState();
    check(state.deviceEpoch != copied, 'copy took a new identity');
    check(state.nextSequence == 1, 'new identity starts at 1');
    check(!state.requiresRecovery, 'copy needs no further recovery');
    check(d.worker.status.unreconciled, 'set-aside work reported');
    check(
      !(await d.store.projection(setAside)).visible,
      'set aside, not shown',
    );
    check((await d.store.projection(later)).visible, 'copy downloaded more');
    await d.edit(task, 'priority', 'high');
    d.worker.kick();
    await d.worker.settled();
    check(d.worker.status.phase == SyncPhase.idle, 'new identity uploads');
    check(await a.sync() == SyncPhase.idle, 'first client downloads again');
    check(
      (await a.store.projection(task)).values['priority'] == 'high',
      'work under the new identity arrives',
    );
    check(
      !(await a.store.projection(setAside)).visible,
      'set-aside work was never sent',
    );

    // Retention removes the log B would read next; B has a local edit.
    check(await b.sync() == SyncPhase.idle, 'second client catches up');
    await a.edit(task, 'title', 'Fourth title');
    a.worker.kick();
    await a.worker.settled();
    await b.edit(task, 'priority', 'low');
    check(await ask('expire') == 'ok', 'log expired');
    final bDevice = await b.device();
    check(await b.sync() == SyncPhase.idle, 'expired cursor recovers');
    check(await b.device() == bDevice, 'expiry keeps the identity');
    check(
      (await b.states()).every((s) => s == 'acknowledged'),
      'edit delivered after a new snapshot',
    );
    final seenAfter = await b.store.projection(task);
    check(seenAfter.values['title'] == 'Fourth title', 'snapshot is current');
    check(seenAfter.values['priority'] == 'low', 'local edit kept');

    // The backend is given a new epoch, as after a restore. A has a local
    // edit. A build for the old epoch only learns that it is outdated.
    await a.edit(task, 'title', 'Before the restore');
    final epoch2 = await ask('epoch');
    check(
      await a.sync() == SyncPhase.recoveryRequired,
      'old build stops (${a.worker.status.phase.name} '
      '${a.worker.status.failure?.name} ${a.worker.status.fault})',
    );
    check(
      a.worker.status.failure == SyncFailureCode.serverEpochChanged,
      'old build is told the epoch changed',
    );
    // A build for the new epoch moves there with a new identity.
    final aDevice = await a.device();
    await a.close();
    open.remove(a);
    a = a.rebuilt(epoch2);
    await a.open();
    open.add(a);
    check(
      await a.sync() == SyncPhase.idle,
      'new build recovers (${a.worker.status.phase.name} '
      '${a.worker.status.failure?.name} ${a.worker.status.fault})',
    );
    state = await a.store.syncState();
    check(state.cursor?.serverEpoch == epoch2, 'on the new epoch');
    check(state.deviceEpoch != aDevice, 'with a new identity');
    check(a.worker.status.unreconciled, 'earlier edit set aside');
    check(
      (await a.store.projection(task)).values['title'] == 'Fourth title',
      'the restored state is shown',
    );
    await a.edit(task, 'title', 'After the restore');
    a.worker.kick();
    await a.worker.settled();
    check(a.worker.status.phase == SyncPhase.idle, 'new epoch accepts work');

    // Every command the account repository offers, written before the first
    // upload so that children name their unsent parents, reaches a fresh
    // client exactly.
    final tasks = AccountTaskRepository(a.store);
    // Work set aside at the epoch change stays as it was.
    final held = [
      for (final s in await a.states())
        if (s != 'acknowledged') s,
    ];
    final home = await tasks.saveTag('Home');
    final trip = await tasks.saveTask(
      TaskDraft(
        title: 'Plan trip',
        tagIds: [home],
        milestones: [
          const Milestone(title: 'Book'),
          const Milestone(title: 'Pack'),
        ],
      ),
    );
    final view = await tasks.saveView('Home things', TaskQuery(tags: {home}));
    await tasks.setDefaultView(view);
    check(
      await a.sync() == SyncPhase.idle,
      'dependent commands upload (${a.worker.status.failure?.name} '
      '${a.worker.status.fault})',
    );
    final work = await tasks.saveTag('Work');
    final opened = (await tasks.readWorkspace()).tasks.firstWhere(
      (t) => t.id == trip.id,
    );
    final book = opened.milestones.first;
    await tasks.saveTask(
      TaskDraft.from(opened)
        ..tagIds = [work]
        ..milestones = [
          const Milestone(title: 'Insure'),
          Milestone(
            id: book.id,
            title: book.title,
            completedAt: DateTime.now().toUtc(),
          ),
        ],
      base: opened,
    );
    await tasks.saveView('Home', TaskQuery(tags: {home}), id: view);
    final receipt = await tasks.deleteTasks([trip.id]);
    check(
      await a.sync() == SyncPhase.idle,
      'edits and deletion upload (${a.worker.status.failure?.name} '
      '${a.worker.status.fault})',
    );
    await tasks.restoreTasks(receipt);
    await tasks.deleteTag(home);
    check(
      await a.sync() == SyncPhase.idle,
      'restore uploads (${a.worker.status.failure?.name} '
      '${a.worker.status.fault})',
    );
    final heldAfter = [
      for (final s in await a.states())
        if (s != 'acknowledged') s,
    ];
    check(
      heldAfter.join(',') == held.join(','),
      'every command was accepted (${held.join(',')} -> '
      '${heldAfter.join(',')})',
    );
    final e = client('client-e', real).rebuilt(epoch2);
    await e.open();
    open.add(e);
    check(await e.sync() == SyncPhase.idle, 'fresh client bootstraps');
    final seen = await AccountTaskRepository(e.store).readWorkspace();
    final copy = seen.tasks.firstWhere((t) => t.id == trip.id);
    check(
      [for (final t in copy.tags) t.name].join(',') == 'Work',
      'tags arrive',
    );
    check(
      [for (final m in copy.milestones) m.title].join(',') == 'Insure,Book',
      'milestones arrive in order',
    );
    check(copy.milestones.last.completedAt != null, 'completion arrives');
    check(
      [for (final t in seen.tags) t.name].join(',') == 'Work',
      'deleted tag is gone',
    );
    check(
      seen.views.single.name == 'Home' && seen.defaultViewId == view,
      'view and default arrive',
    );

    // Both clients edit the same task's title and priority; the second
    // one's edits wait for a choice. Keep mine on the title, keep theirs
    // on the priority.
    final onE = AccountTaskRepository(e.store);
    final shared = await tasks.saveTask(TaskDraft(title: 'Shared'));
    check(await a.sync() == SyncPhase.idle, 'shared task uploads');
    check(await e.sync() == SyncPhase.idle, 'shared task downloads');
    final atA = (await tasks.readWorkspace()).tasks.firstWhere(
      (t) => t.id == shared.id,
    );
    final atE = (await onE.readWorkspace()).tasks.firstWhere(
      (t) => t.id == shared.id,
    );
    await tasks.saveTask(
      TaskDraft.from(atA)
        ..title = 'From A'
        ..priority = TaskPriority.high,
      base: atA,
    );
    check(await a.sync() == SyncPhase.idle, 'first edit uploads');
    await onE.saveTask(
      TaskDraft.from(atE)
        ..title = 'From E'
        ..priority = TaskPriority.low,
      base: atE,
    );
    check(await e.sync() == SyncPhase.idle, 'second edit uploads');
    check(e.worker.status.unreconciled, 'second edit waits for a choice');
    final waiting = await onE.conflicts();
    check(
      (waiting.map((c) => '${c.field}:${c.mine}:${c.theirs}').toList()..sort())
              .join(',') ==
          'Priority:Low:High,Title:From E:From A',
      'both fields wait (${waiting.map((c) => '${c.field}:${c.mine}:${c.theirs}').join(',')})',
    );
    await onE.keepMine(waiting.firstWhere((c) => c.field == 'Title').id);
    await onE.keepTheirs(waiting.firstWhere((c) => c.field == 'Priority').id);
    check(
      await e.sync() == SyncPhase.idle,
      'choices are sent (${e.worker.status.failure?.name} '
      '${e.worker.status.fault})',
    );
    final left = await onE.conflicts();
    final states = await e.db
        .customSelect('SELECT state FROM account_resolutions')
        .get();
    check(
      left.isEmpty,
      'nothing waits any more (${left.map((c) => '${c.id} ${c.field}').join(',')}; '
      '${states.map((r) => r.read<String>('state')).join(',')})',
    );
    check(!e.worker.status.unreconciled, 'second client is reconciled');
    check(
      (await e.db
                  .customSelect(
                    "SELECT count(*) AS n FROM account_resolutions WHERE state='accepted'",
                  )
                  .getSingle())
              .read<int>('n') ==
          2,
      'both choices accepted',
    );
    check(await a.sync() == SyncPhase.idle, 'first client downloads choices');
    final settled = (await tasks.readWorkspace()).tasks.firstWhere(
      (t) => t.id == shared.id,
    );
    check(
      settled.title == 'From E' && settled.priority == TaskPriority.high,
      'keep mine and keep theirs both reach the first client',
    );

    stdout.writeln(
      'PASS: two workers converged against the local backend; lost answer '
      'and crash after commit each made one revision (${faulty.applies} '
      'uploads); invalid token halted the worker; a copied file took a new '
      'identity and set its undelivered work aside; an expired cursor '
      'recovered through a new snapshot; a new server epoch stopped the old '
      'build and the new build moved there with a new identity; tags, '
      'milestones, views, the default view, deletion and undo reached a '
      'fresh client; keep mine and keep theirs settled a two-client '
      'conflict.',
    );
  } finally {
    for (final client in open) {
      await client.close();
    }
    real.close();
    denied.close();
    // An open stdin subscription would keep the process alive.
    await _answers.cancel();
  }
}
