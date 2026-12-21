import 'package:dourstuff/data/calendar_projection.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter_test/flutter_test.dart';

final _at = DateTime.utc(2026, 1, 1);
var _n = 0;

Task task(
  String title, {
  Due due = const Due.none(),
  TaskStatus status = TaskStatus.todo,
  TaskRecurrence? recurrence,
}) => Task(
  id: 'task-${_n++}',
  title: title,
  status: status,
  priority: TaskPriority.none,
  createdAt: _at,
  updatedAt: _at,
  due: due,
  recurrence: recurrence,
);

TaskRecurrence series(
  RecurrenceRule rule,
  CivilDate start, {
  int ordinal = 0,
  bool head = true,
  String? time,
  String? zone,
  String? skipReason,
}) => TaskRecurrence(
  seriesId: 's',
  segmentId: 'g',
  ordinal: ordinal,
  schedule: RecurrenceSchedule(
    rule: rule,
    start: start,
    time: time,
    zone: zone,
  ),
  originalSlot: '$start',
  isHead: head,
  skipReason: skipReason,
);

DateTime utc(DateTime d) => d.toUtc();

void main() {
  final from = CivilDate(2027, 3, 1), to = CivilDate(2027, 3, 31);
  Map<String, List<String>> titles(Map<String, List<CalendarEntry>> days) => {
    for (final e in days.entries)
      e.key: [
        for (final x in e.value) '${x.task.title}${x.projected ? '*' : ''}',
      ],
  };

  test('tasks land on their due day and the range is inclusive', () {
    final days = CalendarProjection.days(
      [
        task('Before', due: Due.date(CivilDate(2027, 2, 28))),
        task('First', due: Due.date(from)),
        task('Last', due: Due.date(to)),
        task('After', due: Due.date(CivilDate(2027, 4, 1))),
        task('Undated'),
        task('Done', due: Due.date(from), status: TaskStatus.completed),
      ],
      from,
      to,
      display: utc,
    );
    expect(titles(days), {
      '2027-03-01': ['Done', 'First'],
      '2027-03-31': ['Last'],
    });
  });

  test('a timed task falls on its day in the display zone', () {
    final due = Due.timed(
      instant: DateTime.utc(2027, 3, 10, 23, 30),
      zone: 'UTC',
      wallTime: '2027-03-10T23:30',
    );
    final list = [task('Late call', due: due)];
    expect(
      CalendarProjection.days(list, from, to, display: utc).keys.single,
      '2027-03-10',
    );
    // Two hours east it is already the next day.
    expect(
      CalendarProjection.days(
        list,
        from,
        to,
        display: (d) => d.toUtc().add(const Duration(hours: 2)),
      ).keys.single,
      '2027-03-11',
    );
  });

  test('whole-day entries come first, then by time, then by title', () {
    Due timed(int hour) => Due.timed(
      instant: DateTime.utc(2027, 3, 5, hour),
      zone: 'UTC',
      wallTime: '2027-03-05T${hour.toString().padLeft(2, '0')}:00',
    );
    final days = CalendarProjection.days(
      [
        task('Evening', due: timed(18)),
        task('Morning', due: timed(8)),
        task('B all day', due: Due.date(CivilDate(2027, 3, 5))),
        task('A all day', due: Due.date(CivilDate(2027, 3, 5))),
      ],
      from,
      to,
      display: utc,
    );
    expect(titles(days)['2027-03-05'], [
      'A all day',
      'B all day',
      'Morning',
      'Evening',
    ]);
  });

  test('future occurrences of a running series are projected', () {
    final start = CivilDate(2027, 3, 3); // A Wednesday.
    final weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
    final days = CalendarProjection.days(
      [task('Bins', due: Due.date(start), recurrence: series(weekly, start))],
      from,
      to,
      display: utc,
    );
    expect(titles(days), {
      '2027-03-03': ['Bins'],
      '2027-03-10': ['Bins*'],
      '2027-03-17': ['Bins*'],
      '2027-03-24': ['Bins*'],
      '2027-03-31': ['Bins*'],
    });
  });

  test('projection starts after the current occurrence, wherever it was '
      'moved to', () {
    final start = CivilDate(2027, 2, 1);
    final daily = RecurrenceRule(
      frequency: RecurrenceFrequency.daily,
      interval: 10,
    );
    // Ordinal 3 is 3 March; the user moved this occurrence to 5 March.
    final days = CalendarProjection.days(
      [
        task(
          'Filter',
          due: Due.date(CivilDate(2027, 3, 5)),
          recurrence: series(daily, start, ordinal: 3),
        ),
      ],
      from,
      to,
      display: utc,
    );
    expect(titles(days), {
      '2027-03-05': ['Filter'],
      '2027-03-13': ['Filter*'],
      '2027-03-23': ['Filter*'],
    });
  });

  test('a rule that ends stops the projection', () {
    final start = CivilDate(2027, 3, 1);
    Map<String, List<String>> run(RecurrenceRule rule) => titles(
      CalendarProjection.days(
        [task('Pill', due: Due.date(start), recurrence: series(rule, start))],
        from,
        to,
        display: utc,
      ),
    );
    expect(
      run(RecurrenceRule(frequency: RecurrenceFrequency.daily, count: 3)).keys,
      ['2027-03-01', '2027-03-02', '2027-03-03'],
    );
    expect(
      run(
        RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          until: CivilDate(2027, 3, 2),
        ),
      ).keys,
      ['2027-03-01', '2027-03-02'],
    );
  });

  test('only an open head occurrence projects', () {
    final start = CivilDate(2027, 3, 1);
    final daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);
    for (final t in [
      task(
        'Closed',
        due: Due.date(start),
        status: TaskStatus.completed,
        recurrence: series(daily, start),
      ),
      task(
        'Older',
        due: Due.date(start),
        recurrence: series(daily, start, head: false),
      ),
      task(
        'Skipped',
        due: Due.date(start),
        status: TaskStatus.cancelled,
        recurrence: series(daily, start, skipReason: 'skipped'),
      ),
    ]) {
      final days = CalendarProjection.days([t], from, to, display: utc);
      expect(days.keys, ['2027-03-01'], reason: t.title);
    }
  });

  test('a timed series keeps its wall time across a DST change', () {
    // Europe/London moves to summer time on 28 March 2027.
    final start = CivilDate(2027, 3, 27);
    final daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);
    final days = CalendarProjection.days(
      [
        task(
          'Stand-up',
          due: Due.timed(
            instant: DateTime.utc(2027, 3, 27, 9),
            zone: 'Europe/London',
            wallTime: '2027-03-27T09:00',
          ),
          recurrence: series(
            daily,
            start,
            time: '09:00',
            zone: 'Europe/London',
          ),
        ),
      ],
      from,
      to,
      display: utc,
    );
    expect(days['2027-03-27']!.single.instant, DateTime.utc(2027, 3, 27, 9));
    expect(days['2027-03-28']!.single.instant, DateTime.utc(2027, 3, 28, 8));
    expect(days['2027-03-29']!.single.projected, isTrue);
  });

  test('a timed occurrence can show on the neighbouring day', () {
    final start = CivilDate(2027, 3, 1);
    final daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);
    final days = CalendarProjection.days(
      [
        task(
          'Night shift',
          due: Due.timed(
            instant: DateTime.utc(2027, 3, 1, 23, 30),
            zone: 'UTC',
            wallTime: '2027-03-01T23:30',
          ),
          recurrence: series(daily, start, time: '23:30', zone: 'UTC'),
        ),
      ],
      CivilDate(2027, 3, 4),
      CivilDate(2027, 3, 5),
      display: (d) => d.toUtc().add(const Duration(hours: 1)),
    );
    // 23:30 UTC on the 3rd and 4th are the 4th and 5th one hour east.
    expect(days.keys, ['2027-03-04', '2027-03-05']);
    expect(
      days['2027-03-04']!.single.instant,
      DateTime.utc(2027, 3, 3, 23, 30),
    );
  });

  test('zones a full day apart still reach the edge of the range', () {
    // 00:30 at UTC+14 shown at UTC-11 is two civil days earlier.
    final start = CivilDate(2027, 3, 1);
    final daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);
    final days = CalendarProjection.days(
      [
        task(
          'Dawn',
          due: Due.timed(
            instant: DateTime.utc(2027, 2, 28, 10, 30),
            zone: 'Pacific/Kiritimati',
            wallTime: '2027-03-01T00:30',
          ),
          recurrence: series(
            daily,
            start,
            time: '00:30',
            zone: 'Pacific/Kiritimati',
          ),
        ),
      ],
      CivilDate(2027, 3, 9),
      CivilDate(2027, 3, 11),
      display: (d) => d.toUtc().subtract(const Duration(hours: 11)),
    );
    expect(days.keys, ['2027-03-09', '2027-03-10', '2027-03-11']);
  });

  test('a far range does not walk forever', () {
    final start = CivilDate(2020, 1, 1);
    final daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);
    final days = CalendarProjection.days(
      [task('Old', due: Due.date(start), recurrence: series(daily, start))],
      CivilDate(2090, 1, 1),
      CivilDate(2090, 1, 31),
      display: utc,
    );
    // 2090 is beyond the examined slots: nothing shown rather than a hang.
    expect(days, isEmpty);
  });
}
