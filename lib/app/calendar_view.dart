import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/calendar_projection.dart';
import '../domain/task.dart';
import 'date_choices.dart' show civilPlus;
import 'theme.dart';

enum CalendarMode { agenda, week, month }

const _plus = civilPlus;

DateTime _local(CivilDate d) => DateTime(d.year, d.month, d.day);

const _weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _two(int v) => v.toString().padLeft(2, '0');

/// Agenda, week and month views over due dates. An open task can be dragged
/// to another day; its row menu offers the same move without dragging.
/// Returns slivers for the home scroll view. Future occurrences of repeating tasks are shown as upcoming
/// lines; they are not tasks yet.
class CalendarView extends StatefulWidget {
  const CalendarView({
    super.key,
    required this.tasks,
    required this.now,
    required this.gutter,
    required this.tile,
    required this.onOpen,
    required this.onAdd,
    required this.onMove,
  });

  final List<Task> tasks;
  final DateTime now;
  final double gutter;

  /// The ordinary task row, with its actions.
  final Widget Function(Task task) tile;
  final void Function(Task task) onOpen;

  /// Starts a new task due on a day.
  final void Function(CivilDate day) onAdd;

  /// Moves a task to another day.
  final void Function(Task task, CivilDate day) onMove;

  @override
  State<CalendarView> createState() => _CalendarViewState();
}

class _CalendarViewState extends State<CalendarView> {
  static const _step = 30, _maxDays = 360;
  CalendarMode mode = CalendarMode.agenda;
  int agendaDays = _step;
  late CivilDate today = CivilDate.of(widget.now.toLocal());
  late CivilDate month = CivilDate(today.year, today.month, 1);
  late CivilDate selected = today;

  /// Any day of the week shown.
  late CivilDate week = today;

