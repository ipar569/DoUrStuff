import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dourstuff/data/auth/supabase_sign_in.dart';
import 'package:dourstuff/data/local/account_profiles.dart';
import 'package:dourstuff/data/local/account_store.dart';
import 'package:dourstuff/data/local/database.dart';
import 'package:dourstuff/data/local/sign_in_coordinator.dart';
import 'package:dourstuff/domain/ports.dart';
import 'package:dourstuff/domain/sign_in.dart';
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import 'account_commands_test.dart' show createFields;
import 'account_store_test.dart' show id, now, manifest, page, task;
import 'generated/schema.dart';

final endpoint = Uri.parse('https://backend.invalid');
final redirect = Uri.parse('app.dourstuff.probe://auth/callback');
final x = id(1), y = id(2);

class _Clock implements Clock {
  DateTime time = now;
  @override
  DateTime nowUtc() => time;
}

// Opaque test handles stand in for native authenticated ciphertext.
class _Vault implements CredentialProtection {
  final records = <(String, String)>[];
  Future<void> Function(String)? beforeSeal;
  bool locked = false;
  @override
  Future<Uint8List> seal(String context, String secret) async {
    await beforeSeal?.call(secret);
    if (locked) throw StateError('locked');
    records.add((context, secret));
    return Uint8List.fromList([records.length - 1]);
  }

  Completer<void>? openHold;
  @override
  Future<String> open(String context, Uint8List ciphertext) async {
    await openHold?.future;
    final (binding, secret) = records[ciphertext.single];
    if (locked || binding != context) throw StateError('cannot open');
    return secret;
  }
}

class _Provider implements SignInProvider {
  _Provider([Uri? origin])
    : backend = origin ?? endpoint,
      issuer = origin ?? endpoint;
  @override
  final Uri backend;
  int calls = 0;
  String owner = x;
  String? returnedOwner;
  Uri issuer;
  bool offline = false;
  bool unanswered = false;
  Duration lifetime = const Duration(hours: 1);
  Completer<void>? started;
  Completer<void>? release;
  bool prepareFails = false;

  @override
  Future<PreparedSignIn> prepare(SignInMethod method, Uri target) async {
    if (prepareFails) throw const SocketException('offline');
    return PreparedSignIn(target, 'synthetic-verifier');
  }

  Future<VerifiedSession> _reply() async {
    calls++;
    final response = VerifiedSession(
      issuer,
      returnedOwner ?? owner,
      'synthetic-refresh-$owner',
      accessToken: 'synthetic-access-$calls',
      accessLifetime: lifetime,
    );
    started?.complete();
    final gate = release;
    started = release = null;
    await gate?.future;
    return response;
  }

  @override
  Future<VerifiedSession> exchange(String code, String verifier) {
    expect(verifier, 'synthetic-verifier');
    return _reply();
  }

  @override
  Future<VerifiedSession> refresh(String refreshToken) {
    expect(refreshToken, 'synthetic-refresh-$owner');
    if (offline) throw const SocketException('offline');
    if (unanswered) throw const SignInUnavailable();
    return _reply();
  }

  final revoked = <String>[];
  Completer<void>? revokeHold;
  bool revokeFails = false;

  @override
  Future<void> revoke(String accessToken) async {
    revoked.add(accessToken);
    await revokeHold?.future;
    if (revokeFails) throw const SocketException('offline');
  }
}

