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
    this.onMove,
    this.onUpcoming,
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

  /// Asks for another due day. Also what a left swipe does on Android.
  final VoidCallback? onMove;

  /// Shows the next dates of a repeating task.
  final VoidCallback? onUpcoming;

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
    final motion = context.motion(const Duration(milliseconds: 240));
    final card = TweenAnimationBuilder<Color?>(
      tween: ColorTween(
        end: inactive
            ? scheme.surfaceContainerLowest
            : scheme.surfaceContainerLow,
      ),
      duration: motion,
      builder: (context, color, child) => Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        color: color,
        child: child,
      ),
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
              child: _Pop(
                on: done && !selecting,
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
                      AnimatedDefaultTextStyle(
                        duration: motion,
                        style: theme.textTheme.titleMedium!.copyWith(
                          color: inactive ? tokens.muted : scheme.onSurface,
                          decoration: inactive
                              ? TextDecoration.lineThrough
                              : TextDecoration.none,
                        ),
                        child: Text(task.title),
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
                if (v == 'move') onMove?.call();
                if (v == 'upcoming') onUpcoming?.call();
                if (v == 'skip') onSkip?.call();
                if (v == 'snooze') onSnooze?.call();
                if (v == 'unsnooze') onClearSnooze?.call();
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Edit task')),
                if (onMove != null && task.status.isOpen)
                  const PopupMenuItem(
                    value: 'move',
                    child: Text('Move to date…'),
                  ),
                if (onUpcoming != null && (task.recurrence?.isHead ?? false))
                  const PopupMenuItem(
                    value: 'upcoming',
                    child: Text('See next dates'),
                  ),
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
    if (theme.platform != TargetPlatform.android) return card;
    final swipes = !selecting && !busy && onMove != null && task.status.isOpen;
    // Both swipes act and spring back: the list decides what happens to the
    // row. Everything they do is also on the row's own controls.
    return Dismissible(
      key: ValueKey('swipe-${task.id}'),
      // Kept around a row that cannot be swiped, so its animations survive the
      // change that closes the task.
      direction: swipes ? DismissDirection.horizontal : DismissDirection.none,
      background: _SwipeHint(
        icon: Icons.check_circle_outline,
        label: 'Complete',
        color: tokens.success,
        alignment: Alignment.centerLeft,
      ),
      secondaryBackground: _SwipeHint(
        icon: Icons.event_outlined,
        label: 'Move to date',
        color: scheme.primary,
        alignment: Alignment.centerRight,
      ),
      dismissThresholds: const {
        DismissDirection.startToEnd: 0.3,
        DismissDirection.endToStart: 0.3,
      },
      confirmDismiss: (direction) async {
        direction == DismissDirection.startToEnd ? onChecked(true) : onMove!();
        return false;
      },
      child: card,
    );
  }
}

/// What a swipe will do, shown behind the row while it moves.
class _SwipeHint extends StatelessWidget {
  const _SwipeHint({
    required this.icon,
    required this.label,
    required this.color,
    required this.alignment,
  });
  final IconData icon;
  final String label;
  final Color color;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      alignment: alignment,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Grows its child briefly when [on] turns true.
class _Pop extends StatefulWidget {
  const _Pop({required this.on, required this.child});
  final bool on;
  final Widget child;
  @override
  State<_Pop> createState() => _PopState();
}

class _PopState extends State<_Pop> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    value: 1,
  );
  late final _scale = TweenSequence([
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.3), weight: 40),
    TweenSequenceItem(tween: Tween(begin: 1.3, end: 1.0), weight: 60),
  ]).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOut));

  @override
  void didUpdateWidget(_Pop old) {
    super.didUpdateWidget(old);
    if (widget.on && !old.on && !MediaQuery.disableAnimationsOf(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ScaleTransition(scale: _scale, child: widget.child);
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
