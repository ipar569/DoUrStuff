import 'dart:async';

import 'package:uuid/uuid.dart';

import '../../domain/account_sync.dart';
import '../../domain/account_sync_rpc.dart';
import '../../domain/account_sync_policy.dart';
import '../../domain/account_task_validation.dart';
import '../../domain/account_view_validation.dart';
import '../../domain/ports.dart';
import '../../domain/query.dart';
import '../../domain/sync_conflict.dart';
import '../../domain/tag_normalization.dart';
import '../../domain/task.dart';
import 'account_bulk.dart';
import 'account_store.dart';

/// The task screen's view of one account profile: accepted state with this
/// device's own operations laid over it, as [AccountStore] projects it.
///
/// It reads and writes tasks with their tags and milestones, tags, saved
/// views and the default view, and deletes and restores tasks. Repeating
/// tasks, reminders and snoozing are refused, never dropped silently. Every
/// write is one or more local account commands in one transaction, whose
/// bases are the values this projection showed; nothing is sent from here.
final class AccountTaskRepository implements TaskRepository, ConflictReview {
  AccountTaskRepository(
    this._store, {
    this.clock = const SystemClock(),
    this.onCommitted,
  });

  final AccountStore _store;
  final Clock clock;

  /// Called after each committed command, for a sync worker's `kick`.
  final void Function()? onCommitted;

  static const unavailable =
      'Repeating tasks, reminders and snoozing are not available for account '
      'tasks yet.';

  /// A task this device has only downloaded carries no creation time: the
  /// protocol does not replicate one.
  static final unknownTime = DateTime.fromMillisecondsSinceEpoch(
    0,
    isUtc: true,
  );

  static SyncEntity _entity(String id) => SyncEntity(SyncEntityKind.task, [id]);
  static SyncEntity _tagEntity(String id) =>
      SyncEntity(SyncEntityKind.tag, [id]);
  static SyncEntity _viewEntity(String id) =>
      SyncEntity(SyncEntityKind.view, [id]);
  static SyncEntity _milestoneEntity(String id) =>
      SyncEntity(SyncEntityKind.milestone, [id]);
  static SyncEntity _membership(String task, String tag) =>
      SyncEntity(SyncEntityKind.membership, [task, tag]);
  static final _defaultView = SyncEntity(SyncEntityKind.preference, [
    'default_view',
  ]);

  final _inFlight = <Future<void>>{};
  var _closed = false;

