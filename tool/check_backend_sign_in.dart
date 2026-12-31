// Two installations sign in to one synthetic account on the local test
// backend and sync through the profile manager: real Auth sessions, real
// token refresh through the app's adapter, real PostgreSQL. Run only by
// tool/test_backend_sign_in.py. A password login stands in for the GitHub
// browser step, which needs a person. Prints counts and states, never
// tokens, the login or task content.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dourstuff/data/auth/supabase_sign_in.dart';
import 'package:dourstuff/data/local/account_profiles.dart';
import 'package:dourstuff/data/local/sign_in_coordinator.dart';
import 'package:dourstuff/data/sync/account_sync_worker.dart';
import 'package:dourstuff/data/sync/supabase_sync_transport.dart';
import 'package:dourstuff/data/sync/sync_build_config.dart';
import 'package:dourstuff/domain/ports.dart';
import 'package:dourstuff/domain/sign_in.dart';
import 'package:gotrue/gotrue.dart';

import 'check_backend_transport.dart' show check, env;

final redirect = Uri.parse('app.dourstuff.probe://auth/callback');

/// The exchange is a password login against the real Auth server; refresh
/// is the app's own adapter, unchanged.
final class LocalSignIn implements SignInProvider {
  LocalSignIn(this.backend, this._key) : _real = SupabaseSignIn(backend, _key);
  @override
  final Uri backend;
  final String _key;
  final SupabaseSignIn _real;
  var refreshes = 0;
  final accessTokens = <String>{};

  @override
  Future<PreparedSignIn> prepare(SignInMethod method, Uri target) async =>
      PreparedSignIn(target, 'local-verifier');

  @override
  Future<VerifiedSession> exchange(String code, String verifier) async {
    final auth = GoTrueClient(
      url: backend.resolve('/auth/v1').toString(),
      headers: {'apikey': _key},
      autoRefreshToken: false,
    );
    try {
      final session = (await auth.signInWithPassword(
        email: env('DOURSTUFF_SYNC_EMAIL'),
        password: env('DOURSTUFF_SYNC_PASSWORD'),
      )).session!;
      accessTokens.add(session.accessToken);
      return VerifiedSession(
        backend,
        session.user.id,
        session.refreshToken!,
        accessToken: session.accessToken,
        accessLifetime: Duration(seconds: session.expiresIn!),
      );
    } finally {
      auth.dispose();
    }
  }

  /// The refresh token from the last renewal, which the coordinator may
  /// not have kept: to check on the server whether its session was ended.
  String? lastRenewed;

  @override
  Future<VerifiedSession> refresh(String refreshToken) async {
    refreshes++;
    final session = await _real.refresh(refreshToken);
    accessTokens.add(session.accessToken);
    lastRenewed = session.refreshToken;
    return session;
  }

  /// Each revocation the coordinator sent, to wait for: it does not.
  final revocations = <Future<void>>[];

  @override
  Future<void> revoke(String accessToken) {
    final sent = _real.revoke(accessToken);
    revocations.add(sent);
    return sent;
  }
}

/// Stands in for DPAPI or Keystore; the native protections have their own
/// probe. Bound to its context like the real ones.
final class MemoryVault implements CredentialProtection {
  final _records = <(String, String)>[];
  @override
  Future<Uint8List> seal(String context, String secret) async {
    _records.add((context, secret));
    return Uint8List.fromList([_records.length - 1]);
  }

  @override
  Future<String> open(String context, Uint8List ciphertext) async {
    final (binding, secret) = _records[ciphertext.single];
    if (binding != context) throw StateError('Cannot open.');
    return secret;
  }

  /// The last refresh token sealed, for checking it on the server.
  String get lastRefreshToken => _records
      .lastWhere((record) => (jsonDecode(record.$1) as List)[2] == 'session')
      .$2;
}

