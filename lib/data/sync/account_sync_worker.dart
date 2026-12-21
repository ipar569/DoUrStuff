import 'dart:async';
import 'dart:math';

import '../../domain/account_sync_rpc.dart';
import '../local/account_store.dart';

enum SyncPhase {
  /// Nothing to do, or not started.
  idle,

  /// A pass is running.
  syncing,

  /// The last pass could not reach the server; another is scheduled.
  retrying,

  /// The server refused the session. Waits for [AccountSyncWorker.resume].
  signInRequired,

  /// Local and server state need a recovery this worker does not perform.
  /// Nothing is uploaded on a guess. Waits for [AccountSyncWorker.resume].
  recoveryRequired,

  /// The server or a reply could not be understood. Retried slowly.
  blocked,

  /// The account no longer exists on the server. Final.
  accountDeleted,

  /// Closed, or the profile was opened again elsewhere. Final.
  closed,
}

final class SyncStatus {
  const SyncStatus(this.phase, {this.failure, this.retryIn});
  final SyncPhase phase;

  /// The server's reason, when it gave one. Never task content.
  final SyncFailureCode? failure;

  /// Delay before the scheduled next pass, when one is scheduled.
  final Duration? retryIn;
}

/// Starts [run] after [delay]; the returned function cancels it.
typedef SyncSchedule = void Function() Function(
  Duration delay,
  void Function() run,
);

/// Keeps one account profile in step with the server: registers the device,
/// installs the first snapshot, uploads pending operations and downloads
/// changes. One worker per open [AccountStore].
///
/// Every network call happens outside a SQLite transaction. Each reply is
/// handed to the store, which validates it and commits it atomically, so a
/// pass can stop anywhere (failure, [close], process death) and the next one
/// continues from what SQLite holds. An upload whose answer was lost is sent
/// again unchanged; the server answers a repeat with the original receipt.
///
/// Not done here: recovery after an expired cursor, a changed server epoch
/// or missing local history. Those stop the worker in
/// [SyncPhase.recoveryRequired].
final class AccountSyncWorker {
  AccountSyncWorker({
    required this._store,
    required this._transport,
    required this._serverEpoch,
    this.pollInterval = const Duration(seconds: 60),
    DateTime Function()? nowUtc,
    SyncSchedule? schedule,
    double Function()? jitter,
  }) : _nowUtc = nowUtc ?? (() => DateTime.now().toUtc()),
       _schedule = schedule ?? _timer,
       _jitter = jitter ?? Random().nextDouble;

  static const firstRetry = Duration(seconds: 2);
  static const longestRetry = Duration(minutes: 5);
  static const blockedRetry = Duration(hours: 1);

  /// Download pages applied before a pass yields and continues in the next.
  static const maxPullPages = 200;

  final AccountStore _store;
  final AccountSyncTransport _transport;
  final String _serverEpoch;
  final DateTime Function() _nowUtc;
  final SyncSchedule _schedule;
  final double Function() _jitter;

  /// How often an idle worker looks for server changes. Null turns it off.
  final Duration? pollInterval;

  final _statuses = StreamController<SyncStatus>.broadcast(sync: true);
  SyncStatus _status = const SyncStatus(SyncPhase.idle);
  Future<void>? _pass;
  void Function()? _cancel;
  bool _started = false, _again = false, _closed = false, _registered = false;
  int _failures = 0;

  SyncStatus get status => _status;
  Stream<SyncStatus> get statuses => _statuses.stream;

  static void Function() _timer(Duration delay, void Function() run) =>
      Timer(delay, run).cancel;

  bool get _final =>
      _status.phase == SyncPhase.accountDeleted ||
      _status.phase == SyncPhase.closed;

  bool get _halted =>
      _status.phase == SyncPhase.signInRequired ||
      _status.phase == SyncPhase.recoveryRequired;

  /// Begins syncing, or continues after [suspend]. Also the call after a new
  /// sign-in, a recovery or regained connectivity: it clears a halt and any
  /// retry delay and runs a pass now.
  void resume() {
    if (_final) return;
    _started = true;
    _failures = 0;
    _run();
  }

