import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:path/path.dart' as path;

import '../data/auth/native_credential_protection.dart';
import '../data/local/account_profiles.dart';
import '../data/local/guest_copy.dart';
import '../data/local/reminder_reconciler.dart';
import '../data/local/sign_in_coordinator.dart';
import '../data/sync/account_sync_worker.dart';
import '../data/sync/sync_build_config.dart';
import '../domain/account_sync_rpc.dart' show SyncFailureCode;
import '../domain/sign_in.dart' show SignInMethod;
import 'account_dialogs.dart';
import 'diagnostics.dart';
import 'windows_sign_in_link.dart' show SignInLinkRefused;

/// The address the browser returns to after sign-in, and the folder for the
/// sign-in record and the account profiles. A build offers sign-in when it
/// names a usable sync backend ([SyncBuildConfig]); any other build is the
/// guest app: no sign-in control, no sign-in record and no account profile.
///
/// Debug builds use an address and a folder of their own. A sign-in record
/// is bound to its address, and on Windows both kinds of build share the
/// app's data folder. Release builds also keep each backend's folder apart, so
/// a build for another backend starts signed out instead of being unable to
/// sign in, and the earlier account's files stay.
enum SignInBuild {
  /// The address the local Auth server and the development callback
  /// receiver use.
  development('app.dourstuff.probe://auth/callback', 'development-sign-in'),

  /// Declared by the installed Android and Windows packages.
  release('app.dourstuff.dourstuff://auth/callback', 'account-sign-in');

  const SignInBuild(this._redirect, this._folder);

  /// This build's. Android gets the same scheme from
  /// `android/app/build.gradle.kts`.
  static const current = kDebugMode ? development : release;

  final String _redirect;

  final String _folder;

  /// The folder for [backend] in the app support directory.
  String folder(Uri backend) => this == development
      ? _folder
      : path.join(_folder, backend.authority.replaceAll(':', '_'));

  Uri get redirect => Uri.parse(_redirect);
}

/// Opens a browser at the sign-in page. False when none could be opened.
typedef BrowserLauncher = Future<bool> Function(Uri url);

/// The guest app's link to one account: sign-in, the callback, the opened
/// account profile with its worker, and sign-out. An account has its own
/// profile file. The guest profile is read here to see whether a copy can be
/// offered, and copied only when the user asks, after a preview.
final class AccountSession extends ChangeNotifier {
  AccountSession(
    this._profiles, {
    required this._launch,
    required this._backend,
    this._guest,
    this._guestReminders,
    this.methods = SignInMethod.values,
    Future<void> Function()? afterSwap,
    Duration? expiryCheck,
  }) : _afterSwap = afterSwap ?? _nextFrame,
       _expiryCheck =
           expiryCheck ??
           SignInCoordinator.attemptLifetime + const Duration(seconds: 1) {
    // A kept session is about to be opened by [restore]: until that ended,
    // the guest's reminders must not take the account's place.
    if (_profiles.retainedSession != null) _guestReminders?.suspend().ignore();
  }

  /// No frame comes while the app is hidden: the screen is drawn again
  /// when it is shown, so giving the profile up does not wait for that.
  static Future<void> _nextFrame() {
    final binding = SchedulerBinding.instance;
    if (!binding.framesEnabled) return Future.value();
    return binding.endOfFrame.timeout(
      const Duration(seconds: 1),
      onTimeout: () {},
    );
  }

  /// Opens the installation's sign-in record under [support], apart from the
  /// guest profile and the development preview. Throws when the record
  /// belongs to another redirect or, in a debug build, another backend.
  static AccountSession open(
    Directory support,
    SyncBuildConfig config, {
    required BrowserLauncher launch,
    Future<GuestSource> Function()? guest,
    ReminderReconciler? guestReminders,
  }) {
    final installation = Directory(
      path.join(support.path, SignInBuild.current.folder(config.backend)),
    )..createSync(recursive: true);
    return AccountSession(
      AccountProfiles(
        installation,
        config.signIn(),
        const NativeCredentialProtection(),
        SignInBuild.current.redirect,
        sync: config.accountSync(pollInterval: const Duration(seconds: 30)),
        onCloseFailure: (error, stack) =>
            reportFailure('profile close', error, stack),
      ),
      launch: launch,
      backend: config.backend.host,
      guest: guest,
      guestReminders: guestReminders,
      methods: config.methods,
    );
  }

  /// The ways to sign in this build offers, first choice first.
  final List<SignInMethod> methods;