final class MovableClock implements Clock {
  var ahead = Duration.zero;
  @override
  DateTime nowUtc() => DateTime.now().toUtc().add(ahead);
}

final class Installation {
  Installation(this.directory, this.config);
  final Directory directory;

  /// The same values a build would carry, read the way a build reads them.
  final SyncBuildConfig config;
  final vault = MemoryVault();
  final clock = MovableClock();
  late final provider = LocalSignIn(config.backend, config.publishableKey);
  late AccountProfiles profiles;
  final _transports = <SupabaseSyncTransport>[];

  void start() => profiles = AccountProfiles(
    directory,
    provider,
    vault,
    redirect,
    clock: clock,
    sync: (
      serverEpoch: config.serverEpoch,
      pollInterval: null,
      transport: (token) {
        final transport = config.transport(token);
        _transports.add(transport);
        return transport;
      },
    ),
  );

  Future<AccountProfile> signIn() async {
    final launch = (await profiles.begin(SignInMethod.google))!;
    check(
      await profiles.callback('${launch.browserUrl}&code=local') ==
          SignInResult.committed,
      'sign-in committed',
    );
    return profiles.open(profiles.retainedSession!);
  }

  Future<void> stop() async {
    await profiles.close();
    for (final transport in _transports) {
      transport.close();
    }
    _transports.clear();
  }
}

Future<SyncPhase> sync(AccountProfile profile) async {
  profile.worker!.resume();
  await profile.worker!.settled();
  return profile.worker!.status.phase;
}

Future<List<String>> titles(AccountProfile profile) async =>
    [for (final task in (await profile.tasks.readWorkspace()).tasks) task.title]
      ..sort();

