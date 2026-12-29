import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../domain/ports.dart';
import '../../domain/sync.dart';
import '../../domain/query.dart';
import '../../domain/recurrence_identity.dart';
import '../../domain/tag_normalization.dart';
import '../../domain/task.dart' as domain;
import '../backup_codec.dart';
import '../recurrence_plan.dart';
import '../time_policy.dart';
import 'database.dart';

class LocalTaskRepository implements domain.TaskRepository, BackupImporter {
  LocalTaskRepository(this.database, {this.clock = const SystemClock()});
  final AppDatabase database;
  final Clock clock;
  static const _uuid = Uuid();
  int get _now => clock.nowUtc().millisecondsSinceEpoch;
  static DateTime _instant(int value) =>
      DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
  static DateTime? _nullableInstant(int? value) =>
      value == null ? null : _instant(value);

  @override
  Stream<List<domain.Task>> watchTasks() =>
      watchWorkspace().map((w) => w.tasks);
  @override
  Stream<domain.Workspace> watchWorkspace() => database
      .customSelect(
        'SELECT COUNT(*) FROM tasks',
        readsFrom: {
          database.tasks,
          database.tags,
          database.taskTags,
          database.milestones,
          database.savedViews,
          database.sharedPreferences,
        },
      )
      .watch()
      .asyncMap((_) => database.transaction(_readWorkspace));

  /// One consistent read of everything, for callers outside a transaction.
  Future<domain.Workspace> readWorkspace() =>
      database.transaction(_readWorkspace);

  Future<domain.Workspace> _readWorkspace() async {
    final tags = {
      for (final r
          in await database
              .customSelect(
                'SELECT * FROM tags WHERE deleted_at IS NULL ORDER BY normalized_name, id',
              )
              .get())
        r.read<String>('id'): domain.Tag(
          r.read<String>('id'),
          r.read<String>('name'),
        ),
    };
    final memberships = await database
        .customSelect(
          'SELECT * FROM task_tags WHERE removed = 0 ORDER BY tag_id',
        )
        .get();
    final steps = await database
        .customSelect(
          'SELECT * FROM milestones WHERE deleted_at IS NULL ORDER BY position, id',
        )
        .get();
    final taskTags = <String, List<domain.Tag>>{};
    for (final m in memberships) {
      final tag = tags[m.read<String>('tag_id')];
      if (tag != null) {
        taskTags.putIfAbsent(m.read<String>('task_id'), () => []).add(tag);
      }
    }
    final taskSteps = <String, List<domain.Milestone>>{};
    for (final step in steps) {
      taskSteps
          .putIfAbsent(step.read<String>('task_id'), () => [])
          .add(
            domain.Milestone(
              id: step.read<String>('id'),
              title: step.read<String>('title'),
              completedAt: _nullableInstant(
                step.readNullable<int>('completed_at'),
              ),
            ),
          );
    }
    // Running series. A segment this build cannot read (a newer engine, or
    // damaged JSON) hides its series instead of failing every read.
    final segments = <String, List<domain.RecurrenceSegment>>{};
    final schedules = <String, domain.RecurrenceSchedule>{};
    final unreadable = <String>{};
    for (final r
        in await database
            .customSelect(
              'SELECT g.* FROM recurrence_segments g '
              'JOIN recurrence_series r ON r.id = g.series_id '
              'WHERE r.deleted_at IS NULL ORDER BY g.rowid',
            )
            .get()) {
      final seriesId = r.read<String>('series_id');
      try {
        if (r.read<int>('engine_version') > domain.recurrenceEngineVersion) {
          throw const FormatException('Newer recurrence engine');
        }
        final schedule = domain.RecurrenceSchedule.fromJson(
          jsonDecode(r.read<String>('rule_json')),
        );
        schedules[r.read<String>('id')] = schedule;
        segments
            .putIfAbsent(seriesId, () => [])
            .add(
              domain.RecurrenceSegment(
                id: r.read<String>('id'),
                schedule: schedule,
                engineVersion: r.read<int>('engine_version'),
                tzdataVersion: r.read<String>('tzdata_version'),
                cutoffOrdinal: r.readNullable<int>('cutoff_ordinal'),
              ),
            );
      } catch (_) {
        unreadable.add(seriesId);
      }
    }
    final series = <domain.RecurrenceSeries>[];
    for (final r
        in await database
            .customSelect(
              'SELECT * FROM recurrence_series WHERE deleted_at IS NULL ORDER BY id',
            )
            .get()) {
      final id = r.read<String>('id');
      if (unreadable.contains(id) || !segments.containsKey(id)) continue;
      try {
        series.add(
          domain.RecurrenceSeries(
            id: id,
            template: domain.RecurrenceTemplate.fromJson(
              jsonDecode(r.read<String>('template_json')),
            ),
            segments: List.unmodifiable(segments[id]!),
          ),
        );
      } catch (_) {
        unreadable.add(id);
      }
    }
    final running = {for (final s in series) s.id};
    final recurrences = <String, domain.TaskRecurrence>{};
    for (final r
        in await database
            .customSelect(
              'SELECT o.*, g.series_id, g.cutoff_ordinal, '
              '(SELECT MAX(x.ordinal) FROM occurrence_state x '
              ' WHERE x.segment_id = o.segment_id '
              " AND COALESCE(x.skip_reason, '') NOT IN ('withdrawn','superseded')) AS head "
              'FROM occurrence_state o '
              'JOIN recurrence_segments g ON g.id = o.segment_id',
            )
            .get()) {
      final schedule = schedules[r.read<String>('segment_id')];
      if (schedule == null || !running.contains(r.read<String>('series_id'))) {
        continue;
      }
      Object? overrides;
      try {
        overrides = jsonDecode(r.read<String>('overrides_json'));
      } on FormatException {
        overrides = null;
      }
      recurrences[r.read<String>('id')] = domain.TaskRecurrence(
        seriesId: r.read<String>('series_id'),
        segmentId: r.read<String>('segment_id'),
        ordinal: r.read<int>('ordinal'),
        schedule: schedule,
        originalSlot: r.read<String>('original_slot'),
        overrides: overrides is Map
            ? Map.unmodifiable(overrides.cast<String, Object?>())
            : const {},
        skipReason: r.readNullable<String>('skip_reason'),
        isHead:
            r.readNullable<int>('cutoff_ordinal') == null &&
            r.read<int>('ordinal') == r.readNullable<int>('head'),
      );
    }
    // Reminders. One this build cannot read is hidden, never guessed at.
    final taskReminders = <String, List<domain.ReminderRule>>{};
    for (final r
        in await database
            .customSelect(
              'SELECT id, task_id, rule_json FROM reminder_rules '
              'WHERE deleted_at IS NULL AND task_id IS NOT NULL ORDER BY id',
            )
            .get()) {
      try {
        taskReminders
            .putIfAbsent(r.read<String>('task_id'), () => [])
            .add(
              domain.ReminderRule.fromJson(
                jsonDecode(r.read<String>('rule_json')),
                id: r.read<String>('id'),
              ),
            );
      } on FormatException {
        continue;
      }
    }
    for (final rules in taskReminders.values) {
      rules.sort(RecurrencePlan.byOffset);
    }
    final snoozes = {
      for (final r
          in await database
              .customSelect('SELECT task_id, until_instant FROM snoozes')
              .get())
        r.read<String>('task_id'): _instant(r.read<int>('until_instant')),
    };
    final tasks =
        (await database
                .customSelect(
                  'SELECT * FROM tasks WHERE deleted_at IS NULL ORDER BY created_at DESC, id',
                )
                .get())
            .map((r) {
              final id = r.read<String>('id');
              final due = switch (r.read<String>('due_kind')) {
                'date' => domain.Due.date(
                  domain.CivilDate.parse(r.read<String>('due_date')),
                ),
                'timed' => domain.Due.timed(
                  instant: _instant(r.read<int>('due_instant')),
                  zone: r.read<String>('due_zone'),
                  wallTime: r.read<String>('due_wall_time'),
                ),
                _ => const domain.Due.none(),
              };
              return domain.Task(
                id: id,
                title: r.read<String>('title'),
                description: r.read<String>('description'),
                status: domain.TaskStatus.values.firstWhere(
                  (s) => s.wire == r.read<String>('status'),
                ),
                priority: domain.TaskPriority.values[r.read<int>('priority')],
                due: due,
                estimateMinutes: r.readNullable<int>('estimate_minutes'),
                createdAt: _instant(r.read<int>('created_at')),
                updatedAt: _instant(r.read<int>('updated_at')),
                completedAt: _nullableInstant(
                  r.readNullable<int>('completed_at'),
                ),
                tags: List.unmodifiable(taskTags[id] ?? <domain.Tag>[]),
                milestones: List.unmodifiable(
                  taskSteps[id] ?? <domain.Milestone>[],
                ),
                recurrence:
                    recurrences[r.readNullable<String>('occurrence_id')],
                reminders: List.unmodifiable(
                  taskReminders[id] ?? <domain.ReminderRule>[],
                ),
                snoozedUntil: snoozes[id],
              );
            })
            .toList();
    final views = <domain.SavedView>[];
    final invalidViews = <String, String>{};
    for (final r
        in await database
            .customSelect(
              'SELECT * FROM saved_views WHERE deleted_at IS NULL ORDER BY name, id',
            )
            .get()) {
      try {
        if (r.read<int>('spec_version') != 1) {
          throw const FormatException('Unsupported view version');
        }
        views.add(
          domain.SavedView(
            r.read<String>('id'),
            r.read<String>('name'),
            TaskQuery.fromJson(jsonDecode(r.read<String>('spec_json'))),
          ),
        );
      } catch (_) {
        invalidViews[r.read<String>('id')] = r.read<String>('name');
      }
    }
    final preference = await database
        .customSelect(
          'SELECT value_json FROM shared_preferences WHERE "key" = ?',
          variables: [const Variable('default_view')],
        )
        .getSingleOrNull();
    final defaultId = preference == null
        ? null
        : jsonDecode(preference.read<String>('value_json')) as String?;
    return domain.Workspace(
      tasks,
      tags.values.toList(),
      views,
      views.any((v) => v.id == defaultId) ? defaultId : null,
      invalidViews: invalidViews,
      series: List.unmodifiable(series),
    );
  }

