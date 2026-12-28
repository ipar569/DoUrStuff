import 'dart:async';
import 'dart:math';

import 'package:uuid/uuid.dart';

import '../../domain/account_sync_codec.dart';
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

  /// Local and server state need a recovery this worker cannot perform: the
  /// server moved to an epoch this build does not know (the app needs an
  /// update), or a recovery did not clear the problem in one pass. Nothing
  /// is uploaded on a guess. Waits for [AccountSyncWorker.resume].
  recoveryRequired,

  /// The server or a reply could not be understood. Retried slowly.
  blocked,

  /// The account no longer exists on the server. Final.
  accountDeleted,

  /// Closed, or the profile was opened again elsewhere. Final.
  closed,
}

final class SyncStatus {
  const SyncStatus(
    this.phase, {
    this.failure,
    this.retryIn,
    this.fault,
    this.unreconciled = false,
  });
  final SyncPhase phase;

  /// The server's reason, when it gave one. Never task content.
  final SyncFailureCode? failure;

  /// Delay before the scheduled next pass, when one is scheduled.
  final Duration? retryIn;

  /// The kind of local error behind [SyncPhase.blocked], as a type name.
  /// Never the error's text.
  final String? fault;

  /// The pass finished, but something waits for a keep mine / keep theirs
  /// choice: a change of this device the server could not apply as sent,
  /// an operation that cannot be matched to a receipt, or work set aside
  /// when this installation took a new device identity.
  final bool unreconciled;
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
/// Recovery happens here too, without uploading anything on a guess:
///
/// * An expired download cursor: a new snapshot of the same epoch replaces
///   the downloaded state. Pending work stays pending.
/// * A build for a new server epoch (the backend was restored or replaced):
///   a new device identity is registered under that epoch, a snapshot of it
///   is downloaded and installed with the new identity in one transaction.
/// * Local history that cannot continue (the server holds operations of
///   this identity that this file never wrote, holds another operation
///   under the same sequence, or expects another sequence), as after a
///   copied or restored file: a new device identity is registered and
///   taken.
///
/// A new identity sets aside what the earlier one had not delivered: it is
/// never uploaded or shown as a current value, and waits for review (see
/// [SyncStatus.unreconciled]). At most one recovery of each kind runs per
/// pass. A server epoch newer than the build stops the worker in
/// [SyncPhase.recoveryRequired], as does a problem a recovery did not clear.
///
/// A worker belongs to one owner, one store and one transport for its whole
/// life: the device is registered once per worker.
final class AccountSyncWorker {
  AccountSyncWorker({
    required this._store,
    required this._transport,
    required this._serverEpoch,
    this.pollInterval = const Duration(seconds: 60),
    DateTime Function()? nowUtc,
    SyncSchedule? schedule,
    double Function()? jitter,
    String Function()? newDeviceEpoch,
  }) : _nowUtc = nowUtc ?? (() => DateTime.now().toUtc()),
       _schedule = schedule ?? _timer,
       _jitter = jitter ?? Random().nextDouble,
       _newDeviceEpoch = newDeviceEpoch ?? const Uuid().v4;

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
  final String Function() _newDeviceEpoch;

  /// Registered under the build's epoch for a snapshot not yet installed.
  /// Kept for the worker's life so an interrupted download continues with it.
  String? _candidate;

  /// How often an idle worker looks for server changes. Null turns it off.
  final Duration? pollInterval;

  final _statuses = StreamController<SyncStatus>.broadcast();
  SyncStatus _status = const SyncStatus(SyncPhase.idle);
  Future<void>? _pass;
  void Function()? _cancel;
  bool _started = false, _closed = false, _registered = false;

  /// A pass is running. Set and cleared without an await in between, so a
  /// call from any callback sees the truth.
  bool _running = false;

  /// Asked for while a pass was running: by [kick] (honoured only if that
  /// pass ends idle) and by [resume] (honoured whatever it ends in).
  bool _again = false, _resumed = false;
  int _failures = 0;
  Duration? _asked;

  SyncStatus get status => _status;

  /// Status changes, delivered asynchronously: a listener may call any
  /// method of this worker.
  Stream<SyncStatus> get statuses => _statuses.stream;

