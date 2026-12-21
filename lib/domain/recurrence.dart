import 'task.dart' show CivilDate;

/// Version of the slot arithmetic below. Stored with every schedule segment;
/// bump it only together with new pinned fixtures.
const recurrenceEngineVersion = 1;

enum RecurrenceFrequency { daily, weekly, monthly }

/// Which occurrences an edit of a repeating task applies to.
enum RecurrenceScope { thisOccurrence, thisAndFuture }

const _weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

int _dayNumber(CivilDate d) =>
    DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000;

CivilDate _fromDayNumber(int days) => CivilDate.of(
  DateTime.fromMillisecondsSinceEpoch(days * 86400000, isUtc: true),
);

/// ISO weekday of a civil date: Monday = 1 … Sunday = 7.
int civilWeekday(CivilDate d) => DateTime.utc(d.year, d.month, d.day).weekday;

int compareCivil(CivilDate a, CivilDate b) => _dayNumber(a) - _dayNumber(b);

/// A schedule-based repeat rule. It never depends on when a task was completed.
///
/// "Custom" rules are simply an [interval] above one and/or chosen [weekdays].
final class RecurrenceRule {
  RecurrenceRule({
    required this.frequency,
    this.interval = 1,
    Set<int> weekdays = const {},
    this.monthDay,
    this.until,
    this.count,
  }) : weekdays = Set.unmodifiable(weekdays) {
    if (monthDay != null &&
        (frequency != RecurrenceFrequency.monthly ||
            monthDay! < 1 ||
            monthDay! > 31)) {
      throw ArgumentError('A day of month applies to monthly repeats only.');
    }
    if (interval < 1 || interval > maxInterval) {
      throw ArgumentError('Repeat interval must be 1–$maxInterval.');
    }
    if (weekdays.any((d) => d < 1 || d > 7) ||
        (frequency != RecurrenceFrequency.weekly && weekdays.isNotEmpty)) {
      throw ArgumentError('Weekdays apply to weekly repeats only.');
    }
    if (until != null && count != null) {
      throw ArgumentError('Use an end date or a number of times, not both.');
    }
    if (count != null && (count! < 1 || count! > maxCount)) {
      throw ArgumentError('Repeat count must be 1–$maxCount.');
    }
  }

  static const maxInterval = 999;
  static const maxCount = 10000;

  final RecurrenceFrequency frequency;
  final int interval;

  /// ISO weekdays (Monday = 1). Empty means the weekday of the start date.
  final Set<int> weekdays;

  /// Monthly only: the anchor day of month (1–31) when it differs from the
  /// start date's day, so a segment that starts on a clamped date (28 Feb)
  /// still returns to its anchor (the 31st). Null means the start's day.
  final int? monthDay;

  /// Inclusive last civil date, or null.
  final CivilDate? until;

  /// Total number of slots, including skipped ones, or null.
  final int? count;

  RecurrenceRule withCount(int? value) => RecurrenceRule(
    frequency: frequency,
    interval: interval,
    weekdays: weekdays,
    monthDay: monthDay,
    until: until,
    count: value,
  );

  RecurrenceRule withMonthDay(int? value) => RecurrenceRule(
    frequency: frequency,
    interval: interval,
    weekdays: weekdays,
    monthDay: value,
    until: until,
    count: count,
  );

  Map<String, Object?> toJson() => {
    'frequency': frequency.name,
    'interval': interval,
    'weekdays': weekdays.toList()..sort(),
    'month_day': monthDay,
    'until': until?.toString(),
    'count': count,
  };

  /// Strict: unknown keys, types or values throw.
  factory RecurrenceRule.fromJson(Object? value) {
    final j = (value as Map).cast<String, Object?>();
    const keys = {
      'frequency',
      'interval',
      'weekdays',
      'month_day',
      'until',
      'count',
    };
    if (j.length != keys.length || !j.keys.every(keys.contains)) {
      throw const FormatException('Invalid repeat rule.');
    }
    final days = (j['weekdays'] as List).cast<int>();
    if (days.toSet().length != days.length) {
      throw const FormatException('Invalid repeat rule.');
    }
    return RecurrenceRule(
      frequency: RecurrenceFrequency.values.byName(j['frequency'] as String),
      interval: j['interval'] as int,
      weekdays: days.toSet(),
      monthDay: j['month_day'] as int?,
      until: j['until'] == null ? null : CivilDate.parse(j['until'] as String),
      count: j['count'] as int?,
    );
  }

