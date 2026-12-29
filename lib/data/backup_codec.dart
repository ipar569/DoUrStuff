import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../domain/query.dart';
import '../domain/tag_normalization.dart';
import '../domain/task.dart';
import 'time_policy.dart';

/// A backup file that cannot be used. [message] is safe to show to the user
/// and never contains task content.
final class BackupFormatException implements Exception {
  const BackupFormatException(this.message);
  final String message;
  @override
  String toString() => 'BackupFormatException: $message';
}

/// The validated contents of a backup file.
final class BackupDocument {
  const BackupDocument({
    required this.exportId,
    required this.exportedAt,
    required this.tags,
    required this.tasks,
    required this.views,
    required this.defaultViewId,
    this.series = const [],
  });
  final String exportId;
  final DateTime exportedAt;
  final List<Tag> tags;
  final List<Task> tasks;
  final List<SavedView> views;
  final String? defaultViewId;

  /// Running repeating series (format v2). Tasks that are occurrences carry
  /// [Task.recurrence] pointing into this list.
  final List<RecurrenceSeries> series;
}

/// How many items of one kind a restore would add or leave alone.
final class ImportCount {
  const ImportCount({
    this.added = 0,
    this.same = 0,
    this.different = 0,
    this.deleted = 0,
  });

  /// Not on this device: restored with its original ID.
  final int added;

  /// Already here with the same content (or, for tags, the same name).
  final int same;

  /// Here with different content: kept unless the user chose otherwise.
  final int different;

  /// Deleted on this device: stays deleted.
  final int deleted;
}

/// What a restore does with items that are here with different content.
/// Items deleted here are never brought back, whatever is chosen.
enum RestoreChoice {
  /// The version on this device stays.
  keep,

  /// Tasks, tag names and saved views take the backup's content. A task keeps
  /// its place in a repeating series.
  replace,

  /// The backup's version of a task or saved view is added as a new one.
  copy,
}

/// The outcome of merging a backup into the current workspace. Unless the
/// user chose a [RestoreChoice] that says otherwise, a restore only ever adds
/// missing items; it never deletes or revives anything.
final class ImportPlan {
  const ImportPlan({
    required this.tasks,
    required this.tags,
    required this.views,
    this.series = const ImportCount(),
    this.replaced = 0,
    this.copied = 0,
  });
  final ImportCount tasks, tags, views, series;

  /// Different items that are replaced, or added as copies. Fewer than
  /// [different] when an item cannot be: a tag whose name another tag has
  /// now, or a task whose steps or reminders belong to another one.
  final int replaced, copied;

  /// Items a [RestoreChoice] applies to. Repeat rules are always kept.
  int get different => tasks.different + tags.different + views.different;
  int get added => tasks.added + tags.added + views.added + series.added;
}

/// Implemented by repositories that can merge a validated backup.
abstract interface class BackupImporter {
  /// Computes what [importBackup] would do, without changing anything.
  Future<ImportPlan> previewBackup(
    BackupDocument backup, {
    RestoreChoice onDifferent = RestoreChoice.keep,
  });

  /// Applies the merge in one transaction and returns what was done.
  /// [onProgress] is told how many of all items have been handled; nothing
  /// is saved until the last one is.
  Future<ImportPlan> importBackup(
    BackupDocument backup, {
    RestoreChoice onDifferent = RestoreChoice.keep,
    void Function(int done, int total)? onProgress,
  });
}

/// Portable backup format v3. See docs/architecture/backup-format-v3.md.
/// Version 1 files (no recurrence data) are still read.
///
/// Credentials, device identity, history and sync state are never exported.
/// Decoding validates everything and changes nothing.
abstract final class BackupCodec {
  static const format = 'dourstuff-backup';
  static const version = 3;

  /// Larger files are rejected before parsing.
  static const maxCharacters = 64 * 1024 * 1024;