  static void Function() _timer(Duration delay, void Function() run) =>
      Timer(delay, run).cancel;

  static bool _isFinal(SyncPhase phase) =>
      phase == SyncPhase.accountDeleted || phase == SyncPhase.closed;

  static bool _isHalt(SyncPhase phase) =>
      phase == SyncPhase.signInRequired || phase == SyncPhase.recoveryRequired;

  /// Begins syncing, or continues after [suspend]. Also the call after a new
  /// sign-in, a recovery or regained connectivity: it clears a halt and any
  /// retry delay and runs a pass now. If a pass is running, another follows
  /// it whatever that one ends in.
  void resume() {
    if (_closed || _isFinal(_status.phase)) return;
    _started = true;
    _failures = 0;
    if (_running) {
      _resumed = true;
    } else {
      _run();
    }
  }

  /// Says local work was committed. Starts a pass only when the worker is
  /// idle: a local save never shortens a retry delay and never restarts a
  /// halted or suspended worker.
  void kick() {
    if (!_started || _closed || _isFinal(_status.phase)) return;
    if (_running) {
      _again = true;
    } else if (_status.phase == SyncPhase.idle) {
      _run();
    }
  }

  /// Stops scheduling passes, for example in the background. A pass in
  /// flight stores the reply it is waiting for and then stops.
  void suspend() {
    _started = false;
    _again = false;
    _resumed = false;
    _cancelTimer();
    if (!_running &&
        (_status.phase == SyncPhase.retrying ||
            _status.phase == SyncPhase.blocked ||
            _status.retryIn != null)) {
      _set(const SyncStatus(SyncPhase.idle));
    }
  }

  /// Completes when no pass is running.
  Future<void> settled() async {
    while (_pass != null) {
      await _pass;
    }
  }

  /// Stops for good. Waits for a call in flight, which can take as long as
  /// the transport's timeout; its reply is not stored.
  Future<void> close() async {
    _started = false;
    _closed = true;
    _cancelTimer();
    await settled();
    if (_status.phase != SyncPhase.closed) {
      _set(const SyncStatus(SyncPhase.closed));
    }
    await _statuses.close();
  }

  void _set(SyncStatus status) {
    _status = status;
    if (!_statuses.isClosed) _statuses.add(status);
  }

  void _cancelTimer() {
    _cancel?.call();
    _cancel = null;
  }

  void _run() {
    _cancelTimer();
    if (_running) return;
    _running = true;
    final pass = _loop();
    if (_running) _pass = pass;
  }

  Future<void> _loop() async {
    try {
      while (true) {
        _again = false;
        _resumed = false;
        _set(const SyncStatus(SyncPhase.syncing));
        SyncStatus next;
        try {
          next = _after(await _once());
        } on _LocalRecovery {
          next = const SyncStatus(SyncPhase.recoveryRequired);
        } on StaleAccountProfile {
          // The profile was opened again under this worker.
          _started = false;
          next = const SyncStatus(SyncPhase.closed);
        } on Object catch (error) {
          // The store refused a reply or the local file failed. Only the
          // kind of error is kept: its text may quote content.
          next = SyncStatus(
            SyncPhase.blocked,
            retryIn: blockedRetry,
            fault: error.runtimeType.toString(),
          );
        }
        if (_closed) return;
        if (next.phase == SyncPhase.idle) _failures = 0;
        if (_started &&
            !_isFinal(next.phase) &&
            (_resumed || (_again && next.phase == SyncPhase.idle))) {
          if (_resumed) _failures = 0;
          continue;
        }
        if (!_started && next.retryIn != null) {
          // Suspended during the pass: nothing is scheduled.
          next = SyncStatus(
            _isHalt(next.phase) ? next.phase : SyncPhase.idle,
            unreconciled: next.unreconciled,
          );
        }
        _set(next);
        final delay = next.retryIn;
        if (delay != null) {
          _cancelTimer();
          _cancel = _schedule(delay, () {
            _cancel = null;
            if (_started &&
                !_closed &&
                !_running &&
                !_isFinal(_status.phase) &&
                !_isHalt(_status.phase)) {
              _run();
            }
          });
        }
        return;
      }
    } finally {
      // Before the future completes, so no call can see a finished pass as
      // running.
      _running = false;
      _pass = null;
    }
  }