  Map<String, Object?> _fields(domain.Task task) => {
    'title': task.title,
    'description': task.description,
    'priority': task.priority.index,
    'due': task.due.toJson(),
    'estimate_minutes': task.estimateMinutes,
    'status_group': {
      'status': task.status.wire,
      'completed_at': task.completedAt?.millisecondsSinceEpoch,
    },
  };

  /// Reminders are compared apart from [_fingerprint]: changing only them
  /// is not a task edit and never becomes an occurrence override.
  static String _reminderPrint(Iterable<domain.ReminderRule> rules) =>
      jsonEncode(
        ([
          for (final r in rules) [r.id, r.toJson()],
        ]..sort((a, b) => '${a[0]}'.compareTo('${b[0]}'))),
      );

  String _fingerprint(domain.Task task) => jsonEncode({
    ..._fields(task),
    'tags': task.tags.map((t) => t.id).toList()..sort(),
    'milestones': task.milestones
        .map((s) => [s.id, s.title, s.completedAt?.millisecondsSinceEpoch])
        .toList(),
  });

  @override
  Future<void> createTask(String title) async {
    await saveTask(domain.TaskDraft(title: title));
  }

  @override
  Future<domain.Task> saveTask(
    domain.TaskDraft draft, {
    domain.Task? base,
    domain.RecurrenceScope scope = domain.RecurrenceScope.thisOccurrence,
  }) async {
    // Capture the submitted draft before entering the asynchronous transaction.
    draft = domain.TaskDraft(
      title: draft.title,
      description: draft.description,
      status: draft.status,
      priority: draft.priority,
      due: draft.due,
      estimateMinutes: draft.estimateMinutes,
      tagIds: draft.tagIds,
      milestones: draft.milestones,
      repeat: draft.repeat,
      reminders: draft.reminders,
    );
    draft.validate();
    TimePolicy.validate(draft.due);
    for (final rule in draft.reminders) {
      // Rejects a zone the bundled rules do not know.
      TimePolicy.resolve('2000-01-01', rule.time, rule.zone);
    }
    return database.transaction(
      () async => _saveIn(await _readWorkspace(), draft, base, scope),
    );
  }

