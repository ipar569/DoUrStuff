import 'package:drift/drift.dart' show Variable;
import 'package:uuid/uuid.dart';

import '../../domain/account_recurrence_validation.dart';
import '../../domain/account_sync.dart';
import '../../domain/account_task_validation.dart';
import '../../domain/account_view_validation.dart';
import '../../domain/tag_normalization.dart';
import '../../domain/task.dart';
import '../recurrence_plan.dart';
import 'account_recurrence.dart';
import 'account_store.dart';
import 'database.dart' show AppDatabase;

/// The guest profile as it was read once for a copy: its workspace and the
/// immutable lineage that names it.
final class GuestSource {
  const GuestSource(this.lineage, this.workspace);
  final String lineage;
  final Workspace workspace;

  static Future<GuestSource> read(
    AppDatabase guest,
    Future<Workspace> Function() workspace,
  ) async {
    final row = await guest
        .customSelect('SELECT lineage_id FROM profile_metadata')
        .getSingle();
    return GuestSource(row.read<String>('lineage_id'), await workspace());
  }

  bool get isEmpty =>
      workspace.tasks.isEmpty &&
      workspace.tags.isEmpty &&
      workspace.views.isEmpty;
}

/// What a copy will do, or did. Titles are for the screen only.
final class GuestCopyReport {
  int tasks = 0, tags = 0, views = 0, repeating = 0;

  /// Guest items the account already has, or had and deleted. Left alone.
  int existingTasks = 0, existingViews = 0;

  /// Guest tags whose name the account already uses: that tag is used.
  int mergedTags = 0;

  /// Copied with the first part of a description that is over the account
  /// limit, and a closing note that says so.
  final shortened = <String>[];

  /// Copied with characters an account cannot store replaced.
  final cleaned = <String>[];

  /// Copied as a plain task: its repeat rule cannot be kept in an account.
  final notRepeating = <String>[];

  /// Not copied: an account cannot hold it.
  final refused = <String>[];

  int get added => tasks + tags + views;

  /// Adds the outcome of one task.
  void _add(GuestCopyReport task) {
    tasks += task.tasks;
    existingTasks += task.existingTasks;
    repeating += task.repeating;
    shortened.addAll(task.shortened);
    cleaned.addAll(task.cleaned);
    notRepeating.addAll(task.notRepeating);
    refused.addAll(task.refused);
  }
}

/// The account has not finished its first download, so what it already holds
/// is not known yet.
final class GuestCopyNotReady implements Exception {
  const GuestCopyNotReady();
}

/// Copies the guest profile into an account profile once, only when asked.
///
/// Every item keeps its guest ID, so an item the account already has, also
/// one it deleted, is recognised and left alone. One task with everything
/// under it is one transaction together with its `import_journal` row: an
/// interrupted copy continues where it stopped. The guest profile is only
/// read. Nothing is sent from here; the commands wait in the outbox like any
/// other edit.
final class GuestCopy {
  GuestCopy(this._store, this._source, this._now, {this.stopped});

  /// Asked between tasks: true ends the copy, to be continued later.
  final bool Function()? stopped;

  final AccountStore _store;
  final GuestSource _source;
  final DateTime _now;

  static const _uuid = Uuid();
  static const _whole = 'profile';
  static const shortenedNote =
      '\n\n[Shortened when copied to the account. The full text is in the '
      'task on the device it was copied from.]';

  /// Guest tag ID to account tag ID.
  final _tags = <String, String>{};

  /// Whether this guest profile was copied completely to this account.
  static Future<bool> done(AccountStore store, String lineage) async =>
      await store.db
          .customSelect(
            'SELECT 1 FROM import_journal WHERE source_lineage = ? '
            "AND source_id = ? AND state = 'complete'",
            variables: [Variable(lineage), const Variable(_whole)],
          )
          .getSingleOrNull() !=
      null;

  Future<String?> _journal(String sourceId) async =>
      (await _store.db
              .customSelect(
                'SELECT destination_id FROM import_journal '
                'WHERE source_lineage = ? AND source_id = ?',
                variables: [Variable(_source.lineage), Variable(sourceId)],
              )
              .getSingleOrNull())
          ?.read<String>('destination_id');

