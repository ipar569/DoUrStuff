// Two synthetic clients read and write through the account read model the
// task screen uses, each with its own sync worker, against the local test
// backend. Run only by tool/test_backend_read_model.py, which supplies a
// synthetic account through the environment. Prints states and counts, never
// tokens or task content.
import 'dart:async';
import 'dart:io';

import 'package:dourstuff/data/local/account_store.dart';
import 'package:dourstuff/data/local/account_task_repository.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/sync/account_sync_worker.dart';
import 'package:dourstuff/data/sync/supabase_sync_transport.dart';
import 'package:dourstuff/domain/account_sync_rpc.dart';
import 'package:dourstuff/domain/task.dart';

import 'check_backend_transport.dart' show check, env;

/// Passes calls to the real transport and can fail downloads, so an upload is
/// acknowledged while its revision has not been downloaded.
final class NoPull implements AccountSyncTransport {
  NoPull(this.inner);
  final AccountSyncTransport inner;
  var refusePull = false;

  @override
  Future<SyncReply<RegisteredDevice>> registerDevice(
    RegisterDeviceRequest request,
  ) => inner.registerDevice(request);

  @override
  Future<SyncReply<ApplyResult>> apply(ApplyRequest request) =>
      inner.apply(request);

  @override
  Future<SyncReply<RecoveryPullResult>> pullWithRecovery(
    PullRequest request,
  ) async => refusePull
      ? const SyncFailure(SyncFailureCode.unavailable)
      : await inner.pullWithRecovery(request);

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
  late AccountSyncWorker worker;
  late AccountTaskRepository tasks;
  late StreamSubscription<Workspace> _watch;

  /// What the task screen would be showing, delivered by the stream alone.
  List<Task> shown = const [];

  Future<void> open() async {
    db = AppDatabase.file(file);
    await db.initializeProfile(AccountStore.profileId(owner, backend: backend));
    final store = await AccountStore.open(db, owner, backend: backend);
    worker = AccountSyncWorker(
      store: store,
      transport: transport,
      serverEpoch: epoch,
      pollInterval: null,
    );
    tasks = AccountTaskRepository(store);
    _watch = tasks.watchWorkspace().listen((w) => shown = w.tasks);
  }

  Future<void> close() async {
    await _watch.cancel();
    await worker.close();
    await db.close();
  }

  Future<SyncPhase> sync() async {
    worker.resume();
    await worker.settled();
    return worker.status.phase;
  }

