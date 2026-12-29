import 'account_sync.dart';
import 'account_task_validation.dart';
import 'recurrence.dart';
import 'reminder.dart';
import 'task.dart' show CivilDate;

/// Value rules of the version 3 groups. The server enforces the same rules in
/// `sync_private.valid_series_*`, `valid_occurrence` and `valid_reminder_rule`.
bool _keys(Object? value, Set<String> keys) =>
    value is Map &&
    value.length == keys.length &&
    value.keys.every(keys.contains);

bool _int(Object? value, int min, int max) =>
    value is int && value >= min && value <= max;

bool _title(Object? value) =>
    value is String && value.trim().isNotEmpty && value.trim().length <= 500;

/// The schedule, or null when [value] is not one.
RecurrenceSchedule? accountSchedule(Object? value) {
  try {
    return RecurrenceSchedule.fromJson(value);
  } on Object {
    return null;
  }
}

/// `{segment_id, first_task_id, schedule, engine_version, tzdata_version}`:
/// the one running segment of a series, changed as a whole.
bool validAccountSeriesSchedule(Object? value) =>
    _keys(value, const {
      'segment_id',
      'first_task_id',
      'schedule',
      'engine_version',
      'tzdata_version',
    }) &&
    isAccountUuid((value as Map)['segment_id']) &&
    isAccountUuid(value['first_task_id']) &&
    _int(value['engine_version'], 1, 1000) &&
    value['tzdata_version'] is String &&
    (value['tzdata_version'] as String).isNotEmpty &&
    (value['tzdata_version'] as String).length <= 64 &&
    accountSchedule(value['schedule']) != null;

/// What later occurrences start from. The description is a separate group so
/// that a long one and the rest never share one 64-KiB operation.
bool validAccountSeriesTemplate(Object? value) =>
    _keys(value, const {
      'title',
      'priority',
      'estimate_minutes',
      'tag_ids',
      'milestones',
    }) &&
    _title((value as Map)['title']) &&
    _int(value['priority'], 0, 3) &&
    validAccountEstimate(value['estimate_minutes']) &&
    validAccountMilestoneOrder({'ordered_ids': value['tag_ids']}) &&
    value['milestones'] is List &&
    (value['milestones'] as List).every(_title);

final _dateSlot = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final _timedSlot = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$');

/// A task's immutable place in a series. The schedule is embedded so that an
/// occurrence keeps its meaning after the series moved to another segment.
bool validAccountOccurrence(Object? value) {
  if (!_keys(value, const {
    'series_id',
    'segment_id',
    'ordinal',
    'slot',
    'schedule',
  })) {
    return false;
  }
  final json = value as Map;
  final schedule = accountSchedule(json['schedule']);
  final slot = json['slot'];
  return isAccountUuid(json['series_id']) &&
      isAccountUuid(json['segment_id']) &&
      _int(json['ordinal'], 0, 10000000) &&
      schedule != null &&
      slot is String &&
      (schedule.time == null ? _dateSlot : _timedSlot).hasMatch(slot) &&
      _date(slot.substring(0, 10));
}

bool _date(String value) {
  try {
    CivilDate.parse(value);
    return true;
  } on Object {
    return false;
  }
}

bool validAccountSnooze(Object? value) =>
    value == null || _int(value, -8640000000000000, 8640000000000000);

bool validAccountReminderRule(Object? value) {
  try {
    ReminderRule.fromJson(value);
    return true;
  } on Object {
    return false;
  }
}
