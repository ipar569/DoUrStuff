import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../domain/task.dart';
import '../data/recurrence_plan.dart';
import '../data/time_policy.dart';
import 'date_choices.dart';
import 'diagnostics.dart';
import 'due_date_button.dart';
import 'editor_sheet.dart';
import 'reminder_dialogs.dart';
import 'theme.dart';

String dueLabel(Due due) {
  if (due.date != null) return '${due.date} · date only';
  if (due.instant == null) return 'No due date';
  final local = due.instant!.toLocal();
  return '${CivilDate.of(local)} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')} ${local.timeZoneName}';
}

class TaskEditor extends StatefulWidget {
  const TaskEditor({
    super.key,
    required this.repository,
    this.task,
    this.draft,
    this.reminderZone = 'UTC',
  });
  final TaskRepository repository;
  final Task? task;

  /// What a new task starts with, such as text shared from another app.
  final TaskDraft? draft;

  /// IANA zone of this device, used for reminders of date-only tasks.
  final String reminderZone;
  @override
  State<TaskEditor> createState() => _TaskEditorState();
}

class _Step {
  _Step(Milestone value)
    : id = value.id,
      title = TextEditingController(text: value.title),
      done = value.completedAt != null,
      completedAt = value.completedAt;
  final String? id;
  final TextEditingController title;
  final DateTime? completedAt;
  bool done;
}

class _TaskEditorState extends State<TaskEditor> {
  late final TaskDraft draft;
  late final TextEditingController title,
      description,
      estimate,
      date,
      time,
      zone;
  late final Stream<Workspace> workspace;
  final steps = <_Step>[];
  final reminders = <ReminderRule>[];
  bool busy = false, later = false;
  String kind = 'none';
  // Repeat controls. 'custom' exposes the interval, unit and weekdays.
  String repeat = 'none', repeatEnd = 'never';
  RecurrenceFrequency repeatUnit = RecurrenceFrequency.weekly;
  final repeatDays = <int>{};
  late final TextEditingController repeatInterval, repeatUntil, repeatCount;
  TaskRecurrence? get _recurrence => widget.task?.recurrence;

  /// Only a new or plain task, or the newest occurrence, can change the rule.
  bool get _canRepeat => _recurrence == null || _recurrence!.isHead;
  String? error;
  @override
  void initState() {
    super.initState();
    draft = widget.task == null
        ? widget.draft ?? TaskDraft()
        : TaskDraft.from(widget.task!);
    title = TextEditingController(text: draft.title);
    description = TextEditingController(text: draft.description);
    estimate = TextEditingController(
      text: draft.estimateMinutes?.toString() ?? '',
    );
    kind = draft.due.kind;
    date = TextEditingController(
      text:
          draft.due.date?.toString() ??
          draft.due.wallTime?.substring(0, 10) ??
          '',
    );
    time = TextEditingController(
      text: draft.due.wallTime?.substring(11) ?? '09:00',
    );
    zone = TextEditingController(text: draft.due.zone ?? widget.reminderZone);
    if (kind == 'timed') {
      later =
          TimePolicy.resolve(date.text, time.text, zone.text).instant !=
          draft.due.instant;
    }
    final rule = draft.repeat;
    repeatInterval = TextEditingController(text: '${rule?.interval ?? 1}');
    repeatUntil = TextEditingController(text: rule?.until?.toString() ?? '');
    repeatCount = TextEditingController(text: rule?.count?.toString() ?? '');
    if (rule != null) {
      repeatUnit = rule.frequency;
      repeatDays.addAll(rule.weekdays);
      repeat = rule.interval == 1 && rule.weekdays.isEmpty
          ? rule.frequency.name
          : 'custom';
      repeatEnd = rule.until != null
          ? 'until'
          : rule.count != null
          ? 'count'
          : 'never';
    }
    steps.addAll(draft.milestones.map(_Step.new));
    reminders.addAll(draft.reminders);
    workspace = widget.repository.watchWorkspace();
    // A prefilled new task is unsaved work from the start.
    _opened = widget.draft == null ? _shape() : '';
  }

