import 'tag_normalization.dart';
import 'task.dart';

/// What a line of quick-add text means. Pure: the same text, day and time
/// always give the same result. Nothing is saved or looked up here.
///
/// Recognised, in any order and any letter case:
/// - `#home` adds a tag;
/// - `!high`, `!medium` (`!med`) and `!low` set the priority;
/// - `today`, `tomorrow`, a full weekday name, `next friday`, `in 3 days`,
///   `in 2 weeks`, `31 dec`, `dec 31 2027` or `2026-12-31` set the date;
/// - `5pm`, `5:30 pm`, `17:30` or `at noon` set the time.
///
/// A date or time may follow `on`, `by`, `due` or `at`. When there are two
/// dates, times or priorities, the last one counts and the others stay in the
/// title. Text that would leave no title is kept as typed.
final class QuickAdd {
  const QuickAdd({
    required this.title,
    this.date,
    this.time,
    this.priority,
    this.tags = const [],
  });

  /// The text exactly as typed, with nothing recognised.
  factory QuickAdd.literal(String text) => QuickAdd(title: text.trim());

  final String title;
  final CivilDate? date;

  /// Wall time `HH:mm`; the date is always set when this is.
  final String? time;
  final TaskPriority? priority;

  /// Tag names as typed, without `#`, each once.
  final List<String> tags;

  bool get hasDetails =>
      date != null || time != null || priority != null || tags.isNotEmpty;

  static const _weekdays = {
    'monday': 1,
    'tuesday': 2,
    'wednesday': 3,
    'thursday': 4,
    'friday': 5,
    'saturday': 6,
    'sunday': 7,
  };
  static const _months = {
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
  };
  static const _month =
      r'(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|'
      r'aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|'
      r'dec(?:ember)?)';
  static const _day = r'(\d{1,2})(?:st|nd|rd|th)?';

  static RegExp _phrase(String lead, String body) => RegExp(
    '(?<=^|\\s)(?:(?:$lead)\\s+)?(?:$body)(?=\$|\\s)',
    caseSensitive: false,
    unicode: true,
  );

  static final _dates = _phrase(
    'on|by|due',
    r'(?<rel>today|tomorrow)|'
        r'(?:(?<next>next)\s+)?'
        '(?<week>${_weekdays.keys.join('|')})|'
        r'in\s+(?<n>\d{1,3})\s+(?<unit>days?|weeks?)|'
        r'(?<iso>\d{4}-\d{2}-\d{2})|'
        '(?<dm>$_day\\s+$_month(?:\\s+(\\d{4}))?)|'
        '(?<md>$_month\\s+$_day(?:\\s+(\\d{4}))?)',
  );
  static final _times = _phrase(
    'at|by',
    r'(?<h12>\d{1,2})(?::(?<m12>\d{2}))?\s?(?<half>am|pm)|'
        r'(?<h24>\d{1,2}):(?<m24>\d{2})',
  );
  static final _noon = _phrase('', r'(?:at|by)\s+noon');
  static final _priorities = _phrase('', '!(high|medium|med|low)');
  static final _tags = _phrase(
    '',
    r'#([\p{L}\p{N}_/&.-]*[\p{L}][\p{L}\p{N}_/&.-]*)',
  );

