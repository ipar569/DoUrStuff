import '../domain/task.dart';
import 'time_policy.dart';

/// Schedule rules shared by guest and account repeating tasks. Pure: what
/// they store and how it replicates stays in their repositories.
abstract final class RecurrencePlan {
  static RecurrenceTemplate templateOf(Task task) => RecurrenceTemplate(
    title: task.title,
    description: task.description,
    priority: task.priority.index,
    estimateMinutes: task.estimateMinutes,
    tagIds: task.tags.map((t) => t.id).toList()..sort(),
    milestones: [for (final s in task.milestones) s.title],
  );

  static RecurrenceSchedule scheduleFor(RecurrenceRule rule, Due due) =>
      RecurrenceSchedule(
        rule: rule,
        start: due.date ?? CivilDate.parse(due.wallTime!.substring(0, 10)),
        time: due.wallTime?.substring(11),
        zone: due.zone,
      );

  /// Date-only slots stay civil dates. Timed slots keep their wall time in
  /// the named zone: a DST gap advances by the gap, a repeated time resolves
  /// to the earlier instant.
  static Due slotDue(RecurrenceSchedule schedule, CivilDate slot) =>
      schedule.time == null
      ? Due.date(slot)
      : TimePolicy.resolve('$slot', schedule.time!, schedule.zone!);

  /// The segment that starts with a task due [due], and that task's due
  /// value: an occurrence is always on a slot of its own segment, so a start
  /// that is not one (weekly on other days) moves to the first slot.
  ///
  /// [from] is the occurrence being rescheduled, or null for a new series.
  /// [dueChanged] says whether the edit moved its due value.
  static (RecurrenceSchedule, Due) segment({
    required RecurrenceRule rule,
    required Due due,
    TaskRecurrence? from,
    bool dueChanged = false,
  }) {
    var effective = rule;
    if (from != null && rule.count != null && rule.count == from.rule.count) {
      // Slots already used keep counting toward an unchanged total.
      effective = rule.withCount(rule.count! - from.ordinal);
    }
    final monthly = effective.frequency == RecurrenceFrequency.monthly;
    final RecurrenceSchedule schedule;
    if (from != null && !dueChanged) {
      // Only the rule changed: continue from this occurrence's own slot
      // and keep the monthly anchor, even if its due date was moved or
      // clamped (31 Jan → 28 Feb must return to the 31st).
      final start = CivilDate.parse(from.originalSlot.substring(0, 10));
      if (monthly) {
        final anchor = from.rule.frequency == RecurrenceFrequency.monthly
            ? from.rule.monthDay ?? from.schedule.start.day
            : null;
        // Named only when it differs from the start's own day.
        effective = effective.withMonthDay(
          anchor != null && anchor > start.day ? anchor : null,
        );
      }
      schedule = RecurrenceSchedule(
        rule: effective,
        start: start,
        time: from.schedule.time,
        zone: from.schedule.zone,
      );
    } else {
      // A new or moved due value is the new start and the new anchor.
      schedule = scheduleFor(
        monthly ? effective.withMonthDay(null) : effective,
        due,
      );
    }
    final first = schedule.slot(0);
    if (first == null) {
      throw ArgumentError(
        'This repeat rule has no occurrences. Check when it ends.',
      );
    }
    return (
      schedule,
      '$first' == '${schedule.start}' ? due : slotDue(schedule, first),
    );
  }

  /// Nearest the due time first; days sort after minutes of the same size.
  static int byOffset(ReminderRule a, ReminderRule b) {
    int weight(ReminderRule r) =>
        r.unit == ReminderUnit.days ? r.value * 1440 + 1 : r.value * 2;
    final order = weight(a).compareTo(weight(b));
    return order != 0 ? order : (a.id ?? '').compareTo(b.id ?? '');
  }
}