  /// Everything the user can change here, to tell whether anything was.
  late final String _opened;
  String _shape() => jsonEncode([
    title.text,
    description.text,
    estimate.text,
    draft.status.name,
    draft.priority.name,
    [...draft.tagIds]..sort(),
    kind,
    if (kind != 'none') date.text,
    if (kind == 'timed') ...[time.text, zone.text, later],
    repeat,
    if (repeat != 'none') ...[
      repeatEnd,
      if (repeatEnd == 'until') repeatUntil.text,
      if (repeatEnd == 'count') repeatCount.text,
      if (repeat == 'custom') ...[
        repeatInterval.text,
        repeatUnit.name,
        repeatDays.toList()..sort(),
      ],
    ],
    [
      for (final s in steps) [s.id, s.title.text, s.done],
    ],
    [for (final r in reminders) r.key],
  ]);

  @override
  void dispose() {
    for (final c in [
      title,
      description,
      estimate,
      date,
      time,
      zone,
      repeatInterval,
      repeatUntil,
      repeatCount,
      ...steps.map((s) => s.title),
    ]) {
      c.dispose();
    }
    _zoneFocus.dispose();
    _more.dispose();
    super.dispose();
  }

  Due _due() => switch (kind) {
    'date' => Due.date(CivilDate.parse(date.text.trim())),
    'timed' => TimePolicy.resolve(
      date.text.trim(),
      time.text.trim(),
      zone.text.trim(),
      later: later,
    ),
    _ => const Due.none(),
  };
  RecurrenceRule? _rule() {
    if (!_canRepeat) return _recurrence!.rule;
    if (repeat == 'none') return null;
    final custom = repeat == 'custom';
    final frequency = custom
        ? repeatUnit
        : RecurrenceFrequency.values.byName(repeat);
    int number(TextEditingController c, String what) {
      final text = c.text.trim();
      if (!RegExp(r'^\d{1,6}$').hasMatch(text)) {
        throw FormatException('$what must be a whole number.');
      }
      return int.parse(text);
    }

    return RecurrenceRule(
      frequency: frequency,
      interval: custom ? number(repeatInterval, 'Repeat interval') : 1,
      weekdays: custom && frequency == RecurrenceFrequency.weekly
          ? repeatDays
          : const {},
      // Not editable here; keep a retained monthly anchor as it is.
      monthDay: frequency == RecurrenceFrequency.monthly
          ? _recurrence?.rule.monthDay
          : null,
      until: repeatEnd == 'until'
          ? CivilDate.parse(repeatUntil.text.trim())
          : null,
      count: repeatEnd == 'count' ? number(repeatCount, 'Repeat count') : null,
    );
  }

  /// Whether anything other than status differs from the opened task.
  bool _contentChanged(Task task) {
    Object? shape(TaskDraft d) => [
      d.title.trim(),
      d.description,
      d.priority.index,
      d.estimateMinutes,
      d.due.toJson().toString(),
      d.tagIds.toSet().toList()..sort(),
      [for (final m in d.milestones) m.title.trim()],
    ];
    return shape(TaskDraft.from(task)).toString() != shape(draft).toString();
  }

