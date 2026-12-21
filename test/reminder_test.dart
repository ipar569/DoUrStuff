import 'package:dourstuff/data/reminder_planner.dart';
import 'package:dourstuff/data/time_policy.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const ny = 'America/New_York';
  ReminderRule rule(
    ReminderUnit unit,
    int value, {
    String? id,
    String time = '09:00',
    String zone = ny,
  }) => ReminderRule(id: id, unit: unit, value: value, time: time, zone: zone);
  Task task(
    String id,
    Due due, {
    List<ReminderRule> reminders = const [],
    TaskStatus status = TaskStatus.todo,
    DateTime? snoozedUntil,
  }) => Task(
    id: id,
    title: 'Task $id',
    status: status,
    priority: TaskPriority.none,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    due: due,
    reminders: reminders,
    snoozedUntil: snoozedUntil,
  );

  group('rule', () {
    test('accepts the offered range and rejects everything else', () {
      rule(ReminderUnit.minutes, 0).validate();
      rule(ReminderUnit.minutes, ReminderRule.maxMinutes).validate();
      rule(ReminderUnit.days, 1).validate();
      rule(ReminderUnit.days, ReminderRule.maxDays).validate();
      for (final bad in [
        rule(ReminderUnit.minutes, -1),
        rule(ReminderUnit.minutes, ReminderRule.maxMinutes + 1),
        rule(ReminderUnit.days, 0),
        rule(ReminderUnit.days, ReminderRule.maxDays + 1),
        rule(ReminderUnit.days, 1, time: '9:00'),
        rule(ReminderUnit.days, 1, time: '24:00'),
        rule(ReminderUnit.days, 1, zone: ''),
      ]) {
        expect(bad.validate, throwsArgumentError);
      }
    });

    test('a task allows five distinct reminders', () {
      final five = [for (var i = 0; i < 5; i++) rule(ReminderUnit.minutes, i)];
      ReminderRule.validateAll(five);
      expect(
        () => ReminderRule.validateAll([...five, rule(ReminderUnit.days, 1)]),
        throwsArgumentError,
      );
      expect(
        () => ReminderRule.validateAll([
          rule(ReminderUnit.minutes, 60),
          rule(ReminderUnit.minutes, 60),
        ]),
        throwsArgumentError,
      );
      expect(
        () => ReminderRule.validateAll([
          rule(ReminderUnit.minutes, 1, id: 'a'),
          rule(ReminderUnit.minutes, 2, id: 'a'),
        ]),
        throwsArgumentError,
      );
    });

    test('JSON is strict and round-trips', () {
      final json = rule(ReminderUnit.days, 2, time: '07:30').toJson();
      expect(json, {'unit': 'days', 'value': 2, 'time': '07:30', 'zone': ny});
      final back = ReminderRule.fromJson(json, id: 'x');
      expect(back.id, 'x');
      expect(back.toJson(), json);
      for (final bad in <Object?>[
        null,
        {...json, 'extra': 1},
        {...json}..remove('zone'),
        {...json, 'unit': 'weeks'},
        {...json, 'value': '2'},
        {...json, 'value': 0},
        {...json, 'time': '25:00'},
      ]) {
        expect(() => ReminderRule.fromJson(bad), throwsFormatException);
      }
    });

    test('labels say when it fires', () {
      expect(rule(ReminderUnit.minutes, 0).label, 'At due time');
      expect(rule(ReminderUnit.minutes, 1).label, '1 minute before');
      expect(rule(ReminderUnit.minutes, 45).label, '45 minutes before');
      expect(rule(ReminderUnit.minutes, 60).label, '1 hour before');
      expect(rule(ReminderUnit.minutes, 180).label, '3 hours before');
      expect(rule(ReminderUnit.days, 1).label, '1 day before');
      expect(rule(ReminderUnit.days, 7).label, '7 days before');
    });
  });

  group('fire time', () {
    DateTime? at(Due due, ReminderRule r) => ReminderPlanner.fireAt(due, r);
    test('a timed task is its own reference', () {
      final due = TimePolicy.resolve('2026-07-10', '14:00', ny); // 18:00Z
      expect(due.instant, DateTime.utc(2026, 7, 10, 18));
      expect(at(due, rule(ReminderUnit.minutes, 0)), due.instant);
      expect(
        at(due, rule(ReminderUnit.minutes, 90)),
        DateTime.utc(2026, 7, 10, 16, 30),
      );
      // The rule's own time and zone are ignored for a timed task.
      expect(
        at(due, rule(ReminderUnit.days, 1, time: '05:00', zone: 'UTC')),
        DateTime.utc(2026, 7, 9, 18),
      );
    });

    test('a date-only task uses the rule time in the rule zone', () {
      final due = Due.date(CivilDate(2026, 7, 10));
      expect(
        at(due, rule(ReminderUnit.minutes, 0)),
        DateTime.utc(2026, 7, 10, 13), // 09:00 EDT
      );
      expect(
        at(due, rule(ReminderUnit.minutes, 60, time: '08:30')),
        DateTime.utc(2026, 7, 10, 11, 30),
      );
      expect(
        at(due, rule(ReminderUnit.days, 1, zone: 'Pacific/Auckland')),
        DateTime.utc(2026, 7, 8, 21), // 09:00 NZST on the 9th
      );
      expect(at(const Due.none(), rule(ReminderUnit.minutes, 0)), isNull);
    });

    test('one day before keeps the wall time across a DST change', () {
      // Clocks go forward in New York on 8 March 2026 at 02:00.
      final due = TimePolicy.resolve('2026-03-08', '14:00', ny); // 18:00Z EDT
      expect(due.instant, DateTime.utc(2026, 3, 8, 18));
      expect(
        at(due, rule(ReminderUnit.days, 1)),
        DateTime.utc(2026, 3, 7, 19), // 14:00 EST, 23 hours earlier
      );
      expect(
        at(due, rule(ReminderUnit.minutes, 1440)),
        DateTime.utc(2026, 3, 7, 18), // 24 elapsed hours earlier, 13:00 EST
      );
      // Clocks go back on 1 November 2026 at 02:00.
      final autumn = TimePolicy.resolve('2026-11-01', '14:00', ny); // 19:00Z
      expect(
        at(autumn, rule(ReminderUnit.days, 1)),
        DateTime.utc(2026, 10, 31, 18), // 14:00 EDT, 25 hours earlier
      );
    });

    test(
      'a skipped wall time moves forward, a repeated one is the earlier',
      () {
        // Due 02:30 on the 9th; one day before, 02:30 does not exist.
        final due = TimePolicy.resolve('2026-03-09', '02:30', ny);
        expect(
          at(due, rule(ReminderUnit.days, 1)),
          DateTime.utc(2026, 3, 8, 7, 30), // 03:30 EDT
        );
        // Due 01:30 on 2 November; one day before, 01:30 happens twice.
        final later = TimePolicy.resolve('2026-11-02', '01:30', ny);
        expect(
          at(later, rule(ReminderUnit.days, 1)),
          DateTime.utc(2026, 11, 1, 5, 30), // the first 01:30, EDT
        );
      },
    );

    test('crosses month and year ends by calendar', () {
      final due = Due.date(CivilDate(2027, 1, 1));
      expect(
        at(due, rule(ReminderUnit.days, 1, zone: 'UTC')),
        DateTime.utc(2026, 12, 31, 9),
      );
      expect(
        at(
          Due.date(CivilDate(2028, 3, 1)),
          rule(ReminderUnit.days, 1, zone: 'UTC'),
        ),
        DateTime.utc(2028, 2, 29, 9),
      );
    });

    test('an unknown zone gives no time instead of a guess', () {
      expect(
        at(
          Due.date(CivilDate(2026, 7, 10)),
          rule(ReminderUnit.minutes, 0, zone: 'Nowhere/None'),
        ),
        isNull,
      );
    });
  });

  group('plan', () {
    final now = DateTime.utc(2026, 7, 1, 12);
    Due inHours(int h) => Due.timed(
      instant: now.add(Duration(hours: h)),
      zone: 'UTC',
      wallTime:
          '${CivilDate.of(now.add(Duration(hours: h)))}T${now.add(Duration(hours: h)).hour.toString().padLeft(2, '0')}:00',
    );
    final atDue = rule(ReminderUnit.minutes, 0, id: 'r0', zone: 'UTC');
    final hourBefore = rule(ReminderUnit.minutes, 60, id: 'r60', zone: 'UTC');

    test('only open tasks and future times, soonest first', () {
      final plan = ReminderPlanner.plan([
        task('late', inHours(30), reminders: [atDue]),
        task(
          'soon',
          inHours(2),
          reminders: [
            hourBefore,
            rule(ReminderUnit.minutes, 0, id: 'soon0', zone: 'UTC'),
          ],
        ),
        task(
          'done',
          inHours(3),
          status: TaskStatus.completed,
          reminders: [rule(ReminderUnit.minutes, 0, id: 'd', zone: 'UTC')],
        ),
        task(
          'cancelled',
          inHours(3),
          status: TaskStatus.cancelled,
          reminders: [rule(ReminderUnit.minutes, 0, id: 'c', zone: 'UTC')],
        ),
        task(
          'past',
          inHours(-1),
          reminders: [rule(ReminderUnit.minutes, 0, id: 'p', zone: 'UTC')],
        ),
        task(
          'exactly now',
          inHours(1),
          reminders: [rule(ReminderUnit.minutes, 60, id: 'n', zone: 'UTC')],
        ),
        task('undated', const Due.none()),
      ], now);
      expect(
        [for (final r in plan.items) r.logicalKey],
        ['rule:r60', 'rule:soon0', 'rule:r0'],
      );
      expect(plan.items.first.at, now.add(const Duration(hours: 1)));
      expect(plan.items.first.title, 'Task soon');
      expect(plan.items.first.body, 'Reminder');
      expect(plan.coverageThrough, isNull);
      expect(plan.eligible, 3);
    });

    test('a snooze replaces earlier reminders and keeps later ones', () {
      final snooze = now.add(const Duration(hours: 5));
      final plan = ReminderPlanner.plan([
        task(
          't',
          inHours(6),
          snoozedUntil: snooze,
          reminders: [
            rule(ReminderUnit.minutes, 180, id: 'before', zone: 'UTC'),
            rule(ReminderUnit.minutes, 60, id: 'same', zone: 'UTC'),
            rule(ReminderUnit.minutes, 0, id: 'after', zone: 'UTC'),
          ],
        ),
      ], now);
      expect(
        [for (final r in plan.items) (r.logicalKey, r.at)],
        [
          ('snooze:t', snooze),
          ('rule:after', now.add(const Duration(hours: 6))),
        ],
      );
    });

    test('a snooze alone reminds, an elapsed one does nothing', () {
      final plan = ReminderPlanner.plan([
        task(
          'a',
          const Due.none(),
          snoozedUntil: now.add(const Duration(minutes: 10)),
        ),
        task('b', const Due.none(), snoozedUntil: now),
        task(
          'c',
          inHours(1),
          status: TaskStatus.completed,
          snoozedUntil: now.add(const Duration(minutes: 10)),
        ),
      ], now);
      expect([for (final r in plan.items) r.logicalKey], ['snooze:a']);
    });

    test('keeps the nearest 48 within 30 days and says what is covered', () {
      final many = [
        for (var i = 1; i <= 60; i++)
          task(
            '$i',
            inHours(i),
            reminders: [rule(ReminderUnit.minutes, 0, id: 'r$i', zone: 'UTC')],
          ),
      ];
      final plan = ReminderPlanner.plan(many, now);
      expect(plan.items, hasLength(ReminderPlanner.limit));
      expect(plan.items.last.logicalKey, 'rule:r48');
      expect(plan.coverageThrough, now.add(const Duration(hours: 48)));
      expect(plan.eligible, 60);

      final far = ReminderPlanner.plan([
        task('near', inHours(24 * 30), reminders: [atDue]),
        task('far', inHours(24 * 30 + 1), reminders: [hourBefore, atDue]),
      ], now);
      // Exactly 30 days ahead is inside; the next hour is not.
      expect(
        [for (final r in far.items) (r.taskId, r.logicalKey)],
        [('near', 'rule:r0'), ('far', 'rule:r60')],
      );
      expect(far.coverageThrough, now.add(ReminderPlanner.horizon));
      expect(far.eligible, 3);
    });

    test('the fingerprint follows time, title and body', () {
      PlannedReminder only(Task t, {String Function(Task)? describe}) =>
          ReminderPlanner.plan([t], now, describe: describe).items.single;
      final base = only(task('t', inHours(2), reminders: [atDue]));
      expect(
        only(task('t', inHours(2), reminders: [atDue])).fingerprint,
        base.fingerprint,
      );
      expect(
        only(task('t', inHours(3), reminders: [atDue])).fingerprint,
        isNot(base.fingerprint),
      );
      expect(
        only(
          task('t', inHours(2), reminders: [atDue]),
          describe: (_) => 'Due soon',
        ).fingerprint,
        isNot(base.fingerprint),
      );
    });
  });
}
