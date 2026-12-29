import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dourstuff/data/local/account_store.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/sync/account_sync_worker.dart';
import 'package:dourstuff/domain/account_sync.dart';
import 'package:dourstuff/domain/account_sync_codec.dart';
import 'package:dourstuff/domain/account_sync_rpc.dart';
import 'package:flutter_test/flutter_test.dart';

String id(int n) => '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';
final owner = id(1);
final epoch = id(99);
final start = DateTime.utc(2026, 12, 21);

/// An in-memory server with the protocol's contract for what the worker
/// relies on: contiguous device sequences, the original receipt for a repeat,
/// a revision log and paged snapshots. It is not the SQL implementation.
final class FakeServer implements AccountSyncTransport {
  var serverEpoch = epoch;
  var revision = 0;
  final waters = <String, int>{};
  final receipts = <String, OperationReceipt>{};
  final shadows = <String, ShadowRecord>{};
  final log = <RevisionGroup>[];

  /// Status history by revision, sent with the revision as the server does.
  final history = <int, StatusHistoryEvent>{};
  final calls = <String>[];
  final batches = <List<int>>[];
  final pagesRead = <int>[];
  var tokens = 0;
  var pullLimit = 200;
  var snapshotPageSize = 100;

  /// As after receipt retention: a repeat is known but its receipt is gone.
  var forgetReceipts = false;

  /// Sets a field aside as a conflict when its observed base is not the
  /// current revision and its value differs, as the server does. Off by
  /// default: most tests here apply every change.
  var detectConflicts = false;

  /// Unresolved conflict candidates, and closures by revision.
  final candidates = <String, RecoveryRecord>{};
  var candidateCount = 0;
  final closures = <int, List<RecoveryResolution>>{};
  final decided = <String, ResolveRecoveryResult>{};

  /// A wrong server: promises more changes and sends none.
  var stallPull = false;
  final captures =
      <String, (AccountCursor, List<ShadowRecord>, Map<String, int>)>{};

  /// Decides a call before it runs. A failure here means the server did
  /// nothing.
  SyncFailureCode? Function(String call)? refuse;
  int? retryAfterSeconds;

  /// Loses the answer of a call after the server has committed it.
  bool Function(String call)? dropAnswer;

  /// Runs while a call is in flight.
  Future<void> Function(String call)? during;

  DateTime now = start;

  Future<SyncReply<T>> _serve<T>(
    String call,
    SyncReply<T> Function() run,
  ) async {
    calls.add(call);
    await during?.call(call);
    final refused = refuse?.call(call);
    if (refused != null) {
      return SyncFailure(refused, retryAfterSeconds: retryAfterSeconds);
    }
    final reply = run();
    if (dropAnswer?.call(call) ?? false) {
      return const SyncFailure(SyncFailureCode.unavailable);
    }
    return reply;
  }

  @override
  Future<SyncReply<RegisteredDevice>> registerDevice(
    RegisterDeviceRequest request,
  ) => _serve('register', () {
    if (request.serverEpoch != serverEpoch) {
      return const SyncFailure(SyncFailureCode.serverEpochChanged);
    }
    return SyncSuccess(
      RegisteredDevice(
        cursor: (serverEpoch: serverEpoch, revision: revision),
        highWater: waters.putIfAbsent(request.deviceEpoch, () => 0),
      ),
    );
  });

  @override
  Future<SyncReply<ApplyResult>> apply(ApplyRequest request) => _serve(
    'apply',
    () {
      if (request.cursor.serverEpoch != serverEpoch) {
        return const SyncFailure(SyncFailureCode.serverEpochChanged);
      }
      final device = request.operations.first.deviceEpoch;
      batches.add([for (final o in request.operations) o.sequence]);
      final results = <OperationResult>[];
      for (final operation in request.operations) {
        final water = waters[device] ?? 0;
        final old = receipts[operation.operationId];
        if (old != null) {
          results.add(
            forgetReceipts
                ? AlreadyProcessed(operation.operationId, operation.sequence)
                : old,
          );
          continue;
        }
        if (operation.sequence != water + 1) {
          return SyncFailure(
            SyncFailureCode.sequenceGap,
            expectedSequence: water + 1,
          );
        }
        revision++;
        waters[device] = operation.sequence;
        final before = shadows[operation.entity.identity];
        if (isGenerateCommand(operation.command) && before != null) {
          // As the server: what exists stands. Tests here only generate
          // the same occurrence, so no group differs without an edit.
          final receipt = OperationReceipt(
            operationId: operation.operationId,
            sequence: operation.sequence,
            revision: revision,
            disposition: ReceiptDisposition.applied,
            fields: [
              for (final group in operation.patches.keys)
                FieldOutcome(
                  group: group,
                  disposition: FieldDisposition.equivalent,
                  accepted: before.fields[group]!,
                ),
            ],
          );
          log.add(RevisionGroup(revision: revision, records: [], recovery: []));
          receipts[operation.operationId] = receipt;
          results.add(receipt);
          continue;
        }
        final conflicts = <String, RecoveryRecord>{
          if (detectConflicts)
            for (final MapEntry(key: group, value: patch)
                in operation.patches.entries)
              if ((patch.base, before?.fields[group])
                  case (ObservedBase(revision: final seen), final current?)
                  when seen != current.revision &&
                      canonicalSyncJson(current.value) !=
                          canonicalSyncJson(patch.value))
                group: RecoveryRecord(
                  id: id(5000 + ++candidateCount),
                  revision: revision,
                  operation: operation,
                  group: group,
                  disposition: FieldDisposition.conflict,
                  canonical: current,
                ),
        };
        candidates.addAll({for (final c in conflicts.values) c.id: c});
        final record = ShadowRecord(
          entity: operation.entity,
          fields: {
            ...?before?.fields,
            for (final patch in operation.patches.entries)
              if (!conflicts.containsKey(patch.key))
                patch.key: AcceptedField(revision, patch.value.value),
          },
          // As the server keeps it: the latest deletion, which a restore
          // must name and which outlives the restore.
          deleteOperationId: operation.patches['existence']?.value == false
              ? operation.operationId
              : before?.deleteOperationId,
        );
        shadows[operation.entity.identity] = record;
        final status = operation.patches['status_group'];
        if (status != null &&
            canonicalSyncJson(before?.fields['status_group']?.value) !=
                canonicalSyncJson(status.value)) {
          history[revision] = StatusHistoryEvent(
            operationId: operation.operationId,
            taskId: operation.entity.key.single,
            revision: revision,
            previousStatus: before?.fields['status_group'],
            status: record.fields['status_group']!,
            fields: record.fields,
            provenance: operation.provenance,
            recordedAtUtc: now,
            operation: operation,
          );
        }
        log.add(
          RevisionGroup(
            revision: revision,
            records: [record],
            recovery: conflicts.values.toList(),
          ),
        );
        final receipt = OperationReceipt(
          operationId: operation.operationId,
          sequence: operation.sequence,
          revision: revision,
          disposition: conflicts.isEmpty
              ? ReceiptDisposition.applied
              : conflicts.length == operation.patches.length
              ? ReceiptDisposition.conflict
              : ReceiptDisposition.partial,
          fields: [
            for (final patch in operation.patches.entries)
              if (conflicts[patch.key] case final conflict?)
                FieldOutcome(
                  group: patch.key,
                  disposition: FieldDisposition.conflict,
                  recoveryId: conflict.id,
                )
              else
                FieldOutcome(
                  group: patch.key,
                  disposition: FieldDisposition.applied,
                  accepted: AcceptedField(revision, patch.value.value),
                ),
          ],
        );
        receipts[operation.operationId] = receipt;
        results.add(receipt);
      }
      return SyncSuccess(
        ApplyResult(
          cursor: (serverEpoch: serverEpoch, revision: revision),
          deviceHighWater: waters[device]!,
          results: results,
        ),
      );
    },
  );