  /// Asks which occurrences an edit of a repeating task applies to.
  Future<RecurrenceScope?> _askScope() => showDialog<RecurrenceScope>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Apply changes to'),
      children: [
        SimpleDialogOption(
          onPressed: () =>
              Navigator.pop(context, RecurrenceScope.thisOccurrence),
          child: const Text('This occurrence'),
        ),
        SimpleDialogOption(
          onPressed: () =>
              Navigator.pop(context, RecurrenceScope.thisAndFuture),
          child: const Text('This and future occurrences'),
        ),
      ],
    ),
  );

  Future<void> _save() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      draft.title = title.text;
      draft.description = description.text;
      if (estimate.text.trim().isNotEmpty &&
          !RegExp(r'^\d+$').hasMatch(estimate.text.trim())) {
        throw const FormatException(
          'Estimate must be a positive whole number of minutes.',
        );
      }
      draft.estimateMinutes = estimate.text.trim().isEmpty
          ? null
          : int.parse(estimate.text.trim());
      draft.due = _due();
      draft.milestones = steps
          .map(
            (s) => Milestone(
              id: s.id,
              title: s.title.text,
              completedAt: s.done
                  ? s.completedAt ?? DateTime.now().toUtc()
                  : null,
            ),
          )
          .toList();
      draft.repeat = _rule();
      // Reminders are relative to the due value and go when it goes.
      draft.reminders = kind == 'none' ? [] : [...reminders];
      draft.validate();
      var scope = RecurrenceScope.thisOccurrence;
      final rec = _recurrence;
      if (rec != null && rec.isHead) {
        if (draft.repeat?.toJson().toString() != rec.rule.toJson().toString()) {
          // A rule change is by nature about the future.
          scope = RecurrenceScope.thisAndFuture;
        } else if (_contentChanged(widget.task!)) {
          final chosen = await _askScope();
          if (chosen == null) return;
          scope = chosen;
        }
      }
      await widget.repository.saveTask(draft, base: widget.task, scope: scope);
      if (mounted) Navigator.pop(context, true);
    } on ArgumentError catch (e) {
      if (mounted) setState(() => error = e.message.toString());
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } on StateError catch (_) {
      if (mounted) {
        setState(
          () => error = 'Task or tags changed. Your draft is kept. Reopen the task to use its latest values.',
        );
      }
    } on FirstSyncPending {
      if (mounted) setState(() => error = FirstSyncPending.message);
    } catch (failure, stack) {
      reportFailure('task editor', failure, stack);
      if (mounted) {
        setState(
          () => error = 'Could not save. Your draft is kept. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _newTag() async {
    await nameDialog(
      context,
      'New reusable tag',
      onSave: (name) async {
        final id = await widget.repository.saveTag(name);
        if (mounted) {
          setState(() {
            if (!draft.tagIds.contains(id)) draft.tagIds.add(id);
          });
        }
      },
    );
  }

  Future<void> _close() async {
    if (_shape() == _opened) {
      Navigator.pop(context);
      return;
    }
    final discard = await confirmDialog(
      context,
      'Discard this draft?',
      'Any unsaved edits in this editor will be lost.',
      'Discard',
    );
    if (discard && mounted) Navigator.pop(context);
  }

  Widget _field(
    TextEditingController c,
    String label, {
    int lines = 1,
    String? hint,
    Widget? suffix,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextField(
      controller: c,
      readOnly: busy,
      minLines: lines,
      maxLines: lines == 1 ? 1 : 12,
      onChanged: (_) {
        if (c != title) setState(() {});
      },
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        suffixIcon: suffix,
        alignLabelWithHint: lines > 1,
      ),
    ),
  );
  Future<void> _pickTime() async {
    final now = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(time.text.trim());
    final picked = await showTimePicker(
      context: context,
      initialTime: now == null
          ? const TimeOfDay(hour: 9, minute: 0)
          : TimeOfDay(
              hour: int.parse(now[1]!) % 24,
              minute: int.parse(now[2]!) % 60,
            ),
    );
    if (picked == null || !mounted) return;
    String two(int v) => v.toString().padLeft(2, '0');
    setState(() => time.text = '${two(picked.hour)}:${two(picked.minute)}');
  }

  Widget _dateSuffix(TextEditingController c, String label) => IconButton(
    tooltip: 'Choose date: $label',
    icon: const Icon(Icons.calendar_today_outlined),
    onPressed: () async {
      DateTime initial;
      try {
        final d = CivilDate.parse(c.text.trim());
        initial = DateTime(d.year, d.month, d.day);
      } catch (_) {
        initial = DateTime.now();
      }
      final picked = await showDatePicker(
        context: context,
        initialDate: initial,
        firstDate: DateTime(1),
        lastDate: DateTime(9999, 12, 31),
        helpText: label,
      );
      if (picked != null && mounted) {
        setState(() => c.text = '${CivilDate.of(picked)}');
      }
    },
  );

  /// What the collapsed details hold, so nothing is hidden silently.
  String get _detailSummary {
    final parts = [
      if (description.text.trim().isNotEmpty) 'Notes',
      if (draft.status != TaskStatus.todo) draft.status.label,
      if (draft.priority != TaskPriority.none)
        '${draft.priority.name} priority',
      if (estimate.text.trim().isNotEmpty) '${estimate.text.trim()} min',
      if (draft.tagIds.isNotEmpty)
        '${draft.tagIds.length} tag${draft.tagIds.length == 1 ? '' : 's'}',
      if (steps.isNotEmpty)
        '${steps.length} milestone${steps.length == 1 ? '' : 's'}',
    ];
    return parts.isEmpty
        ? 'Notes, priority, tags & milestones'
        : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && !busy) _close();
    },
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (!busy) _close();
        },
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Close editor',
            onPressed: busy ? null : _close,
            icon: const Icon(Icons.close),
          ),
          title: Text(widget.task == null ? 'New task' : 'Task details'),
        ),
        bottomNavigationBar: EditorActions(
          error: error,
          children: [
            FilledButton.icon(
              onPressed: busy ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: Text(busy ? 'Saving locally…' : 'Save task'),
            ),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 800),
              child: AbsorbPointer(
                absorbing: busy,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  children: [
                    _field(title, 'Title'),
                    EditorSection(
                      title: 'When',
                      children: [
                        Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            DueDateButton(
                              date: kind == 'none'
                                  ? null
                                  : CivilDate.parse(date.text),
                              enabled: !busy,
                              onChanged: (picked) => setState(() {
                                date.text = picked?.toString() ?? '';
                                kind = picked == null
                                    ? 'none'
                                    : kind == 'timed'
                                    ? 'timed'
                                    : 'date';
                              }),
                            ),
                            if (kind != 'none')
                              TextButton.icon(
                                onPressed: () => setState(() {
                                  kind = kind == 'timed' ? 'date' : 'timed';
                                }),
                                icon: const Icon(Icons.schedule, size: 18),
                                label: Text(
                                  kind == 'timed' ? 'Remove time' : 'Add time',
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        if (kind == 'timed') ..._timeControls(),
                        ..._repeatControls(),
                        ..._reminderControls(),
                      ],
                    ),
                    Card(
                      margin: EdgeInsets.zero,
                      clipBehavior: Clip.antiAlias,
                      child: Expansible(
                        controller: _more,
                        maintainState: true,
                        animationStyle: const AnimationStyle(
                          curve: Curves.easeIn,
                        ),
                        headerBuilder: _moreHeader,
                        bodyBuilder: (_, _) => Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: _details(),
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
      ),
    ),
  );

  /// "Expanded" or "Collapsed": the names of these texts say what a tap did
  /// last, not what is shown.
  String _moreState(MaterialLocalizations words) =>
      _more.isExpanded ? words.collapsedHint : words.expandedHint;

  void _toggleMore() {
    _more.isExpanded ? _more.collapse() : _more.expand();
    SemanticsService.sendAnnouncement(
      View.of(context),
      _moreState(MaterialLocalizations.of(context)),
      Directionality.of(context),
    ).ignore();
  }

  /// Opens and closes the less used fields. `ExpansionTile` adds a node on
  /// Android that TalkBack stops at and reads as only "Collapsed"; here the
  /// header itself says whether it is open.
  Widget _moreHeader(BuildContext context, Animation<double> animation) {
    final open = _more.isExpanded;
    final colors = Theme.of(context).colorScheme;
    final words = MaterialLocalizations.of(context);
    final turning = animation.drive(CurveTween(curve: Curves.easeIn));
    return Semantics(
      // A node of its own: without it the header shares one with the card
      // while closed, and focus lands on the whole card when it opens.
      container: true,
      // In words: Android 13 did not speak the `expanded` state.
      hint: _moreState(words),
      onTapHint: open
          ? words.expansionTileExpandedTapHint
          : words.expansionTileCollapsedTapHint,
      child: ListTile(
        title: const Text('More details'),
        subtitle: Text(_detailSummary),
        textColor: colors.onSurface,
        iconColor: Color.lerp(
          colors.onSurfaceVariant,
          colors.primary,
          turning.value,
        ),
        trailing: RotationTransition(
          turns: turning.drive(Tween(begin: 0.0, end: 0.5)),
          child: const Icon(Icons.expand_more),
        ),
        onTap: _toggleMore,
      ),
    );
  }

  List<Widget> _timeControls() => [
    _field(
      time,
      'Time (24-hour)',
      hint: 'HH:mm',
      suffix: IconButton(
        tooltip: 'Choose time',
        icon: const Icon(Icons.schedule),
        onPressed: _pickTime,
      ),
    ),
    RawAutocomplete<String>(
      textEditingController: zone,
      focusNode: _zoneFocus,
      optionsBuilder: (v) => TimePolicy.zones
          .where((z) => z.toLowerCase().contains(v.text.toLowerCase()))
          .take(12),
      fieldViewBuilder: (context, c, f, onSubmit) => TextField(
        controller: c,
        focusNode: f,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          labelText: 'IANA time zone',
          helperText: 'Choose the zone for the entered wall time.',
          helperMaxLines: 3,
        ),
      ),
      onSelected: (_) => setState(() {}),
      optionsViewBuilder: (context, select, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 8,
          child: SizedBox(
            width: 280,
            height: 220,
            child: ListView(
              children: options
                  .map((z) => ListTile(title: Text(z), onTap: () => select(z)))
                  .toList(),
            ),
          ),
        ),
      ),
    ),
    CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Use later instant when clocks repeat'),
      subtitle: const Text(
        'Default: earlier instant. Missing times advance by the DST gap.',
      ),
      value: later,
      onChanged: (v) => setState(() => later = v!),
    ),
    Builder(
      builder: (context) {
        String preview;
        try {
          preview = 'Fixed deadline: ${dueLabel(_due())}';
        } catch (_) {
          preview = 'Enter a valid date, time and IANA zone to preview.';
        }
        return Text(preview);
      },
    ),
    const SizedBox(height: 16),
  ];

  List<Widget> _details() => [
    _field(description, 'Description', lines: 4),
    DropdownButtonFormField<TaskStatus>(
      initialValue: draft.status,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Status'),
      items: TaskStatus.values
          .map((s) => DropdownMenuItem(value: s, child: Text(s.label)))
          .toList(),
      onChanged: (s) => setState(() => draft.status = s!),
    ),
    const SizedBox(height: 16),
    DropdownButtonFormField<TaskPriority>(
      initialValue: draft.priority,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Priority'),
      items: TaskPriority.values
          .map(
            (p) =>
                DropdownMenuItem(value: p, child: Text('${p.name} priority')),
          )
          .toList(),
      onChanged: (p) => setState(() => draft.priority = p!),
    ),
    const SizedBox(height: 24),
    _field(estimate, 'Estimated minutes (optional)'),
    const Text('An estimate is effort, not a calendar booking.'),
    const SizedBox(height: 24),
    Text('Tags', style: Theme.of(context).textTheme.titleLarge),
    StreamBuilder<Workspace>(
      stream: workspace,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Text('Tags could not be loaded. Your draft is kept.');
        }
        final tags = snapshot.data?.tags ?? <Tag>[];
        return Wrap(
          spacing: 8,
          children: [
            for (final tag in tags)
              FilterChip(
                label: Text(tag.name),
                selected: draft.tagIds.contains(tag.id),
                onSelected: (v) => setState(() {
                  v ? draft.tagIds.add(tag.id) : draft.tagIds.remove(tag.id);
                }),
              ),
            ActionChip(
              label: const Text('New tag'),
              avatar: const Icon(Icons.add),
              onPressed: _newTag,
            ),
          ],
        );
      },
    ),
    const SizedBox(height: 24),
    Text('Milestones', style: Theme.of(context).textTheme.titleLarge),
    const Text('Each step is independent of task completion.'),
    if (steps.isNotEmpty)
      ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        itemCount: steps.length,
        onReorderItem: (from, to) =>
            setState(() => steps.insert(to, steps.removeAt(from))),
        itemBuilder: (_, i) => _step(i),
      ),
    TextButton.icon(
      onPressed: () =>
          setState(() => steps.add(_Step(const Milestone(title: '')))),
      icon: const Icon(Icons.add),
      label: const Text('Add milestone'),
    ),
    if (widget.task != null) ...[
      // A copy from another device can have none of these.
      if (widget.task!.createdAt != Task.unknownTime ||
          widget.task!.updatedAt != Task.unknownTime ||
          widget.task!.completedAt != null)
        const Divider(),
      if (widget.task!.createdAt != Task.unknownTime)
        Text('Created: ${widget.task!.createdAt.toLocal()}'),
      if (widget.task!.updatedAt != Task.unknownTime)
        Text('Updated: ${widget.task!.updatedAt.toLocal()}'),
      if (widget.task!.completedAt != null)
        Text('Completed: ${widget.task!.completedAt!.toLocal()}'),
    ],
  ];
  final _zoneFocus = FocusNode();
  final _more = ExpansibleController();

  void _addReminder(ReminderRule rule) {
    if (reminders.any((r) => r.key == rule.key)) return;
    setState(() => reminders.add(rule));
  }

  List<Widget> _reminderControls() {
    if (kind == 'none') {
      return [
        if (reminders.isNotEmpty) ...[
          const Text(
            'Reminders need a due date. Saving without one removes them.',
          ),
          const SizedBox(height: 16),
        ],
      ];
    }
    ReminderRule preset(ReminderUnit unit, int value) =>
        ReminderRule(unit: unit, value: value, zone: widget.reminderZone);
    final dateOnly = reminders.firstOrNull;
    return [
      Text('Reminders', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final rule in reminders)
            InputChip(
              label: Text(rule.label),
              deleteButtonTooltipMessage: 'Remove reminder: ${rule.label}',
              onDeleted: () => setState(() => reminders.remove(rule)),
            ),
          if (reminders.length < ReminderRule.maxPerTask)
            PopupMenuButton<String>(
              tooltip: 'Add reminder',
              onSelected: (v) async {
                switch (v) {
                  case 'due':
                    _addReminder(preset(ReminderUnit.minutes, 0));
                  case 'hour':
                    _addReminder(preset(ReminderUnit.minutes, 60));
                  case 'day':
                    _addReminder(preset(ReminderUnit.days, 1));
                  default:
                    final rule = await askCustomReminder(
                      context,
                      widget.reminderZone,
                    );
                    if (rule != null && mounted) _addReminder(rule);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'due', child: Text('At due time')),
                PopupMenuItem(value: 'hour', child: Text('1 hour before')),
                PopupMenuItem(value: 'day', child: Text('1 day before')),
                PopupMenuItem(value: 'custom', child: Text('Custom…')),
              ],
              child: const Chip(
                avatar: Icon(Icons.add_alert_outlined, size: 18),
                label: Text('Add reminder'),
              ),
            ),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        kind == 'date'
            ? 'A date-only task is due at '
                  '${dateOnly?.time ?? ReminderRule.defaultTime} '
                  '(${dateOnly?.zone ?? widget.reminderZone}) for reminders. '
                  'Notifications show only where reminders are turned on.'
            : 'Notifications show only on devices where reminders are '
                  'turned on. A repeating task keeps its reminders.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 16),
    ];
  }

  List<Widget> _repeatControls() {
    if (!_canRepeat) {
      return [
        Text(
          'Repeats ${_recurrence!.rule.label}. This is an earlier occurrence, '
          'so changes here apply to it alone.',
        ),
        const SizedBox(height: 16),
      ];
    }
    if (kind == 'none' && repeat == 'none') return const [];
    const days = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final custom = repeat == 'custom';
    return [
      DropdownButtonFormField<String>(
        initialValue: repeat,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'Repeat',
          helperText:
              'Follows the schedule, not the day you complete it. '
              'Finishing or skipping one adds the next.',
          helperMaxLines: 4,
        ),
        items: const [
          DropdownMenuItem(value: 'none', child: Text('Does not repeat')),
          DropdownMenuItem(value: 'daily', child: Text('Daily')),
          DropdownMenuItem(value: 'weekly', child: Text('Weekly')),
          DropdownMenuItem(value: 'monthly', child: Text('Monthly')),
          DropdownMenuItem(value: 'custom', child: Text('Custom…')),
        ],
        onChanged: (v) => setState(() => repeat = v!),
      ),
      const SizedBox(height: 16),
      if (custom) ...[
        _field(repeatInterval, 'Repeat every (number)'),
        DropdownButtonFormField<RecurrenceFrequency>(
          initialValue: repeatUnit,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Repeat unit'),
          items: const [
            DropdownMenuItem(
              value: RecurrenceFrequency.daily,
              child: Text('Days'),
            ),
            DropdownMenuItem(
              value: RecurrenceFrequency.weekly,
              child: Text('Weeks'),
            ),
            DropdownMenuItem(
              value: RecurrenceFrequency.monthly,
              child: Text('Months'),
            ),
          ],
          onChanged: (v) => setState(() => repeatUnit = v!),
        ),
        const SizedBox(height: 16),
        if (repeatUnit == RecurrenceFrequency.weekly) ...[
          const Text('On these days (none selected: the due date\'s weekday)'),
          Wrap(
            spacing: 8,
            children: [
              for (var d = 1; d <= 7; d++)
                FilterChip(
                  label: Text(days[d - 1].substring(0, 3)),
                  tooltip: days[d - 1],
                  selected: repeatDays.contains(d),
                  onSelected: (v) => setState(
                    () => v ? repeatDays.add(d) : repeatDays.remove(d),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
      ],
      if (repeat != 'none') ...[
        DropdownButtonFormField<String>(
          initialValue: repeatEnd,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Repeat ends'),
          items: const [
            DropdownMenuItem(value: 'never', child: Text('Never')),
            DropdownMenuItem(value: 'until', child: Text('On a date')),
            DropdownMenuItem(
              value: 'count',
              child: Text('After a number of times'),
            ),
          ],
          onChanged: (v) => setState(() => repeatEnd = v!),
        ),
        const SizedBox(height: 16),
        if (repeatEnd == 'until')
          _field(
            repeatUntil,
            'Last date',
            hint: 'YYYY-MM-DD',
            suffix: _dateSuffix(repeatUntil, 'Last date'),
          ),
        if (repeatEnd == 'count')
          _field(repeatCount, 'Number of times (skipped ones count)'),
        ..._nextDates(),
      ],
    ];
  }

  /// The dates the rule as entered gives next, or nothing while it cannot be
  /// read.
  List<Widget> _nextDates() {
    final RecurrenceSchedule schedule;
    final int first;
    try {
      final due = _due();
      final rule = _rule()!;
      final rec = _recurrence;
      final same =
          rec != null &&
          jsonEncode(rule.toJson()) == jsonEncode(rec.rule.toJson());
      if (same) {
        schedule = rec.schedule;
        first = rec.ordinal + 1;
      } else {
        (schedule, _) = RecurrencePlan.segment(
          rule: rule,
          due: due,
          from: rec,
          dueChanged:
              rec != null &&
              jsonEncode(due.toJson()) != jsonEncode(widget.task!.due.toJson()),
        );
        first = 1;
      }
    } catch (_) {
      return const [];
    }
    final next = upcomingDues(schedule, first, 3);
    return [
      Text(
        next.isEmpty
            ? 'Does not come again after this one.'
            : 'Then ${next.map((d) => dueText(context, d)).join('; ')}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      if (next.length == 3)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => showUpcomingDates(
              context,
              title: title.text.trim().isEmpty ? 'New task' : title.text.trim(),
              schedule: schedule,
              first: first,
            ),
            child: const Text('See next dates'),
          ),
        ),
      const SizedBox(height: 16),
    ];
  }

  Widget _step(int i) {
    final step = steps[i];
    return Padding(
      key: ObjectKey(step),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: step.title,
                  decoration: InputDecoration(labelText: 'Milestone ${i + 1}'),
                ),
              ),
              // The buttons below move a step without dragging.
              ExcludeSemantics(
                child: ReorderableDragStartListener(
                  index: i,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: Padding(
                      key: ValueKey('drag-milestone-${i + 1}'),
                      padding: const EdgeInsets.all(12),
                      child: Icon(
                        Icons.drag_indicator,
                        color: context.tokens.muted,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Semantics(
                label: 'Complete milestone ${i + 1}',
                child: Checkbox(
                  value: step.done,
                  onChanged: (v) => setState(() => step.done = v!),
                ),
              ),
              Text(step.done ? 'Completed' : 'Open'),
              IconButton(
                tooltip: 'Move milestone ${i + 1} up',
                onPressed: i == 0
                    ? null
                    : () => setState(() {
                        steps.removeAt(i);
                        steps.insert(i - 1, step);
                      }),
                icon: const Icon(Icons.arrow_upward),
              ),
              IconButton(
                tooltip: 'Move milestone ${i + 1} down',
                onPressed: i == steps.length - 1
                    ? null
                    : () => setState(() {
                        steps.removeAt(i);
                        steps.insert(i + 1, step);
                      }),
                icon: const Icon(Icons.arrow_downward),
              ),
              IconButton(
                tooltip: 'Remove milestone ${i + 1}',
                onPressed: () {
                  setState(() => steps.removeAt(i));
                  // Its field is still on screen until the next frame.
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => step.title.dispose(),
                  );
                },
                icon: const Icon(Icons.remove_circle_outline),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<String?> nameDialog(
  BuildContext context,
  String title, {
  String initial = '',
  Future<void> Function(String)? onSave,
}) => showDialog<String>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _NameDialog(title: title, initial: initial, onSave: onSave),
);

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.initial, this.onSave});
  final String title, initial;
  final Future<void> Function(String)? onSave;
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final controller = TextEditingController(text: widget.initial);
  bool saving = false;
  String? error;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    if (controller.text.trim().isEmpty) {
      setState(() => error = 'Enter a name.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.onSave?.call(controller.text);
      if (mounted) Navigator.pop(context, controller.text);
    } on ArgumentError catch (e) {
      if (mounted) setState(() => error = e.message.toString());
    } on UnsupportedError catch (e) {
      if (mounted) setState(() => error = e.message ?? 'Not available.');
    } on FirstSyncPending {
      if (mounted) setState(() => error = FirstSyncPending.message);
    } catch (failure, stack) {
      reportFailure('name editor', failure, stack);
      if (mounted) {
        setState(
          () => error = 'Could not save. Your draft is kept. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: controller,
        readOnly: saving,
        autofocus: true,
        maxLength: 80,
        decoration: InputDecoration(
          labelText: 'Name',
          errorText: error,
          errorMaxLines: 4,
        ),
        onSubmitted: (_) => save(),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: saving ? null : save,
          child: Text(saving ? 'Saving…' : 'Save'),
        ),
      ],
    ),
  );
}

Future<bool> confirmDialog(
  BuildContext context,
  String title,
  String detail,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