  Future<void> _record(String sourceId, String destination, String state) =>
      _store.db.customStatement(
        'INSERT INTO import_journal(source_lineage, source_id, '
        'destination_id, batch_id, state) VALUES (?, ?, ?, ?, ?) '
        'ON CONFLICT(source_lineage, source_id) DO UPDATE SET '
        'destination_id = excluded.destination_id, state = excluded.state',
        [_source.lineage, sourceId, destination, _source.lineage, state],
      );

  Future<void> _ready() async {
    if (await _store.checkpoint() == null) throw const GuestCopyNotReady();
  }

  /// Nothing is written.
  Future<GuestCopyReport> preview() async {
    await _ready();
    final report = GuestCopyReport();
    await _store.db.transaction(() async {
      await _planTags(report, write: false);
      for (final task in _source.workspace.tasks) {
        await _copyTask(task, report, write: false);
      }
      for (final view in _source.workspace.views) {
        await _copyView(view, report, write: false);
      }
    });
    report.refused.addAll(_source.workspace.invalidViews.values);
    return report;
  }

  Future<GuestCopyReport> run({
    void Function(int done, int total)? progress,
  }) async {
    await _ready();
    final report = GuestCopyReport();
    final workspace = _source.workspace;
    await _store.db.transaction(() => _planTags(report, write: true));
    // Oldest first, the order in which the account lists them.
    final tasks = workspace.tasks.reversed.toList();
    for (final (i, task) in tasks.indexed) {
      if (stopped?.call() ?? false) throw StateError('Copy interrupted.');
      progress?.call(i, tasks.length);
      final own = GuestCopyReport();
      try {
        await _store.db.transaction(() => _copyTask(task, own, write: true));
        report._add(own);
      } on ArgumentError {
        // Rolled back as a whole and named, never dropped silently.
        report.refused.add(task.title);
      } on FormatException {
        report.refused.add(task.title);
      }
    }
    progress?.call(tasks.length, tasks.length);
    await _store.db.transaction(() async {
      for (final view in workspace.views) {
        await _copyView(view, report, write: true);
      }
      await _copyDefaultView();
      await _record(_whole, _source.lineage, 'complete');
    });
    report.refused.addAll(workspace.invalidViews.values);
    return report;
  }

  static SyncEntity _entity(SyncEntityKind kind, String id) =>
      SyncEntity(kind, [id]);

  Future<bool> _exists(SyncEntity entity) async =>
      (await _store.projection(entity)).values.isNotEmpty;

  Future<void> _create(
    SyncEntity entity,
    String command,
    Map<String, Object?> values, {
    List<OperationDependency> dependencies = const [],
    DateTime? at,
  }) => _store.commitCommand(
    operationId: _uuid.v4(),
    entity: entity,
    command: command,
    patches: {
      for (final MapEntry(key: group, value: value) in values.entries)
        group: FieldPatch(const AbsentBase(), value),
    },
    dependencies: dependencies,
    occurredAtUtc: at ?? _now,
  );

  /// Text an account can store: characters it refuses become spaces, or the
  /// replacement character for half a surrogate pair.
  static String _clean(String value, {bool keepControls = false}) {
    final out = StringBuffer();
    for (final rune in value.runes) {
      if (rune >= 0xd800 && rune <= 0xdfff) {
        out.writeCharCode(0xfffd);
      } else if (rune == 0 ||
          !keepControls &&
              rune < 0x20 &&
              rune != 0x09 &&
              rune != 0x0a &&
              rune != 0x0d) {
        out.write(' ');
      } else {
        out.writeCharCode(rune);
      }
    }
    return out.toString();
  }

  static String _title(String value, void Function() cleaned) {
    final clean = _clean(value, keepControls: true).trim();
    if (clean != value.trim()) cleaned();
    return clean;
  }

  /// The description to copy, and whether it lost its end or characters.
  static (String, {bool cut, bool cleaned}) _description(String value) {
    final clean = _clean(value);
    if (clean.length <= maxAccountDescriptionUnits) {
      return (clean, cut: false, cleaned: clean != value);
    }
    var end = maxAccountDescriptionUnits - shortenedNote.length;
    final last = clean.codeUnitAt(end - 1);
    if (last >= 0xd800 && last <= 0xdbff) end--; // Not half a character.
    return (
      clean.substring(0, end) + shortenedNote,
      cut: true,
      cleaned: clean != value,
    );
  }