  /// Short label such as "Daily", "Every 2 weeks on Mon, Thu" or
  /// "Monthly · 5 times".
  String get label {
    final unit = switch (frequency) {
      RecurrenceFrequency.daily => ('Daily', 'days'),
      RecurrenceFrequency.weekly => ('Weekly', 'weeks'),
      RecurrenceFrequency.monthly => ('Monthly', 'months'),
    };
    final days = (weekdays.toList()..sort())
        .map((d) => _weekdayNames[d - 1])
        .join(', ');
    return [
      [
        interval == 1 ? unit.$1 : 'Every $interval ${unit.$2}',
        if (days.isNotEmpty) 'on $days',
      ].join(' '),
      if (until != null) 'until $until',
      if (count != null) '$count time${count == 1 ? '' : 's'}',
    ].join(' · ');
  }
}

/// A rule anchored to a start date and, for timed tasks, a wall time in a
/// named zone. One immutable schedule is stored per series segment.
final class RecurrenceSchedule {
  RecurrenceSchedule({
    required this.rule,
    required this.start,
    this.time,
    this.zone,
  }) {
    if ((time == null) != (zone == null) ||
        (time != null && !_time.hasMatch(time!)) ||
        (zone != null && (zone!.isEmpty || zone!.length > 64))) {
      throw ArgumentError('Invalid repeat time.');
    }
  }

  static final _time = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

  final RecurrenceRule rule;
  final CivilDate start;

  /// Wall time `HH:mm` kept across DST, with its IANA [zone]; both null for
  /// date-only schedules.
  final String? time, zone;

  /// The civil date of slot [ordinal] (0-based), or null when the rule has
  /// ended. Identity is the ordinal; this value never depends on a clock.
  ///
  /// - Daily: every [RecurrenceRule.interval] days from the start.
  /// - Weekly: the chosen weekdays, in weeks counted from the start date's
  ///   Monday-based week; the first slot is the first match on or after start.
  /// - Monthly: the anchor day (the start's day unless the rule names one), clamped to the month's length while
  ///   the anchor is retained (31 Jan → 28/29 Feb → 31 Mar).
  CivilDate? slot(int ordinal) {
    if (ordinal < 0) throw ArgumentError('Ordinal must not be negative.');
    if (rule.count != null && ordinal >= rule.count!) return null;
    final CivilDate date;
    try {
      switch (rule.frequency) {
        case RecurrenceFrequency.daily:
          date = _fromDayNumber(_dayNumber(start) + ordinal * rule.interval);
        case RecurrenceFrequency.weekly:
          final startDay = civilWeekday(start);
          final days =
              (rule.weekdays.isEmpty ? {startDay} : rule.weekdays).toList()
                ..sort();
          final first = days.where((d) => d >= startDay).toList();
          final monday = _dayNumber(start) - (startDay - 1);
          if (ordinal < first.length) {
            date = _fromDayNumber(monday + first[ordinal] - 1);
          } else {
            final rest = ordinal - first.length;
            final week = 1 + rest ~/ days.length;
            date = _fromDayNumber(
              monday + week * rule.interval * 7 + days[rest % days.length] - 1,
            );
          }
        case RecurrenceFrequency.monthly:
          final months =
              start.year * 12 + start.month - 1 + ordinal * rule.interval;
          final year = months ~/ 12, month = months % 12 + 1;
          final length = DateTime.utc(year, month + 1, 0).day;
          final anchor = rule.monthDay ?? start.day;
          date = CivilDate(year, month, anchor < length ? anchor : length);
      }
    } on ArgumentError {
      return null; // Beyond year 9999.
    }
    if (date.year > 9999) return null;
    if (rule.until != null && compareCivil(date, rule.until!) > 0) return null;
    return date;
  }

  /// Stored text of a slot: `YYYY-MM-DD`, or `YYYY-MM-DDTHH:mm` when timed.
  String slotText(CivilDate slot) => time == null ? '$slot' : '${slot}T$time';

