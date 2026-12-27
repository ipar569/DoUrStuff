// Development sign-in in the app: the flag, the controller between the task
// screen and the profile manager, and the account menu.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:dourstuff/app/account_sign_in.dart';
import 'package:dourstuff/app/app.dart';
import 'package:dourstuff/data/local/account_profiles.dart';
import 'package:dourstuff/data/local/database.dart'
    show AppDatabase, prepareSqlite;
import 'package:dourstuff/data/local/sign_in_coordinator.dart';
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/data/sync/account_sync_worker.dart';
import 'package:dourstuff/data/sync/sync_build_config.dart';
import 'package:dourstuff/domain/ports.dart' show Clock;
import 'package:dourstuff/domain/sign_in.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'account_sync_worker_test.dart' show FakeServer, epoch, id;
import 'account_task_repository_test.dart' show until;

final _backend = Uri.parse('https://backend.invalid');

class _Clock implements Clock {
  DateTime time = DateTime.now().toUtc();
  @override
  DateTime nowUtc() => time;
}

class _Vault implements CredentialProtection {
  final records = <(String, String)>[];
  var locked = false;
  @override
  Future<Uint8List> seal(String context, String secret) async {
    records.add((context, secret));
    return Uint8List.fromList([records.length - 1]);
  }

  @override
  Future<String> open(String context, Uint8List ciphertext) async {
    final (binding, secret) = records[ciphertext.single];
    if (locked || binding != context) throw StateError('cannot open');
    return secret;
  }
}

class _Provider implements SignInProvider {
  @override
  final backend = _backend;
  var issued = 0;
  var unanswered = false;

  VerifiedSession _issue() => VerifiedSession(
    backend,
    id(1),
    'synthetic-refresh-${++issued}',
    accessToken: 'synthetic-access-$issued',
    accessLifetime: const Duration(hours: 1),
  );

  @override
  Future<PreparedSignIn> prepareGithub(Uri target) async =>
      PreparedSignIn(target, 'synthetic-verifier');

  @override
  Future<VerifiedSession> exchange(String code, String verifier) async =>
      _issue();

  @override
  Future<VerifiedSession> refresh(String refreshToken) async {
    if (unanswered) throw const SignInUnavailable();
    return _issue();
  }

  final revoked = <String>[];

  @override
  Future<void> revoke(String accessToken) async => revoked.add(accessToken);
}

