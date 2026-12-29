import 'package:flutter/material.dart';

import '../data/recurrence_plan.dart';
import '../domain/task.dart';
import 'reminder_dialogs.dart' show localStamp;
import 'theme.dart';

CivilDate civilPlus(CivilDate d, int days) =>
    CivilDate.of(DateTime.utc(d.year, d.month, d.day + days));

/// Asks which day to move a task to. Null when dismissed.
Future<CivilDate?> askNewDay(BuildContext context, Task task) async {
  final today = CivilDate.of(DateTime.now());
  final l10n = MaterialLocalizations.of(context);
  final nextWeek = civilPlus(today, 7);
  final choice = await showDialog<Object>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Move to date'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(
            task.recurrence != null
                ? 'Only this occurrence moves. Edit the task to change its '
                      'schedule.'
                : task.due.instant != null
                ? 'The time stays the same.'
                : 'Reminders follow the new date.',
          ),
        ),
        for (final (label, day) in [
          ('Today', today),
          ('Tomorrow', civilPlus(today, 1)),
          (
            'In a week, ${l10n.formatMediumDate(DateTime(nextWeek.year, nextWeek.month, nextWeek.day))}',
            nextWeek,
          ),
        ])
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, day),
            child: Text(label),
          ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, 'pick'),
          child: const Text('Pick a date…'),
        ),
      ],
    ),
  );
  if (choice is CivilDate) return choice;
  if (choice != 'pick' || !context.mounted) return null;
  final shown = task.due.day((d) => d.toLocal());
  final from = shown == null ? today : CivilDate.parse(shown);
  final picked = await showDatePicker(
    context: context,
    initialDate: DateTime(from.year, from.month, from.day),
    firstDate: DateTime(1),
    lastDate: DateTime(9999, 12, 31),
    helpText: 'Move to date',
  );
  return picked == null ? null : CivilDate.of(picked);
}

/// Up to [count] due values of [schedule] from slot [first], or fewer when
/// the rule ends. Nothing is guessed for a zone this build does not know.
List<Due> upcomingDues(RecurrenceSchedule schedule, int first, int count) {
  final result = <Due>[];
  try {
    for (var i = first; i < first + count; i++) {
      final slot = schedule.slot(i);
      if (slot == null) break;
      result.add(RecurrencePlan.slotDue(schedule, slot));
    }
  } on FormatException {
    return result;
  }
  return result;
}

String dueText(BuildContext context, Due due) {
  final local = due.instant?.toLocal();
  final date = due.date ?? CivilDate.of(local!);
  final day = MaterialLocalizations.of(context)
      .formatFullDate(DateTime(date.year, date.month, date.day));
  return local == null
      ? day
      : '$day, ${localStamp(due.instant!).substring(11)}';
}

/// The dates a repeating task comes next, computed from its rule.
Future<void> showUpcomingDates(
  BuildContext context, {
  required String title,
  required RecurrenceSchedule schedule,
  required int first,
}) => showDialog<void>(
  context: context,
  builder: (_) =>
      _UpcomingDialog(title: title, schedule: schedule, first: first),
);

class _UpcomingDialog extends StatefulWidget {
  const _UpcomingDialog({
    required this.title,
    required this.schedule,
    required this.first,
  });
  final String title;
  final RecurrenceSchedule schedule;
  final int first;
  @override
  State<_UpcomingDialog> createState() => _UpcomingDialogState();
}

class _UpcomingDialogState extends State<_UpcomingDialog> {
  static const _step = 10, _max = 100;
  int count = _step;

  @override
  Widget build(BuildContext context) {
    final dues = upcomingDues(widget.schedule, widget.first, count);
    final muted = TextStyle(color: context.tokens.muted);
    return AlertDialog(
      title: const Text('Next dates'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${widget.title} · ${widget.schedule.rule.label}'),
          const SizedBox(height: 12),
          if (dues.isEmpty) const Text('No later dates: the repeat has ended.'),
          for (final due in dues)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(dueText(context, due)),
            ),
          if (dues.isNotEmpty && dues.length < count)
            Text('The repeat ends there.', style: muted),
          const SizedBox(height: 12),
          Text(
            'Each becomes a task when the one before it is completed or '
            'skipped.',
            style: muted,
          ),
          if (dues.length == count && count < _max)
            TextButton(
              onPressed: () => setState(() => count += _step),
              child: const Text('Show $_step more'),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