  /// One explicit decision, checked as the server checks it: candidate,
  /// revision, the whole observed record and the next sequence. Held
  /// successors are not modelled.
  @override
  Future<SyncReply<ResolveRecoveryResult>> resolveRecovery(
    ResolveRecoveryRequest request,
  ) => _serve('resolve', () {
    if (request.cursor.serverEpoch != serverEpoch) {
      return const SyncFailure(SyncFailureCode.serverEpochChanged);
    }
    // An exact retry gets the first answer.
    if (decided[request.operationId] case final first?) {
      return SyncSuccess(first);
    }
    final water = waters[request.deviceEpoch] ?? 0;
    if (request.sequence > water + 1) {
      return SyncFailure(
        SyncFailureCode.sequenceGap,
        expectedSequence: water + 1,
      );
    }
    if (request.sequence <= water) {
      return const SyncFailure(SyncFailureCode.payloadMismatch);
    }
    final candidate = candidates[request.conflictId];
    if (candidate == null ||
        candidate.revision != request.expectedConflictRevision) {
      return const SyncFailure(SyncFailureCode.recoveryChanged);
    }
    final shadow = shadows[candidate.operation.entity.identity];
    String fields(Map<String, AcceptedField>? f) => canonicalSyncJson({
      for (final e in (f ?? const {}).entries)
        e.key: [e.value.revision, e.value.value],
    });
    if (fields(shadow?.fields) != fields(request.observedFields)) {
      return const SyncFailure(SyncFailureCode.recoveryChanged);
    }
    revision++;
    waters[request.deviceEpoch] = request.sequence;
    final records = <ShadowRecord>[];
    if (request.replacement case final op?) {
      final record = ShadowRecord(
        entity: op.entity,
        fields: {
          ...?shadow?.fields,
          for (final patch in op.patches.entries)
            patch.key: AcceptedField(revision, patch.value.value),
        },
        deleteOperationId: shadow?.deleteOperationId,
      );
      shadows[op.entity.identity] = record;
      records.add(record);
    }
    candidates.remove(candidate.id);
    final closure = RecoveryResolution(
      conflictId: candidate.id,
      expectedConflictRevision: candidate.revision,
      revision: revision,
      operationId: request.operationId,
      deviceEpoch: request.deviceEpoch,
      sequence: request.sequence,
      choice: request.choice,
    );
    closures[revision] = [closure];
    log.add(RevisionGroup(revision: revision, records: records, recovery: []));
    return SyncSuccess(
      decided[request.operationId] = ResolveRecoveryResult(
        (serverEpoch: serverEpoch, revision: revision),
        request.sequence,
        [closure],
      ),
    );
  });

  @override
  Future<SyncReply<RecoveryPullResult>> pullWithRecovery(PullRequest request) =>
      _serve('pull', () {
        if (request.after.serverEpoch != serverEpoch) {
          return const SyncFailure(SyncFailureCode.serverEpochChanged);
        }
        final groups = log
            .where((g) => g.revision > request.after.revision)
            .take(stallPull ? 0 : pullLimit)
            .toList();
        final through = groups.isEmpty
            ? request.after.revision
            : groups.last.revision;
        return SyncSuccess(
          RecoveryPullResult(
            HistoryPullResult(
              through: (serverEpoch: serverEpoch, revision: through),
              committedHighWater: revision,
              hasMore: through < revision,
              groups: [
                for (final g in groups)
                  HistoryRevisionGroup(g, [?history[g.revision]]),
              ],
            ),
            [for (final g in groups) closures[g.revision] ?? const []],
          ),
        );
      });

  @override
  Future<SyncReply<SnapshotManifest>> beginSnapshotWithRecovery(
    BeginSnapshotRequest request,
  ) => _serve('snapshot_begin', () {
    if (request.serverEpoch != serverEpoch) {
      return const SyncFailure(SyncFailureCode.serverEpochChanged);
    }
    final token = id(1000 + ++tokens);
    final records = shadows.values.toList();
    captures[token] = (
      (serverEpoch: serverEpoch, revision: revision),
      records,
      {...waters},
    );
    return SyncSuccess(_manifest(token));
  });

