import 'package:drift/native.dart';
import 'package:dourstuff/app/app.dart';
import 'package:dourstuff/app/task_editor.dart';
import 'package:dourstuff/app/task_tile.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter/material.dart';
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
  Finder field(String label) => find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label,
  );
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

  Future<void> choose(WidgetTester t, String current, String option) async {
    await reveal(t, find.text(current));
    await t.tap(find.text(current));
    await t.pumpAndSettle();
    await t.tap(find.text(option).last);
    await t.pumpAndSettle();
  }

  Future<void> type(WidgetTester t, String label, String text) async {
    await reveal(t, field(label));
    await t.enterText(field(label), text);
    await t.pumpAndSettle();
  }

  Future<void> save(WidgetTester t) async {
    await reveal(t, find.text('Save task'));
    await t.tap(find.text('Save task'));
    await t.pumpAndSettle();
  }

  Future<Task> daily() => repo.saveTask(
    TaskDraft(
      title: 'Water plants',
      due: Due.date(CivilDate(2026, 12, 30)),
      repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
    ),
  );

  testWidgets('row shows the repeat rule in words and offers skip', (t) async {
    final task = await daily();
    final plain = await repo.saveTask(TaskDraft(title: 'Plain'));
    var skipped = 0;
    Widget tile(Task value) => TaskTile(
      task: value,
      now: DateTime(2026, 12, 21),
      selecting: false,
      selected: false,
      busy: false,
      onChecked: (_) {},
      onOpen: () {},
      onDelete: () {},
      onSkip: () => skipped++,
    );
    await t.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(body: ListView(children: [tile(task), tile(plain)])),
        ),
      ),
    );
    expect(t.takeException(), isNull);
    expect(find.text('Repeats Daily'), findsOneWidget);
    await t.tap(find.byTooltip('Task actions').last);
    await t.pumpAndSettle();
    expect(find.text('Skip this occurrence'), findsNothing);
    await t.tapAt(Offset.zero);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Task actions').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Skip this occurrence'));
    await t.pumpAndSettle();
    expect(skipped, 1);
    await dispose(t);
  });

  testWidgets('editor adds a custom repeat rule to a dated task', (t) async {
    final task = await repo.saveTask(
      TaskDraft(title: 'Review', due: Due.date(CivilDate(2026, 12, 23))),
    );
    await t.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: TaskEditor(repository: repo, task: task),
      ),
    );
    await t.pumpAndSettle();
    await choose(t, 'Does not repeat', 'Custom…');
    await type(t, 'Repeat every (number)', '2');
    await reveal(t, find.text('Thu'));
    await t.tap(find.text('Mon'));
    await t.tap(find.text('Thu'));
    await t.pumpAndSettle();
    await choose(t, 'Never', 'After a number of times');
    await type(t, 'Number of times (skipped ones count)', '4');
    await save(t);
    final saved = (await repo.watchTasks().first).single;
    expect(saved.recurrence!.rule.label, 'Every 2 weeks on Mon, Thu · 4 times');
    // 23 December 2026 is a Wednesday: the first slot is Thursday.
    expect(saved.due.date.toString(), '2026-12-24');
    await dispose(t);
  });

  testWidgets('editor keeps the draft and explains an invalid rule', (t) async {
    final task = await repo.saveTask(
      TaskDraft(title: 'Review', due: Due.date(CivilDate(2026, 12, 23))),
    );
    await t.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: TaskEditor(repository: repo, task: task),
      ),
    );
    await t.pumpAndSettle();
    await choose(t, 'Does not repeat', 'Daily');
    await choose(t, 'Never', 'On a date');
    await type(t, 'Last date', '2026-12-01');
    await save(t);
    expect(find.textContaining('no occurrences'), findsOneWidget);
    expect((await repo.watchTasks().first).single.recurrence, isNull);
    await dispose(t);
  });

  testWidgets('editing the newest occurrence asks which occurrences change', (
    t,
  ) async {
    Future<void> rename(Task task, String title, String scope) async {
      await dispose(t);
      await t.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(),
          home: TaskEditor(key: UniqueKey(), repository: repo, task: task),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(field('Title'), title);
      // Let the field finish bringing its caret into view before scrolling.
      await t.pumpAndSettle();
      await save(t);
      expect(find.text('Apply changes to'), findsOneWidget);
      await t.tap(find.text(scope));
      await t.pumpAndSettle();
    }

    final first = await daily();
    await rename(first, 'Only today', 'This occurrence');
    var head = (await repo.watchTasks().first).single;
    expect(head.title, 'Only today');
    expect(
      (await repo.watchWorkspace().first).series.single.template.title,
      'Water plants',
    );
    await rename(head, 'Water everything', 'This and future occurrences');
    head = (await repo.watchTasks().first).single;
    expect(
      (await repo.watchWorkspace().first).series.single.template.title,
      'Water everything',
    );

    // Turning repeat off needs no question and ends the series.
    await dispose(t);
    await t.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: TaskEditor(key: UniqueKey(), repository: repo, task: head),
      ),
    );
    await t.pumpAndSettle();
    await choose(t, 'Daily', 'Does not repeat');
    await save(t);
    expect(find.text('Apply changes to'), findsNothing);
    expect((await repo.watchTasks().first).single.recurrence, isNull);
    await dispose(t);
  });

  testWidgets('an earlier occurrence explains that edits stay on it', (
    t,
  ) async {
    final first = await daily();
    await repo.setCompleted(first.id, completed: true);
    final earlier = (await repo.watchTasks().first).singleWhere(
      (x) => x.id == first.id,
    );
    await t.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: TaskEditor(repository: repo, task: earlier),
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('earlier occurrence'), findsOneWidget);
    expect(find.text('Repeat'), findsNothing);
    await t.enterText(field('Title'), 'Renamed');
    await save(t);
    expect(find.text('Apply changes to'), findsNothing);
    expect((await repo.watchTasks().first).map((x) => x.title).toSet(), {
      'Renamed',
      'Water plants',
    });
    await dispose(t);
  });

  testWidgets('home: skip from the row menu adds the next occurrence', (
    t,
  ) async {
    await daily();
    await t.pumpWidget(DoUrStuffApp(repository: repo));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Task actions').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Skip this occurrence'));
    await t.pumpAndSettle();
    expect(find.textContaining('Occurrence skipped'), findsOneWidget);
    final tasks = await repo.watchTasks().first;
    expect(tasks.map((x) => x.status).toSet(), {
      TaskStatus.cancelled,
      TaskStatus.todo,
    });
    await dispose(t);
  });
}