  /// Says local work was committed. Starts a pass unless the worker is
  /// halted, suspended or waiting out a retry delay: a local save never
  /// shortens a delay the server asked for.
  void kick() {
    if (!_started || _final || _halted) return;
    if (_pass != null) {
      _again = true;
    } else if (_status.phase == SyncPhase.idle) {
      _run();
    }
  }

  /// Stops scheduling passes, for example in the background. A pass in
  /// flight finishes its current step.
  void suspend() {
    _started = false;
    _again = false;
    _cancel?.call();
    _cancel = null;
    if (_status.phase == SyncPhase.retrying ||
        _status.phase == SyncPhase.blocked) {
      _set(const SyncStatus(SyncPhase.idle));
    }
  }

  /// Completes when no pass is running.
  Future<void> settled() async {
    while (_pass != null) {
      await _pass;
    }
  }

  Future<void> close() async {
    _started = false;
    _closed = true;
    _cancel?.call();
    _cancel = null;
    await settled();
    _set(const SyncStatus(SyncPhase.closed));
    await _statuses.close();
  }

  void _set(SyncStatus status) {
    _status = status;
    if (!_statuses.isClosed) _statuses.add(status);
  }

  void _run() {
    _cancel?.call();
    _cancel = null;
    if (_pass != null) {
      _again = true;
      return;
    }
    _pass = _loop().whenComplete(() => _pass = null);
  }

  Future<void> _loop() async {
    do {
      _again = false;
      _set(const SyncStatus(SyncPhase.syncing));
      SyncStatus next;
      try {
        next = _after(await _once());
      } on _LocalRecovery {
        next = const SyncStatus(SyncPhase.recoveryRequired);
      } on Object {
        // The store refused a reply or the local file failed. Nothing about
        // the error is kept: it may quote content.
        next = await _afterLocalFault();
      }
      if (_closed) return;
      if (next.phase == SyncPhase.idle) _failures = 0;
      final again = _again && next.phase == SyncPhase.idle;
      if (!again) {
        _again = false;
        _set(next);
        final delay = next.retryIn;
        if (delay != null && _started) {
          _cancel = _schedule(delay, () {
            _cancel = null;
            if (_started && !_final && !_halted) _run();
          });
        }
      }
    } while (_again && !_closed);
  }

  /// Turns a pass's outcome into the state to rest in.
  SyncStatus _after(SyncFailureCode? failure) {
    switch (failure) {
      case null:
        return SyncStatus(SyncPhase.idle, retryIn: pollInterval);
      case SyncFailureCode.authenticationRequired:
        return SyncStatus(SyncPhase.signInRequired, failure: failure);
      case SyncFailureCode.accountDeleted:
        return SyncStatus(SyncPhase.accountDeleted, failure: failure);
      case SyncFailureCode.serverEpochChanged:
      case SyncFailureCode.cursorExpired:
      case SyncFailureCode.sequenceGap:
      case SyncFailureCode.payloadMismatch:
        return SyncStatus(SyncPhase.recoveryRequired, failure: failure);
      case SyncFailureCode.unsupportedProtocol:
      case SyncFailureCode.recoveryChanged:
      case SyncFailureCode.replacementRejected:
        return SyncStatus(
          SyncPhase.blocked,
          failure: failure,
          retryIn: blockedRetry,
        );
      case SyncFailureCode.unavailable:
      case SyncFailureCode.rateLimited:
      case SyncFailureCode.snapshotExpired:
        return SyncStatus(
          SyncPhase.retrying,
          failure: failure,
          retryIn: _backoff(),
        );
    }
  }

  Duration? _asked;

  Duration _backoff() {
    final step = _failures < 8 ? _failures : 8;
    _failures++;
    var wait = firstRetry * (1 << step);
    if (wait > longestRetry) wait = longestRetry;
    // Half to full, so installations do not retry in step.
    wait *= 0.5 + _jitter() / 2;
    final asked = _asked;
    _asked = null;
    return asked != null && asked > wait ? asked : wait;
  }

  Future<SyncStatus> _afterLocalFault() async {
    try {
      await _store.syncState();
    } on Object {
      // The profile was opened again or closed under this worker.
      _started = false;
      return const SyncStatus(SyncPhase.closed);
    }
    return const SyncStatus(SyncPhase.blocked, retryIn: blockedRetry);
  }