  /// Entity IDs use the lowercase UUID shape the app generates and the
  /// account protocol requires, so a restore cannot introduce other shapes.
  static final _id = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static final _exportId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  static String encode(
    Workspace workspace, {
    required String exportId,
    required DateTime exportedAt,
  }) {
    String time(DateTime value) => value.toUtc().toIso8601String();
    final data = <String, Object?>{
      'tags': [
        for (final tag in workspace.tags) {'id': tag.id, 'name': tag.name},
      ],
      'tasks': [
        for (final task in workspace.tasks)
          {
            'id': task.id,
            'title': task.title,
            'description': task.description,
            'status': task.status.wire,
            'priority': task.priority.name,
            'created_at': time(task.createdAt),
            'updated_at': time(task.updatedAt),
            'completed_at': task.completedAt == null
                ? null
                : time(task.completedAt!),
            'due': task.due.toJson(),
            'estimate_minutes': task.estimateMinutes,
            'tag_ids': [for (final tag in task.tags) tag.id],
            'occurrence': task.recurrence == null
                ? null
                : {
                    'series_id': task.recurrence!.seriesId,
                    'segment_id': task.recurrence!.segmentId,
                    'ordinal': task.recurrence!.ordinal,
                    'original_slot': task.recurrence!.originalSlot,
                    'overrides': task.recurrence!.overrides,
                    'skip_reason': task.recurrence!.skipReason,
                  },
            'milestones': [
              for (final step in task.milestones)
                {
                  'id': step.id,
                  'title': step.title,
                  'completed_at': step.completedAt == null
                      ? null
                      : time(step.completedAt!),
                },
            ],
            'reminders': [
              for (final rule in task.reminders)
                {'id': rule.id, ...rule.toJson()},
            ],
          },
      ],
      'views': [
        for (final view in workspace.views)
          {'id': view.id, 'name': view.name, 'query': view.query.toJson()},
      ],
      'default_view_id': workspace.defaultViewId,
      'series': [
        for (final series in workspace.series)
          {
            'id': series.id,
            'template': series.template.toJson(),
            'segments': [
              for (final segment in series.segments)
                {
                  'id': segment.id,
                  'schedule': segment.schedule.toJson(),
                  'engine_version': segment.engineVersion,
                  'tzdata_version': segment.tzdataVersion,
                  'cutoff_ordinal': segment.cutoffOrdinal,
                },
            ],
          },
      ],
    };
    return const JsonEncoder.withIndent('  ').convert({
      'format': format,
      'version': version,
      'export_id': exportId,
      'exported_at': time(exportedAt),
      'counts': {
        'tags': workspace.tags.length,
        'tasks': workspace.tasks.length,
        'views': workspace.views.length,
        'series': workspace.series.length,
      },
      'checksum': checksum(data),
      'data': data,
    });
  }

  static BackupDocument decode(String text) {
    if (text.length > maxCharacters) {
      throw const BackupFormatException('This backup file is too large.');
    }
    final Object? root;
    try {
      root = jsonDecode(text);
    } on FormatException {
      throw const BackupFormatException('This is not a DoUrStuff backup file.');
    }
    try {
      return _document(root);
    } on BackupFormatException {
      rethrow;
    } catch (_) {
      // Type, enum, date and limit failures from the field parsers below.
      throw const BackupFormatException(
        'This backup file is damaged or was edited. Nothing was changed.',
      );
    }
  }