  int _pageCount(int records) =>
      records == 0 ? 1 : (records + snapshotPageSize - 1) ~/ snapshotPageSize;

  SnapshotManifest _manifest(String token) {
    final (at, records, waters) = captures[token]!;
    return SnapshotManifest(
      token: token,
      at: at,
      expiresAtUtc: now.add(const Duration(hours: 24)),
      pageCount: _pageCount(records.length),
      recordCount: records.length,
      deviceHighWaters: waters,
    );
  }

  @override
  Future<SyncReply<RecoverySnapshotPage>> readSnapshotPageWithRecovery(
    SnapshotPageRequest request,
  ) => _serve('snapshot_page', () {
    final capture = captures[request.token];
    if (capture == null) {
      return const SyncFailure(SyncFailureCode.snapshotExpired);
    }
    pagesRead.add(request.page);
    final (at, records, _) = capture;
    final from = request.page * snapshotPageSize;
    return SyncSuccess(
      RecoverySnapshotPage(
        HistorySnapshotPage(
          SnapshotPage(
            token: request.token,
            at: at,
            page: request.page,
            isLast: request.page == _pageCount(records.length) - 1,
            records: records.skip(from).take(snapshotPageSize).toList(),
            recovery: const [],
          ),
          const [],
        ),
        const [],
      ),
    );
  });

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// Captures what the worker schedules so a test decides when time passes.
final class FakeSchedule {
  final pending = <(Duration, void Function())>[];
  var cancelled = 0;

  void Function() call(Duration delay, void Function() run) {
    final entry = (delay, run);
    pending.add(entry);
    return () {
      if (pending.remove(entry)) cancelled++;
    };
  }

  Duration get delay => pending.single.$1;

  void fire() {
    final entry = pending.single;
    pending.clear();
    entry.$2();
  }
}

final class Client {
  Client(this.file, this.server, {this.pollInterval});
  final File file;
  final FakeServer server;
  final Duration? pollInterval;
  final schedule = FakeSchedule();
  late AppDatabase db;
  late AccountStore store;
  late AccountSyncWorker worker;
  var jitter = 1.0;

  /// The server epoch this build is made for.
  var buildEpoch = epoch;

  /// Device identities this client takes when it needs a new one.
  static var _devices = 900000;
  final identities = <String>[];

  /// How far this device's clock is ahead of the server's.
  var skew = Duration.zero;

  Future<void> open() async {
    db = AppDatabase.file(file);
    await db.initializeProfile(AccountStore.profileId(owner));
    store = await AccountStore.open(db, owner);
    worker = AccountSyncWorker(
      store: store,
      transport: server,
      serverEpoch: buildEpoch,
      pollInterval: pollInterval,
      nowUtc: () => server.now.add(skew),
      schedule: schedule.call,
      jitter: () => jitter,
      newDeviceEpoch: () {
        final device = id(++_devices);
        identities.add(device);
        return device;
      },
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

  static var _next = 500000;
  String _operationId() => id(++_next);

  Future<AccountOperation> create(
    int task,
    String title, {
    String? description,
  }) => store.commitCommand(
    operationId: _operationId(),
    entity: SyncEntity(SyncEntityKind.task, [id(task)]),
    command: 'task.create',
    patches: {
      for (final entry in {
        'title': title,
        'priority': 'none',
        'existence': true,
        'status_group': {'status': 'todo', 'completed_at': null},
        'description': ?description,
      }.entries)
        entry.key: FieldPatch(const AbsentBase(), entry.value),
    },
    occurredAtUtc: start,
  );

  Future<AccountOperation> rename(int task, String title) async {
    final entity = SyncEntity(SyncEntityKind.task, [id(task)]);
    final seen = (await store.projection(entity)).accepted!.fields['title']!;
    return store.commitCommand(
      operationId: _operationId(),
      entity: entity,
      command: 'task.edit',
      patches: {
        'title': FieldPatch(ObservedBase(seen.revision, seen.value), title),
      },
      occurredAtUtc: start,
    );
  }

  Future<Object?> title(int task) async =>
      (await store.projection(SyncEntity(SyncEntityKind.task, [id(task)])))
          .accepted
          ?.fields['title']
          ?.value;

  Future<String> device() async => (await store.syncState()).deviceEpoch;

  Future<List<String>> states() async => [
    for (final row
        in await db
            .customSelect(
              'SELECT transport_state FROM account_operations ORDER BY sequence',
            )
            .get())
      row.read<String>('transport_state'),
  ];
}

void main() {
  late Directory dir;
  late FakeServer server;
  final clients = <Client>[];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('sync-worker-');
    server = FakeServer();
  });
  tearDown(() async {
    for (final client in clients) {
      await client.close();
    }
    clients.clear();
    await dir.delete(recursive: true);
  });

  Future<Client> client(String name, {Duration? pollInterval}) async {
    final c = Client(
      File('${dir.path}/$name.sqlite'),
      server,
      pollInterval: pollInterval,
    );
    await c.open();
    clients.add(c);
    return c;
  }

  /// Holds the next apply open. Returns a future for the call having
  /// started and the function that lets it go.
  (Future<void>, void Function()) holdApply() {
    final reached = Completer<void>(), hang = Completer<void>();
    server.during = (call) async {
      if (call != 'apply') return;
      if (!reached.isCompleted) reached.complete();
      await hang.future;
    };
    void release() {
      if (!hang.isCompleted) hang.complete();
    }

    addTearDown(release);
    return (reached.future, release);
  }

  /// Closes the worker and the database and opens the file again. Nothing
  /// held in memory survives, but the process itself is not killed.
  Future<void> restart(Client c) async {
    await c.close();
    await c.open();
  }