  /// Creates the guest's tags, or uses the account's tag of the same name.
  Future<void> _planTags(GuestCopyReport report, {required bool write}) async {
    final byName = <String, String>{};
    final known = <String, AccountProjection>{};
    for (final (entity, projection) in await _store.entities(
      SyncEntityKind.tag,
    )) {
      final id = entity.key.single;
      known[id] = projection;
      final name = projection.values['name'];
      if (projection.visible && name is Map) {
        byName[name['normalized_name'] as String] = id;
      }
    }
    for (final tag in _source.workspace.tags) {
      final before = await _journal(tag.id) ?? tag.id;
      if (known.containsKey(before)) {
        // Copied already. One deleted in the account stays deleted.
        _tags[tag.id] = before;
        report.mergedTags++;
        continue;
      }
      final name = cleanTagName(_clean(tag.name, keepControls: true));
      final value = {'name': name, 'normalized_name': normalizedTagName(name)};
      if (!validAccountTagName(value)) {
        report.refused.add(tag.name);
        continue;
      }
      final same = byName[value['normalized_name']];
      final id = same ?? tag.id;
      _tags[tag.id] = id;
      if (same == null) {
        report.tags++;
        byName[value['normalized_name']!] = id;
      } else {
        report.mergedTags++;
      }
      if (!write) continue;
      if (same == null) {
        await _create(_entity(SyncEntityKind.tag, id), 'tag.create', {
          'existence': true,
          'name': value,
        });
      }
      await _record(tag.id, id, 'copied');
    }
  }

  Future<void> _copyTask(
    Task task,
    GuestCopyReport report, {
    required bool write,
  }) async {
    final entity = _entity(SyncEntityKind.task, task.id);
    if (await _exists(entity)) {
      report.existingTasks++;
      return;
    }
    var cleaned = false;
    void changed() => cleaned = true;
    final title = _title(task.title, changed);
    final description = _description(task.description);
    final steps = [
      for (final step in task.milestones)
        (id: step.id!, title: _title(step.title, changed), step: step),
    ];
    if (title.isEmpty || steps.any((s) => s.title.isEmpty)) {
      report.refused.add(task.title);
      return;
    }
    final repeat = await _repeat(task, report);
    report.tasks++;
    if (description.cut) report.shortened.add(title);
    if (cleaned || description.cleaned) report.cleaned.add(title);
    if (repeat != null) report.repeating++;
    if (!write) return;
    final completed = task.completedAt ?? task.updatedAt;
    await _create(entity, 'task.create', {
      'existence': true,
      'title': title,
      'priority': task.priority.name,
      'status_group': {
        'status': task.status.wire,
        'completed_at': task.status == TaskStatus.completed
            ? completed.millisecondsSinceEpoch
            : null,
      },
      if (description.$1.isNotEmpty) 'description': description.$1,
      if (task.estimateMinutes != null)
        'estimate_minutes': task.estimateMinutes,
      if (task.due.kind != 'none') 'due': task.due.toJson(),
    }, at: task.createdAt);
    final parent = pendingExistence(entity, await _store.projection(entity));
    for (final tag in {for (final t in task.tags) ?_tags[t.id]}) {
      final tagEntity = _entity(SyncEntityKind.tag, tag);
      final current = await _store.projection(tagEntity);
      if (!current.visible) continue; // Deleted in the account.
      await _create(
        SyncEntity(SyncEntityKind.membership, [task.id, tag]),
        'task.tag',
        {'membership': true},
        dependencies: [...parent, ...pendingExistence(tagEntity, current)],
      );
    }
    final stepParents = <OperationDependency>[];
    for (final step in steps) {
      final stepEntity = _entity(SyncEntityKind.milestone, step.id);
      await _create(stepEntity, 'milestone.create', {
        'existence': true,
        'title': step.title,
        'completion': step.step.completedAt?.millisecondsSinceEpoch,
        'parent': task.id,
      }, dependencies: parent);
      if (stepParents.length < 31) {
        stepParents.addAll(
          pendingExistence(stepEntity, await _store.projection(stepEntity)),
        );
      }
    }
    if (steps.length > 1) {
      await _create(
        entity,
        'task.milestone_order',
        {
          'milestone_order': {
            'ordered_ids': [for (final step in steps) step.id],
          },
        },
        // At most 32; the server checks every listed step's task itself.
        dependencies: [...parent, ...stepParents],
      );
    }
    for (final rule in task.reminders) {
      await _create(
        _entity(SyncEntityKind.reminder, rule.id!),
        'reminder.create',
        {'existence': true, 'rule': rule.toJson(), 'parent': task.id},
        dependencies: parent,
      );
    }
    if (task.snoozedUntil != null && task.status.isOpen) {
      await _create(entity, 'task.snooze', {
        'snooze': task.snoozedUntil!.millisecondsSinceEpoch,
      });
    }
    if (repeat != null) {
      await AccountRecurrence(_store).startWith(
        seriesId: task.recurrence!.seriesId,
        segment: repeat.segment,
        template: repeat.template,
        now: _now,
      );
    }
    await _record(task.id, task.id, 'copied');
  }

