import 'dart:convert';
import 'dart:math' show min;

import 'package:crypto/crypto.dart' show sha256;
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../domain/account_sync.dart';
import '../../domain/account_sync_codec.dart';
import '../../domain/account_sync_policy.dart';
import '../../domain/account_sync_rpc.dart';
import '../../domain/account_task_validation.dart';
import '../../domain/task.dart' show FirstSyncPending;
import 'account_bulk.dart';
import 'account_command_validation.dart';
import 'database.dart' hide AccountOperation;

/// A read model for recovery/projection work, not a native task or an upload.
/// Original operations remain separate from accepted state; no implicit rebase.
final class AccountProjection {
  AccountProjection(
    this.accepted,
    this.proposals,
    this.unresolvedRecovery,
    this.values,
    this.pendingSources,
    this.visible,
  );
  final ShadowRecord? accepted;
  final List<AccountProposal> proposals;
  final List<RecoveryRecord> unresolvedRecovery;

  /// Effective values have no fabricated server revision. A pending source is
  /// explicit; accepted revisions remain available only through [accepted].
  final Map<String, Object?> values;
  final Map<String, String> pendingSources;
  final bool visible;

  /// The base for a new local edit of [group]: exactly what this projection
  /// shows. A value that an operation of this device supplied names that
  /// operation, or its receipt once the server accepted it; otherwise the
  /// downloaded revision; otherwise the field is absent. Nothing is inferred.
  FieldBase baseOf(String group) {
    final source = pendingSources[group];
    if (source != null) {
      // A default-view preference can take its value from the deletion of
      // the view, an operation on another entity. That has no base here.
      final proposal = proposals
          .where((p) => p.operation.operationId == source)
          .firstOrNull;
      if (proposal == null) {
        throw StateError('No base: the value comes from another entity.');
      }
      final receipt = proposal.acceptedFields[group];
      return receipt != null
          ? ObservedBase(receipt.revision, receipt.value)
          : PredecessorBase(source, proposal.operation.sequence, values[group]);
    }
    final field = accepted?.fields[group];
    return field == null
        ? const AbsentBase()
        : ObservedBase(field.revision, field.value);
  }
}

/// One task as the account read model sees it. The times are this device's
/// own command provenance: when it created the task, if it did, and when it
/// last changed it. Both are absent for a task it has only downloaded.
final class AccountTaskView {
  const AccountTaskView(
    this.id,
    this.projection,
    this.createdHere,
    this.lastLocalCommand,
  );
  final String id;
  final AccountProjection projection;
  final DateTime? createdHere, lastLocalCommand;
}

final class AccountProposal {
  AccountProposal(
    this.operation,
    this.transportState,
    this.needsReconciliation,
    this.outcomes,
    this.closedGroups,
    this.acceptedFields,
    Map<String, FieldDisposition> projectedOutcomes,
  ) : _projectedOutcomes = projectedOutcomes;
  final AccountOperation operation;
  final String transportState;
  final bool needsReconciliation;
  final Map<String, String> outcomes;
  final Set<String> closedGroups;
  final Map<String, AcceptedField> acceptedFields;

  /// Local preview decisions, never server outcomes or rewritten bases.
  final Map<String, FieldDisposition> _projectedOutcomes;
  Map<String, FieldDisposition> get projectedOutcomes =>
      Map.unmodifiable(_projectedOutcomes);
}

/// This store was superseded: the profile was opened again, or invalidated.
final class StaleAccountProfile extends StateError {
  StaleAccountProfile() : super('Stale account callback.');
}

final class AccountSyncState {
  const AccountSyncState({
    required this.cursor,
    required this.deviceEpoch,
    required this.nextSequence,
    required this.requiresRecovery,
    required this.unreconciled,
  });

  /// Null until the first snapshot is installed.
  final AccountCursor? cursor;
  final String deviceEpoch;
  final int nextSequence;

  /// Set by a snapshot or pull that proved missing local history, or by
  /// pending work that was written under another server epoch.
  final bool requiresRecovery;

  /// Local operations exist that no upload can settle: ones the server has
  /// consumed without a receipt to show for it, or ones written under an
  /// earlier device identity.
  final bool unreconciled;
}

/// How an entity identity ends: identities are canonical JSON with sorted
/// keys, `{"key":[...],"kind":"task"}`. Comparing this suffix needs no JSON
/// parse, so it cannot fail on the bare-UUID keys of other record kinds.
String _kindSuffix(String kind) => ',"kind":${jsonEncode(kind)}}';

/// SQL that is true when [column] holds an identity of [kind] (a literal
/// enum name, never user input).
String _ofKind(String column, String kind) {
  final suffix = _kindSuffix(kind);
  return "substr($column,-${suffix.length})='$suffix'";
}

/// Local-only foundation. No transport, auth or guest command path calls this.
/// Every operation checks a persisted profile generation inside its transaction.
final class AccountStore {
  AccountStore._(this.db, this.ownerId, this.generation, this._profileId);
  final AppDatabase db;
  final String ownerId;
  final int generation;
  final String _profileId;
  static const maxSnapshotBytes = 64 * 1024 * 1024;

  /// Unscoped IDs are retained only for existing storage fixtures. Never
  /// adopt their data into a backend by matching just the owner UUID.
  static String profileId(String ownerId, {Uri? backend}) {
    SyncEntity(SyncEntityKind.task, [ownerId]); // Strict UUID validation.
    if (backend == null) return 'account-$ownerId';
    final scope = sha256.convert(utf8.encode(backend.toString()));
    return 'account-$scope-$ownerId';
  }

  /// A new lease invalidates callbacks from previous instances, including after
  /// reopen. This is not account authentication or restored-backup detection.
  static Future<AccountStore> open(
    AppDatabase db,
    String ownerId, {
    Uri? backend,
  }) => db.transaction(() async {
    final expected = profileId(ownerId, backend: backend);
    final profile = await db
        .customSelect('SELECT * FROM profile_metadata')
        .getSingle();
    if (profile.read<String>('profile_id') != expected) {
      throw StateError('Account profile mismatch.');
    }
    final states = await db.customSelect('SELECT * FROM account_state').get();
    if (states.isEmpty) {
      // Reserved v1 tables have no account protocol semantics. Preserve and
      // fail closed rather than infer kind, owner, bases or adoption intent.
      for (final table in db.allTables.where(
        (t) =>
            !t.actualTableName.startsWith('account_') &&
            t.actualTableName != 'profile_metadata' &&
            t.actualTableName != 'sync_checkpoint',
      )) {
        if ((await db
                .customSelect('SELECT 1 FROM ${table.actualTableName} LIMIT 1')
                .get())
            .isNotEmpty) {
          throw StateError('Legacy profile needs explicit recovery.');
        }
      }
      final checkpoint = await db
          .customSelect('SELECT * FROM sync_checkpoint')
          .getSingle();
      if (checkpoint.read<int>('cursor') != 0 ||
          checkpoint.data.entries.any(
            (e) => e.key != 'singleton' && e.key != 'cursor' && e.value != null,
          )) {
        throw StateError('Legacy checkpoint needs explicit recovery.');
      }
      await db.customStatement(
        'INSERT INTO account_state(singleton,owner_id,generation) VALUES(1,?,1)',
        [ownerId],
      );
      return AccountStore._(db, ownerId, 1, expected);
    }
    if (states.single.read<String>('owner_id') != ownerId) {
      throw StateError('Account owner mismatch.');
    }
    final next = states.single.read<int>('generation') + 1;
    await db.customStatement(
      'UPDATE account_state SET generation=? WHERE singleton=1',
      [next],
    );
    return AccountStore._(db, ownerId, next, expected);
  });

  /// Never revoke a newer instance that opened this file during teardown.
  Future<void> invalidate() => db.customStatement(
    'UPDATE account_state SET generation=generation+1 '
    'WHERE singleton=1 AND owner_id=? AND generation=? '
    'AND EXISTS (SELECT 1 FROM profile_metadata WHERE profile_id=?)',
    [ownerId, generation, _profileId],
  );

  Future<QueryRow> _guard() async {
    final profile = await db
        .customSelect('SELECT profile_id FROM profile_metadata')
        .getSingle();
    final state = await db
        .customSelect('SELECT * FROM account_state')
        .getSingle();
    if (profile.read<String>('profile_id') != _profileId ||
        state.read<String>('owner_id') != ownerId ||
        state.read<int>('generation') != generation) {
      throw StaleAccountProfile();
    }
    return state;
  }

  /// Accepted state or local operations changed. Delivered after commit.
  void _touched() => db.markTablesUpdated({
    db.accountOperations,
    db.accountRecords,
    db.accountResolutions,
    db.accountDismissed,
  });

  /// Fires after every committed change to what [tasks] reads.
  Stream<void> watchChanges() => db
      .tableUpdates(
        TableUpdateQuery.onAllTables([
          db.accountOperations,
          db.accountRecords,
          db.accountResolutions,
          db.accountDismissed,
        ]),
      )
      .map((_) {});

  /// Every task this profile knows, downloaded or created here, including
  /// ones that are deleted or not yet visible; or just the task [only].
  /// One read transaction.
  Future<List<AccountTaskView>> tasks({String? only}) =>
      db.transaction(() async {
        await _guard();
        final wanted = only == null
            ? null
            : SyncEntity(SyncEntityKind.task, [only]).identity;
        // One task reads only its own rows: a save must not scan the
        // workspace.
        final rows = await db
            .customSelect(
              wanted == null
                  ? "SELECT record_key AS entity_key FROM account_records WHERE record_kind='records' "
                        "AND ${_ofKind('record_key', 'task')} "
                        'UNION SELECT entity_key FROM account_operations '
                        "WHERE ${_ofKind('entity_key', 'task')}"
                  : "SELECT record_key AS entity_key FROM account_records WHERE record_kind='records' AND record_key=?1 "
                        'UNION SELECT entity_key FROM account_operations WHERE entity_key=?1',
              variables: [if (wanted != null) Variable(wanted)],
            )
            .get();
        final times = {
          for (final row
              in await db
                  .customSelect(
                    'SELECT h.entity_key, MAX(h.occurred_at) AS last, '
                    "MIN(CASE WHEN json_extract(o.envelope_json,'\$.command') IN ('task.create','task.generate') "
                    'THEN h.occurred_at END) AS created '
                    'FROM account_command_history h JOIN account_operations o '
                    'ON o.operation_id=h.operation_id '
                    '${wanted == null ? '' : 'WHERE h.entity_key=?1 '}'
                    'GROUP BY h.entity_key',
                    variables: [if (wanted != null) Variable(wanted)],
                  )
                  .get())
            row.read<String>('entity_key'): (
              row.readNullable<int>('created'),
              row.read<int>('last'),
            ),
        };
        final cache = <(String, int?, bool), AccountProjection>{};
        final result = <AccountTaskView>[];
        for (final row in rows) {
          if (wanted != null && row.read<String>('entity_key') != wanted) {
            continue;
          }
          final key = jsonDecode(row.read<String>('entity_key')) as Map;
          final entity = SyncEntity(
            SyncEntityKind.task,
            (key['key'] as List).cast<String>(),
          );
          final local = times[entity.identity];
          DateTime? time(int? ms) => ms == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
          result.add(
            AccountTaskView(
              entity.key.single,
              await _projection(entity, cache: cache),
              time(local?.$1),
              time(local?.$2),
            ),
          );
        }
        return List.unmodifiable(result);
      });

  /// Every entity of [kind] this profile knows, downloaded or local,
  /// including hidden ones, with its projection. One read transaction.
  /// [ofTask] reads only the memberships of that task, through the index.
  Future<List<(SyncEntity, AccountProjection)>> entities(
    SyncEntityKind kind, {
    String? ofTask,
  }) => db.transaction(() async {
    await _guard();
    if (ofTask != null && kind != SyncEntityKind.membership) {
      throw ArgumentError('Only memberships are read per task.');
    }
    // Identities are canonical JSON, {"key":[...],"kind":...}: a task's
    // memberships share the prefix up to the comma after the task id. The
    // kind is read from the short identity, never the whole envelope.
    final prefix = ofTask == null ? null : '{"key":[${jsonEncode(ofTask)},';
    final rows = await db
        .customSelect(
          prefix == null
              ? "SELECT record_key AS entity_key FROM account_records WHERE record_kind='records' "
                    "AND substr(record_key,-length(?1))=?1 "
                    'UNION SELECT entity_key FROM account_operations '
                    "WHERE substr(entity_key,-length(?1))=?1"
              : "SELECT record_key AS entity_key FROM account_records WHERE record_kind='records' "
                    "AND record_key>=?2 AND record_key<?3 AND substr(record_key,-length(?1))=?1 "
                    'UNION SELECT entity_key FROM account_operations '
                    "WHERE entity_key>=?2 AND entity_key<?3 AND substr(entity_key,-length(?1))=?1",
          variables: [
            Variable(_kindSuffix(kind.name)),
            if (prefix != null) ...[
              Variable(prefix),
              // The comma is followed in order by the hyphen.
              Variable('${prefix.substring(0, prefix.length - 1)}-'),
            ],
          ],
        )
        .get();
    final cache = <(String, int?, bool), AccountProjection>{};
    return List.unmodifiable([
      for (final row in rows)
        if (jsonDecode(row.read<String>('entity_key')) case final Map key)
          if (SyncEntity(kind, (key['key'] as List).cast<String>())
              case final entity)
            (entity, await _projection(entity, cache: cache)),
    ]);
  });