  test('first pass registers, installs a snapshot and goes idle', () async {
    final a = await client('a');
    expect(a.worker.status.phase, SyncPhase.idle);
    expect(server.calls, isEmpty, reason: 'nothing happens before resume');
    expect(await a.sync(), SyncPhase.idle);
    expect(server.calls, [
      'register',
      'snapshot_begin',
      'snapshot_page',
      'pull',
    ]);
    expect(await a.store.checkpoint(), (serverEpoch: epoch, revision: 0));
    // The next pass neither registers nor snapshots again.
    server.calls.clear();
    expect(await a.sync(), SyncPhase.idle);
    expect(server.calls, ['pull']);
  });

  test('two clients converge on create and rename', () async {
    final a = await client('a'), b = await client('b');
    await a.sync();
    await a.create(7, 'First');
    a.worker.kick();
    await a.worker.settled();
    expect(await a.states(), ['acknowledged']);
    expect(await a.title(7), 'First');

    // B starts later and gets the task from its first snapshot.
    await b.sync();
    expect(await b.title(7), 'First');
    await b.rename(7, 'Second');
    b.worker.kick();
    await b.worker.settled();

    expect(await a.sync(), SyncPhase.idle);
    expect(await a.title(7), 'Second');
    expect(await b.title(7), 'Second');
    expect(await a.store.checkpoint(), await b.store.checkpoint());
    expect(server.revision, 2);
  });

  test('a lost answer is retried and makes one mutation', () async {
    final a = await client('a');
    await a.sync();
    final operation = await a.create(7, 'First');
    var drops = 1;
    server.dropAnswer = (call) => call == 'apply' && drops-- > 0;
    a.worker.kick();
    await a.worker.settled();
    expect(a.worker.status.phase, SyncPhase.retrying);
    expect(a.worker.status.failure, SyncFailureCode.unavailable);
    expect(server.revision, 1, reason: 'the server committed');
    expect(await a.states(), ['pending']);
    final committed = server.receipts[operation.operationId];

    expect(a.schedule.delay, AccountSyncWorker.firstRetry);
    a.schedule.fire();
    await a.worker.settled();
    expect(a.worker.status.phase, SyncPhase.idle);
    expect(await a.states(), ['acknowledged']);
    expect(server.revision, 1, reason: 'the repeat changed nothing');
    expect(server.batches, [
      [1],
      [1],
    ]);
    expect(server.receipts[operation.operationId], same(committed));
    expect(await a.title(7), 'First');
  });

  test('a crash after the server committed resumes from SQLite', () async {
    final a = await client('a');
    await a.sync();
    await a.create(7, 'First');
    await a.create(8, 'Other');
    // The answer never arrives and the process ends inside the call.
    final (reached, release) = holdApply();
    a.worker.kick();
    await reached;
    final closing = restart(a);
    release();
    await closing;
    server.during = null;
    expect(server.revision, 2, reason: 'the server committed both');
    expect(await a.states(), ['pending', 'pending']);

    server.calls.clear();
    expect(await a.sync(), SyncPhase.idle);
    expect(server.calls, ['register', 'apply', 'pull']);
    expect(await a.states(), ['acknowledged', 'acknowledged']);
    expect(server.revision, 2);
    expect(server.log, hasLength(2));
    expect(await a.title(7), 'First');
    expect(await a.title(8), 'Other');
  });

  test('retry delays grow, are capped and reset after success', () async {
    final a = await client('a');
    await a.sync();
    server.refuse = (_) => SyncFailureCode.unavailable;
    final delays = <Duration>[];
    a.worker.resume();
    await a.worker.settled();
    for (var i = 0; i < 10; i++) {
      delays.add(a.schedule.delay);
      a.schedule.fire();
      await a.worker.settled();
      expect(a.worker.status.phase, SyncPhase.retrying);
    }
    expect(delays.take(4), const [
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 16),
    ]);
    expect(delays.last, AccountSyncWorker.longestRetry);
    // Jitter only ever shortens, to no less than half.
    a.jitter = 0;
    a.schedule.fire();
    await a.worker.settled();
    expect(a.schedule.delay, AccountSyncWorker.longestRetry * 0.5);

    server.refuse = null;
    a.jitter = 1;
    a.schedule.fire();
    await a.worker.settled();
    expect(a.worker.status.phase, SyncPhase.idle);
    server.refuse = (_) => SyncFailureCode.unavailable;
    a.worker.resume();
    await a.worker.settled();
    expect(a.schedule.delay, AccountSyncWorker.firstRetry);
  });

  test('a rate limit waits at least as long as the server asked', () async {
    final a = await client('a');
    await a.sync();
    server
      ..refuse = ((_) => SyncFailureCode.rateLimited)
      ..retryAfterSeconds = 90;
    await a.sync();
    expect(a.worker.status.phase, SyncPhase.retrying);
    expect(a.worker.status.failure, SyncFailureCode.rateLimited);
    expect(a.schedule.delay, const Duration(seconds: 90));
    // A local save does not shorten it.
    server.calls.clear();
    a.worker.kick();
    await a.worker.settled();
    expect(server.calls, isEmpty);
    expect(a.schedule.pending, hasLength(1));
  });

  test('a refused session waits for resume and never loops', () async {
    final a = await client('a');
    await a.sync();
    await a.create(7, 'First');
    server.refuse = (_) => SyncFailureCode.authenticationRequired;
    a.worker.kick();
    await a.worker.settled();
    expect(a.worker.status.phase, SyncPhase.signInRequired);
    expect(a.schedule.pending, isEmpty);
    server.calls.clear();
    a.worker.kick();
    await a.worker.settled();
    expect(server.calls, isEmpty);
    expect(await a.states(), ['pending']);

    server.refuse = null;
    expect(await a.sync(), SyncPhase.idle);
    expect(await a.states(), ['acknowledged']);
  });