  /// One pass. Returns the failure that ended it, or null when the profile
  /// is uploaded and downloaded as far as the server reported.
  Future<SyncFailureCode?> _once() async {
    var state = await _store.syncState();
    final epoch = state.cursor?.serverEpoch ?? _serverEpoch;
    if (!_registered) {
      final reply = await _transport.registerDevice(
        RegisterDeviceRequest(
          deviceEpoch: state.deviceEpoch,
          serverEpoch: epoch,
        ),
      );
      if (_closed) return null;
      switch (reply) {
        case SyncFailure(:final code):
          return _failed(reply, code);
        case SyncSuccess(:final value):
          if (state.cursor != null && value.highWater >= state.nextSequence) {
            // The server holds operations from this device identity that
            // this file never wrote: a restored or copied profile.
            throw const _LocalRecovery();
          }
      }
      _registered = true;
    }
    if (state.cursor == null) {
      final failure = await _bootstrap(epoch);
      if (failure != null || _closed) return failure;
      state = await _store.syncState();
    }
    if (state.requiresRecovery) throw const _LocalRecovery();

    while (true) {
      final batch = await _store.pendingBatch();
      if (batch.isEmpty) break;
      final request = ApplyRequest(
        cursor: (await _store.checkpoint())!,
        operations: batch,
      );
      final reply = await _transport.apply(request);
      if (_closed) return null;
      switch (reply) {
        case SyncFailure(:final code):
          return _failed(reply, code);
        case SyncSuccess(:final value):
          await _store.retainApplyResult(request, value);
      }
    }

    for (var pages = 0; pages < maxPullPages; pages++) {
      final request = PullRequest((await _store.checkpoint())!);
      final reply = await _transport.pullWithRecovery(request);
      if (_closed) return null;
      switch (reply) {
        case SyncFailure(:final code):
          return _failed(reply, code);
        case SyncSuccess(:final value):
          await _store.applyPull(request, value);
          if (!value.changes.hasMore) {
            if ((await _store.syncState()).requiresRecovery) {
              throw const _LocalRecovery();
            }
            return null;
          }
      }
    }
    // More to download: continue in a fresh pass straight away.
    _again = true;
    return null;
  }

  SyncFailureCode _failed(SyncFailure<Object?> reply, SyncFailureCode code) {
    final seconds = reply.retryAfterSeconds;
    _asked = code == SyncFailureCode.rateLimited && seconds != null
        ? Duration(seconds: seconds)
        : null;
    return code;
  }

  /// Installs the first snapshot. Staged pages survive a restart, so this
  /// continues a download that was cut short.
  Future<SyncFailureCode?> _bootstrap(String epoch) async {
    var fresh = false;
    for (var attempt = 0; attempt < 2; attempt++) {
      var manifest = fresh ? null : await _store.stagedManifest();
      if (manifest == null ||
          manifest.at.serverEpoch != epoch ||
          !manifest.expiresAtUtc.isAfter(_nowUtc())) {
        final reply = await _transport.beginSnapshotWithRecovery(
          BeginSnapshotRequest(epoch),
        );
        if (_closed) return null;
        switch (reply) {
          case SyncFailure(:final code):
            return _failed(reply, code);
          case SyncSuccess(:final value):
            // A new token replaces whatever was staged.
            await _store.beginSnapshot(value, _nowUtc());
            manifest = value;
        }
      }
      var expired = false;
      for (
        var page = (await _store.nextSnapshotPage())!;
        page < manifest.pageCount;
        page++
      ) {
        final reply = await _transport.readSnapshotPageWithRecovery(
          SnapshotPageRequest(
            serverEpoch: epoch,
            token: manifest.token,
            page: page,
          ),
        );
        if (_closed) return null;
        if (reply case SyncFailure(:final code)) {
          if (code != SyncFailureCode.snapshotExpired) {
            return _failed(reply, code);
          }
          expired = true;
          break;
        }
        await _store.stagePage(
          (reply as SyncSuccess<RecoverySnapshotPage>).value,
          _nowUtc(),
        );
      }
      if (!expired) {
        await _store.installSnapshot(_nowUtc());
        return null;
      }
      // The capture ran out while paging: ask once for a new one.
      fresh = true;
    }
    return SyncFailureCode.snapshotExpired;
  }
}

/// Found locally, without a server reason: the profile needs recovery.
final class _LocalRecovery implements Exception {
  const _LocalRecovery();
}