  Future<AccountCursor?> checkpoint() => db.transaction(() async {
    final state = await _guard();
    final epoch = state.readNullable<String>('server_epoch');
    return epoch == null
        ? null
        : (serverEpoch: epoch, revision: state.read<int>('cursor'));
  });

  /// What a sync worker reads to choose its next step.
  Future<AccountSyncState> syncState() => db.transaction(() async {
    final state = await _guard();
    final profile = await db
        .customSelect('SELECT device_epoch,next_sequence FROM profile_metadata')
        .getSingle();
    final epoch = state.readNullable<String>('server_epoch');
    // Work set aside under an earlier device identity never blocks: it is
    // reported as unreconciled below and waits for review.
    final foreign = epoch == null
        ? const <QueryRow>[]
        : await db
              .customSelect(
                "SELECT 1 FROM account_operations WHERE transport_state='pending' AND origin_server_epoch<>? AND device_epoch=? LIMIT 1",
                variables: [
                  Variable(epoch),
                  Variable(profile.read<String>('device_epoch')),
                ],
              )
              .get();
    return AccountSyncState(
      cursor: epoch == null
          ? null
          : (serverEpoch: epoch, revision: state.read<int>('cursor')),
      deviceEpoch: profile.read<String>('device_epoch'),
      nextSequence: profile.read<int>('next_sequence'),
      requiresRecovery:
          state.read<int>('requires_recovery') != 0 || foreign.isNotEmpty,
      unreconciled:
          (await db
                  .customSelect(
                    'SELECT 1 FROM ($_setAsideSql) UNION ALL SELECT 1 FROM ($_candidatesSql) LIMIT 1',
                    variables: [
                      Variable(profile.read<String>('device_epoch')),
                      Variable(profile.read<String>('device_epoch')),
                    ],
                  )
                  .get())
              .isNotEmpty,
    );
  });

  /// How many changes of this device the server has not confirmed or still
  /// wait for a choice: what is lost if this file is removed.
  Future<int> undelivered() => db.transaction(() async {
    await _guard();
    final device =
        (await db
                .customSelect('SELECT device_epoch FROM profile_metadata')
                .getSingle())
            .read<String>('device_epoch');
    return (await db
            .customSelect(
              'SELECT (SELECT COUNT(*) FROM account_operations o '
              "WHERE o.transport_state IN ('pending','reconcile') "
              'AND NOT EXISTS (SELECT 1 FROM account_dismissed d '
              'WHERE d.operation_id=o.operation_id)) + '
              '(SELECT COUNT(*) FROM account_resolutions '
              "WHERE state IN ('queued','sending')) + "
              '(SELECT COUNT(*) FROM ($_candidatesSql)) AS n',
              variables: [Variable(device)],
            )
            .getSingle())
        .read<int>('n');
  });

  /// The oldest operations still waiting for a receipt, in sequence order and
  /// without a gap, sized to fit one apply request. Empty while the profile
  /// has no snapshot or needs recovery: such work is never sent on a guess.
  /// The same rows are returned until a result is retained for them.
  Future<List<AccountOperation>> pendingBatch() => db.transaction(() async {
    final state = await _guard();
    final epoch = state.readNullable<String>('server_epoch');
    if (epoch == null || state.read<int>('requires_recovery') != 0) {
      return const [];
    }
    final device =
        (await db
                .customSelect('SELECT device_epoch FROM profile_metadata')
                .getSingle())
            .read<String>('device_epoch');
    final rows = await db
        .customSelect(
          "SELECT envelope_json,origin_server_epoch FROM account_operations WHERE transport_state='pending' AND device_epoch=? ORDER BY sequence LIMIT ?",
          variables: [Variable(device), Variable(maxApplyOperations)],
        )
        .get();
    final batch = <AccountOperation>[];
    var bytes = 0;
    for (final row in rows) {
      if (row.read<String>('origin_server_epoch') != epoch) break;
      final operation = decodeAccountOperation(
        jsonDecode(row.read<String>('envelope_json')),
      );
      if (batch.isNotEmpty && operation.sequence != batch.last.sequence + 1) {
        break;
      }
      bytes += utf8.encode(jsonEncode(operation.toJson())).length + 1;
      if (batch.isNotEmpty && bytes > maxApplyBatchBytes) break;
      batch.add(operation);
    }
    return List.unmodifiable(batch);
  });

  /// Room left under the 1 MiB request bound for the cursor and framing.
  static const maxApplyBatchBytes = 1048576 - 4096;

  /// Commits explicit original bases, identity, local intent history and reminder
  /// invalidation together. No network/OS action or guest translation occurs.
  /// Retry with the same caller-allocated UUID and arguments after uncertainty.
  Future<AccountOperation> commitCommand({
    required String operationId,
    required SyncEntity entity,
    required String command,
    required Map<String, FieldPatch> patches,
    List<OperationDependency> dependencies = const [],
    RestorePrecondition? restore,
    required DateTime occurredAtUtc,
  }) => _commitCommand(
    operationId: operationId,
    entity: entity,
    command: command,
    patches: patches,
    dependencies: dependencies,
    restore: restore,
    occurredAtUtc: occurredAtUtc,
  );

  /// Captures selection order before the first await. Repeated appearances of
  /// the same task in grouped views must agree on the entire original intent.
  Future<List<AccountOperation>> commitBulk({
    required String batchId,
    required Iterable<BulkTaskTarget> targets,
    required DateTime occurredAtUtc,
  }) async {
    final selection = <String, BulkTaskTarget>{};
    for (final target in targets) {
      final previous = selection[target.taskId];
      if (previous != null &&
          (previous.command != target.command ||
              canonicalSyncJson(previous.patch.toJson()) !=
                  canonicalSyncJson(target.patch.toJson()) ||
              previous.restore?.deleteOperationId !=
                  target.restore?.deleteOperationId)) {
        throw const FormatException('Conflicting bulk targets for one task.');
      }
      selection[target.taskId] = target;
    }
    if (selection.isEmpty || !isAccountUuid(batchId)) {
      throw const FormatException(
        'Bulk intent needs a UUID and selected tasks.',
      );
    }
    return db.transaction(() async {
      final operations = <AccountOperation>[];
      for (final target in selection.values) {
        final index = operations.length;
        // The first UUID anchors the retry even if the caller changes the
        // selection. Count and index distinguish shorter or reordered retries.
        operations.add(
          await _commitCommand(
            operationId: index == 0
                ? batchId
                : const Uuid().v5(
                    'e9a7c397-7078-45cd-9c44-720e749ce110',
                    '$batchId/$index',
                  ),
            entity: SyncEntity(SyncEntityKind.task, [target.taskId]),
            command: target.command,
            patches: {target.group: target.patch},
            restore: target.restore,
            occurredAtUtc: occurredAtUtc,
            bulkProvenance: {
              'bulk_id': batchId,
              'bulk_index': index,
              'bulk_count': selection.length,
            },
          ),
        );
      }
      return List.unmodifiable(operations);
    });
  }

  /// Answers that end a decision: it no longer fits the server's state, or
  /// the server cannot take it at all. Repeating it cannot help.
  static const resolutionEnded = {
    SyncFailureCode.recoveryChanged,
    SyncFailureCode.replacementRejected,
    SyncFailureCode.unsupportedProtocol,
  };

  /// Refusal while a keep mine / keep theirs decision is being sent.
  static const choiceInFlight =
      'A conflict choice is being sent. Try again once it has synced.';

  /// Work of this file that waits for review: operations set aside under an
  /// earlier identity, or sent but unconfirmed after the server changed,
  /// and not dismissed. Takes the current device epoch.
  static const _setAsideSql =
      "SELECT o.operation_id,o.envelope_json FROM account_operations o WHERE "
      "(o.transport_state='reconcile' OR (o.transport_state='pending' AND o.device_epoch<>?)) "
      'AND NOT EXISTS (SELECT 1 FROM account_dismissed d WHERE d.operation_id=o.operation_id)';

  /// Unresolved server recovery candidates of this file's own operations
  /// with no decision waiting. Takes the current device epoch.
  static const _candidatesSql =
      "SELECT r.record_key,r.record_json FROM account_records r WHERE r.record_kind='recovery' "
      "AND NOT EXISTS (SELECT 1 FROM account_records c WHERE c.record_kind='resolutions' AND c.record_key=r.record_key) "
      "AND NOT EXISTS (SELECT 1 FROM account_resolutions q WHERE q.conflict_id=r.record_key AND q.state IN ('queued','sending','accepted')) "
      "AND (json_extract(r.record_json,'\$.operation.device_epoch')=? "
      "OR json_extract(r.record_json,'\$.operation.device_epoch') IN (SELECT device_epoch FROM account_operations))";

  /// What waits for a keep mine / keep theirs choice: server recovery
  /// candidates of this file's operations, then set-aside local work.
  Future<({List<RecoveryRecord> candidates, List<AccountOperation> setAside})>
  review() => db.transaction(() async {
    await _guard();
    final device =
        (await db
                .customSelect('SELECT device_epoch FROM profile_metadata')
                .getSingle())
            .read<String>('device_epoch');
    final candidates = await db
        .customSelect(
          "$_candidatesSql ORDER BY json_extract(r.record_json,'\$.revision'),r.record_key",
          variables: [Variable(device)],
        )
        .get();
    final setAside = await db
        .customSelect(
          '$_setAsideSql ORDER BY o.rowid',
          variables: [Variable(device)],
        )
        .get();
    return (
      candidates: [
        for (final row in candidates)
          decodeAccountRecovery(jsonDecode(row.read<String>('record_json'))),
      ],
      setAside: [
        for (final row in setAside)
          decodeAccountOperation(jsonDecode(row.read<String>('envelope_json'))),
      ],
    );
  });

  /// Keeps set-aside work out of review and projection. Nothing is deleted.
  Future<void> dismiss(String operationId, DateTime nowUtc) =>
      db.transaction(() async {
        await _guard();
        final device =
            (await db
                    .customSelect('SELECT device_epoch FROM profile_metadata')
                    .getSingle())
                .read<String>('device_epoch');
        final rows = await db
            .customSelect(
              'SELECT 1 FROM ($_setAsideSql) WHERE operation_id=?',
              variables: [Variable(device), Variable(operationId)],
            )
            .get();
        if (rows.isEmpty) throw StateError('Nothing to review here any more.');
        _touched();
        await db.customStatement('INSERT INTO account_dismissed VALUES(?,?)', [
          operationId,
          nowUtc.millisecondsSinceEpoch,
        ]);
      });

  /// Queues keep theirs (no [command]: the server's value stays) or keep
  /// mine ([command] sends the candidate's value over the current one) for
  /// [candidateId]. The server's precondition is bound when it is sent.
  /// Nothing is sent here.
  Future<void> queueResolution(
    String candidateId, {
    String? command,
    required DateTime nowUtc,
  }) => db.transaction(() async {
    final state = await _guard();
    final device =
        (await db
                .customSelect('SELECT device_epoch FROM profile_metadata')
                .getSingle())
            .read<String>('device_epoch');
    final open = await db
        .customSelect(
          '$_candidatesSql AND r.record_key=?',
          variables: [Variable(device), Variable(candidateId)],
        )
        .get();
    if (open.isEmpty) throw StateError('Nothing to review here any more.');
    final candidate = decodeAccountRecovery(
      jsonDecode(open.single.read<String>('record_json')),
    );
    final decision = {
      ...await _binding(candidate),
      'command': command,
      // Keep mine sends the candidate's value over the current one.
      'value': candidate.operation.patches[candidate.group]!.value,
    };
    final id = const Uuid().v4();
    // Checks the decision as the request it will become.
    final preview = _resolutionRequest(
      candidate,
      decision,
      cursor: (
        serverEpoch: state.read<String>('server_epoch'),
        revision: state.read<int>('cursor'),
      ),
      operationId: id,
      deviceEpoch: device,
      sequence: 1,
      occurredAtUtc: nowUtc,
    );
    if (preview.replacement case final replacement?
        when !validLocalAccountCommand(replacement)) {
      throw ArgumentError('This change cannot be kept as it is.');
    }
    _touched();
    await db.customStatement(
      'INSERT INTO account_resolutions(id,conflict_id,decision_json,queued_at) VALUES(?,?,?,?)',
      [
        id,
        candidateId,
        _json({'command': command, 'value': decision['value']}),
        nowUtc.millisecondsSinceEpoch,
      ],
    );
  });

