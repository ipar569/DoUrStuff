import 'package:flutter/material.dart';

import '../data/calendar_projection.dart';
import '../domain/task.dart';
import 'theme.dart';

enum CalendarMode { agenda, month }

CivilDate _plus(CivilDate d, int days) =>
    CivilDate.of(DateTime.utc(d.year, d.month, d.day + days));

DateTime _local(CivilDate d) => DateTime(d.year, d.month, d.day);

String _two(int v) => v.toString().padLeft(2, '0');

/// Agenda and month views over due dates. Returns slivers for the home
/// scroll view. Future occurrences of repeating tasks are shown as upcoming
/// lines; they are not tasks yet.
class CalendarView extends StatefulWidget {
  const CalendarView({
    super.key,
    required this.tasks,
    required this.now,
    required this.gutter,
    required this.tile,
    required this.onOpen,
  });

  final List<Task> tasks;
  final DateTime now;
  final double gutter;

  /// The ordinary task row, with its actions.
  final Widget Function(Task task) tile;
  final void Function(Task task) onOpen;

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
    if (!e.projected) return widget.tile(e.task);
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
        for (final (_, task) in overdue) widget.tile(task),
      ],
      for (var i = 0; i < agendaDays; i++)
        if (days['${_plus(today, i)}'] case final entries?) ...[
          heading(dayTitle(_plus(today, i))),
          for (final e in entries) entry(e),
        ] else if (i == 0) ...[
          heading(dayTitle(today)),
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
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final start = _plus(month, -offset);
    final days = CalendarProjection.days(
      widget.tasks,
      start,
      _plus(start, weeks * 7 - 1),
    );
    final chosen = days['$selected'] ?? const <CalendarEntry>[];
    return [
      Row(
        children: [
          IconButton(
            tooltip: 'Previous month',
            icon: const Icon(Icons.chevron_left),
            onPressed: () => showMonth(month.year, month.month - 1),
          ),
          Expanded(
            child: Semantics(
              header: true,
              liveRegion: true,
              child: Text(
                l10n.formatMonthYear(_local(month)),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Next month',
            icon: const Icon(Icons.chevron_right),
            onPressed: () => showMonth(month.year, month.month + 1),
          ),
          if (!large)
            TextButton(
              onPressed: () => showMonth(today.year, today.month),
              child: const Text('This month'),
            ),
        ],
      ),
      if (large)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () => showMonth(today.year, today.month),
            child: const Text('This month'),
          ),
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
                  child: Container(
                    height: height,
                    margin: const EdgeInsets.all(1),
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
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
                            Text(
                              e.task.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    color: e.projected || !e.task.status.isOpen
                                        ? tokens.muted
                                        : null,
                                    decoration:
                                        e.task.status == TaskStatus.completed &&
                                            !e.projected
                                        ? TextDecoration.lineThrough
                                        : null,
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
                                  style: Theme.of(context).textTheme.labelSmall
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
      heading(dayTitle(selected)),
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
          ...mode == CalendarMode.agenda ? agenda() : monthView(),
        ]),
      ),
    );
  }
}
