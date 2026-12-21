import '../domain/task.dart';
import 'time_policy.dart';

/// One notification this device should have registered with the OS.
final class PlannedReminder {
  const PlannedReminder({
    required this.logicalKey,
    required this.taskId,
    required this.at,
    required this.title,
    required this.body,
  });

  /// Stable across reconciliations: `rule:<id>` or `snooze:<task id>`.
  final String logicalKey;
  final String taskId;
  final DateTime at;
  final String title, body;

  /// Changes whenever the registered notification would look or fire
  /// differently, so an edit replaces the registration.
  String get fingerprint => '${at.millisecondsSinceEpoch}|$title|$body';
}

final class ReminderPlan {
  const ReminderPlan(this.items, {this.coverageThrough, this.eligible = 0});

  /// Soonest first.
  final List<PlannedReminder> items;

  /// Set when not every future reminder fits: reminders are registered only
  /// up to this instant until the next reconciliation.
  final DateTime? coverageThrough;

  /// Future reminders that exist, whether or not they fit.
  final int eligible;
}

/// Computes the desired notifications from committed tasks. Pure: the same
/// tasks and clock always give the same plan.
abstract final class ReminderPlanner {
  /// The accepted conservative bound (ADR 006): the nearest 48 within 30
  /// days. Reconciliation on launch, resume and every change refills it.
  static const limit = 48;
  static const horizon = Duration(days: 30);

  /// When [rule] fires for [due], or null for an undated task.
  static DateTime? fireAt(Due due, ReminderRule rule) {
    final String day, time, zone;
    if (due.date != null) {
      day = '${due.date}';
      time = rule.time;
      zone = rule.zone;
    } else if (due.instant != null) {
      day = due.wallTime!.substring(0, 10);
      time = due.wallTime!.substring(11);
      zone = due.zone!;
    } else {
      return null;
    }
    try {
      if (rule.unit == ReminderUnit.days) {
        // Calendar days earlier at the same wall time. A time skipped by a
        // DST change moves forward by the gap; a repeated one is the earlier.
        final d = CivilDate.parse(day);
        final earlier = DateTime.utc(d.year, d.month, d.day - rule.value);
        return TimePolicy.resolve(
          '${CivilDate.of(earlier)}',
          time,
          zone,
        ).instant;
      }
      final reference =
          due.instant ?? TimePolicy.resolve(day, time, zone).instant!;
      return reference.subtract(Duration(minutes: rule.value));
    } on FormatException {
      // A zone unknown to the bundled rules: no guess, no notification.
      return null;
    } on ArgumentError {
      return null;
    }
  }

  static ReminderPlan plan(
    Iterable<Task> tasks,
    DateTime now, {
    String Function(Task task)? describe,
  }) {
    final end = now.add(horizon);
    final all = <PlannedReminder>[];
    for (final task in tasks) {
      if (!task.status.isOpen) continue;
      final body = describe?.call(task) ?? 'Reminder';
      final snooze = task.snoozedUntil;
      final times = <int>{};
      if (snooze != null && snooze.isAfter(now)) {
        times.add(snooze.millisecondsSinceEpoch);
        all.add(
          PlannedReminder(
            logicalKey: 'snooze:${task.id}',
            taskId: task.id,
            at: snooze,
            title: task.title,
            body: body,
          ),
        );
      }
      for (final rule in task.reminders) {
        final at = fireAt(task.due, rule);
        if (at == null || !at.isAfter(now)) continue;
        // A snooze replaces every reminder up to its instant, and one that
        // falls on the same instant is the same alert.
        if (snooze != null && !at.isAfter(snooze)) continue;
        if (!times.add(at.millisecondsSinceEpoch)) continue;
        all.add(
          PlannedReminder(
            logicalKey: 'rule:${rule.id}',
            taskId: task.id,
            at: at,
            title: task.title,
            body: body,
          ),
        );
      }
    }
    all.sort((a, b) {
      final order = a.at.compareTo(b.at);
      return order != 0 ? order : a.logicalKey.compareTo(b.logicalKey);
    });
    final within = [
      for (final r in all)
        if (!r.at.isAfter(end)) r,
    ];
    final items = within.take(limit).toList();
    return ReminderPlan(
      List.unmodifiable(items),
      eligible: all.length,
      coverageThrough: items.length == all.length
          ? null
          : within.length > limit
          ? items.last.at
          : end,
    );
  }
}
