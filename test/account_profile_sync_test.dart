// Sign-in to sync: the access token a sign-in yields, its renewal, and the
// worker and task repository the profile manager binds to the session.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dourstuff/data/local/account_profiles.dart';
import 'package:dourstuff/data/local/sign_in_coordinator.dart';
import 'package:dourstuff/data/sync/account_sync_worker.dart';
import 'package:dourstuff/domain/account_sync_rpc.dart';
import 'package:dourstuff/domain/ports.dart';
import 'package:dourstuff/domain/sign_in.dart';
import 'package:dourstuff/domain/task.dart' show FirstSyncPending;
import 'package:flutter_test/flutter_test.dart';

import 'account_sync_worker_test.dart' show FakeServer, epoch, id;
import 'account_task_repository_test.dart' show until;

final endpoint = Uri.parse('https://backend.invalid');
final redirect = Uri.parse('app.dourstuff.probe://auth/callback');
final x = id(1), y = id(2);

class _Clock implements Clock {
  DateTime time = DateTime.utc(2026, 12, 21);
  @override
  DateTime nowUtc() => time;
}

class _Vault implements CredentialProtection {
  final records = <(String, String)>[];
  var locked = false;
  @override
  Future<Uint8List> seal(String context, String secret) async {
    if (locked) throw StateError('locked');
    records.add((context, secret));
    return Uint8List.fromList([records.length - 1]);
  }

  @override
  Future<String> open(String context, Uint8List ciphertext) async {
    final (binding, secret) = records[ciphertext.single];
    if (binding != context) throw StateError('cannot open');
    return secret;
  }
}

/// Issues numbered synthetic tokens. A refresh token works once, as on the
/// real server.
class _Provider implements SignInProvider {
  @override
  final backend = endpoint;
  var owner = x;
  var issued = 0, refreshes = 0;
  var unanswered = false, refused = false;
  var lifetime = const Duration(hours: 1);
  String? accessOverride;
  final spent = <String>{};
  Completer<void>? hold;

  VerifiedSession _issue() {
    issued++;
    return VerifiedSession(
      backend,
      owner,
      'synthetic-refresh-$issued',
      accessToken: accessOverride ?? 'synthetic-access-$issued',
      accessLifetime: lifetime,
    );
  }

  @override
  Future<PreparedSignIn> prepare(SignInMethod method, Uri target) async =>
      PreparedSignIn(target, 'synthetic-verifier');

  Completer<void>? exchangeHold;

  @override
  Future<VerifiedSession> exchange(String code, String verifier) async {
    await exchangeHold?.future;
    return _issue();
  }

  @override
  Future<VerifiedSession> refresh(String refreshToken) async {
    refreshes++;
    await hold?.future;
    if (unanswered) throw const SignInUnavailable();
    if (refused || !spent.add(refreshToken)) throw StateError('refused');
    return _issue();
  }

  final revoked = <String>[];

  @override
  Future<void> revoke(String accessToken) async => revoked.add(accessToken);
}

/// What the real adapter does with the token source, in front of the
/// in-memory server: no token is a refused session, no answer from the Auth
/// server is an outage, and the server can refuse a token it is shown.
final class _Authenticated implements ClosableSyncTransport {
  _Authenticated(this.server, this.token);
  final FakeServer server;
  final Future<String?> Function() token;
  final used = <String>[];
  final rejected = <String>{};
  var closed = false;
  Object? closeError;

  @override
  void close() {
    closed = true;
    final error = closeError;
    if (error != null) throw error;
  }

  Future<SyncReply<T>> _with<T>(Future<SyncReply<T>> Function() call) async {
    final String? value;
    try {
      value = await token();
    } on SignInUnavailable {
      return const SyncFailure(SyncFailureCode.unavailable);
    }
    if (value == null) {
      return const SyncFailure(SyncFailureCode.authenticationRequired);
    }
    used.add(value);
    if (rejected.contains(value)) {
      return const SyncFailure(SyncFailureCode.authenticationRequired);
    }
    return call();
  }

