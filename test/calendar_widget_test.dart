import 'package:drift/native.dart';
import 'package:dourstuff/app/app.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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

  // Dates come from the real clock, as the app has no injectable one: a run
  // that crosses local midnight between seeding and asserting can fail.
  CivilDate date(int offset) {
    final now = DateTime.now();
    return CivilDate.of(DateTime(now.year, now.month, now.day + offset));
  }

  Due day(int offset) => Due.date(date(offset));

  Future<void> pump(WidgetTester t, Size size) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(DoUrStuffApp(repository: repo));
    await t.pumpAndSettle();
  }

  Future<void> openCalendar(WidgetTester t) async {
    await t.tap(find.widgetWithText(ListTile, 'Calendar'));
    await t.pumpAndSettle();
  }

  Future<void> dispose(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester t, Finder finder) async {
    await t.scrollUntilVisible(
      finder,
      200,
      // The page, not the view switch, which scrolls sideways when narrow.
      scrollable: find
          .byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical)
          .last,
    );
    await t.pumpAndSettle();
  }

  const wide = Size(1200, 1600);

  testWidgets('agenda lists overdue, today and later days', (t) async {
    await repo.saveTask(TaskDraft(title: 'Undated'));
    await repo.saveTask(TaskDraft(title: 'Late report', due: day(-2)));
    await repo.saveTask(TaskDraft(title: 'In three days', due: day(3)));
    await repo.saveTask(TaskDraft(title: 'Far away', due: day(45)));
    await pump(t, wide);
    await openCalendar(t);

    expect(find.text('Calendar'), findsNWidgets(2)); // Navigation and heading.
    expect(find.text('Overdue · 1'), findsOneWidget);
    expect(find.text('Late report'), findsOneWidget);
    expect(find.textContaining('Today · '), findsOneWidget);
    expect(find.text('Nothing due today.'), findsOneWidget);
    expect(find.text('In three days'), findsOneWidget);
    expect(find.text('Undated'), findsNothing);
    // The list tools belong to the task list, not the calendar.
    expect(find.text('Filters & sort'), findsNothing);

    // Beyond the first 30 days until asked for.
    expect(find.text('Far away'), findsNothing);
    await reveal(t, find.text('Show 30 more days'));
    await t.tap(find.text('Show 30 more days'));
    await t.pumpAndSettle();
    await reveal(t, find.text('Far away'));
    expect(find.text('Showing the next 60 days.'), findsOneWidget);
    await dispose(t);
  });

  testWidgets('a task can be completed and opened from the agenda', (t) async {
    await repo.saveTask(TaskDraft(title: 'Call the bank', due: day(0)));
    await pump(t, wide);
    await openCalendar(t);
    expect(find.text('Nothing due today.'), findsNothing);
    await t.tap(find.bySemanticsLabel('Complete Call the bank'));
    await t.pumpAndSettle();
    expect(
      (await repo.readWorkspace()).tasks.single.status,
      TaskStatus.completed,
    );
    // Still on the calendar, and the closed task stays on its day.
    expect(find.textContaining('Today · '), findsOneWidget);
    expect(find.text('Call the bank'), findsOneWidget);

    await t.tap(find.text('Call the bank'));
    await t.pumpAndSettle();
    expect(find.text('Save task'), findsWidgets);
    await dispose(t);
  });

  testWidgets('future occurrences are shown and become tasks in turn', (
    t,
  ) async {
    await repo.saveTask(
      TaskDraft(
        title: 'Water plants',
        due: day(0),
        repeat: RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          interval: 7,
        ),
      ),
    );
    await pump(t, wide);
    await openCalendar(t);
    // Today's task, then days 7, 14, 21 and 28 as upcoming lines.
    expect(find.text('Water plants'), findsNWidgets(5));
    expect(find.text('Repeats · not created yet'), findsNWidgets(4));
    expect(find.bySemanticsLabel('Complete Water plants'), findsOneWidget);

    // Completing today's creates the next one as a real task.
    await t.tap(find.bySemanticsLabel('Complete Water plants'));
    await t.pumpAndSettle();
    expect(find.text('Repeats · not created yet'), findsNWidgets(3));
    expect((await repo.readWorkspace()).tasks, hasLength(2));

    // An upcoming line opens the current occurrence.
    await t.tap(find.text('Repeats · not created yet').first);
    await t.pumpAndSettle();
    expect(find.text('Save task'), findsWidgets);
    await dispose(t);
  });

  testWidgets('month view shows counts, selects days and moves by month', (
    t,
  ) async {
    final now = DateTime.now();
    // The 15th of this month and of the next, whatever today is.
    final here = CivilDate(now.year, now.month, 15);
    final next = CivilDate.of(DateTime(now.year, now.month + 1, 15));
    await repo.saveTask(TaskDraft(title: 'Mid-month', due: Due.date(here)));
    await repo.saveTask(TaskDraft(title: 'Also then', due: Due.date(here)));
    await repo.saveTask(TaskDraft(title: 'Next month', due: Due.date(next)));
    await pump(t, wide);
    await openCalendar(t);
    await t.tap(find.text('Month'));
    await t.pumpAndSettle();

    final l10n = DefaultMaterialLocalizations();
    expect(
      find.text(l10n.formatMonthYear(DateTime(now.year, now.month))),
      findsOneWidget,
    );
    String label(CivilDate d, String count) =>
        '${l10n.formatFullDate(DateTime(d.year, d.month, d.day))}, $count';
    expect(find.bySemanticsLabel(label(here, '2 items')), findsOneWidget);

    // A screen reader can select the day, not only read it.
    final handle = t.ensureSemantics();
    expect(
      t
          .getSemantics(find.bySemanticsLabel(label(here, '2 items')))
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isTrue,
    );
    handle.dispose();
    await t.tap(find.byKey(ValueKey('day-$here')));
    await t.pumpAndSettle();
    await reveal(t, find.bySemanticsLabel('Complete Mid-month'));
    expect(find.bySemanticsLabel('Complete Also then'), findsOneWidget);

    await t.drag(find.byType(Scrollable).last, const Offset(0, 2000));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Next month'));
    await t.pumpAndSettle();
    expect(
      find.text(l10n.formatMonthYear(DateTime(next.year, next.month))),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(label(next, '1 item')), findsOneWidget);
    // The first of a month that is not the current one is selected.
    expect(find.text('Nothing due on this day.'), findsOneWidget);

    await t.tap(find.text('This month'));
    await t.pumpAndSettle();
    expect(
      find.text(l10n.formatMonthYear(DateTime(now.year, now.month))),
      findsOneWidget,
    );
    expect(find.textContaining('Today · '), findsOneWidget);
    await dispose(t);
  });

  testWidgets('a full day in the wide month grid fits at 130 percent text', (
    t,
  ) async {
    final now = DateTime.now();
    final here = CivilDate(now.year, now.month, 15);
    for (final title in ['One', 'Two', 'Three', 'Four']) {
      await repo.saveTask(TaskDraft(title: title, due: Due.date(here)));
    }
    t.view.physicalSize = const Size(1400, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(1400, 1600),
            textScaler: TextScaler.linear(1.3),
          ),
          child: TaskHome(repository: repo),
        ),
      ),
    );
    await t.pumpAndSettle();
    await openCalendar(t);
    await t.tap(find.text('Month'));
    await t.pumpAndSettle();
    expect(find.text('+2 more'), findsOneWidget);
    expect(t.takeException(), isNull);
    await dispose(t);
  });

  testWidgets('Ctrl+F does not open the hidden list filters', (t) async {
    await pump(t, wide);
    await openCalendar(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.control);
    await t.sendKeyEvent(LogicalKeyboardKey.keyF);
    await t.sendKeyUpEvent(LogicalKeyboardKey.control);
    await t.pumpAndSettle();
    expect(find.textContaining('Today · '), findsOneWidget);
    await dispose(t);
  });

  testWidgets('leaving the calendar returns to the task list', (t) async {
    await repo.saveTask(TaskDraft(title: 'Undated'));
    await pump(t, wide);
    await openCalendar(t);
    expect(find.text('Undated'), findsNothing);
    await t.tap(find.widgetWithText(ListTile, 'All Tasks'));
    await t.pumpAndSettle();
    expect(find.text('Undated'), findsOneWidget);
    expect(find.text('Filters & sort'), findsOneWidget);
    await dispose(t);
  });

  testWidgets('narrow screen at 200 percent text shows both views without '
      'overflow', (t) async {
    await repo.saveTask(
      TaskDraft(
        title: 'A longer accessible title for the calendar',
        due: day(0),
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
      ),
    );
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            textScaler: TextScaler.linear(2),
          ),
          child: TaskHome(repository: repo),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Open navigation menu'));
    await t.pumpAndSettle();
    await openCalendar(t);
    expect(t.takeException(), isNull);
    await reveal(t, find.text('Month'));
    await t.tap(find.text('Month'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await reveal(t, find.textContaining('Today · '));
    expect(t.takeException(), isNull);
    await dispose(t);
  });
}
