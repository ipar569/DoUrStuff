import 'package:drift/native.dart';
import 'package:dourstuff/data/reminder_planner.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/reminder_reconciler.dart';
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/domain/ports.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_notifier.dart';

class TestClock implements Clock {
  DateTime now = DateTime.utc(2026, 12, 21, 1);
  @override
  DateTime nowUtc() => now;
}

void main() {
  late AppDatabase db;
  late LocalTaskRepository repo;
  late TestClock clock;
  late FakeNotifier os;
  late ReminderReconciler reminders;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.initializeProfile('guest');
    clock = TestClock();
    repo = LocalTaskRepository(db, clock: clock);
    os = FakeNotifier();
    reminders = ReminderReconciler(
      database: db,
      readTasks: () async => (await repo.readWorkspace()).tasks,
      notifier: os,
      clock: clock,
    );
  });
  tearDown(() async {
    reminders.dispose();
    await db.close();
  });

  Due inHours(int h) {
    final at = clock.now.add(Duration(hours: h));
    return Due.timed(
      instant: at,
      zone: 'UTC',
      wallTime:
          '${CivilDate.of(at)}T${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}',
    );
  }

  const atDue = ReminderRule(unit: ReminderUnit.minutes, value: 0, zone: 'UTC');
  Future<Task> add(String title, int hours) => repo.saveTask(
    TaskDraft(title: title, due: inHours(hours), reminders: [atDue]),
  );
  Future<List<Map<String, Object?>>> registrations() async => [
    for (final r
        in await db
            .customSelect('SELECT * FROM device_notifications ORDER BY os_id')
            .get())
      r.data,
  ];
  Future<int> dirty() async =>
      (await db
              .customSelect('SELECT COUNT(*) AS n FROM notification_dirty')
              .getSingle())
          .read<int>('n');

  test('off by default: nothing is asked for or scheduled', () async {
    await add('A', 2);
    final status = await reminders.reconcile();
    expect(status.enabled, isFalse);
    expect(os.requests, 0);
    expect(os.log, isEmpty);
    expect(await registrations(), isEmpty);
    // Markers stay for when reminders are turned on.
    expect(await dirty(), greaterThan(0));
  });

  test('turning on asks for permission; a refusal leaves it off', () async {
    await add('A', 2);
    os.grantOnRequest = false;
    var status = await reminders.setEnabled(true);
    expect((status.enabled, status.permitted), (false, false));
    expect(await reminders.enabled, isFalse);
    expect(os.registered, isEmpty);

    os.grantOnRequest = true;
    status = await reminders.setEnabled(true);
    expect(
      (status.enabled, status.permitted, status.scheduled),
      (true, true, 1),
    );
    expect(os.requests, 2);
    expect(await reminders.enabled, isTrue);
  });

  test('a refusal is still reported by later runs until allowed', () async {
    os.grantOnRequest = false;
    await reminders.setEnabled(true);
    // The app resumes when the permission question closes, and rechecks.
    var status = await reminders.reconcile();
    expect((status.enabled, status.permitted), (false, false));
    await reminders.setEnabled(true);
    status = await reminders.reconcile();
    expect((status.enabled, status.permitted), (false, false));

    // Allowed in the device's settings: no longer blocked, still off.
    os.allowed = true;
    status = await reminders.reconcile();
    expect((status.enabled, status.permitted), (false, true));
    // Blocked again while off by choice is nothing to report.
    os.allowed = false;
    status = await reminders.reconcile();
    expect((status.enabled, status.permitted), (false, true));
  });

  test('turning reminders off ends the report of an earlier refusal', () async {
    os.grantOnRequest = false;
    await reminders.setEnabled(true);
    os.grantOnRequest = true;
    await reminders.setEnabled(true);
    os.allowed = false;
    final status = await reminders.setEnabled(false);
    expect((status.enabled, status.permitted), (false, true));
  });

  test('schedules the plan once and is idempotent', () async {
    final a = await add('Soon', 2);
    final b = await add('Later', 5);
    final status = await reminders.setEnabled(true);
    expect(status.scheduled, 2);
    expect(status.eligible, 2);
    expect(status.coverageThrough, isNull);
    expect(status.failed, isFalse);
    expect(os.registered.keys, [1, 2]);
    expect(os.registered[1]!.title, 'Soon');
    expect(os.registered[1]!.at, a.due.instant);
    // Only the task ID travels with the notification.
    expect(os.registered[1]!.payload, a.id);
    expect(os.registered[2]!.payload, b.id);
    expect(
      [
        for (final r in await registrations())
          (r['os_id'], r['registration_state'], r['scheduled_at']),
      ],
      [
        (1, 'registered', a.due.instant!.millisecondsSinceEpoch),
        (2, 'registered', b.due.instant!.millisecondsSinceEpoch),
      ],
    );
    expect(await dirty(), 0);

    os.log.clear();
    await reminders.reconcile();
    await reminders.reconcile();
    expect(os.log, isEmpty);
  });

  test('an edit replaces the registration; completion removes it', () async {
    final a = await add('A', 2);
    await add('B', 3);
    await reminders.setEnabled(true);
    os.log.clear();

    // Due time moved: the old registration goes before the new one arrives.
    final moved = await repo.saveTask(
      TaskDraft.from(a)..due = inHours(4),
      base: a,
    );
    await reminders.reconcile();
    expect(os.log, ['cancel 1', 'schedule 1']);
    expect(os.registered[1]!.at, moved.due.instant);

    // Title changed: the text is replaced as well.
    os.log.clear();
    await repo.saveTask(TaskDraft.from(moved)..title = 'Renamed', base: moved);
    await reminders.reconcile();
    expect(os.log, ['cancel 1', 'schedule 1']);
    expect(os.registered[1]!.title, 'Renamed');

    os.log.clear();
    await repo.setCompleted(a.id, completed: true);
    await reminders.reconcile();
    expect(os.log, ['cancel 1']);
    expect(os.registered.keys, [2]);

    // Reopened: scheduled again, reusing the free ID.
    os.log.clear();
    await repo.setCompleted(a.id, completed: false);
    await reminders.reconcile();
    expect(os.log, ['schedule 1']);

    os.log.clear();
    await repo.deleteTasks([a.id]);
    await reminders.reconcile();
    expect(os.log, ['cancel 1']);
    expect(await registrations(), hasLength(1));
  });

  test('a snooze replaces earlier reminders with one notification', () async {
    final a = await add('A', 2);
    await reminders.setEnabled(true);
    os.log.clear();
    final until = clock.now.add(const Duration(hours: 3));
    await repo.snoozeTask(a.id, until);
    final status = await reminders.reconcile();
    expect(status.scheduled, 1);
    expect(os.registered.values.single.at, until);
    expect((await registrations()).single['logical_key'], 'snooze:${a.id}');
    // The due value is where it was.
    expect(
      (await repo.readWorkspace()).tasks.single.due.instant,
      a.due.instant,
    );

    await repo.snoozeTask(a.id, null);
    await reminders.reconcile();
    expect(os.registered.values.single.at, a.due.instant);
  });

  test('a shown reminder stays until its task closes', () async {
    final a = await add('A', 2);
    final b = await add('B', 3);
    await reminders.setEnabled(true);
    os.log.clear();

    // Both fired while the app was closed.
    clock.now = clock.now.add(const Duration(hours: 4));
    var status = await reminders.reconcile();
    expect(os.log, isEmpty);
    expect(status.scheduled, 0);
    expect(await registrations(), hasLength(2));

    // Completing one removes its notification from the notification area.
    await repo.setCompleted(a.id, completed: true);
    await reminders.reconcile();
    expect(os.log, ['cancel 1']);

    // A new reminder does not take the ID of the one still shown.
    final c = await add('C', 1);
    await reminders.reconcile();
    expect(os.log, ['cancel 1', 'schedule 1']);
    expect(os.registered[1]!.payload, c.id);
    expect(os.registered[2]!.payload, b.id);

    // However long ago it was shown, closing the task still removes it.
    os.log.clear();
    clock.now = clock.now.add(const Duration(days: 30));
    status = await reminders.reconcile();
    expect(os.log, isEmpty);
    expect(await registrations(), hasLength(2));
    await repo.setCompleted(b.id, completed: true);
    await reminders.reconcile();
    expect(os.log, ['cancel 2']);
    expect((await registrations()).single['os_id'], 1);
  });

  test(
    'an interrupted registration that cannot be removed is replaced',
    () async {
      final a = await add('A', 2);
      await reminders.setEnabled(true);
      await db.customStatement(
        "UPDATE device_notifications SET registration_state = 'pending'",
      );
      os.failCancel = true;
      final status = await reminders.reconcile();
      expect(status.failed, isTrue);
      expect(os.registered[1]!.payload, a.id);
      expect(
        (await registrations()).single['registration_state'],
        'registered',
      );
      os.failCancel = false;
      expect((await reminders.reconcile()).failed, isFalse);
      expect(os.registered, hasLength(1));
    },
  );

  test('a reminder due this moment is registered slightly ahead', () async {
    final a = await add('A', 2);
    clock.now = a.due.instant!.subtract(const Duration(milliseconds: 300));
    await reminders.setEnabled(true);
    expect(
      os.registered.values.single.at,
      clock.now.add(ReminderReconciler.lead),
    );
    // The same notification is not registered again on the next run.
    os.log.clear();
    await reminders.reconcile();
    expect(os.log, isEmpty);
  });

  test(
    'a registration interrupted by a crash is repaired on the next run',
    () async {
      final a = await add('A', 2);
      await reminders.setEnabled(true);
      // As left by a crash between the database write and the OS call.
      await db.customStatement(
        "UPDATE device_notifications SET registration_state = 'pending'",
      );
      os.registered.clear();
      os.log.clear();
      final status = await reminders.reconcile();
      expect(os.log, ['cancel 1', 'schedule 1']);
      expect(os.registered[1]!.payload, a.id);
      expect(
        (await registrations()).single['registration_state'],
        'registered',
      );
      expect(status.failed, isFalse);
    },
  );

  test('an OS failure is reported, never thrown, and retried', () async {
    await add('A', 2);
    os.failSchedule = true;
    var status = await reminders.setEnabled(true);
    expect((status.enabled, status.failed, status.scheduled), (true, true, 0));
    expect((await registrations()).single['registration_state'], 'pending');

    os.failSchedule = false;
    status = await reminders.reconcile();
    expect((status.failed, status.scheduled), (false, 1));
    expect(os.registered, hasLength(1));

    // A failed removal keeps the row so it is tried again.
    final task = (await repo.readWorkspace()).tasks.single;
    await repo.setCompleted(task.id, completed: true);
    os.failCancel = true;
    status = await reminders.reconcile();
    expect(status.failed, isTrue);
    expect(await registrations(), hasLength(1));
    os.failCancel = false;
    status = await reminders.reconcile();
    expect(status.failed, isFalse);
    expect(await registrations(), isEmpty);
    expect(os.registered, isEmpty);
  });

  test('permission taken away later removes what was scheduled', () async {
    await add('A', 2);
    await reminders.setEnabled(true);
    os.allowed = false;
    final status = await reminders.reconcile();
    expect(
      (status.enabled, status.permitted, status.scheduled),
      (true, false, 0),
    );
    expect(await registrations(), isEmpty);
    os.allowed = true;
    expect((await reminders.reconcile()).scheduled, 1);
  });

  test(
    'the first run after a start registers again and removes strays',
    () async {
      final a = await add('A', 2);
      final b = await add('B', 3);
      await reminders.setEnabled(true);
      // As after a force-stop or restart: the OS lost both, and holds one the
      // app no longer knows about.
      os.registered
        ..clear()
        ..[9] = (
          at: clock.now.add(const Duration(hours: 1)),
          title: 'Stale',
          body: '',
          payload: 'gone',
        );
      os.log.clear();
      ReminderReconciler start() => ReminderReconciler(
        database: db,
        readTasks: () async => (await repo.readWorkspace()).tasks,
        notifier: os,
        clock: clock,
      );
      final next = start();
      addTearDown(next.dispose);
      final status = await next.reconcile();
      expect(os.log, ['schedule 1', 'schedule 2', 'cancel 9']);
      expect((status.scheduled, status.failed), (2, false));
      expect(os.registered[1]!.payload, a.id);
      expect(os.registered[2]!.payload, b.id);
      // Only once per start.
      os.log.clear();
      await next.reconcile();
      expect(os.log, isEmpty);

      // A failure leaves the check for the following run.
      final retry = start();
      addTearDown(retry.dispose);
      os.failSchedule = true;
      expect((await retry.reconcile()).failed, isTrue);
      os.failSchedule = false;
      os.log.clear();
      expect((await retry.reconcile()).failed, isFalse);
      expect(os.log, ['schedule 1', 'schedule 2']);

      // An OS that cannot list what it holds gets everything again, and
      // every other number is cancelled.
      final blind = start();
      addTearDown(blind.dispose);
      os.canList = false;
      os.log.clear();
      await blind.reconcile();
      expect(os.log, [
        'schedule 1',
        'schedule 2',
        for (var id = 3; id <= 2 * ReminderPlanner.limit; id++) 'cancel $id',
      ]);
    },
  );

  test('reminders that are off remove strays found at start', () async {
    os.registered[4] = (
      at: clock.now.add(const Duration(hours: 1)),
      title: 'Stale',
      body: '',
      payload: 'gone',
    );
    final status = await reminders.reconcile();
    expect(status.enabled, isFalse);
    expect(os.log, ['cancelAll']);
    os.log.clear();
    await reminders.reconcile();
    expect(os.log, isEmpty);
  });

  test('turning off removes everything from the OS', () async {
    await add('A', 2);
    await add('B', 3);
    await reminders.setEnabled(true);
    os.log.clear();
    final status = await reminders.setEnabled(false);
    expect(status.enabled, isFalse);
    expect(os.log, ['cancelAll']);
    expect(os.registered, isEmpty);
    expect(await registrations(), isEmpty);
  });

  test('only the nearest 48 are registered and coverage is reported', () async {
    for (var i = 1; i <= 50; i++) {
      await add('T$i', i);
    }
    var status = await reminders.setEnabled(true);
    expect(status.scheduled, 48);
    expect(status.eligible, 50);
    expect(status.coverageThrough, clock.now.add(const Duration(hours: 48)));
    expect(os.registered, hasLength(48));

    // Time passing frees room; the next run on launch or resume refills.
    clock.now = clock.now.add(const Duration(hours: 2, minutes: 30));
    status = await reminders.reconcile();
    expect(status.scheduled, 48);
    expect(status.coverageThrough, isNull);
    expect(os.registered.values.map((r) => r.title), contains('T50'));
  });

  test('calls made together share one waiting run', () async {
    await add('A', 2);
    await reminders.setEnabled(true);
    os.log.clear();
    await add('B', 3);
    final results = await Future.wait([
      reminders.reconcile(),
      reminders.reconcile(),
      reminders.reconcile(),
    ]);
    expect(results.map((s) => s.scheduled), everyElement(2));
    expect(os.log, ['schedule 2']);
    expect(reminders.status.value.scheduled, 2);
  });
}
