import 'dart:async';
import 'dart:io';

import '../../domain/account_sync.dart';
import '../../domain/account_sync_rpc.dart';
import '../../domain/ports.dart' show Clock, SystemClock;
import '../../domain/sign_in.dart';
import '../../domain/task.dart' show Task;
import '../sync/account_sync_worker.dart';
import 'account_store.dart';
import 'account_task_repository.dart';
import 'database.dart' show AppDatabase;
import 'sign_in_coordinator.dart';

/// What an opened profile needs to sync. [transport] builds the adapter
/// for the profile's backend around the access-token source it is given;
/// the profile manager owns that source and the worker.
typedef AccountSync = ({
  String serverEpoch,
  AccountSyncTransport Function(Future<String?> Function() accessToken)
  transport,
  Duration? pollInterval,
});

/// Dormant installation owner. The guest entry point does not construct this.
/// The journal and profile root are always taken from the same installation.
final class AccountProfiles {
  AccountProfiles(
    Directory installation,
    SignInProvider provider,
    CredentialProtection vault,
    Uri redirect, {
    this._sync,
    Clock clock = const SystemClock(),
    Duration authTimeout = SignInCoordinator.defaultAuthTimeout,
    this._onCloseFailure,
  }) : _root = installation.absolute.uri.resolve('profiles/'),
       _auth = SignInCoordinator.open(
         installation,
         provider,
         vault,
         redirect,
         clock: clock,
         authTimeout: authTimeout,
       );

  final Uri _root;
  final AccountSync? _sync;
  final void Function(Object error, StackTrace stack)? _onCloseFailure;
  Future<void>? _closing;
  final SignInCoordinator _auth;
  AccountProfile? _current;
  Future<void> _tail = Future.value();
  ({SignedInOwner lease, Future<SignInResult> result})? _renewing;

  /// One refresh at a time for a lease, whoever asks: a refresh token works
  /// once, so a second request would be refused and end the session.
  Future<SignInResult> _renew(SignedInOwner lease) {
    final flight = _renewing;
    if (flight != null && flight.lease == lease) return flight.result;
    late final ({SignedInOwner lease, Future<SignInResult> result}) mine;
    mine = (
      lease: lease,
      result: _auth.refresh(lease).whenComplete(() {
        if (identical(_renewing?.result, mine.result)) _renewing = null;
      }),
    );
    _renewing = mine;
    return mine.result;
  }

  /// The access token for [lease]'s requests: the one in memory while it
  /// has time left, otherwise a renewed one. Null when the session is over
  /// or was refused; [SignInUnavailable] when the Auth server gave no
  /// answer.
  Future<String?> _accessToken(SignedInOwner lease) async {
    if (_closing != null) return null;
    final held = _auth.accessToken(lease);
    if (held != null) return held;
    // A refresh in flight, here or still with the Auth server past the
    // bound, leaves the slot claimed: the session has not ended.
    if (_renewing?.lease != lease &&
        !_auth.authorizes(lease, alreadyOpen: true)) {
      // Signed out, replaced, or already refused: nothing to renew with.
      // If the journal moved on, give the profile up now, not at the next
      // sign-in call. Not awaited: retiring waits for the worker, which is
      // waiting for this answer.
      _retireIfStale().ignore();
      return null;
    }
    final result = await _renew(lease);
    _retireIfStale().ignore();
    if (result == SignInResult.unavailable) throw const SignInUnavailable();
    return result == SignInResult.committed ? _auth.accessToken(lease) : null;
  }

  SignedInOwner? get retainedSession =>
      _closing == null ? _auth.retainedSession : null;
  String? get pendingGeneration =>
      _closing == null ? _auth.pendingGeneration : null;

  // After [close] the journal is closed: refuse rather than reach it.
  void _open() {
    if (_closing != null) throw StateError('Account profiles closed.');
  }

