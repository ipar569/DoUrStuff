import 'dart:convert';
import 'dart:io';

import 'package:dourstuff/data/time_policy.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final fixtures = jsonDecode(
    File('test/fixtures/recurrence-v1.json').readAsStringSync(),
  ) as Map<String, Object?>;

  test('pinned fixtures match the engine version', () {
    expect(fixtures['engine_version'], recurrenceEngineVersion);
  });

  group('pinned civil-date slots', () {
    for (final raw
        in (fixtures['dates'] as List).cast<Map<String, Object?>>()) {
      test(raw['name']! as String, () {
        final schedule = RecurrenceSchedule.fromJson(raw['schedule']);
        final slots = raw['slots'] as List;
        expect([
          for (var i = 0; i < slots.length; i++) schedule.slot(i)?.toString(),
        ], slots);
        // The stored form is canonical.
        expect(schedule.toJson(), raw['schedule']);
      });
    }
  });

  group('pinned DST instants', () {
    for (final raw
        in (fixtures['instants'] as List).cast<Map<String, Object?>>()) {
      test(raw['name']! as String, () {
        final schedule = RecurrenceSchedule.fromJson(raw['schedule']);
        final expected = raw['instants'] as List;
        expect([
          for (var i = 0; i < expected.length; i++)
            TimePolicy.resolve(
              '${schedule.slot(i)}',
              schedule.time!,
              schedule.zone!,
            ).instant!.toIso8601String(),
        ], expected);
      });
    }
  });

  test('a slot depends only on the schedule and ordinal', () {
    final schedule = RecurrenceSchedule(
      rule: RecurrenceRule(
        frequency: RecurrenceFrequency.weekly,
        interval: 3,
        weekdays: {2, 5, 7},
      ),
      start: CivilDate(2026, 12, 23),
    );
    // Direct access equals walking, and slots strictly increase.
    CivilDate? previous;
    for (var i = 0; i < 400; i++) {
      final slot = schedule.slot(i)!;
      expect({2, 5, 7}, contains(civilWeekday(slot)));
      if (previous != null) {
        expect(compareCivil(slot, previous), greaterThan(0));
      }
      previous = slot;
    }
    expect(schedule.slot(0).toString(), '2026-12-25');
  });

  test('rules reject invalid shapes', () {
    RecurrenceRule make({
      RecurrenceFrequency f = RecurrenceFrequency.daily,
      int interval = 1,
      Set<int> days = const {},
      CivilDate? until,
      int? count,
    }) => RecurrenceRule(
      frequency: f,
      interval: interval,
      weekdays: days,
      until: until,
      count: count,
    );
    expect(() => make(interval: 0), throwsArgumentError);
    expect(() => make(interval: 1000), throwsArgumentError);
    expect(() => make(days: {1}), throwsArgumentError);
    expect(
      () => make(f: RecurrenceFrequency.weekly, days: {8}),
      throwsArgumentError,
    );
    expect(
      () => make(until: CivilDate(2027, 1, 1), count: 2),
      throwsArgumentError,
    );
    expect(() => make(count: 0), throwsArgumentError);
    expect(
      () => RecurrenceRule.fromJson({'frequency': 'yearly'}),
      throwsFormatException,
    );
    expect(
      () => RecurrenceRule.fromJson({
        'frequency': 'weekly',
        'interval': 1,
        'weekdays': [1, 1],
        'month_day': null,
        'until': null,
        'count': null,
      }),
      throwsFormatException,
    );
    expect(
      () => RecurrenceSchedule(
        rule: make(),
        start: CivilDate(2027, 1, 1),
        time: '09:00',
      ),
      throwsArgumentError,
    );
  });

  test('labels describe the rule in words', () {
    expect(RecurrenceRule(frequency: RecurrenceFrequency.daily).label, 'Daily');
    expect(
      RecurrenceRule(
        frequency: RecurrenceFrequency.weekly,
        interval: 2,
        weekdays: {4, 1},
        count: 5,
      ).label,
      'Every 2 weeks on Mon, Thu · 5 times',
    );
    expect(
      RecurrenceRule(
        frequency: RecurrenceFrequency.monthly,
        until: CivilDate(2027, 6, 30),
      ).label,
      'Monthly · until 2027-06-30',
    );
  });

  test('the recorded zone-data version names the pinned package', () {
    final pinned = RegExp(
      r'^\s+timezone: (\S+)$',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);
    expect(TimePolicy.tzdataVersion, 'timezone-$pinned');
  });
}
