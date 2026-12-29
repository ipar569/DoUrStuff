import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../domain/account_recurrence_validation.dart';
import '../../domain/account_sync.dart';
import '../../domain/recurrence_identity.dart';
import '../../domain/task.dart';
import '../recurrence_plan.dart';
import '../time_policy.dart';
import 'account_store.dart';

const _uuid = Uuid();

/// A task's `occurrence` group.
final class AccountOccurrence {
  const AccountOccurrence(
    this.seriesId,
    this.segmentId,
    this.ordinal,
    this.slot,
    this.schedule,
  );

  /// Null when the task is not an occurrence this build can read.
  static AccountOccurrence? of(AccountProjection? task) {
    final value = task?.values['occurrence'];
    if (!validAccountOccurrence(value)) return null;
    final json = value as Map;
    return AccountOccurrence(
      json['series_id'] as String,
      json['segment_id'] as String,
      json['ordinal'] as int,
      json['slot'] as String,
      RecurrenceSchedule.fromJson(json['schedule']),
    );
  }

  final String seriesId, segmentId, slot;
  final int ordinal;
  final RecurrenceSchedule schedule;

  String get nextId => occurrenceId(seriesId, segmentId, ordinal + 1);

  Map<String, Object?> toJson() => {
    'series_id': seriesId,
    'segment_id': segmentId,
    'ordinal': ordinal,
    'slot': slot,
    'schedule': schedule.toJson(),
  };
}

/// A series' `schedule` group: its one running segment.
final class AccountSegment {
  const AccountSegment(
    this.id,
    this.firstTaskId,
    this.schedule,
    this.engineVersion,
  );

  /// Null when the series ended, is unknown here, or needs a newer build. A
  /// series this build cannot read is left alone, never guessed at.
  static AccountSegment? of(AccountProjection? series) {
    if (series == null || !series.visible) return null;
    final value = series.values['schedule'];
    if (!validAccountSeriesSchedule(value)) return null;
    final json = value as Map;
    if (json['engine_version'] as int > recurrenceEngineVersion) return null;
    return AccountSegment(
      json['segment_id'] as String,
      json['first_task_id'] as String,
      RecurrenceSchedule.fromJson(json['schedule']),
      json['engine_version'] as int,
    );
  }

  final String id, firstTaskId;
  final RecurrenceSchedule schedule;
  final int engineVersion;

  Map<String, Object?> toJson() => {
    'segment_id': id,
    'first_task_id': firstTaskId,
    'schedule': schedule.toJson(),
    'engine_version': engineVersion,
    'tzdata_version': TimePolicy.tzdataVersion,
  };
}

/// Repeating series of one account profile. Occurrences after the first are
/// generated on the device that closes the one before, with IDs derived from
/// the series, so that two devices generating the same one agree.
///
/// Reopening an occurrence does not delete the generated next one: while the
/// earlier one is open and the next is untouched, it is only not shown.
final class AccountRecurrence {
  AccountRecurrence(this._store, {this._known = const {}});

  final AccountStore _store;

  /// Projections already read in this transaction, by entity identity.
  final Map<String, AccountProjection> _known;

  static SyncEntity _task(String id) => SyncEntity(SyncEntityKind.task, [id]);
  static SyncEntity _series(String id) =>
      SyncEntity(SyncEntityKind.series, [id]);
  static SyncEntity _step(String id) =>
      SyncEntity(SyncEntityKind.milestone, [id]);

  Future<AccountProjection> _read(SyncEntity entity) async =>
      _known[entity.identity] ?? await _store.projection(entity);

  Future<AccountSegment?> _running(String seriesId) async =>
      AccountSegment.of(await _read(_series(seriesId)));

  static bool isOpen(AccountProjection task) => const {
    'todo',
    'in_progress',
  }.contains((task.values['status_group'] as Map?)?['status']);

  /// Whether every group still has the value it was created with: one
  /// operation, or one accepted revision, supplied them all. Deleting it and
  /// taking that back leaves its content as it was, so existence is no change.
  static bool _untouched(AccountProjection entity) =>
      {
        for (final group in entity.values.keys)
          if (group != 'existence')
            entity.pendingSources[group] ??
                entity.accepted?.fields[group]?.revision.toString(),
      }.length ==
      1;