  /// Lets an open task be dragged onto a day: at once with a mouse, after a
  /// long press on a touch screen, where a plain drag scrolls.
  Widget draggable(Task task, Widget child) {
    if (!task.status.isOpen) return child;
    final feedback = Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 220),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            task.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
      ),
    );
    final faded = Opacity(opacity: 0.4, child: child);
    // By pointer, not by platform: a Windows computer can have both.
    return _TouchDraggable(
      data: task,
      feedback: feedback,
      childWhenDragging: faded,
      child: _MouseDraggable(
        data: task,
        feedback: feedback,
        childWhenDragging: faded,
        child: child,
      ),
    );
  }

  /// A day that takes a dropped task.
  Widget dropDay(CivilDate day, Widget Function(bool over) child) =>
      DragTarget<Task>(
        onWillAcceptWithDetails: (d) =>
            d.data.due.day((at) => at.toLocal()) != '$day',
        onAcceptWithDetails: (d) => widget.onMove(d.data, day),
        builder: (_, over, _) => child(over.isNotEmpty),
      );

  /// A day's heading, with its add button.
  Widget dayHeading(CivilDate day) => dropDay(
    day,
    (over) => DecoratedBox(
      decoration: BoxDecoration(
        color: over ? Theme.of(context).colorScheme.secondaryContainer : null,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(child: heading(dayTitle(day))),
          addButton(day),
        ],
      ),
    ),
  );

  Widget addButton(CivilDate day, {bool small = false}) => IconButton(
    tooltip:
        'Add a task on ${MaterialLocalizations.of(context).formatMediumDate(_local(day))}',
    iconSize: small ? 18 : null,
    icon: const Icon(Icons.add),
    onPressed: () => widget.onAdd(day),
  );

  String dayTitle(CivilDate day) {
    final full = MaterialLocalizations.of(context).formatFullDate(_local(day));
    final diff = DateTime.utc(
      day.year,
      day.month,
      day.day,
    ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
    return switch (diff) {
      0 => 'Today · $full',
      1 => 'Tomorrow · $full',
      -1 => 'Yesterday · $full',
      _ => full,
    };
  }

  Widget heading(String text, {Color? color}) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 20, 0, 6),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(color: color ?? context.tokens.muted),
      ),
    ),
  );

  Widget note(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(text, style: TextStyle(color: context.tokens.muted)),
  );

  Widget entry(CalendarEntry e) {
    if (!e.projected) return draggable(e.task, widget.tile(e.task));
    final at = e.instant?.toLocal();
    final time = at == null ? '' : ' · ${_two(at.hour)}:${_two(at.minute)}';
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        leading: Icon(Icons.repeat, color: context.tokens.muted),
        title: Text(e.task.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          'Repeats$time · not created yet',
          style: TextStyle(color: context.tokens.muted),
        ),
        trailing: Tooltip(
          message: 'Open the current occurrence',
          child: Icon(Icons.chevron_right, color: context.tokens.muted),
        ),
        onTap: () => widget.onOpen(e.task),
      ),
    );
  }

  List<Widget> agenda() {
    final local = widget.tasks;
    final days = CalendarProjection.days(
      local,
      today,
      _plus(today, agendaDays - 1),
    );
    final overdue =
        [
          for (final t in local)
            if (t.status.isOpen)
              if (t.due.day((d) => d.toLocal()) case final day?
                  when day.compareTo('$today') < 0)
                (day, t),
        ]..sort((a, b) {
          final byDay = a.$1.compareTo(b.$1);
          if (byDay != 0) return byDay;
          final byTitle = a.$2.title.compareTo(b.$2.title);
          return byTitle != 0 ? byTitle : a.$2.id.compareTo(b.$2.id);
        });
    return [
      if (overdue.isNotEmpty) ...[
        heading('Overdue · ${overdue.length}', color: context.tokens.danger),
        for (final (_, task) in overdue) draggable(task, widget.tile(task)),
      ],
      for (var i = 0; i < agendaDays; i++)
        if (days['${_plus(today, i)}'] case final entries?) ...[
          dayHeading(_plus(today, i)),
          for (final e in entries) entry(e),
        ] else if (i == 0) ...[
          dayHeading(today),
          note('Nothing due today.'),
        ],
      const SizedBox(height: 16),
      note('Showing the next $agendaDays days.'),
      if (agendaDays < _maxDays)
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: () => setState(() => agendaDays += _step),
            child: const Text('Show $_step more days'),
          ),
        ),
    ];
  }

  Widget entryLine(CalendarEntry e, Widget child) =>
      e.projected ? child : draggable(e.task, child);

  /// The first day of the week that [day] is in, as this locale counts.
  CivilDate weekStart(CivilDate day) {
    final weekday = DateTime.utc(day.year, day.month, day.day).weekday % 7;
    final first = MaterialLocalizations.of(context).firstDayOfWeekIndex;
    return _plus(day, -((weekday - first) % 7));
  }

  void showWeek(int by) {
    final CivilDate next;
    try {
      next = _plus(week, by * 7);
      _plus(next, 7);
      _plus(next, -7);
    } on ArgumentError {
      return; // The ends of the calendar.
    }
    setState(() => week = next);
  }

  Widget periodHeader({
    required String title,
    required String unit,
    required VoidCallback onPrevious,
    required VoidCallback onNext,
    required VoidCallback onNow,
  }) {
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final now = TextButton(onPressed: onNow, child: Text('This $unit'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Previous $unit',
              icon: const Icon(Icons.chevron_left),
              onPressed: onPrevious,
            ),
            Expanded(
              child: Semantics(
                header: true,
                liveRegion: true,
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Next $unit',
              icon: const Icon(Icons.chevron_right),
              onPressed: onNext,
            ),
            if (!large) now,
          ],
        ),
        if (large) now,
      ],
    );
  }

  List<Widget> weekView() {
    final l10n = MaterialLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final tokens = context.tokens;
    final start = weekStart(week);
    final days = CalendarProjection.days(widget.tasks, start, _plus(start, 6));
    List<CalendarEntry> of(CivilDate day) => days['$day'] ?? const [];
    final scale = MediaQuery.textScalerOf(context).scale(1);

    Widget line(CalendarEntry e) {
      final at = e.instant?.toLocal();
      final closed = !e.task.status.isOpen && !e.projected;
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: entryLine(
          e,
          Material(
            color: e.projected
                ? Colors.transparent
                : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              onTap: () => widget.onOpen(e.task),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Text(
                  '${at == null ? '' : '${_two(at.hour)}:${_two(at.minute)} '}'
                  '${e.task.title}${e.projected ? ' (repeats)' : ''}',
                  // The line through it is not read out.
                  semanticsLabel: closed
                      ? '${e.task.title}, ${e.task.status.label}'
                      : null,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: closed || e.projected ? tokens.muted : null,
                    decoration: closed ? TextDecoration.lineThrough : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    Widget column(CivilDate day) => Expanded(
      child: dropDay(
        day,
        (over) => Container(
          key: ValueKey('week-$day'),
          margin: const EdgeInsets.all(2),
          padding: const EdgeInsets.all(6),
          constraints: const BoxConstraints(minHeight: 260),
          decoration: BoxDecoration(
            color: over ? scheme.secondaryContainer : null,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            border: Border.all(
              color: '$day' == '$today'
                  ? scheme.primary
                  : scheme.outlineVariant,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      label:
                          '${l10n.formatFullDate(_local(day))}, '
                          '${of(day).length} due',
                      excludeSemantics: true,
                      child: Text(
                        '${_weekdayNames[_local(day).weekday - 1]}\n${day.day}',
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: '$day' == '$today' ? scheme.primary : null,
                        ),
                      ),
                    ),
                  ),
                  addButton(day, small: true),
                ],
              ),
              for (final e in of(day)) line(e),
            ],
          ),
        ),
      ),
    );

    return [
      periodHeader(
        title:
            '${l10n.formatShortDate(_local(start))} – '
            '${l10n.formatShortDate(_local(_plus(start, 6)))}',
        unit: 'week',
        onPrevious: () => showWeek(-1),
        onNext: () => showWeek(1),
        onNow: () => setState(() => week = today),
      ),
      const SizedBox(height: 8),
      LayoutBuilder(
        builder: (context, box) => box.maxWidth / 7 >= 110 && scale <= 1.3
            ? IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < 7; i++) column(_plus(start, i)),
                  ],
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < 7; i++) ...[
                    dayHeading(_plus(start, i)),
                    if (of(_plus(start, i)).isEmpty) note('Nothing due.'),
                    for (final e in of(_plus(start, i))) entry(e),
                  ],
                ],
              ),
      ),
    ];
  }

  void showMonth(int year, int monthNumber) {
    final first = DateTime.utc(year, monthNumber, 1);
    if (first.year < 1 || first.year > 9999) return;
    setState(() {
      month = CivilDate(first.year, first.month, 1);
      final sameMonth = today.year == month.year && today.month == month.month;
      selected = sameMonth ? today : month;
    });
  }

  List<Widget> monthView() {
    final l10n = MaterialLocalizations.of(context);
    final tokens = context.tokens;
    final scheme = Theme.of(context).colorScheme;
    final length = DateTime.utc(month.year, month.month + 1, 0).day;
    // DateTime weekday: Monday 1 … Sunday 7; l10n index: Sunday 0.
    final offset =
        (DateTime.utc(month.year, month.month, 1).weekday % 7 -
            l10n.firstDayOfWeekIndex) %
        7;
    final weeks = ((offset + length) / 7).ceil();
    final start = _plus(month, -offset);
    final days = CalendarProjection.days(
      widget.tasks,
      start,
      _plus(start, weeks * 7 - 1),
    );
    final chosen = days['$selected'] ?? const <CalendarEntry>[];
    return [
      periodHeader(
        title: l10n.formatMonthYear(_local(month)),
        unit: 'month',
        onPrevious: () => showMonth(month.year, month.month - 1),
        onNext: () => showMonth(month.year, month.month + 1),
        onNow: () => showMonth(today.year, today.month),
      ),
      const SizedBox(height: 8),
      LayoutBuilder(
        builder: (context, box) {
          final scale = MediaQuery.textScalerOf(context)
              .scale(1)
              .clamp(1.0, 2.0);
          final roomy = box.maxWidth / 7 >= 110 && scale <= 1.3;
          final height = roomy ? 96 * scale : 52 * scale;
          Widget cell(CivilDate day) {
            final entries = days['$day'] ?? const <CalendarEntry>[];
            final inMonth = day.month == month.month;
            final isToday = '$day' == '$today';
            final isSelected = '$day' == '$selected';
            final count = entries.length;
            return Expanded(
              child: Semantics(
                button: true,
                selected: isSelected,
                onTap: () => setState(() => selected = day),
                label:
                    '${l10n.formatFullDate(_local(day))}, '
                    '${count == 0
                        ? 'nothing due'
                        : count == 1
                        ? '1 item'
                        : '$count items'}',
                excludeSemantics: true,
                child: InkWell(
                  key: ValueKey('day-$day'),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  onTap: () => setState(() => selected = day),
                  child: dropDay(
                    day,
                    (over) => Container(
                      height: height,
                      margin: const EdgeInsets.all(1),
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: over ? scheme.secondaryContainer : null,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        border: Border.all(
                          color: isSelected
                              ? scheme.primary
                              : scheme.outlineVariant.withValues(alpha: 0.4),
                          width: isSelected ? 2 : 1,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: roomy
                            ? CrossAxisAlignment.start
                            : CrossAxisAlignment.center,
                        children: [
                          Text(
                            '${day.day}',
                            maxLines: 1,
                            overflow: TextOverflow.clip,
                            style: TextStyle(
                              fontWeight: isToday ? FontWeight.w700 : null,
                              color: isToday
                                  ? scheme.primary
                                  : inMonth
                                  ? null
                                  : tokens.muted,
                            ),
                          ),
                          if (roomy)
                            for (final e in entries.take(count > 3 ? 2 : 3))
                              entryLine(
                                e,
                                Text(
                                  e.task.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        color:
                                            e.projected || !e.task.status.isOpen
                                            ? tokens.muted
                                            : null,
                                        decoration:
                                            e.task.status ==
                                                    TaskStatus.completed &&
                                                !e.projected
                                            ? TextDecoration.lineThrough
                                            : null,
                                      ),
                                ),
                              ),
                          if (roomy && count > 3)
                            Text(
                              '+${count - 2} more',
                              maxLines: 1,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: tokens.muted),
                            ),
                          if (!roomy && count > 0)
                            Flexible(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: scheme.secondaryContainer,
                                  borderRadius: BorderRadius.circular(
                                    AppRadius.sm,
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  child: Text(
                                    '$count',
                                    maxLines: 1,
                                    overflow: TextOverflow.clip,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: scheme.onSecondaryContainer,
                                        ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }

          return Column(
            children: [
              ExcludeSemantics(
                child: Row(
                  children: [
                    for (var i = 0; i < 7; i++)
                      Expanded(
                        child: Center(
                          child: Text(
                            l10n.narrowWeekdays[(l10n.firstDayOfWeekIndex + i) %
                                7],
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(color: tokens.muted),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              for (var w = 0; w < weeks; w++)
                Row(
                  children: [
                    for (var d = 0; d < 7; d++) cell(_plus(start, w * 7 + d)),
                  ],
                ),
            ],
          );
        },
      ),
      dayHeading(selected),
      if (chosen.isEmpty) note('Nothing due on this day.'),
      for (final e in chosen) entry(e),
    ];
  }

  @override
  Widget build(BuildContext context) {
    // The day can change while the view is open.
    today = CivilDate.of(widget.now.toLocal());
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: widget.gutter),
      sliver: SliverList(
        delegate: SliverChildListDelegate([
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<CalendarMode>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: CalendarMode.agenda,
                  icon: large ? null : const Icon(Icons.view_agenda_outlined),
                  label: const Text('Agenda'),
                ),
                ButtonSegment(
                  value: CalendarMode.week,
                  icon: large ? null : const Icon(Icons.view_week_outlined),
                  label: const Text('Week'),
                ),
                ButtonSegment(
                  value: CalendarMode.month,
                  icon: large
                      ? null
                      : const Icon(Icons.calendar_month_outlined),
                  label: const Text('Month'),
                ),
              ],
              selected: {mode},
              onSelectionChanged: (s) => setState(() => mode = s.single),
            ),
          ),
          const SizedBox(height: 8),
          ...switch (mode) {
            CalendarMode.agenda => agenda(),
            CalendarMode.week => weekView(),
            CalendarMode.month => monthView(),
          },
        ]),
      ),
    );
  }
}

class _MouseDraggable extends Draggable<Task> {
  const _MouseDraggable({
    required super.data,
    required super.feedback,
    required super.childWhenDragging,
    required super.child,
  }) : super(dragAnchorStrategy: pointerDragAnchorStrategy);

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) => ImmediateMultiDragGestureRecognizer(
    supportedDevices: const {PointerDeviceKind.mouse},
  )..onStart = onStart;
}

/// Starts after a long press, because a plain touch drag scrolls.
class _TouchDraggable extends Draggable<Task> {
  const _TouchDraggable({
    required super.data,
    required super.feedback,
    required super.childWhenDragging,
    required super.child,
  }) : super(dragAnchorStrategy: pointerDragAnchorStrategy);

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) =>
      DelayedMultiDragGestureRecognizer(
          supportedDevices: {
            for (final kind in PointerDeviceKind.values)
              if (kind != PointerDeviceKind.mouse &&
                  kind != PointerDeviceKind.trackpad)
                kind,
          },
        )
        ..onStart = (position) {
          final drag = onStart(position);
          if (drag != null) HapticFeedback.selectionClick();
          return drag;
        };
}
