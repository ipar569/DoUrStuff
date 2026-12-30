import 'package:drift/native.dart';
import 'package:dourstuff/app/app.dart';
import 'package:dourstuff/app/reminder_dialogs.dart';
import 'package:dourstuff/app/task_editor.dart';
import 'package:dourstuff/app/task_tile.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/reminder_reconciler.dart';
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_notifier.dart';

void main() {
  late AppDatabase db;
  late LocalTaskRepository repo;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.initializeProfile('guest');
    repo = LocalTaskRepository(db);
  });
  tearDown(() async {
    await db.close();
  });
  Future<void> dispose(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester t, Finder f) async {
    if (f.evaluate().isEmpty) {
      await t.scrollUntilVisible(
        f,
        200,
        scrollable: find.byType(Scrollable).first,
        maxScrolls: 50,
      );
    }
    await t.ensureVisible(f);
    await t.pumpAndSettle();
  }

  Future<void> openEditor(WidgetTester t, Task? task) async {
    await t.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: TaskEditor(
          key: UniqueKey(),
          repository: repo,
          task: task,
          reminderZone: 'Pacific/Auckland',
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> addReminder(WidgetTester t, String option) async {
    await reveal(t, find.text('Add reminder'));
    await t.tap(find.text('Add reminder'));
    await t.pumpAndSettle();
    await t.tap(find.text(option).last);
    await t.pumpAndSettle();
  }

  Future<void> save(WidgetTester t) async {
    await reveal(t, find.text('Save task'));
    await t.tap(find.text('Save task'));
    await t.pumpAndSettle();
  }

  final due = Due.date(CivilDate(2030, 6, 15));

  testWidgets('editor adds, shows and removes reminders', (t) async {
    final task = await repo.saveTask(TaskDraft(title: 'Pay rent', due: due));
    await openEditor(t, task);
    expect(find.text('Reminders'), findsOneWidget);
    expect(find.textContaining('09:00 (Pacific/Auckland)'), findsOneWidget);
    await addReminder(t, '1 hour before');
    await addReminder(t, '1 day before');
    // The same choice twice adds nothing.
    await addReminder(t, '1 day before');
    expect(find.byType(InputChip), findsNWidgets(2));
    await save(t);
    var saved = (await repo.watchTasks().first).single;
    expect(
      [for (final r in saved.reminders) (r.label, r.zone, r.time)],
      [
        ('1 hour before', 'Pacific/Auckland', '09:00'),
        ('1 day before', 'Pacific/Auckland', '09:00'),
      ],
    );

    await dispose(t);
    await openEditor(t, saved);
    expect(find.text('1 hour before'), findsOneWidget);
    await t.tap(find.byTooltip('Remove reminder: 1 hour before'));
    await t.pumpAndSettle();
    await save(t);
    saved = (await repo.watchTasks().first).single;
    expect([for (final r in saved.reminders) r.label], ['1 day before']);
    await dispose(t);
  });

  testWidgets('a custom reminder is validated before it is added', (t) async {
    final task = await repo.saveTask(TaskDraft(title: 'A', due: due));
    await openEditor(t, task);
    await addReminder(t, 'Custom…');
    expect(find.text('Custom reminder'), findsOneWidget);
    final amount = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == 'How long before',
    );
    await t.enterText(amount, 'soon');
    await t.tap(find.text('Add'));
    await t.pumpAndSettle();
    expect(find.text('Enter a whole number.'), findsOneWidget);
    await t.enterText(amount, '99999');
    await t.tap(find.text('Add'));
    await t.pumpAndSettle();
    expect(find.textContaining('A reminder can be up to'), findsOneWidget);
    await t.enterText(amount, '3');
    await t.tap(find.text('Add'));
    await t.pumpAndSettle();
    expect(find.text('Custom reminder'), findsNothing);
    expect(find.text('3 hours before'), findsOneWidget);
    await save(t);
    final rule = (await repo.watchTasks().first).single.reminders.single;
    expect((rule.unit, rule.value), (ReminderUnit.minutes, 180));
    await dispose(t);
  });

  testWidgets('five reminders is the limit and no due date means none', (
    t,
  ) async {
    final full = await repo.saveTask(
      TaskDraft(
        title: 'Full',
        due: due,
        reminders: [
          for (var i = 1; i <= 5; i++)
            ReminderRule(unit: ReminderUnit.days, value: i, zone: 'UTC'),
        ],
      ),
    );
    await openEditor(t, full);
    await reveal(t, find.text('5 days before'));
    expect(find.text('Add reminder'), findsNothing);
    // A reminder keeps the zone it was created with.
    expect(find.textContaining('09:00 (UTC)'), findsOneWidget);
    await dispose(t);

    await openEditor(t, null);
    expect(find.text('Reminders'), findsNothing);
    expect(find.text('Add reminder'), findsNothing);
    await dispose(t);
  });

  testWidgets('row shows reminders and snooze, and offers both actions', (
    t,
  ) async {
    final now = DateTime(2030, 6, 1, 8);
    final task = await repo.saveTask(
      TaskDraft(
        title: 'Pay rent',
        due: due,
        reminders: [
          const ReminderRule(unit: ReminderUnit.days, value: 1, zone: 'UTC'),
        ],
      ),
    );
    var snoozes = 0, clears = 0;
    Widget tile(Task value) => MaterialApp(
      theme: buildDarkTheme(),
      home: Scaffold(
        body: TaskTile(
          task: value,
          now: now,
          selecting: false,
          selected: false,
          busy: false,
          onChecked: (_) {},
          onOpen: () {},
          onDelete: () {},
          onSnooze: () => snoozes++,
          onClearSnooze: () => clears++,
        ),
      ),
    );
    Task copy({DateTime? snoozedUntil, TaskStatus status = TaskStatus.todo}) =>
        Task(
          id: task.id,
          title: task.title,
          status: status,
          priority: task.priority,
          createdAt: task.createdAt,
          updatedAt: task.updatedAt,
          due: task.due,
          reminders: task.reminders,
          snoozedUntil: snoozedUntil,
        );

    await t.pumpWidget(tile(task));
    expect(find.text('1 reminder'), findsOneWidget);
    await t.tap(find.byTooltip('Task actions'));
    await t.pumpAndSettle();
    expect(find.text('Clear snooze'), findsNothing);
    await t.tap(find.text('Snooze reminders…'));
    await t.pumpAndSettle();
    expect(snoozes, 1);

    await t.pumpWidget(
      tile(copy(snoozedUntil: now.add(const Duration(hours: 2)))),
    );
    expect(find.text('Snoozed until Today 10:00'), findsOneWidget);
    expect(find.text('1 reminder'), findsNothing);
    await t.tap(find.byTooltip('Task actions'));
    await t.pumpAndSettle();
    await t.tap(find.text('Clear snooze'));
    await t.pumpAndSettle();
    expect(clears, 1);

    // An elapsed snooze and a closed task show neither.
    await t.pumpWidget(
      tile(copy(snoozedUntil: now.subtract(const Duration(minutes: 1)))),
    );
    expect(find.textContaining('Snoozed'), findsNothing);
    expect(find.text('1 reminder'), findsOneWidget);
    await t.pumpWidget(tile(copy(status: TaskStatus.completed)));
    expect(find.text('1 reminder'), findsNothing);
    await t.tap(find.byTooltip('Task actions'));
    await t.pumpAndSettle();
    expect(find.text('Snooze reminders…'), findsNothing);
  });

  testWidgets('home snoozes a task and the settings switch schedules it', (
    t,
  ) async {
    final os = FakeNotifier();
    final reminders = ReminderReconciler(
      database: db,
      readTasks: () async => (await repo.readWorkspace()).tasks,
      notifier: os,
    );
    addTearDown(reminders.dispose);
    final task = await repo.saveTask(TaskDraft(title: 'Call the bank'));
    t.view.physicalSize = const Size(1200, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(DoUrStuffApp(repository: repo, reminders: reminders));
    await t.pumpAndSettle();

    // Reminders are off until the user turns them on for this device.
    await t.tap(find.text('Reminders'));
    await t.pumpAndSettle();
    expect(
      find.text('Off. No notifications are shown on this device.'),
      findsOneWidget,
    );
    os.grantOnRequest = false;
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(find.textContaining('Notifications are blocked'), findsOneWidget);
    expect(t.widget<Switch>(find.byType(Switch)).value, isFalse);
    // Closing Android's question resumes the app; the reason stays, also
    // when the dialog is opened again.
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(find.textContaining('Notifications are blocked'), findsOneWidget);
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
    await t.tap(find.text('Reminders'));
    await t.pumpAndSettle();
    expect(find.textContaining('Notifications are blocked'), findsOneWidget);
    os.grantOnRequest = true;
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(
      find.text('0 reminders are scheduled on this device.'),
      findsOneWidget,
    );
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();

    await t.tap(find.byTooltip('Task actions'));
    await t.pumpAndSettle();
    await t.tap(find.text('Snooze reminders…'));
    await t.pumpAndSettle();
    expect(find.textContaining('The due date does not change'), findsOneWidget);
    final before = DateTime.now().toUtc();
    await t.tap(find.text('1 hour'));
    await t.pumpAndSettle();
    expect(find.textContaining('Snoozed until'), findsWidgets);
    final snoozed = (await repo.watchTasks().first).single;
    expect(snoozed.id, task.id);
    expect(
      snoozed.snoozedUntil!.difference(before).inMinutes,
      inInclusiveRange(59, 61),
    );
    expect(snoozed.due.kind, 'none');
    // The change reached the OS through the running reconciler.
    await reminders.reconcile();
    expect(os.registered.values.single.payload, task.id);
    expect(os.registered.values.single.at, snoozed.snoozedUntil);

    await t.tap(find.text('Reminders'));
    await t.pumpAndSettle();
    expect(
      find.text('1 reminder is scheduled on this device.'),
      findsOneWidget,
    );
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(os.registered, isEmpty);
    await dispose(t);
  });

  test('local stamp is a plain local date and time', () {
    expect(localStamp(DateTime(2030, 1, 5, 7, 3)), '2030-01-05 07:03');
  });
}