  Future<void> shows(bool Function(List<Task>) reached, String label) async {
    final give = DateTime.now().add(const Duration(seconds: 10));
    while (!reached(shown) && DateTime.now().isBefore(give)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    check(reached(shown), label);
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

  /// The server's decision for every field this device proposed.
  Future<Set<String>> outcomes() async => {
    for (final row
        in await db
            .customSelect('SELECT disposition FROM account_field_outcomes')
            .get())
      row.read<String>('disposition'),
  };
}

Future<void> main(List<String> args) async {
  if (args.length != 1) throw ArgumentError('Expected a work directory.');
  final backend = Uri.parse(env('DOURSTUFF_SYNC_URL'));
  // This writes synthetic tasks, so it only ever talks to the local stack.
  if (backend.scheme != 'http' ||
      !(backend.host == '127.0.0.1' || backend.host == 'localhost')) {
    throw ArgumentError('Only the local test backend is allowed.');
  }
  final real = SupabaseSyncTransport(
    backend: backend,
    publishableKey: env('DOURSTUFF_SYNC_KEY'),
    accessToken: () async => env('DOURSTUFF_SYNC_TOKEN'),
  );
  final noPull = NoPull(real);
  final dir = Directory(args.single);
  Client client(String name, AccountSyncTransport transport) => Client(
    File('${dir.path}/$name.sqlite'),
    backend,
    env('DOURSTUFF_SYNC_OWNER'),
    env('DOURSTUFF_SYNC_EPOCH'),
    transport,
  );
  final a = client('client-a', noPull), b = client('client-b', real);
  final open = <Client>[];
  try {
    await a.open();
    open.add(a);
    check(await a.sync() == SyncPhase.idle, 'first client bootstraps');

    // Three commands before any upload: each later one rests on the pending
    // creation. The creation carries the optional fields too.
    var task = await a.tasks.saveTask(
      TaskDraft(
        title: 'First title',
        description: 'Some notes',
        estimateMinutes: 20,
        due: Due.date(CivilDate(2026, 12, 24)),
      ),
    );
    task = await a.tasks.saveTask(
      TaskDraft.from(task)
        ..title = 'Second title'
        ..priority = TaskPriority.high,
      base: task,
    );
    await a.tasks.setCompleted(task.id, completed: true);
    await a.shows(
      (t) => t.length == 1 && t.single.status == TaskStatus.completed,
      'screen shows local work before upload',
    );
    check((await a.states()).every((s) => s == 'pending'), 'three pending');
    check(await a.sync() == SyncPhase.idle, 'first client uploads');
    check(
      (await a.states()).join(',') == 'acknowledged,acknowledged,acknowledged',
      'all acknowledged',
    );
    check(
      (await a.outcomes()).difference({'applied'}).isEmpty,
      'server applied every field of the chained commands',
    );

    // Acknowledged but not downloaded: the next edit rests on the receipt.
    task = a.shown.single;
    task = await a.tasks.saveTask(
      TaskDraft.from(task)..title = 'Third title',
      base: task,
    );
    noPull.refusePull = true;
    check(await a.sync() == SyncPhase.retrying, 'upload without download');
    check((await a.states()).last == 'acknowledged', 'fourth acknowledged');
    task = await a.tasks.saveTask(
      TaskDraft.from(task)..title = 'Fourth title',
      base: task,
    );
    noPull.refusePull = false;
    check(await a.sync() == SyncPhase.idle, 'download resumes');
    check(
      (await a.outcomes()).difference({'applied'}).isEmpty,
      'server applied the edit based on a receipt',
    );

    // The second device's screen fills from its first sync alone.
    await b.open();
    open.add(b);
    check(b.shown.isEmpty, 'second client starts empty');
    check(await b.sync() == SyncPhase.idle, 'second client bootstraps');
    await b.shows(
      (t) =>
          t.length == 1 &&
          t.single.title == 'Fourth title' &&
          t.single.description == 'Some notes' &&
          t.single.priority == TaskPriority.high &&
          t.single.estimateMinutes == 20 &&
          t.single.due.date.toString() == '2026-12-24' &&
          t.single.status == TaskStatus.completed,
      'second screen shows every field without a read',
    );

    // B reopens the downloaded task and changes its notes in one edit;
    // A's screen follows after A syncs.
    await b.tasks.saveTask(
      TaskDraft.from(b.shown.single)
        ..status = TaskStatus.todo
        ..description = 'Other notes',
      base: b.shown.single,
    );
    final dbg = await b.sync();
    stdout.writeln(
      'DEBUG ${dbg.name} ${b.worker.status.failure} ${b.worker.status.fault}',
    );
    check(await b.sync() == SyncPhase.idle, 'second client uploads');
    check(
      (await b.outcomes()).join() == 'applied',
      'server applied status and notes in one edit',
    );
    check(await a.sync() == SyncPhase.idle, 'first client downloads');
    await a.shows(
      (t) =>
          t.single.status == TaskStatus.todo &&
          t.single.completedAt == null &&
          t.single.description == 'Other notes',
      'first screen shows the reopen without a read',
    );
    check(
      a.shown.single.title == b.shown.single.title,
      'both screens agree on the title',
    );
    stdout.writeln(
      'PASS: two read models converged against the local backend: '
      '${(await a.states()).length} commands from the first client, '
      '${(await b.states()).length} from the second, every field applied.',
    );
  } finally {
    for (final c in open) {
      await c.close();
    }
  }
}