  /// Whether an occurrence still has exactly the tags it was generated with.
  /// The template is what it was then: changing it starts a new segment once
  /// a next occurrence exists.
  Future<bool> _hasTemplateTags(AccountOccurrence own) async {
    final template = (await _read(_series(own.seriesId))).values['template'];
    if (template is! Map) return false;
    final wanted = {for (final id in template['tag_ids'] as List) id as String};
    final has = <String>{
      for (final (pair, membership) in await _store.entities(
        SyncEntityKind.membership,
        ofTask: occurrenceId(own.seriesId, own.segmentId, own.ordinal),
      ))
        if (membership.visible) pair.key[1],
    };
    for (final id in {...wanted, ...has}) {
      if (wanted.contains(id) == has.contains(id)) continue;
      // A deleted tag is on neither, whatever its pairs say.
      final tag = await _store.projection(SyncEntity(SyncEntityKind.tag, [id]));
      if (tag.visible) return false;
    }
    return true;
  }

  /// A generated occurrence nobody touched whose predecessor is open again.
  Future<bool> isWithdrawn(AccountProjection task) async {
    final own = AccountOccurrence.of(task);
    if (own == null || own.ordinal == 0 || !task.visible) return false;
    if (!_untouched(task)) return false;
    final String previousId;
    if (own.ordinal > 1) {
      previousId = occurrenceId(own.seriesId, own.segmentId, own.ordinal - 1);
    } else {
      final running = await _running(own.seriesId);
      if (running?.id != own.segmentId) return false;
      previousId = running!.firstTaskId;
    }
    final previous = await _read(_task(previousId));
    final before = AccountOccurrence.of(previous);
    if (!previous.visible ||
        !isOpen(previous) ||
        before?.segmentId != own.segmentId ||
        before?.ordinal != own.ordinal - 1) {
      return false;
    }
    final order = task.values['milestone_order'];
    if (order is Map) {
      for (final id in order['ordered_ids'] as List) {
        final step = await _read(_step(id as String));
        // Removing a step is an edit of the occurrence.
        if (step.values.isNotEmpty && (!step.visible || !_untouched(step))) {
          return false;
        }
      }
    }
    return _hasTemplateTags(own);
  }

  /// What the task screen shows of [task]'s series; null once it ended.
  Future<TaskRecurrence?> of(AccountProjection task) async {
    final own = AccountOccurrence.of(task);
    if (own == null) return null;
    final running = await _running(own.seriesId);
    if (running == null) return null;
    var isHead = false;
    if (running.id == own.segmentId) {
      final next = await _read(_task(own.nextId));
      isHead = next.values.isEmpty || await isWithdrawn(next);
    }
    final status = (task.values['status_group'] as Map?)?['status'];
    return TaskRecurrence(
      seriesId: own.seriesId,
      segmentId: own.segmentId,
      ordinal: own.ordinal,
      schedule: own.schedule,
      originalSlot: own.slot,
      skipReason: status == TaskStatus.cancelled.wire ? 'skipped' : null,
      isHead: isHead,
    );
  }

  Future<void> _commit(
    SyncEntity entity,
    String command,
    Map<String, Object?> values,
    DateTime now, {
    AccountProjection? over,
    List<OperationDependency> dependencies = const [],
  }) => _store.commitCommand(
    operationId: _uuid.v4(),
    entity: entity,
    command: command,
    patches: {
      for (final MapEntry(key: group, value: value) in values.entries)
        group: FieldPatch(over?.baseOf(group) ?? const AbsentBase(), value),
    },
    dependencies: dependencies,
    occurredAtUtc: now,
  );

  /// The largest template kept in an account: with its base, one edit must
  /// fit a 64-KiB operation.
  static const maxTemplateBytes = 24000;

  static RecurrenceTemplate templateIn(AccountProjection series) =>
      RecurrenceTemplate.fromJson({
        ...series.values['template'] as Map,
        'description': series.values['description'] as String? ?? '',
      });