void main() {
  group('development flag', () {
    final usable = SyncBuildConfig.read(
      url: 'https://project.invalid',
      key: 'sb_publishable_synthetic',
      epoch: epoch,
    );

    test('only a debug build with the flag and a configuration signs in', () {
      expect(
        DevelopmentSignIn.select(debug: true, flag: true, sync: usable),
        same(usable.config),
      );
      expect(
        DevelopmentSignIn.select(debug: true, flag: false, sync: usable),
        isNull,
      );
      expect(
        DevelopmentSignIn.select(debug: false, flag: true, sync: usable),
        isNull,
      );
      for (final sync in [
        SyncBuildConfig.read(url: '', key: '', epoch: ''),
        SyncBuildConfig.read(
          url: 'https://project.invalid',
          key: '',
          epoch: '',
        ),
      ]) {
        expect(
          DevelopmentSignIn.select(debug: true, flag: true, sync: sync),
          isNull,
        );
      }
    });

    test('a test run is not started with the flag', () {
      expect(
        DevelopmentSignIn.fromEnvironment(usable),
        isNull,
        reason: 'flutter test passes no DOURSTUFF_DEVELOPMENT_SIGN_IN',
      );
    });
  });

  group('account session', () {
    late Directory directory;
    late _Vault vault;
    late _Provider provider;
    late FakeServer server;
    late AccountSession session;
    late AccountProfiles profiles;
    late List<Uri> launched;
    late _Clock clock;
    var browser = true;

    AccountSession start({
      Future<void> Function()? afterSwap,
      Duration? expiryCheck,
    }) => AccountSession(
      profiles = AccountProfiles(
        directory,
        provider,
        vault,
        DevelopmentSignIn.redirect,
        clock: clock,
        sync: (
          serverEpoch: epoch,
          pollInterval: null,
          transport: (_) => server,
        ),
      ),
      launch: (url) async {
        launched.add(url);
        return browser;
      },
      backend: _backend.host,
      afterSwap: afterSwap ?? () async {},
      expiryCheck: expiryCheck,
    );

    /// Waits for the first pass: tasks can be saved once the account's
    /// snapshot is installed.
    Future<void> synced() => until(
      () => session.accountNotice.value.contains('Last sync completed'),
      'first sync',
    );

    Future<void> signIn() async {
      await session.signIn();
      await session.handleLink('${launched.last}&code=synthetic');
      await synced();
    }

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('account-sign-in-');
      vault = _Vault();
      provider = _Provider();
      // Workers that read the real clock need a server at the real time: its
      // snapshots expire a day after the server's own time.
      server = FakeServer()..now = DateTime.now().toUtc();
      launched = [];
      browser = true;
      clock = _Clock();
      session = start();
    });
    tearDown(() async {
      await session.close();
      await directory.delete(recursive: true);
    });

    test('sign-in opens the browser, and its callback opens the account '
        'profile and syncs it', () async {
      await session.signIn();
      expect(launched, hasLength(1));
      expect(
        launched.single.toString(),
        startsWith('${DevelopmentSignIn.redirect}?attempt='),
      );
      expect(session.guestNotice.value, contains('in the browser'));
      expect(session.profile, isNull);

      await session.handleLink('${launched.single}&code=synthetic');
      final profile = session.profile!;
      expect(session.guestNotice.value, isEmpty);
      expect(session.accountNotice.value, contains('Signed in (development)'));
      await synced();
      await profile.tasks.createTask('In the account');
      await until(() => server.receipts.length == 1, 'uploaded');
      // The account's file is apart from everything else in the directory.
      expect(Directory('${directory.path}/profiles').listSync(), hasLength(1));
    });

    group('a sign-in that runs out in the browser', () {
      const tooLong = 'Sign-in took too long';
      Future<void> replace({required Duration check}) async {
        await session.close();
        session = start(expiryCheck: check);
      }

      test('is reported when its time is up, and a late callback is not '
          'used', () async {
        await replace(check: const Duration(milliseconds: 50));
        await session.signIn();
        expect(session.guestNotice.value, contains('in the browser'));
        clock.time = clock.time.add(
          SignInCoordinator.attemptLifetime + const Duration(seconds: 1),
        );
        await until(
          () => session.guestNotice.value.contains(tooLong),
          'expired notice',
        );
        await session.handleLink('${launched.single}&code=synthetic');
        expect(session.profile, isNull);
        expect(session.guestNotice.value, contains(tooLong));
      });

      test('is reported when the app is shown again', () async {
        await replace(check: const Duration(hours: 1));
        await session.signIn();
        session.shown(true);
        // An unused link waits for the check queued before it, and checks
        // again itself: the attempt is still pending.
        await session.handleLink('${DevelopmentSignIn.redirect}?unrelated=1');
        expect(session.guestNotice.value, contains('in the browser'));

        clock.time = clock.time.add(
          SignInCoordinator.attemptLifetime + const Duration(seconds: 1),
        );
        session.shown(true);
        await until(
          () => session.guestNotice.value.contains(tooLong),
          'expired notice',
        );
      });

      test('is reported when a late callback arrives', () async {
        await replace(check: const Duration(hours: 1));
        await session.signIn();
        clock.time = clock.time.add(
          SignInCoordinator.attemptLifetime + const Duration(seconds: 1),
        );
        await session.handleLink('${launched.single}&code=synthetic');
        expect(session.profile, isNull);
        expect(session.guestNotice.value, contains(tooLong));
      });

      test('is not reported once the callback came', () async {
        await replace(check: const Duration(milliseconds: 50));
        await signIn();
        clock.time = clock.time.add(const Duration(hours: 1));
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(session.profile, isNotNull);
        expect(session.guestNotice.value, isEmpty);
      });
    });

    test('a link that is not the pending callback is ignored', () async {
      await session.handleLink(
        '${DevelopmentSignIn.redirect}?attempt=${id(7)}&code=synthetic',
      );
      await session.handleLink('https://example.invalid/?code=synthetic');
      expect(session.profile, isNull);
      expect(provider.issued, 0);
      expect(session.guestNotice.value, isEmpty);
    });

    test('a refused sign-in leaves the guest profile shown', () async {
      await session.signIn();
      await session.handleLink('${launched.single}&error=access_denied');
      expect(session.profile, isNull);
      expect(session.guestNotice.value, contains('cancelled or refused'));
      // The code cannot be used after that.
      await session.handleLink('${launched.single}&code=synthetic');
      expect(session.profile, isNull);
      expect(provider.issued, 0);
    });

    test('without a browser the attempt is withdrawn', () async {
      browser = false;
      await session.signIn();
      expect(session.guestNotice.value, contains('No browser'));
      await session.handleLink('${launched.single}&code=synthetic');
      expect(session.profile, isNull);
      expect(provider.issued, 0);
    });

    test('a restart reopens the account at once, without the sign-in '
        'server, with its tasks', () async {
      await signIn();
      await session.profile!.tasks.createTask('Synthetic kept');
      await session.close();

      provider.unanswered = true;
      final issued = provider.issued;
      session = start();
      await session.restore();
      expect(session.profile, isNotNull);
      expect(session.canRetry, isFalse);
      expect(session.guestNotice.value, isEmpty);
      expect(provider.issued, issued, reason: 'nothing sent to sign in');
      expect(
        (await session.profile!.tasks.readWorkspace()).tasks.map(
          (task) => task.title,
        ),
        contains('Synthetic kept'),
      );
      // Opened without a token, so sign-out has nothing to revoke with.
      await session.signOut();
      expect(session.profile, isNull);
      expect(provider.revoked, isEmpty);
    });

    test('a sign-in record that cannot be read is kept, and Try again '
        'opens it', () async {
      await signIn();
      await session.close();

      vault.locked = true;
      session = start();
      await session.restore();
      expect(session.profile, isNull);
      expect(session.canRetry, isTrue);
      expect(session.guestNotice.value, contains('could not be read'));

      vault.locked = false;
      await session.restore();
      expect(session.profile, isNotNull);
      expect(session.canRetry, isFalse);
    });

    test('sign-out shows the guest profile and forgets the session', () async {
      await signIn();
      final profile = session.profile!;
      SyncPhase? whenSwapped;
      session.addListener(() {
        if (session.profile == null) {
          whenSwapped ??= profile.worker!.status.phase;
        }
      });
      await session.signOut();
      expect(session.profile, isNull);
      expect(
        whenSwapped,
        isNot(SyncPhase.closed),
        reason: 'the guest profile is shown before the account closes',
      );
      expect(profile.worker!.status.phase, SyncPhase.closed);
      expect(session.canRetry, isFalse);
      expect(session.guestNotice.value, contains('Signed out'));
      expect(provider.revoked, [
        'synthetic-access-1',
      ], reason: 'the server is asked to end the session');
      await session.close();
      session = start();
      await session.restore();
      expect(session.profile, isNull);
    });

    test('signed out by another process: the guest profile is shown and the '
        'account is given up', () async {
      await signIn();
      final profile = session.profile!;
      final other = SignInCoordinator.open(
        directory,
        provider,
        vault,
        DevelopmentSignIn.redirect,
      );
      expect(other.signOut(profile.session.generation), isTrue);
      other.close();
      // The fake transport asks for no token; any request for one notices.
      expect(await profiles.refresh(profile.session), SignInResult.ignored);
      await until(() => session.profile == null, 'guest shown');
      await until(() => !session.busy, 'step done');
      expect(profile.worker!.status.phase, SyncPhase.closed);
      expect(session.guestNotice.value, contains('signed out elsewhere'));
      expect(session.canRetry, isFalse);
    });

    test('hidden, the account does not sync', () async {
      await signIn();
      final worker = session.profile!.worker!;
      session.shown(false);
      await worker.settled();
      final calls = server.calls.length;
      await session.profile!.tasks.createTask('While hidden');
      await worker.settled();
      expect(server.calls, hasLength(calls));
      session.shown(true);
      await until(() => server.receipts.length == 1, 'uploaded when shown');
    });

    testWidgets('the task screen swaps between the guest and the account '
        'profile', (tester) async {
      final guest = AppDatabase(
        NativeDatabase.memory(setup: (db) => prepareSqlite(db, null)),
      );
      addTearDown(guest.close);
      await guest.initializeProfile('guest');
      final guestTasks = LocalTaskRepository(guest);
      await guestTasks.createTask('Only on this device');
      // As in the app, the account closes only after the screen showing it
      // is gone; here the test draws that frame.
      // Made in real time, so nothing they wait for needs the test's frames.
      late final Completer<void> swapped;
      await tester.runAsync(() async {
        swapped = Completer<void>();
        await session.close();
        session = start(afterSwap: () => swapped.future);
      });

      await tester.pumpWidget(
        DoUrStuffApp(repository: guestTasks, account: session),
      );
      await tester.pumpAndSettle();
      expect(find.text('Only on this device'), findsOneWidget);

      // Fixed pumps: the account screen's status line keeps changing, so
      // it never settles.
      Future<void> openMenu() async {
        await tester.tap(find.byKey(const ValueKey('account-menu')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      Future<void> dismissMenu() async {
        await tester.tapAt(const Offset(4, 4));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      // The menu offers the step; the step itself does real file work, so
      // it runs outside the test's fake time.
      await openMenu();
      expect(find.text('Sign in with GitHub (development)'), findsOneWidget);
      expect(find.text('Sign out'), findsNothing);
      await dismissMenu();
      // The account's tasks arrive through real file work: let real time
      // pass between frames until the screen shows them.
      Future<void> show(Finder what) async {
        for (var i = 0; i < 200 && what.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        expect(what, findsOneWidget);
      }

      await tester.runAsync(signIn);
      await show(find.textContaining('Signed in (development)'));
      await show(find.text('Add task'));
      expect(find.text('Only on this device'), findsNothing);
      expect(find.textContaining('Signed in (development)'), findsOneWidget);
      expect(find.byTooltip('Account (signed in)'), findsOneWidget);

      await openMenu();
      expect(find.text('Sign out'), findsOneWidget);
      expect(find.text('Sign in again'), findsNothing);
      await dismissMenu();
      late Future<void> signingOut;
      await tester.runAsync(() async {
        signingOut = session.signOut();
        await until(() => session.profile == null, 'guest asked for');
      });
      await tester.pump();
      expect(find.textContaining('Signed in (development)'), findsNothing);
      swapped.complete();
      var done = false;
      signingOut.whenComplete(() => done = true).ignore();
      for (var i = 0; i < 200 && !done; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(done, isTrue, reason: 'signed out');
      await show(find.text('Only on this device'));
      expect(find.text('Only on this device'), findsOneWidget);
      expect(find.textContaining('Signed out'), findsOneWidget);
      // Nothing from the guest profile reached the server.
      expect(server.receipts, isEmpty);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5)); // Tooltip timers.
      await tester.runAsync(session.close);
    });
  });

  testWidgets('the guest app has no account control', (tester) async {
    final guest = AppDatabase(
      NativeDatabase.memory(setup: (db) => prepareSqlite(db, null)),
    );
    addTearDown(guest.close);
    await guest.initializeProfile('guest');
    await tester.pumpWidget(
      DoUrStuffApp(repository: LocalTaskRepository(guest)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('account-menu')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
