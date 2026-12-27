import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:path/path.dart' as path;

import '../data/auth/native_credential_protection.dart';
import '../data/local/account_profiles.dart';
import '../data/local/sign_in_coordinator.dart';
import '../data/sync/account_sync_worker.dart';
import '../data/sync/sync_build_config.dart';
import 'diagnostics.dart';

/// Sign-in in a development build. Debug builds only, and only when the
/// build is started with the flag and a usable sync configuration:
///
/// ```
/// --dart-define=DOURSTUFF_DEVELOPMENT_SIGN_IN=true
/// --dart-define-from-file=<file with the three DOURSTUFF_SYNC_ values>
/// ```
///
/// Any other build is the guest app: no sign-in control, no sign-in record
/// and no account profile.
abstract final class DevelopmentSignIn {
  static const flagName = 'DOURSTUFF_DEVELOPMENT_SIGN_IN';
  static const _flag = bool.fromEnvironment(flagName);

  /// The existing development redirect: the one the local Auth server and
  /// the development callback receiver use. Debug Android builds and the
  /// Windows runner route it to the app. A release redirect is not chosen.
  static final redirect = Uri.parse('app.dourstuff.probe://auth/callback');

  /// The backend to sign in to, or null for the guest app.
  static SyncBuildConfig? select({
    required bool debug,
    required bool flag,
    required SyncBuildRead sync,
  }) => debug && flag ? sync.config : null;

  static SyncBuildConfig? fromEnvironment(SyncBuildRead sync) =>
      select(debug: kDebugMode, flag: _flag, sync: sync);
}

/// Opens a browser at the sign-in page. False when none could be opened.
typedef BrowserLauncher = Future<bool> Function(Uri url);

/// The guest app's link to one account: sign-in, the callback, the opened
/// account profile with its worker, and sign-out. The guest profile is
/// never read or uploaded here; an account has its own profile file.
final class AccountSession extends ChangeNotifier {
  AccountSession(
    this._profiles, {
    required this._launch,
    required this._backend,
    Future<void> Function()? afterSwap,
    Duration? expiryCheck,
  }) : _afterSwap = afterSwap ?? _nextFrame,
       _expiryCheck =
           expiryCheck ??
           SignInCoordinator.attemptLifetime + const Duration(seconds: 1);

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

  /// Opens the installation's development sign-in record under [support],
  /// apart from the guest profile and the development preview. Throws when
  /// the record belongs to another backend or redirect.
  static AccountSession open(
    Directory support,
    SyncBuildConfig config, {
    required BrowserLauncher launch,
  }) {
    final installation = Directory(
      path.join(support.path, 'development-sign-in'),
    )..createSync(recursive: true);
    return AccountSession(
      AccountProfiles(
        installation,
        config.signIn(),
        const NativeCredentialProtection(),
        DevelopmentSignIn.redirect,
        sync: config.accountSync(pollInterval: const Duration(seconds: 30)),
        onCloseFailure: (error, stack) =>
            reportFailure('profile close', error, stack),
      ),
      launch: launch,
      backend: config.backend.host,
    );
  }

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
  void _waitForBrowser(String generation) {
    _say('Finish signing in with GitHub in the browser.');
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
    final retained = _profiles.retainedSession;
    if (retained == null || _profile != null) return;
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
  });

  /// True when a session is kept but its profile is not open: reopening
  /// it at start did not succeed.
  bool get canRetry => _profile == null && _profiles.retainedSession != null;

  /// Starts a new sign-in in the browser. Closes an opened profile first.
  Future<void> signIn() => _step('sign-in', () async {
    // The earlier attempt is replaced, whatever this one shows.
    _stopWaiting();
    await _detach();
    SignInLaunch? attempt;
    try {
      attempt = await _profiles.begin();
      if (attempt == null) {
        _say('Sign-in was replaced by a newer attempt.');
      } else if (await _launch(attempt.browserUrl)) {
        // A fast browser can already have returned.
        if (_profiles.pendingGeneration == attempt.generation) {
          _waitForBrowser(attempt.generation);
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
        'Sign-in could not be started. It needs a screen lock on this '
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
  /// The account's file stays on this device; the guest profile is shown.
  Future<void> signOut() => _step('sign-out', () async {
    final generation =
        _profile?.session.generation ?? _profiles.retainedSession?.generation;
    await _detach();
    if (generation != null) await _profiles.signOut(generation);
    _say('Signed out. These are the tasks saved on this device.');
  });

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
    _profile = opened;
    _needsSignIn = false;
    _say('');
    accountNotice.value = describe(null, backend: _backend);
    _statuses = opened.worker?.statuses.listen(
      (status) => _onStatus(opened, status),
    );
    notifyListeners();
    if (_shown) opened.worker?.resume();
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
        _say('The account was signed out elsewhere on this device.');
      }).ignore();
      return;
    }
    _needsSignIn = status.phase == SyncPhase.signInRequired;
    accountNotice.value = describe(status, backend: _backend, paused: !_shown);
    notifyListeners();
  }

  /// Shows the guest profile again. The caller then gives the account
  /// profile up (sign-out or a new sign-in close it).
  Future<void> _detach() async {
    if (_profile == null) return;
    await _statuses?.cancel();
    _statuses = null;
    _profile = null;
    _needsSignIn = false;
    notifyListeners();
    await _afterSwap();
  }

  /// [paused]: the app is hidden, so the worker is suspended.
  static String describe(
    SyncStatus? status, {
    required String backend,
    bool paused = false,
  }) {
    final scope =
        'Signed in (development) and syncing with $backend. Tags, steps, '
        'saved views, delete, repeat and reminders are not available here. '
        'Tasks saved on this device before sign-in stay here and are not '
        'copied to the account.';
    final state = status == null
        ? 'Not synced yet.'
        : switch (status.phase) {
            SyncPhase.idle when paused => 'Sync is paused.',
            SyncPhase.idle =>
              status.unreconciled
                  ? 'Last sync completed, but some changes on this device '
                        'wait for recovery, which is not built yet.'
                  : 'Last sync completed. A change the server did not '
                        'accept is not shown here.',
            SyncPhase.syncing => 'Syncing.',
            SyncPhase.retrying =>
              'The backend could not be reached. Changes are kept on this '
                  'device; retrying.',
            SyncPhase.signInRequired =>
              'The session has ended. Changes are kept on this device; '
                  'choose Sign in again from the account menu.',
            SyncPhase.recoveryRequired =>
              'Sync stopped: this profile needs recovery, which is not built '
                  'yet. Changes are kept on this device.',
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
    _profile = null;
    await _profiles.close();
    guestNotice.dispose();
    accountNotice.dispose();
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
        'sign-in' => session.signIn(),
        'retry' => session.restore(),
        _ => session.signOut(),
      },
      itemBuilder: (_) => [
        if (!signedIn && session.canRetry)
          const PopupMenuItem(value: 'retry', child: Text('Try again')),
        // A kept session is not offered for replacement: a new sign-in
        // while offline would end it. Sign out first to sign in anew.
        if (signedIn ? session.needsSignIn : !session.canRetry)
          PopupMenuItem(
            value: 'sign-in',
            child: Text(
              signedIn ? 'Sign in again' : 'Sign in with GitHub (development)',
            ),
          ),
        if (signedIn || session.canRetry)
          const PopupMenuItem(value: 'sign-out', child: Text('Sign out')),
      ],
    );
  }
}
