// Two synthetic clients, each a real SQLite account store with its own sync
// worker, exchange repeating tasks, reminders and snoozes and copy a guest
// profile through the local test backend. Run only by
// tool/test_backend_recurrence.py, which supplies a synthetic account through
// the environment. Prints states and counts, never tokens or task content.
import 'dart:io';

import 'package:dourstuff/data/local/account_task_repository.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/guest_copy.dart';
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/data/sync/account_sync_worker.dart';
import 'package:dourstuff/data/sync/supabase_sync_transport.dart';
import 'package:dourstuff/domain/query.dart';
import 'package:dourstuff/domain/task.dart';

import 'check_backend_transport.dart' show check, env;
import 'check_backend_worker.dart' show Client, Faulty;

Future<void> main(List<String> args) async {
  if (args.length != 1) throw ArgumentError('Expected a work directory.');
  final backend = Uri.parse(env('DOURSTUFF_SYNC_URL'));
  // This writes synthetic tasks, so it only ever talks to the local stack.
  if (backend.scheme != 'http' ||
      !(backend.host == '127.0.0.1' || backend.host == 'localhost')) {
    throw ArgumentError('Only the local test backend is allowed.');
  }
  final token = env('DOURSTUFF_SYNC_TOKEN');
  final real = SupabaseSyncTransport(
    backend: backend,
    publishableKey: env('DOURSTUFF_SYNC_KEY'),
    accessToken: () async => token,
  );
  final faulty = Faulty(real);
  final open = <Client>[];
  Future<(Client, AccountTaskRepository)> client(String name) async {
    final c = Client(
      File('${args.single}/$name.sqlite'),
      backend,
      env('DOURSTUFF_SYNC_OWNER'),
      env('DOURSTUFF_SYNC_EPOCH'),
      name == 'a' ? faulty : real,
    );
    await c.open();
    open.add(c);
    check(await c.sync() == SyncPhase.idle, '$name bootstraps');
    return (c, AccountTaskRepository(c.store));
  }

  Future<void> sync(Client c, String label) async => check(
    await c.sync() == SyncPhase.idle,
    '$label (${c.worker.status.phase.name} ${c.worker.status.failure?.name} '
    '${c.worker.status.fault})',
  );

  Future<List<String>> shown(AccountTaskRepository tasks) async => [
    for (final t in (await tasks.readWorkspace()).tasks)
      [
        t.id,
        t.title,
        t.description.length,
        t.due.date,
        t.status.name,
        t.tags.map((x) => x.name),
        t.milestones.map((m) => '${m.title}${m.completedAt == null}'),
        t.reminders.map((r) => r.key),
        t.snoozedUntil,
        t.recurrence?.rule.label,
        t.recurrence?.isHead,
      ].join('|'),
  ]..sort();

  Future<void> same(
    AccountTaskRepository x,
    AccountTaskRepository y,
    String label,
  ) async {
    final (a, b) = (await shown(x), await shown(y));
    check(a.join('\n') == b.join('\n'), label);
  }

  final guest = AppDatabase.file(File('${args.single}/guest.sqlite'));
  try {
    final (a, onA) = await client('a');
    final (b, onB) = await client('b');

    // A repeating task with everything a later occurrence starts from.
    final home = await onA.saveTag('Home');
    final first = await onA.saveTask(
      TaskDraft(
        title: 'Water',
        description: 'Balcony',
        due: Due.date(CivilDate(2027, 1, 30)),
        tagIds: [home],
        milestones: const [
          Milestone(title: 'Fill'),
          Milestone(title: 'Pour'),
        ],
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
        reminders: const [
          ReminderRule(unit: ReminderUnit.minutes, value: 30, zone: 'UTC'),
          ReminderRule(unit: ReminderUnit.days, value: 1, zone: 'UTC'),
        ],
      ),
    );
    faulty.dropNextApply = true;
    a.worker.resume();
    await a.worker.settled();
    check(a.worker.status.phase == SyncPhase.retrying, 'the answer was lost');
    await sync(a, 'series uploads');
    await sync(b, 'series downloads');
    await same(onA, onB, 'both show the repeating task');

    // A snooze on one device reaches the other.
    final until = DateTime.now().toUtc().add(const Duration(days: 1));
    await onB.snoozeTask(first.id, until);
    await sync(b, 'snooze uploads');
    await sync(a, 'snooze downloads');
    check(
      (await onA.readWorkspace()).tasks.single.snoozedUntil != null,
      'snooze arrives',
    );

    // Both devices complete the same occurrence before either syncs: the
    // next one exists once.
    await onA.setCompleted(first.id, completed: true);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await onB.setCompleted(first.id, completed: true);
    final next = [
      for (final side in [onA, onB])
        (await side.readWorkspace()).tasks.singleWhere((t) => t.status.isOpen),
    ];
    check(next[0].id == next[1].id, 'both generate the same task');
    await sync(a, 'first completion uploads');
    await sync(b, 'second completion uploads');
    // Only the completion time differs, which one device must give up.
    for (final item in await onB.conflicts()) {
      check(item.field == 'Status', 'only the status waits');
      await onB.keepTheirs(item.id);
    }
    await sync(b, 'choice uploads');
    check(!b.worker.status.unreconciled, 'nothing else waits');
    await sync(a, 'choice downloads');
    await same(onA, onB, 'one next occurrence on both');
    check((await onA.readWorkspace()).tasks.length == 2, 'and only one');

    // A new rule from here on, made on the second device.
    final head = (await onB.readWorkspace()).tasks.singleWhere(
      (t) => t.status.isOpen,
    );
    await onB.saveTask(
      TaskDraft.from(head)
        ..title = 'Water all'
        ..repeat = RecurrenceRule(frequency: RecurrenceFrequency.weekly)
        ..reminders = [head.reminders.first],
      base: head,
      scope: RecurrenceScope.thisAndFuture,
    );
    await sync(b, 'new rule uploads');
    await sync(a, 'new rule downloads');
    await same(onA, onB, 'the new rule arrives');
    await onA.setCompleted(head.id, completed: true);
    await sync(a, 'completion uploads');
    await sync(b, 'completion downloads');
    await same(onA, onB, 'the next weekly occurrence arrives');
    final weekly = (await onB.readWorkspace()).tasks.singleWhere(
      (t) => t.status.isOpen,
    );
    check(
      '${weekly.due.date}' == '2027-02-07' &&
          weekly.title == 'Water all' &&
          weekly.milestones.length == 2 &&
          weekly.reminders.length == 1,
      'it follows the new rule and content',
    );

    // The guest copy: a preview sends nothing, the copy reaches the other
    // device, and an interrupted one continues.
    await guest.initializeProfile('guest');
    final local = LocalTaskRepository(guest);
    final guestTag = await local.saveTag('home'); // The account's by name.
    await local.saveTask(
      TaskDraft(
        title: 'Long',
        description: 'd' * 20000,
        tagIds: [guestTag],
        milestones: [for (var i = 0; i < 40; i++) Milestone(title: 'Step $i')],
      ),
    );
    final daily = await local.saveTask(
      TaskDraft(
        title: 'Stretch',
        due: Due.date(CivilDate(2027, 5, 1)),
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
        reminders: const [
          ReminderRule(unit: ReminderUnit.minutes, value: 0, zone: 'UTC'),
        ],
      ),
    );
    await local.setCompleted(daily.id, completed: true);
    for (var i = 0; i < 20; i++) {
      await local.createTask('Plain $i');
    }
    final view = await local.saveView('Home', TaskQuery(tags: {guestTag}));
    await local.setDefaultView(view);
    final source = await GuestSource.read(guest, local.readWorkspace);
    final before = (await onA.readWorkspace()).tasks.length;
    final plan = await onA.previewGuestCopy(source);
    check(
      plan.tasks == 23 && plan.mergedTags == 1 && plan.shortened.length == 1,
      'preview counts',
    );
    await sync(a, 'nothing to upload');
    await sync(b, 'nothing to download');
    check(
      (await onB.readWorkspace()).tasks.length == before,
      'a preview copies nothing',
    );
    final closing = AccountTaskRepository(a.store);
    var stopped = false;
    try {
      await closing.copyGuest(
        source,
        progress: (n, _) {
          if (n == 8) closing.close();
        },
      );
    } on StateError {
      stopped = true;
    }
    check(stopped, 'the copy was interrupted');
    await sync(a, 'a part uploads');
    final report = await onA.copyGuest(source);
    check(
      report.tasks + report.existingTasks == 23 && report.existingTasks > 0,
      'the copy continues',
    );
    await sync(a, 'the rest uploads');
    check(!a.worker.status.unreconciled, 'all of it was accepted');
    await sync(b, 'the copy downloads');
    await same(onA, onB, 'the copy is the same on both');
    final copied = await onB.readWorkspace();
    check(copied.tasks.length == before + 23, 'each task once');
    check(copied.defaultViewId == view, 'the default view arrives');
    check(copied.views.single.query.tags.single == home, 'its tag is mapped');
    final open2 = copied.tasks.singleWhere(
      (t) => t.title == 'Stretch' && t.status.isOpen,
    );
    await onB.setCompleted(open2.id, completed: true);
    await sync(b, 'the copied series continues');
    await sync(a, 'its next occurrence downloads');
    await same(onA, onB, 'and is the same on both');
    // The same guest profile on another device copies nothing again.
    final again = await onB.copyGuest(source);
    check(
      again.tasks == 0 && again.views == 0 && again.existingTasks == 23,
      'a second copy finds everything there',
    );

    // A device that starts now, as after removing the account and signing
    // in again, sees the same from a snapshot.
    await sync(b, 'last changes');
    final (_, onC) = await client('c');
    await same(onB, onC, 'a fresh client is the same');

    stdout.writeln(
      'PASS: two workers exchanged a repeating task, a snooze and reminders; '
      'completing one occurrence on both made one next task; a new rule and '
      'the interrupted, continued and repeated guest copy converged, also '
      'on a fresh client.',
    );
  } finally {
    await guest.close();
    for (final c in open) {
      await c.close();
    }
    real.close();
  }
}