  /// Saves a validated [draft] in the caller's transaction, where [before] is
  /// the current workspace. A restore passes the version it [restores]: that
  /// one's completion times are kept, and the result can miss what the save
  /// changed in a series.
  Future<domain.Task> _saveIn(
    domain.Workspace before,
    domain.TaskDraft draft,
    domain.Task? base,
    domain.RecurrenceScope scope, {
    domain.Task? restores,
  }) async {
    final id = base?.id ?? _uuid.v4();
    final matches = before.tasks.where((t) => t.id == id);
    final current = matches.isEmpty ? null : matches.single;
    if (base != null &&
        (current == null ||
            _fingerprint(base) != _fingerprint(current) ||
            _reminderPrint(base.reminders) !=
                _reminderPrint(current.reminders))) {
      throw StateError(
        'This task changed or was deleted. Reopen it before saving; your draft is kept.',
      );
    }
    if (!draft.tagIds.every((id) => before.tags.any((t) => t.id == id))) {
      throw ArgumentError('A selected tag is no longer available.');
    }
    final rec = current?.recurrence;
    if (base != null &&
        jsonEncode(base.recurrence?.toJson()) != jsonEncode(rec?.toJson())) {
      throw StateError(
        'This task changed or was deleted. Reopen it before saving; your draft is kept.',
      );
    }
    final future = scope == domain.RecurrenceScope.thisAndFuture;
    final rule = draft.repeat;
    if (future && !(rec?.isHead ?? false)) {
      throw ArgumentError(
        'Only the newest occurrence can change future occurrences.',
      );
    }
    final ruleChanged =
        rec != null &&
        jsonEncode(rule?.toJson()) != jsonEncode(rec.rule.toJson());
    if (ruleChanged && !future) {
      throw ArgumentError(
        'A repeat rule change applies to this and future occurrences.',
      );
    }
    final starting = rec == null && rule != null;
    final ending = rec != null && future && rule == null;
    final dueChanged =
        current != null &&
        jsonEncode(draft.due.toJson()) != jsonEncode(current.due.toJson());
    final rescheduling =
        rec != null && future && rule != null && (ruleChanged || dueChanged);
    var due = draft.due;
    domain.RecurrenceSchedule? newSchedule;
    if (starting || rescheduling) {
      (newSchedule, due) = RecurrencePlan.segment(
        rule: rule,
        due: due,
        from: rescheduling ? rec : null,
        dueChanged: dueChanged,
      );
    }
    final now = _now;
    final completed = draft.status == domain.TaskStatus.completed
        ? restores?.completedAt ?? current?.completedAt ?? _instant(now)
        : null;
    final milestones = <domain.Milestone>[];
    for (final step in draft.milestones) {
      final old = current?.milestones.where((s) => s.id == step.id).firstOrNull;
      if (step.id != null && old == null) {
        throw ArgumentError('Unknown milestone.');
      }
      milestones.add(
        domain.Milestone(
          id: step.id ?? _uuid.v4(),
          title: step.title.trim(),
          completedAt: step.completedAt == null
              ? null
              : restores != null
              ? step.completedAt
              : old?.completedAt ?? _instant(now),
        ),
      );
    }
    final reminders = <domain.ReminderRule>[];
    for (final rule in draft.reminders) {
      if (rule.id != null &&
          !(current?.reminders.any((r) => r.id == rule.id) ?? false)) {
        throw ArgumentError('Unknown reminder.');
      }
      reminders.add(
        domain.ReminderRule(
          id: rule.id ?? _uuid.v4(),
          unit: rule.unit,
          value: rule.value,
          time: rule.time,
          zone: rule.zone,
        ),
      );
    }
    reminders.sort(RecurrencePlan.byOffset);
    final remindersChanged =
        _reminderPrint(current?.reminders ?? const []) !=
        _reminderPrint(reminders);
    final next = domain.Task(
      id: id,
      title: draft.title.trim(),
      description: draft.description,
      status: draft.status,
      priority: draft.priority,
      due: due,
      estimateMinutes: draft.estimateMinutes,
      createdAt: current?.createdAt ?? _instant(now),
      updatedAt: _instant(now),
      completedAt: completed,
      tags: before.tags.where((t) => draft.tagIds.contains(t.id)).toList(),
      milestones: milestones,
      reminders: List.unmodifiable(reminders),
      snoozedUntil: current?.snoozedUntil,
    );
    if (current != null &&
        _fingerprint(current) == _fingerprint(next) &&
        !remindersChanged &&
        !starting &&
        !future) {
      return current;
    }
    final fields = _fields(next);
    final oldFields = current == null ? <String, Object?>{} : _fields(current);
    final patch = {
      for (final e in fields.entries)
        if (jsonEncode(e.value) != jsonEncode(oldFields[e.key])) e.key: e.value,
    };
    if (current == null || _fingerprint(current) != _fingerprint(next)) {
      await database.customStatement(
        'INSERT INTO tasks (id,title,description,status,priority,due_kind,due_date,due_instant,due_zone,due_wall_time,estimate_minutes,created_at,updated_at,completed_at) '
        'VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET title=excluded.title, description=excluded.description,status=excluded.status,priority=excluded.priority,'
        'due_kind=excluded.due_kind,due_date=excluded.due_date,due_instant=excluded.due_instant,due_zone=excluded.due_zone,due_wall_time=excluded.due_wall_time,'
        'estimate_minutes=excluded.estimate_minutes,updated_at=excluded.updated_at,completed_at=excluded.completed_at',
        [
          id,
          next.title,
          next.description,
          next.status.wire,
          next.priority.index,
          next.due.kind,
          next.due.date?.toString(),
          next.due.instant?.millisecondsSinceEpoch,
          next.due.zone,
          next.due.wallTime,
          next.estimateMinutes,
          next.createdAt.millisecondsSinceEpoch,
          now,
          completed?.millisecondsSinceEpoch,
        ],
      );
      // Task dependency is recorded before dependent membership/milestone commands.
      await _record(id, current == null ? 'task.create' : 'task.edit', {
        ...patch,
        if (current == null) 'created_at': now,
        'updated_at': now,
      }, now);
    }
    final oldTagIds = current?.tags.map((t) => t.id).toSet() ?? <String>{};
    for (final tagId in {...oldTagIds, ...draft.tagIds}) {
      final removed = !draft.tagIds.contains(tagId);
      if (oldTagIds.contains(tagId) == !removed) continue;
      await database.customStatement(
        'INSERT INTO task_tags(task_id,tag_id,removed) VALUES (?,?,?) ON CONFLICT(task_id,tag_id) DO UPDATE SET removed=excluded.removed',
        [id, tagId, removed ? 1 : 0],
      );
      await _record('membership:$id:$tagId', 'task.tag', {
        'task_id': id,
        'tag_id': tagId,
        'removed': removed,
      }, now);
    }
    for (final old in current?.milestones ?? <domain.Milestone>[]) {
      if (!milestones.any((s) => s.id == old.id)) {
        await database.customStatement(
          'UPDATE milestones SET deleted_at=? WHERE id=?',
          [now, old.id],
        );
        await _record(old.id!, 'milestone.delete', {
          'task_id': id,
          'deleted_at': now,
        }, now);
      }
    }
    for (var i = 0; i < milestones.length; i++) {
      final step = milestones[i];
      final old = current?.milestones.where((s) => s.id == step.id).firstOrNull;
      await database.customStatement(
        'INSERT INTO milestones(id,task_id,title,position,completed_at) VALUES (?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET title=excluded.title,position=excluded.position,completed_at=excluded.completed_at',
        [step.id, id, step.title, i, step.completedAt?.millisecondsSinceEpoch],
      );
      final changes = <String, Object?>{
        if (old == null) 'task_id': id,
        if (old?.title != step.title) 'title': step.title,
        if (old == null || old.completedAt != step.completedAt)
          'completed_at': step.completedAt?.millisecondsSinceEpoch,
      };
      if (changes.isNotEmpty) {
        await _record(
          step.id!,
          old == null ? 'milestone.create' : 'milestone.edit',
          changes,
          now,
        );
      }
    }
    final order = milestones.map((s) => s.id).toList();
    if (jsonEncode(order) !=
        jsonEncode(current?.milestones.map((s) => s.id).toList() ?? [])) {
      await _record(id, 'task.milestone_order', {'ordered_ids': order}, now);
    }
    if (remindersChanged) {
      await _saveReminders(id, current?.reminders ?? const [], reminders, now);
    }
    final template = RecurrencePlan.templateOf(next);
    if (starting) {
      await _startSeries(id, template, newSchedule!, now);
    } else if (rec != null && ending) {
      await database.customStatement(
        'UPDATE recurrence_series SET deleted_at=? WHERE id=?',
        [now, rec.seriesId],
      );
      await _record(rec.seriesId, 'series.end', {
        'task_id': id,
        'deleted_at': now,
      }, now);
    } else if (rec != null && future) {
      if (rescheduling) {
        await _cutSegment(
          id,
          rec,
          newSchedule!,
          now,
          // Still skipped only while it stays cancelled.
          skipReason: next.status == domain.TaskStatus.cancelled
              ? rec.skipReason
              : null,
          // A one-off moved date stays recorded when only the rule changed.
          overrides: {
            if (!dueChanged &&
                jsonEncode(due.toJson()) == jsonEncode(current!.due.toJson()) &&
                rec.overrides.containsKey('due'))
              'due': rec.overrides['due'],
          },
        );
      } else if (rec.overrides.isNotEmpty) {
        // The occurrence now equals the template again.
        final occurrence = occurrenceId(
          rec.seriesId,
          rec.segmentId,
          rec.ordinal,
        );
        await database.customStatement(
          "UPDATE occurrence_state SET overrides_json='{}' WHERE id=?",
          [occurrence],
        );
        await _record(occurrence, 'occurrence.override', {
          'task_id': id,
          'fields': const <String>[],
          'cleared': true,
        }, now);
      }
      final stored = before.series
          .where((s) => s.id == rec.seriesId)
          .single
          .template;
      if (jsonEncode(stored.toJson()) != jsonEncode(template.toJson())) {
        await database.customStatement(
          'UPDATE recurrence_series SET template_json=? WHERE id=?',
          [jsonEncode(template.toJson()), rec.seriesId],
        );
        await _record(rec.seriesId, 'series.edit', {
          'template': template.toJson(),
        }, now);
      }
    } else if (rec != null) {
      final oldTemplate = RecurrencePlan.templateOf(current!);
      final overrides = <String, Object?>{
        for (final e in patch.entries)
          if (e.key != 'status_group') e.key: e.value,
        if (jsonEncode(oldTemplate.tagIds) != jsonEncode(template.tagIds))
          'tag_ids': template.tagIds,
        if (jsonEncode(oldTemplate.milestones) !=
            jsonEncode(template.milestones))
          'milestones': template.milestones,
      };
      if (overrides.isNotEmpty) {
        final occurrence = occurrenceId(
          rec.seriesId,
          rec.segmentId,
          rec.ordinal,
        );
        await database.customStatement(
          'UPDATE occurrence_state SET overrides_json=? WHERE id=?',
          [
            jsonEncode({...rec.overrides, ...overrides}),
            occurrence,
          ],
        );
        await _record(occurrence, 'occurrence.override', {
          'task_id': id,
          'fields': overrides.keys.toList(),
        }, now);
      }
    }
    final wasOpen = current?.status.isOpen ?? true;
    if (wasOpen != next.status.isOpen) {
      await _statusChanged(
        id,
        open: next.status.isOpen,
        reason: next.status == domain.TaskStatus.cancelled ? 'cancelled' : null,
        now: now,
      );
    } else if (!next.status.isOpen && (starting || rescheduling)) {
      // A closed task that starts or extends a series still needs its
      // next occurrence.
      await _statusChanged(
        id,
        open: false,
        reason: next.status == domain.TaskStatus.cancelled
            ? rec?.skipReason ?? 'cancelled'
            : null,
        now: now,
      );
    } else if (rec != null && current!.status != next.status) {
      await _setSkipReason(
        rec,
        next.status == domain.TaskStatus.cancelled
            ? rec.skipReason ?? 'cancelled'
            : null,
      );
    }
    database.markTablesUpdated({
      database.tasks,
      database.taskTags,
      database.milestones,
    });
    if (restores != null ||
        !starting && rec == null && wasOpen == next.status.isOpen) {
      return next;
    }
    return (await _readWorkspace()).tasks.singleWhere((t) => t.id == id);
  }

  Future<void> _insertSegment(
    String seriesId,
    String segmentId,
    domain.RecurrenceSchedule schedule,
  ) => database.customStatement(
    'INSERT INTO recurrence_segments(id,series_id,rule_json,engine_version,tzdata_version) VALUES (?,?,?,?,?)',
    [
      segmentId,
      seriesId,
      jsonEncode(schedule.toJson()),
      domain.recurrenceEngineVersion,
      TimePolicy.tzdataVersion,
    ],
  );

  /// Makes task [id] occurrence 0 of a new series.
  Future<void> _startSeries(
    String id,
    domain.RecurrenceTemplate template,
    domain.RecurrenceSchedule schedule,
    int now,
  ) async {
    final seriesId = _uuid.v4(), segmentId = _uuid.v4();
    final occurrence = occurrenceId(seriesId, segmentId, 0);
    final slot = schedule.slotText(schedule.slot(0)!);
    await database.customStatement(
      'INSERT INTO recurrence_series(id,template_json) VALUES (?,?)',
      [seriesId, jsonEncode(template.toJson())],
    );
    await _insertSegment(seriesId, segmentId, schedule);
    await database.customStatement(
      "INSERT INTO occurrence_state(id,segment_id,ordinal,original_slot,overrides_json) VALUES (?,?,0,?,'{}')",
      [occurrence, segmentId, slot],
    );
    await database.customStatement(
      'UPDATE tasks SET occurrence_id=? WHERE id=?',
      [occurrence, id],
    );
    await _record(seriesId, 'series.create', {
      'task_id': id,
      'template': template.toJson(),
      'segment_id': segmentId,
      'schedule': schedule.toJson(),
      'occurrence_id': occurrence,
      'original_slot': slot,
    }, now);
  }