  /// The server's precondition for deciding [candidate] now: the current
  /// downloaded record and every unresolved held successor of the same
  /// device that names its operation, transitively, which stay held.
  Future<Map<String, Object?>> _binding(RecoveryRecord candidate) async {
    final shadow = await db
        .customSelect(
          "SELECT record_json FROM account_records WHERE record_kind='records' AND record_key=?",
          variables: [Variable(candidate.operation.entity.identity)],
        )
        .get();
    final observed = shadow.isEmpty
        ? null
        : decodeAccountShadow(
            jsonDecode(shadow.single.read<String>('record_json')),
          ).fields;
    final others = [
      for (final row
          in await db
              .customSelect(
                "SELECT record_json FROM account_records r WHERE r.record_kind='recovery' AND r.record_key<>? "
                "AND NOT EXISTS (SELECT 1 FROM account_records c WHERE c.record_kind='resolutions' AND c.record_key=r.record_key)",
                variables: [Variable(candidate.id)],
              )
              .get())
        decodeAccountRecovery(jsonDecode(row.read<String>('record_json'))),
    ];
    final reached = {candidate.operation.operationId};
    final held = <RecoveryRecord>[];
    for (var grew = true; grew;) {
      grew = false;
      for (final other in others) {
        final op = other.operation;
        if (other.disposition != FieldDisposition.held ||
            op.deviceEpoch != candidate.operation.deviceEpoch ||
            held.contains(other)) {
          continue;
        }
        final names = {
          for (final patch in op.patches.values)
            if (patch.base case PredecessorBase(:final operationId))
              operationId,
          for (final dependency in op.dependencies) dependency.operationId,
        };
        if (names.any(reached.contains)) {
          held.add(other);
          reached.add(op.operationId);
          grew = true;
        }
      }
    }
    return {
      'observed_fields': observed == null
          ? null
          : {
              for (final entry in observed.entries)
                entry.key: {
                  'revision': entry.value.revision,
                  'value': entry.value.value,
                },
            },
      'held': [
        for (final h in held) {'id': h.id, 'revision': h.revision},
      ],
    };
  }

  static ResolveRecoveryRequest _resolutionRequest(
    RecoveryRecord candidate,
    Map<String, Object?> decision, {
    required AccountCursor cursor,
    required String operationId,
    required String deviceEpoch,
    required int sequence,
    required DateTime occurredAtUtc,
  }) {
    final observed = decision['observed_fields'] as Map?;
    final command = decision['command'] as String?;
    final request = ResolveRecoveryRequest(
      cursor: cursor,
      operationId: operationId,
      deviceEpoch: deviceEpoch,
      sequence: sequence,
      conflictId: candidate.id,
      expectedConflictRevision: candidate.revision,
      observedFields: observed == null
          ? null
          : {
              for (final MapEntry(:key, :value) in observed.entries)
                key as String: AcceptedField(
                  (value as Map)['revision'] as int,
                  value['value'],
                ),
            },
      choice: command == null ? RecoveryChoice.discard : RecoveryChoice.replace,
      replacement: command == null
          ? null
          : AccountOperation(
              operationId: operationId,
              deviceEpoch: deviceEpoch,
              sequence: sequence,
              entity: candidate.operation.entity,
              command: command,
              patches: {
                candidate.group: FieldPatch(
                  switch (observed?[candidate.group]) {
                    null => const AbsentBase(),
                    final Map field => ObservedBase(
                      field['revision'] as int,
                      field['value'],
                    ),
                    _ => throw const FormatException('Invalid decision.'),
                  },
                  decision['value'],
                ),
              },
              provenance: {'occurred_at': occurredAtUtc.millisecondsSinceEpoch},
            ),
      heldChoices: [
        for (final h in decision['held'] as List)
          HeldRecoveryChoice(
            (h as Map)['id'] as String,
            h['revision'] as int,
            HeldChoice.keepHeld,
          ),
      ],
    );
    resolveRecoveryCodec.encodeRequest(request);
    return request;
  }

  /// The decision to send next, at [cursor]: the one whose outcome is not
  /// known yet, again, or the oldest queued one once every earlier command
  /// of this identity is accepted. That one takes the next sequence now.
  Future<ResolveRecoveryRequest?> nextResolution(
    AccountCursor cursor,
  ) => db.transaction(() async {
    await _guard();
    final sending = await db
        .customSelect(
          "SELECT request_json FROM account_resolutions WHERE state='sending'",
        )
        .get();
    if (sending.isNotEmpty) {
      final sent = resolveRecoveryCodec.decodeRequest(
        jsonDecode(sending.single.read<String>('request_json')),
      );
      return ResolveRecoveryRequest(
        cursor: cursor,
        operationId: sent.operationId,
        deviceEpoch: sent.deviceEpoch,
        sequence: sent.sequence,
        conflictId: sent.conflictId,
        expectedConflictRevision: sent.expectedConflictRevision,
        observedFields: sent.observedFields,
        choice: sent.choice,
        replacement: sent.replacement,
        heldChoices: sent.heldChoices,
      );
    }
    final profile = await db
        .customSelect('SELECT * FROM profile_metadata')
        .getSingle();
    final device = profile.read<String>('device_epoch');
    final waiting = await db
        .customSelect(
          "SELECT 1 FROM account_operations WHERE transport_state='pending' AND device_epoch=? LIMIT 1",
          variables: [Variable(device)],
        )
        .get();
    if (waiting.isNotEmpty) return null;
    while (true) {
      final queued = await db
          .customSelect(
            "SELECT q.*,r.record_json FROM account_resolutions q LEFT JOIN account_records r ON r.record_kind='recovery' AND r.record_key=q.conflict_id "
            "WHERE q.state='queued' ORDER BY q.rowid LIMIT 1",
          )
          .get();
      if (queued.isEmpty) return null;
      final row = queued.single;
      final recordJson = row.readNullable<String>('record_json');
      final closed = recordJson == null
          ? const <QueryRow>[]
          : await db
                .customSelect(
                  "SELECT 1 FROM account_records WHERE record_kind='resolutions' AND record_key=?",
                  variables: [Variable(row.read<String>('conflict_id'))],
                )
                .get();
      if (recordJson == null || closed.isNotEmpty) {
        // Closed meanwhile, here or on another device.
        await db.customStatement(
          "UPDATE account_resolutions SET state='refused',operation_id=?,request_json=NULL WHERE id=?",
          [row.read<String>('id'), row.read<String>('id')],
        );
        continue;
      }
      final sequence = profile.read<int>('next_sequence');
      final candidate = decodeAccountRecovery(jsonDecode(recordJson));
      // Bound to what is downloaded now, not when it was queued: an earlier
      // choice may have moved the record since.
      final request = _resolutionRequest(
        candidate,
        {
          ...(jsonDecode(row.read<String>('decision_json')) as Map)
              .cast<String, Object?>(),
          ...await _binding(candidate),
        },
        cursor: cursor,
        operationId: const Uuid().v4(),
        deviceEpoch: device,
        sequence: sequence,
        occurredAtUtc: DateTime.fromMillisecondsSinceEpoch(
          row.read<int>('queued_at'),
          isUtc: true,
        ),
      );
      _touched();
      await db.customStatement(
        "UPDATE account_resolutions SET state='sending',operation_id=?,device_epoch=?,sequence=?,request_json=? WHERE id=?",
        [
          request.operationId,
          device,
          sequence,
          jsonEncode(resolveRecoveryCodec.encodeRequest(request)),
          row.read<String>('id'),
        ],
      );
      await db.customStatement(
        'UPDATE profile_metadata SET next_sequence=? WHERE singleton=1',
        [sequence + 1],
      );
      return request;
    }
  });

  /// Whether a keep mine / keep theirs decision waits to be sent.
  Future<bool> resolutionQueued() async =>
      (await db
              .customSelect(
                "SELECT 1 FROM account_resolutions WHERE state IN ('queued','sending') LIMIT 1",
              )
              .get())
          .isNotEmpty;

  /// Records the answer to [request]. Only [SyncFailureCode.unavailable]
  /// leaves its outcome unknown: it stays in flight and is sent again
  /// exactly. Every other refusal committed nothing, so its sequence is
  /// given back; [resolutionEnded] answers end the decision, any other
  /// refusal queues it again behind the worker's own handling.
  Future<void> resolutionAnswered(
    ResolveRecoveryRequest request,
    SyncReply<ResolveRecoveryResult> reply,
  ) => db.transaction(() async {
    await _guard();
    final rows = await db
        .customSelect(
          "SELECT id,device_epoch,sequence FROM account_resolutions WHERE state='sending' AND operation_id=?",
          variables: [Variable(request.operationId)],
        )
        .get();
    if (rows.isEmpty) return;
    final row = rows.single;
    _touched();
    switch (reply) {
      case SyncSuccess(:final value):
        validateRecoveryResolutionReply(request, value);
        await db.customStatement(
          "UPDATE account_resolutions SET state='accepted' WHERE id=?",
          [row.read<String>('id')],
        );
      case SyncFailure(code: SyncFailureCode.unavailable):
        return;
      case SyncFailure(:final code):
        final profile = await db
            .customSelect(
              'SELECT device_epoch,next_sequence FROM profile_metadata',
            )
            .getSingle();
        if (profile.read<String>('device_epoch') !=
                row.read<String>('device_epoch') ||
            profile.read<int>('next_sequence') !=
                row.read<int>('sequence') + 1) {
          throw StateError('Conflict choice sequence moved while in flight.');
        }
        await db.customStatement(
          'UPDATE profile_metadata SET next_sequence=? WHERE singleton=1',
          [row.read<int>('sequence')],
        );
        final ended = resolutionEnded.contains(code);
        await db.customStatement(
          ended
              ? "UPDATE account_resolutions SET state='refused',device_epoch=NULL,sequence=NULL,request_json=NULL WHERE id=?"
              : "UPDATE account_resolutions SET state='queued',operation_id=NULL,device_epoch=NULL,sequence=NULL,request_json=NULL WHERE id=?",
          [row.read<String>('id')],
        );
    }
  });

  /// Bind undo to this exact local operation. An equivalent or unsuccessful
  /// status change cannot authorize reversal of someone else's transition.
  Future<BulkTaskTarget?> undoTarget(AccountOperation original) async {
    if (original.command != 'task.delete' &&
        original.command != 'task.status') {
      throw ArgumentError('Expected a task deletion or status change.');
    }
    final local = await projection(original.entity);
    final source = local.proposals
        .where((p) => p.operation.payloadIdentity == original.payloadIdentity)
        .firstOrNull;
    if (source == null) return null;
    final taskId = original.entity.key.single;
    final shadow = local.accepted;
    final existence = shadow?.fields['existence'];
    if (original.command == 'task.delete' &&
        existence?.value == false &&
        shadow?.deleteOperationId == original.operationId) {
      return BulkTaskTarget.restore(
        taskId,
        RestorePrecondition(original.operationId, existence!.revision),
      );
    }
    final group = original.command == 'task.delete'
        ? 'existence'
        : 'status_group';
    final accepted = source.acceptedFields[group];
    if (source.needsReconciliation ||
        source.outcomes[group] != 'applied' ||
        accepted == null) {
      return null;
    }
    if (original.command == 'task.delete') {
      return BulkTaskTarget.restore(
        taskId,
        RestorePrecondition(original.operationId, accepted.revision),
      );
    }
    final before = BulkTaskTarget.baseValue(original.patches[group]!.base);
    if (!validAccountStatusGroup(before) ||
        canonicalSyncJson(before) == canonicalSyncJson(accepted.value)) {
      return null;
    }
    return BulkTaskTarget.status(
      taskId,
      ObservedBase(accepted.revision, accepted.value),
      before,
    );
  }