void main() {
  late Directory directory;
  late _Vault vault;
  late _Clock clock;
  late _Provider provider;
  late SignInCoordinator auth;
  SignInCoordinator reopen() => SignInCoordinator.open(
    directory,
    provider,
    vault,
    redirect,
    clock: clock,
  );
  String callback(SignInLaunch launch) => '${launch.browserUrl}&code=synthetic';
  Future<SignInLaunch> begin([String? owner]) async =>
      (await auth.begin(SignInMethod.google, expectedOwner: owner))!;
  Future<SignedInOwner> login(String owner) async {
    provider.owner = owner;
    final launch = await begin(owner);
    expect(await auth.callback(callback(launch)), SignInResult.committed);
    return auth.retainedSession!;
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('sign-in-');
    vault = _Vault();
    clock = _Clock();
    provider = _Provider();
    auth = reopen();
  });
  tearDown(() async {
    auth.close();
    await directory.delete(recursive: true);
  });

  group('authenticated profiles', () {
    late AccountProfiles profiles;
    AccountProfiles start() =>
        AccountProfiles(directory, provider, vault, redirect);
    setUp(() {
      profiles = start();
    });
    tearDown(() => profiles.close());

    Future<SignedInOwner> authenticate(String owner) async {
      provider.owner = owner;
      final launch = (await profiles.begin(
        SignInMethod.google,
        expectedOwner: owner,
      ))!;
      expect(await profiles.callback(callback(launch)), SignInResult.committed);
      return profiles.retainedSession!;
    }

    File file(String owner) {
      final profile = AccountStore.profileId(owner, backend: provider.backend);
      return File.fromUri(
        directory.uri.resolve('profiles/$profile/tasks.sqlite'),
      );
    }

    Future<void> bootstrap(AccountProfile profile) async {
      final m = manifest(count: 0);
      await profile.beginSnapshot(m, now);
      await profile.stagePage(page(m, records: []), now);
      await profile.installSnapshot(now);
    }

    Future<String> create(AccountProfile profile) async =>
        (await profile.commitCommand(
          operationId: id(10),
          entity: task,
          command: 'task.create',
          patches: createFields(),
          occurredAtUtc: now,
        )).payloadIdentity;

    test(
      'retained metadata cannot open a file until this instance refreshes',
      () async {
        final lease = await authenticate(x);
        await profiles.close();
        profiles = start();
        expect(profiles.retainedSession, lease);
        await expectLater(profiles.open(lease), throwsStateError);
        expect(file(x).existsSync(), isFalse);
        expect(await profiles.refresh(lease), SignInResult.committed);
        final first = await profiles.open(lease);
        expect(await profiles.open(lease), same(first));
        await bootstrap(first);
        final original = await create(first);
        await profiles.close();
        await expectLater(first.projection(task), throwsStateError);
        profiles = start();
        await expectLater(profiles.open(lease), throwsStateError);
        expect(await profiles.refresh(lease), SignInResult.committed);
        final reopened = await profiles.open(lease);
        expect(await create(reopened), original);
        expect((await reopened.projection(task)).proposals, hasLength(1));
      },
    );

    test(
      'switch, stale queued work, guest isolation and retained X edits',
      () async {
        final guest = File.fromUri(
          directory.uri.resolve('profiles/guest/tasks.sqlite'),
        );
        await guest.create(recursive: true);
        final db = AppDatabase.file(guest);
        await db.initializeProfile('guest');
        await db.close();
        final before = await guest.readAsBytes();
        final lease = await authenticate(x);
        final first = await profiles.open(lease);
        await bootstrap(first);
        final original = await create(first);
        final delayed = first.projection(task);
        final switching = authenticate(y);
        await expectLater(delayed, throwsStateError);
        final other = await switching;
        final second = await profiles.open(other);
        expect(await second.checkpoint(), isNull);
        expect((await second.projection(task)).proposals, isEmpty);
        await expectLater(create(first), throwsStateError);
        await expectLater(profiles.open(lease), throwsStateError);
        expect(await profiles.signOut(lease.generation), isFalse);
        expect(await profiles.signOut(other.generation), isTrue);
        await expectLater(second.checkpoint(), throwsStateError);
        final returned = await profiles.open(await authenticate(x));
        final pending = (await returned.projection(task)).proposals.single;
        expect(pending.operation.payloadIdentity, original);
        expect(pending.transportState, 'pending');
        expect(await guest.readAsBytes(), before);
      },
    );

    test(
      'failed refresh permits only existing offline work until sign-out',
      () async {
        final lease = await authenticate(x);
        final profile = await profiles.open(lease);
        await bootstrap(profile);
        provider.offline = true;
        expect(await profiles.refresh(lease), SignInResult.reauthenticate);
        expect(profiles.retainedSession, isNull);
        await expectLater(profiles.open(lease), throwsStateError);
        await expectLater(bootstrap(profile), throwsStateError);
        final pending = await create(profile);
        expect(await profiles.signOut(lease.generation), isTrue);
        await expectLater(profile.projection(task), throwsStateError);
        provider.offline = false;
        final next = await profiles.open(await authenticate(x));
        expect(await create(next), pending);
      },
    );

    test('cross-connection sign-out and same-owner replacement revoke old authority', () async {
      final lease = await authenticate(x);
      final first = await profiles.open(lease);
      expect(auth.signOut(lease.generation), isTrue);
      await expectLater(first.checkpoint(), throwsStateError);
      final replacement = await login(x);
      await expectLater(profiles.open(replacement), throwsStateError);
      await expectLater(first.checkpoint(), throwsStateError);
      expect(await profiles.refresh(replacement), SignInResult.committed);
      final next = await profiles.open(replacement);
      expect(await next.checkpoint(), isNull);
      await expectLater(first.checkpoint(), throwsStateError);
    });

    test('late disposal cannot invalidate a newer store generation', () async {
      final lease = await authenticate(x);
      final first = await profiles.open(lease);
      await bootstrap(first);
      final second = start();
      addTearDown(second.close);
      expect(await second.refresh(lease), SignInResult.committed);
      final next = await second.open(lease);
      await expectLater(first.checkpoint(), throwsStateError);
      await expectLater(profiles.open(lease), throwsStateError);
      await profiles.close();
      expect((await next.checkpoint())?.revision, 5);
      await create(next);
    });

    final rejectedInSetup = throwsA(
      isA<DriftRemoteException>().having(
        (e) => e.toString(),
        'identity check',
        anyOf(
          contains('Unidentified profile database.'),
          contains('Database belongs to a different profile.'),
          contains('Account profile owner mismatch.'),
        ),
      ),
    );

    for (final version in [0, 1, 2]) {
      test('reject foreign v$version before backup or migration', () async {
        final lease = await authenticate(x);
        final target = file(x);
        await target.parent.create(recursive: true);
        if (version == 0) {
          await target.create();
        } else {
          final fixture = await SchemaVerifier(GeneratedHelper())
              .schemaAt(version);
          final raw = fixture.rawDatabase;
          try {
            raw.execute(
              "INSERT INTO profile_metadata VALUES(1,'guest','lineage','epoch',1)",
            );
            if (version == 2) {
              raw.execute('UPDATE profile_metadata SET profile_id=?', [
                AccountStore.profileId(x, backend: endpoint),
              ]);
              raw.execute(
                'INSERT INTO account_state(singleton,owner_id,generation) VALUES(1,?,1)',
                [y],
              );
            }
            raw.execute(
              "INSERT INTO tasks (id,title,created_at,updated_at) VALUES ('fixture','Retained task',1,1)",
            );
            raw.execute('VACUUM INTO ?', [target.path]);
          } finally {
            raw.close();
          }
        }
        final original = await target.readAsBytes();
        await expectLater(profiles.open(lease), rejectedInSetup);
        expect(await target.readAsBytes(), original);
        expect(target.parent.listSync().map((e) => e.path), [target.path]);
        if (version != 0) {
          final retained = sqlite3.open(target.path);
          try {
            expect(retained.userVersion, version);
            expect(
              retained.select('SELECT id FROM tasks').single['id'],
              'fixture',
            );
          } finally {
            retained.close();
          }
        }
      });
    }

    test(
      'an existing file with no identity cannot become an account',
      () async {
        final lease = await authenticate(x);
        await file(x).parent.create(recursive: true);
        final unbound = AppDatabase.file(file(x));
        await unbound.customSelect('SELECT * FROM profile_metadata').get();
        await unbound.close();
        await expectLater(profiles.open(lease), rejectedInSetup);
        final db = sqlite3.open(file(x).path);
        try {
          expect(db.select('SELECT * FROM profile_metadata'), isEmpty);
          expect(db.select('SELECT * FROM account_state'), isEmpty);
        } finally {
          db.close();
        }
      },
    );

    test('a failed start reports its own error', () async {
      final first = await profiles.open(await authenticate(x));
      provider.prepareFails = true;
      await expectLater(
        profiles.begin(SignInMethod.google, expectedOwner: y),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Could not prepare secure sign-in.',
          ),
        ),
      );
      // The previous profile was still given up.
      await expectLater(first.checkpoint(), throwsStateError);
      expect(profiles.pendingGeneration, isNull);
    });

    test(
      'calls after close are refused without reaching the journal',
      () async {
        final lease = await authenticate(x);
        await profiles.open(lease);
        final closing = profiles.close();
        expect(profiles.close(), same(closing));
        await closing;
        expect(profiles.retainedSession, isNull);
        expect(profiles.pendingGeneration, isNull);
        await expectLater(
          profiles.begin(SignInMethod.google),
          throwsStateError,
        );
        expect(() => profiles.cancel(lease.generation), throwsStateError);
        await expectLater(profiles.callback('synthetic'), throwsStateError);
        await expectLater(profiles.refresh(lease), throwsStateError);
        await expectLater(profiles.signOut(lease.generation), throwsStateError);
        await expectLater(profiles.open(lease), throwsStateError);
        // The session is kept for the next instance.
        profiles = start();
        expect(profiles.retainedSession, lease);
      },
    );

    test(
      'an interrupted first open leaves nothing that blocks the next',
      () async {
        final lease = await authenticate(x);
        final target = file(x);
        await target.parent.create(recursive: true);
        // What an interruption leaves: a staging file with tables but no
        // identity, and its log.
        final staging = File('${target.path}.new');
        final partial = AppDatabase.file(staging);
        await partial.customSelect('SELECT * FROM profile_metadata').get();
        await partial.close();
        await File('${staging.path}-wal').writeAsString('partial');
        expect(target.existsSync(), isFalse);
        final profile = await profiles.open(lease);
        await bootstrap(profile);
        await create(profile);
        expect(staging.existsSync(), isFalse);
        expect(File('${staging.path}-wal').existsSync(), isFalse);
        await profiles.close();
        profiles = start();
        expect(await profiles.refresh(lease), SignInResult.committed);
        final reopened = await profiles.open(lease);
        expect((await reopened.projection(task)).proposals, hasLength(1));
      },
    );

    test('a log left without its database is kept, not applied', () async {
      final lease = await authenticate(x);
      final target = file(x);
      await target.parent.create(recursive: true);
      final log = File('${target.path}-wal');
      await log.writeAsString('stale');
      await expectLater(profiles.open(lease), throwsStateError);
      expect(target.existsSync(), isFalse);
      expect(await log.readAsString(), 'stale');
    });

    test('a newer-schema file is refused and kept as it was', () async {
      final lease = await authenticate(x);
      final target = file(x);
      await target.parent.create(recursive: true);
      final created = AppDatabase.file(target);
      await created.initializeProfile(
        AccountStore.profileId(x, backend: endpoint),
      );
      await created.close();
      final raw = sqlite3.open(target.path);
      try {
        raw.userVersion = localSchemaVersion + 1;
      } finally {
        raw.close();
      }
      final original = await target.readAsBytes();
      await expectLater(
        profiles.open(lease),
        throwsA(
          isA<DriftRemoteException>().having(
            (e) => e.toString(),
            'reason',
            contains('This database needs a newer DoUrStuff version.'),
          ),
        ),
      );
      expect(await target.readAsBytes(), original);
      // No migration backup either.
      expect(target.parent.listSync().map((e) => e.path), [target.path]);
    });

    test(
      'a matching profile with an empty account state is adopted as new',
      () async {
        final lease = await authenticate(x);
        final target = file(x);
        await target.parent.create(recursive: true);
        final created = AppDatabase.file(target);
        await created.initializeProfile(
          AccountStore.profileId(x, backend: endpoint),
        );
        await created.close();
        final profile = await profiles.open(lease);
        expect(await profile.checkpoint(), isNull);
        await bootstrap(profile);
        await create(profile);
        final db = sqlite3.open(target.path);
        try {
          expect(
            db.select('SELECT owner_id FROM account_state').single['owner_id'],
            x,
          );
        } finally {
          db.close();
        }
      },
    );

    test(
      'sign-out during open and cancellation never publish a stale handle',
      () async {
        final lease = await authenticate(x);
        final pending = profiles.open(lease);
        final out = profiles.signOut(lease.generation);
        await expectLater(pending, throwsStateError);
        expect(await out, isTrue);
        final next = (await profiles.begin(
          SignInMethod.google,
          expectedOwner: y,
        ))!;
        expect(profiles.cancel(next.generation), isTrue);
        expect(await profiles.callback(callback(next)), SignInResult.ignored);
        expect(profiles.retainedSession, isNull);
        expect(file(y).existsSync(), isFalse);
      },
    );

    test(
      'copied owner and backend files are rejected without reassignment',
      () async {
        final lease = await authenticate(x);
        final first = await profiles.open(lease);
        await bootstrap(first);
        await create(first);
        await profiles.signOut(lease.generation);
        final original = file(x);
        final other = await authenticate(y);
        final wrongOwner = file(y);
        await wrongOwner.parent.create(recursive: true);
        await original.copy(wrongOwner.path);
        await expectLater(profiles.open(other), rejectedInSetup);
        await profiles.close();
        final otherDir = await directory.createTemp('other-');
        provider = _Provider(Uri.parse('https://other.invalid'));
        profiles = AccountProfiles(otherDir, provider, vault, redirect);
        final foreign = await authenticate(x);
        final path = AccountStore.profileId(x, backend: provider.backend);
        final copy = File.fromUri(
          otherDir.uri.resolve('profiles/$path/tasks.sqlite'),
        );
        await copy.parent.create(recursive: true);
        await original.copy(copy.path);
        await expectLater(profiles.open(foreign), rejectedInSetup);
        for (final f in [copy, wrongOwner]) {
          final db = sqlite3.open(f.path);
          try {
            expect(
              db
                  .select('SELECT profile_id FROM profile_metadata')
                  .single['profile_id'],
              AccountStore.profileId(x, backend: endpoint),
            );
            expect(db.select('SELECT * FROM account_operations'), hasLength(1));
          } finally {
            db.close();
          }
        }
      },
    );
  });

  test(
    'SDK request names the method, correlated redirect and S256 challenge',
    () async {
      for (final (method, provider) in [
        (SignInMethod.google, 'google'),
        (SignInMethod.github, 'github'),
      ]) {
        final sdk = SupabaseSignIn(endpoint, 'synthetic-public-key');
        final target = redirect.replace(queryParameters: {'attempt': id(7)});
        final result = await sdk.prepare(method, target);
        final params = result.browserUrl.queryParameters;
        expect(result.browserUrl.origin, endpoint.origin);
        expect(result.browserUrl.path, '/auth/v1/authorize');
        expect(params['provider'], provider);
        expect(params['prompt'], 'select_account');
        expect(params['redirect_to'], target.toString());
        expect(params['code_challenge_method'], 's256');
        expect(params['code_challenge'], hasLength(43));
        expect(result.browserUrl.toString().contains(result.verifier), isFalse);
      }
    },
  );

  test(
    'SDK revocation ends only this session, with its access token',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final seen = <(String, String, String?, String?)>[];
      server.listen((request) async {
        await request.drain<void>();
        seen.add((
          request.method,
          request.uri.toString(),
          request.headers.value('authorization'),
          request.headers.value('apikey'),
        ));
        request.response.statusCode = 204;
        await request.response.close();
      });
      final sdk = SupabaseSignIn(
        Uri.parse('http://127.0.0.1:${server.port}'),
        'synthetic-key',
      );
      await sdk.revoke('synthetic-access');
      expect(seen, [
        (
          'POST',
          '/auth/v1/logout?scope=local',
          'Bearer synthetic-access',
          'synthetic-key',
        ),
      ]);
    },
  );

  test('SDK refresh tells no answer apart from a refusal', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final origin = Uri.parse('http://127.0.0.1:${server.port}');
    addTearDown(() => server.close(force: true));
    var status = 400;
    server.listen((request) async {
      await request.drain<void>();
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'error': 'invalid_grant',
          'error_description': 'Invalid Refresh Token',
        }),
      );
      await request.response.close();
    });
    final sdk = SupabaseSignIn(origin, 'synthetic-key');
    await expectLater(sdk.refresh('synthetic-refresh'), throwsStateError);
    // Asked to wait is not a refusal either.
    status = 429;
    await expectLater(
      sdk.refresh('synthetic-refresh'),
      throwsA(isA<SignInUnavailable>()),
    );
    await server.close(force: true);
    await expectLater(
      sdk.refresh('synthetic-refresh'),
      throwsA(isA<SignInUnavailable>()),
    );
  });

  test('SDK exchanges with the retained verifier and rotates only the Supabase refresh token', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final sdk = SupabaseSignIn(
      Uri.parse('http://127.0.0.1:${server.port}'),
      'synthetic-key',
    );
    final requests = <(String?, Object?)>[];
    server.listen((request) async {
      requests.add((
        request.uri.queryParameters['grant_type'],
        jsonDecode(await utf8.decoder.bind(request).join()),
      ));
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'access_token': 'synthetic-access',
          'expires_in': 3600,
          'token_type': 'bearer',
          'user': {'id': x},
          'provider_token': 'synthetic-github-token',
          'refresh_token': 'synthetic-rotation-${requests.length}',
        }),
      );
      await request.response.close();
    });
    final otherDir = await Directory.fromUri(directory.uri.resolve('sdk/'))
        .create();
    final sdkAuth = SignInCoordinator.open(otherDir, sdk, vault, redirect);
    try {
      final launch = (await sdkAuth.begin(
        SignInMethod.google,
        expectedOwner: x,
      ))!;
      final target = launch.browserUrl.queryParameters['redirect_to']!;
      expect(
        await sdkAuth.callback('$target&code=synthetic'),
        SignInResult.committed,
      );
      expect(sdkAuth.accessToken(sdkAuth.retainedSession!), 'synthetic-access');
      expect(
        await sdkAuth.refresh(sdkAuth.retainedSession!),
        SignInResult.committed,
      );
      expect(requests.first.$1, 'pkce');
      expect(requests.first.$2, {
        'auth_code': 'synthetic',
        'code_verifier': vault.records.first.$2,
      });
      expect(requests.last.$1, 'refresh_token');
      expect(requests.last.$2, {'refresh_token': 'synthetic-rotation-1'});
      expect(vault.records.map((r) => r.$2).skip(1), [
        'synthetic-rotation-1',
        'synthetic-rotation-2',
      ]);
    } finally {
      sdkAuth.close();
    }
  });

  test('restart after a durable claim requires a fresh attempt', () async {
    final attempt = await begin();
    final started = provider.started = Completer<void>();
    final release = provider.release = Completer<void>();
    final lost = auth.callback(callback(attempt));
    await started.future;
    auth.close();
    auth = reopen();
    expect(await auth.callback(callback(attempt)), SignInResult.ignored);
    expect(auth.retainedSession, isNull);
    expect(provider.calls, 1);
    expect((await login(y)).owner, y);
    release.complete();
    expect(await lost, SignInResult.ignored);
  });

  test('restart resumes pending attempt and committed owner, cancellation survives reopen', () async {
    final first = await begin();
    auth.close();
    auth = reopen();
    expect(auth.pendingGeneration, first.generation);
    expect(auth.cancel(first.generation), isTrue);
    final second = await begin();
    auth.close();
    auth = reopen();
    expect(await auth.callback(callback(first)), SignInResult.ignored);
    expect(
      await auth.callback('${first.browserUrl}&error=denied'),
      SignInResult.ignored,
    );
    expect(await auth.callback(callback(second)), SignInResult.committed);
    auth.close();
    auth = reopen();
    expect(auth.retainedSession, (generation: second.generation, owner: x));
    expect(await auth.callback(callback(second)), SignInResult.ignored);
    expect(await auth.refresh(auth.retainedSession!), SignInResult.committed);
  });

  test('only exact, unambiguous code or provider error reaches a pending attempt', () async {
    final attempt = await begin();
    final raw = callback(attempt);
    for (final invalid in [
      raw.replaceFirst('auth/', 'user@auth/'),
      raw.replaceFirst('auth/', 'auth:81/'),
      raw.replaceFirst('probe:', 'other:'),
      raw.replaceFirst('auth/', 'other/'),
      raw.replaceFirst('/callback', '/wrong/../callback'),
      '$raw#',
      '$raw#access_token=a',
      '${attempt.browserUrl}',
      '$raw&code=again',
      '$raw&%63ode=again',
      '$raw&owner=$y',
      '$raw&error=denied',
      '$raw&',
      '$raw&%xx=b',
      '${attempt.browserUrl}&code=%20',
      '${attempt.browserUrl}&code=%ff',
      '$redirect?code=synthetic',
    ]) {
      expect(await auth.callback(invalid), SignInResult.ignored);
    }
    expect(provider.calls, 0);
    expect(
      await auth.callback(
        '${attempt.browserUrl}&error=access_denied&error_description=cancelled',
      ),
      SignInResult.reauthenticate,
    );
    expect(await auth.callback(raw), SignInResult.ignored);
  });

  test(
    'expiry before claim or while exchange is in flight retires the verifier',
    () async {
      var attempt = await begin();
      clock.time = clock.time.add(const Duration(minutes: 10));
      expect(await auth.callback(callback(attempt)), SignInResult.ignored);
      expect(provider.calls, 0);
      attempt = await begin();
      final started = provider.started = Completer<void>();
      final release = provider.release = Completer<void>();
      final pending = auth.callback(callback(attempt));
      await started.future;
      clock.time = clock.time.add(const Duration(minutes: 10));
      release.complete();
      expect(await pending, SignInResult.ignored);
      expect(auth.retainedSession, isNull);
    },
  );

  test('clock correction across restart or during a secure write retires the attempt', () async {
    final first = await begin();
    auth.close();
    clock.time = clock.time.subtract(const Duration(days: 1));
    auth = reopen();
    expect(auth.pendingGeneration, isNull);
    expect(await auth.callback(callback(first)), SignInResult.ignored);
    expect(provider.calls, 0);

    void rewind() {
      clock.time = clock.time.subtract(const Duration(days: 1));
    }

    vault.beforeSeal = (_) async => rewind();
    expect(await auth.begin(SignInMethod.google), isNull);
    expect(auth.pendingGeneration, isNull);

    vault.beforeSeal = null;
    final next = await begin();
    vault.beforeSeal = (_) async => rewind();
    expect(await auth.callback(callback(next)), SignInResult.ignored);
    expect(auth.retainedSession, isNull);
    expect(auth.pendingGeneration, isNull);
  });

  test('pinned GoTrue error redirect retires only its correlated attempt', () async {
    // Go net/url form-encodes the description, then URL-escapes its fragment.
    const fields =
        'error=access_denied&error_code=bad_oauth_callback&error_description=Denied%3A+cancelled';
    const mirror =
        'error=access_denied&error_code=bad_oauth_callback&error_description=Denied%253A+cancelled&sb=';
    final first = await begin();
    final second = await begin();
    expect(
      await auth.callback('${first.browserUrl}&$fields#$mirror'),
      SignInResult.ignored,
    );
    final error = '${second.browserUrl}&$fields';
    for (final fragment in [
      'sb=',
      '$mirror&code=x',
      '$mirror&access_token=x',
      '$mirror&sb=',
      mirror.replaceFirst('denied', 'other'),
      mirror.replaceFirst('sb=', 'sb=x'),
    ]) {
      expect(await auth.callback('$error#$fragment'), SignInResult.ignored);
    }
    expect(auth.pendingGeneration, second.generation);
    expect(await auth.callback('$error#$mirror'), SignInResult.reauthenticate);
    expect(await auth.callback(callback(second)), SignInResult.ignored);
    expect(provider.calls, 0);
  });

  for (final refresh in [false, true]) {
    test(
      'duplicate and late X ${refresh ? "refresh" : "exchange"} across two connections',
      () async {
        final attempt = await begin(x);
        if (refresh) {
          expect(
            await auth.callback(callback(attempt)),
            SignInResult.committed,
          );
        }
        final lease = auth.retainedSession;
        final started = provider.started = Completer<void>();
        final release = provider.release = Completer<void>();
        final pending = refresh
            ? auth.refresh(lease!)
            : auth.callback(callback(attempt));
        await started.future;
        final other = reopen();
        try {
          expect(other.retainedSession, isNull);
          expect(
            await (refresh
                ? other.refresh(lease!)
                : other.callback(callback(attempt))),
            SignInResult.ignored,
          );
          final next = (await other.begin(
            SignInMethod.google,
            expectedOwner: y,
          ))!;
          provider.owner = y;
          expect(await other.callback(callback(next)), SignInResult.committed);
          release.complete();
          expect(await pending, SignInResult.ignored);
          expect(auth.signOut(attempt.generation), isFalse);
          expect(auth.retainedSession, (generation: next.generation, owner: y));
          expect(
            await other.refresh(other.retainedSession!),
            SignInResult.committed,
          );
        } finally {
          other.close();
        }
      },
    );
  }

  test(
    'late seal cannot recreate X after sign-out or replace a newer login',
    () async {
      final started = Completer<void>(), release = Completer<void>();
      vault.beforeSeal = (secret) async {
        if (secret == 'synthetic-refresh-$x') {
          started.complete();
          await release.future;
        }
      };
      final attempt = await begin(x);
      final pending = auth.callback(callback(attempt));
      await started.future;
      expect(auth.signOut(attempt.generation), isTrue);
      final other = await login(y);
      release.complete();
      expect(await pending, SignInResult.ignored);
      expect(auth.retainedSession, other);
    },
  );

  test(
    'unexpected account or backend on exchange and refresh fails closed',
    () async {
      provider.owner = y;
      expect(
        await auth.callback(callback(await begin(x))),
        SignInResult.reauthenticate,
      );
      expect(auth.retainedSession, isNull);
      provider.issuer = Uri.parse('https://other.invalid');
      expect(
        await auth.callback(callback(await begin())),
        SignInResult.reauthenticate,
      );
      provider.issuer = endpoint;
      final lease = await login(x);
      provider.issuer = Uri.parse('https://other.invalid');
      expect(await auth.refresh(lease), SignInResult.reauthenticate);
      expect(auth.retainedSession, isNull);
      provider.issuer = endpoint;
      final retry = await login(x);
      provider.returnedOwner = y;
      expect(await auth.refresh(retry), SignInResult.reauthenticate);
      expect(auth.retainedSession, isNull);
    },
  );

  test('secure storage failures during prepare, open and commit require fresh sign-in', () async {
    vault.locked = true;
    await expectLater(begin(), throwsStateError);
    expect(auth.pendingGeneration, isNull);
    vault.locked = false;
    final attempt = await begin();
    vault.locked = true;
    expect(
      await auth.callback(callback(attempt)),
      SignInResult.storageUnavailable,
    );
    expect(provider.calls, 0);
    vault.locked = false;
    final next = await begin();
    vault.beforeSeal = (_) async {
      vault.locked = true;
    };
    expect(
      await auth.callback(callback(next)),
      SignInResult.storageUnavailable,
    );
    expect(await auth.callback(callback(next)), SignInResult.ignored);
    auth.close();
    auth = reopen();
    expect(auth.retainedSession, isNull);
  });

  test('a kept session resumes from its sealed record without the Auth '
      'server, and a refresh later renews it', () async {
    final lease = await login(x);
    auth.close();
    auth = reopen();
    final calls = provider.calls;
    provider.unanswered = true;
    expect(auth.authorizes(lease), isFalse);
    expect(await auth.resume(lease), SignInResult.committed);
    expect(provider.calls, calls, reason: 'nothing is sent');
    expect(auth.authorizes(lease), isTrue);
    expect(auth.accessToken(lease), isNull);
    expect(await auth.resume(lease), SignInResult.committed);
    // No answer keeps the session and the permission.
    expect(await auth.refresh(lease), SignInResult.unavailable);
    expect(auth.authorizes(lease), isTrue);
    provider.unanswered = false;
    expect(await auth.refresh(lease), SignInResult.committed);
    expect(auth.accessToken(lease), isNotNull);
  });

  test('resume accepts only the kept active session and a record that '
      'opens', () async {
    final lease = await login(x);
    auth.close();
    auth = reopen();
    expect(
      await auth.resume((generation: lease.generation, owner: y)),
      SignInResult.ignored,
    );
    expect(
      await auth.resume((generation: id(9), owner: x)),
      SignInResult.ignored,
    );
    // Locked: kept for the next refresh to decide on, not destroyed.
    vault.locked = true;
    expect(await auth.resume(lease), SignInResult.storageUnavailable);
    expect(auth.authorizes(lease), isFalse);
    expect(auth.retainedSession, lease);
    vault.locked = false;
    // A record sealed for another context does not open.
    final journal = sqlite3.open(
      File.fromUri(directory.uri.resolve('sign-in-v1.sqlite')).path,
    );
    final Object? sealed;
    try {
      sealed = journal.select('SELECT secret FROM auth_slot').single['secret'];
      journal.execute('UPDATE auth_slot SET secret=?', [
        Uint8List.fromList([0]), // The verifier's record.
      ]);
      expect(await auth.resume(lease), SignInResult.storageUnavailable);
      journal.execute('UPDATE auth_slot SET secret=?', [sealed]);
    } finally {
      journal.close();
    }
    expect(await auth.resume(lease), SignInResult.committed);
    expect(auth.signOut(lease.generation), isTrue);
    expect(await auth.resume(lease), SignInResult.ignored);
    expect(auth.authorizes(lease), isFalse);
    final attempt = await begin(x);
    expect(
      await auth.resume((generation: attempt.generation, owner: x)),
      SignInResult.ignored,
    );
    final kept = await login(x);
    auth.close();
    expect(await auth.resume(kept), SignInResult.ignored);
  });

  test('sign-out asks the Auth server to end that session and does not '
      'wait for it', () async {
    final lease = await login(x);
    final token = auth.accessToken(lease)!;
    provider.revokeHold = Completer();
    expect(auth.signOut(lease.generation), isTrue);
    expect(provider.revoked, [token]);
    expect(auth.retainedSession, isNull);
    provider.revokeHold!.complete();

    // A failed revocation changes nothing here.
    final next = await login(x);
    provider.revokeFails = true;
    expect(auth.signOut(next.generation), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(provider.revoked, hasLength(2));
    expect(auth.retainedSession, isNull);
    // Signing out again sends nothing more.
    expect(auth.signOut(next.generation), isFalse);
    expect(provider.revoked, hasLength(2));
  });

  test('without a usable access token, sign-out renews once in the '
      'background and revokes with the answer', () async {
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    // Expired in memory.
    var lease = await login(x);
    clock.time = clock.time.add(const Duration(hours: 1));
    var calls = provider.calls;
    expect(auth.signOut(lease.generation), isTrue);
    await settle();
    expect(provider.calls, calls + 1);
    expect(provider.revoked, ['synthetic-access-${calls + 1}']);
    expect(auth.retainedSession, isNull, reason: 'the answer is not kept');

    // Resumed at start: no access token yet.
    lease = await login(x);
    auth.close();
    auth = reopen();
    expect(await auth.resume(lease), SignInResult.committed);
    calls = provider.calls;
    expect(auth.signOut(lease.generation), isTrue);
    await settle();
    expect(provider.revoked.last, 'synthetic-access-${calls + 1}');

    // Offline: nothing ends it.
    lease = await login(x);
    clock.time = clock.time.add(const Duration(hours: 1));
    provider.unanswered = true;
    expect(auth.signOut(lease.generation), isTrue);
    await settle();
    expect(provider.revoked, hasLength(2));
    provider.unanswered = false;

    // Another generation's sign-out leaves the current session alone.
    final current = await login(x);
    calls = provider.calls;
    expect(auth.signOut(lease.generation), isFalse);
    await settle();
    expect(auth.retainedSession, current);
    expect(provider.calls, calls);
    expect(provider.revoked, hasLength(2));
  });

  test('a renewal answered after sign-out is revoked; one still kept is '
      'not', () async {
    var lease = await login(x);
    clock.time = clock.time.add(const Duration(hours: 1));
    provider.started = Completer();
    provider.release = Completer();
    final release = provider.release!;
    final renewing = auth.refresh(lease);
    await provider.started!.future;
    // Claimed: no access token, nothing sealed to renew with.
    expect(auth.signOut(lease.generation), isTrue);
    expect(provider.revoked, isEmpty);
    release.complete();
    expect(await renewing, SignInResult.ignored);
    expect(provider.revoked, ['synthetic-access-${provider.calls}']);

    // Kept: a committed renewal is not revoked.
    lease = await login(x);
    expect(await auth.refresh(lease), SignInResult.committed);
    expect(provider.revoked, hasLength(1));
  });

  test('resume gives no permission when the session ends while its record '
      'is being opened', () async {
    var lease = await login(x);
    auth.close();
    auth = reopen();
    vault.openHold = Completer();
    var resuming = auth.resume(lease);
    expect(auth.signOut(lease.generation), isTrue);
    vault.openHold!.complete();
    vault.openHold = null;
    expect(await resuming, SignInResult.ignored);
    expect(auth.authorizes(lease), isFalse);

    // A new sign-in started meanwhile.
    lease = await login(x);
    auth.close();
    auth = reopen();
    vault.openHold = Completer();
    resuming = auth.resume(lease);
    final attempt = await begin(x);
    vault.openHold!.complete();
    vault.openHold = null;
    expect(await resuming, SignInResult.ignored);
    expect(auth.authorizes(lease), isFalse);
    expect(auth.pendingGeneration, attempt.generation);

    // A refused renewal meanwhile (claimed, tokenless) in another process.
    auth.cancel(attempt.generation);
    lease = await login(x);
    auth.close();
    auth = reopen();
    final other = reopen();
    addTearDown(other.close);
    vault.openHold = Completer();
    resuming = auth.resume(lease);
    provider.offline = true;
    final refusing = other.refresh(lease);
    vault.openHold!.complete();
    vault.openHold = null;
    expect(await refusing, SignInResult.reauthenticate);
    provider.offline = false;
    expect(await resuming, SignInResult.ignored);
    expect(auth.authorizes(lease), isFalse);
  });

  test(
    'SQLite error committing a session leaves no active owner on restart',
    () async {
      final attempt = await begin();
      final journal = sqlite3.open(
        File.fromUri(directory.uri.resolve('sign-in-v1.sqlite')).path,
      );
      try {
        journal.execute(
          "CREATE TRIGGER fail BEFORE UPDATE ON auth_slot WHEN NEW.phase='active' "
          "BEGIN SELECT RAISE(ABORT,'injected failure'); END",
        );
        expect(
          await auth.callback(callback(attempt)),
          SignInResult.storageUnavailable,
        );
      } finally {
        journal.close();
      }
      auth.close();
      auth = reopen();
      expect(auth.retainedSession, isNull);
      expect(await auth.callback(callback(attempt)), SignInResult.ignored);
    },
  );

  test(
    'default sign-out preserves exact pending task operation in owner database',
    () async {
      final lease = await login(x);
      final file = File.fromUri(directory.uri.resolve('owner-x.sqlite'));
      final db = AppDatabase.file(file);
      late String original;
      try {
        await db.initializeProfile('account-$x');
        final store = await AccountStore.open(db, x);
        final m = manifest(count: 0);
        await store.beginSnapshot(m, now);
        await store.stagePage(page(m, records: []), now);
        await store.installSnapshot(now);
        final op = await store.commitCommand(
          operationId: id(10),
          entity: task,
          command: 'task.create',
          patches: createFields(),
          occurredAtUtc: now,
        );
        original = op.payloadIdentity;
        expect(auth.signOut(lease.generation), isTrue);
        expect(auth.retainedSession, isNull);
      } finally {
        await db.close();
      }
      await login(y);
      await login(x);
      final reopened = AppDatabase.file(file);
      try {
        final store = await AccountStore.open(reopened, x);
        final projection = await store.projection(task);
        expect(projection.proposals.single.operation.payloadIdentity, original);
        expect(projection.proposals.single.transportState, 'pending');
      } finally {
        await reopened.close();
      }
    },
  );
}