  /// Replaces the schedule from occurrence [rec] onward. The old segment is
  /// cut at this ordinal and stays as history; task [id] becomes occurrence 0
  /// of the new immutable segment.
  Future<void> _cutSegment(
    String id,
    domain.TaskRecurrence rec,
    domain.RecurrenceSchedule schedule,
    int now, {
    Map<String, Object?> overrides = const {},
    String? skipReason,
  }) async {
    final segmentId = _uuid.v4();
    final occurrence = occurrenceId(rec.seriesId, segmentId, 0);
    final slot = schedule.slotText(schedule.slot(0)!);
    await database.customStatement(
      'UPDATE recurrence_segments SET cutoff_ordinal=? WHERE id=?',
      [rec.ordinal, rec.segmentId],
    );
    await database.customStatement(
      "UPDATE occurrence_state SET skip_reason='superseded' WHERE id=?",
      [occurrenceId(rec.seriesId, rec.segmentId, rec.ordinal)],
    );
    await _insertSegment(rec.seriesId, segmentId, schedule);
    await database.customStatement(
      'INSERT INTO occurrence_state(id,segment_id,ordinal,original_slot,overrides_json,skip_reason) VALUES (?,?,0,?,?,?)',
      [occurrence, segmentId, slot, jsonEncode(overrides), skipReason],
    );
    await database.customStatement(
      'UPDATE tasks SET occurrence_id=? WHERE id=?',
      [occurrence, id],
    );
    await _record(rec.seriesId, 'series.reschedule', {
      'task_id': id,
      'previous_segment_id': rec.segmentId,
      'cutoff_ordinal': rec.ordinal,
      'segment_id': segmentId,
      'schedule': schedule.toJson(),
      'occurrence_id': occurrence,
      'original_slot': slot,
    }, now);
  }

  Future<void> _setSkipReason(domain.TaskRecurrence rec, String? reason) =>
      database.customStatement(
        'UPDATE occurrence_state SET skip_reason=? WHERE id=?',
        [reason, occurrenceId(rec.seriesId, rec.segmentId, rec.ordinal)],
      );

  /// Copies of the reminders of task [id] for the occurrence [occurrence],
  /// with IDs derived from that occurrence.
  Future<List<domain.ReminderRule>> _carriedReminders(
    String id,
    String occurrence,
  ) async {
    final reminders = <domain.ReminderRule>[];
    for (final r
        in await database
            .customSelect(
              'SELECT rule_json FROM reminder_rules '
              'WHERE task_id = ? AND deleted_at IS NULL ORDER BY id',
              variables: [Variable(id)],
            )
            .get()) {
      try {
        reminders.add(
          domain.ReminderRule.fromJson(
            jsonDecode(r.read<String>('rule_json')),
            id: _uuid.v5(occurrence, 'reminder:${reminders.length}'),
          ),
        );
      } on FormatException {
        continue;
      }
    }
    return reminders;
  }

  /// Writes the difference between two reminder lists of task [id].
  Future<void> _saveReminders(
    String id,
    List<domain.ReminderRule> old,
    List<domain.ReminderRule> next,
    int now,
  ) async {
    for (final rule in old) {
      if (next.any((r) => r.id == rule.id)) continue;
      await database.customStatement(
        'UPDATE reminder_rules SET deleted_at=? WHERE id=?',
        [now, rule.id],
      );
      await _record(rule.id!, 'reminder.delete', {
        'task_id': id,
        'deleted_at': now,
      }, now);
    }
    for (final rule in next) {
      final before = old.where((r) => r.id == rule.id).firstOrNull;
      if (before != null &&
          jsonEncode(before.toJson()) == jsonEncode(rule.toJson())) {
        continue;
      }
      await database.customStatement(
        'INSERT INTO reminder_rules(id,task_id,rule_json) VALUES (?,?,?) '
        'ON CONFLICT(id) DO UPDATE SET rule_json=excluded.rule_json, deleted_at=NULL',
        [rule.id, id, jsonEncode(rule.toJson())],
      );
      await _record(rule.id!, 'reminder.set', {
        'task_id': id,
        'rule': rule.toJson(),
      }, now);
    }
  }

  /// Removes the snooze of task [id], if it has one.
  Future<void> _clearSnooze(String id, int now) async {
    final removed = await database.customUpdate(
      'DELETE FROM snoozes WHERE task_id=?',
      variables: [Variable(id)],
      updates: {database.snoozes},
    );
    if (removed == 0) return;
    await _record('snooze:$id', 'snooze.clear', {'task_id': id}, now);
  }

  @override
  Future<void> snoozeTask(String id, DateTime? until) =>
      database.transaction(() async {
        final task = (await _readWorkspace()).tasks
            .where((t) => t.id == id)
            .firstOrNull;
        if (task == null) throw StateError('Task is no longer available.');
        final now = _now;
        if (until == null) {
          await _clearSnooze(id, now);
        } else {
          if (!task.status.isOpen) {
            throw StateError('Only an open task can be snoozed.');
          }
          final at = until.toUtc().millisecondsSinceEpoch;
          if (at <= now) {
            throw ArgumentError('Choose a time in the future.');
          }
          await database.customStatement(
            'INSERT INTO snoozes(task_id,until_instant,generation,suppressed_through) VALUES (?,?,1,?) '
            'ON CONFLICT(task_id) DO UPDATE SET until_instant=excluded.until_instant, '
            'suppressed_through=excluded.suppressed_through, generation=generation+1',
            [id, at, at],
          );
          await _record('snooze:$id', 'snooze.set', {
            'task_id': id,
            'until': at,
          }, now);
        }
        database.markTablesUpdated({database.tasks, database.snoozes});
      });