  static BackupDocument _document(Object? root) {
    if (root is! Map || root['format'] != format) {
      throw const BackupFormatException('This is not a DoUrStuff backup file.');
    }
    final fileVersion = root['version'];
    if (fileVersion is! int || fileVersion < 1) throw const FormatException();
    if (fileVersion > version) {
      throw const BackupFormatException(
        'This backup was made by a newer DoUrStuff version. Update the app to use it.',
      );
    }
    final top = _object(root, const {
      'format',
      'version',
      'export_id',
      'exported_at',
      'counts',
      'checksum',
      'data',
    });
    final v2 = fileVersion >= 2;
    final v3 = fileVersion >= 3;
    final data = _object(top['data'], {
      'tags',
      'tasks',
      'views',
      'default_view_id',
      if (v2) 'series',
    });
    if (top['checksum'] != checksum(data)) {
      throw const BackupFormatException(
        'This backup file is damaged or was edited. Nothing was changed.',
      );
    }

    final tags = <String, Tag>{};
    for (final raw in data['tags'] as List) {
      final j = _object(raw, const {'id', 'name'});
      final name = j['name'] as String;
      // Same frozen trimming rule the repository applies when saving a tag.
      final clean = cleanTagName(name);
      if (clean.isEmpty || clean.length > 80) throw const FormatException();
      final tag = Tag(_newId(j['id'], tags.keys), name);
      tags[tag.id] = tag;
    }

    // Repeating series (v2). Template tags may name a tag deleted later.
    final series = <String, RecurrenceSeries>{};
    final segmentSeries = <String, String>{};
    final segmentsById = <String, RecurrenceSegment>{};
    for (final raw in v2 ? data['series'] as List : const []) {
      final j = _object(raw, const {'id', 'template', 'segments'});
      final id = _newId(j['id'], series.keys);
      final template = RecurrenceTemplate.fromJson(j['template']);
      if (!template.tagIds.every(_id.hasMatch) ||
          template.tagIds.toSet().length != template.tagIds.length) {
        throw const FormatException();
      }
      TaskDraft(
        title: template.title,
        description: template.description,
        estimateMinutes: template.estimateMinutes,
        milestones: [for (final m in template.milestones) Milestone(title: m)],
      ).validate();
      final segments = <RecurrenceSegment>[];
      for (final rawSegment in j['segments'] as List) {
        final g = _object(rawSegment, const {
          'id',
          'schedule',
          'engine_version',
          'tzdata_version',
          'cutoff_ordinal',
        });
        final schedule = RecurrenceSchedule.fromJson(g['schedule']);
        final first = schedule.slot(0);
        final engine = g['engine_version'] as int;
        final tzdata = g['tzdata_version'] as String;
        final cutoff = g['cutoff_ordinal'] as int?;
        if (first == null ||
            engine < 1 ||
            engine > recurrenceEngineVersion ||
            tzdata.isEmpty ||
            tzdata.length > 64 ||
            (cutoff != null && (cutoff < 0 || cutoff > _maxOrdinal))) {
          throw const FormatException();
        }
        if (schedule.time != null) {
          // Rejects an unknown zone.
          TimePolicy.resolve('$first', schedule.time!, schedule.zone!);
        }
        final segment = RecurrenceSegment(
          id: _newId(g['id'], segmentSeries.keys),
          schedule: schedule,
          engineVersion: engine,
          tzdataVersion: tzdata,
          cutoffOrdinal: cutoff,
        );
        segmentSeries[segment.id] = id;
        segmentsById[segment.id] = segment;
        segments.add(segment);
      }
      // Only the newest segment may still be generating.
      if (segments.isEmpty ||
          segments
              .take(segments.length - 1)
              .any((g) => g.cutoffOrdinal == null)) {
        throw const FormatException();
      }
      series[id] = RecurrenceSeries(
        id: id,
        template: template,
        segments: List.unmodifiable(segments),
      );
    }

    final tasks = <String, Task>{};
    final stepIds = <String>{};
    final reminderIds = <String>{};
    final slots = <String>{};
    for (final raw in data['tasks'] as List) {
      final j = _object(raw, {
        if (v2) 'occurrence',
        if (v3) 'reminders',
        'id',
        'title',
        'description',
        'status',
        'priority',
        'created_at',
        'updated_at',
        'completed_at',
        'due',
        'estimate_minutes',
        'tag_ids',
        'milestones',
      });
      final tagIds = (j['tag_ids'] as List).cast<String>();
      final steps = [
        for (final rawStep in j['milestones'] as List)
          () {
            final s = _object(rawStep, const {'id', 'title', 'completed_at'});
            return Milestone(
              id: _newId(s['id'], stepIds, remember: true),
              title: s['title'] as String,
              completedAt: _time(s['completed_at'], nullable: true),
            );
          }(),
      ];
      final reminders = [
        if (v3)
          for (final rawRule in j['reminders'] as List)
            () {
              final r = _object(rawRule, const {
                'id',
                'unit',
                'value',
                'time',
                'zone',
              });
              final rule = ReminderRule.fromJson({
                for (final e in r.entries)
                  if (e.key != 'id') e.key: e.value,
              }, id: _newId(r['id'], reminderIds, remember: true));
              // Rejects a zone the bundled rules do not know.
              TimePolicy.resolve('2000-01-01', rule.time, rule.zone);
              return rule;
            }(),
      ];
      TaskRecurrence? recurrence;
      if (j['occurrence'] != null) {
        final o = _object(j['occurrence'], const {
          'series_id',
          'segment_id',
          'ordinal',
          'original_slot',
          'overrides',
          'skip_reason',
        });
        final segment = segmentsById[o['segment_id'] as String]!;
        final ordinal = o['ordinal'] as int;
        final slot = o['original_slot'] as String;
        final skip = o['skip_reason'] as String?;
        if (segmentSeries[segment.id] != o['series_id'] ||
            ordinal < 0 ||
            ordinal > _maxOrdinal ||
            (segment.cutoffOrdinal != null &&
                ordinal >= segment.cutoffOrdinal!) ||
            !slots.add('${segment.id}:$ordinal') ||
            slot.length != (segment.schedule.time == null ? 10 : 16) ||
            (skip != null && skip != 'skipped' && skip != 'cancelled')) {
          throw const FormatException();
        }
        CivilDate.parse(slot.substring(0, 10));
        recurrence = TaskRecurrence(
          seriesId: o['series_id'] as String,
          segmentId: segment.id,
          ordinal: ordinal,
          schedule: segment.schedule,
          originalSlot: slot,
          overrides: (o['overrides'] as Map).cast<String, Object?>(),
          skipReason: skip,
        );
      }
      final task = Task(
        recurrence: recurrence,
        id: _newId(j['id'], tasks.keys),
        title: j['title'] as String,
        description: j['description'] as String,
        status: TaskStatus.values.firstWhere((s) => s.wire == j['status']),
        priority: TaskPriority.values.byName(j['priority'] as String),
        createdAt: _time(j['created_at'])!,
        updatedAt: _time(j['updated_at'])!,
        completedAt: _time(j['completed_at'], nullable: true),
        due: _due(j['due']),
        estimateMinutes: j['estimate_minutes'] as int?,
        tags: [for (final id in tagIds) tags[id]!],
        milestones: steps,
        reminders: reminders,
      );
      // Reuse the editor's limits for titles, description, estimate, steps
      // and reminders.
      (TaskDraft.from(task)
            ..milestones = [
              for (final s in steps)
                Milestone(title: s.title, completedAt: s.completedAt),
            ])
          .validate();
      tasks[task.id] = task;
    }

    final views = <String, SavedView>{};
    for (final raw in data['views'] as List) {
      final j = _object(raw, const {'id', 'name', 'query'});
      final query = TaskQuery.fromJson(j['query']);
      // A view may still name a tag that was deleted later; the app keeps
      // such views, so the backup keeps them too. IDs must be well formed.
      if (!query.tags.every(_id.hasMatch)) throw const FormatException();
      final view = SavedView(
        _newId(j['id'], views.keys),
        _name(j['name'], 80),
        query,
      );
      views[view.id] = view;
    }

    final defaultViewId = data['default_view_id'] as String?;
    if (defaultViewId != null && !views.containsKey(defaultViewId)) {
      throw const FormatException();
    }
    final counts = _object(top['counts'], {
      'tags',
      'tasks',
      'views',
      if (v2) 'series',
    });
    if ((v2 && counts['series'] != series.length) ||
        counts['tags'] != tags.length ||
        counts['tasks'] != tasks.length ||
        counts['views'] != views.length) {
      throw const FormatException();
    }
    return BackupDocument(
      exportId: _exportIdOf(top['export_id']),
      exportedAt: _time(top['exported_at'])!,
      tags: tags.values.toList(),
      tasks: tasks.values.toList(),
      views: views.values.toList(),
      defaultViewId: defaultViewId,
      series: series.values.toList(),
    );
  }