  /// Every call that touches the file goes through here, so [close] can
  /// refuse new ones and wait for the rest.
  Future<T> _gate<T>(Future<T> Function() action) {
    if (_closed) return Future.error(StateError('Profile closed.'));
    final result = action();
    late final Future<void> done;
    done = result
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _inFlight.remove(done));
    _inFlight.add(done);
    return result;
  }

  /// Refuses further calls and completes when those in flight have ended.
  /// The owner calls this before closing the file: a transaction cut off by
  /// the close fails in the database isolate, where nothing can catch it.
  /// What waits for a keep mine / keep theirs choice: changes of this
  /// device the server kept aside, then work set aside on this device.
  @override
  Future<List<SyncConflict>> conflicts() => _gate(_conflicts);

  Future<List<SyncConflict>> _conflicts() => _store.db.transaction(() async {
    final review = await _store.review();
    return [
      for (final candidate in review.candidates)
        await _candidateConflict(candidate),
      for (final operation in review.setAside)
        await _setAsideConflict(operation),
    ];
  });

  /// Keeps this device's change: sent over what is kept now.
  @override
  Future<void> keepMine(String id) => _gate(() => _choose(id, mine: true));

  /// Keeps what the account has now and drops this device's change.
  @override
  Future<void> keepTheirs(String id) => _gate(() => _choose(id, mine: false));

  Future<void> _choose(String id, {required bool mine}) async {
    final now = clock.nowUtc();
    final [kind, key] = id.split(':');
    await _store.db.transaction(() async {
      final review = await _store.review();
      if (kind == 'server') {
        final candidate = review.candidates
            .where((c) => c.id == key)
            .firstOrNull;
        if (candidate == null) {
          throw StateError('Nothing to review here any more.');
        }
        final command = mine ? await _keepMineCommand(candidate) : null;
        if (mine && command == null) {
          throw StateError('This change cannot be kept any more.');
        }
        await _store.queueResolution(key, command: command, nowUtc: now);
        return;
      }
      final operation = review.setAside
          .where((o) => o.operationId == key)
          .firstOrNull;
      if (operation == null) {
        throw StateError('Nothing to review here any more.');
      }
      if (mine) await _reissue(operation, now);
      await _store.dismiss(key, now);
    });
    onCommitted?.call();
  }

  /// The command that sends [candidate]'s value as a new change, or null
  /// when it cannot apply over what the account has now.
  Future<String?> _keepMineCommand(RecoveryRecord candidate) async {
    final entity = candidate.operation.entity;
    final group = candidate.group;
    final value = candidate.operation.patches[group]!.value;
    final shadow = (await _store.projection(entity)).accepted;
    final single =
        entity.kind == SyncEntityKind.membership ||
        entity.kind == SyncEntityKind.preference;
    if (!single && shadow?.fields['existence']?.value != true) return null;
    if (group == 'existence') {
      if (value != false) return null;
      return switch (entity.kind) {
        SyncEntityKind.task => 'task.delete',
        SyncEntityKind.tag => 'tag.delete',
        SyncEntityKind.milestone => 'milestone.delete',
        SyncEntityKind.view => 'view.delete',
        _ => null,
      };
    }
    return switch ((entity.kind, group)) {
      (SyncEntityKind.task, 'status_group') => 'task.status',
      (SyncEntityKind.task, 'milestone_order') => 'task.milestone_order',
      (SyncEntityKind.task, _) => 'task.edit',
      (SyncEntityKind.tag, 'name') => 'tag.edit',
      (SyncEntityKind.milestone, 'title' || 'completion') => 'milestone.edit',
      (SyncEntityKind.view, 'name' || 'query') => 'view.edit',
      (SyncEntityKind.membership, 'membership') => 'task.tag',
      (SyncEntityKind.preference, 'value') => 'preference.set',
      _ => null,
    };
  }

  /// Commits [operation]'s change again with today's bases: only the parts
  /// that differ from what is shown now, under a new sequence.
  Future<void> _reissue(AccountOperation operation, DateTime now) async {
    final entity = operation.entity;
    final current = await _store.projection(entity);
    final create = operation.command.endsWith('.create');
    final dependencies = <OperationDependency>[];
    for (final dependency in operation.dependencies) {
      final view = await _store.projection(dependency.entity);
      if (!view.visible) {
        throw StateError('It depends on something that is gone.');
      }
      dependencies.addAll(_pendingExistence(dependency.entity, view));
    }
    if (operation.command == 'task.restore' || (create && !current.visible)) {
      if (current.visible) return;
      if (create && current.values.isNotEmpty) {
        throw StateError('It was deleted since; restore it first.');
      }
      await _store.commitCommand(
        operationId: const Uuid().v4(),
        entity: entity,
        command: operation.command,
        patches: operation.patches,
        dependencies: dependencies,
        restore: operation.restore,
        occurredAtUtc: now,
      );
      return;
    }
    final changed = {
      for (final MapEntry(key: group, value: patch)
          in operation.patches.entries)
        if (canonicalSyncJson(current.values[group]) !=
            canonicalSyncJson(patch.value))
          group: patch.value,
    };
    if (changed.isEmpty) return;
    // A create of something that exists now becomes edits of it.
    final commands = <String, Map<String, Object?>>{};
    for (final MapEntry(key: group, value: value) in changed.entries) {
      final command = create
          ? await _keepMineCommand(
              RecoveryRecord(
                id: operation.operationId,
                revision: 0,
                operation: operation,
                group: group,
                disposition: FieldDisposition.recovery,
              ),
            )
          : operation.command;
      if (command == null) {
        throw StateError('This change cannot be kept any more.');
      }
      (commands[command] ??= {})[group] = value;
    }
    for (final MapEntry(key: command, value: values) in commands.entries) {
      await _store.commitCommand(
        operationId: const Uuid().v4(),
        entity: entity,
        command: command,
        patches: {
          for (final MapEntry(key: group, value: value) in values.entries)
            group: FieldPatch(current.baseOf(group), value),
        },
        // A plain edit names nothing; creations and child commands (a task's
        // tag, a milestone order) keep naming the pending work they need.
        dependencies: command.endsWith('.edit') ? const [] : dependencies,
        occurredAtUtc: now,
      );
    }
  }

  Future<SyncConflict> _candidateConflict(RecoveryRecord candidate) async {
    final entity = candidate.operation.entity;
    final shadow = (await _store.projection(entity)).accepted;
    final group = candidate.group;
    final kept = shadow?.fields[group];
    return SyncConflict(
      id: 'server:${candidate.id}',
      subject: await _subject(entity, candidate.operation),
      field: _fieldLabel(group),
      mine: await _describe(group, candidate.operation.patches[group]!.value),
      theirs: shadow == null
          ? 'Not there'
          : shadow.fields['existence']?.value == false && group != 'existence'
          ? 'Deleted'
          : await _describe(group, kept?.value),
      canKeepMine: await _keepMineCommand(candidate) != null,
    );
  }

  Future<SyncConflict> _setAsideConflict(AccountOperation operation) async {
    final current = await _store.projection(operation.entity);
    final groups = operation.patches.keys.toList()..sort();
    return SyncConflict(
      id: 'local:${operation.operationId}',
      subject: await _subject(operation.entity, operation),
      field: groups.map(_fieldLabel).join(', '),
      mine: [
        for (final group in groups)
          await _describe(group, operation.patches[group]!.value),
      ].join('; '),
      theirs: current.values.isEmpty
          ? 'Not there'
          : [
              for (final group in groups)
                await _describe(group, current.values[group]),
            ].join('; '),
      canKeepMine: true,
    );
  }

  Future<String> _subject(SyncEntity entity, AccountOperation operation) async {
    Future<String> name(SyncEntity of, String group) async {
      final value =
          (await _store.projection(of)).values[group] ??
          (of == entity ? operation.patches[group]?.value : null);
      final text = value is Map ? value['name'] : value;
      return text is String && text.isNotEmpty ? '"$text"' : 'untitled';
    }

    return switch (entity.kind) {
      SyncEntityKind.task => 'Task ${await name(entity, 'title')}',
      SyncEntityKind.tag => 'Tag ${await name(entity, 'name')}',
      SyncEntityKind.milestone => 'Step ${await name(entity, 'title')}',
      SyncEntityKind.view => 'View ${await name(entity, 'name')}',
      SyncEntityKind.membership =>
        'Tag ${await name(_tagEntity(entity.key[1]), 'name')} on task '
            '${await name(_entity(entity.key[0]), 'title')}',
      SyncEntityKind.preference => 'Default view',
    };
  }

  static String _fieldLabel(String group) => switch (group) {
    'title' => 'Title',
    'description' => 'Description',
    'priority' => 'Priority',
    'status_group' => 'Status',
    'due' => 'Due',
    'estimate' => 'Estimate',
    'existence' => 'Deleted or not',
    'milestone_order' => 'Step order',
    'membership' => 'Tagged or not',
    'name' => 'Name',
    'query' => 'Filters',
    'completion' => 'Done or not',
    'parent' => 'Task',
    'value' => 'Default view',
    _ => group,
  };

  Future<String> _describe(String group, Object? value) async {
    switch ((group, value)) {
      case ('existence', final bool exists):
        return exists ? 'Kept' : 'Deleted';
      case ('membership', final bool tagged):
        return tagged ? 'Tagged' : 'Not tagged';
      case ('completion', _):
        return value == null ? 'Not done' : 'Done';
      case ('status_group', {'status': final String status}):
        return TaskStatus.values
                .where((s) => s.wire == status)
                .firstOrNull
                ?.label ??
            status;
      case ('priority', final String priority):
        return switch (priority) {
          'none' => 'No priority',
          'low' => 'Low',
          'medium' => 'Medium',
          'high' => 'High',
          _ => priority,
        };
      case ('name', {'name': final String name}):
        return name;
      case ('milestone_order', {'ordered_ids': final List ids}):
        return '${ids.length} steps in an order';
      case ('query', _):
        return 'Changed filters';
      case ('value', final String view):
        final name = (await _store.projection(_viewEntity(view)))
            .values['name'];
        return name is String ? name : 'A removed view';
      case (_, null):
        return 'None';
      case (_, final String text):
        return text.isEmpty ? 'Empty' : text;
      default:
        return 'Changed';
    }
  }

  Future<void> close() async {
    _closed = true;
    await Future.wait(_inFlight.toList());
  }

  Future<Workspace> readWorkspace() => _gate(_readWorkspace);

  Future<Workspace> _readWorkspace() => _store.db.transaction(() async {
    final tags = <String, Tag>{};
    for (final (entity, projection) in await _store.entities(
      SyncEntityKind.tag,
    )) {
      if (!projection.visible) continue;
      if (_tag(entity.key.single, projection) case final tag?) {
        tags[tag.id] = tag;
      }
    }
    final tagsOf = <String, List<Tag>>{};
    for (final (entity, projection) in await _store.entities(
      SyncEntityKind.membership,
    )) {
      final tag = tags[entity.key[1]];
      if (projection.visible && tag != null) {
        (tagsOf[entity.key[0]] ??= []).add(tag);
      }
    }
    final milestonesOf = <String, Map<String, Milestone>>{};
    for (final (entity, projection) in await _store.entities(
      SyncEntityKind.milestone,
    )) {
      final parent = projection.values['parent'];
      if (!projection.visible || parent is! String) continue;
      if (_milestone(entity.key.single, projection) case final step?) {
        (milestonesOf[parent] ??= {})[step.id!] = step;
      }
    }
    final tasks =
        [
          for (final view in await _store.tasks())
            if (view.projection.visible)
              ?_task(
                view,
                tags: tagsOf[view.id],
                milestones: milestonesOf[view.id],
              ),
        ]..sort((a, b) {
          final order = a.createdAt.compareTo(b.createdAt);
          return order != 0 ? order : a.id.compareTo(b.id);
        });
    final views = <SavedView>[];
    final invalidViews = <String, String>{};
    for (final (entity, projection) in await _store.entities(
      SyncEntityKind.view,
    )) {
      if (!projection.visible) continue;
      final name = projection.values['name'];
      try {
        views.add(
          SavedView(
            entity.key.single,
            name as String,
            _query(projection.values['query']),
          ),
        );
      } on Object {
        invalidViews[entity.key.single] = name is String ? name : '';
      }
    }
    views.sort((a, b) {
      final order = a.name.compareTo(b.name);
      return order != 0 ? order : a.id.compareTo(b.id);
    });
    final selected = (await _store.projection(_defaultView)).values['value'];
    return Workspace(
      List.unmodifiable(tasks),
      List.unmodifiable(
        tags.values.toList()..sort((a, b) {
          final order = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          return order != 0 ? order : a.id.compareTo(b.id);
        }),
      ),
      List.unmodifiable(views),
      views.any((v) => v.id == selected) ? selected as String : null,
      invalidViews: Map.unmodifiable(invalidViews),
    );
  });

  static Tag? _tag(String id, AccountProjection projection) {
    final name = projection.values['name'];
    return name is Map && name['name'] is String
        ? Tag(id, name['name'] as String)
        : null;
  }

  static Milestone? _milestone(String id, AccountProjection projection) {
    final title = projection.values['title'];
    final completion = projection.values['completion'];
    if (title is! String || completion is! int?) return null;
    return Milestone(
      id: id,
      title: title,
      completedAt: completion == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(completion, isUtc: true),
    );
  }

  /// Account filters use wire status tokens; the domain query, enum names.
  static TaskQuery _query(Object? value) {
    if (!validAccountViewQuery(value)) {
      throw const FormatException('Unsupported saved view.');
    }
    final map = (value as Map).cast<String, Object?>();
    return TaskQuery.fromJson({
      ...map,
      'statuses': [
        for (final status in map['statuses'] as List)
          status == TaskStatus.inProgress.wire
              ? TaskStatus.inProgress.name
              : status,
      ],
    });
  }

  /// Null for values this build cannot show. Accepted state is validated on
  /// the way in, so this guards against a newer protocol, not corruption.
  static Task? _task(
    AccountTaskView view, {
    List<Tag>? tags,
    Map<String, Milestone>? milestones,
  }) {
    final values = view.projection.values;
    try {
      final group = values['status_group'] as Map;
      final completed = group['completed_at'] as int?;
      return Task(
        id: view.id,
        title: values['title'] as String,
        description: values['description'] as String? ?? '',
        status: TaskStatus.values.firstWhere((s) => s.wire == group['status']),
        priority: TaskPriority.values.byName(values['priority'] as String),
        createdAt: view.createdHere ?? unknownTime,
        updatedAt: view.lastLocalCommand ?? unknownTime,
        completedAt: completed == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(completed, isUtc: true),
        due: _due(values['due']),
        estimateMinutes: values['estimate_minutes'] as int?,
        tags: List.unmodifiable(
          (tags ?? const <Tag>[]).toList()..sort((a, b) {
            final order = a.name.toLowerCase().compareTo(b.name.toLowerCase());
            return order != 0 ? order : a.id.compareTo(b.id);
          }),
        ),
        milestones: milestones == null
            ? const []
            : List.unmodifiable([
                for (final id in projectMilestoneOrder(
                  values['milestone_order'],
                  milestones.keys.toSet(),
                ))
                  milestones[id]!,
              ]),
      );
    } on Object {
      return null;
    }
  }

  static Due _due(Object? value) {
    if (value == null) return const Due.none();
    final due = value as Map;
    return switch (due['kind']) {
      'none' => const Due.none(),
      'date' => Due.date(CivilDate.parse(due['date'] as String)),
      'timed' => Due.timed(
        instant: DateTime.fromMillisecondsSinceEpoch(
          due['instant'] as int,
          isUtc: true,
        ),
        zone: due['zone'] as String,
        wallTime: due['wall_time'] as String,
      ),
      _ => throw const FormatException('Unknown due value.'),
    };
  }

  /// Subscribes before the first read, so no committed change is missed.
  @override
  Stream<Workspace> watchWorkspace() {
    late final StreamController<Workspace> out;
    StreamSubscription<void>? changes;
    var reading = false, again = false, cancelled = false;
    Future<void> read() async {
      if (reading) {
        again = true;
        return;
      }
      reading = true;
      try {
        do {
          again = false;
          final workspace = await readWorkspace();
          if (!cancelled) out.add(workspace);
        } while (again && !cancelled);
      } on Object catch (error, stack) {
        if (!cancelled) out.addError(error, stack);
      } finally {
        reading = false;
      }
    }

    out = StreamController<Workspace>(
      onListen: () {
        changes = _store.watchChanges().listen((_) => read());
        read();
      },
      onCancel: () {
        cancelled = true;
        return changes?.cancel();
      },
    );
    return out.stream;
  }

  @override
  Stream<List<Task>> watchTasks() => watchWorkspace().map((w) => w.tasks);

  @override
  Future<void> createTask(String title) => saveTask(TaskDraft(title: title));

  static Map<String, Object?> _status(TaskStatus status, DateTime? at) => {
    'status': status.wire,
    'completed_at': status == TaskStatus.completed
        ? at!.millisecondsSinceEpoch
        : null,
  };

  @override
  Future<Task> saveTask(
    TaskDraft draft, {
    Task? base,
    RecurrenceScope scope = RecurrenceScope.thisOccurrence,
  }) => _gate(() => _saveTask(draft, base: base, scope: scope));

  Future<Task> _saveTask(
    TaskDraft draft, {
    Task? base,
    RecurrenceScope scope = RecurrenceScope.thisOccurrence,
  }) async {
    draft.validate();
    // Only a new or changed description is checked: one the server accepted
    // before the cap is kept and must not block edits of other fields.
    if (base == null || draft.description != base.description) {
      final problem = accountDescriptionProblem(draft.description);
      if (problem != null) throw ArgumentError(problem);
    }
    if (draft.repeat != null || draft.reminders.isNotEmpty) {
      throw ArgumentError(unavailable);
    }
    final now = clock.nowUtc();
    final title = draft.title.trim();
    final id = base?.id ?? const Uuid().v4();
    final entity = _entity(id);
    final saved = await _store.db.transaction(() async {
      if (base == null) {
        await _store.commitCommand(
          operationId: const Uuid().v4(),
          entity: entity,
          command: 'task.create',
          patches: {
            for (final entry in {
              'existence': true,
              'title': title,
              'priority': draft.priority.name,
              'status_group': _status(draft.status, now),
              if (draft.description.isNotEmpty)
                'description': draft.description,
              if (draft.estimateMinutes != null)
                'estimate_minutes': draft.estimateMinutes,
              if (draft.due.kind != 'none') 'due': draft.due.toJson(),
            }.entries)
              entry.key: FieldPatch(const AbsentBase(), entry.value),
          },
          occurredAtUtc: now,
        );
      } else {
        final current = await _store.projection(entity);
        final shown = current.visible
            ? _task(AccountTaskView(id, current, null, null))
            : null;
        if (shown == null) throw StateError('Task is no longer available.');
        // Only what the user changed is proposed. A changed field must still
        // show what the editor opened with: its base is what was seen.
        final changes =
            <String, (Object?, Object?, Object?)>{
              // An untouched title is not a change, whatever its spacing.
              'title': (
                base.title,
                shown.title,
                draft.title == base.title ? base.title : title,
              ),
              'description': (
                base.description,
                shown.description,
                draft.description,
              ),
              'priority': (
                base.priority.name,
                shown.priority.name,
                draft.priority.name,
              ),
              'estimate_minutes': (
                base.estimateMinutes,
                shown.estimateMinutes,
                draft.estimateMinutes,
              ),
              'due': (
                base.due.toJson(),
                shown.due.toJson(),
                draft.due.toJson(),
              ),
              'status_group': (
                base.status.wire,
                shown.status.wire,
                draft.status.wire,
              ),
            }..removeWhere(
              (_, v) => canonicalSyncJson(v.$1) == canonicalSyncJson(v.$3),
            );
        if (changes.values.any(
          (v) => canonicalSyncJson(v.$1) != canonicalSyncJson(v.$2),
        )) {
          throw StateError('Task changed since it was opened.');
        }
        if (changes.isNotEmpty) {
          await _store.commitCommand(
            operationId: const Uuid().v4(),
            entity: entity,
            command: changes.length == 1 && changes.containsKey('status_group')
                ? 'task.status'
                : 'task.edit',
            patches: {
              for (final entry in changes.entries)
                entry.key: FieldPatch(
                  current.baseOf(entry.key),
                  entry.key == 'status_group'
                      ? _status(draft.status, now)
                      : entry.value.$3,
                ),
            },
            occurredAtUtc: now,
          );
        }
      }
      await _setTags(id, {...?base?.tags.map((t) => t.id)}, draft.tagIds, now);
      await _setMilestones(
        id,
        base?.milestones ?? const [],
        draft.milestones,
        now,
      );
      final task = await _readTask(id);
      if (task == null) throw StateError('Task is no longer available.');
      return task;
    });
    onCommitted?.call();
    return saved;
  }

  /// One task with its tags and milestones, or null when it is not shown.
  Future<Task?> _readTask(String id) async {
    final view = (await _store.tasks(only: id)).firstOrNull;
    if (view == null || !view.projection.visible) return null;
    final tags = <Tag>[];
    for (final (entity, projection) in await _store.entities(
      SyncEntityKind.membership,
      ofTask: id,
    )) {
      if (entity.key[0] != id || !projection.visible) continue;
      final tag = _tag(
        entity.key[1],
        await _store.projection(_tagEntity(entity.key[1])),
      );
      if (tag != null) tags.add(tag);
    }
    final milestones = <String, Milestone>{};
    for (final (entity, projection) in await _store.entities(
      SyncEntityKind.milestone,
    )) {
      if (!projection.visible || projection.values['parent'] != id) continue;
      if (_milestone(entity.key.single, projection) case final step?) {
        milestones[step.id!] = step;
      }
    }
    return _task(view, tags: tags, milestones: milestones);
  }

  /// What a child command needs when [entity] exists only as this device's
  /// work the server has not accepted: the operation that created it.
  static List<OperationDependency> _pendingExistence(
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

  /// Adds and removes the tags the editor changed. A pair that already has
  /// the wanted state is left alone.
  Future<void> _setTags(
    String task,
    Set<String> opened,
    List<String> wanted,
    DateTime now,
  ) async {
    final taskEntity = _entity(task);
    for (final tag in {...opened, ...wanted}) {
      final add = wanted.contains(tag);
      if (add == opened.contains(tag)) continue;
      final pair = _membership(task, tag);
      final current = await _store.projection(pair);
      if (current.visible == add) continue;
      final tagEntity = _tagEntity(tag);
      final tagView = await _store.projection(tagEntity);
      if (!tagView.visible) {
        if (add) throw StateError('Tag is no longer available.');
        continue;
      }
      await _store.commitCommand(
        operationId: const Uuid().v4(),
        entity: pair,
        command: 'task.tag',
        patches: {'membership': FieldPatch(current.baseOf('membership'), add)},
        dependencies: [
          ..._pendingExistence(taskEntity, await _store.projection(taskEntity)),
          ..._pendingExistence(tagEntity, tagView),
        ],
        occurredAtUtc: now,
      );
    }
  }

  /// Creates, edits, deletes and orders milestones as the editor left them.
  /// A milestone without an ID, or one the editor did not open, is new.
  Future<void> _setMilestones(
    String task,
    List<Milestone> opened,
    List<Milestone> wanted,
    DateTime now,
  ) async {
    final taskEntity = _entity(task);
    final openedById = {
      for (final step in opened)
        if (step.id != null) step.id!: step,
    };
    final kept = {
      for (final step in wanted)
        if (openedById.containsKey(step.id)) step.id!,
    };
    for (final id in openedById.keys) {
      if (kept.contains(id)) continue;
      final entity = _milestoneEntity(id);
      final current = await _store.projection(entity);
      if (current.values['existence'] != true) continue;
      await _store.commitCommand(
        operationId: const Uuid().v4(),
        entity: entity,
        command: 'milestone.delete',
        patches: {'existence': FieldPatch(current.baseOf('existence'), false)},
        occurredAtUtc: now,
      );
    }
    // A task saved without steps, before and now, has no order to change.
    if (opened.isEmpty && wanted.isEmpty) return;
    final ids = <String>[];
    for (final step in wanted) {
      final before = openedById[step.id];
      final title = before != null && step.title == before.title
          ? before.title
          : step.title.trim();
      final completion = step.completedAt?.millisecondsSinceEpoch;
      if (before == null) {
        final id = const Uuid().v4();
        ids.add(id);
        await _store.commitCommand(
          operationId: const Uuid().v4(),
          entity: _milestoneEntity(id),
          command: 'milestone.create',
          patches: {
            for (final entry in {
              'existence': true,
              'title': title,
              'completion': completion,
              'parent': task,
            }.entries)
              entry.key: FieldPatch(const AbsentBase(), entry.value),
          },
          dependencies: _pendingExistence(
            taskEntity,
            await _store.projection(taskEntity),
          ),
          occurredAtUtc: now,
        );
        continue;
      }
      ids.add(before.id!);
      final entity = _milestoneEntity(before.id!);
      final current = await _store.projection(entity);
      if (!current.visible) {
        throw StateError('A milestone was removed since the task was opened.');
      }
      final changes = <String, (Object?, Object?, Object?)>{
        'title': (before.title, current.values['title'], title),
        'completion': (
          before.completedAt?.millisecondsSinceEpoch,
          current.values['completion'],
          completion,
        ),
      }..removeWhere((_, v) => v.$1 == v.$3);
      if (changes.values.any((v) => v.$1 != v.$2)) {
        throw StateError('Task changed since it was opened.');
      }
      if (changes.isEmpty) continue;
      await _store.commitCommand(
        operationId: const Uuid().v4(),
        entity: entity,
        command: 'milestone.edit',
        patches: {
          for (final entry in changes.entries)
            entry.key: FieldPatch(current.baseOf(entry.key), entry.value.$3),
        },
        occurredAtUtc: now,
      );
    }
    final shown = await _store.visibleMilestoneOrder(taskEntity);
    if (canonicalSyncJson(shown) == canonicalSyncJson(ids)) return;
    final taskView = await _store.projection(taskEntity);
    await _store.commitCommand(
      operationId: const Uuid().v4(),
      entity: taskEntity,
      command: 'task.milestone_order',
      patches: {
        'milestone_order': FieldPatch(taskView.baseOf('milestone_order'), {
          'ordered_ids': ids,
        }),
      },
      dependencies: [
        ..._pendingExistence(taskEntity, taskView),
        for (final id in ids)
          ..._pendingExistence(
            _milestoneEntity(id),
            await _store.projection(_milestoneEntity(id)),
          ),
      ],
      occurredAtUtc: now,
    );
  }

  @override
  Future<void> setCompleted(String id, {required bool completed}) =>
      _gate(() => _setCompleted(id, completed: completed));

  Future<void> _setCompleted(String id, {required bool completed}) async {
    final now = clock.nowUtc();
    final entity = _entity(id);
    final changed = await _store.db.transaction(() async {
      final current = await _store.projection(entity);
      final shown = current.visible
          ? _task(AccountTaskView(id, current, null, null))
          : null;
      if (shown == null) throw StateError('Task is no longer available.');
      final next = completed ? TaskStatus.completed : TaskStatus.todo;
      if (shown.status == next) return false;
      await _store.commitCommand(
        operationId: const Uuid().v4(),
        entity: entity,
        command: 'task.status',
        patches: {
          'status_group': FieldPatch(
            current.baseOf('status_group'),
            _status(next, now),
          ),
        },
        occurredAtUtc: now,
      );
      return true;
    });
    if (changed) onCommitted?.call();
  }

  @override
  Future<void> skipOccurrence(String id) async =>
      throw UnsupportedError(unavailable);
  @override
  Future<void> snoozeTask(String id, DateTime? until) async =>
      throw UnsupportedError(unavailable);
  @override
  Future<DeleteReceipt> deleteTasks(Iterable<String> ids) =>
      _gate(() => _deleteTasks(ids));

  Future<DeleteReceipt> _deleteTasks(Iterable<String> ids) async {
    final now = clock.nowUtc();
    final receipt = await _store.db.transaction(() async {
      final targets = <BulkTaskTarget>[];
      for (final id in ids.toSet()) {
        final current = await _store.projection(_entity(id));
        if (!current.visible) {
          throw StateError('A selected task is no longer available.');
        }
        targets.add(BulkTaskTarget.delete(id, current.baseOf('existence')));
      }
      if (targets.isEmpty) return const DeleteReceipt({});
      final operations = await _store.commitBulk(
        batchId: const Uuid().v4(),
        targets: targets,
        occurredAtUtc: now,
      );
      return DeleteReceipt(
        Map.unmodifiable({
          for (final operation in operations)
            operation.entity.key.single: operation.operationId,
        }),
      );
    });
    if (receipt.operations.isNotEmpty) onCommitted?.call();
    return receipt;
  }

  /// Restoring needs the server's record of the deletion: a deletion that
  /// has not been accepted yet cannot be undone.
  @override
  Future<void> restoreTasks(DeleteReceipt receipt) =>
      _gate(() => _restoreTasks(receipt));

  Future<void> _restoreTasks(DeleteReceipt receipt) async {
    final now = clock.nowUtc();
    final restored = await _store.db.transaction(() async {
      final targets = <BulkTaskTarget>[];
      for (final MapEntry(key: id, value: deletion)
          in receipt.operations.entries) {
        final current = await _store.projection(_entity(id));
        final proposal = current.proposals
            .where((p) => p.operation.operationId == deletion)
            .firstOrNull;
        final target = proposal == null
            ? null
            : await _store.undoTarget(proposal.operation);
        if (target == null) {
          throw StateError(
            proposal != null && proposal.outcomes.isEmpty
                ? 'Undo is available once the deletion has synced.'
                : 'Deletion changed; undo is no longer available.',
          );
        }
        targets.add(target);
      }
      if (targets.isEmpty) return false;
      await _store.commitBulk(
        batchId: const Uuid().v4(),
        targets: targets,
        occurredAtUtc: now,
      );
      return true;
    });
    if (restored) onCommitted?.call();
  }

  @override
  Future<String> saveTag(String name, {String? id}) =>
      _gate(() => _saveTag(name, id: id));

  Future<String> _saveTag(String name, {String? id}) async {
    final clean = cleanTagName(name);
    if (clean.isEmpty || clean.length > 80) {
      throw ArgumentError('Use a name between 1 and 80 characters.');
    }
    final value = {'name': clean, 'normalized_name': normalizedTagName(clean)};
    if (!validAccountTagName(value)) {
      throw ArgumentError(
        'The name contains a character that cannot be stored.',
      );
    }
    final now = clock.nowUtc();
    final (key, changed) = await _store.db.transaction(() async {
      for (final (entity, projection) in await _store.entities(
        SyncEntityKind.tag,
      )) {
        final other = projection.values['name'];
        if (projection.visible &&
            entity.key.single != id &&
            other is Map &&
            other['normalized_name'] == value['normalized_name']) {
          if (id == null) return (entity.key.single, false);
          throw ArgumentError('A tag with that name already exists.');
        }
      }
      if (id == null) {
        final key = const Uuid().v4();
        await _store.commitCommand(
          operationId: const Uuid().v4(),
          entity: _tagEntity(key),
          command: 'tag.create',
          patches: {
            'existence': FieldPatch(const AbsentBase(), true),
            'name': FieldPatch(const AbsentBase(), value),
          },
          occurredAtUtc: now,
        );
        return (key, true);
      }
      final current = await _store.projection(_tagEntity(id));
      if (!current.visible) throw StateError('Item is no longer available.');
      if (canonicalSyncJson(current.values['name']) ==
          canonicalSyncJson(value)) {
        return (id, false);
      }
      await _store.commitCommand(
        operationId: const Uuid().v4(),
        entity: _tagEntity(id),
        command: 'tag.edit',
        patches: {'name': FieldPatch(current.baseOf('name'), value)},
        occurredAtUtc: now,
      );
      return (id, true);
    });
    if (changed) onCommitted?.call();
    return key;
  }

  @override
  Future<void> deleteTag(String id) =>
      _gate(() => _deleteEntity(_tagEntity(id), 'tag.delete'));

  @override
  Future<void> deleteView(String id) =>
      _gate(() => _deleteEntity(_viewEntity(id), 'view.delete'));

  Future<void> _deleteEntity(SyncEntity entity, String command) async {
    final now = clock.nowUtc();
    await _store.db.transaction(() async {
      final current = await _store.projection(entity);
      if (!current.visible) throw StateError('Item is no longer available.');
      await _store.commitCommand(
        operationId: const Uuid().v4(),
        entity: entity,
        command: command,
        patches: {'existence': FieldPatch(current.baseOf('existence'), false)},
        occurredAtUtc: now,
      );
    });
    onCommitted?.call();
  }

  @override
  Future<String> saveView(String name, TaskQuery query, {String? id}) =>
      _gate(() => _saveView(name, query, id: id));

  Future<String> _saveView(String name, TaskQuery query, {String? id}) async {
    final clean = cleanTagName(name);
    if (clean.isEmpty || clean.length > 80) {
      throw ArgumentError('Use a name between 1 and 80 characters.');
    }
    final encoded = encodeAccountViewQuery(query);
    if (!validAccountViewName(clean) || !validAccountViewQuery(encoded)) {
      throw ArgumentError('This view cannot be saved in an account.');
    }
    final now = clock.nowUtc();
    final (key, changed) = await _store.db.transaction(() async {
      if (id == null) {
        final key = const Uuid().v4();
        await _store.commitCommand(
          operationId: const Uuid().v4(),
          entity: _viewEntity(key),
          command: 'view.create',
          patches: {
            'existence': FieldPatch(const AbsentBase(), true),
            'name': FieldPatch(const AbsentBase(), clean),
            'query': FieldPatch(const AbsentBase(), encoded),
          },
          occurredAtUtc: now,
        );
        return (key, true);
      }
      final current = await _store.projection(_viewEntity(id));
      if (!current.visible) throw StateError('Item is no longer available.');
      final patches = {
        for (final entry in {'name': clean, 'query': encoded}.entries)
          if (canonicalSyncJson(current.values[entry.key]) !=
              canonicalSyncJson(entry.value))
            entry.key: FieldPatch(current.baseOf(entry.key), entry.value),
      };
      if (patches.isEmpty) return (id, false);
      await _store.commitCommand(
        operationId: const Uuid().v4(),
        entity: _viewEntity(id),
        command: 'view.edit',
        patches: patches,
        occurredAtUtc: now,
      );
      return (id, true);
    });
    if (changed) onCommitted?.call();
    return key;
  }

  @override
  Future<void> setDefaultView(String? id) => _gate(() => _setDefaultView(id));

  Future<void> _setDefaultView(String? id) async {
    final now = clock.nowUtc();
    final changed = await _store.db.transaction(() async {
      final dependencies = <OperationDependency>[];
      if (id != null) {
        final view = await _store.projection(_viewEntity(id));
        if (!view.visible) throw StateError('Item is no longer available.');
        dependencies.addAll(_pendingExistence(_viewEntity(id), view));
      }
      final current = await _store.projection(_defaultView);
      if (current.values['value'] == id) return false;
      final FieldBase base;
      try {
        base = current.baseOf('value');
      } on StateError {
        // Cleared by a view deletion not yet accepted: the base it will
        // have is not known until then.
        throw StateError(
          'The default view is changing; try again after it syncs.',
        );
      }
      await _store.commitCommand(
        operationId: const Uuid().v4(),
        entity: _defaultView,
        command: 'preference.set',
        patches: {'value': FieldPatch(base, id)},
        dependencies: dependencies,
        occurredAtUtc: now,
      );
      return true;
    });
    if (changed) onCommitted?.call();
  }
}