  Future<AccountOperation> _commitCommand({
    required String operationId,
    required SyncEntity entity,
    required String command,
    required Map<String, FieldPatch> patches,
    List<OperationDependency> dependencies = const [],
    RestorePrecondition? restore,
    required DateTime occurredAtUtc,
    Map<String, Object?> bulkProvenance = const {},
  }) => db.transaction(() async {
    await _guard();
    if (!occurredAtUtc.isUtc) throw ArgumentError('Expected UTC provenance.');
    if ((await db
            .customSelect(
              "SELECT 1 FROM account_resolutions WHERE state='sending'",
            )
            .get())
        .isNotEmpty) {
      // Its sequence is taken and its outcome unknown: a later sequence
      // could be left behind a gap if the server refused it.
      throw StateError(choiceInFlight);
    }
    final profile = await db
        .customSelect('SELECT * FROM profile_metadata')
        .getSingle();
    final existing = await db
        .customSelect(
          'SELECT envelope_json FROM account_operations WHERE operation_id=?',
          variables: [Variable(operationId)],
        )
        .get();
    final original = existing.isEmpty
        ? null
        : decodeAccountOperation(
            jsonDecode(existing.single.read<String>('envelope_json')),
          );
    final operation = AccountOperation(
      operationId: operationId,
      deviceEpoch: profile.read<String>('device_epoch'),
      sequence: original?.sequence ?? profile.read<int>('next_sequence'),
      entity: entity,
      command: command,
      patches: patches,
      dependencies: dependencies,
      restore: restore,
      provenance: {
        'occurred_at': occurredAtUtc.millisecondsSinceEpoch,
        ...bulkProvenance,
      },
    );
    if (!validLocalAccountCommand(operation)) {
      throw const FormatException(
        'Invalid or unsupported local account command.',
      );
    }
    if (original != null) {
      final history = await db
          .customSelect(
            'SELECT 1 FROM account_command_history WHERE operation_id=?',
            variables: [Variable(operationId)],
          )
          .get();
      if (history.isEmpty ||
          original.payloadIdentity != operation.payloadIdentity) {
        throw StateError('Command retry does not match committed intent.');
      }
      return original;
    }
    final before = await _projection(entity);
    final defaultView = SyncEntity(SyncEntityKind.preference, ['default_view']);
    final deletesDefault =
        command == 'view.delete' &&
        (await _projection(defaultView)).values['value'] == entity.key.single;
    await retainOperation(jsonEncode(operation.toJson()));
    final after = await _projection(entity);
    await db.customStatement(
      'INSERT INTO account_command_history VALUES(?,?,?,?,?)',
      [
        operation.operationId,
        entity.identity,
        occurredAtUtc.millisecondsSinceEpoch,
        _json(before.values),
        _json(after.values),
      ],
    );
    final dirty = {entity.identity};
    if (deletesDefault && before.visible && !after.visible) {
      dirty.add(defaultView.identity);
    }
    if (entity.kind == SyncEntityKind.membership) {
      dirty.add(SyncEntity(SyncEntityKind.task, [entity.key[0]]).identity);
    }
    if (entity.kind == SyncEntityKind.milestone ||
        entity.kind == SyncEntityKind.reminder) {
      final parents = before.proposals
          .map((p) => p.operation.patches['parent']?.value)
          .whereType<String>();
      final parent =
          patches['parent']?.value ??
          before.values['parent'] ??
          before.accepted?.fields['parent']?.value ??
          parents.firstOrNull;
      if (parent is String) {
        dirty.add(SyncEntity(SyncEntityKind.task, [parent]).identity);
      }
    }
    for (final key in dirty) {
      await db.customStatement(
        'INSERT INTO account_notification_dirty(entity_key) VALUES(?) '
        'ON CONFLICT(entity_key) DO UPDATE SET generation=generation+1',
        [key],
      );
    }
    return operation;
  });

  /// Retains an already constructed, explicit account envelope. This is not a
  /// guest journal translator. Commands call within their local
  /// projection/history/dirty transaction; this method nests in that transaction.
  Future<void> retainOperation(String envelope) => db.transaction(() async {
    final state = await _guard();
    _touched();
    if (utf8.encode(envelope).length > maxAccountOperationBytes) {
      throw const FormatException('Operation exceeds local envelope bound.');
    }
    final operation = decodeAccountOperation(jsonDecode(envelope));
    final old = await db
        .customSelect(
          'SELECT payload_identity FROM account_operations WHERE operation_id=?',
          variables: [Variable(operation.operationId)],
        )
        .get();
    if (old.isNotEmpty) {
      if (old.single.read<String>('payload_identity') !=
          operation.payloadIdentity) {
        throw StateError('Operation identity mismatch.');
      }
      return;
    }
    final epoch = state.readNullable<String>('server_epoch');
    final waters =
        jsonDecode(state.read<String>('device_high_waters_json')) as Map;
    final profile = await db
        .customSelect('SELECT * FROM profile_metadata')
        .getSingle();
    if (epoch == null) throw const FirstSyncPending();
    if (state.read<int>('requires_recovery') != 0 ||
        operation.deviceEpoch != profile.read<String>('device_epoch') ||
        operation.sequence != profile.read<int>('next_sequence') ||
        operation.sequence <= (waters[operation.deviceEpoch] as int? ?? 0)) {
      throw StateError(
        'Account operation requires a snapshot and contiguous local identity.',
      );
    }
    await _retainOriginal(operation);
    await db.customStatement(
      'INSERT INTO account_operations(operation_id,device_epoch,sequence,entity_key,envelope_json,payload_identity,origin_server_epoch) VALUES(?,?,?,?,?,?,?)',
      [
        operation.operationId,
        operation.deviceEpoch,
        operation.sequence,
        operation.entity.identity,
        envelope,
        operation.payloadIdentity,
        epoch,
      ],
    );
    await db.customStatement(
      'UPDATE profile_metadata SET next_sequence=next_sequence+1 WHERE singleton=1',
    );
  });

  /// Upload acknowledgement never advances the download cursor. Accepted
  /// predecessor results are retained separately from original envelopes.
  Future<void> retainApplyResult(ApplyRequest request, ApplyResult result) =>
      db.transaction(() async {
        final state = await _guard();
        _touched();
        validateApplyReply(request, result);
        if (state.readNullable<String>('server_epoch') !=
            request.cursor.serverEpoch) {
          throw StateError('Reply belongs to another server epoch.');
        }
        final encoded = applyCodec.encodeReply(SyncSuccess(result));
        final results = (encoded['result'] as Map)['results'] as List;
        for (var i = 0; i < request.operations.length; i++) {
          final operation = request.operations[i];
          final row = await db
              .customSelect(
                'SELECT * FROM account_operations WHERE operation_id=?',
                variables: [Variable(operation.operationId)],
              )
              .getSingle();
          if (row.read<String>('payload_identity') !=
                  operation.payloadIdentity ||
              row.read<String>('origin_server_epoch') !=
                  request.cursor.serverEpoch) {
            throw StateError('Reply does not match retained original.');
          }
          final receipt = result.results[i];
          if (receipt is AlreadyProcessed) {
            if (row.readNullable<String>('receipt_json') == null) {
              await db.customStatement(
                "UPDATE account_operations SET transport_state='reconcile' WHERE operation_id=?",
                [operation.operationId],
              );
            }
            continue;
          }
          final receiptJson = _json(results[i]);
          final previous = row.readNullable<String>('receipt_json');
          if (previous != null && previous != receiptJson) {
            throw StateError('Immutable receipt mismatch.');
          }
          await db.customStatement(
            "UPDATE account_operations SET transport_state='acknowledged',receipt_json=?,receipt_epoch=? WHERE operation_id=?",
            [receiptJson, request.cursor.serverEpoch, operation.operationId],
          );
          for (final field in (receipt as OperationReceipt).fields) {
            await db.customStatement(
              'INSERT OR REPLACE INTO account_field_outcomes VALUES(?,?,?,?,?)',
              [
                operation.operationId,
                field.group,
                field.disposition.name,
                field.accepted == null
                    ? null
                    : _json({
                        'revision': field.accepted!.revision,
                        'value': field.accepted!.value,
                      }),
                field.recoveryId,
              ],
            );
          }
          if (receipt.disposition == ReceiptDisposition.rejected) {
            for (final group in operation.patches.keys) {
              await db.customStatement(
                "INSERT OR REPLACE INTO account_field_outcomes VALUES(?,?,'recovery',NULL,NULL)",
                [operation.operationId, group],
              );
            }
          }
        }
      });

  Future<void> beginSnapshot(
    SnapshotManifest manifest,
    DateTime nowUtc,
  ) => db.transaction(() async {
    final state = await _guard();
    validateBeginSnapshotReply(
      BeginSnapshotRequest(manifest.at.serverEpoch),
      manifest,
      nowUtc,
    );
    if (manifest.pageCount > 10000 ||
        manifest.recordCount > 1000000 ||
        (state.readNullable<String>('server_epoch') ==
                manifest.at.serverEpoch &&
            manifest.at.revision < state.read<int>('cursor'))) {
      throw StateError(
        'Snapshot outside local bounds or older than accepted state.',
      );
    }
    final encoded = _json(
      recoveryBeginSnapshotCodec.encodeReply(SyncSuccess(manifest)),
    );
    if (state.readNullable<String>('server_epoch') == manifest.at.serverEpoch) {
      final waters =
          jsonDecode(state.read<String>('device_high_waters_json')) as Map;
      if (waters.entries.any(
        (e) => (manifest.deviceHighWaters[e.key] ?? -1) < (e.value as int),
      )) {
        throw StateError('Snapshot device watermark moved backwards.');
      }
    }
    final previous = await db
        .customSelect('SELECT manifest_json FROM account_snapshot')
        .get();
    if (previous.isNotEmpty) {
      final old = _manifest(previous.single.read<String>('manifest_json'));
      if (old.token == manifest.token) {
        // Compared by content: a manifest stored before protocol version 3
        // states version 2 around the same capture.
        if (_json(recoveryBeginSnapshotCodec.encodeReply(SyncSuccess(old))) !=
            encoded) {
          throw StateError('Snapshot manifest identity mismatch.');
        }
        return;
      }
    }
    await _clearStaging();
    await db.customStatement(
      'INSERT INTO account_snapshot(singleton,manifest_json) VALUES(1,?)',
      [encoded],
    );
  });

  /// Applies one bounded, negotiated history/resolution page atomically. The
  /// caller fetches outside SQLite and must refetch from checkpoint after a
  /// stale response (including a retry whose first commit already succeeded).
  /// No upload acknowledgement or device watermark is inferred from a pull.
  Future<void> applyPull(
    PullRequest request,
    RecoveryPullResult result,
  ) => db.transaction(() async {
    final state = await _guard();
    _touched();
    validateRecoveryPullReply(request, result);
    if (state.readNullable<String>('server_epoch') !=
            request.after.serverEpoch ||
        state.read<int>('cursor') != request.after.revision) {
      throw StateError('Pull does not start at the installed checkpoint.');
    }
    // Encoding also validates directly constructed values and the 4 MiB
    // wire bound. Work only from this detached representation after awaits.
    final reply = recoveryPullCodec.encodeReply(SyncSuccess(result));
    final groups = (reply['result'] as Map)['groups'] as List;
    final profile = await db
        .customSelect('SELECT device_epoch,next_sequence FROM profile_metadata')
        .getSingle();
    var needsRecovery = state.read<int>('requires_recovery') != 0;
    _forked = false;
    var revision = request.after.revision;
    var count = 0;
    for (final raw in groups) {
      final group = (raw as Map).cast<String, Object?>();
      if (group['revision'] != ++revision) {
        throw StateError('Pull revision gap.');
      }
      final records = _records(group);
      final shadows = <String, Map>{
        for (final record in records)
          if (record[0] == 'records')
            record[1] as String: jsonDecode(record[2] as String) as Map,
      };
      count += records.length;
      if (count > 10000) throw StateError('Pull record bound exceeded.');
      for (final record in records) {
        await _applyRecord(record, shadows);
        final value = jsonDecode(record[2] as String) as Map;
        final identity = record[0] == 'resolutions'
            ? value
            : value['operation'] as Map?;
        if (identity != null &&
            identity['device_epoch'] == profile.read<String>('device_epoch') &&
            (identity['sequence'] as int) >=
                profile.read<int>('next_sequence')) {
          // A consumed identity ahead of this installation proves missing
          // local history, not accepted fields or a safe sequence to reuse.
          needsRecovery = true;
        }
      }
    }
    await db.customStatement(
      'UPDATE account_state SET cursor=?,requires_recovery=? WHERE singleton=1',
      [revision, needsRecovery || _forked ? 1 : 0],
    );
  });

