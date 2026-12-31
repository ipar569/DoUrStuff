// Development sign-in in the app: the flag, the controller between the task
// screen and the profile manager, and the account menu.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:dourstuff/app/account_dialogs.dart';
import 'package:dourstuff/app/account_sign_in.dart';
import 'package:dourstuff/app/app.dart';
import 'package:dourstuff/data/local/account_profiles.dart';
import 'package:dourstuff/data/local/database.dart'
    show AppDatabase, prepareSqlite;
import 'package:dourstuff/data/local/guest_copy.dart';
import 'package:dourstuff/data/local/reminder_reconciler.dart';
import 'package:dourstuff/data/local/sign_in_coordinator.dart';
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/data/sync/account_sync_worker.dart';
import 'package:dourstuff/domain/account_sync_rpc.dart' show SyncFailureCode;
import 'package:dourstuff/domain/ports.dart' show Clock;
import 'package:dourstuff/domain/sign_in.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import 'account_sync_worker_test.dart' show FakeServer, epoch, id;
import 'account_task_repository_test.dart' show until;
import 'support/fake_notifier.dart';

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
  final asked = <SignInMethod>[];

  VerifiedSession _issue() => VerifiedSession(
    backend,
    id(1),
    'synthetic-refresh-${++issued}',
    accessToken: 'synthetic-access-$issued',
    accessLifetime: const Duration(hours: 1),
  );

  @override
  Future<PreparedSignIn> prepare(SignInMethod method, Uri target) async {
    asked.add(method);
    return PreparedSignIn(target, 'synthetic-verifier');
  }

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
  group('build', () {
    test('each kind of build has its own address and folder', () {
      expect(SignInBuild.current, SignInBuild.development);
      expect(
        SignInBuild.release.redirect.toString(),
        'app.dourstuff.dourstuff://auth/callback',
      );
      final hosted = Uri.parse('https://project.invalid');
      final local = Uri.parse('http://127.0.0.1:54321');
      expect({
        SignInBuild.development.folder(hosted),
        SignInBuild.release.folder(hosted),
        SignInBuild.release.folder(local),
      }, hasLength(3));
      expect(SignInBuild.release.folder(local), isNot(contains(':')));
    });

    test('the installed packages declare the address of their build', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      final android = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      final msix = File('windows/msix/AppxManifest.xml').readAsStringSync();
      final runner = File('windows/runner/main.cpp').readAsStringSync();
      final release = SignInBuild.release.redirect;
      for (final build in SignInBuild.values) {
        final scheme = build.redirect.scheme;
        expect(gradle, contains('["signInScheme"] = "$scheme"'));
        expect(runner, contains('"$scheme://"'));
      }
      expect(
        android,
        contains(
          'android:scheme="\${signInScheme}" '
          'android:host="${release.host}" android:path="${release.path}"',
        ),
      );
      expect(android, contains('android.permission.INTERNET'));
      expect(msix, contains('Protocol Name="${release.scheme}"'));
    });
  });

  testWidgets('the sign-in question answers with the chosen method, and is '
      'not asked when there is only one', (tester) async {
    var offered = SignInMethod.values;
    SignInMethod? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                answer = await askSignInMethod(context, offered),
            child: const Text('Ask'),
          ),
        ),
      ),
    );
    Future<void> tap(String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    for (final method in SignInMethod.values) {
      await tap('Ask');
      await tap('Continue with ${method.label}');
      expect(answer, method);
    }
    await tap('Ask');
    await tap('Cancel');
    expect(answer, isNull);
    offered = [SignInMethod.github];
    await tap('Ask');
    expect(answer, SignInMethod.github);
    expect(find.text('Cancel'), findsNothing);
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
      Future<GuestSource> Function()? guest,
      ReminderReconciler? guestReminders,
    }) => AccountSession(
      profiles = AccountProfiles(
        directory,
        provider,
        vault,
        SignInBuild.current.redirect,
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
      guest: guest,
      guestReminders: guestReminders,
    );

    /// Waits for the first pass: tasks can be saved once the account's
    /// snapshot is installed.
    Future<void> synced() => until(
      () => session.accountNotice.value.contains('Last sync completed'),
      'first sync',
    );

    Future<void> signIn() async {
      await session.signIn(SignInMethod.google);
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

    test('a server that asks a new device to wait is not called unreachable, '
        'and a task is refused with the reason until it answers', () async {
      server.refuse = (_) => SyncFailureCode.rateLimited;
      await session.signIn(SignInMethod.google);
      await session.handleLink('${launched.last}&code=synthetic');
      await until(
        () => session.accountNotice.value.contains('asked this device to wait'),
        'the wait is shown',
      );
      expect(
        session.accountNotice.value,
        isNot(contains('could not be reached')),
      );
      final tasks = session.profile!.tasks;
      await expectLater(
        tasks.createTask('Too early'),
        throwsA(isA<FirstSyncPending>()),
      );
      server.refuse = null;
      session.syncNow();
      await synced();
      await tasks.createTask('In time');
      expect((await tasks.readWorkspace()).tasks.single.title, 'In time');
    });

    test('sign-in opens the browser, and its callback opens the account '
        'profile and syncs it', () async {
      await session.signIn(SignInMethod.google);
      expect(launched, hasLength(1));
      expect(
        launched.single.toString(),
        startsWith('${SignInBuild.current.redirect}?attempt='),
      );
      expect(session.guestNotice.value, contains('in the browser'));
      expect(session.profile, isNull);

      await session.handleLink('${launched.single}&code=synthetic');
      final profile = session.profile!;
      expect(session.guestNotice.value, isEmpty);
      expect(session.accountNotice.value, contains('Signed in, syncing'));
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
        await session.signIn(SignInMethod.google);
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
        await session.signIn(SignInMethod.google);
        session.shown(true);
        // An unused link waits for the check queued before it, and checks
        // again itself: the attempt is still pending.
        await session.handleLink('${SignInBuild.current.redirect}?unrelated=1');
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
        await session.signIn(SignInMethod.google);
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
        '${SignInBuild.current.redirect}?attempt=${id(7)}&code=synthetic',
      );
      await session.handleLink('https://example.invalid/?code=synthetic');
      expect(session.profile, isNull);
      expect(provider.issued, 0);
      expect(session.guestNotice.value, isEmpty);
    });

    test('a refused sign-in leaves the guest profile shown', () async {
      await session.signIn(SignInMethod.google);
      await session.handleLink('${launched.single}&error=access_denied');
      expect(session.profile, isNull);
      expect(session.guestNotice.value, contains('cancelled or refused'));
      // The code cannot be used after that.
      await session.handleLink('${launched.single}&code=synthetic');
      expect(session.profile, isNull);
      expect(provider.issued, 0);
    });

    test('a sign-in chosen after an earlier one completed leaves the account '
        'open', () async {
      await signIn();
      expect(provider.asked, [SignInMethod.google]);
      final opened = session.profile;
      await session.signIn(SignInMethod.github);
      expect(launched, hasLength(1));
      expect(session.profile, same(opened));
    });

    test('without a browser the attempt is withdrawn', () async {
      browser = false;
      await session.signIn(SignInMethod.google);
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
      // Still offline, so sign-out cannot end the server session.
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
        SignInBuild.current.redirect,
      );
      expect(other.signOut(profile.session.generation), isTrue);
      other.close();
      // The fake transport asks for no token; any request for one notices.
      expect(await profiles.refresh(profile.session), SignInResult.ignored);
      await until(() => session.profile == null, 'guest shown');
      await until(() => !session.busy, 'step done');
      expect(profile.worker!.status.phase, SyncPhase.closed);
      expect(session.guestNotice.value, contains('signed out or opened'));
      expect(session.canRetry, isFalse);
    });

    test('opened again by another window: the guest profile is shown and the '
        'session is kept', () async {
      await signIn();
      final profile = session.profile!;
      final file = File(
        '${Directory('${directory.path}/profiles').listSync().whereType<Directory>().single.path}/tasks.sqlite',
      );
      final other = sqlite3.open(file.path)
        ..execute('UPDATE account_state SET generation=generation+1');
      other.close();
      session.syncNow();
      await until(() => session.profile == null, 'guest shown');
      await until(() => !session.busy, 'step done');
      expect(profile.worker!.status.phase, SyncPhase.closed);
      expect(session.guestNotice.value, contains('opened in another window'));
      expect(session.canRetry, isTrue);
      expect(session.unsent.value, isNull);
    });

    test(
      'the number of unsent changes follows what the server confirmed',
      () async {
        await signIn();
        await until(() => session.unsent.value == 0, 'nothing to send');
        session.shown(false); // Not uploaded.
        await session.profile!.worker!.settled();
        await session.profile!.tasks.createTask('First');
        await until(() => session.unsent.value == 1, 'one waits');
        await session.profile!.tasks.createTask('Second');
        await until(() => session.unsent.value == 2, 'two wait');
        session.shown(true);
        await until(() => session.unsent.value == 0, 'all sent');
        expect(server.receipts, hasLength(2));
        await session.signOut();
        expect(session.unsent.value, isNull);
      },
    );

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

    group('with guest tasks', () {
      late AppDatabase guest;
      late LocalTaskRepository guestTasks;
      late FakeNotifier notifier;
      late ReminderReconciler reminders;
      final soon = DateTime.now().toUtc().add(const Duration(days: 2));

      TaskDraft reminded(String title) => TaskDraft(
        title: title,
        due: Due.date(CivilDate.of(soon)),
        reminders: const [
          ReminderRule(unit: ReminderUnit.minutes, value: 0, zone: 'UTC'),
        ],
      );

      setUp(() async {
        guest = AppDatabase(
          NativeDatabase.memory(setup: (db) => prepareSqlite(db, null)),
        );
        await guest.initializeProfile('guest');
        guestTasks = LocalTaskRepository(guest);
        await guestTasks.saveTask(reminded('On this device'));
        notifier = FakeNotifier();
        reminders = ReminderReconciler(
          database: guest,
          readTasks: () async => (await guestTasks.readWorkspace()).tasks,
          notifier: notifier,
        );
        await session.close();
        session = start(
          guest: () => GuestSource.read(guest, guestTasks.readWorkspace),
          guestReminders: reminders,
        );
      });
      tearDown(() async {
        await session.close();
        await guest.close();
      });

      List<String> scheduled() =>
          [for (final n in notifier.registered.values) n.title]..sort();

      test(
        'the copy is offered until it is done, for this account only',
        () async {
          await signIn();
          await until(() => session.offersCopy, 'copy offered');
          expect(session.accountNotice.value, contains('not in the account'));
          expect(server.receipts, isEmpty, reason: 'nothing is sent unasked');
          final (source, plan) = (await session.previewCopy())!;
          expect(plan.tasks, 1);
          expect(server.receipts, isEmpty);

          final report = await session.copyGuest(source);
          expect(report!.tasks, 1);
          expect(session.offersCopy, isFalse);
          expect(session.accountNotice.value, isNot(contains('not in the')));
          await until(() => server.receipts.isNotEmpty, 'uploaded');
          expect(
            (await session.profile!.tasks.readWorkspace()).tasks.single.title,
            'On this device',
          );
          expect((await guestTasks.readWorkspace()).tasks, hasLength(1));

          await session.signOut();
          await signIn();
          await pumpEventQueue();
          expect(session.offersCopy, isFalse);
        },
      );

      test(
        'only the shown profile keeps notifications on the device',
        () async {
          await reminders.setEnabled(true);
          expect(scheduled(), ['On this device']);
          await signIn();
          final own = session.reminders!;
          expect(await own.enabled, isTrue, reason: 'one choice per device');
          await session.profile!.tasks.saveTask(reminded('In the account'));
          await own.reconcile();
          expect(scheduled(), ['In the account']);
          // The guest's reconciler does nothing meanwhile.
          await reminders.reconcile();
          expect(scheduled(), ['In the account']);

          await session.signOut();
          await reminders.reconcile();
          expect(session.reminders, isNull);
          expect(scheduled(), ['On this device']);

          // Closing the app keeps what is registered.
          await signIn();
          await session.reminders!.reconcile();
          expect(scheduled(), ['In the account']);
          await session.close();
          expect(scheduled(), ['In the account']);
        },
      );

      test(
        'opening the account removes the guest notifications even when the OS '
        'cannot list them, and a start leaves the account ones alone',
        () async {
          await reminders.setEnabled(true);
          notifier.canList = false;
          await signIn();
          await session.reminders!.reconcile();
          expect(scheduled(), isEmpty);
          await session.profile!.tasks.saveTask(reminded('In the account'));
          await session.reminders!.reconcile();
          await session.close();

          // The next start: the guest screen asks before the account opens.
          notifier.log.clear();
          reminders = ReminderReconciler(
            database: guest,
            readTasks: () async => (await guestTasks.readWorkspace()).tasks,
            notifier: notifier,
          );
          session = start(
            guest: () => GuestSource.read(guest, guestTasks.readWorkspace),
            guestReminders: reminders,
          );
          await reminders.reconcile();
          expect(notifier.log, isEmpty);
          expect(scheduled(), ['In the account']);
          // Left by a process that ended before the account had opened.
          await notifier.schedule(
            id: 7,
            atUtc: soon,
            title: 'On this device',
            body: '',
            payload: '',
          );
          await session.restore();
          expect(session.profile, isNotNull);
          await session.reminders!.reconcile();
          expect(scheduled(), ['In the account']);
          expect(notifier.log, isNot(contains('cancelAll')));
        },
      );

      test('sign-out keeps the file and its unsent changes unless its '
          'removal is asked for', () async {
        await signIn();
        final folder = Directory('${directory.path}/profiles')
            .listSync()
            .whereType<Directory>()
            .single;
        final file = File('${folder.path}/tasks.sqlite');
        session.shown(false); // Not uploaded.
        await session.profile!.worker!.settled();
        await session.profile!.tasks.createTask('Unsent');
        expect(await session.undelivered(), 1);
        await session.signOut();
        expect(file.existsSync(), isTrue);

        session.shown(true);
        await signIn();
        await until(() => server.receipts.length == 1, 'sent after all');
        // What a schema upgrade leaves next to the file.
        File('${file.path}.backup-1').writeAsStringSync('a copy');
        await session.signOut(removeLocal: true);
        expect(session.guestNotice.value, contains('removed'));
        expect(folder.existsSync(), isFalse);
        expect(server.receipts, hasLength(1), reason: 'the server keeps it');

        // The next sign-in downloads the account again.
        await signIn();
        expect(
          (await session.profile!.tasks.readWorkspace()).tasks.single.title,
          'Unsent',
        );
      });

      test('a file another process uses is left whole', () async {
        await signIn();
        await session.profile!.tasks.createTask('Kept');
        final folder = Directory('${directory.path}/profiles')
            .listSync()
            .whereType<Directory>()
            .single;
        final other = await File('${folder.path}/tasks.sqlite').open();
        await session.signOut(removeLocal: true);
        expect(session.profile, isNull);
        expect(session.guestNotice.value, contains('could not be removed'));
        await other.close();
        expect(File('${folder.path}/tasks.sqlite').existsSync(), isTrue);
        await signIn();
        expect(
          (await session.profile!.tasks.readWorkspace()).tasks.single.title,
          'Kept',
        );
      }, skip: !Platform.isWindows);

      testWidgets('the account menu shows status, copies and asks before '
          'removing', (tester) async {
        Future<void> pass([int times = 1]) async {
          for (var i = 0; i < times; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        /// Real work whose parts may also wait for the test's frames.
        Future<void> real(Future<void> Function() action) async {
          var done = false;
          await tester.runAsync(() async {
            action().whenComplete(() => done = true).ignore();
          });
          for (var i = 0; i < 300 && !done; i++) {
            await pass();
          }
          expect(done, isTrue);
        }

        Future<void> show(Finder what) async {
          for (var i = 0; i < 200 && what.evaluate().isEmpty; i++) {
            await pass();
          }
          expect(what, findsOneWidget);
        }

        Future<void> choose(String item) async {
          await tester.tap(find.byKey(const ValueKey('account-menu')));
          await pass(6);
          await tester.tap(find.text(item));
          await pass(6);
        }

        await tester.pumpWidget(
          DoUrStuffApp(repository: guestTasks, account: session),
        );
        await show(find.text('On this device'));
        await real(signIn);
        await show(find.textContaining('not in the account'));
        // A pass started by the test's taps would wait for its frames.
        session.shown(false);

        await choose('Copy tasks from this device');
        await show(find.textContaining('Will be copied: 1 task, 0 tags'));
        await tester.tap(find.text('Copy to account'));
        await show(find.textContaining('Copied: 1 task, 0 tags'));
        await tester.tap(find.text('Close'));
        await show(find.text('On this device'));

        await choose('Account status');
        await show(find.textContaining('2 changes not confirmed'));
        expect(find.textContaining('Last completed sync:'), findsOneWidget);
        expect(find.textContaining(_backend.host), findsWidgets);
        await tester.tap(find.text('Close'));
        await pass(6);

        await choose('Sign out');
        await show(find.text('Sign out?'));
        expect(find.textContaining('2 changes not sent yet'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('remove-local')));
        await pass(3);
        expect(find.text('Changes not sent yet will be lost.'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await pass(6);
        expect(session.profile, isNotNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
        await real(session.close);
      });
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
      expect(find.text('Sign out'), findsNothing);
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.text('Continue with GitHub'), findsOneWidget);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(provider.asked, isEmpty);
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
      await show(find.textContaining('Signed in, syncing'));
      await show(find.text('Add task'));
      expect(find.text('Only on this device'), findsNothing);
      expect(find.textContaining('Signed in, syncing'), findsOneWidget);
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
      expect(find.textContaining('Signed in, syncing'), findsNothing);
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
