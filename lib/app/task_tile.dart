import 'package:flutter/material.dart';

import '../domain/task.dart';
import 'task_editor.dart' show dueLabel;
import 'theme.dart';

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// A short due label relative to [now], such as "Today" or "Fri 14:30".
/// Day differences use calendar arithmetic, so DST changes cannot shift them.
String friendlyDue(Due due, DateTime at, MaterialLocalizations l10n) {
  final now = at.toLocal();
  final local = due.instant?.toLocal();
  final date = due.date ?? (local == null ? null : CivilDate.of(local));
  if (date == null) return 'No due date';
  final days = DateTime.utc(
    date.year,
    date.month,
    date.day,
  ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  final day = DateTime(date.year, date.month, date.day);
  final label = switch (days) {
    0 => 'Today',
    1 => 'Tomorrow',
    -1 => 'Yesterday',
    > 1 && < 7 => _weekdays[day.weekday - 1],
    _ =>
      '${l10n.formatShortMonthDay(day)}${date.year == now.year ? '' : ', ${date.year}'}',
  };
  if (local == null) return label;
  String two(int v) => v.toString().padLeft(2, '0');
  return '$label ${two(local.hour)}:${two(local.minute)}';
}

class TaskTile extends StatelessWidget {
  const TaskTile({
    super.key,
    required this.task,
    required this.now,
    required this.selecting,
    required this.selected,
    required this.busy,
    required this.onChecked,
    required this.onOpen,
    required this.onDelete,
    this.onSkip,
    this.onSnooze,
    this.onClearSnooze,
  });

  final Task task;
  final DateTime now;
  final bool selecting, selected, busy;
  final ValueChanged<bool> onChecked;
  final VoidCallback onOpen, onDelete;

  /// Offered for an open occurrence of a repeating task.
  final VoidCallback? onSkip;

  /// Offered for an open task; the due value never changes.
  final VoidCallback? onSnooze, onClearSnooze;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = context.tokens;
    final done = task.status == TaskStatus.completed;
    final inactive = !task.status.isOpen;
    final overdue = task.overdue(now, (d) => d.toLocal());
    final snoozed =
        task.status.isOpen && (task.snoozedUntil?.isAfter(now) ?? false);
    final priorityColor = switch (task.priority) {
      TaskPriority.high => tokens.priorityHigh,
      TaskPriority.medium => tokens.priorityMedium,
      TaskPriority.low => tokens.priorityLow,
      TaskPriority.none => scheme.outline,
    };
    final steps = task.milestones;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: inactive ? scheme.surfaceContainerLowest : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              label: selecting
                  ? 'Select ${task.title}'
                  : done
                  ? 'Reopen ${task.title}'
                  : 'Complete ${task.title}',
              child: Checkbox(
                value: selecting ? selected : done,
                activeColor: selecting ? scheme.primary : tokens.success,
                checkColor: scheme.surface,
                shape: const CircleBorder(),
                side: WidgetStateBorderSide.resolveWith(
                  (states) =>
                      selecting ||
                          states.contains(WidgetState.disabled) ||
                          states.contains(WidgetState.selected)
                      ? null
                      : BorderSide(color: priorityColor, width: 2),
                ),
                onChanged: busy ? null : (v) => onChecked(v ?? false),
              ),
            ),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                onTap: onOpen,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: 4,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: inactive ? tokens.muted : null,
                          decoration: inactive
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (task.status != TaskStatus.todo)
                            _Meta(
                              icon: switch (task.status) {
                                TaskStatus.completed =>
                                  Icons.check_circle_outline,
                                TaskStatus.cancelled => Icons.block,
                                _ => Icons.timelapse,
                              },
                              label: task.status.label,
                              color: switch (task.status) {
                                TaskStatus.completed => tokens.success,
                                TaskStatus.inProgress => scheme.primary,
                                _ => tokens.muted,
                              },
                              filled: true,
                            ),
                          if (task.due.kind != 'none')
                            Tooltip(
                              message: dueLabel(task.due),
                              child: _Meta(
                                icon: overdue
                                    ? Icons.error_outline
                                    : Icons.event_outlined,
                                label:
                                    '${overdue ? 'Overdue · ' : ''}${friendlyDue(task.due, now, MaterialLocalizations.of(context))}',
                                color: overdue ? tokens.danger : tokens.muted,
                                filled: overdue,
                              ),
                            ),
                          if (task.recurrence != null)
                            _Meta(
                              icon: Icons.repeat,
                              label: 'Repeats ${task.recurrence!.rule.label}',
                              color: tokens.muted,
                            ),
                          if (snoozed)
                            _Meta(
                              icon: Icons.snooze,
                              label:
                                  'Snoozed until ${friendlyDue(Due.timed(instant: task.snoozedUntil!, zone: 'UTC', wallTime: ''), now, MaterialLocalizations.of(context))}',
                              color: tokens.muted,
                            )
                          else if (task.reminders.isNotEmpty &&
                              task.status.isOpen)
                            _Meta(
                              icon: Icons.notifications_outlined,
                              label: task.reminders.length == 1
                                  ? '1 reminder'
                                  : '${task.reminders.length} reminders',
                              color: tokens.muted,
                            ),
                          if (task.priority != TaskPriority.none)
                            _Meta(
                              icon: Icons.flag_outlined,
                              label: switch (task.priority) {
                                TaskPriority.high => 'High',
                                TaskPriority.medium => 'Medium',
                                _ => 'Low',
                              },
                              color: priorityColor,
                            ),
                          if (task.estimateMinutes != null)
                            _Meta(
                              icon: Icons.schedule,
                              label: '${task.estimateMinutes} min',
                              color: tokens.muted,
                            ),
                          if (steps.isNotEmpty)
                            _Meta(
                              icon: Icons.checklist,
                              label:
                                  '${steps.where((s) => s.completedAt != null).length}/${steps.length} steps',
                              color: tokens.muted,
                            ),
                          for (final tag in task.tags)
                            _Meta(
                              label: '#${tag.name}',
                              color: scheme.onSecondaryContainer,
                              background: scheme.secondaryContainer,
                              filled: true,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Task actions',
              iconColor: tokens.muted,
              onSelected: (v) {
                if (v == 'edit') onOpen();
                if (v == 'delete') onDelete();
                if (v == 'skip') onSkip?.call();
                if (v == 'snooze') onSnooze?.call();
                if (v == 'unsnooze') onClearSnooze?.call();
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Edit task')),
                if (onSkip != null &&
                    task.recurrence != null &&
                    task.status.isOpen)
                  const PopupMenuItem(
                    value: 'skip',
                    child: Text('Skip this occurrence'),
                  ),
                if (onSnooze != null && task.status.isOpen)
                  const PopupMenuItem(
                    value: 'snooze',
                    child: Text('Snooze reminders…'),
                  ),
                if (onClearSnooze != null && snoozed)
                  const PopupMenuItem(
                    value: 'unsnooze',
                    child: Text('Clear snooze'),
                  ),
                const PopupMenuItem(
                  value: 'delete',
                  child: Text('Delete task'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One compact fact about a task. Meaning is always carried by the text and
/// icon, never by colour alone.
class _Meta extends StatelessWidget {
  const _Meta({
    required this.label,
    required this.color,
    this.icon,
    this.filled = false,
    this.background,
  });

  final String label;
  final Color color;
  final IconData? icon;
  final bool filled;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(
            icon,
            size: MediaQuery.textScalerOf(context).scale(14),
            color: color,
          ),
          const SizedBox(width: 4),
        ],
        Flexible(
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: color),
          ),
        ),
      ],
    );
    if (!filled) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: row,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background ?? color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: row,
      ),
    );
  }
}