  test('an unsupported reply blocks with a slow retry', () async {
    final a = await client('a');
    await a.sync();
    await a.create(7, 'First');
    server.refuse = (call) =>
        call == 'apply' ? SyncFailureCode.unsupportedProtocol : null;
    a.worker.kick();
    await a.worker.settled();
    expect(a.worker.status.phase, SyncPhase.blocked);
    expect(a.schedule.delay, AccountSyncWorker.blockedRetry);
    expect(await a.states(), ['pending']);
    server.refuse = null;
    a.schedule.fire();
    await a.worker.settled();
    expect(a.worker.status.phase, SyncPhase.idle);
    expect(await a.states(), ['acknowledged']);
  });

  test('a deleted account is final', () async {
    final a = await client('a');
    await a.sync();
    server.refuse = (_) => SyncFailureCode.accountDeleted;
    expect(await a.sync(), SyncPhase.accountDeleted);
    expect(a.schedule.pending, isEmpty);
    server
      ..refuse = null
      ..calls.clear();
    expect(await a.sync(), SyncPhase.accountDeleted);
    a.worker.kick();
    await a.worker.settled();
    expect(server.calls, isEmpty);
  });

  test(
    'what this build cannot recover from stops without uploading on a guess',
    () async {
      for (final code in [SyncFailureCode.serverEpochChanged]) {
        final a = await client(code.name);
        await a.sync();
        await a.create(7, 'First');
        server.refuse = (call) => call == 'apply' ? code : null;
        a.worker.kick();
        await a.worker.settled();
        expect(
          a.worker.status.phase,
          SyncPhase.recoveryRequired,
          reason: code.name,
        );
        expect(a.worker.status.failure, code);
        expect(a.schedule.pending, isEmpty);
        expect(await a.states(), ['pending']);
        expect(a.identities, isEmpty);
        server.calls.clear();
        a.worker.kick();
        await a.worker.settled();
        expect(server.calls, isEmpty);
        server.refuse = null;
      }
    },
  );

  test('an expired cursor downloads a new snapshot and continues', () async {
    final a = await client('a'), b = await client('b');
    await a.sync();
    await b.sync();
    await b.create(8, 'From b');
    b.worker.kick();
    await b.worker.settled();
    await a.create(7, 'First');
    var refused = 0;
    server.refuse = (call) => call == 'apply' && refused++ == 0
        ? SyncFailureCode.cursorExpired
        : null;
    server.calls.clear();
    a.worker.kick();
    await a.worker.settled();
    expect(a.worker.status.phase, SyncPhase.idle);
    expect(server.calls, [
      'apply',
      'snapshot_begin',
      'snapshot_page',
      'apply',
      'pull',
    ]);
    expect(await a.states(), ['acknowledged']);
    expect(await a.title(8), 'From b');
    expect(a.identities, isEmpty);

    // Expired again straight after: one new snapshot per pass, then stop.
    await a.create(9, 'Second');
    server.refuse = (call) =>
        call == 'apply' ? SyncFailureCode.cursorExpired : null;
    a.worker.kick();
    await a.worker.settled();
    expect(a.worker.status.phase, SyncPhase.recoveryRequired);
    expect(a.worker.status.failure, SyncFailureCode.cursorExpired);
    expect(await a.states(), ['acknowledged', 'pending']);
  });

  for (final code in [
    SyncFailureCode.sequenceGap,
    SyncFailureCode.payloadMismatch,
  ]) {
    test('${code.name} sets work aside under a new identity', () async {
      final a = await client('a');
      await a.sync();
      await a.create(7, 'First');
      final first = await a.device();
      var refused = 0;
      server.refuse = (call) => call == 'apply' && refused++ == 0 ? code : null;
      server.calls.clear();
      a.worker.kick();
      await a.worker.settled();
      expect(a.worker.status.phase, SyncPhase.idle);
      expect(a.worker.status.unreconciled, isTrue);
      expect(server.calls, ['apply', 'register', 'pull']);
      expect(await a.device(), a.identities.single);
      expect(await a.states(), ['pending'], reason: 'set aside, never sent');
      expect(server.waters[first], 0);
      expect(server.waters[a.identities.single], 0);
      expect(
        (await a.store.projection(SyncEntity(SyncEntityKind.task, [id(7)])))
            .visible,
        isFalse,
      );

      await a.create(8, 'Again');
      a.worker.kick();
      await a.worker.settled();
      expect(server.batches.last, [1]);
      expect(server.waters[a.identities.single], 1);
      expect(await a.title(8), 'Again');

      // A later pass can recover again: each identity is new.
      await a.create(9, 'Third');
      server.refuse = (call) => call == 'apply' ? code : null;
      a.worker.kick();
      await a.worker.settled();
      expect(a.worker.status.phase, SyncPhase.idle);
      expect(a.identities, hasLength(2));
      expect(await a.states(), ['pending', 'acknowledged', 'pending']);
    });
  }

  test(
    'a device identity the server knows further than this file is replaced',
    () async {
      final a = await client('a');
      await a.sync();
      await a.create(7, 'First');
      final first = await a.device();
      // As after restoring an old copy of the file: the server already holds
      // sequence 1 and 2 from this device.
      server.waters[first] = 2;
      await restart(a);
      server.calls.clear();
      expect(await a.sync(), SyncPhase.idle);
      expect(a.worker.status.unreconciled, isTrue);
      expect(server.calls, ['register', 'register', 'pull']);
      expect(await a.device(), a.identities.single);
      expect(await a.states(), ['pending']);
      expect(server.waters[first], 2);
      expect(server.batches, isEmpty);
    },
  );