  bool _unreconciled = false;

  /// Turns a pass's outcome into the state to rest in.
  SyncStatus _after(SyncFailureCode? failure) {
    switch (failure) {
      case null:
        return SyncStatus(
          SyncPhase.idle,
          retryIn: pollInterval,
          unreconciled: _unreconciled,
        );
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

  /// One pass. Returns the failure that ended it, or null when it went as
  /// far as it could: fully uploaded and downloaded, or stopped early by
  /// [suspend] or [close].
  Future<SyncFailureCode?> _once() async {
    var state = await _store.syncState();
    var rotated = false, resnapshot = false;
    final cursorEpoch = state.cursor?.serverEpoch;
    if (cursorEpoch != null && cursorEpoch != _serverEpoch) {
      // This build serves a new server epoch: the backend was restored or
      // replaced. Nothing is uploaded or pulled under the earlier one.
      if (!_started) return null;
      final candidate = _candidate ??= _newDeviceEpoch();
      final failure = await _registerNew(candidate);
      if (failure != null || _closed) return failure;
      final installed = await _bootstrap(_serverEpoch, deviceEpoch: candidate);
      if (installed != null || _closed) return installed;
      state = await _store.syncState();
      if (state.cursor?.serverEpoch != _serverEpoch) {
        return null; // Suspended while paging.
      }
      _candidate = null;
      _registered = true;
      rotated = true;
    }
    final epoch = state.cursor?.serverEpoch ?? _serverEpoch;
    if (!_registered) {
      final request = RegisterDeviceRequest(
        deviceEpoch: state.deviceEpoch,
        serverEpoch: epoch,
      );
      final reply = await _transport.registerDevice(request);
      if (_closed) return null;
      switch (reply) {
        case SyncFailure(:final code):
          return _failed(reply, code);
        case SyncSuccess(:final value):
          validateRegisterDeviceReply(request, value);
          _registered = true;
          if (state.cursor != null && value.highWater >= state.nextSequence) {
            // The server holds operations from this device identity that
            // this file never wrote: a restored or copied profile.
            final failure = await _rotate(epoch);
            if (failure != null || _closed) return failure;
            rotated = true;
            state = await _store.syncState();
          }
      }
    }
    if (state.cursor == null) {
      if (!_started) return null;
      final failure = await _bootstrap(epoch);
      if (failure != null || _closed) return failure;
      state = await _store.syncState();
      if (state.cursor == null) return null; // Suspended while paging.
    }

    while (true) {
      if (state.requiresRecovery) {
        if (rotated || !_started) throw const _LocalRecovery();
        final failure = await _rotate(epoch);
        if (failure != null || _closed) return failure;
        rotated = true;
        state = await _store.syncState();
        continue;
      }
      final failure = await _exchange();
      if (_closed) return null;
      switch (failure) {
        case SyncFailureCode.cursorExpired when !resnapshot && _started:
          // Downloaded state is too old to continue: download it again.
          resnapshot = true;
          final again = await _bootstrap(epoch, fresh: true);
          if (again != null || _closed) return again;
          state = await _store.syncState();
          continue;
        case SyncFailureCode.sequenceGap || SyncFailureCode.payloadMismatch
            when !rotated && _started:
          // The server expects another sequence from this identity, or
          // holds another operation under it: another file used it too.
          final again = await _rotate(epoch);
          if (again != null || _closed) return again;
          rotated = true;
          state = await _store.syncState();
          continue;
        default:
          if (failure == null && _started) {
            // Missing history found while downloading is recovered above,
            // once per pass.
            state = await _store.syncState();
            if (state.requiresRecovery) continue;
          }
          return failure;
      }
    }
  }

  /// Uploads what is pending and downloads changes.
  Future<SyncFailureCode?> _exchange() async {
    var decided = false;
    while (_started) {
      final batch = await _store.pendingBatch();
      if (batch.isEmpty) {
        // Keep mine / keep theirs decisions go once earlier work is in.
        final choice = await _store.nextResolution(
          (await _store.checkpoint())!,
        );
        if (choice == null) break;
        final reply = await _transport.resolveRecovery(choice);
        if (_closed) return null;
        await _store.resolutionAnswered(choice, reply);
        if (reply case SyncFailure(:final code)
            when !AccountStore.resolutionEnded.contains(code)) {
          return _failed(reply, code);
        }
        // Accepted, or ended: an ended choice returns to the list with the
        // downloaded state. Download before the next one, which binds to
        // what this one changed.
        decided = true;
        break;
      }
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

    for (var pages = 0; pages < maxPullPages && _started; pages++) {
      final request = PullRequest((await _store.checkpoint())!);
      final reply = await _transport.pullWithRecovery(request);
      if (_closed) return null;
      switch (reply) {
        case SyncFailure(:final code):
          return _failed(reply, code);
        case SyncSuccess(:final value):
          await _store.applyPull(request, value);
          if (!value.changes.hasMore) {
            _unreconciled = (await _store.syncState()).unreconciled;
            if (decided && await _store.resolutionQueued()) _again = true;
            return null;
          }
          if (value.changes.through.revision <= request.after.revision) {
            // More was promised and nothing came: do not spin on it.
            throw StateError('Pull made no progress.');
          }
      }
    }
    // More to download: continue in a fresh pass straight away.
    _again = true;
    return null;
  }

  /// Registers [deviceEpoch], which must be new to the server, under this
  /// build's epoch.
  Future<SyncFailureCode?> _registerNew(
    String deviceEpoch, [
    String? serverEpoch,
  ]) async {
    final request = RegisterDeviceRequest(
      deviceEpoch: deviceEpoch,
      serverEpoch: serverEpoch ?? _serverEpoch,
    );
    final reply = await _transport.registerDevice(request);
    if (_closed) return null;
    switch (reply) {
      case SyncFailure(:final code):
        return _failed(reply, code);
      case SyncSuccess(:final value):
        validateRegisterDeviceReply(request, value);
        // A fresh random identity the server already used: never continue
        // on it.
        if (value.highWater != 0) throw const _LocalRecovery();
        return null;
    }
  }

  /// Takes a new device identity: registered first, then committed locally.
  Future<SyncFailureCode?> _rotate(String serverEpoch) async {
    final candidate = _newDeviceEpoch();
    final failure = await _registerNew(candidate, serverEpoch);
    if (failure != null || _closed) return failure;
    await _store.rotateIdentity(candidate);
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
  /// continues a download that was cut short. A capture that runs out, by
  /// the server's word or by this device's clock, is begun again once.
  ///
  /// With [fresh], a staged capture is not reused: the download state is
  /// replaced after the cursor expired. With [deviceEpoch], the install also
  /// takes that new identity, already registered under [epoch].
  Future<SyncFailureCode?> _bootstrap(
    String epoch, {
    bool fresh = false,
    String? deviceEpoch,
  }) async {
    bool live(SnapshotManifest m) => m.expiresAtUtc.isAfter(_nowUtc());
    for (var attempt = 0; attempt < 2; attempt++) {
      var manifest = fresh ? null : await _store.stagedManifest();
      if (manifest == null ||
          manifest.at.serverEpoch != epoch ||
          !live(manifest)) {
        final reply = await _transport.beginSnapshotWithRecovery(
          BeginSnapshotRequest(epoch),
        );
        if (_closed) return null;
        switch (reply) {
          case SyncFailure(:final code):
            return _failed(reply, code);
          case SyncSuccess(:final value):
            // Already past its time by this device's clock: the store would
            // refuse it, so report it as expired and retry later.
            if (!live(value)) return SyncFailureCode.snapshotExpired;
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
        if (!_started) return null;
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
        if (!live(manifest)) {
          expired = true;
          break;
        }
        await _store.stagePage(
          (reply as SyncSuccess<RecoverySnapshotPage>).value,
          _nowUtc(),
        );
      }
      if (!expired && live(manifest)) {
        await _store.installSnapshot(_nowUtc(), deviceEpoch: deviceEpoch);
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