  Map<String, Object?> toJson() => {
    'rule': rule.toJson(),
    'start': start.toString(),
    'time': time,
    'zone': zone,
  };

  factory RecurrenceSchedule.fromJson(Object? value) {
    final j = (value as Map).cast<String, Object?>();
    const keys = {'rule', 'start', 'time', 'zone'};
    if (j.length != keys.length || !j.keys.every(keys.contains)) {
      throw const FormatException('Invalid repeat schedule.');
    }
    return RecurrenceSchedule(
      rule: RecurrenceRule.fromJson(j['rule']),
      start: CivilDate.parse(j['start'] as String),
      time: j['time'] as String?,
      zone: j['zone'] as String?,
    );
  }
}

/// One immutable schedule segment of a series. A later edit of the schedule
/// cuts it at [cutoffOrdinal] (exclusive) and adds a new segment.
final class RecurrenceSegment {
  const RecurrenceSegment({
    required this.id,
    required this.schedule,
    required this.engineVersion,
    required this.tzdataVersion,
    this.cutoffOrdinal,
  });
  final String id;
  final RecurrenceSchedule schedule;
  final int engineVersion;
  final String tzdataVersion;
  final int? cutoffOrdinal;
}

/// What the next generated occurrence of a series starts from.
final class RecurrenceTemplate {
  const RecurrenceTemplate({
    required this.title,
    this.description = '',
    this.priority = 0,
    this.estimateMinutes,
    this.tagIds = const [],
    this.milestones = const [],
  });
  final String title, description;
  final int priority;
  final int? estimateMinutes;
  final List<String> tagIds;
  final List<String> milestones;

  Map<String, Object?> toJson() => {
    'title': title,
    'description': description,
    'priority': priority,
    'estimate_minutes': estimateMinutes,
    'tag_ids': tagIds,
    'milestones': milestones,
  };

  factory RecurrenceTemplate.fromJson(Object? value) {
    final j = (value as Map).cast<String, Object?>();
    const keys = {
      'title',
      'description',
      'priority',
      'estimate_minutes',
      'tag_ids',
      'milestones',
    };
    final priority = j['priority'] as int;
    if (j.length != keys.length ||
        !j.keys.every(keys.contains) ||
        priority < 0 ||
        priority > 3) {
      throw const FormatException('Invalid repeat template.');
    }
    return RecurrenceTemplate(
      title: j['title'] as String,
      description: j['description'] as String,
      priority: priority,
      estimateMinutes: j['estimate_minutes'] as int?,
      tagIds: List.unmodifiable((j['tag_ids'] as List).cast<String>()),
      milestones: List.unmodifiable((j['milestones'] as List).cast<String>()),
    );
  }
}

final class RecurrenceSeries {
  const RecurrenceSeries({
    required this.id,
    required this.template,
    required this.segments,
  });
  final String id;
  final RecurrenceTemplate template;

  /// In creation order; only the last may be uncut.
  final List<RecurrenceSegment> segments;
}

/// A task's place in a repeating series.
final class TaskRecurrence {
  const TaskRecurrence({
    required this.seriesId,
    required this.segmentId,
    required this.ordinal,
    required this.schedule,
    required this.originalSlot,
    this.overrides = const {},
    this.skipReason,
    this.isHead = false,
  });
  final String seriesId, segmentId;
  final int ordinal;
  final RecurrenceSchedule schedule;

  /// The slot this occurrence was generated for, even if its due date was
  /// moved since.
  final String originalSlot;

  /// Fields edited for this occurrence only.
  final Map<String, Object?> overrides;
  final String? skipReason;

  /// The newest occurrence of a series that is still running. Only it can
  /// change the series ("this and future").
  final bool isHead;

  RecurrenceRule get rule => schedule.rule;

  Map<String, Object?> toJson() => {
    'series_id': seriesId,
    'segment_id': segmentId,
    'ordinal': ordinal,
    'schedule': schedule.toJson(),
    'original_slot': originalSlot,
    'overrides': overrides,
    'skip_reason': skipReason,
    'is_head': isHead,
  };
}