  // Serialize file operations and disposal, never the browser or network.
  // A failed operation reports to its caller without poisoning the queue.
  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Gives the open profile up. Never fails: by now the journal has
  /// already changed, so a failure while closing the old handle is passed
  /// to [_onCloseFailure], not to the caller of a sign-in operation that
  /// succeeded. The profile is unusable either way.
  Future<void> _retire() {
    final previous = _current;
    _current = null;
    // A request waiting for a renewal gets no token now, so giving the
    // profile up never waits for the Auth server.
    previous?._release();
    return _serial(() async {
      if (previous == null) return;
      Future<void> step(Future<void> Function() action) async {
        try {
          await action();
        } catch (error, stack) {
          try {
            _onCloseFailure?.call(error, stack);
          } catch (_) {
            // A failing report must not stop the remaining steps.
          }
        }
      }

      // Stop the network side first: no reply is applied to a store
      // that is being given up. Closing the worker first means a reply
      // cut off with the connections is not stored either. The worker
      // is waited for even if cutting the connections fails.
      await step(() async => previous._statuses?.cancel());
      final stopping = step(() async => previous.worker?.close());
      await step(() async => previous._transport?.close());
      await stopping;
      await step(previous._tasks.close);
      await step(previous._store.invalidate);
      await step(previous._store.db.close);
    });
  }

  Future<SignInLaunch?> begin(
    SignInMethod method, {
    String? expectedOwner,
  }) async {
    if (expectedOwner != null && !isAccountUuid(expectedOwner)) {
      throw ArgumentError('Invalid expected account.');
    }
    _open();
    final launch = _auth.begin(method, expectedOwner: expectedOwner);
    final retiring = _retire();
    // The caller sees the start's own error, not a combined one.
    final SignInLaunch? attempt;
    try {
      attempt = await launch;
    } finally {
      await retiring;
    }
    return attempt != null && _auth.pendingGeneration == attempt.generation
        ? attempt
        : null;
  }

  bool cancel(String generation) {
    _open();
    return _auth.cancel(generation);
  }

  Future<SignInResult> callback(String raw) async {
    _open();
    final result = await _auth.callback(raw);
    await _retireIfStale();
    return result;
  }

  Future<SignInResult> refresh(SignedInOwner lease) async {
    _open();
    final result = await _renew(lease);
    await _retireIfStale();
    return result;
  }

  /// For a start: lets the kept session [lease] open its profile without
  /// the Auth server. Sync then waits for a refresh. See
  /// [SignInCoordinator.resume].
  Future<SignInResult> resume(SignedInOwner lease) async {
    _open();
    final result = await _auth.resume(lease);
    await _retireIfStale();
    return result;
  }

  // Another receiver may have begun a different login in the same journal.
  Future<void> _retireIfStale() async {
    final current = _current;
    if (current != null &&
        !_auth.authorizes(current.session, alreadyOpen: true)) {
      await _retire();
    }
  }

  /// Gives [profile] up when it is still the open one, for one whose worker
  /// stopped on its own. Does not sign out; a later [open] opens it anew.
  Future<void> retire(AccountProfile profile) =>
      identical(_current, profile) ? _retire() : Future.value();

  Future<bool> signOut(String generation) async {
    _open();
    final cleared = _auth.signOut(generation);
    if (cleared || _current?.session.generation == generation) await _retire();
    return cleared;
  }