  /// Whether [template] fits its own operation and an occurrence made from
  /// it fits one too: that names every step by ID next to the description,
  /// which can take 24 KB.
  static bool templateFits(Map<String, Object?> template) =>
      utf8.encode(jsonEncode(template)).length <= maxTemplateBytes &&
      (template['milestones'] as List).length <= maxTemplateSteps;
  static const maxTemplateSteps = 800;

  static (Map<String, Object?>, String) _template(Task task) {
    final json = RecurrencePlan.templateOf(task).toJson();
    final description = json.remove('description') as String;
    if (!templateFits(json)) {
      throw ArgumentError(
        'This task has too many steps to repeat in an account.',
      );
    }
    return (json, description);
  }

  /// Makes the saved [task] occurrence 0 of a new series.
  Future<void> start(Task task, RecurrenceSchedule schedule, DateTime now) =>
      startWith(
        seriesId: _uuid.v4(),
        segment: AccountSegment(
          _uuid.v4(),
          task.id,
          schedule,
          recurrenceEngineVersion,
        ),
        template: _template(task),
        now: now,
      );

  Future<void> startWith({
    required String seriesId,
    required AccountSegment segment,
    required (Map<String, Object?>, String) template,
    required DateTime now,
  }) async {
    await _commit(_series(seriesId), 'series.create', {
      'existence': true,
      'template': template.$1,
      'description': template.$2,
      'schedule': segment.toJson(),
    }, now);
    await place(
      segment.firstTaskId,
      AccountOccurrence(
        seriesId,
        segment.id,
        0,
        segment.schedule.slotText(segment.schedule.slot(0)!),
        segment.schedule,
      ),
      now,
    );
  }

  Future<void> place(
    String task,
    AccountOccurrence occurrence,
    DateTime now,
  ) async => _commit(
    _task(task),
    'task.occurrence',
    {'occurrence': occurrence.toJson()},
    now,
    over: await _store.projection(_task(task)),
  );

  Future<void> _removeWithdrawn(TaskRecurrence from, DateTime now) async {
    final id = occurrenceId(from.seriesId, from.segmentId, from.ordinal + 1);
    final next = await _store.projection(_task(id));
    if (await isWithdrawn(next)) {
      await _commit(
        _task(id),
        'task.delete',
        {'existence': false},
        now,
        over: next,
      );
    }
  }

  /// Ends the series of an occurrence; its occurrences stay as plain tasks.
  Future<void> end(TaskRecurrence from, DateTime now) async {
    await _removeWithdrawn(from, now);
    final series = _series(from.seriesId);
    await _commit(
      series,
      'series.delete',
      {'existence': false},
      now,
      over: await _store.projection(series),
    );
  }

  /// Carries the saved [task], an occurrence shown as [from], into the
  /// series "from here on". With a [schedule], or when a generated next
  /// occurrence is waiting out of sight with the old content, a new segment
  /// starts at this task. Returns whether one did.
  Future<bool> changeFuture(
    Task task,
    TaskRecurrence from,
    RecurrenceSchedule? schedule,
    DateTime now,
  ) async {
    final entity = _series(from.seriesId);
    final series = await _store.projection(entity);
    final (template, description) = _template(task);
    final changes = <String, Object?>{
      if (canonicalSyncJson(series.values['template']) !=
          canonicalSyncJson(template))
        'template': template,
      if (series.values['description'] != description)
        'description': description,
    };
    if (schedule == null && changes.isNotEmpty) {
      final next = await _store.projection(
        _task(occurrenceId(from.seriesId, from.segmentId, from.ordinal + 1)),
      );
      if (next.values.isNotEmpty) {
        (schedule, _) = RecurrencePlan.segment(
          rule: from.rule,
          due: task.due,
          from: from,
        );
      }
    }
    if (schedule != null) {
      await _removeWithdrawn(from, now);
      final segment = AccountSegment(
        _uuid.v4(),
        task.id,
        schedule,
        recurrenceEngineVersion,
      );
      changes['schedule'] = segment.toJson();
      await place(
        task.id,
        AccountOccurrence(
          from.seriesId,
          segment.id,
          0,
          schedule.slotText(schedule.slot(0)!),
          schedule,
        ),
        now,
      );
    }
    // One group per operation: two large ones could exceed its size limit.
    for (final MapEntry(key: group, value: value) in changes.entries) {
      await _commit(entity, 'series.edit', {group: value}, now, over: series);
    }
    return schedule != null;
  }