  Future<void> _applyRecord(
    List<Object?> record,
    Map<String, Map> shadows,
  ) async {
    final kind = record[0] as String;
    final key = record[1] as String;
    final encoded = record[2] as String;
    final value = jsonDecode(encoded) as Map;
    if (kind == 'resolutions') {
      await _checkDecisionIdentity(
        value['operation_id'] as String,
        value['device_epoch'] as String,
        value['sequence'] as int,
      );
    }
    final old = await db
        .customSelect(
          'SELECT record_json FROM account_records WHERE record_kind=? AND record_key=?',
          variables: [Variable(kind), Variable(key)],
        )
        .get();
    if (old.isNotEmpty) {
      final previousJson = old.single.read<String>('record_json');
      final previous = jsonDecode(previousJson) as Map;
      if (kind == 'history' || kind == 'resolutions') {
        if (previousJson != encoded) {
          throw StateError('Immutable downloaded record mismatch.');
        }
      } else if (kind == 'recovery') {
        if ((value['revision'] as int) < (previous['revision'] as int) ||
            (value['revision'] == previous['revision'] &&
                encoded != previousJson)) {
          throw StateError('Recovery revision mismatch.');
        }
      } else {
        final fields = value['fields'] as Map;
        final previousFields = previous['fields'] as Map;
        for (final entry in previousFields.entries) {
          final next = fields[entry.key] as Map?;
          final before = entry.value as Map;
          // Compaction also covers live children of deleted parents. Consult
          // the whole revision, independent of record order, then accepted DB
          // state; pending local visibility cannot authorize remote compaction.
          if (next == null) {
            if (entry.key == 'existence' ||
                entry.key == 'parent' ||
                !await _canCompact(value, shadows)) {
              throw StateError('Shadow lost a retained field.');
            }
          } else if ((next['revision'] as int) < (before['revision'] as int) ||
              (next['revision'] == before['revision'] &&
                  _json(next) != _json(before))) {
            throw StateError('Shadow field revision mismatch.');
          }
        }
        if (previous['delete_operation_id'] != null &&
            value['delete_operation_id'] != previous['delete_operation_id']) {
          if (value['delete_operation_id'] == null ||
              (fields['existence'] as Map?)?['value'] != false ||
              ((fields['existence'] as Map)['revision'] as int) <=
                  ((previousFields['existence'] as Map)['revision'] as int)) {
            throw StateError('Deletion identity mismatch.');
          }
        }
      }
    }
    if (kind == 'recovery' || kind == 'history') {
      if (kind == 'history') {
        final original = await db
            .customSelect(
              'SELECT payload_identity FROM account_originals WHERE operation_id=?',
              variables: [Variable(key)],
            )
            .get();
        if (original.isNotEmpty) {
          _checkHistoryOriginal(
            value,
            decodeAccountOperation(
              jsonDecode(original.single.read<String>('payload_identity')),
            ),
          );
        }
      }
      if (value['operation'] != null) {
        final operation = decodeAccountOperation(value['operation']);
        await _releaseForked(operation);
        await _retainOriginal(operation);
        if (kind == 'recovery') {
          await _archiveRecovery(value, encoded, operation);
        }
      }
    }
    if (kind == 'recovery' || kind == 'resolutions') {
      final other = await db
          .customSelect(
            'SELECT record_json FROM account_records WHERE record_kind=? AND record_key=?',
            variables: [
              Variable(kind == 'recovery' ? 'resolutions' : 'recovery'),
              Variable(key),
            ],
          )
          .get();
      if (other.isNotEmpty) {
        final paired =
            jsonDecode(other.single.read<String>('record_json')) as Map;
        if ((kind == 'recovery' ? value['revision'] : paired['revision']) !=
            (kind == 'recovery'
                ? paired['expected_conflict_revision']
                : value['expected_conflict_revision'])) {
          throw StateError('Pull closure version mismatch.');
        }
      }
    }
    await db.customStatement(
      'INSERT OR REPLACE INTO account_records VALUES(?,?,?)',
      record,
    );
  }

  Future<bool> _canCompact(Map shadow, Map<String, Map> shadows) async {
    final fields = shadow['fields'] as Map;
    if ((fields['existence'] as Map?)?['value'] == false) return true;
    if (!const [
      'milestone',
      'reminder',
    ].contains((shadow['entity'] as Map)['kind'])) {
      return false;
    }
    final parentId = (fields['parent'] as Map?)?['value'];
    if (parentId is! String) return false;
    final key = SyncEntity(SyncEntityKind.task, [parentId]).identity;
    var parent = shadows[key];
    if (parent == null) {
      final rows = await db
          .customSelect(
            "SELECT record_json FROM account_records WHERE record_kind='records' AND record_key=?",
            variables: [Variable(key)],
          )
          .get();
      if (rows.isEmpty) return false;
      parent = jsonDecode(rows.single.read<String>('record_json')) as Map;
    }
    return ((parent['fields'] as Map)['existence'] as Map?)?['value'] == false;
  }

  Future<void> _archiveRecovery(
    Map value,
    String encoded,
    AccountOperation operation,
  ) async {
    final previous = await db
        .customSelect(
          'SELECT * FROM account_recovery_archive WHERE candidate_id=?',
          variables: [Variable(value['id'] as String)],
        )
        .get();
    if (previous.isEmpty) {
      await db.customStatement(
        'INSERT INTO account_recovery_archive VALUES(?,?,?,?)',
        [value['id'], operation.operationId, value['group'], encoded],
      );
    } else if (previous.single.read<String>('operation_id') !=
            operation.operationId ||
        previous.single.read<String>('field_group') != value['group']) {
      throw StateError('Recovery original identity mismatch.');
    }
  }

  Future<SnapshotManifest?> stagedManifest() => db.transaction(() async {
    await _guard();
    final rows = await db
        .customSelect('SELECT manifest_json FROM account_snapshot')
        .get();
    return rows.isEmpty
        ? null
        : _manifest(rows.single.read<String>('manifest_json'));
  });

  Future<int?> nextSnapshotPage() => db.transaction(() async {
    await _guard();
    final rows = await db
        .customSelect('SELECT next_page FROM account_snapshot')
        .get();
    return rows.isEmpty ? null : rows.single.read<int>('next_page');
  });

  Future<void> stagePage(
    RecoverySnapshotPage page,
    DateTime nowUtc,
  ) => db.transaction(() async {
    await _guard();
    final stage = await db
        .customSelect('SELECT * FROM account_snapshot')
        .getSingle();
    final manifest = _manifest(stage.read<String>('manifest_json'));
    final changes = page.changes.changes;
    validateRecoverySnapshotPage(
      manifest,
      SnapshotPageRequest(
        serverEpoch: manifest.at.serverEpoch,
        token: manifest.token,
        page: changes.page,
      ),
      page,
      nowUtc,
    );
    final reply = recoverySnapshotPageCodec.encodeReply(SyncSuccess(page));
    final encoded = _json(reply);
    final next = stage.read<int>('next_page');
    if (changes.page < next) {
      final previous = await db
          .customSelect(
            'SELECT reply_json FROM account_snapshot_pages WHERE page=?',
            variables: [Variable(changes.page)],
          )
          .getSingle();
      if (previous.read<String>('reply_json') != encoded) {
        throw StateError('Snapshot page identity mismatch.');
      }
      return;
    }
    if (changes.page != next) throw StateError('Snapshot page gap.');
    final records = _records((reply['result'] as Map).cast<String, Object?>());
    final count = stage.read<int>('record_count') + records.length;
    final bytes = stage.read<int>('byte_count') + utf8.encode(encoded).length;
    if (count > manifest.recordCount ||
        bytes > maxSnapshotBytes ||
        (changes.isLast && count != manifest.recordCount)) {
      throw StateError('Snapshot count or storage bound mismatch.');
    }
    for (final record in records) {
      // Plain INSERT enforces global uniqueness across all pages.
      await db.customStatement(
        'INSERT INTO account_snapshot_records VALUES(?,?,?)',
        record,
      );
    }
    await db.customStatement('INSERT INTO account_snapshot_pages VALUES(?,?)', [
      next,
      encoded,
    ]);
    await db.customStatement(
      'UPDATE account_snapshot SET next_page=?,record_count=?,byte_count=? WHERE singleton=1',
      [next + 1, count, bytes],
    );
  });

  /// Gives this installation a new device identity, which the server has
  /// already registered with no sequence consumed. Used when the current one
  /// cannot continue: the server was restored under a new epoch, it holds
  /// operations from this identity that this file never wrote (a copied or
  /// restored profile), or it expects another sequence.
  ///
  /// Nothing is deleted or sent. Operations still pending under the earlier
  /// identity are set aside: they are not uploaded, not shown as current
  /// values and wait for review; acknowledged history stays as it is. New
  /// commands start again at sequence 1.
  Future<void> rotateIdentity(String deviceEpoch) => db.transaction(() async {
    await _guard();
    _touched();
    await _rotate(deviceEpoch);
  });

  Future<void> _rotate(String deviceEpoch) async {
    if (!isAccountUuid(deviceEpoch)) {
      throw ArgumentError('Device epoch must be a lowercase UUID.');
    }
    final current = await db
        .customSelect('SELECT device_epoch FROM profile_metadata')
        .getSingle();
    final used = await db
        .customSelect(
          'SELECT 1 FROM account_originals WHERE device_epoch=? '
          'UNION ALL SELECT 1 FROM account_operations WHERE device_epoch=? '
          'UNION ALL SELECT 1 FROM account_resolutions WHERE device_epoch=? LIMIT 1',
          variables: [
            Variable(deviceEpoch),
            Variable(deviceEpoch),
            Variable(deviceEpoch),
          ],
        )
        .get();
    if (current.read<String>('device_epoch') == deviceEpoch ||
        used.isNotEmpty) {
      throw StateError('Device identity already used.');
    }
    // Undelivered work holds no claim on a server identity: another copy
    // of this file may have used the same one. Its envelopes stay.
    await db.customStatement(
      "DELETE FROM account_originals WHERE operation_id IN (SELECT operation_id FROM account_operations WHERE transport_state='pending' AND device_epoch=?)",
      [current.read<String>('device_epoch')],
    );
    await db.customStatement(
      'UPDATE profile_metadata SET device_epoch=?,next_sequence=1 WHERE singleton=1',
      [deviceEpoch],
    );
    // A decision in flight is sent again under the new identity. If the
    // server took it under the old one, it answers recoveryChanged.
    await db.customStatement(
      "UPDATE account_resolutions SET state='queued',operation_id=NULL,"
      "device_epoch=NULL,sequence=NULL,request_json=NULL WHERE state='sending'",
    );
    await db.customStatement(
      'UPDATE account_state SET requires_recovery=0 WHERE singleton=1',
    );
  }