  /// Runs in the caller's transaction after task [id] opened or closed.
  Future<void> _statusChanged(
    String id, {
    required bool open,
    required String? reason,
    required int now,
  }) async {
    // A snooze belongs to one open spell of the task: closing ends it, and
    // reopening must not bring an old one back.
    await _clearSnooze(id, now);
    final row = await database
        .customSelect(
          'SELECT o.id AS occurrence, o.segment_id, o.ordinal, o.skip_reason, '
          'g.series_id, g.rule_json, g.engine_version, g.cutoff_ordinal, r.template_json '
          'FROM tasks t JOIN occurrence_state o ON o.id = t.occurrence_id '
          'JOIN recurrence_segments g ON g.id = o.segment_id '
          'JOIN recurrence_series r ON r.id = g.series_id '
          'WHERE t.id = ? AND r.deleted_at IS NULL',
          variables: [Variable(id)],
        )
        .getSingleOrNull();
    if (row == null) return;
    final segmentId = row.read<String>('segment_id');
    final seriesId = row.read<String>('series_id');
    final nextOrdinal = row.read<int>('ordinal') + 1;
    if ((reason ?? row.readNullable<String>('skip_reason')) !=
        row.readNullable<String>('skip_reason')) {
      await database.customStatement(
        'UPDATE occurrence_state SET skip_reason=? WHERE id=?',
        [reason, row.read<String>('occurrence')],
      );
    }
    final following = await database
        .customSelect(
          'SELECT o.id AS occurrence, o.skip_reason, o.overrides_json, '
          't.id AS task_id, t.status, t.deleted_at, '
          '(SELECT COUNT(*) FROM milestones m WHERE m.task_id = t.id '
          ' AND m.completed_at IS NOT NULL) AS steps_done '
          'FROM occurrence_state o LEFT JOIN tasks t ON t.occurrence_id = o.id '
          'WHERE o.segment_id = ? AND o.ordinal = ?',
          variables: [Variable(segmentId), Variable(nextOrdinal)],
        )
        .getSingleOrNull();
    if (open) {
      // Reopened: the occurrence is no longer skipped, and a next occurrence
      // nobody touched is withdrawn so undo does not leave two open rows.
      if (row.readNullable<String>('skip_reason') != null) {
        await database.customStatement(
          'UPDATE occurrence_state SET skip_reason=NULL WHERE id=?',
          [row.read<String>('occurrence')],
        );
      }
      if (following != null &&
          following.readNullable<String>('task_id') != null &&
          following.readNullable<int>('deleted_at') == null &&
          following.read<String>('status') == 'todo' &&
          following.read<int>('steps_done') == 0 &&
          following.readNullable<String>('skip_reason') == null &&
          following.read<String>('overrides_json') == '{}') {
        final nextId = following.read<String>('task_id');
        await database.customStatement(
          'UPDATE tasks SET deleted_at=?, updated_at=? WHERE id=?',
          [now, now, nextId],
        );
        await database.customStatement(
          "INSERT INTO tombstones(entity_id,entity_kind,deleted_at) VALUES (?,'task',?) ON CONFLICT(entity_id) DO UPDATE SET deleted_at=excluded.deleted_at",
          [nextId, now],
        );
        await database.customStatement(
          "UPDATE occurrence_state SET skip_reason='withdrawn' WHERE id=?",
          [following.read<String>('occurrence')],
        );
        await _record(nextId, 'task.delete', {
          'deleted_at': now,
          'reason': 'recurrence_withdrawn',
        }, now);
      }
      return;
    }
    final cutoff = row.readNullable<int>('cutoff_ordinal');
    if (cutoff != null && nextOrdinal >= cutoff) return;
    if (following != null) {
      // Never generate an occurrence twice. Bring back one that an undo
      // withdrew; anything else (edited, completed, deleted) stays as it is.
      final nextId = following.readNullable<String>('task_id');
      if (following.readNullable<String>('skip_reason') == 'withdrawn' &&
          nextId != null) {
        await database.customStatement(
          'UPDATE tasks SET deleted_at=NULL, updated_at=? WHERE id=?',
          [now, nextId],
        );
        await database.customStatement(
          'DELETE FROM tombstones WHERE entity_id=?',
          [nextId],
        );
        await database.customStatement(
          'UPDATE occurrence_state SET skip_reason=NULL WHERE id=?',
          [following.read<String>('occurrence')],
        );
        await _record(nextId, 'task.restore', {
          'deleted_at': null,
          'updated_at': now,
          'reason': 'recurrence_advance',
        }, now);
        // Its reminders follow the occurrence that just closed, which may
        // have changed since the undo.
        final own = <domain.ReminderRule>[];
        for (final r
            in await database
                .customSelect(
                  'SELECT id, rule_json FROM reminder_rules '
                  'WHERE task_id = ? AND deleted_at IS NULL',
                  variables: [Variable(nextId)],
                )
                .get()) {
          try {
            own.add(
              domain.ReminderRule.fromJson(
                jsonDecode(r.read<String>('rule_json')),
                id: r.read<String>('id'),
              ),
            );
          } on FormatException {
            own.add(
              domain.ReminderRule(
                id: r.read<String>('id'),
                unit: domain.ReminderUnit.minutes,
                value: 0,
                zone: 'UTC',
              ),
            );
          }
        }
        await _saveReminders(
          nextId,
          own,
          await _carriedReminders(id, following.read<String>('occurrence')),
          now,
        );
      }
      return;
    }
    final domain.RecurrenceSchedule schedule;
    final domain.RecurrenceTemplate template;
    try {
      if (row.read<int>('engine_version') > domain.recurrenceEngineVersion) {
        return;
      }
      schedule = domain.RecurrenceSchedule.fromJson(
        jsonDecode(row.read<String>('rule_json')),
      );
      template = domain.RecurrenceTemplate.fromJson(
        jsonDecode(row.read<String>('template_json')),
      );
    } on Object {
      // A series this build cannot read is left alone, never guessed at.
      return;
    }
    final slot = schedule.slot(nextOrdinal);
    if (slot == null) return; // The rule has ended.
    final occurrence = occurrenceId(seriesId, segmentId, nextOrdinal);
    // The deterministic IDs must be free. If something else already holds
    // one (only possible through a hand-made backup), generate nothing
    // rather than fail the completion.
    final stepIds = [
      for (var i = 0; i < template.milestones.length; i++)
        _uuid.v5(occurrence, 'milestone:$i'),
    ];
    // Reminders carry over from the occurrence that just closed.
    final reminders = await _carriedReminders(id, occurrence);
    final clash = await database
        .customSelect(
          'SELECT 1 FROM tasks WHERE id = ?1 UNION ALL '
          'SELECT 1 FROM milestones WHERE id IN (SELECT value FROM json_each(?2)) UNION ALL '
          'SELECT 1 FROM reminder_rules WHERE id IN (SELECT value FROM json_each(?3)) LIMIT 1',
          variables: [
            Variable(occurrence),
            Variable(jsonEncode(stepIds)),
            Variable(jsonEncode([for (final r in reminders) r.id])),
          ],
        )
        .get();
    if (clash.isNotEmpty) return;
    final liveTags = {
      for (final r
          in await database
              .customSelect(
                'SELECT id, name FROM tags WHERE deleted_at IS NULL',
              )
              .get())
        r.read<String>('id'): r.read<String>('name'),
    };
    await _insertNewTask(
      domain.Task(
        // Deterministic, so two devices generating the same slot agree.
        id: occurrence,
        title: template.title,
        description: template.description,
        status: domain.TaskStatus.todo,
        priority: domain.TaskPriority.values[template.priority],
        due: RecurrencePlan.slotDue(schedule, slot),
        estimateMinutes: template.estimateMinutes,
        createdAt: _instant(now),
        updatedAt: _instant(now),
        tags: [
          for (final tagId in template.tagIds)
            if (liveTags[tagId] case final name?) domain.Tag(tagId, name),
        ],
        milestones: [
          for (final (i, title) in template.milestones.indexed)
            domain.Milestone(id: stepIds[i], title: title),
        ],
        recurrence: domain.TaskRecurrence(
          seriesId: seriesId,
          segmentId: segmentId,
          ordinal: nextOrdinal,
          schedule: schedule,
          originalSlot: schedule.slotText(slot),
        ),
        reminders: reminders,
      ),
      now,
    );
  }

  /// Inserts a task that does not exist yet, with its steps, tag membership
  /// and, when [task] has one, its occurrence state, through journalled
  /// commands.
  Future<void> _insertNewTask(domain.Task task, int now) async {
    final rec = task.recurrence;
    final occurrence = rec == null
        ? null
        : occurrenceId(rec.seriesId, rec.segmentId, rec.ordinal);
    if (rec != null) {
      await database.customStatement(
        'INSERT INTO occurrence_state(id,segment_id,ordinal,original_slot,overrides_json,skip_reason) VALUES (?,?,?,?,?,?)',
        [
          occurrence,
          rec.segmentId,
          rec.ordinal,
          rec.originalSlot,
          jsonEncode(rec.overrides),
          rec.skipReason,
        ],
      );
    }
    await database.customStatement(
      'INSERT INTO tasks (id,title,description,status,priority,due_kind,due_date,due_instant,due_zone,due_wall_time,estimate_minutes,occurrence_id,created_at,updated_at,completed_at) '
      'VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
      [
        task.id,
        task.title,
        task.description,
        task.status.wire,
        task.priority.index,
        task.due.kind,
        task.due.date?.toString(),
        task.due.instant?.millisecondsSinceEpoch,
        task.due.zone,
        task.due.wallTime,
        task.estimateMinutes,
        occurrence,
        task.createdAt.millisecondsSinceEpoch,
        now,
        task.completedAt?.millisecondsSinceEpoch,
      ],
    );
    await _record(task.id, 'task.create', {
      // Like saveTask, a create carries only fields that differ from empty.
      for (final e in _fields(task).entries)
        if (e.value != null) e.key: e.value,
      'created_at': task.createdAt.millisecondsSinceEpoch,
      'updated_at': now,
      if (rec != null)
        'occurrence': {
          'series_id': rec.seriesId,
          'segment_id': rec.segmentId,
          'ordinal': rec.ordinal,
          'original_slot': rec.originalSlot,
        },
    }, now);
    for (final tag in task.tags) {
      await database.customStatement(
        'INSERT INTO task_tags(task_id,tag_id,removed) VALUES (?,?,0)',
        [task.id, tag.id],
      );
      await _record('membership:${task.id}:${tag.id}', 'task.tag', {
        'task_id': task.id,
        'tag_id': tag.id,
        'removed': false,
      }, now);
    }
    for (final (i, step) in task.milestones.indexed) {
      await database.customStatement(
        'INSERT INTO milestones(id,task_id,title,position,completed_at) VALUES (?,?,?,?,?)',
        [
          step.id,
          task.id,
          step.title,
          i,
          step.completedAt?.millisecondsSinceEpoch,
        ],
      );
      await _record(step.id!, 'milestone.create', {
        'task_id': task.id,
        'title': step.title,
        'completed_at': step.completedAt?.millisecondsSinceEpoch,
      }, now);
    }
    if (task.milestones.isNotEmpty) {
      await _record(task.id, 'task.milestone_order', {
        'ordered_ids': [for (final s in task.milestones) s.id],
      }, now);
    }
    await _saveReminders(task.id, const [], task.reminders, now);
  }

  @override
  Future<void> setCompleted(String id, {required bool completed}) =>
      database.transaction(() async {
        final task = (await _readWorkspace()).tasks
            .where((t) => t.id == id)
            .firstOrNull;
        if (task == null) throw StateError('Task is no longer available.');
        final status = completed
            ? domain.TaskStatus.completed
            : domain.TaskStatus.todo;
        if (task.status == status) return;
        final now = _now;
        await database.customUpdate(
          'UPDATE tasks SET status=?, completed_at=?, updated_at=? WHERE id=?',
          variables: [
            Variable(status.wire),
            Variable<int>(completed ? now : null),
            Variable(now),
            Variable(id),
          ],
          updates: {database.tasks},
        );
        await _record(id, 'task.status', {
          'status_group': {
            'status': status.wire,
            'completed_at': completed ? now : null,
          },
          'updated_at': now,
        }, now);
        if (task.status.isOpen != status.isOpen) {
          await _statusChanged(id, open: status.isOpen, reason: null, now: now);
        } else if (task.recurrence != null) {
          // A skipped occurrence that is completed after all is not skipped.
          await _setSkipReason(task.recurrence!, null);
        }
      });