  test('a build for a restored backend moves to its epoch with a new '
      'identity', () async {
    final a = await client('a'), b = await client('b');
    await a.sync();
    await b.sync();
    await a.create(7, 'Kept');
    a.worker.kick();
    await a.worker.settled();
    await a.create(8, 'Lost');
    a.worker.kick();
    await a.worker.settled();
    await a.create(9, 'Unsent');
    final first = await a.device();

    // The backend is restored from a backup taken after a's first operation
    // and given a new epoch. The old build only learns that it is outdated.
    server
      ..serverEpoch = id(98)
      ..shadows.remove(SyncEntity(SyncEntityKind.task, [id(8)]).identity)
      ..waters[first] = 1
      ..log.clear();
    server.calls.clear();
    expect(await a.sync(), SyncPhase.recoveryRequired);
    expect(a.worker.status.failure, SyncFailureCode.serverEpochChanged);
    expect(server.calls, ['apply']);
    expect(a.identities, isEmpty);

    // A build for the new epoch registers a new identity there first.
    a.buildEpoch = id(98);
    await restart(a);
    server.calls.clear();
    expect(await a.sync(), SyncPhase.idle);
    expect(server.calls, [
      'register',
      'snapshot_begin',
      'snapshot_page',
      'pull',
    ]);
    expect(a.worker.status.unreconciled, isTrue);
    final state = await a.store.syncState();
    expect(state.cursor?.serverEpoch, id(98));
    expect(state.deviceEpoch, a.identities.single);
    expect(state.nextSequence, 1);
    expect(await a.states(), ['acknowledged', 'reconcile', 'pending']);
    expect(await a.title(7), 'Kept');
    expect(await a.title(8), isNull);
    expect(server.waters[first], 1);

    // New work goes to the new epoch under the new identity.
    await a.create(10, 'After');
    a.worker.kick();
    await a.worker.settled();
    expect(server.batches.last, [1]);
    expect(await a.title(10), 'After');
  });

  test('a new epoch that refuses the new identity changes nothing', () async {
    final a = await client('a');
    await a.sync();
    await a.create(7, 'First');
    final first = await a.device();
    a.buildEpoch = id(98);
    await restart(a);
    server.calls.clear();
    expect(await a.sync(), SyncPhase.recoveryRequired);
    expect(a.worker.status.failure, SyncFailureCode.serverEpochChanged);
    expect(server.calls, ['register']);
    expect(await a.device(), first);
    expect((await a.store.syncState()).cursor?.serverEpoch, epoch);
    expect(await a.states(), ['pending']);
  });

  test('pending work is sent in order, 32 at a time', () async {
    final a = await client('a');
    await a.sync();
    for (var i = 0; i < 40; i++) {
      await a.create(100 + i, 'Task $i');
    }
    a.worker.kick();
    a.worker.kick();
    await a.worker.settled();
    expect(server.batches, [
      [for (var i = 1; i <= 32; i++) i],
      [for (var i = 33; i <= 40; i++) i],
    ]);
    expect((await a.states()).toSet(), {'acknowledged'});
    expect(await a.title(139), 'Task 39');
  });

  test('a batch stays under the request size bound', () async {
    final a = await client('a');
    await a.sync();
    // Descriptions are capped at 8,000 units, so only edits, which carry
    // their base value as well, are large enough to reach the 1 MiB bound
    // within 32 operations.
    await a.create(100, 'Long', description: '€' * 8000);
    final entity = SyncEntity(SyncEntityKind.task, [id(100)]);
    for (var i = 0; i < 30; i++) {
      final seen = await a.store.projection(entity);
      await a.store.commitCommand(
        operationId: id(5000 + i),
        entity: entity,
        command: 'task.edit',
        patches: {
          'description': FieldPatch(
            seen.baseOf('description'),
            (i.isEven ? '₹' : '€') * 8000,
          ),
        },
        occurredAtUtc: start,
      );
    }
    final batch = await a.store.pendingBatch();
    expect(batch.length, inInclusiveRange(2, 30));
    // The codec enforces the 1 MiB bound when it encodes.
    applyCodec.encodeRequest(
      ApplyRequest(cursor: (await a.store.checkpoint())!, operations: batch),
    );
    a.worker.kick();
    await a.worker.settled();
    expect(a.worker.status.phase, SyncPhase.idle);
    expect(server.batches.expand((b) => b), [for (var i = 1; i <= 31; i++) i]);
  });

  test('work committed during a pass is picked up by the next', () async {
    final a = await client('a');
    await a.sync();
    await a.create(7, 'First');
    var once = true;
    server.during = (call) async {
      if (call == 'pull' && once) {
        once = false;
        await a.create(8, 'Second');
        a.worker.kick();
      }
    };
    a.worker.kick();
    await a.worker.settled();
    expect(await a.states(), ['acknowledged', 'acknowledged']);
    expect(server.batches, [
      [1],
      [2],
    ]);
  });

  test('downloads continue across pages', () async {
    final a = await client('a'), b = await client('b');
    await a.sync();
    await b.sync();
    for (var i = 0; i < 5; i++) {
      await a.create(100 + i, 'Task $i');
    }
    await a.sync();
    server
      ..pullLimit = 2
      ..calls.clear();
    expect(await b.sync(), SyncPhase.idle);
    expect(server.calls, ['pull', 'pull', 'pull']);
    expect(await b.title(104), 'Task 4');
    expect((await b.store.checkpoint())!.revision, 5);
  });

  test('a first snapshot cut short continues from the staged pages', () async {
    final a = await client('a'), b = await client('b');
    await a.sync();
    for (var i = 0; i < 3; i++) {
      await a.create(100 + i, 'Task $i');
    }
    await a.sync();
    server
      ..snapshotPageSize = 1
      ..pagesRead.clear();
    var reads = 0;
    server.refuse = (call) => call == 'snapshot_page' && ++reads == 3
        ? SyncFailureCode.unavailable
        : null;
    expect(await b.sync(), SyncPhase.retrying);
    expect(await b.store.checkpoint(), isNull);
    expect(server.pagesRead, [0, 1]);

    await restart(b);
    server.calls.clear();
    expect(await b.sync(), SyncPhase.idle);
    expect(server.calls, ['register', 'snapshot_page', 'pull']);
    expect(server.pagesRead, [0, 1, 2]);
    expect(await b.title(102), 'Task 2');
  });