  /// Installs the staged snapshot. With [deviceEpoch], this installation
  /// takes that new device identity in the same transaction (see
  /// [rotateIdentity]); the worker passes one when the server epoch changed.
  Future<void> installSnapshot(
    DateTime nowUtc, {
    String? deviceEpoch,
  }) => db.transaction(() async {
    final state = await _guard();
    _touched();
    final stage = await db
        .customSelect('SELECT * FROM account_snapshot')
        .getSingle();
    final manifest = _manifest(stage.read<String>('manifest_json'));
    validateBeginSnapshotReply(
      BeginSnapshotRequest(manifest.at.serverEpoch),
      manifest,
      nowUtc,
    );
    if (stage.read<int>('next_page') != manifest.pageCount ||
        stage.read<int>('record_count') != manifest.recordCount ||
        (state.readNullable<String>('server_epoch') ==
                manifest.at.serverEpoch &&
            manifest.at.revision < state.read<int>('cursor'))) {
      throw StateError('Incomplete or stale snapshot.');
    }
    if (deviceEpoch != null) await _rotate(deviceEpoch);
    _forked = false;
    final profile = await db
        .customSelect('SELECT * FROM profile_metadata')
        .getSingle();
    final oldEpoch = state.readNullable<String>('server_epoch');
    final needsRecovery =
        deviceEpoch == null && state.read<int>('requires_recovery') != 0 ||
        (deviceEpoch == null &&
            oldEpoch != null &&
            oldEpoch != manifest.at.serverEpoch) ||
        (manifest.deviceHighWaters[profile.read<String>('device_epoch')] ??
                0) >=
            profile.read<int>('next_sequence');
    // Captures intentionally retain originals beside closure facts. A closure
    // must match the candidate version when both payloads are present.
    if ((await db
            .customSelect(
              "SELECT 1 FROM account_snapshot_records a JOIN account_snapshot_records b ON a.record_key=b.record_key WHERE a.record_kind='recovery' AND b.record_kind='resolutions' AND json_extract(a.record_json,'\$.revision') != json_extract(b.record_json,'\$.expected_conflict_revision') LIMIT 1",
            )
            .get())
        .isNotEmpty) {
      throw StateError('Snapshot closure version mismatch.');
    }
    // Preserve original payload proofs and recovery archives independently of
    // the current snapshot. Closing/compacting a candidate is not permission
    // to destroy an original already retained on this device.
    final originals = await db
        .customSelect(
          "SELECT * FROM account_snapshot_records WHERE record_kind IN ('recovery','history')",
        )
        .get();
    for (final row in originals) {
      final value = jsonDecode(row.read<String>('record_json')) as Map;
      if (value['operation'] != null) {
        final operation = decodeAccountOperation(value['operation']);
        if (operation.sequence >
            (manifest.deviceHighWaters[operation.deviceEpoch] ?? 0)) {
          throw StateError('Snapshot original exceeds its device watermark.');
        }
        await _releaseForked(operation);
        await _retainOriginal(operation);
        if (row.read<String>('record_kind') == 'recovery') {
          final previous = await db
              .customSelect(
                'SELECT * FROM account_recovery_archive WHERE candidate_id=?',
                variables: [Variable(value['id'] as String)],
              )
              .get();
          if (previous.isEmpty) {
            await db.customStatement(
              'INSERT INTO account_recovery_archive VALUES(?,?,?,?)',
              [
                value['id'],
                operation.operationId,
                value['group'],
                row.read<String>('record_json'),
              ],
            );
          } else if (previous.single.read<String>('operation_id') !=
                  operation.operationId ||
              previous.single.read<String>('field_group') != value['group']) {
            throw StateError('Recovery original identity mismatch.');
          }
        }
      }
    }
    await db.customStatement('DELETE FROM account_records');
    await db.customStatement(
      'INSERT INTO account_records SELECT * FROM account_snapshot_records',
    );
    await db.customStatement(
      'UPDATE account_state SET server_epoch=?,cursor=?,device_high_waters_json=?,requires_recovery=? WHERE singleton=1',
      [
        manifest.at.serverEpoch,
        manifest.at.revision,
        _json(manifest.deviceHighWaters),
        needsRecovery || _forked ? 1 : 0,
      ],
    );
    if (oldEpoch != null && oldEpoch != manifest.at.serverEpoch) {
      // A restored backend can lack changes the earlier one acknowledged.
      // Those it does not show as consumed go to review with the rest of
      // the earlier work instead of being silently dropped.
      final acknowledged = await db
          .customSelect(
            "SELECT operation_id,device_epoch,sequence FROM account_operations WHERE transport_state='acknowledged' AND receipt_epoch IS NOT ?",
            variables: [Variable(manifest.at.serverEpoch)],
          )
          .get();
      for (final row in acknowledged) {
        if (row.read<int>('sequence') >
            (manifest.deviceHighWaters[row.read<String>('device_epoch')] ??
                0)) {
          await db.customStatement(
            "UPDATE account_operations SET transport_state='reconcile' WHERE operation_id=?",
            [row.read<String>('operation_id')],
          );
        }
      }
    }
    // Watermarks prove consumption only, never per-field acceptance. Preserve
    // all originals and receipts and require explicit reconciliation.
    for (final watermark in manifest.deviceHighWaters.entries) {
      await db.customStatement(
        "UPDATE account_operations SET transport_state='reconcile' WHERE device_epoch=? AND sequence<=? AND receipt_json IS NULL",
        [watermark.key, watermark.value],
      );
    }
    await _clearStaging();
  });

  Future<AccountProjection> projection(SyncEntity entity) =>
      db.transaction(() => _projection(entity));

  /// Visibility is derived separately; filtering and concurrent additions never
  /// rewrite the versioned order, its original base, or local intent history.
  Future<List<String>> visibleMilestoneOrder(SyncEntity task) =>
      db.transaction(() async {
        if (task.kind != SyncEntityKind.task) {
          throw ArgumentError('Expected a task.');
        }
        final cache = <(String, int?, bool), AccountProjection>{};
        final parent = await _projection(task, cache: cache);
        if (!parent.visible) return const [];
        final rows = await db
            .customSelect(
              "SELECT record_key AS entity_key FROM account_records WHERE record_kind='records' "
              "AND ${_ofKind('record_key', 'milestone')} "
              'UNION SELECT entity_key FROM account_operations '
              "WHERE ${_ofKind('entity_key', 'milestone')}",
            )
            .get();
        final visible = <String>{};
        for (final row in rows) {
          final key = jsonDecode(row.read<String>('entity_key')) as Map;
          final child = SyncEntity(
            SyncEntityKind.milestone,
            (key['key'] as List).cast<String>(),
          );
          final projection = await _projection(
            child,
            parentVisibility: false,
            cache: cache,
          );
          if (projection.visible &&
              projection.values['parent'] == task.key.single) {
            visible.add(child.key.single);
          }
        }
        return List.unmodifiable(
          projectMilestoneOrder(parent.values['milestone_order'], visible),
        );
      });

  Future<AccountProjection> _projection(
    SyncEntity entity, {
    int? beforeSequence,
    bool parentVisibility = true,
    Map<(String, int?, bool), AccountProjection>? cache,
  }) async {
    // Reuse only within this read transaction, keyed by the causal cutoff.
    // Parent/child ordering dependencies otherwise revisit the same prefixes
    // exponentially. Before/after command reads always get separate caches.
    final memo = cache ?? <(String, int?, bool), AccountProjection>{};
    final key = (entity.identity, beforeSequence, parentVisibility);
    return memo[key] ??= await _project(
      entity,
      beforeSequence,
      parentVisibility,
      memo,
    );
  }