  @override
  Future<void> skipOccurrence(String id) => database.transaction(() async {
    final task = (await _readWorkspace()).tasks
        .where((t) => t.id == id)
        .firstOrNull;
    if (task == null) throw StateError('Task is no longer available.');
    if (task.recurrence == null || !task.status.isOpen) {
      throw StateError('Only an open repeating task can be skipped.');
    }
    final now = _now;
    await database.customUpdate(
      "UPDATE tasks SET status='cancelled', completed_at=NULL, updated_at=? WHERE id=?",
      variables: [Variable(now), Variable(id)],
      updates: {database.tasks},
    );
    await _record(id, 'task.status', {
      'status_group': {'status': 'cancelled', 'completed_at': null},
      'updated_at': now,
      'skip_reason': 'skipped',
    }, now);
    await _statusChanged(id, open: false, reason: 'skipped', now: now);
  });

  @override
  Future<domain.DeleteReceipt> deleteTasks(Iterable<String> ids) =>
      database.transaction(() async {
        final receipt = <String, String>{};
        for (final id in ids.toSet()) {
          final now = _now;
          final changed = await database.customUpdate(
            'UPDATE tasks SET deleted_at=?, updated_at=? WHERE id=? AND deleted_at IS NULL',
            variables: [Variable(now), Variable(now), Variable(id)],
            updates: {database.tasks},
          );
          if (changed != 1) {
            throw StateError('A selected task is no longer available.');
          }
          await database.customStatement(
            'INSERT INTO tombstones(entity_id,entity_kind,deleted_at) VALUES (?,\'task\',?) ON CONFLICT(entity_id) DO UPDATE SET deleted_at=excluded.deleted_at',
            [id, now],
          );
          receipt[id] = await _record(id, 'task.delete', {
            'deleted_at': now,
          }, now);
        }
        return domain.DeleteReceipt(Map.unmodifiable(receipt));
      });
  @override
  Future<void> restoreTasks(domain.DeleteReceipt receipt) =>
      database.transaction(() async {
        for (final e in receipt.operations.entries) {
          final last = await database
              .customSelect(
                'SELECT operation_id FROM outbox WHERE entity_id=? ORDER BY sequence DESC LIMIT 1',
                variables: [Variable(e.key)],
              )
              .getSingle();
          if (last.read<String>('operation_id') != e.value) {
            throw StateError('Deletion changed; undo is no longer available.');
          }
          final changed = await database.customUpdate(
            'UPDATE tasks SET deleted_at=NULL,updated_at=? WHERE id=? AND deleted_at IS NOT NULL',
            variables: [Variable(_now), Variable(e.key)],
            updates: {database.tasks},
          );
          if (changed != 1) throw StateError('Task is not deleted.');
          await database.customStatement(
            'DELETE FROM tombstones WHERE entity_id=?',
            [e.key],
          );
          await _record(e.key, 'task.restore', {
            'expected_delete_operation': e.value,
            'deleted_at': null,
            'updated_at': _now,
          }, _now);
        }
      });
  String _name(String name) {
    final clean = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty || clean.length > 80) {
      throw ArgumentError('Use a name between 1 and 80 characters.');
    }
    return clean;
  }

  @override
  Future<String> saveTag(
    String name, {
    String? id,
  }) => database.transaction(() async {
    final clean = cleanTagName(name);
    if (clean.isEmpty || clean.length > 80) {
      throw ArgumentError('Use a name between 1 and 80 characters.');
    }
    final duplicate = await database
        .customSelect(
          'SELECT id FROM tags WHERE normalized_name=? AND deleted_at IS NULL',
          variables: [Variable(normalizedTagName(clean))],
        )
        .getSingleOrNull();
    if (duplicate != null && duplicate.read<String>('id') != id) {
      if (id == null) return duplicate.read<String>('id');
      throw ArgumentError('A tag with that name already exists.');
    }
    if (id != null) await _requireActive('tags', id);
    final key = id ?? _uuid.v4();
    await database.customStatement(
      'INSERT INTO tags(id,name,normalized_name) VALUES (?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,normalized_name=excluded.normalized_name',
      [key, clean, normalizedTagName(clean)],
    );
    await _record(key, id == null ? 'tag.create' : 'tag.edit', {
      'name': clean,
      'normalized_name': normalizedTagName(clean),
    }, _now);
    database.markTablesUpdated({database.tags});
    return key;
  });
  Future<void> _requireActive(String table, String id) async {
    // Table names are internal constants, never user input.
    final row = await database
        .customSelect(
          'SELECT id FROM $table WHERE id=? AND deleted_at IS NULL',
          variables: [Variable(id)],
        )
        .getSingleOrNull();
    if (row == null) throw StateError('Item is no longer available.');
  }

  @override
  Future<void> deleteTag(String id) => database.transaction(() async {
    await _requireActive('tags', id);
    await database.customUpdate(
      'UPDATE tags SET deleted_at=? WHERE id=?',
      variables: [Variable(_now), Variable(id)],
      updates: {database.tags},
    );
    await _record(id, 'tag.delete', {'deleted_at': _now}, _now);
  });
  @override
  Future<String> saveView(String name, TaskQuery query, {String? id}) =>
      database.transaction(() async {
        final clean = _name(name);
        final json = query.encode();
        if (id != null) await _requireActive('saved_views', id);
        final key = id ?? _uuid.v4();
        await database.customStatement(
          'INSERT INTO saved_views(id,name,spec_version,spec_json) VALUES (?,?,1,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,spec_version=1,spec_json=excluded.spec_json',
          [key, clean, json],
        );
        await _record(key, id == null ? 'view.create' : 'view.edit', {
          'name': clean,
          'spec_version': 1,
          'spec': query.toJson(),
        }, _now);
        database.markTablesUpdated({database.savedViews});
        return key;
      });
  @override
  Future<void> deleteView(String id) => database.transaction(() async {
    await _requireActive('saved_views', id);
    await database.customUpdate(
      'UPDATE saved_views SET deleted_at=? WHERE id=?',
      variables: [Variable(_now), Variable(id)],
      updates: {database.savedViews},
    );
    await _record(id, 'view.delete', {'deleted_at': _now}, _now);
    final pref = await database
        .customSelect(
          'SELECT value_json FROM shared_preferences WHERE "key"=\'default_view\'',
        )
        .getSingleOrNull();
    if (pref != null && jsonDecode(pref.read<String>('value_json')) == id) {
      await setDefaultView(null);
    }
  });
  @override
  Future<void> setDefaultView(String? id) => database.transaction(() async {
    if (id != null) await _requireActive('saved_views', id);
    await database.customStatement(
      'INSERT INTO shared_preferences("key",value_json) VALUES (\'default_view\',?) ON CONFLICT("key") DO UPDATE SET value_json=excluded.value_json',
      [jsonEncode(id)],
    );
    await _record('preference:default_view', 'preference.set', {
      'key': 'default_view',
      'value': id,
    }, _now);
    database.markTablesUpdated({database.sharedPreferences});
  });
  @override
  Future<ImportPlan> previewBackup(
    BackupDocument backup, {
    RestoreChoice onDifferent = RestoreChoice.keep,
  }) => database.transaction(
    () => _mergeBackup(backup, apply: false, onDifferent: onDifferent),
  );

  @override
  Future<ImportPlan> importBackup(
    BackupDocument backup, {
    RestoreChoice onDifferent = RestoreChoice.keep,
    void Function(int done, int total)? onProgress,
  }) => database.transaction(() async {
    // One pass over the journal instead of one search per command: the
    // journal has no index on the entity, so each search for an entity
    // that is new reads every row.
    final heads = <String, String>{
      for (final r
          in await database
              .customSelect(
                'SELECT entity_id, operation_id FROM outbox ORDER BY sequence',
              )
              .get())
        r.read<String>('entity_id'): r.read<String>('operation_id'),
    };
    return runZoned(
      () => _mergeBackup(
        backup,
        apply: true,
        onDifferent: onDifferent,
        onProgress: onProgress,
      ),
      zoneValues: {_journalHeads: heads},
    );
  });

  /// IDs in [table] mapped to whether the row is deleted. Table names are
  /// internal constants, never user input.
  Future<Map<String, bool>> _rowStates(String table) async => {
    for (final r
        in await database
            .customSelect(
              'SELECT id, deleted_at IS NOT NULL AS gone FROM $table',
            )
            .get())
      r.read<String>('id'): r.read<bool>('gone'),
  };

  /// Whether two versions of a task say the same. The IDs of steps and
  /// reminders are not content: replacing a task can give them new ones.
  bool _sameContent(domain.Task a, domain.Task b) {
    String shape(domain.Task t) => jsonEncode({
      ..._fields(t),
      'tags': t.tags.map((t) => t.id).toList()..sort(),
      'milestones': [
        for (final s in t.milestones)
          [s.title, s.completedAt?.millisecondsSinceEpoch],
      ],
      'reminders': [for (final r in t.reminders) jsonEncode(r.toJson())]
        ..sort(),
    });
    return shape(a) == shape(b);
  }

  /// Gives [current] the content of [source] through an ordinary edit. Steps
  /// and reminders that are still here keep their identity. An occurrence of
  /// a repeating task keeps its place in the series and its status, so that
  /// a restore never adds or withdraws other occurrences.
  Future<void> _replaceTask(
    domain.Workspace workspace,
    domain.Task current,
    domain.Task source,
  ) async {
    final series = current.recurrence != null;
    final free = [...current.milestones];
    final matched = <domain.Milestone, String>{};
    void match(bool Function(domain.Milestone, domain.Milestone) same) {
      for (final step in source.milestones) {
        if (matched.containsKey(step)) continue;
        final own = free.where((s) => same(s, step)).firstOrNull;
        if (own == null) continue;
        free.remove(own);
        matched[step] = own.id!;
      }
    }

    match((a, b) => a.id == b.id);
    match((a, b) => a.title == b.title);
    final reminders = {for (final r in current.reminders) r.key: r.id};
    await _saveIn(
      workspace,
      domain.TaskDraft(
        title: source.title,
        description: source.description,
        status: series ? current.status : source.status,
        priority: source.priority,
        // A repeating task cannot lose its date.
        due: series && source.due.kind == 'none' ? current.due : source.due,
        estimateMinutes: source.estimateMinutes,
        tagIds: [for (final t in source.tags) t.id],
        milestones: [
          for (final s in source.milestones)
            domain.Milestone(
              id: matched[s],
              title: s.title,
              completedAt: s.completedAt,
            ),
        ],
        repeat: current.recurrence?.rule,
        reminders: [
          for (final r in source.reminders)
            domain.ReminderRule(
              id: reminders[r.key],
              unit: r.unit,
              value: r.value,
              time: r.time,
              zone: r.zone,
            ),
        ],
      ),
      current,
      domain.RecurrenceScope.thisOccurrence,
      restores: source,
    );
  }

  /// Items whose ID is unknown here are created with their original IDs
  /// through ordinary journalled commands. Anything deleted on this device
  /// stays deleted. What is here with different content is left exactly as
  /// it is, unless [onDifferent] says otherwise.
  Future<ImportPlan> _mergeBackup(
    BackupDocument backup, {
    required bool apply,
    RestoreChoice onDifferent = RestoreChoice.keep,
    void Function(int done, int total)? onProgress,
  }) async {
    final workspace = await _readWorkspace();
    final now = _now;
    final replace = onDifferent == RestoreChoice.replace;
    final copy = onDifferent == RestoreChoice.copy;
    var replaced = 0, copied = 0, handled = 0;
    final total =
        backup.tags.length +
        backup.series.length +
        backup.tasks.length +
        backup.views.length;
    void step() => onProgress?.call(++handled, total);

    // Tags. A missing tag whose name already exists maps onto that tag,
    // because names are unique; that is the only name-based matching.
    final tagRows = await _rowStates('tags');
    final liveTags = {for (final t in workspace.tags) t.id: t};
    final byName = {
      for (final t in workspace.tags)
        normalizedTagName(cleanTagName(t.name)): t.id,
    };
    final tagMap = <String, String?>{};
    var tagsAdded = 0, tagsSame = 0, tagsDifferent = 0, tagsDeleted = 0;
    // Tags that are here first, with every rename: a missing tag maps by name,
    // and must see the names as they will be.
    final renames = <String, String>{};
    for (final tag in backup.tags) {
      if (tagRows[tag.id] == true) {
        step();
        tagsDeleted++;
        tagMap[tag.id] = null;
      } else if (liveTags[tag.id] case final current?) {
        step();
        final clean = cleanTagName(tag.name);
        current.name == clean ? tagsSame++ : tagsDifferent++;
        tagMap[tag.id] = tag.id;
        if (replace && current.name != clean) renames[tag.id] = clean;
      }
    }
    // Names are unique: one that another tag has is not taken over. One rename
    // can free the name another needs, so go on while any succeeds.
    for (var again = true; again;) {
      again = false;
      for (final MapEntry(key: id, value: clean) in [...renames.entries]) {
        final normalized = normalizedTagName(clean);
        if ((byName[normalized] ?? id) != id) continue;
        byName
          ..remove(normalizedTagName(cleanTagName(liveTags[id]!.name)))
          ..[normalized] = id;
        if (apply) await saveTag(clean, id: id);
        renames.remove(id);
        replaced++;
        again = true;
      }
    }
    for (final tag in backup.tags) {
      if (tagMap.containsKey(tag.id)) continue;
      step();
      final clean = cleanTagName(tag.name);
      final normalized = normalizedTagName(clean);
      if (byName[normalized] case final existing?) {
        tagsSame++;
        tagMap[tag.id] = existing;
      } else {
        tagsAdded++;
        tagMap[tag.id] = tag.id;
        byName[normalized] = tag.id;
        if (apply) {
          await database.customStatement(
            'INSERT INTO tags(id,name,normalized_name) VALUES (?,?,?)',
            [tag.id, clean, normalized],
          );
          await _record(tag.id, 'tag.create', {
            'name': clean,
            'normalized_name': normalized,
          }, now);
        }
      }
    }
    final tagNames = {
      ...{for (final t in workspace.tags) t.id: t},
      for (final t in backup.tags)
        if (tagMap[t.id] == t.id && !liveTags.containsKey(t.id))
          t.id: domain.Tag(t.id, cleanTagName(t.name)),
    };

    // Repeating series. One that is unknown here is created with its
    // segments; one already here, ended here, or sharing a segment ID with
    // something else is left exactly as it is.
    final seriesRows = await _rowStates('recurrence_series');
    final liveSeries = {for (final s in workspace.series) s.id: s};
    final segmentOwners = {
      for (final r
          in await database
              .customSelect('SELECT id, series_id FROM recurrence_segments')
              .get())
        r.read<String>('id'): r.read<String>('series_id'),
    };
    // Segment ID to series ID for segments an occurrence may attach to:
    // only series this restore adds, or ones identical here. A series that
    // changed here may have cut a segment the backup still extends.
    final usableSegments = <String, String>{};
    final takenSlots = {
      for (final r
          in await database
              .customSelect('SELECT segment_id, ordinal FROM occurrence_state')
              .get())
        '${r.read<String>('segment_id')}:${r.read<int>('ordinal')}',
    };
    var seriesAdded = 0, seriesSame = 0, seriesDifferent = 0, seriesDeleted = 0;
    for (final source in backup.series) {
      step();
      final template = domain.RecurrenceTemplate(
        title: source.template.title.trim(),
        description: source.template.description,
        priority: source.template.priority,
        estimateMinutes: source.template.estimateMinutes,
        tagIds: {for (final id in source.template.tagIds) ?tagMap[id]}.toList()
          ..sort(),
        milestones: [for (final m in source.template.milestones) m.trim()],
      );
      Object? shape(
        domain.RecurrenceTemplate t,
        List<domain.RecurrenceSegment> g,
      ) => {
        'template': t.toJson(),
        'segments': [
          for (final x in g) [x.id, x.schedule.toJson(), x.cutoffOrdinal],
        ],
      };
      if (seriesRows[source.id] == true) {
        seriesDeleted++;
      } else if (liveSeries[source.id] case final current?) {
        if (jsonEncode(shape(current.template, current.segments)) ==
            jsonEncode(shape(template, source.segments))) {
          seriesSame++;
          for (final g in source.segments) {
            usableSegments[g.id] = source.id;
          }
        } else {
          seriesDifferent++;
        }
      } else if (seriesRows.containsKey(source.id) ||
          source.segments.any((g) => segmentOwners.containsKey(g.id))) {
        seriesDifferent++;
      } else {
        seriesAdded++;
        for (final g in source.segments) {
          usableSegments[g.id] = source.id;
          segmentOwners[g.id] = source.id;
        }
        if (apply) {
          await database.customStatement(
            'INSERT INTO recurrence_series(id,template_json) VALUES (?,?)',
            [source.id, jsonEncode(template.toJson())],
          );
          for (final g in source.segments) {
            await database.customStatement(
              'INSERT INTO recurrence_segments(id,series_id,rule_json,engine_version,tzdata_version,cutoff_ordinal) VALUES (?,?,?,?,?,?)',
              [
                g.id,
                source.id,
                jsonEncode(g.schedule.toJson()),
                g.engineVersion,
                g.tzdataVersion,
                g.cutoffOrdinal,
              ],
            );
          }
          await _record(source.id, 'series.create', {
            'template': template.toJson(),
            'segments': [
              for (final g in source.segments)
                {
                  'segment_id': g.id,
                  'schedule': g.schedule.toJson(),
                  'cutoff_ordinal': g.cutoffOrdinal,
                },
            ],
          }, now);
        }
      }
    }

    // Tasks.
    final taskRows = await _rowStates('tasks');
    final stepRows = await _rowStates('milestones');
    final reminderRows = await _rowStates('reminder_rules');
    final liveTasks = {for (final t in workspace.tasks) t.id: t};
    var tasksAdded = 0, tasksSame = 0, tasksDifferent = 0, tasksDeleted = 0;
    // Different tasks with what they become, handled after every addition so
    // that no ID they give out can meet one still to be added.
    final changed = <(domain.Task, domain.Task)>[];
    final clashing = <domain.Task>[];
    for (final source in backup.tasks) {
      final tagIds = <String>{for (final t in source.tags) ?tagMap[t.id]};
      final completed = source.status == domain.TaskStatus.completed
          ? source.completedAt ?? _instant(now)
          : null;
      final task = domain.Task(
        id: source.id,
        title: source.title.trim(),
        description: source.description,
        status: source.status,
        priority: source.priority,
        due: source.due,
        estimateMinutes: source.estimateMinutes,
        createdAt: source.createdAt,
        updatedAt: _instant(now),
        completedAt: completed,
        tags: [for (final id in tagIds) tagNames[id]!],
        milestones: [
          for (final s in source.milestones)
            domain.Milestone(
              id: s.id,
              title: s.title.trim(),
              completedAt: s.completedAt,
            ),
        ],
        reminders: source.reminders,
      );
      if (taskRows[task.id] == true) {
        tasksDeleted++;
        step();
        continue;
      }
      if (liveTasks[task.id] case final current?) {
        if (_sameContent(current, task)) {
          tasksSame++;
          step();
        } else {
          tasksDifferent++;
          changed.add((current, task));
          if (!replace && !copy) step();
        }
        continue;
      }
      // A step or reminder ID that already belongs to something else cannot
      // be reused.
      if (task.milestones.any((s) => stepRows.containsKey(s.id)) ||
          task.reminders.any((r) => reminderRows.containsKey(r.id))) {
        tasksDifferent++;
        // There is no current version to replace.
        clashing.add(task);
        if (!copy) step();
        continue;
      }
      tasksAdded++;
      step();
      for (final s in task.milestones) {
        stepRows[s.id!] = false;
      }
      for (final r in task.reminders) {
        reminderRows[r.id!] = false;
      }
      // An occurrence keeps its place in a series only when that series is
      // usable here and the slot is free; otherwise it arrives as a plain task.
      final rec = source.recurrence;
      final slotKey = rec == null ? null : '${rec.segmentId}:${rec.ordinal}';
      final linked =
          rec != null &&
          usableSegments[rec.segmentId] == rec.seriesId &&
          takenSlots.add(slotKey!);
      if (!apply) continue;
      await _insertNewTask(
        domain.Task(
          id: task.id,
          title: task.title,
          description: task.description,
          status: task.status,
          priority: task.priority,
          due: task.due,
          estimateMinutes: task.estimateMinutes,
          createdAt: task.createdAt,
          updatedAt: task.updatedAt,
          completedAt: completed,
          tags: task.tags,
          milestones: task.milestones,
          recurrence: linked ? rec : null,
          reminders: task.reminders,
        ),
        now,
      );
    }

    if (replace && changed.isNotEmpty) {
      // Tags were added and renamed above; tasks are as they were.
      final current = domain.Workspace(
        workspace.tasks,
        [
          for (final id in {...tagMap.values.nonNulls, ...liveTags.keys})
            ?tagNames[id],
        ],
        workspace.views,
        workspace.defaultViewId,
        series: workspace.series,
      );
      for (final (own, source) in changed) {
        if (apply) await _replaceTask(current, own, source);
        replaced++;
        step();
      }
    }
    if (copy) {
      for (final source in [for (final (_, s) in changed) s, ...clashing]) {
        if (!apply) {
          copied++;
          continue;
        }
        await _insertNewTask(
          domain.Task(
            id: _uuid.v4(),
            title: source.title,
            description: source.description,
            status: source.status,
            priority: source.priority,
            due: source.due,
            estimateMinutes: source.estimateMinutes,
            createdAt: _instant(now),
            updatedAt: _instant(now),
            completedAt: source.completedAt,
            tags: source.tags,
            milestones: [
              for (final s in source.milestones)
                domain.Milestone(
                  id: _uuid.v4(),
                  title: s.title,
                  completedAt: s.completedAt,
                ),
            ],
            reminders: [
              for (final r in source.reminders)
                domain.ReminderRule(
                  id: _uuid.v4(),
                  unit: r.unit,
                  value: r.value,
                  time: r.time,
                  zone: r.zone,
                ),
            ],
          ),
          now,
        );
        copied++;
        step();
      }
    }

    // Saved views. Tag filters follow the tag mapping; a filter on a tag
    // that is unavailable here is kept as it was, as the app already allows.
    final viewRows = await _rowStates('saved_views');
    final liveViews = {for (final v in workspace.views) v.id: v};
    var viewsAdded = 0, viewsSame = 0, viewsDifferent = 0, viewsDeleted = 0;
    for (final source in backup.views) {
      step();
      final query = source.query.copy()
        ..tags = {for (final id in source.query.tags) tagMap[id] ?? id};
      final name = _name(source.name);
      if (viewRows[source.id] == true) {
        viewsDeleted++;
      } else if (viewRows.containsKey(source.id)) {
        final current = liveViews[source.id];
        if (current != null &&
            current.name == name &&
            current.query.encode() == query.encode()) {
          viewsSame++;
          continue;
        }
        viewsDifferent++;
        if (replace) {
          if (apply) await saveView(name, query, id: source.id);
          replaced++;
        } else if (copy) {
          if (apply) await saveView(name, query);
          copied++;
        }
      } else {
        viewsAdded++;
        if (apply) {
          await database.customStatement(
            'INSERT INTO saved_views(id,name,spec_version,spec_json) VALUES (?,?,1,?)',
            [source.id, name, query.encode()],
          );
          await _record(source.id, 'view.create', {
            'name': name,
            'spec_version': 1,
            'spec': query.toJson(),
          }, now);
        }
      }
    }

    if (apply) {
      database.markTablesUpdated({
        database.tasks,
        database.tags,
        database.taskTags,
        database.milestones,
        database.savedViews,
      });
    }
    return ImportPlan(
      tasks: ImportCount(
        added: tasksAdded,
        same: tasksSame,
        different: tasksDifferent,
        deleted: tasksDeleted,
      ),
      tags: ImportCount(
        added: tagsAdded,
        same: tagsSame,
        different: tagsDifferent,
        deleted: tagsDeleted,
      ),
      views: ImportCount(
        added: viewsAdded,
        same: viewsSame,
        different: viewsDifferent,
        deleted: viewsDeleted,
      ),
      series: ImportCount(
        added: seriesAdded,
        same: seriesSame,
        different: seriesDifferent,
        deleted: seriesDeleted,
      ),
      replaced: replaced,
      copied: copied,
    );
  }

  Future<String> _record(
    String entityId,
    String command,
    Map<String, Object?> changes,
    int now,
  ) async {
    final profile = await database
        .customSelect('SELECT * FROM profile_metadata WHERE singleton = 1')
        .getSingle();
    // Account transport and shadow rebasing arrive in phase 3. Never enqueue
    // an account command with invented base revisions in this foundation.
    if (profile.read<String>('profile_id') != 'guest') {
      throw StateError('Account commands are not available in this phase.');
    }
    final sequence = profile.read<int>('next_sequence');
    final operationId = _uuid.v4();
    final previous = await _latestOperation(entityId);
    final operation = ChangeOperation(
      operationId: operationId,
      deviceEpoch: profile.read<String>('device_epoch'),
      sequence: sequence,
      entityId: entityId,
      command: command,
      changes: changes,
      dependencies: [
        ...previous,
        for (final parent in ['task_id', 'tag_id'])
          if (changes[parent] is String)
            ...await _latestOperation(changes[parent]! as String),
      ],
    );
    await database.customStatement(
      'INSERT INTO outbox (operation_id, sequence, entity_id, envelope_json, created_at) '
      'VALUES (?, ?, ?, ?, ?)',
      [operationId, sequence, entityId, operation.encode(), now],
    );
    await database.customStatement(
      'UPDATE profile_metadata SET next_sequence = next_sequence + 1 WHERE singleton = 1',
    );
    await database.customStatement(
      'INSERT INTO history (id, entity_id, operation_id, kind, occurred_at, detail_json) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      [_uuid.v4(), entityId, operationId, command, now, jsonEncode(changes)],
    );
    await database.customStatement(
      'INSERT INTO notification_dirty (entity_id) VALUES (?) '
      'ON CONFLICT (entity_id) DO UPDATE SET generation = generation + 1',
      [entityId],
    );
    _heads?[entityId] = operationId;
    return operationId;
  }

  /// Zone key for the latest operation ID of every entity in the journal,
  /// held by a restore for the length of its transaction. Only code running
  /// inside that restore sees it, and it is discarded with the transaction.
  /// It stays correct only while the restore never continues after a failed
  /// or rolled-back command and never schedules work that outlives it.
  static final _journalHeads = Object();
  static Map<String, String>? get _heads =>
      Zone.current[_journalHeads] as Map<String, String>?;

  Future<List<String>> _latestOperation(String id) async {
    if (_heads case final heads?) {
      final head = heads[id];
      return head == null ? [] : [head];
    }
    final row = await database
        .customSelect(
          'SELECT operation_id FROM outbox WHERE entity_id=? ORDER BY sequence DESC LIMIT 1',
          variables: [Variable(id)],
        )
        .getSingleOrNull();
    return row == null ? [] : [row.read<String>('operation_id')];
  }
}