  test('a snapshot that expires while paging is begun again once', () async {
    final a = await client('a'), b = await client('b');
    await a.sync();
    for (var i = 0; i < 2; i++) {
      await a.create(100 + i, 'Task $i');
    }
    await a.sync();
    server
      ..snapshotPageSize = 1
      ..tokens = 0;
    var reads = 0;
    server.during = (call) async {
      if (call == 'snapshot_page' && ++reads == 2) server.captures.clear();
    };
    expect(await b.sync(), SyncPhase.idle);
    expect(server.tokens, 2);
    expect(await b.title(101), 'Task 1');

    // A staged manifest past its time is not used at all.
    final c = await client('c');
    server.refuse = (call) =>
        call == 'snapshot_page' ? SyncFailureCode.unavailable : null;
    expect(await c.sync(), SyncPhase.retrying);
    server
      ..refuse = null
      ..now = start.add(const Duration(hours: 25))
      ..calls.clear();
    c.schedule.fire();
    await c.worker.settled();
    expect(c.worker.status.phase, SyncPhase.idle);
    expect(server.calls.take(2), ['snapshot_begin', 'snapshot_page']);
  });

  test('an idle worker polls, and suspend stops it', () async {
    final a = await client('a', pollInterval: const Duration(seconds: 60));
    final b = await client('b');
    await a.sync();
    await b.sync();
    expect(a.schedule.delay, const Duration(seconds: 60));
    await b.create(7, 'First');
    b.worker.kick();
    await b.worker.settled();
    a.schedule.fire();
    await a.worker.settled();
    expect(await a.title(7), 'First');

    a.worker.suspend();
    expect(a.schedule.pending, isEmpty);
    server.calls.clear();
    await a.create(8, 'Second');
    a.worker.kick();
    await a.worker.settled();
    expect(server.calls, isEmpty);
    expect(await a.sync(), SyncPhase.idle);
    expect(await a.states(), ['acknowledged']);
  });

  test('a reply the store refuses blocks and leaves the data alone', () async {
    final a = await client('a');
    await a.sync();
    await a.create(7, 'First');
    a.worker.kick();
    await a.worker.settled();
    // The log jumps from revision 1 to 3: the store refuses the gap.
    server.log.add(
      RevisionGroup(
        revision: 3,
        records: [
          ShadowRecord(
            entity: SyncEntity(SyncEntityKind.task, [id(7)]),
            fields: {'title': AcceptedField(3, 'Skipped a revision')},
          ),
        ],
        recovery: [],
      ),
    );
    server.revision = 3;
    await a.sync();
    expect(a.worker.status.phase, SyncPhase.blocked);
    expect(a.worker.status.failure, isNull);
    expect(a.worker.status.fault, 'StateError');
    expect(a.schedule.delay, AccountSyncWorker.blockedRetry);
    expect(await a.title(7), 'First');
    expect((await a.store.checkpoint())!.revision, 1);

    // Once the server is right again the slow retry recovers.
    server
      ..log.removeLast()
      ..revision = 1;
    a.schedule.fire();
    await a.worker.settled();
    expect(a.worker.status.phase, SyncPhase.idle);
    expect(a.worker.status.fault, isNull);
  });

  test('a worker whose profile was opened again stops for good', () async {
    final a = await client('a');
    await a.sync();
    await a.create(7, 'First');
    final newer = await AccountStore.open(a.db, owner);
    server.calls.clear();
    expect(await a.sync(), SyncPhase.closed);
    expect(server.calls, isEmpty);
    expect(a.schedule.pending, isEmpty);
    expect((await newer.pendingBatch()).single.sequence, 1);
  });

  test('close during a call writes nothing afterwards', () async {
    final a = await client('a');
    await a.sync();
    await a.create(7, 'First');
    final (reached, release) = holdApply();
    final phases = <SyncPhase>[];
    a.worker.statuses.listen((s) => phases.add(s.phase));
    a.worker.kick();
    await reached;
    final closing = a.worker.close();
    release();
    await closing;
    expect(phases, [SyncPhase.syncing, SyncPhase.closed]);
    expect(await a.states(), ['pending']);
    expect(jsonEncode(server.batches), '[[1]]');
    a.worker.resume();
    a.worker.kick();
    expect(a.worker.status.phase, SyncPhase.closed);
  });

  test('resume during a pass that then halts runs another pass', () async {
    final a = await client('a');
    await a.sync();
    await a.create(7, 'First');
    final (reached, release) = holdApply();
    // The call in flight carries the old session and is refused.
    var refusals = 1;
    server.refuse = (call) => call == 'apply' && refusals-- > 0
        ? SyncFailureCode.authenticationRequired
        : null;
    a.worker.kick();
    await reached;
    a.worker.resume();
    release();
    await a.worker.settled();
    expect(a.worker.status.phase, SyncPhase.idle);
    expect(await a.states(), ['acknowledged']);
    expect(server.calls.where((c) => c == 'apply'), hasLength(2));
  });

  test('a status listener may call the worker', () async {
    final a = await client('a', pollInterval: const Duration(seconds: 60));
    await a.sync();
    await a.create(7, 'First');
    final seen = <SyncPhase>[];
    var resumed = false;
    a.worker.statuses.listen((status) {
      seen.add(status.phase);
      switch (status.phase) {
        case SyncPhase.syncing when seen.length == 1:
          // Once: a kick on every pass would rightly never end.
          a.worker.kick();
        case SyncPhase.retrying:
          a.worker.suspend();
        case SyncPhase.idle when !resumed && seen.contains(SyncPhase.retrying):
          resumed = true;
          server.refuse = null;
          a.worker.resume();
        default:
      }
    });
    server.refuse = (_) => SyncFailureCode.unavailable;
    a.worker.kick();
    for (var i = 0; i < 5; i++) {
      await pumpEventQueue();
      await a.worker.settled();
    }
    expect(resumed, isTrue);
    expect(a.worker.status.phase, SyncPhase.idle);
    expect(await a.states(), ['acknowledged']);
    expect(
      seen,
      containsAllInOrder([
        SyncPhase.syncing,
        SyncPhase.retrying,
        SyncPhase.idle,
        SyncPhase.syncing,
        SyncPhase.idle,
      ]),
    );
    // Exactly the poll timer is waiting; the retry timer was cancelled.
    expect(a.schedule.pending.single.$1, const Duration(seconds: 60));
  });