  /// Reads the guest profile, for the copy only. Null: no copy is offered.
  final Future<GuestSource> Function()? _guest;

  /// The guest profile's reminders, whose notifier, on/off choice and texts
  /// an opened account uses in turn. Null where this platform has no
  /// reminder notifications.
  final ReminderReconciler? _guestReminders;

  /// The opened account's reminders on this device.
  ReminderReconciler? get reminders => _reminders;
  ReminderReconciler? _reminders;

  /// Whether this device has guest tasks that were never copied to the
  /// opened account.
  bool get offersCopy => _profile != null && _offersCopy;
  var _offersCopy = false;

  /// When the last pass of the opened profile completed, since it opened.
  DateTime? get lastSync => _lastSync;
  DateTime? _lastSync;

  /// The latest sync state of the opened profile.
  SyncStatus? get status => _status;
  SyncStatus? _status;

  String get backend => _backend;

  final AccountProfiles _profiles;
  final BrowserLauncher _launch;
  final String _backend;

  /// Waits until the task screen no longer shows a profile that is about
  /// to be closed.
  final Future<void> Function() _afterSwap;

  /// When to look again at a sign-in waiting for the browser: just after
  /// the attempt's lifetime, since an attempt the Auth server gave up on
  /// in the browser sends no callback.
  final Duration _expiryCheck;
  Timer? _expiry;
  String? _waitingFor;

  Future<void> _tail = Future.value();
  StreamSubscription<SyncStatus>? _statuses;
  var _shown = true, _closed = false;

  /// The opened account profile, or null while the guest profile is shown.
  AccountProfile? get profile => _profile;
  AccountProfile? _profile;

  /// True while a sign-in step runs; the account menu is disabled then.
  bool get busy => _busy;
  var _busy = false;

  /// True when the opened profile's session was refused and a new sign-in
  /// is needed to sync again.
  bool get needsSignIn => _needsSignIn;
  var _needsSignIn = false;

  /// What the task screen shows while the guest profile is open: the last
  /// sign-in outcome. Empty when there is nothing to say.
  final guestNotice = ValueNotifier<String>('');

  /// What the task screen shows while the account profile is open. Never
  /// task content or tokens.
  final accountNotice = ValueNotifier<String>('');

  /// How many changes of the open account the server has not confirmed, or
  /// still wait for a keep mine / keep theirs choice. Null while that is not
  /// known.
  final unsent = ValueNotifier<int?>(null);
  StreamSubscription<void>? _changes;
  var _counting = false, _countAgain = false;

  Future<void> _countUnsent() async {
    _countAgain = true;
    if (_counting) return;
    _counting = true;
    // One count at a time: many changes in a row need only the last.
    while (_countAgain) {
      _countAgain = false;
      final current = _profile;
      if (current == null) break;
      int? count;
      try {
        count = await current.countUnsent();
      } on Object {
        // Closed meanwhile.
      }
      if (identical(_profile, current)) unsent.value = count;
    }
    _counting = false;
  }

  /// One step at a time, in the order asked. A failed step is reported on
  /// the task screen, never with its details, and does not stop the next.
  Future<void> _step(String name, Future<void> Function() action) {
    reportStep(name, 'queued');
    final next = _tail.then((_) async {
      if (_closed) {
        reportStep(name, 'skipped: session closed');
        return;
      }
      _busy = true;
      notifyListeners();
      reportStep(name, 'started');
      try {
        await action();
        reportStep(name, 'finished');
      } on Object catch (error, stack) {
        reportFailure('sign-in step $name', error, stack);
        if (!_closed) {
          _say(
            'Something went wrong with sign-in. The tasks saved on this '
            'device are unchanged.',
          );
        }
      } finally {
        _busy = false;
        if (!_closed) notifyListeners();
      }
    });
    _tail = next;
    return next;
  }

  void _say(String text) {
    _stopWaiting();
    guestNotice.value = text;
  }

  void _stopWaiting() {
    _expiry?.cancel();
    _expiry = null;
    _waitingFor = null;
  }

  /// Shows that [generation] waits for the browser, until it completes,
  /// ends or runs out.
  void _waitForBrowser(String generation, SignInMethod method) {
    _say('Finish signing in with ${method.label} in the browser.');
    _waitingFor = generation;
    _expiry = Timer(_expiryCheck, () => _checkExpired().ignore());
  }

  Future<void> _checkExpired() =>
      _step('expiry check', () async => _noticeIfExpired());