  @override
  Future<SyncReply<RegisteredDevice>> registerDevice(
    RegisterDeviceRequest request,
  ) => _with(() => server.registerDevice(request));

  @override
  Future<SyncReply<ApplyResult>> apply(ApplyRequest request) =>
      _with(() => server.apply(request));

  @override
  Future<SyncReply<RecoveryPullResult>> pullWithRecovery(PullRequest request) =>
      _with(() => server.pullWithRecovery(request));

  @override
  Future<SyncReply<SnapshotManifest>> beginSnapshotWithRecovery(
    BeginSnapshotRequest request,
  ) => _with(() => server.beginSnapshotWithRecovery(request));

  @override
  Future<SyncReply<RecoverySnapshotPage>> readSnapshotPageWithRecovery(
    SnapshotPageRequest request,
  ) => _with(() => server.readSnapshotPageWithRecovery(request));

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late Directory directory;
  late _Vault vault;
  late _Clock clock;
  late _Provider provider;
  late FakeServer server;
  late AccountProfiles profiles;
  final transports = <_Authenticated>[];
  final closeFailures = <Object>[];

  AccountProfiles start({bool sync = true, Duration? authTimeout}) =>
      AccountProfiles(
        directory,
        provider,
        vault,
        redirect,
        clock: clock,
        authTimeout: authTimeout ?? SignInCoordinator.defaultAuthTimeout,
        onCloseFailure: (error, _) => closeFailures.add(error),
        sync: !sync
            ? null
            : (
                serverEpoch: epoch,
                pollInterval: null,
                transport: (token) {
                  final transport = _Authenticated(server, token);
                  transports.add(transport);
                  return transport;
                },
              ),
      );

  Future<SignedInOwner> signIn([String? owner]) async {
    provider.owner = owner ?? x;
    final launch = (await profiles.begin(
      SignInMethod.google,
      expectedOwner: provider.owner,
    ))!;
    expect(
      await profiles.callback('${launch.browserUrl}&code=synthetic'),
      SignInResult.committed,
    );
    return profiles.retainedSession!;
  }

