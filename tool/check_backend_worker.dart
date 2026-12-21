// Two synthetic clients, each a real SQLite account store with its own sync
// worker, exchange a task with the local test backend. Run only by
// tool/test_backend_worker.py, which supplies a synthetic account through the
// environment. Prints states and counts, never tokens or task content.
import 'dart:async';
import 'dart:io';

import 'package:dourstuff/data/local/account_store.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/sync/account_sync_worker.dart';
import 'package:dourstuff/data/sync/supabase_sync_transport.dart';
import 'package:dourstuff/domain/account_sync.dart';
import 'package:dourstuff/domain/account_sync_rpc.dart';
import 'package:uuid/uuid.dart';

import 'check_backend_transport.dart' show check, env;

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
    check(reply is SyncSuccess<ApplyResult>, 'server accepted the upload');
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
  final a = client('client-a', faulty), b = client('client-b', real);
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

    stdout.writeln(
      'PASS: two workers converged against the local backend: 3 commands, '
      '3 revisions, ${faulty.applies} uploads from the first client; lost '
      'answer and crash after commit each made one revision; invalid token '
      'halted the worker.',
    );
  } finally {
    for (final client in open) {
      await client.close();
    }
    real.close();
    denied.close();
  }
}