  Future<AccountProjection> _project(
    SyncEntity entity,
    int? beforeSequence,
    bool parentVisibility,
    Map<(String, int?, bool), AccountProjection> cache,
  ) async {
    final state = await _guard();
    final rows = await db
        .customSelect(
          "SELECT record_json FROM account_records WHERE record_kind='records' AND record_key=?",
          variables: [Variable(entity.identity)],
        )
        .get();
    ShadowRecord? shadow;
    if (rows.isNotEmpty) {
      shadow = decodeAccountShadow(
        jsonDecode(rows.single.read<String>('record_json')),
      );
    }
    // Only this identity's operations take part, in their local order.
    // Work set aside by an earlier identity (see [rotateIdentity]) restarts
    // no sequence here and is never shown as a current value.
    final device =
        (await db
                .customSelect('SELECT device_epoch FROM profile_metadata')
                .getSingle())
            .read<String>('device_epoch');
    final operations = await db
        .customSelect(
          'SELECT * FROM account_operations o WHERE entity_key=? AND device_epoch=? '
          'AND NOT EXISTS (SELECT 1 FROM account_dismissed d WHERE d.operation_id=o.operation_id) '
          '${beforeSequence == null ? '' : 'AND sequence < ? '}ORDER BY sequence',
          variables: [
            Variable(entity.identity),
            Variable(device),
            if (beforeSequence != null) Variable(beforeSequence),
          ],
        )
        .get();
    final proposals = <AccountProposal>[];
    for (final row in operations) {
      final operation = decodeAccountOperation(
        jsonDecode(row.read<String>('envelope_json')),
      );
      final outcomes = await db
          .customSelect(
            'SELECT * FROM account_field_outcomes WHERE operation_id=?',
            variables: [Variable(operation.operationId)],
          )
          .get();
      final closed = await db
          .customSelect(
            "SELECT a.field_group FROM account_recovery_archive a JOIN account_records c ON c.record_kind='resolutions' AND c.record_key=a.candidate_id WHERE a.operation_id=? UNION SELECT f.field_group FROM account_field_outcomes f JOIN account_records c ON c.record_kind='resolutions' AND c.record_key=f.recovery_id WHERE f.operation_id=?",
            variables: [
              Variable(operation.operationId),
              Variable(operation.operationId),
            ],
          )
          .get();
      proposals.add(
        AccountProposal(
          operation,
          row.read<String>('transport_state'),
          state.read<int>('requires_recovery') != 0 ||
              row.read<String>('origin_server_epoch') !=
                  state.readNullable<String>('server_epoch') ||
              row.read<String>('transport_state') == 'reconcile',
          Map.unmodifiable({
            for (final outcome in outcomes)
              outcome.read<String>('field_group'): outcome.read<String>(
                'disposition',
              ),
          }),
          Set.unmodifiable(closed.map((r) => r.read<String>('field_group'))),
          Map.unmodifiable({
            for (final outcome in outcomes)
              if (outcome.readNullable<String>('accepted_json')
                  case final String json)
                outcome.read<String>('field_group'): AcceptedField(
                  (jsonDecode(json) as Map)['revision'] as int,
                  (jsonDecode(json) as Map)['value'],
                ),
          }),
          {},
        ),
      );
    }
    final recovery = await db
        .customSelect(
          "SELECT r.record_json FROM account_records r WHERE r.record_kind='recovery' AND json_extract(r.record_json,'\$.operation.entity')=? AND NOT EXISTS (SELECT 1 FROM account_records c WHERE c.record_kind='resolutions' AND c.record_key=r.record_key)",
          variables: [Variable(entity.identity)],
        )
        .get();
    final unresolved = recovery
        .map(
          (r) =>
              decodeAccountRecovery(jsonDecode(r.read<String>('record_json'))),
        )
        .toList();
    final values = <String, Object?>{
      for (final entry
          in shadow?.fields.entries ?? <MapEntry<String, AcceptedField>>[])
        entry.key: entry.value.value,
    };
    final sources = <String, String>{};
    final pending = <String>{};
    final comparisonFields = <String, AcceptedField>{...?shadow?.fields};
    var deleteOperationId = shadow?.deleteOperationId;
    // Ephemeral causal identities, never serialized or presented as server
    // revisions. Equivalent operations share an identity; applied writes replace
    // it. Keep each operation's identity so either equivalent predecessor binds.
    final fieldVersions = <String, String>{
      for (final entry in comparisonFields.entries)
        entry.key: 'accepted:${entry.value.revision}',
    };
    final operationVersions = <String, Map<String, String>>{};
    // What a generated group accepted when it differs from its own proposal.
    final adopted = <(String, String), Object?>{};
    final seen = <String, AccountProposal>{};
    // A view deletion conditionally writes the default in the same server
    // revision. Replay that side effect at its place in the local sequence,
    // before comparing the next preference base. It has no preference receipt.
    Future<void> clearDeletedDefault(int? cutoff) async {
      final selected = values['value'];
      if (selected is! String) return;
      final parent = await _projection(
        SyncEntity(SyncEntityKind.view, [selected]),
        beforeSequence: cutoff,
        cache: cache,
      );
      final deletion = parent.pendingSources['existence'];
      if (parent.values['existence'] != false || deletion == null) return;
      values['value'] = null;
      sources['value'] = deletion;
      pending.add('value');
      fieldVersions['value'] = 'pending:$deletion';
    }

    for (final proposal in proposals) {
      final operation = proposal.operation;
      if (entity.kind == SyncEntityKind.preference) {
        await clearDeletedDefault(operation.sequence);
      }
      // Generating an occurrence another device generated first adopts what
      // exists; generating a new one is an ordinary complete create.
      final adopting =
          isGenerateCommand(operation.command) && values.isNotEmpty;
      final completeCreate =
          operation.command.endsWith('.create') ||
          (!adopting &&
              isGenerateCommand(operation.command) &&
              entity.kind != SyncEntityKind.membership);
      final createdAt = adopting && shadow != null
          ? shadow.fields.values.map((f) => f.revision).reduce(min)
          : null;
      final wholeDecision = adopting
          ? null
          : await _commandDecision(operation, shadow, values, cache);
      final decisions = <String, FieldDisposition>{};
      final tagCollision =
          operation.entity.kind == SyncEntityKind.tag &&
          operation.patches.containsKey('name') &&
          await _tagNameCollision(operation, cache);
      for (final entry in operation.patches.entries) {
        final group = entry.key;
        final patch = entry.value;
        if (proposal.closedGroups.contains(group)) continue;
        FieldDisposition decision;
        final candidate = unresolved.where(
          (r) =>
              r.operation.operationId == operation.operationId &&
              r.group == group,
        );
        final outcome = proposal.outcomes[group];
        final accepted = proposal.acceptedFields[group];
        if (proposal.needsReconciliation) {
          decision = FieldDisposition.recovery;
        } else if (candidate.isNotEmpty) {
          decision = candidate.single.disposition;
        } else if (outcome != null &&
            outcome != 'applied' &&
            outcome != 'equivalent') {
          decision = FieldDisposition.values.byName(outcome);
        } else if (accepted != null) {
          // Keep acknowledged values visible until pull reaches their revision,
          // but never overlay them over a later downloaded accepted value.
          if (accepted.revision > state.read<int>('cursor') &&
              accepted.revision > (shadow?.fields[group]?.revision ?? 0)) {
            values[group] = accepted.value;
            sources[group] = operation.operationId;
            pending.remove(group);
            comparisonFields[group] = accepted;
            if (group == 'existence' &&
                operation.command == 'task.delete' &&
                outcome == 'applied') {
              deleteOperationId = operation.operationId;
            }
            fieldVersions[group] = 'accepted:${accepted.revision}';
          }
          decision = FieldDisposition.values.byName(outcome!);
          proposal._projectedOutcomes[group] = decision;
          (operationVersions[operation.operationId] ??= {})[group] =
              'accepted:${accepted.revision}';
          seen[operation.operationId] = proposal;
          continue;
        } else if (adopting) {
          // The server's rule: an equal value, or one changed since the entity
          // was created, stands and keeps its revision.
          final field = comparisonFields[group];
          final deleted = values['existence'] == false;
          if (!values.containsKey(group)) {
            decision = deleted
                ? FieldDisposition.recovery
                : FieldDisposition.conflict;
          } else if (deleted ||
              entity.kind == SyncEntityKind.membership ||
              pending.contains(group) ||
              _json(values[group]) == _json(patch.value) ||
              (field != null && field.revision > (createdAt ?? 0))) {
            proposal._projectedOutcomes[group] = FieldDisposition.equivalent;
            adopted[(operation.operationId, group)] = values[group];
            (operationVersions[operation.operationId] ??= {})[group] =
                fieldVersions[group]!;
            continue;
          } else {
            decision = FieldDisposition.conflict;
          }
        } else if (wholeDecision != null) {
          decision = wholeDecision;
        } else if (entity.kind == SyncEntityKind.view &&
            !completeCreate &&
            shadow == null &&
            values.isEmpty &&
            patch.base is! PredecessorBase) {
          // An independent edit to a missing view needs recovery even when
          // another field in the same command names a predecessor.
          decision = FieldDisposition.recovery;
        } else if (operation.restore case final expected?) {
          // Only a downloaded tombstone or an applied deletion receipt proves
          // its revision. The server checks its ledger and clock at apply time.
          final existence = comparisonFields['existence'];
          decision =
              !pending.contains('existence') &&
                  values['existence'] == false &&
                  existence?.value == false &&
                  existence?.revision == expected.revision &&
                  deleteOperationId == expected.deleteOperationId &&
                  const [
                    'title',
                    'priority',
                    'status_group',
                  ].every(comparisonFields.containsKey)
              ? FieldDisposition.applied
              : FieldDisposition.recovery;
        } else if (values['existence'] == false &&
            operation.command != 'milestone.delete') {
          decision = FieldDisposition.recovery;
        } else if (tagCollision && patch.base is! PredecessorBase) {
          decision = FieldDisposition.conflict;
        } else if (patch.base case PredecessorBase base) {
          final predecessor = seen[base.operationId];
          if (predecessor == null ||
              predecessor.operation.sequence != base.sequence ||
              predecessor.operation.deviceEpoch != operation.deviceEpoch ||
              !predecessor.operation.patches.containsKey(group) ||
              (predecessor.closedGroups.contains(group) &&
                  !predecessor.outcomes.containsKey(group))) {
            decision =
                operation.entity.kind == SyncEntityKind.tag ||
                    operation.entity.kind == SyncEntityKind.membership ||
                    operation.entity.kind == SyncEntityKind.view ||
                    operation.entity.kind == SyncEntityKind.preference ||
                    operation.entity.kind == SyncEntityKind.series ||
                    operation.entity.kind == SyncEntityKind.reminder
                ? FieldDisposition.recovery
                : FieldDisposition.held;
          } else if (!predecessor.needsReconciliation &&
              const [FieldDisposition.conflict, FieldDisposition.held].contains(
                predecessor.outcomes[group] == null
                    ? predecessor.projectedOutcomes[group]
                    : FieldDisposition.values.byName(
                        predecessor.outcomes[group]!,
                      ),
              )) {
            decision = FieldDisposition.held;
          } else if (operationVersions[base.operationId]?[group]
              case final String version) {
            final predecessorValue = predecessor.acceptedFields[group] != null
                ? predecessor.acceptedFields[group]!.value
                : adopted.containsKey((base.operationId, group))
                ? adopted[(base.operationId, group)]
                : predecessor.operation.patches[group]!.value;
            if (_json(base.value) != _json(predecessorValue)) {
              decision = FieldDisposition.recovery;
            } else if (tagCollision) {
              decision = FieldDisposition.conflict;
            } else if (version == fieldVersions[group]) {
              decision = FieldDisposition.applied;
            } else {
              decision =
                  values.containsKey(group) &&
                      _json(patch.value) == _json(values[group])
                  ? FieldDisposition.equivalent
                  : FieldDisposition.conflict;
            }
          } else {
            decision = compareField(
              patch,
              comparisonFields[group],
              acceptedPredecessor: predecessor.acceptedFields[group],
              predecessorNeedsRecovery:
                  predecessor.needsReconciliation ||
                  ![
                    FieldDisposition.applied,
                    FieldDisposition.equivalent,
                  ].contains(predecessor.projectedOutcomes[group]),
            );
            if (pending.contains(group) &&
                (decision == FieldDisposition.applied ||
                    decision == FieldDisposition.equivalent)) {
              decision = _json(patch.value) == _json(values[group])
                  ? FieldDisposition.equivalent
                  : FieldDisposition.conflict;
            }
          }
        } else {
          decision = compareField(patch, comparisonFields[group]);
          if (pending.contains(group)) {
            decision = _json(patch.value) == _json(values[group])
                ? FieldDisposition.equivalent
                : FieldDisposition.conflict;
          }
        }
        // Bind a missing milestone's causal chain first: held descendants stay
        // held, but neither an absent base nor a successful field comparison can
        // manufacture a child that its complete create has not projected.
        if ((operation.entity.kind == SyncEntityKind.milestone ||
                operation.entity.kind == SyncEntityKind.tag ||
                operation.entity.kind == SyncEntityKind.series ||
                operation.entity.kind == SyncEntityKind.reminder ||
                operation.entity.kind == SyncEntityKind.view) &&
            !completeCreate &&
            shadow == null &&
            values.isEmpty &&
            (decision == FieldDisposition.applied ||
                decision == FieldDisposition.equivalent)) {
          decision = FieldDisposition.recovery;
        }
        decisions[group] = decision;
      }
      // A create is one command: never project a title or existence independently
      // after any of its groups failed or closed. Receipts remain authoritative.
      final failedCreate =
          completeCreate &&
          (proposal.closedGroups.isNotEmpty ||
              decisions.values.any(
                (d) =>
                    d != FieldDisposition.applied &&
                    d != FieldDisposition.equivalent,
              ));
      for (final entry in decisions.entries) {
        final group = entry.key;
        final decision =
            failedCreate &&
                (entry.value == FieldDisposition.applied ||
                    entry.value == FieldDisposition.equivalent)
            ? FieldDisposition.held
            : entry.value;
        proposal._projectedOutcomes[group] = decision;
        if (decision == FieldDisposition.applied ||
            decision == FieldDisposition.equivalent) {
          values[group] = operation.patches[group]!.value;
          sources[group] = operation.operationId;
          // Equivalence against accepted state preserves its revision. Keep an
          // existing pending marker, but do not invent one for a no-op.
          if (decision == FieldDisposition.applied) {
            pending.add(group);
            fieldVersions[group] = 'pending:${operation.operationId}';
          }
          (operationVersions[operation.operationId] ??= {})[group] =
              fieldVersions[group]!;
        }
      }
      seen[operation.operationId] = proposal;
    }
    var visible = values['existence'] == true;
    if (entity.kind == SyncEntityKind.membership) {
      visible =
          values['membership'] == true &&
          (await _projection(
            SyncEntity(SyncEntityKind.task, [entity.key[0]]),
            beforeSequence: beforeSequence,
            cache: cache,
          )).visible &&
          (await _projection(
            SyncEntity(SyncEntityKind.tag, [entity.key[1]]),
            beforeSequence: beforeSequence,
            cache: cache,
          )).visible;
    } else if ((entity.kind == SyncEntityKind.milestone ||
            entity.kind == SyncEntityKind.reminder) &&
        parentVisibility) {
      final parent = values['parent'];
      visible =
          visible &&
          parent is String &&
          (await _projection(
            SyncEntity(SyncEntityKind.task, [parent]),
            beforeSequence: beforeSequence,
            cache: cache,
          )).visible;
    } else if (entity.kind == SyncEntityKind.preference) {
      await clearDeletedDefault(beforeSequence);
      final view = values['value'];
      visible =
          view == null ||
          (view is String &&
              (await _projection(
                SyncEntity(SyncEntityKind.view, [view]),
                beforeSequence: beforeSequence,
                cache: cache,
              )).visible);
    }
    return AccountProjection(
      shadow,
      List.unmodifiable(proposals),
      List.unmodifiable(unresolved),
      Map.unmodifiable(values),
      Map.unmodifiable(sources),
      visible,
    );
  }

  Future<FieldDisposition?> _commandDecision(
    AccountOperation operation,
    ShadowRecord? shadow,
    Map<String, Object?> values,
    Map<(String, int?, bool), AccountProjection> cache,
  ) async {
    final supported = localAccountCommands.contains(operation.command);
    if (supported && !validLocalAccountCommand(operation)) {
      return FieldDisposition.recovery;
    }
    if (!supported) {
      return operation.dependencies.isEmpty ? null : FieldDisposition.held;
    }
    final creates =
        operation.command.endsWith('.create') ||
        isGenerateCommand(operation.command);
    if (operation.entity.kind == SyncEntityKind.membership) {
      return _membershipDecision(operation, cache);
    }
    if (operation.command == 'preference.set') {
      final selected = operation.patches['value']!.value;
      if (selected == null) return null;
      final view = await _projection(
        SyncEntity(SyncEntityKind.view, [selected as String]),
        beforeSequence: operation.sequence,
        cache: cache,
      );
      for (final dep in operation.dependencies) {
        final decision = _existenceDependency(operation, dep, view);
        if (decision != null) return decision;
      }
      return view.visible ? null : FieldDisposition.recovery;
    }
    if (operation.command.endsWith('.create') &&
        (shadow != null || values.isNotEmpty)) {
      return values['existence'] == false
          ? FieldDisposition.recovery
          : FieldDisposition.conflict;
    }
    if (!creates && shadow == null && values.isEmpty) {
      if (operation.entity.kind == SyncEntityKind.tag &&
          operation.patches.values.every((p) => p.base is! PredecessorBase)) {
        return FieldDisposition.recovery;
      }
      return operation.entity.kind == SyncEntityKind.milestone ||
              operation.entity.kind == SyncEntityKind.tag ||
              operation.entity.kind == SyncEntityKind.series ||
              operation.entity.kind == SyncEntityKind.reminder ||
              operation.entity.kind == SyncEntityKind.view
          ? null
          : FieldDisposition.recovery;
    }
    if (operation.command == 'task.milestone_order') {
      if (values['existence'] == false) return FieldDisposition.recovery;
      return _orderDecision(operation, cache);
    }
    if (operation.entity.kind != SyncEntityKind.milestone &&
        operation.entity.kind != SyncEntityKind.reminder) {
      return null;
    }
    // Independent child deletion survives a hidden/deleted parent.
    if (operation.command.endsWith('.delete')) return null;
    final parentId = operation.patches['parent']?.value ?? values['parent'];
    if (parentId is! String) return FieldDisposition.recovery;
    final parent = await _projection(
      SyncEntity(SyncEntityKind.task, [parentId]),
      beforeSequence: operation.sequence,
      cache: cache,
    );
    if (operation.dependencies.isEmpty) {
      // Unproven pending parents cannot authorize a child. The caller must name
      // their exact earlier create/restore operation, not just its UUID.
      if (!parent.visible) return FieldDisposition.recovery;
      final source = parent.pendingSources['existence'];
      final acceptedExistence = source == null
          ? parent.accepted?.fields['existence']
          : parent.proposals
                .where((p) => p.operation.operationId == source)
                .firstOrNull
                ?.acceptedFields['existence'];
      return acceptedExistence?.value == true ||
              (!creates && values['existence'] == true)
          ? null
          : FieldDisposition.recovery;
    }
    final dep = operation.dependencies.single;
    final matches = parent.proposals.where(
      (p) => p.operation.operationId == dep.operationId,
    );
    if (matches.length != 1) return FieldDisposition.recovery;
    final predecessor = matches.single;
    if (predecessor.operation.deviceEpoch != operation.deviceEpoch ||
        predecessor.operation.sequence != dep.sequence ||
        predecessor.operation.sequence >= operation.sequence ||
        predecessor.operation.entity.identity != dep.entity.identity ||
        predecessor.operation.patches['existence']?.value != true ||
        predecessor.closedGroups.contains('existence') ||
        predecessor.needsReconciliation) {
      return FieldDisposition.recovery;
    }
    final decision = predecessor.projectedOutcomes['existence'];
    if (decision == FieldDisposition.conflict ||
        decision == FieldDisposition.held) {
      return FieldDisposition.held;
    }
    if (!parent.visible ||
        (decision != FieldDisposition.applied &&
            decision != FieldDisposition.equivalent)) {
      return FieldDisposition.recovery;
    }
    final accepted = predecessor.acceptedFields['existence'];
    if (accepted?.value == true ||
        parent.pendingSources['existence'] == dep.operationId) {
      return null;
    }
    return FieldDisposition.held;
  }

