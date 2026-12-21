/// How far before the due value a reminder fires.
///
/// [minutes] is elapsed time before the due instant. [days] is whole calendar
/// days earlier at the same wall-clock time in the reference zone, so "one
/// day before" stays at the same time of day across a daylight-saving change
/// while "24 hours before" does not.
enum ReminderUnit { minutes, days }

/// One reminder of a task, relative to its due value.
///
/// A timed due value is its own reference. A date-only due value has no time
/// of day, so the rule carries one: [time] in the named [zone], captured when
/// the reminder was added. Travel does not move it.
final class ReminderRule {
  const ReminderRule({
    this.id,
    required this.unit,
    required this.value,
    this.time = defaultTime,
    required this.zone,
  });

  /// Strict: unknown keys and wrong types are rejected, never repaired.
  factory ReminderRule.fromJson(Object? json, {String? id}) {
    if (json is! Map ||
        json.length != 4 ||
        json['unit'] is! String ||
        json['value'] is! int ||
        json['time'] is! String ||
        json['zone'] is! String) {
      throw const FormatException('Invalid reminder.');
    }
    final unit = ReminderUnit.values
        .where((u) => u.name == json['unit'])
        .firstOrNull;
    if (unit == null) throw const FormatException('Invalid reminder unit.');
    final rule = ReminderRule(
      id: id,
      unit: unit,
      value: json['value'] as int,
      time: json['time'] as String,
      zone: json['zone'] as String,
    );
    try {
      rule.validate();
    } on ArgumentError catch (e) {
      throw FormatException('${e.message}');
    }
    return rule;
  }

  static const defaultTime = '09:00';
  static const maxPerTask = 5;

  /// Four weeks, the furthest a reminder is scheduled ahead of time.
  static const maxMinutes = 40320;
  static const maxDays = 365;

  final String? id;
  final ReminderUnit unit;

  /// Zero minutes means at the due time.
  final int value;

  /// HH:mm reference time for a date-only due value.
  final String time;

  /// IANA zone of [time].
  final String zone;

  /// Two rules with the same key fire at the same moment for the same task.
  String get key => '${unit.name}:$value';

  void validate() {
    final ok = switch (unit) {
      ReminderUnit.minutes => value >= 0 && value <= maxMinutes,
      ReminderUnit.days => value >= 1 && value <= maxDays,
    };
    if (!ok) {
      throw ArgumentError(
        'A reminder can be up to $maxMinutes minutes or $maxDays days before.',
      );
    }
    if (!RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(time)) {
      throw ArgumentError('Use HH:mm (24-hour time) for the reminder time.');
    }
    if (zone.isEmpty || zone.length > 64) {
      throw ArgumentError('Choose a valid IANA time zone for the reminder.');
    }
  }

  Map<String, Object?> toJson() => {
    'unit': unit.name,
    'value': value,
    'time': time,
    'zone': zone,
  };

  String get label {
    String count(int n, String word) => '$n $word${n == 1 ? '' : 's'} before';
    if (unit == ReminderUnit.days) return count(value, 'day');
    if (value == 0) return 'At due time';
    if (value % 60 == 0) return count(value ~/ 60, 'hour');
    return count(value, 'minute');
  }

  /// Checks a task's whole list: the cap and no two at the same offset.
  static void validateAll(List<ReminderRule> rules) {
    if (rules.length > maxPerTask) {
      throw ArgumentError('A task can have up to $maxPerTask reminders.');
    }
    final keys = <String>{}, ids = <String>{};
    for (final rule in rules) {
      rule.validate();
      if (!keys.add(rule.key)) {
        throw ArgumentError('Two reminders are set for the same time.');
      }
      if (rule.id != null && !ids.add(rule.id!)) {
        throw ArgumentError('Duplicate reminder.');
      }
    }
  }
}
