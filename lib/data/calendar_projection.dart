import '../domain/task.dart';
import 'time_policy.dart';

/// One line on a calendar day.
final class CalendarEntry {
  const CalendarEntry({
    required this.day,
    required this.task,
    this.instant,
    this.projected = false,
  });

  /// The day this entry is shown on, in the display zone.
  final CivilDate day;

  /// The task itself, or for a [projected] entry the current occurrence of
  /// the series it will come from.
  final Task task;

  /// Set for a timed due value.
  final DateTime? instant;

  /// A future occurrence of a repeating task that is not created yet. It
  /// becomes a task when the occurrences before it are completed or skipped.
  final bool projected;
}

/// Places tasks, and the future occurrences of repeating tasks, on days.
/// Pure: the same tasks and range always give the same result. Nothing is
/// stored.
abstract final class CalendarProjection {
  /// Most slots examined per series for one range.
  static const maxSlots = 5000;

  static int _compare(CalendarEntry a, CalendarEntry b) {
    // Whole-day entries first, then by time, then by title.
    if ((a.instant == null) != (b.instant == null)) {
      return a.instant == null ? -1 : 1;
    }
    final byTime = a.instant == null ? 0 : a.instant!.compareTo(b.instant!);
    if (byTime != 0) return byTime;
    final byTitle = a.task.title.compareTo(b.task.title);
    return byTitle != 0 ? byTitle : a.task.id.compareTo(b.task.id);
  }

  /// Entries from [from] to [to] inclusive, keyed by `YYYY-MM-DD`. A timed
  /// due value falls on its day in the zone that [display] converts to
  /// (the device zone by default).
  static Map<String, List<CalendarEntry>> days(
    List<Task> tasks,
    CivilDate from,
    CivilDate to, {
    DateTime Function(DateTime)? display,
  }) {
    final local = display ?? (d) => d.toLocal();
    final first = '$from', last = '$to';
    final result = <String, List<CalendarEntry>>{};
    void add(CalendarEntry entry) {
      final key = '${entry.day}';
      if (key.compareTo(first) < 0 || key.compareTo(last) > 0) return;
      (result[key] ??= []).add(entry);
    }

    for (final task in tasks) {
      final day = task.due.day(local);
      if (day == null) continue;
      add(
        CalendarEntry(
          day: CivilDate.parse(day),
          task: task,
          instant: task.due.instant,
        ),
      );
      final rec = task.recurrence;
      if (rec == null ||
          !rec.isHead ||
          rec.skipReason != null ||
          !task.status.isOpen) {
        continue;
      }
      final schedule = rec.schedule;
      for (var i = 1; i <= maxSlots; i++) {
        final slot = schedule.slot(rec.ordinal + i);
        if (slot == null) break;
        if (schedule.time == null) {
          if ('$slot'.compareTo(last) > 0) break;
          add(CalendarEntry(day: slot, task: task, projected: true));
          continue;
        }
        // A wall time in the schedule's zone can fall up to two days away
        // in the display zone, so look two days either side of the range.
        if ('$slot'.compareTo(last) > 0 &&
            DateTime.utc(
                  slot.year,
                  slot.month,
                  slot.day,
                ).difference(DateTime.utc(to.year, to.month, to.day)).inDays >
                2) {
          break;
        }
        if (DateTime.utc(
              from.year,
              from.month,
              from.day,
            ).difference(DateTime.utc(slot.year, slot.month, slot.day)).inDays >
            2) {
          continue; // Well before the range: no need to resolve its time.
        }
        final DateTime instant;
        try {
          instant = TimePolicy.resolve(
            '$slot',
            schedule.time!,
            schedule.zone!,
          ).instant!;
        } on FormatException {
          break; // A zone this build does not know: show nothing guessed.
        }
        add(
          CalendarEntry(
            day: CivilDate.of(local(instant)),
            task: task,
            instant: instant,
            projected: true,
          ),
        );
      }
    }
    for (final entries in result.values) {
      entries.sort(_compare);
    }
    return result;
  }
}