  Future<SyncPhase> sync(AccountProfile profile) async {
    profile.worker!.resume();
    // The renewal after a refusal resumes from a status listener.
    await Future<void>.delayed(Duration.zero);
    await profile.worker!.settled();
    await Future<void>.delayed(Duration.zero);
    await profile.worker!.settled();
    return profile.worker!.status.phase;
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('profile-sync-');
    vault = _Vault();
    clock = _Clock();
    provider = _Provider();
    // Workers that read the real clock need a server at the real time: its
    // snapshots expire a day after the server's own time.
    server = FakeServer()..now = DateTime.now().toUtc();
    transports.clear();
    closeFailures.clear();
    profiles = start();
  });
  tearDown(() async {
    await profiles.close();
    await directory.delete(recursive: true);
  });

  group('access token', () {
    late SignInCoordinator auth;
    setUp(() async {
      await profiles.close();
      auth = SignInCoordinator.open(
        directory,
        provider,
        vault,
        redirect,
        clock: clock,
      );
    });
    tearDown(() => auth.close());

    Future<SignedInOwner> login() async {
      final launch = (await auth.begin(SignInMethod.google, expectedOwner: x))!;
      expect(
        await auth.callback('${launch.browserUrl}&code=synthetic'),
        SignInResult.committed,
      );
      return auth.retainedSession!;
    }

    test(
      'comes from the exchange and stops a minute before it expires',
      () async {
        final lease = await login();
        expect(auth.accessToken(lease), 'synthetic-access-1');
        expect(
          auth.accessToken((generation: lease.generation, owner: y)),
          isNull,
        );
        clock.time = clock.time.add(const Duration(minutes: 58, seconds: 59));
        expect(auth.accessToken(lease), 'synthetic-access-1');
        clock.time = clock.time.add(const Duration(seconds: 1));
        expect(auth.accessToken(lease), isNull);
        expect(await auth.refresh(lease), SignInResult.committed);
        expect(auth.accessToken(lease), 'synthetic-access-2');
      },
    );

    test('a refresh the Auth server never answers is unanswered after the '
        'bound, and the session is kept', () async {
      final lease = await login();
      auth.close();
      auth = SignInCoordinator.open(
        directory,
        provider,
        vault,
        redirect,
        clock: clock,
        authTimeout: const Duration(milliseconds: 50),
      );
      final late = provider.hold = Completer();
      expect(await auth.refresh(lease), SignInResult.unavailable);
      expect(auth.retainedSession, lease);
      // Still with the server, which may be rotating the token: nothing
      // is sent again until it answers.
      expect(await auth.refresh(lease), SignInResult.unavailable);
      expect(provider.refreshes, 1);
      provider.hold = null;
      late.complete();
      await until(() => auth.accessToken(lease) != null, 'late answer');
      expect(auth.accessToken(lease), 'synthetic-access-2');
      expect(auth.retainedSession, lease);
      expect(await auth.refresh(lease), SignInResult.committed);
      expect(provider.refreshes, 2);
    });

    test('a late "no answer" puts the token back, and closing during a '
        'late refresh keeps it too', () async {
      final lease = await login();
      Future<void> reopen() async {
        auth.close();
        auth = SignInCoordinator.open(
          directory,
          provider,
          vault,
          redirect,
          clock: clock,
          authTimeout: const Duration(milliseconds: 50),
        );
      }

      await reopen();
      final unanswered = provider.hold = Completer();
      expect(await auth.refresh(lease), SignInResult.unavailable);
      provider.unanswered = true;
      unanswered.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      provider
        ..unanswered = false
        ..hold = Completer();
      expect(await auth.refresh(lease), SignInResult.unavailable);
      // Sent: the late answer had put the token back.
      expect(provider.refreshes, 2);
      // Closing loses the answer: the token it was sent with is kept.
      await reopen();
      provider.hold = null;
      expect(auth.retainedSession, lease);
      expect(await auth.refresh(lease), SignInResult.committed);
      expect(provider.refreshes, 3);
    });

    test('a refresh that never settles gives the token back after the '
        'cap', () async {
      final lease = await login();
      auth.close();
      auth = SignInCoordinator.open(
        directory,
        provider,
        vault,
        redirect,
        clock: clock,
        authTimeout: const Duration(milliseconds: 20),
      );
      provider.hold = Completer(); // Never answered.
      expect(await auth.refresh(lease), SignInResult.unavailable);
      expect(await auth.refresh(lease), SignInResult.unavailable);
      expect(provider.refreshes, 1);
      provider.hold = null;
      // Ten times the bound.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(auth.retainedSession, lease);
      expect(await auth.refresh(lease), SignInResult.committed);
      expect(provider.refreshes, 2);
    });

    test('a refresh answered after the cap gave its token back is not '
        'revoked', () async {
      final lease = await login();
      auth.close();
      auth = SignInCoordinator.open(
        directory,
        provider,
        vault,
        redirect,
        clock: clock,
        authTimeout: const Duration(milliseconds: 20),
      );
      final late = provider.hold = Completer();
      expect(await auth.refresh(lease), SignInResult.unavailable);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      // The cap put the token back; now the server answers after all.
      provider.hold = null;
      late.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(auth.retainedSession, lease);
      expect(provider.revoked, isEmpty, reason: 'generation still kept');
    });

    test(
      'a refresh that settles after the cap leaves a newer one alone',
      () async {
        final lease = await login();
        auth.close();
        auth = SignInCoordinator.open(
          directory,
          provider,
          vault,
          redirect,
          clock: clock,
          authTimeout: const Duration(milliseconds: 20),
        );
        final first = provider.hold = Completer();
        expect(await auth.refresh(lease), SignInResult.unavailable);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        // The cap gave the token back; a newer refresh claims it.
        final second = provider.hold = Completer();
        expect(await auth.refresh(lease), SignInResult.unavailable);
        expect(provider.refreshes, 2);
        // The first one now ends without an answer: it must not put its
        // token back over the newer claim.
        provider.unanswered = true;
        first.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(await auth.refresh(lease), SignInResult.unavailable);
        expect(provider.refreshes, 2, reason: 'never sent a third time');
        provider.unanswered = false;
        second.complete();
        await until(() => auth.accessToken(lease) != null, 'newer answer');
        expect(auth.accessToken(lease), 'synthetic-access-2');
      },
    );

    test('an exchange that is never answered needs a new sign-in', () async {
      auth.close();
      auth = SignInCoordinator.open(
        directory,
        provider,
        vault,
        redirect,
        clock: clock,
        authTimeout: const Duration(milliseconds: 50),
      );
      provider.exchangeHold = Completer();
      final launch = (await auth.begin(SignInMethod.google, expectedOwner: x))!;
      expect(
        await auth.callback('${launch.browserUrl}&code=synthetic'),
        SignInResult.reauthenticate,
      );
      expect(auth.retainedSession, isNull);
      expect(auth.pendingGeneration, isNull);
    });

    test('is never written: not in the journal, not sealed', () async {
      provider.accessOverride = 'synthetic-access-marker';
      final lease = await login();
      expect(auth.accessToken(lease), 'synthetic-access-marker');
      expect(
        vault.records.map((r) => r.$2),
        isNot(contains(contains('access'))),
      );
      auth.close();
      for (final file
          in directory.listSync(recursive: true).whereType<File>()) {
        expect(
          String.fromCharCodes(file.readAsBytesSync()),
          isNot(contains('synthetic-access-marker')),
          reason: file.path,
        );
      }
      // A new process has the session but no token until it refreshes.
      auth = SignInCoordinator.open(
        directory,
        provider,
        vault,
        redirect,
        clock: clock,
      );
      final retained = auth.retainedSession!;
      expect(retained, lease);
      expect(auth.accessToken(retained), isNull);
      provider.accessOverride = null;
      expect(await auth.refresh(retained), SignInResult.committed);
      expect(auth.accessToken(retained), 'synthetic-access-2');
    });

    test('ends with sign-out and with a new sign-in', () async {
      final lease = await login();
      expect(auth.signOut(lease.generation), isTrue);
      expect(auth.accessToken(lease), isNull);
      final next = await login();
      await auth.begin(SignInMethod.google);
      expect(auth.accessToken(next), isNull);
    });

    test('a session without an access token is not accepted', () async {
      provider.accessOverride = '';
      final launch = (await auth.begin(SignInMethod.google, expectedOwner: x))!;
      expect(
        await auth.callback('${launch.browserUrl}&code=synthetic'),
        SignInResult.reauthenticate,
      );
      expect(auth.retainedSession, isNull);
      // Nor one too short-lived to ever be handed out.
      provider
        ..accessOverride = null
        ..lifetime = SignInCoordinator.accessMargin;
      final again = (await auth.begin(SignInMethod.google, expectedOwner: x))!;
      expect(
        await auth.callback('${again.browserUrl}&code=synthetic'),
        SignInResult.reauthenticate,
      );
    });

    test(
      'a refresh with no answer keeps the session for another try',
      () async {
        final lease = await login();
        provider.unanswered = true;
        expect(await auth.refresh(lease), SignInResult.unavailable);
        expect(auth.retainedSession, lease);
        expect(auth.authorizes(lease), isTrue);
        expect(auth.accessToken(lease), 'synthetic-access-1');
        // Also across a restart, where nothing is in memory.
        auth.close();
        auth = SignInCoordinator.open(
          directory,
          provider,
          vault,
          redirect,
          clock: clock,
        );
        expect(await auth.refresh(lease), SignInResult.unavailable);
        expect(auth.authorizes(lease), isFalse);
        provider.unanswered = false;
        expect(await auth.refresh(lease), SignInResult.committed);
        expect(auth.authorizes(lease), isTrue);
        expect(provider.spent, {'synthetic-refresh-1'});
      },
    );

    test(
      'a refused refresh forgets the token and cannot be repeated',
      () async {
        final lease = await login();
        provider.refused = true;
        expect(await auth.refresh(lease), SignInResult.reauthenticate);
        expect(auth.accessToken(lease), isNull);
        provider.refused = false;
        expect(await auth.refresh(lease), SignInResult.ignored);
      },
    );
  });

  group('signed-in profile', () {
    test('syncs with the session token and uploads a saved task', () async {
      final profile = await profiles.open(await signIn());
      expect(profile.worker!.status.phase, SyncPhase.idle);
      expect(server.calls, isEmpty, reason: 'nothing is sent before resume');
      expect(await sync(profile), SyncPhase.idle);
      await profile.tasks.createTask('Synthetic task');
      await until(() => server.receipts.length == 1, 'saved task uploaded');
      await profile.worker!.settled();
      expect(transports.single.used.toSet(), {'synthetic-access-1'});
      expect(provider.refreshes, 0);
      expect(
        (await profile.tasks.readWorkspace()).tasks.single.title,
        'Synthetic task',
      );
    });

    test(
      'without sync configuration there is no worker, and tasks wait',
      () async {
        await profiles.close();
        profiles = start(sync: false);
        final profile = await profiles.open(await signIn());
        expect(profile.worker, isNull);
        // No server snapshot was ever installed, so no command is accepted.
        await expectLater(
          profile.tasks.createTask('Synthetic'),
          throwsA(isA<FirstSyncPending>()),
        );
      },
    );

    test('one refresh serves the worker, a second request and an explicit '
        'refresh', () async {
      final lease = await signIn();
      final profile = await profiles.open(lease);
      expect(await sync(profile), SyncPhase.idle);
      clock.time = clock.time.add(const Duration(hours: 2));
      provider.hold = Completer();
      await profile.tasks.createTask('After expiry');
      final pass = sync(profile);
      await until(() => provider.refreshes == 1, 'renewal started');
      // While it is in flight: another request for the token, and the app
      // refreshing on its own account.
      final second = transports.single.token();
      final explicit = profiles.refresh(lease);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      provider.hold!.complete();
      expect(await explicit, SignInResult.committed);
      expect(await second, 'synthetic-access-2');
      expect(await pass, SyncPhase.idle);
      await until(() => server.receipts.length == 1, 'uploaded with new token');
      expect(provider.refreshes, 1);
      expect(transports.single.used.last, 'synthetic-access-2');
      expect(profiles.retainedSession, lease);
    });

    test('closing during an unanswered renewal keeps the session', () async {
      final lease = await signIn();
      final profile = await profiles.open(lease);
      expect(await sync(profile), SyncPhase.idle);
      clock.time = clock.time.add(const Duration(hours: 2));
      provider
        ..hold = Completer()
        ..unanswered = true;
      profile.worker!.resume();
      await until(() => provider.refreshes == 1, 'renewal started');
      final closing = profiles.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      provider.hold!.complete();
      await closing;
      provider
        ..hold = null
        ..unanswered = false;
      profiles = start();
      expect(profiles.retainedSession, lease);
      expect(await profiles.refresh(lease), SignInResult.committed);
      expect(await sync(await profiles.open(lease)), SyncPhase.idle);
    });

    test('while a renewal is past the bound, sync is offline, not signed '
        'out', () async {
      await profiles.close();
      profiles = start(authTimeout: const Duration(milliseconds: 50));
      final lease = await signIn();
      final profile = await profiles.open(lease);
      expect(await sync(profile), SyncPhase.idle);
      clock.time = clock.time.add(const Duration(hours: 2));
      final late = provider.hold = Completer();
      await profile.tasks.createTask('During a late renewal');
      expect(await sync(profile), SyncPhase.retrying);
      // A second request for a token is not a second renewal.
      await expectLater(
        transports.single.token(),
        throwsA(isA<SignInUnavailable>()),
      );
      expect(provider.refreshes, 1);
      expect(profiles.retainedSession, lease);
      provider.hold = null;
      late.complete();
      await until(
        () => transports.single.used.contains('synthetic-access-2'),
        'synced with the late token',
      );
      await until(() => server.receipts.length == 1, 'uploaded');
      expect(provider.refreshes, 1);
    });

    test('closing waits for a stalled renewal no longer than the Auth '
        'request bound', () async {
      await profiles.close();
      profiles = start(authTimeout: const Duration(milliseconds: 100));
      final lease = await signIn();
      final profile = await profiles.open(lease);
      expect(await sync(profile), SyncPhase.idle);
      clock.time = clock.time.add(const Duration(hours: 2));
      provider.hold = Completer(); // Never answered.
      profile.worker!.resume();
      await until(() => provider.refreshes == 1, 'renewal started');
      await profiles.close().timeout(const Duration(seconds: 5));
      expect(transports.single.closed, isTrue);
      provider.hold = null;
      profiles = start();
      expect(profiles.retainedSession, lease);
      expect(await profiles.refresh(lease), SignInResult.committed);
    });

    test('sign-out during a renewal closes the profile without waiting for '
        'the Auth server', () async {
      final lease = await signIn();
      final profile = await profiles.open(lease);
      expect(await sync(profile), SyncPhase.idle);
      clock.time = clock.time.add(const Duration(hours: 2));
      provider.hold = Completer();
      profile.worker!.resume();
      await until(() => provider.refreshes == 1, 'renewal started');
      expect(
        await profiles
            .signOut(lease.generation)
            .timeout(const Duration(seconds: 5)),
        isTrue,
      );
      expect(profile.worker!.status.phase, SyncPhase.closed);
      expect(transports.single.closed, isTrue);
      await expectLater(profile.tasks.readWorkspace(), throwsA(anything));
      // The renewal answers after the sign-out: nothing is kept from it.
      provider.hold!.complete();
      await until(() => provider.issued == 2, 'renewal answered');
      await Future<void>.delayed(Duration.zero);
      expect(profiles.retainedSession, isNull);
      expect(await profiles.refresh(lease), SignInResult.ignored);
      await expectLater(profiles.open(lease), throwsStateError);
    });

    test('a new sign-in during a renewal starts at once and the late renewal '
        'is ignored', () async {
      final lease = await signIn();
      final profile = await profiles.open(lease);
      expect(await sync(profile), SyncPhase.idle);
      clock.time = clock.time.add(const Duration(hours: 2));
      provider.hold = Completer();
      profile.worker!.resume();
      await until(() => provider.refreshes == 1, 'renewal started');
      final launch = (await profiles
          .begin(SignInMethod.google, expectedOwner: x)
          .timeout(const Duration(seconds: 5)))!;
      expect(profile.worker!.status.phase, SyncPhase.closed);
      expect(transports.single.closed, isTrue);
      final hold = provider.hold!;
      provider.hold = null;
      hold.complete();
      await until(() => provider.issued == 2, 'late renewal answered');
      await Future<void>.delayed(Duration.zero);
      expect(profiles.retainedSession, isNull);
      expect(profiles.pendingGeneration, launch.generation);
      expect(
        await profiles.callback('${launch.browserUrl}&code=synthetic'),
        SignInResult.committed,
      );
      final next = profiles.retainedSession!;
      expect(next.generation, launch.generation);
      expect(await sync(await profiles.open(next)), SyncPhase.idle);
      expect(transports.last.used.toSet(), {'synthetic-access-3'});
    });

    test('a session replaced by another process closes the profile at the '
        'worker\'s next request', () async {
      final lease = await signIn();
      final profile = await profiles.open(lease);
      expect(await sync(profile), SyncPhase.idle);
      final other = SignInCoordinator.open(
        directory,
        provider,
        vault,
        redirect,
        clock: clock,
      );
      addTearDown(other.close);
      await other.begin(SignInMethod.google);
      final calls = server.calls.length;
      profile.worker!.resume();
      await until(
        () => profile.worker!.status.phase == SyncPhase.closed,
        'worker closed',
      );
      expect(server.calls, hasLength(calls));
      expect(provider.refreshes, 0);
      await expectLater(profile.tasks.readWorkspace(), throwsA(anything));
    });

    test('a token that cannot be stored ends the session and closes the '
        'profile', () async {
      final lease = await signIn();
      final profile = await profiles.open(lease);
      expect(await sync(profile), SyncPhase.idle);
      clock.time = clock.time.add(const Duration(hours: 2));
      vault.locked = true;
      profile.worker!.resume();
      await until(
        () => profile.worker!.status.phase == SyncPhase.closed,
        'worker closed',
      );
      expect(profiles.retainedSession, isNull);
    });

    test('offline when the token runs out: retries, session kept', () async {
      final lease = await signIn();
      final profile = await profiles.open(lease);
      expect(await sync(profile), SyncPhase.idle);
      clock.time = clock.time.add(const Duration(hours: 2));
      provider.unanswered = true;
      await profile.tasks.createTask('Saved offline');
      await until(
        () => profile.worker!.status.phase == SyncPhase.retrying,
        'worker retrying',
      );
      profile.worker!.suspend();
      await profile.worker!.settled();
      expect(server.receipts, isEmpty);
      expect((await profile.tasks.readWorkspace()).tasks, hasLength(1));
      provider.unanswered = false;
      expect(await sync(profile), SyncPhase.idle);
      expect(server.receipts, hasLength(1));
      expect(profiles.retainedSession, lease);
    });

    test('opened without the Auth server at start: tasks are saved, sync '
        'retries, then renews and uploads', () async {
      final lease = await signIn();
      expect(await sync(await profiles.open(lease)), SyncPhase.idle);
      await profiles.close();
      profiles = start();
      provider.unanswered = true;
      final refreshes = provider.refreshes;
      expect(await profiles.resume(lease), SignInResult.committed);
      expect(provider.refreshes, refreshes, reason: 'nothing is sent');
      final profile = await profiles.open(lease);
      await profile.tasks.createTask('Saved offline at start');
      profile.worker!.resume();
      await until(
        () => profile.worker!.status.phase == SyncPhase.retrying,
        'worker retrying',
      );
      profile.worker!.suspend();
      await profile.worker!.settled();
      expect(server.receipts, isEmpty);
      expect(profiles.retainedSession, lease);
      provider.unanswered = false;
      expect(await sync(profile), SyncPhase.idle);
      expect(server.receipts, hasLength(1));
      expect(transports.last.used, contains('synthetic-access-2'));
    });

    test('opened without the Auth server at start and then refused: stays '
        'open for local work and asks for sign-in', () async {
      final lease = await signIn();
      expect(await sync(await profiles.open(lease)), SyncPhase.idle);
      await profiles.close();
      profiles = start();
      expect(await profiles.resume(lease), SignInResult.committed);
      final profile = await profiles.open(lease);
      provider.refused = true;
      expect(await sync(profile), SyncPhase.signInRequired);
      await profile.tasks.createTask('Kept on this device');
      expect((await profile.tasks.readWorkspace()).tasks, hasLength(1));
      expect(server.receipts, isEmpty);
    });

    test('a refused renewal asks for sign-in and keeps local work', () async {
      final lease = await signIn();
      final profile = await profiles.open(lease);
      expect(await sync(profile), SyncPhase.idle);
      clock.time = clock.time.add(const Duration(hours: 2));
      provider.refused = true;
      expect(await sync(profile), SyncPhase.signInRequired);
      expect(provider.refreshes, 1);
      // Asking again does not spend another request: nothing to renew with.
      expect(await sync(profile), SyncPhase.signInRequired);
      expect(provider.refreshes, 1);
      await profile.tasks.createTask('Kept on this device');
      expect((await profile.tasks.readWorkspace()).tasks, hasLength(1));
      expect(server.receipts, isEmpty);

      // Signing in again as the same account uploads it.
      provider.refused = false;
      final again = await profiles.open(await signIn());
      expect(profile.worker!.status.phase, SyncPhase.closed);
      expect(await sync(again), SyncPhase.idle);
      expect(server.receipts, hasLength(1));
    });

    test('a token the server refuses early is renewed once', () async {
      final profile = await profiles.open(await signIn());
      final transport = transports.single;
      transport.rejected.add('synthetic-access-1');
      expect(await sync(profile), SyncPhase.idle);
      expect(provider.refreshes, 1);
      expect(transport.used, contains('synthetic-access-2'));

      // Refused again straight after a renewal: wait for the user.
      transport.rejected.addAll({'synthetic-access-2', 'synthetic-access-3'});
      expect(await sync(profile), SyncPhase.signInRequired);
      expect(provider.refreshes, 2);
      expect(await sync(profile), SyncPhase.signInRequired);
      expect(provider.refreshes, 2);
    });

    test('sign-out closes the worker and the task repository', () async {
      final lease = await signIn();
      final profile = await profiles.open(lease);
      expect(await sync(profile), SyncPhase.idle);
      await profile.tasks.createTask('Before sign-out');
      await until(() => server.receipts.length == 1, 'uploaded');
      expect(await profiles.signOut(lease.generation), isTrue);
      expect(profile.worker!.status.phase, SyncPhase.closed);
      await expectLater(profile.tasks.readWorkspace(), throwsA(anything));
      await expectLater(profile.tasks.createTask('After'), throwsA(anything));
      final calls = server.calls.length;
      profile.worker!.resume();
      await profile.worker!.settled();
      expect(server.calls, hasLength(calls));
    });

    test('a failure closing the old profile does not fail the sign-out that '
        'already happened', () async {
      final lease = await signIn();
      final profile = await profiles.open(lease);
      expect(await sync(profile), SyncPhase.idle);
      transports.single.closeError = StateError('synthetic close failure');
      expect(await profiles.signOut(lease.generation), isTrue);
      expect(closeFailures, [isA<StateError>()]);
      expect(profiles.retainedSession, isNull);
      // The rest of the profile was still closed.
      expect(profile.worker!.status.phase, SyncPhase.closed);
      await expectLater(profile.tasks.readWorkspace(), throwsA(anything));
      await expectLater(profile.checkpoint(), throwsStateError);
      // And the next sign-in opens the same file again.
      final next = await profiles.open(await signIn());
      expect(await next.checkpoint(), isNotNull);
    });

    test('another account gets its own worker, token and file', () async {
      final first = await profiles.open(await signIn(x));
      expect(await sync(first), SyncPhase.idle);
      await first.tasks.createTask('Belongs to the first account');
      await until(() => server.receipts.length == 1, 'uploaded');
      await first.worker!.settled();

      server = FakeServer()..now = DateTime.now().toUtc();
      final second = await profiles.open(await signIn(y));
      expect(first.worker!.status.phase, SyncPhase.closed);
      expect(await sync(second), SyncPhase.idle);
      expect((await second.tasks.readWorkspace()).tasks, isEmpty);
      expect(transports, hasLength(2));
      expect(transports.last.used.toSet(), {'synthetic-access-2'});
      expect(transports.first.used.toSet(), {'synthetic-access-1'});
    });
  });
}