  /// Removes the signed-out [owner]'s file from this device: the account's
  /// tasks and every change not yet uploaded. The server keeps the account.
  /// False when another DoUrStuff process still uses the file, which is
  /// then left whole.
  Future<bool> removeLocal(String owner) => _serial(() async {
    _open();
    if (_current?.session.owner == owner ||
        _auth.retainedSession?.owner == owner) {
      throw StateError('The account is still signed in.');
    }
    final id = AccountStore.profileId(owner, backend: _auth.backend);
    final dir = Directory.fromUri(_root.resolve('$id/'));
    if (!dir.existsSync()) return true;
    final base = File.fromUri(dir.uri.resolve('tasks.sqlite')).path;
    final guard = File('$base.create-lock');
    final lock = await guard.open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      // The database first: when it cannot go, its log must stay too.
      for (final name in [
        base,
        for (final suffix in const [
          '-wal',
          '-shm',
          '-journal',
          '.new',
          '.new-wal',
          '.new-shm',
          '.new-journal',
        ])
          '$base$suffix',
      ]) {
        final file = File(name);
        if (file.existsSync()) await file.delete();
      }
      // A schema upgrade leaves a full copy of the file as it was before.
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is File &&
            entry.uri.pathSegments.last.startsWith('tasks.sqlite.backup-')) {
          await entry.delete();
        }
      }
    } on FileSystemException {
      return false;
    } finally {
      await lock.close();
    }
    try {
      await guard.delete();
      await dir.delete(); // Only when nothing else is in it.
    } on FileSystemException {
      // An empty folder with an unreadable name holds nothing of the user.
    }
    return true;
  });

  /// Close file handles without signing out. The next instance must resume
  /// or refresh.
  ///
  /// Waits for a refresh in flight first, which the Auth request bound
  /// limits. Closing the journal under it would lose the stored token when
  /// the Auth server does not answer. Later calls that need the journal
  /// throw a [StateError]; a second call waits for the first.
  Future<void> close() => _closing ??= () async {
    try {
      await _renewing?.result;
    } on Object {
      // Reported to whoever asked for it.
    }
    _auth.close();
    await _retire();
  }();

  void _require(SignedInOwner lease, {bool alreadyOpen = false}) {
    if (!_auth.authorizes(lease, alreadyOpen: alreadyOpen)) {
      throw StateError('Profile requires current authentication.');
    }
  }

  /// The caller must carry the exact lease from the completed operation.
  /// A delayed X open cannot silently select the current Y instead.
  Future<AccountProfile> open(SignedInOwner lease) => _serial(() async {
    _open();
    _require(lease);
    final current = _current;
    if (current != null) {
      if (current.session != lease) throw StateError('Profile still in use.');
      await current._store.checkpoint(); // Also verify the store generation.
      _require(lease);
      return current;
    }
    final backend = _auth.backend;
    final id = AccountStore.profileId(lease.owner, backend: backend);
    final dir = Directory.fromUri(_root.resolve('$id/'));
    await dir.create(recursive: true);
    final file = File.fromUri(dir.uri.resolve('tasks.sqlite'));
    _require(lease);
    if (!file.existsSync()) await _create(file, id, lease.owner);
    _require(lease);
    final db = AppDatabase.file(
      file,
      account: (profileId: id, ownerId: lease.owner),
    );
    try {
      await db.initializeProfile(id);
      final store = await db.transaction(() async {
        _require(lease);
        final opened = await AccountStore.open(
          db,
          lease.owner,
          backend: backend,
        );
        _require(lease);
        return opened;
      });
      _require(lease);
      return _current = AccountProfile._(this, lease, store, _sync);
    } catch (_) {
      await db.close();
      rethrow;
    }
  });

  /// Creates [file] with its profile identity, all or nothing: the identity
  /// is written to a staging file that only then takes [file]'s name, so an
  /// interrupted first open leaves no file that later opens would reject.
  /// A lock in the profile folder keeps two processes from both creating it.
  static Future<void> _create(File file, String id, String owner) async {
    final lock = await File('${file.path}.create-lock')
        .open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      if (file.existsSync()) return; // Another process created it.
      // A log without its database may hold committed data; SQLite would
      // apply it to the new file. Keep it for recovery instead.
      for (final suffix in ['-wal', '-journal']) {
        if (File('${file.path}$suffix').existsSync()) {
          throw StateError('Profile log without its database.');
        }
      }
      final staging = File('${file.path}.new');
      Future<void> discard() async {
        for (final suffix in ['', '-wal', '-shm', '-journal']) {
          final leftover = File('${staging.path}$suffix');
          if (leftover.existsSync()) await leftover.delete();
        }
      }

      await discard(); // From an earlier interrupted creation.
      try {
        final db = AppDatabase.file(
          staging,
          account: (profileId: id, ownerId: owner),
        );
        try {
          await db.initializeProfile(id);
        } finally {
          await db.close();
        }
        // Closing the last connection folds the log into the file.
        if (File('${staging.path}-wal').existsSync() &&
            File('${staging.path}-wal').lengthSync() > 0) {
          throw StateError('Profile creation did not complete.');
        }
        await staging.rename(file.path);
      } finally {
        try {
          await discard();
        } on FileSystemException {
          // Left for the next creation; the file itself is in place.
        }
      }
    } finally {
      await lock.close(); // Also releases the lock.
    }
  }
}

/// A capability for one authenticated generation. Never hand a caller the
/// underlying database or a store that could escape the session checks.
final class AccountProfile {
  AccountProfile._(
    this._profiles,
    this.session,
    this._store,
    AccountSync? sync,
  ) {
    if (sync != null) {
      final transport = sync.transport(_token);
      _transport = transport is ClosableSyncTransport ? transport : null;
      this.worker = AccountSyncWorker(
        store: _store,
        transport: transport,
        serverEpoch: sync.serverEpoch,
        pollInterval: sync.pollInterval,
      );
    } else {
      this.worker = null;
    }
    final worker = this.worker;
    _tasks = AccountTaskRepository(_store, onCommitted: worker?.kick);
    _statuses = worker?.statuses.listen(_onStatus);
  }