  // Within a step: the attempt is no longer pending, so no callback for it
  // will be used. Usually it ran out; a sign-in started in another window
  // on this device also replaces it.
  void _noticeIfExpired() {
    final waiting = _waitingFor;
    if (waiting == null || _profiles.pendingGeneration == waiting) return;
    _say(
      'Sign-in took too long or was replaced, and was not completed here. '
      'Choose Sign in to try again.',
    );
  }

  /// At start: reopens the account signed in last time without waiting for
  /// the sign-in server, so a start with no connection still shows the
  /// account's tasks. The worker renews the session before it syncs; if
  /// the server refuses it, the account stays open and asks for sign-in.
  Future<void> restore() => _step('restore', () async {
    if (_profile != null) return;
    try {
      await _restore();
    } finally {
      if (_profile == null) _guestReminders?.resume().ignore();
    }
  });

  Future<void> _restore() async {
    final retained = _profiles.retainedSession;
    if (retained == null) return;
    switch (await _profiles.resume(retained)) {
      case SignInResult.committed:
        await _open(retained);
      case SignInResult.storageUnavailable:
        _say(
          'Your sign-in could not be read on this device. Choose Try again '
          'from the account menu, or sign out.',
        );
      case SignInResult.ignored:
      case SignInResult.unavailable:
      case SignInResult.reauthenticate:
        // Being renewed elsewhere, or signed out meanwhile.
        if (_profiles.retainedSession != null) {
          _say(
            'Still signed in, but the account could not be opened yet. '
            'Choose Try again from the account menu.',
          );
        }
    }
  }

  /// True when a session is kept but its profile is not open: reopening
  /// it at start did not succeed.
  bool get canRetry => _profile == null && _profiles.retainedSession != null;

  /// Whether a new sign-in may start. A kept session is not offered for
  /// replacement: a new sign-in while offline would end it. Sign out first to
  /// sign in anew.
  bool get offersSignIn => _profile == null ? !canRetry : _needsSignIn;

  /// Starts a new sign-in in the browser. Closes an opened profile first.
  /// Does nothing when an earlier attempt signed in while the user chose.
  Future<void> signIn(SignInMethod method) => _step('sign-in', () async {
    if (!offersSignIn) return;
    // The earlier attempt is replaced, whatever this one shows.
    _stopWaiting();
    await _detach();
    SignInLaunch? attempt;
    try {
      attempt = await _profiles.begin(method);
      if (attempt == null) {
        _say('Sign-in was replaced by a newer attempt.');
      } else if (await _launch(attempt.browserUrl)) {
        // A fast browser can already have returned.
        if (_profiles.pendingGeneration == attempt.generation) {
          _waitForBrowser(attempt.generation, method);
        }
      } else {
        _profiles.cancel(attempt.generation);
        _say('No browser could be opened for sign-in.');
      }
    } on Object catch (error, stack) {
      reportFailure('sign-in start', error, stack);
      if (attempt != null) _profiles.cancel(attempt.generation);
      // Preparing seals a secret with the platform's credential store,
      // which needs a screen lock, and asks the sign-in server first.
      _say(
        error is SignInLinkRefused
            ? 'Sign-in could not be started: Windows did not allow this copy '
                  'of the app to receive the answer from the browser.'
            : 'Sign-in could not be started. It needs a screen lock on this '
                  'device and a connection to the sign-in server.',
      );
    }
  });

  /// A link the app was opened with. Only the exact pending sign-in's
  /// callback is used; anything else is ignored.
  Future<void> handleLink(String raw) => _step('callback', () async {
    final result = await _profiles.callback(raw);
    switch (result) {
      case SignInResult.committed:
        final session = _profiles.retainedSession;
        if (session != null) await _open(session);
      case SignInResult.reauthenticate:
        _say('Sign-in was cancelled or refused. Nothing was changed.');
      case SignInResult.storageUnavailable:
        _say('Sign-in could not be stored securely on this device.');
      case SignInResult.unavailable:
      case SignInResult.ignored:
        // A late callback for an attempt that ran out.
        _noticeIfExpired();
    }
  });

