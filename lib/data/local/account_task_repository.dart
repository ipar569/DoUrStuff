import 'dart:async';

import 'package:uuid/uuid.dart';

import '../../domain/account_sync.dart';
import '../../domain/account_task_validation.dart';
import '../../domain/ports.dart';
import '../../domain/query.dart';
import '../../domain/task.dart';
import 'account_store.dart';

/// The task screen's view of one account profile: accepted state with this
/// device's own operations laid over it, as [AccountStore] projects it.
///
/// Development preview only. It reads and writes the scalar task fields
/// (title, description, priority, estimate, due and status). Tags, milestones,
/// saved views, deletion, repeating tasks and reminders are refused, never
/// dropped silently. Every write is one local account command whose bases are
/// the values this projection showed; nothing is sent from here.
final class AccountTaskRepository implements TaskRepository {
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
      'Not available for account tasks in this development preview.';

  /// A task this device has only downloaded carries no creation time: the
  /// protocol does not replicate one.
  static final unknownTime = DateTime.fromMillisecondsSinceEpoch(
    0,
    isUtc: true,
  );

  static SyncEntity _entity(String id) => SyncEntity(SyncEntityKind.task, [id]);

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
  Future<void> close() async {
    _closed = true;
    await Future.wait(_inFlight.toList());
  }

  Future<Workspace> readWorkspace() => _gate(_readWorkspace);

  Future<Workspace> _readWorkspace() async {
    final tasks =
        [
          for (final view in await _store.tasks())
            if (view.projection.visible) ?_task(view),
        ]..sort((a, b) {
          final order = a.createdAt.compareTo(b.createdAt);
          return order != 0 ? order : a.id.compareTo(b.id);
        });
    return Workspace(List.unmodifiable(tasks), const [], const [], null);
  }

  /// Null for values this build cannot show. Accepted state is validated on
  /// the way in, so this guards against a newer protocol, not corruption.
  static Task? _task(AccountTaskView view) {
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
    final problem = accountDescriptionProblem(draft.description);
    if (problem != null) throw ArgumentError(problem);
    if (draft.tagIds.isNotEmpty ||
        draft.milestones.isNotEmpty ||
        draft.repeat != null ||
        draft.reminders.isNotEmpty) {
      throw ArgumentError(
        'Tags, milestones, repeating and reminders are not available for '
        'account tasks in this development preview.',
      );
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
      final view = (await _store.tasks(only: id)).firstOrNull;
      final task = view != null && view.projection.visible ? _task(view) : null;
      if (task == null) throw StateError('Task is no longer available.');
      return task;
    });
    onCommitted?.call();
    return saved;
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
  Future<DeleteReceipt> deleteTasks(Iterable<String> ids) async =>
      throw UnsupportedError(unavailable);
  @override
  Future<void> restoreTasks(DeleteReceipt receipt) async =>
      throw UnsupportedError(unavailable);
  @override
  Future<String> saveTag(String name, {String? id}) async =>
      throw UnsupportedError(unavailable);
  @override
  Future<void> deleteTag(String id) async =>
      throw UnsupportedError(unavailable);
  @override
  Future<String> saveView(String name, TaskQuery query, {String? id}) async =>
      throw UnsupportedError(unavailable);
  @override
  Future<void> deleteView(String id) async =>
      throw UnsupportedError(unavailable);
  @override
  Future<void> setDefaultView(String? id) async =>
      throw UnsupportedError(unavailable);
}