  Future<bool> _tagNameCollision(
    AccountOperation operation,
    Map<(String, int?, bool), AccountProjection> cache,
  ) async {
    final name = operation.patches['name']?.value;
    if (name is! Map) return false;
    final rows = await db
        .customSelect(
          "SELECT record_key AS entity_key FROM account_records WHERE record_kind='records' "
          "AND ${_ofKind('record_key', 'tag')} "
          "UNION SELECT entity_key FROM account_operations WHERE ${_ofKind('entity_key', 'tag')}",
        )
        .get();
    for (final row in rows) {
      final key = row.read<String>('entity_key');
      if (key == operation.entity.identity) continue;
      final tag = SyncEntity(
        SyncEntityKind.tag,
        (jsonDecode(key)['key'] as List).cast<String>(),
      );
      // Strictly decreasing sequence cutoffs make mutually colliding pending
      // names deterministic without cycles or a name-to-UUID alias.
      final other = await _projection(
        tag,
        beforeSequence: operation.sequence,
        cache: cache,
      );
      final otherName = other.values['name'];
      if (other.visible &&
          otherName is Map &&
          otherName['normalized_name'] == name['normalized_name']) {
        return true;
      }
    }
    return false;
  }

  Future<FieldDisposition?> _membershipDecision(
    AccountOperation operation,
    Map<(String, int?, bool), AccountProjection> cache,
  ) async {
    final parents = <String, AccountProjection>{};
    for (final entity in [
      SyncEntity(SyncEntityKind.task, [operation.entity.key[0]]),
      SyncEntity(SyncEntityKind.tag, [operation.entity.key[1]]),
    ]) {
      parents[entity.identity] = await _projection(
        entity,
        beforeSequence: operation.sequence,
        cache: cache,
      );
    }
    var waiting = false;
    for (final dep in operation.dependencies) {
      final decision = _existenceDependency(
        operation,
        dep,
        parents[dep.entity.identity]!,
      );
      if (decision == FieldDisposition.recovery) return decision;
      if (decision == FieldDisposition.held) waiting = true;
    }
    if (waiting) return FieldDisposition.held;
    final adding = operation.patches['membership']!.value == true;
    for (final parent in parents.values) {
      if (!parent.values.containsKey('existence') ||
          adding && !parent.visible) {
        return FieldDisposition.recovery;
      }
    }
    return null;
  }

  FieldDisposition? _existenceDependency(
    AccountOperation operation,
    OperationDependency dep,
    AccountProjection parent,
  ) {
    final source = parent.proposals
        .where((p) => p.operation.operationId == dep.operationId)
        .firstOrNull;
    if (source == null ||
        source.needsReconciliation ||
        source.operation.sequence != dep.sequence ||
        source.operation.deviceEpoch != operation.deviceEpoch ||
        !source.operation.patches.containsKey('existence')) {
      return FieldDisposition.recovery;
    }
    // Closing a conflict hides its projection but retains its receipt.
    final receipt = source.outcomes['existence'];
    final outcome = receipt == null
        ? source.projectedOutcomes['existence']
        : FieldDisposition.values.byName(receipt);
    if (outcome == FieldDisposition.conflict ||
        outcome == FieldDisposition.held) {
      return FieldDisposition.held;
    }
    if ((outcome != FieldDisposition.applied &&
            outcome != FieldDisposition.equivalent) ||
        (source.acceptedFields['existence']?.value ??
                source.operation.patches['existence']?.value) !=
            true) {
      return FieldDisposition.recovery;
    }
    return null;
  }

  Future<FieldDisposition?> _orderDecision(
    AccountOperation operation,
    Map<(String, int?, bool), AccountProjection> cache,
  ) async {
    final taskId = operation.entity.key.single;
    final ids =
        ((operation.patches['milestone_order']!.value as Map)['ordered_ids']
                as List)
            .cast<String>();
    final children = <String, AccountProjection>{};
    Future<AccountProjection> child(String id) async =>
        children[id] ??= await _projection(
          SyncEntity(SyncEntityKind.milestone, [id]),
          beforeSequence: operation.sequence,
          parentVisibility: false,
          cache: cache,
        );
    var missing = false;
    var waiting = false;
    final heldChildren = <String>{};
    for (final dep in operation.dependencies) {
      final projection = dep.entity.kind == SyncEntityKind.milestone
          ? await child(dep.entity.key.single)
          : await _projection(
              dep.entity,
              beforeSequence: operation.sequence,
              cache: cache,
            );
      final source = projection.proposals
          .where((p) => p.operation.operationId == dep.operationId)
          .firstOrNull;
      if (source == null ||
          source.needsReconciliation ||
          source.operation.sequence != dep.sequence ||
          source.operation.deviceEpoch != operation.deviceEpoch ||
          source.operation.entity.identity != dep.entity.identity ||
          source.operation.patches['existence']?.value != true ||
          (dep.entity.kind == SyncEntityKind.milestone &&
              (!const {
                    'milestone.create',
                    'milestone.generate',
                  }.contains(source.operation.command) ||
                  source.operation.patches['parent']?.value != taskId))) {
        missing = true;
        continue;
      }
      // Closure suppresses proposal replay, not immutable receipt evidence.
      // The server still holds dependencies on a discarded create conflict
      // while its original receipt is retained. Never infer proof from closure.
      final receipt = source.outcomes['existence'];
      final outcome = receipt == null
          ? source.projectedOutcomes['existence']
          : FieldDisposition.values.byName(receipt);
      if (outcome == FieldDisposition.conflict ||
          outcome == FieldDisposition.held) {
        waiting = true;
        if (dep.entity.kind == SyncEntityKind.milestone) {
          heldChildren.add(dep.entity.key.single);
        }
      } else if (outcome != FieldDisposition.applied &&
          outcome != FieldDisposition.equivalent) {
        missing = true;
      }
    }
    for (final id in ids) {
      final projection = await child(id);
      // A tombstone still proves membership; a held create supplies only the
      // named dependency, never a canonical child. Missing evidence wins over
      // waiting, just as in the server's command-level decision.
      if (projection.values['parent'] != taskId && !heldChildren.contains(id)) {
        missing = true;
      }
    }
    if (missing) return FieldDisposition.recovery;
    if (waiting) return FieldDisposition.held;
    return null;
  }

  Future<void> _clearStaging() async {
    await db.customStatement('DELETE FROM account_snapshot_records');
    await db.customStatement('DELETE FROM account_snapshot_pages');
    await db.customStatement('DELETE FROM account_snapshot');
  }

  /// Set while a download is stored when it showed that another copy of
  /// this file used the current identity: see [_releaseForked].
  bool _forked = false;

  /// Before a downloaded original is retained: a local operation that the
  /// server never acknowledged and that holds the same identity and
  /// sequence under another operation was written by another copy of this
  /// file. It gives up its claim on that identity; its envelope stays for
  /// review. Under the current identity this also needs a new one.
  Future<void> _releaseForked(AccountOperation operation) async {
    final forked = await db
        .customSelect(
          'SELECT o.operation_id,p.device_epoch=m.device_epoch AS current '
          'FROM account_originals o '
          'JOIN account_operations p ON p.operation_id=o.operation_id '
          'CROSS JOIN profile_metadata m '
          "WHERE o.device_epoch=? AND o.sequence=? AND o.operation_id<>? AND p.transport_state='pending'",
          variables: [
            Variable(operation.deviceEpoch),
            Variable(operation.sequence),
            Variable(operation.operationId),
          ],
        )
        .get();
    for (final row in forked) {
      await db.customStatement(
        'DELETE FROM account_originals WHERE operation_id=?',
        [row.read<String>('operation_id')],
      );
      if (row.read<bool>('current')) _forked = true;
    }
  }

  Future<void> _retainOriginal(AccountOperation operation) async {
    await _checkDecisionIdentity(
      operation.operationId,
      operation.deviceEpoch,
      operation.sequence,
    );
    final history = await db
        .customSelect(
          "SELECT record_json FROM account_records WHERE record_kind='history' AND record_key=?",
          variables: [Variable(operation.operationId)],
        )
        .get();
    if (history.isNotEmpty) {
      _checkHistoryOriginal(
        jsonDecode(history.single.read<String>('record_json')) as Map,
        operation,
      );
    }
    final rows = await db
        .customSelect(
          'SELECT payload_identity FROM account_originals WHERE operation_id=?',
          variables: [Variable(operation.operationId)],
        )
        .get();
    if (rows.isNotEmpty) {
      if (rows.single.read<String>('payload_identity') !=
          operation.payloadIdentity) {
        throw StateError('Original payload identity mismatch.');
      }
      return;
    }
    await db.customStatement('INSERT INTO account_originals VALUES(?,?,?,?)', [
      operation.operationId,
      operation.deviceEpoch,
      operation.sequence,
      operation.payloadIdentity,
    ]);
  }

  static void _checkHistoryOriginal(Map history, AccountOperation operation) {
    if (operation.entity.kind != SyncEntityKind.task ||
        operation.entity.key.single != history['task_id'] ||
        // As the codec and the server: an edit may carry the status group.
        ![
          'task.create',
          'task.status',
          'task.edit',
          'task.generate',
        ].contains(operation.command) ||
        !operation.patches.containsKey('status_group') ||
        _json(operation.patches['status_group']!.value) !=
            _json((history['status'] as Map)['value'])) {
      throw StateError('History original identity mismatch.');
    }
  }

  /// Closure decisions have no original payload to put in account_originals,
  /// but their operation/device/sequence proof still cannot be reassigned.
  Future<void> _checkDecisionIdentity(
    String operationId,
    String deviceEpoch,
    int sequence,
  ) async {
    final identities = await db
        .customSelect(
          'SELECT operation_id,device_epoch,sequence FROM account_originals WHERE operation_id=? OR (device_epoch=? AND sequence=?) '
          "UNION ALL SELECT json_extract(record_json,'\$.operation_id'),json_extract(record_json,'\$.device_epoch'),json_extract(record_json,'\$.sequence') FROM account_records WHERE record_kind='resolutions' AND (json_extract(record_json,'\$.operation_id')=? OR (json_extract(record_json,'\$.device_epoch')=? AND json_extract(record_json,'\$.sequence')=?))",
          variables: [
            Variable(operationId),
            Variable(deviceEpoch),
            Variable(sequence),
            Variable(operationId),
            Variable(deviceEpoch),
            Variable(sequence),
          ],
        )
        .get();
    if (identities.any(
      (row) =>
          row.read<String>('operation_id') != operationId ||
          row.read<String>('device_epoch') != deviceEpoch ||
          row.read<int>('sequence') != sequence,
    )) {
      throw StateError('Downloaded operation identity mismatch.');
    }
  }

  static String _json(Object? value) =>
      canonicalSyncJson(value, maxDepth: maxSyncReplyDepth);
  static SnapshotManifest _manifest(String json) =>
      (recoveryBeginSnapshotCodec.decodeReply(
        jsonDecode(json),
      ) as SyncSuccess<SnapshotManifest>).value;

  static List<List<Object?>> _records(Map<String, Object?> page) => [
    for (final kind in ['records', 'recovery', 'history', 'resolutions'])
      for (final raw in page[kind] as List)
        [
          kind,
          switch (kind) {
            'records' => _json((raw as Map)['entity']),
            'recovery' => (raw as Map)['id'],
            'history' => (raw as Map)['operation_id'],
            _ => (raw as Map)['conflict_id'],
          },
          _json(raw),
        ],
  ];
}