Future<void> main(List<String> args) async {
  if (args.length != 1) throw ArgumentError('Expected a work directory.');
  final read = SyncBuildConfig.read(
    url: env(SyncBuildConfig.urlName),
    key: env(SyncBuildConfig.keyName),
    epoch: env(SyncBuildConfig.epochName),
  );
  final config = read.config;
  if (config == null) throw ArgumentError(read.problem);
  // This writes synthetic tasks, so it only ever talks to the local stack.
  if (config.backend.scheme != 'http' || config.backend.host != '127.0.0.1') {
    throw ArgumentError('Only the local test backend is allowed.');
  }
  final owner = env('DOURSTUFF_SYNC_OWNER');
  Future<Installation> installation(String name) async =>
      Installation(await Directory('${args.single}/$name').create(), config)
        ..start();
  final a = await installation('a'), b = await installation('b');
  try {
    var first = await a.signIn();
    check(
      first.session.owner == owner,
      'profile belongs to the signed-in owner',
    );
    check(await sync(first) == SyncPhase.idle, 'first installation bootstraps');
    await first.tasks.createTask('Synthetic first');
    await first.worker!.settled();
    check(first.worker!.status.phase == SyncPhase.idle, 'save uploads itself');
    check(a.provider.refreshes == 0, 'no refresh while the token is good');

    final second = await b.signIn();
    check(
      await sync(second) == SyncPhase.idle,
      'second installation bootstraps',
    );
    check(
      (await titles(second)).join('|') == 'Synthetic first',
      'second installation shows the first one\'s task',
    );

    // Past the token's life on the first installation's clock: the next
    // request renews it through the real adapter and the server accepts it.
    a.clock.ahead = const Duration(hours: 2);
    await first.tasks.createTask('Synthetic second');
    await first.worker!.settled();
    check(first.worker!.status.phase == SyncPhase.idle, 'syncs after renewal');
    check(a.provider.refreshes == 1, 'exactly one refresh');
    check(a.provider.accessTokens.length == 2, 'a different access token');
    check(await sync(second) == SyncPhase.idle, 'second installation pulls');
    check(
      (await titles(second)).length == 2,
      'task sent after renewal arrived',
    );

    // Restart: the session is kept, the token is not. The profile opens
    // after resuming from the sealed record, with no request to the Auth
    // server, and its first sync renews the token.
    final lease = a.profiles.retainedSession!;
    await a.stop();
    a
      ..clock.ahead = Duration.zero
      ..start();
    var refused = false;
    try {
      await a.profiles.open(lease);
    } on StateError {
      refused = true;
    }
    check(refused, 'a restarted installation cannot open before resuming');
    final before = a.provider.refreshes;
    check(
      await a.profiles.resume(lease) == SignInResult.committed,
      'resume after restart',
    );
    check(a.provider.refreshes == before, 'resuming sends no refresh');
    first = await a.profiles.open(lease);
    check((await titles(first)).length == 2, 'tasks kept across restart');
    await second.tasks.setCompleted(
      (await second.tasks.readWorkspace()).tasks.first.id,
      completed: true,
    );
    await second.worker!.settled();
    check(await sync(first) == SyncPhase.idle, 'restarted installation syncs');
    check(
      a.provider.refreshes == before + 1,
      'the first sync after resuming renewed the token',
    );
    check(
      (await first.tasks.readWorkspace()).tasks
              .where((t) => t.completedAt != null)
              .length ==
          1,
      'completion from the second installation arrived',
    );

    // Sign-out stops sync and closes the profile; signing in again finds
    // the same file. It also ends the session on the Auth server, that
    // session only: the second installation keeps syncing.
    final worker = first.worker!;
    final spent = a.vault.lastRefreshToken;
    check(await a.profiles.signOut(lease.generation), 'signed out');
    check(worker.status.phase == SyncPhase.closed, 'worker closed by sign-out');
    check(a.provider.revocations.length == 1, 'sign-out sent one revocation');
    await a.provider.revocations.single;
    var revoked = false;
    try {
      await SupabaseSignIn(
        config.backend,
        config.publishableKey,
      ).refresh(spent);
    } on StateError {
      revoked = true; // Refused, not unanswered.
    }
    check(revoked, 'the signed-out session cannot be renewed on the server');
    await second.tasks.createTask('Synthetic third');
    await second.worker!.settled();
    check(
      second.worker!.status.phase == SyncPhase.idle,
      'the other installation still syncs after the sign-out',
    );
    var closed = false;
    try {
      await first.tasks.readWorkspace();
    } on Object {
      closed = true;
    }
    check(closed, 'tasks unreadable after sign-out');
    first = await a.signIn();
    check((await titles(first)).length == 2, 'tasks kept through sign-out');
    check(await sync(first) == SyncPhase.idle, 'syncs after signing in again');

    // Signed out straight after a restart, before any renewal: no access
    // token is held, so the cleared refresh token is renewed once in the
    // background and that session ended on the server.
    final unrenewed = a.profiles.retainedSession!;
    await a.stop();
    a.start();
    check(
      await a.profiles.resume(unrenewed) == SignInResult.committed,
      'resume before signing out',
    );
    final renewals = a.provider.refreshes;
    check(await a.profiles.signOut(unrenewed.generation), 'signed out again');
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (a.provider.revocations.length < 2 &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    check(
      a.provider.revocations.length == 2 &&
          a.provider.refreshes == renewals + 1,
      'sign-out without a token renewed once and revoked',
    );
    await a.provider.revocations.last;
    var ended = false;
    try {
      await SupabaseSignIn(
        config.backend,
        config.publishableKey,
      ).refresh(a.provider.lastRenewed!);
    } on StateError {
      ended = true;
    }
    check(ended, 'the renewed session cannot be renewed again on the server');
    stdout.writeln(
      'PASS: two installations signed in to one synthetic account and '
      'converged through the profile manager; '
      '${a.provider.refreshes} refreshes on the first installation, '
      '${a.provider.accessTokens.length} access tokens.',
    );
  } finally {
    try {
      await a.stop();
    } finally {
      await b.stop();
    }
  }
}