  static const _maxOrdinal = 1000000;

  static Map<String, Object?> _object(Object? value, Set<String> keys) {
    final map = (value as Map).cast<String, Object?>();
    if (map.length != keys.length || !map.keys.every(keys.contains)) {
      throw const FormatException();
    }
    return map;
  }

  static String _newId(
    Object? value,
    Iterable<String> seen, {
    bool remember = false,
  }) {
    final id = value as String;
    if (!_id.hasMatch(id) || seen.contains(id)) throw const FormatException();
    if (remember) (seen as Set<String>).add(id);
    return id;
  }

  static String _exportIdOf(Object? value) {
    final id = value as String;
    if (!_exportId.hasMatch(id)) throw const FormatException();
    return id;
  }

  static String _name(Object? value, int max) {
    final name = value as String;
    if (name.trim().isEmpty || name.trim().length > max) {
      throw const FormatException();
    }
    return name;
  }

  static DateTime? _time(Object? value, {bool nullable = false}) {
    if (value == null && nullable) return null;
    final parsed = DateTime.parse(value as String);
    if (!parsed.isUtc) throw const FormatException();
    return parsed;
  }

  static Due _due(Object? value) {
    if (!TimePolicy.validAccountDue(value)) throw const FormatException();
    final j = value as Map;
    return switch (j['kind']) {
      'date' => Due.date(CivilDate.parse(j['date'] as String)),
      'timed' => Due.timed(
        instant: DateTime.fromMillisecondsSinceEpoch(
          j['instant'] as int,
          isUtc: true,
        ),
        zone: j['zone'] as String,
        wallTime: j['wall_time'] as String,
      ),
      _ => const Due.none(),
    };
  }

  /// SHA-256 over the data object with recursively sorted keys, so the
  /// checksum does not depend on whitespace or key order in the file.
  static String checksum(Object? data) {
    Object? canonical(Object? v) => switch (v) {
      Map() => {
        for (final key in v.keys.cast<String>().toList()..sort())
          key: canonical(v[key]),
      },
      List() => [for (final item in v) canonical(item)],
      _ => v,
    };
    return 'sha256:${sha256.convert(utf8.encode(jsonEncode(canonical(data))))}';
  }
}