  /// Signs out of the account, or forgets a session kept while offline.
  /// The guest profile is shown. The account's file stays on this device,
  /// with changes not uploaded yet, unless [removeLocal] is asked for.
  Future<void> signOut({bool removeLocal = false}) =>
      _step('sign-out', () async {
        final session = _profile?.session ?? _profiles.retainedSession;
        await _detach();
        if (session != null) await _profiles.signOut(session.generation);
        const shown = 'These are the tasks saved on this device.';
        if (!removeLocal || session == null) {
          _say('Signed out. $shown');
        } else if (await _profiles.removeLocal(session.owner)) {
          _say(
            'Signed out, and the account was removed from this device. '
            '$shown',
          );
        } else {
          _say(
            "Signed out, but the account's file could not be removed: "
            'another DoUrStuff window may still use it. Close it, sign in '
            'and sign out again to remove it. $shown',
          );
        }
      });

  /// How many changes only this device has, or null when that is not known
  /// because the account's file is not open.
  Future<int?> undelivered() async {
    try {
      return await _profile?.undelivered();
    } on Object {
      return null; // Closed meanwhile.
    }
  }

  /// Starts a sync pass now.
  void syncNow() => _profile?.worker?.resume();

  /// What copying the guest tasks would do, or null when it must wait for
  /// the account's first completed sync. Nothing is written.
  Future<(GuestSource, GuestCopyReport)?> previewCopy() async {
    final profile = _profile;
    if (profile == null || _lastSync == null) return null;
    final source = await _guest!();
    try {
      return (source, await profile.tasks.previewGuestCopy(source));
    } on GuestCopyNotReady {
      return null;
    }
  }

  /// Copies [source] into the opened account. Null when it was interrupted;
  /// what was copied stays, and a later call continues.
  Future<GuestCopyReport?> copyGuest(
    GuestSource source, {
    void Function(int done, int total)? progress,
  }) async {
    GuestCopyReport? report;
    await _step('guest copy', () async {
      final profile = _profile;
      if (profile == null) return;
      try {
        report = await profile.tasks.copyGuest(source, progress: progress);
        _offersCopy = false;
      } on Object catch (error, stack) {
        reportFailure('guest copy', error, stack);
      }
      _notice();
    });
    return report;
  }

  Future<void> _checkCopy(AccountProfile profile) async {
    final read = _guest;
    if (read == null) return;
    try {
      final source = await read();
      final offer =
          !source.isEmpty && !await profile.tasks.guestCopied(source.lineage);
      if (!identical(_profile, profile)) return;
      _offersCopy = offer;
      _notice();
      notifyListeners();
    } on Object catch (error, stack) {
      reportFailure('guest copy check', error, stack);
    }
  }

  /// The app was shown or hidden. A hidden app does not sync.
  void shown(bool value) {
    _shown = value;
    // Back from the browser: the attempt may have run out meanwhile.
    if (value && _waitingFor != null) _checkExpired().ignore();
    final worker = _profile?.worker;
    if (worker == null) return;
    value ? worker.resume() : worker.suspend();
  }

  Future<void> _open(SignedInOwner session) async {
    final opened = await _profiles.open(session);
    if (_guestReminders case final guest?) {
      // One profile at a time registers notifications on this device. A
      // guest held back since the start registered nothing.
      await (guest.suspended ? guest.suspend() : guest.release());
      _reminders = opened.reminders(
        (database, tasks) => ReminderReconciler(
          database: database,
          settings: guest.database,
          readTasks: tasks,
          notifier: guest.notifier,
          describe: guest.describe,
        ),
      );
    }
    _profile = opened;
    _needsSignIn = _offersCopy = false;
    _lastSync = null;
    _status = null;
    _say('');
    _notice();
    _statuses = opened.worker?.statuses.listen(
      (status) => _onStatus(opened, status),
    );
    _changes = opened.changes.listen((_) => _countUnsent().ignore());
    _countUnsent().ignore();
    notifyListeners();
    if (_shown) opened.worker?.resume();
    _checkCopy(opened).ignore();
  }

  void _notice() {
    accountNotice.value = [
      describe(_status, backend: _backend, paused: !_shown),
      if (_offersCopy)
        'The tasks saved on this device before sign-in are not in the '
            'account. You can copy them from the account menu.',
    ].join(' ');
  }

  void _onStatus(AccountProfile from, SyncStatus status) {
    if (!identical(_profile, from)) return;
    if (status.phase == SyncPhase.closed) {
      // Closed under us: another process replaced the session or the
      // account file. In turn with the other steps, and only for this
      // profile: a newer one opened meanwhile stays.
      _step('closed elsewhere', () async {
        if (!identical(_profile, from)) return;
        await _detach();
        await _profiles.retire(from);
        _say(
          'The account was closed here: it was signed out or opened in '
          'another window on this device.',
        );
      }).ignore();
      return;
    }
    _needsSignIn = status.phase == SyncPhase.signInRequired;
    // Idle also follows a pass cut short because the app was hidden.
    if (status.phase == SyncPhase.idle &&
        _status?.phase == SyncPhase.syncing &&
        _shown) {
      _lastSync = DateTime.now();
    }
    _status = status;
    _notice();
    notifyListeners();
  }

