import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dourstuff/app/task_tile.dart';
import 'package:dourstuff/app/theme.dart';
import 'package:dourstuff/domain/task.dart';

void main() {
  const l10n = DefaultMaterialLocalizations();
  final now = DateTime(2026, 12, 20, 23, 30);
  String label(int y, int m, int d) =>
      friendlyDue(Due.date(CivilDate(y, m, d)), now, l10n);

  test('due labels are relative to the local calendar day', () {
    expect(label(2026, 12, 20), 'Today');
    expect(label(2026, 12, 21), 'Tomorrow');
    expect(label(2026, 12, 19), 'Yesterday');
    expect(label(2026, 12, 23), 'Wednesday');
    expect(label(2026, 12, 27), 'Dec 27');
    expect(label(2026, 10, 4), 'Oct 4');
    expect(label(2027, 1, 5), 'Jan 5, 2027');
    expect(label(2026, 12, 13), 'Dec 13');
    expect(label(2025, 12, 31), 'Dec 31, 2025');
    expect(friendlyDue(const Due.none(), now, l10n), 'No due date');
  });

  test('timed due labels append the local 24-hour time', () {
    final instant = DateTime(2026, 12, 21, 9, 5);
    expect(
      friendlyDue(
        Due.timed(instant: instant, zone: 'UTC', wallTime: '2026-12-21T09:05'),
        now,
        l10n,
      ),
      'Tomorrow 09:05',
    );
  });

  testWidgets('row labels state in text and wraps long facts at 200 percent', (
    t,
  ) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final created = DateTime.utc(2026);
    final longTag = 'A very long reusable tag label ' * 2;
    Task task(String id, TaskStatus status, {bool overdue = false}) => Task(
      id: id,
      title: 'Task $id',
      status: status,
      priority: TaskPriority.high,
      createdAt: created,
      updatedAt: created,
      due: overdue
          ? Due.timed(
              instant: DateTime(2026, 12, 19, 9, 5),
              zone: 'UTC',
              wallTime: '2026-12-19T09:05',
            )
          : const Due.none(),
      tags: [Tag('t', longTag)],
    );
    var checked = 0;
    Widget tile(Task value, {bool selecting = false, bool busy = false}) =>
        TaskTile(
          task: value,
          now: now,
          selecting: selecting,
          selected: false,
          busy: busy,
          onChecked: (_) => checked++,
          onOpen: () {},
          onDelete: () {},
        );
    await t.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: ListView(
              children: [
                tile(task('a', TaskStatus.todo, overdue: true)),
                tile(task('b', TaskStatus.completed)),
                tile(task('c', TaskStatus.cancelled), selecting: true),
                tile(task('d', TaskStatus.inProgress), busy: true),
              ],
            ),
          ),
        ),
      ),
    );
    expect(t.takeException(), isNull);
    expect(find.text('Overdue · Yesterday 09:05'), findsOneWidget);
    expect(find.text('High'), findsWidgets);
    expect(find.bySemanticsLabel('Complete Task a'), findsOneWidget);
    await t.scrollUntilVisible(find.text('In progress'), 300);
    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.bySemanticsLabel('Reopen Task b'), findsOneWidget);
    expect(find.bySemanticsLabel('Select Task c'), findsOneWidget);
    final busy = find.byType(Checkbox).last;
    expect(t.widget<Checkbox>(busy).onChanged, isNull);
    await t.tap(busy);
    expect(checked, 0);
  });
}