  final AccountProfiles _profiles;
  final SignedInOwner session;
  final AccountStore _store;
  late final AccountTaskRepository _tasks;
  StreamSubscription<SyncStatus>? _statuses;
  ClosableSyncTransport? _transport;
  final _released = Completer<String?>();
  var _renewedAfterRefusal = false;

  /// Keeps this profile in step with the server once [AccountSyncWorker.resume]
  /// is called. Null when the installation has no sync configuration. Its
  /// requests carry this session's access token; it is closed when the
  /// profile is: on sign-out, a new sign-in, or [AccountProfiles.close],
  /// and the transport's connections with it.
  late final AccountSyncWorker? worker;

  /// The session's access token, or null once the profile is given up,
  /// even while a renewal it waits for is still running.
  Future<String?> _token() => _released.isCompleted
      ? Future.value(null)
      : Future.any([_profiles._accessToken(session), _released.future]);

  void _release() {
    if (!_released.isCompleted) _released.complete(null);
  }

  /// The profile's tasks for the task screen. Every call fails once the
  /// profile is closed, because the store's generation is then revoked.
  /// A saved command wakes [worker].
  ///
  /// Unlike the methods below, these calls do not read the sign-in journal
  /// each time. If another process replaces the session, this profile's
  /// own file stays readable and writable here until the profile is
  /// closed: at the worker's next request, or the next sign-in call.
  AccountTaskRepository get tasks => _tasks;

  // The server can refuse a token this device still believes in: a wrong
  // device clock, or a session revoked elsewhere. Renew once and try again;
  // a second refusal waits for the user.
  void _onStatus(SyncStatus status) {
    if (status.phase == SyncPhase.idle) _renewedAfterRefusal = false;
    if (status.phase != SyncPhase.signInRequired ||
        _renewedAfterRefusal ||
        _profiles._current != this ||
        _profiles._auth.accessToken(session) == null) {
      return;
    }
    _renewedAfterRefusal = true;
    _profiles._auth.dropAccess();
    worker?.resume();
  }

  Future<T> _run<T>(Future<T> Function() action, {bool local = true}) =>
      _profiles._serial(() async {
        void check() {
          if (_profiles._current != this) throw StateError('Profile closed.');
          _profiles._require(session, alreadyOpen: local);
        }

        check();
        final result = await _store.db.transaction(() async {
          final value = await action();
          check();
          return value;
        });
        // A switch while SQLite committed may have preserved an edit in X.
        // Never publish its result to Y.
        check();
        return result;
      });

  Future<AccountProjection> projection(SyncEntity entity) =>
      _run(() => _store.projection(entity));

  Future<AccountCursor?> checkpoint() => _run(_store.checkpoint);

  /// Changes that exist only in this file so far.
  Future<int> undelivered() => _run(_store.undelivered);

  /// The same count for the task screen. Like [tasks], it does not read the
  /// sign-in journal or wait for a renewal of the session.
  Future<int> countUnsent() => _store.undelivered();

  /// Fires when [countUnsent] may have changed.
  Stream<void> get changes => _store.watchChanges();

  /// Builds what keeps this device's notifications in step with the tasks.
  /// The one user of the file besides the store: it may touch only the
  /// device tables for notifications, which never replicate, and must end
  /// before the profile is given up.
  T reminders<T>(
    T Function(AppDatabase database, Future<List<Task>> Function() tasks) build,
  ) => build(_store.db, _tasks.tasksForReminders);

  Future<void> beginSnapshot(SnapshotManifest manifest, DateTime nowUtc) =>
      _run(() => _store.beginSnapshot(manifest, nowUtc), local: false);

  Future<void> stagePage(RecoverySnapshotPage page, DateTime nowUtc) =>
      _run(() => _store.stagePage(page, nowUtc), local: false);

  Future<void> installSnapshot(DateTime nowUtc) =>
      _run(() => _store.installSnapshot(nowUtc), local: false);

  Future<AccountOperation> commitCommand({
    required String operationId,
    required SyncEntity entity,
    required String command,
    required Map<String, FieldPatch> patches,
    List<OperationDependency> dependencies = const [],
    RestorePrecondition? restore,
    required DateTime occurredAtUtc,
  }) {
    final fields = Map<String, FieldPatch>.unmodifiable(patches);
    final deps = List<OperationDependency>.unmodifiable(dependencies);
    return _run(
      () => _store.commitCommand(
        operationId: operationId,
        entity: entity,
        command: command,
        patches: fields,
        dependencies: deps,
        restore: restore,
        occurredAtUtc: occurredAtUtc,
      ),
    );
  }
}
