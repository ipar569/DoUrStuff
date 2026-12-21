// Two synthetic clients, each a real SQLite account store, exchange a task
// with the local test backend through SupabaseSyncTransport. Run only by
// tool/test_backend_transport.py, which supplies a synthetic account through
// the environment. Prints states and counts, never tokens or task content.
import 'dart:convert';
import 'dart:io';

import 'package:dourstuff/data/local/account_store.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/sync/supabase_sync_transport.dart';
import 'package:dourstuff/domain/account_sync.dart';
import 'package:dourstuff/domain/account_sync_codec.dart';
import 'package:dourstuff/domain/account_sync_rpc.dart';
import 'package:uuid/uuid.dart';

String env(String name) {
  final value = Platform.environment[name];
  if (value == null || value.isEmpty) throw StateError('Missing $name.');
  return value;
}

void check(bool condition, String label) {
  if (!condition) throw StateError('Failed: $label');
}

T ok<T>(SyncReply<T> reply, String label) => switch (reply) {
  SyncSuccess<T>(:final value) => value,
  SyncFailure<T>(:final code) => throw StateError('$label: ${code.name}'),
};

final class Client {
  Client(this.db, this.store, this.transport, this.epoch);
  final AppDatabase db;
  final AccountStore store;
  final SupabaseSyncTransport transport;
  final String epoch;

  static Future<Client> start(
    File file,
    Uri backend,
    String owner,
    String epoch,
    SupabaseSyncTransport transport,
  ) async {
    final db = AppDatabase.file(file);
    await db.initializeProfile(AccountStore.profileId(owner, backend: backend));
    final store = await AccountStore.open(db, owner, backend: backend);
    final device =
        (await db
                .customSelect('SELECT device_epoch FROM profile_metadata')
                .getSingle())
            .read<String>('device_epoch');
    ok(
      await transport.registerDevice(
        RegisterDeviceRequest(deviceEpoch: device, serverEpoch: epoch),
      ),
      'register',
    );
    final manifest = ok(
      await transport.beginSnapshotWithRecovery(BeginSnapshotRequest(epoch)),
      'snapshot begin',
    );
    final now = DateTime.now().toUtc();
    await store.beginSnapshot(manifest, now);
    for (var page = 0; page < manifest.pageCount; page++) {
      await store.stagePage(
        ok(
          await transport.readSnapshotPageWithRecovery(
            SnapshotPageRequest(
              serverEpoch: epoch,
              token: manifest.token,
              page: page,
            ),
          ),
          'snapshot page',
        ),
        now,
      );
    }
    await store.installSnapshot(now);
    return Client(db, store, transport, epoch);
  }

  /// Sends [operations]. With [dropFirst] the first answer is thrown away, as
  /// if the connection failed after the server committed.
  Future<ApplyResult> send(
    List<AccountOperation> operations, {
    bool dropFirst = false,
  }) async {
    final request = ApplyRequest(
      cursor: (await store.checkpoint())!,
      operations: operations,
    );
    final first = ok(await transport.apply(request), 'apply');
    var result = first;
    if (dropFirst) {
      result = ok(await transport.apply(request), 'apply retry');
      check(
        jsonEncode(applyCodec.encodeReply(SyncSuccess(result))) ==
            jsonEncode(applyCodec.encodeReply(SyncSuccess(first))),
        'retry after a dropped response returns the same receipts',
      );
    }
    await store.retainApplyResult(request, result);
    return result;
  }

  /// Downloads until the server has nothing more. Returns the page count.
  Future<int> download() async {
    var pages = 0;
    while (true) {
      final request = PullRequest((await store.checkpoint())!);
      final result = ok(await transport.pullWithRecovery(request), 'pull');
      await store.applyPull(request, result);
      pages++;
      if (!result.changes.hasMore) return pages;
    }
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
  SupabaseSyncTransport transport(String? value) => SupabaseSyncTransport(
    backend: backend,
    publishableKey: env('DOURSTUFF_SYNC_KEY'),
    accessToken: () async => value,
  );
  final dir = Directory(args.single);
  final wire = transport(token);
  final a = await Client.start(
    File('${dir.path}/client-a.sqlite'),
    backend,
    owner,
    epoch,
    wire,
  );
  Client? b;
  try {
    const uuid = Uuid();
    final task = SyncEntity(SyncEntityKind.task, [uuid.v4()]);
    final now = DateTime.now().toUtc();
    FieldPatch absent(Object? value) => FieldPatch(const AbsentBase(), value);

    // Client A creates a task offline, then uploads it. The first answer is
    // dropped.
    final creation = await a.store.commitCommand(
      operationId: uuid.v4(),
      entity: task,
      command: 'task.create',
      patches: {
        'title': absent('First title'),
        'priority': absent('none'),
        'existence': absent(true),
        'status_group': absent({'status': 'todo', 'completed_at': null}),
      },
      occurredAtUtc: now,
    );
    final created = await a.send([creation], dropFirst: true);
    check(
      (created.results.single as OperationReceipt).disposition ==
          ReceiptDisposition.applied,
      'create applied',
    );
    var pages = await a.download();
    var seenByA = await a.store.projection(task);
    check(seenByA.accepted != null, 'creator has the accepted task');
    check(seenByA.unresolvedRecovery.isEmpty, 'creator has no recovery');

    // Client B is a second device of the same account. It starts from a
    // snapshot and must already see the task.
    b = await Client.start(
      File('${dir.path}/client-b.sqlite'),
      backend,
      owner,
      epoch,
      wire,
    );
    var seenByB = await b.store.projection(task);
    check(seenByB.visible, 'second client sees the task');
    check(seenByB.values['title'] == 'First title', 'second client title');

    // B renames and completes it from what it observed.
    ObservedBase observed(String group) {
      final field = seenByB.accepted!.fields[group]!;
      return ObservedBase(field.revision, field.value);
    }

    final rename = await b.store.commitCommand(
      operationId: uuid.v4(),
      entity: task,
      command: 'task.edit',
      patches: {'title': FieldPatch(observed('title'), 'Second title')},
      occurredAtUtc: now,
    );
    final complete = await b.store.commitCommand(
      operationId: uuid.v4(),
      entity: task,
      command: 'task.status',
      patches: {
        'status_group': FieldPatch(observed('status_group'), {
          'status': 'completed',
          'completed_at': now.millisecondsSinceEpoch,
        }),
      },
      occurredAtUtc: now,
    );
    final edited = await b.send([rename, complete]);
    check(
      edited.results.every(
        (r) =>
            r is OperationReceipt &&
            r.disposition == ReceiptDisposition.applied,
      ),
      'rename and completion applied',
    );
    pages += await b.download();

    // A downloads and converges on B's edits.
    pages += await a.download();
    seenByA = await a.store.projection(task);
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

    // A rejected token is reported, not retried as a network fault.
    final denied = transport('not-a-valid-token');
    final refusal = await denied.pullWithRecovery(
      PullRequest((await a.store.checkpoint())!),
    );
    denied.close();
    check(
      refusal is SyncFailure<RecoveryPullResult> &&
          refusal.code == SyncFailureCode.authenticationRequired,
      'invalid token is authenticationRequired',
    );
    stdout.writeln(
      'PASS: two SQLite clients converged through the transport: 3 commands, '
      '$pages pull pages, revision ${(await a.store.checkpoint())!.revision}; '
      'dropped-response retry identical; invalid token refused.',
    );
  } finally {
    await a.db.close();
    await b?.db.close();
    wire.close();
  }
}