  /// How the open newest occurrence of a running series continues in the
  /// account: a schedule that starts at it. Earlier occurrences are copied as
  /// the plain tasks they behave as, so no part of the old chain is needed.
  Future<({AccountSegment segment, (Map<String, Object?>, String) template})?>
  _repeat(Task task, GuestCopyReport report) async {
    final rec = task.recurrence;
    if (rec == null || !rec.isHead || !task.status.isOpen) return null;
    final series = _source.workspace.series
        .where((s) => s.id == rec.seriesId)
        .firstOrNull;
    if (series == null ||
        await _exists(_entity(SyncEntityKind.series, rec.seriesId))) {
      return null;
    }
    final template = series.template;
    void ignore() {}
    final values = <String, Object?>{
      'title': _title(template.title, ignore),
      'priority': template.priority,
      'estimate_minutes': template.estimateMinutes,
      'tag_ids': <String>{for (final id in template.tagIds) ?_tags[id]}.toList()
        ..sort(),
      'milestones': [for (final s in template.milestones) _title(s, ignore)],
    };
    try {
      final (schedule, _) = RecurrencePlan.segment(
        rule: rec.rule,
        due: task.due,
        from: rec,
      );
      if (!validAccountSeriesTemplate(values) ||
          !AccountRecurrence.templateFits(values)) {
        throw ArgumentError('This template cannot be kept in an account.');
      }
      final description = _description(template.description);
      // The task's own text may differ from its series'.
      if (description.cut && template.description != task.description) {
        report.shortened.add('${task.title} (repeats)');
      }
      return (
        segment: AccountSegment(
          _uuid.v5(rec.segmentId, 'copy:${rec.ordinal}'),
          task.id,
          schedule,
          recurrenceEngineVersion,
        ),
        template: (values, description.$1),
      );
    } on ArgumentError {
      report.notRepeating.add(task.title);
      return null;
    }
  }

  Future<void> _copyView(
    SavedView view,
    GuestCopyReport report, {
    required bool write,
  }) async {
    final entity = _entity(SyncEntityKind.view, view.id);
    if (await _exists(entity)) {
      report.existingViews++;
      return;
    }
    final name = cleanTagName(_clean(view.name, keepControls: true));
    final query = encodeAccountViewQuery(
      view.query.copy()
        ..tags = {for (final id in view.query.tags) _tags[id] ?? id},
    );
    if (!validAccountViewName(name) || !validAccountViewQuery(query)) {
      report.refused.add(view.name);
      return;
    }
    report.views++;
    if (!write) return;
    await _create(entity, 'view.create', {
      'existence': true,
      'name': name,
      'query': query,
    });
    await _record(view.id, view.id, 'copied');
  }

  /// Used only when the account has never had a default view.
  Future<void> _copyDefaultView() async {
    final id = _source.workspace.defaultViewId;
    if (id == null) return;
    final view = _entity(SyncEntityKind.view, id);
    final current = await _store.projection(view);
    final preference = SyncEntity(SyncEntityKind.preference, ['default_view']);
    if (!current.visible || await _exists(preference)) return;
    await _create(preference, 'preference.set', {
      'value': id,
    }, dependencies: pendingExistence(view, current));
  }
}