  /// Shows the guest profile again. The caller then gives the account
  /// profile up (sign-out or a new sign-in close it).
  Future<void> _detach() async {
    if (_profile == null) return;
    await _statuses?.cancel();
    _statuses = null;
    await _changes?.cancel();
    _changes = null;
    _profile = null;
    unsent.value = null;
    _needsSignIn = _offersCopy = false;
    final reminders = _reminders;
    _reminders = null;
    notifyListeners();
    // Before the file closes. The account's reminders leave the device with
    // it; the guest's are registered again.
    await reminders?.release();
    _guestReminders?.resume().ignore();
    await _afterSwap();
    reminders?.dispose();
  }

  /// [paused]: the app is hidden, so the worker is suspended.
  static String describe(
    SyncStatus? status, {
    required String backend,
    bool paused = false,
  }) {
    final scope = 'Signed in, syncing with $backend.';
    final state = status == null
        ? 'Not synced yet.'
        : switch (status.phase) {
            SyncPhase.idle when paused => 'Sync is paused.',
            SyncPhase.idle =>
              status.unreconciled
                  ? 'Last sync completed. Some changes on this device wait '
                        'for your choice.'
                  : 'Last sync completed.',
            SyncPhase.syncing => 'Syncing.',
            SyncPhase.retrying
                when status.failure == SyncFailureCode.rateLimited =>
              'The server asked this device to wait. Changes are kept on this '
                  'device; retrying.',
            SyncPhase.retrying =>
              'The backend could not be reached. Changes are kept on this '
                  'device; retrying.',
            SyncPhase.signInRequired =>
              'The session has ended. Changes are kept on this device; '
                  'choose Sign in again from the account menu.',
            SyncPhase.recoveryRequired =>
              'Sync stopped: the backend was restored and this version cannot '
                  'follow it. Changes are kept on this device.',
            SyncPhase.blocked =>
              'Sync is blocked. Changes are kept on this device.',
            SyncPhase.accountDeleted => 'This account was deleted.',
            SyncPhase.closed => 'This profile is closed.',
          };
    return '$scope $state';
  }

  /// Closes the profile and the sign-in record without signing out.
  Future<void> close() async {
    if (_closed) return;
    await _tail;
    _closed = true;
    _expiry?.cancel();
    await _statuses?.cancel();
    await _changes?.cancel();
    _profile = null;
    // The registered reminders stay: they fire while the app is closed.
    await _reminders?.suspend();
    await _profiles.close();
    guestNotice.dispose();
    accountNotice.dispose();
    unsent.dispose();
    super.dispose();
  }
}

/// The account control in the task screen's app bar.
class AccountMenu extends StatelessWidget {
  const AccountMenu({super.key, required this.session});
  final AccountSession session;

  @override
  Widget build(BuildContext context) {
    final signedIn = session.profile != null;
    return PopupMenuButton<String>(
      key: const ValueKey('account-menu'),
      tooltip: signedIn ? 'Account (signed in)' : 'Account',
      enabled: !session.busy,
      icon: Icon(
        signedIn ? Icons.account_circle : Icons.account_circle_outlined,
      ),
      onSelected: (choice) => switch (choice) {
        'sign-in' => chooseSignIn(context, session),
        'retry' => session.restore(),
        'status' => showAccountStatus(context, session),
        'copy' => showGuestCopy(context, session),
        _ => confirmSignOut(context, session),
      },
      itemBuilder: (_) => [
        if (signedIn)
          const PopupMenuItem(value: 'status', child: Text('Account status')),
        if (session.offersCopy)
          const PopupMenuItem(
            value: 'copy',
            child: Text('Copy tasks from this device'),
          ),
        if (!signedIn && session.canRetry)
          const PopupMenuItem(value: 'retry', child: Text('Try again')),
        if (session.offersSignIn)
          PopupMenuItem(
            value: 'sign-in',
            child: Text(signedIn ? 'Sign in again' : 'Sign in'),
          ),
        if (signedIn || session.canRetry)
          const PopupMenuItem(value: 'sign-out', child: Text('Sign out')),
      ],
    );
  }
}