  test('suspend during a pass stops it after the reply in hand', () async {
    final a = await client('a', pollInterval: const Duration(seconds: 60));
    await a.sync();
    for (var i = 0; i < 40; i++) {
      await a.create(100 + i, 'Task $i');
    }
    final (reached, release) = holdApply();
    a.worker.kick();
    await reached;
    a.worker.suspend();
    release();
    await a.worker.settled();
    server.during = null;
    expect(server.batches, hasLength(1));
    final states = await a.states();
    expect(states.where((s) => s == 'acknowledged'), hasLength(32));
    expect(states.where((s) => s == 'pending'), hasLength(8));
    expect(a.worker.status.phase, SyncPhase.idle);
    expect(a.worker.status.retryIn, isNull);
    expect(a.schedule.pending, isEmpty);
    expect(await a.sync(), SyncPhase.idle);
    expect((await a.states()).toSet(), {'acknowledged'});
  });

  test('work the server consumed without a receipt is reported', () async {
    final a = await client('a');
    await a.sync();
    expect(a.worker.status.unreconciled, isFalse);
    await a.create(7, 'First');
    var drops = 1;
    server.dropAnswer = (call) => call == 'apply' && drops-- > 0;
    a.worker.kick();
    await a.worker.settled();
    server.forgetReceipts = true;
    expect(await a.sync(), SyncPhase.idle);
    expect(await a.states(), ['reconcile']);
    expect(a.worker.status.unreconciled, isTrue);
    expect(server.revision, 1);
    // It is not sent a third time.
    server.batches.clear();
    expect(await a.sync(), SyncPhase.idle);
    expect(server.batches, isEmpty);
    expect(a.worker.status.unreconciled, isTrue);
  });

  test('a long download continues in further passes', () async {
    final a = await client('a'), b = await client('b');
    await a.sync();
    await b.sync();
    const count = AccountSyncWorker.maxPullPages + 5;
    for (var i = 0; i < count; i++) {
      await a.create(1000 + i, 'Task $i');
    }
    await a.sync();
    server
      ..pullLimit = 1
      ..calls.clear();
    final passes = <SyncPhase>[];
    b.worker.statuses.listen((s) => passes.add(s.phase));
    expect(await b.sync(), SyncPhase.idle);
    await pumpEventQueue();
    expect(server.calls, hasLength(count));
    expect((await b.store.checkpoint())!.revision, count);
    expect(passes, [SyncPhase.syncing, SyncPhase.syncing, SyncPhase.idle]);
  });

  test('a server that promises more and sends nothing blocks', () async {
    final a = await client('a'), b = await client('b');
    await a.sync();
    await b.sync();
    await a.create(7, 'First');
    await a.sync();
    server
      ..stallPull = true
      ..calls.clear();
    expect(await b.sync(), SyncPhase.blocked);
    expect(server.calls, ['pull']);
    expect(b.schedule.delay, AccountSyncWorker.blockedRetry);
  });

  test('a capture that keeps expiring is retried later', () async {
    final a = await client('a');
    server.during = (call) async {
      if (call == 'snapshot_page') server.captures.clear();
    };
    expect(await a.sync(), SyncPhase.retrying);
    expect(a.worker.status.failure, SyncFailureCode.snapshotExpired);
    expect(server.tokens, 2);
    expect(await a.store.checkpoint(), isNull);
    server.during = null;
    a.schedule.fire();
    await a.worker.settled();
    expect(a.worker.status.phase, SyncPhase.idle);
  });

  test('expiry by this device\'s clock is handled, not a fault', () async {
    final seed = await client('seed');
    await seed.sync();
    for (var i = 0; i < 2; i++) {
      await seed.create(100 + i, 'Task $i');
    }
    await seed.sync();
    server
      ..snapshotPageSize = 1
      ..tokens = 0;

    // The capture passes its time between two pages: begun again once.
    final a = await client('a');
    var reads = 0;
    server.during = (call) async {
      if (call == 'snapshot_page' && ++reads == 2) {
        server.now = server.now.add(const Duration(hours: 25));
      }
    };
    expect(await a.sync(), SyncPhase.idle);
    expect(server.tokens, 2);
    expect(await a.title(101), 'Task 1');
    server.during = null;

    // A clock a day ahead refuses every capture: retried, nothing staged.
    final b = await client('b')
      ..skew = const Duration(hours: 25);
    expect(await b.sync(), SyncPhase.retrying);
    expect(b.worker.status.failure, SyncFailureCode.snapshotExpired);
    expect(b.worker.status.fault, isNull);
    expect(await b.store.checkpoint(), isNull);
    b.skew = Duration.zero;
    b.schedule.fire();
    await b.worker.settled();
    expect(b.worker.status.phase, SyncPhase.idle);
  });

  test('the default scheduler polls on a real timer', () async {
    final a = await client('a');
    await a.sync();
    final worker = AccountSyncWorker(
      store: await AccountStore.open(a.db, owner),
      transport: server,
      serverEpoch: epoch,
      pollInterval: const Duration(milliseconds: 40),
    );
    addTearDown(worker.close);
    server.calls.clear();
    worker.resume();
    final until = DateTime.now().add(const Duration(seconds: 10));
    while (server.calls.where((c) => c == 'pull').length < 3) {
      expect(DateTime.now().isBefore(until), isTrue, reason: 'never polled');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    worker.suspend();
    await worker.settled();
    final pulls = server.calls.length;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(server.calls, hasLength(pulls), reason: 'suspend stops the timer');
  });
}
