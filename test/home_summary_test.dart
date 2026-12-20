import 'package:drift/native.dart';
import 'package:dourstuff/app/app.dart';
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

  Due day(int offset) {
    final now = DateTime.now();
    return Due.date(
      CivilDate.of(DateTime(now.year, now.month, now.day + offset)),
    );
  }

  /// Four open tasks (undated, today, tomorrow, yesterday) and one completed.
  Future<void> seed() async {
    await repo.saveTask(TaskDraft(title: 'Undated'));
    await repo.saveTask(TaskDraft(title: 'Due today', due: day(0)));
    await repo.saveTask(TaskDraft(title: 'Due tomorrow', due: day(1)));
    await repo.saveTask(TaskDraft(title: 'Due yesterday', due: day(-1)));
    await repo.saveTask(
      TaskDraft(title: 'Done', due: day(0), status: TaskStatus.completed),
    );
  }

  Finder row(String view) => find.widgetWithText(ListTile, view);

  /// The count beside a view: announced as "N open", shown as the number.
  Finder anyCount(String view) => find.descendant(
    of: row(view),
    matching: find.byWidgetPredicate(
      (w) => w is Semantics && (w.properties.label ?? '').endsWith(' open'),
    ),
  );
  Finder count(String view, int n) => find.descendant(
    of: row(view),
    matching: find.byWidgetPredicate(
      (w) =>
          w is Semantics &&
          w.properties.label == '$n open' &&
          w.excludeSemantics &&
          w.child is Text &&
          (w.child! as Text).data == '$n',
    ),
  );
  Finder summary(int open, int closed) =>
      find.textContaining('· $open open · $closed closed');

  Future<void> pumpWide(WidgetTester t) async {
    t.view.physicalSize = const Size(1200, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(DoUrStuffApp(repository: repo));
    await t.pumpAndSettle();
  }

  Future<void> dispose(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  }

  testWidgets('navigation shows open counts per view and hides zero', (
    t,
  ) async {
    await seed();
    await pumpWide(t);
    expect(count('All Tasks', 4), findsOneWidget);
    expect(count('Today', 1), findsOneWidget);
    expect(count('Upcoming', 1), findsOneWidget);
    expect(count('Overdue', 1), findsOneWidget);

    // Completing the overdue task updates every affected count.
    await t.tap(find.bySemanticsLabel('Complete Due yesterday'));
    await t.pumpAndSettle();
    expect(count('All Tasks', 3), findsOneWidget);
    expect(count('Today', 1), findsOneWidget);
    expect(anyCount('Overdue'), findsNothing);
    await dispose(t);
  });

  testWidgets('counts are also shown in the drawer on a narrow screen', (
    t,
  ) async {
    await seed();
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(DoUrStuffApp(repository: repo));
    await t.pumpAndSettle();
    expect(row('Today'), findsNothing);
    await t.tap(find.byTooltip('Open navigation menu'));
    await t.pumpAndSettle();
    expect(count('All Tasks', 4), findsOneWidget);
    expect(count('Overdue', 1), findsOneWidget);
    await dispose(t);
  });

  testWidgets('header summary counts open and closed tasks of the view', (
    t,
  ) async {
    await seed();
    await pumpWide(t);
    final today = MaterialLocalizations.of(
      t.element(find.byType(Scaffold).first),
    ).formatFullDate(DateTime.now());
    expect(find.text('$today · 4 open · 1 closed'), findsOneWidget);

    await t.tap(row('Today'));
    await t.pumpAndSettle();
    expect(summary(1, 0), findsOneWidget);
    await t.tap(row('Overdue'));
    await t.pumpAndSettle();
    expect(summary(1, 0), findsOneWidget);
    await t.tap(row('All Tasks'));
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Complete Undated'));
    await t.pumpAndSettle();
    expect(summary(3, 2), findsOneWidget);
    await dispose(t);
  });

  testWidgets('an empty workspace shows zero in the summary and no counts', (
    t,
  ) async {
    await pumpWide(t);
    expect(summary(0, 0), findsOneWidget);
    for (final view in ['All Tasks', 'Today', 'Upcoming', 'Overdue']) {
      expect(anyCount(view), findsNothing);
    }
    await dispose(t);
  });
}