  /// Creates the occurrence after task [id], which was just closed, unless
  /// the series ended or that occurrence exists. [reminders] carry over.
  Future<void> advance(
    String id,
    List<ReminderRule> reminders,
    DateTime now,
  ) async {
    final own = AccountOccurrence.of(await _store.projection(_task(id)));
    if (own == null) return;
    final series = await _store.projection(_series(own.seriesId));
    final running = AccountSegment.of(series);
    if (running == null) return;
    var ordinal = own.ordinal + 1;
    if (own.segmentId != running.id) {
      // Another device moved the series on. Continue it only if its newest
      // occurrence is closed too, or completing this one would repeat it.
      ordinal = 0;
      var last = await _store.projection(_task(running.firstTaskId));
      while (true) {
        final next = await _store.projection(
          _task(occurrenceId(own.seriesId, running.id, ordinal + 1)),
        );
        if (next.values.isEmpty) break;
        last = next;
        ordinal++;
      }
      if (last.visible && isOpen(last)) return;
      ordinal++;
    }
    final slot = running.schedule.slot(ordinal);
    if (slot == null) return; // The rule has ended.
    final nextId = occurrenceId(own.seriesId, running.id, ordinal);
    final next = _task(nextId);
    if ((await _store.projection(next)).values.isNotEmpty) return;
    final Due due;
    try {
      due = RecurrencePlan.slotDue(running.schedule, slot);
    } on FormatException {
      return; // A zone this build does not know: nothing is guessed.
    }
    final template = templateIn(series);
    final stepIds = [
      for (var i = 0; i < template.milestones.length; i++)
        _uuid.v5(nextId, 'milestone:$i'),
    ];
    await _commit(next, 'task.generate', {
      'existence': true,
      'title': template.title,
      'description': template.description,
      'priority': TaskPriority.values[template.priority].name,
      'estimate_minutes': template.estimateMinutes,
      'due': due.toJson(),
      'status_group': {'status': TaskStatus.todo.wire, 'completed_at': null},
      'occurrence': AccountOccurrence(
        own.seriesId,
        running.id,
        ordinal,
        running.schedule.slotText(slot),
        running.schedule,
      ).toJson(),
      if (stepIds.isNotEmpty) 'milestone_order': {'ordered_ids': stepIds},
    }, now);
    final parent = pendingExistence(next, await _store.projection(next));
    for (final (i, title) in template.milestones.indexed) {
      await _commit(
        _step(stepIds[i]),
        'milestone.generate',
        {
          'existence': true,
          'title': title,
          'completion': null,
          'parent': nextId,
        },
        now,
        dependencies: parent,
      );
    }
    for (final tagId in template.tagIds) {
      final tag = SyncEntity(SyncEntityKind.tag, [tagId]);
      final current = await _store.projection(tag);
      if (!current.visible) continue;
      await _commit(
        SyncEntity(SyncEntityKind.membership, [nextId, tagId]),
        'membership.generate',
        {'membership': true},
        now,
        dependencies: [...parent, ...pendingExistence(tag, current)],
      );
    }
    for (final rule in reminders) {
      await _commit(
        SyncEntity(SyncEntityKind.reminder, [
          _uuid.v5(nextId, 'reminder:${rule.key}'),
        ]),
        'reminder.generate',
        {'existence': true, 'rule': rule.toJson(), 'parent': nextId},
        now,
        dependencies: parent,
      );
    }
  }
}

/// What a child command needs when [entity] exists only as this device's
/// work the server has not accepted: the operation that created it.
List<OperationDependency> pendingExistence(
  SyncEntity entity,
  AccountProjection projection,
) => switch (projection.baseOf('existence')) {
  PredecessorBase(:final operationId, :final sequence) => [
    OperationDependency(
      entity: entity,
      operationId: operationId,
      sequence: sequence,
    ),
  ],
  _ => const [],
};