  /// Reads [text] at the local time [now]. A [date] chosen by hand wins:
  /// dates in the text then stay in the title. A time without a date is the
  /// next time the clock shows it.
  factory QuickAdd.parse(String text, DateTime now, {CivilDate? date}) {
    final taken = <(int, int)>[];
    bool free(Match m) => !taken.any((t) => m.start < t.$2 && t.$1 < m.end);

    /// The last match of [pattern] that [read] can make sense of.
    T? last<T>(RegExp pattern, T? Function(RegExpMatch) read) {
      for (final m in pattern.allMatches(text).toList().reversed) {
        if (!free(m)) continue;
        if (read(m) case final value?) {
          taken.add((m.start, m.end));
          return value;
        }
      }
      return null;
    }

    final tags = <String>[], seen = <String>{};
    for (final m in _tags.allMatches(text)) {
      final name = m[1]!.replaceAll(RegExp(r'[.&/-]+$'), '');
      if (name.isEmpty || name.length > 80) continue;
      taken.add((m.start, m.end));
      if (seen.add(normalizedTagName(name))) tags.add(name);
    }
    final priority = last(
      _priorities,
      (m) => switch (m[1]!.toLowerCase()) {
        'high' => TaskPriority.high,
        'low' => TaskPriority.low,
        _ => TaskPriority.medium,
      },
    );
    final day = date ?? last(_dates, (m) => _dateOf(m, now));
    final time = last(_times, _timeOf) ?? last(_noon, (_) => '12:00');

    taken.sort((a, b) => a.$1.compareTo(b.$1));
    final title = StringBuffer();
    var at = 0;
    for (final (start, end) in taken) {
      title.write(text.substring(at, start));
      at = end;
    }
    title.write(text.substring(at));
    final clean = title.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (taken.isEmpty || clean.isEmpty) {
      return QuickAdd(title: text.trim(), date: date);
    }
    return QuickAdd(
      title: clean,
      date: day ?? (time == null ? null : _nextAt(time, now)),
      time: time,
      priority: priority,
      tags: List.unmodifiable(tags),
    );
  }

  static CivilDate _nextAt(String time, DateTime now) {
    String two(int v) => v.toString().padLeft(2, '0');
    final passed = time.compareTo('${two(now.hour)}:${two(now.minute)}') <= 0;
    return _plus(now, passed ? 1 : 0);
  }

  static CivilDate _plus(DateTime now, int days) =>
      CivilDate.of(DateTime.utc(now.year, now.month, now.day + days));

  static CivilDate? _dateOf(RegExpMatch m, DateTime now) {
    try {
      if (m.namedGroup('rel') case final rel?) {
        return _plus(now, rel.toLowerCase() == 'today' ? 0 : 1);
      }
      if (m.namedGroup('week') case final name?) {
        // Case-insensitive matching also accepts letters such as "ſ".
        final weekday = _weekdays[name.toLowerCase()];
        if (weekday == null) return null;
        // "friday" is the first one after today; "next friday" is the one in
        // the week that starts next Monday.
        if (m.namedGroup('next') != null) {
          return _plus(now, 7 - now.weekday + weekday);
        }
        final ahead = (weekday - now.weekday) % 7;
        return _plus(now, ahead == 0 ? 7 : ahead);
      }
      if (m.namedGroup('n') case final n?) {
        final weeks = m.namedGroup('unit')!.toLowerCase().startsWith('w');
        return _plus(now, int.parse(n) * (weeks ? 7 : 1));
      }
      if (m.namedGroup('iso') case final iso?) return CivilDate.parse(iso);
      final written = m.namedGroup('dm') ?? m.namedGroup('md')!;
      final numbers = RegExp(r'\d+').allMatches(written).toList();
      final month = RegExp('[a-z]{3}', caseSensitive: false)
          .allMatches(written)
          .map((w) => _months[w[0]!.toLowerCase()])
          .nonNulls
          .firstOrNull;
      if (month == null) return null;
      final day = int.parse(numbers.first[0]!);
      if (numbers.length > 1) {
        return CivilDate(int.parse(numbers[1][0]!), month, day);
      }
      // Without a year: the next time that day comes, today included.
      final today = '${CivilDate.of(now)}';
      for (var year = now.year; year <= now.year + 8; year++) {
        try {
          final candidate = CivilDate(year, month, day);
          if ('$candidate'.compareTo(today) >= 0) return candidate;
        } on ArgumentError {
          continue; // 29 February in a common year.
        }
      }
      return null;
    } on ArgumentError {
      return null; // Not a real date: it stays in the title.
    }
  }

  static String? _timeOf(RegExpMatch m) {
    final half = m.namedGroup('half')?.toLowerCase();
    var hour = int.parse(m.namedGroup('h12') ?? m.namedGroup('h24')!);
    final minute = int.parse(m.namedGroup('m12') ?? m.namedGroup('m24') ?? '0');
    if (minute > 59) return null;
    if (half == null) {
      if (hour > 23) return null;
    } else {
      if (hour < 1 || hour > 12) return null;
      hour = hour % 12 + (half == 'pm' ? 12 : 0);
    }
    return '${hour.toString().padLeft(2, '0')}:'
        '${minute.toString().padLeft(2, '0')}';
  }
}
