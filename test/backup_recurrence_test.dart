import 'dart:convert';

import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:dourstuff/data/backup_codec.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/data/time_policy.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late LocalTaskRepository repo;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.initializeProfile('guest');
    repo = LocalTaskRepository(db);
  });
  tearDown(() => db.close());

  Future<(AppDatabase, LocalTaskRepository)> fresh() async {
    final other = AppDatabase(NativeDatabase.memory());
    await other.initializeProfile('guest');
    addTearDown(other.close);
    return (other, LocalTaskRepository(other));
  }

  Future<String> export(LocalTaskRepository from) async => BackupCodec.encode(
    await from.watchWorkspace().first,
    exportId: 'export-1',
    exportedAt: DateTime.utc(2026, 12, 21, 10),
  );

  /// Two series: a date-only one two occurrences in (first completed, with a
  /// this-occurrence override on the head), and a timed one that was
  /// rescheduled, so it has a cut segment.
  Future<String> seeded() async {
    final tag = await repo.saveTag('Home');
    final first = await repo.saveTask(
      TaskDraft(
        title: 'Water plants',
        tagIds: [tag],
        due: Due.date(CivilDate(2027, 1, 31)),
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.monthly),
        milestones: [const Milestone(title: 'Fill can')],
      ),
    );
    await repo.setCompleted(first.id, completed: true);
    final head = (await repo.watchTasks().first).singleWhere(
      (t) => t.recurrence!.isHead,
    );
    await repo.saveTask(
      TaskDraft.from(head)..title = 'Just the fern',
      base: head,
    );
    final timed = await repo.saveTask(
      TaskDraft(
        title: 'Stand-up',
        due: TimePolicy.resolve('2026-09-26', '02:30', 'Pacific/Auckland'),
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily, count: 9),
      ),
    );
    await repo.skipOccurrence(timed.id);
    final next = (await repo.watchTasks().first).singleWhere(
      (t) => t.title == 'Stand-up' && t.recurrence!.isHead,
    );
    await repo.saveTask(
      TaskDraft.from(next)
        ..repeat = RecurrenceRule(
          frequency: RecurrenceFrequency.weekly,
          count: 9,
        ),
      base: next,
      scope: RecurrenceScope.thisAndFuture,
    );
    await repo.saveTask(TaskDraft(title: 'Plain'));
    return export(repo);
  }

  String altered(String json, void Function(Map<String, dynamic>) change) {
    final root = jsonDecode(json) as Map<String, dynamic>;
    change(root);
    root['checksum'] = BackupCodec.checksum(root['data']);
    return jsonEncode(root);
  }

  String describe(Workspace w) => jsonEncode({
    'series': [
      for (final s in w.series)
        {
          'id': s.id,
          'template': s.template.toJson(),
          'segments': [
            for (final g in s.segments)
              [g.id, g.schedule.toJson(), g.engineVersion, g.cutoffOrdinal],
          ],
        },
    ],
    'tasks': {
      for (final t in w.tasks)
        t.id: [t.title, t.status.wire, t.due.toJson(), t.recurrence?.toJson()],
    },
  });

  test('format v2 round-trips series, segments and occurrence state', () async {
    final json = await seeded();
    final root = jsonDecode(json) as Map<String, dynamic>;
    expect(root['version'], 3);
    expect(root['counts']['series'], 2);
    final doc = BackupCodec.decode(json);
    final source = await repo.watchWorkspace().first;
    expect(doc.series.map((s) => s.id), source.series.map((s) => s.id));
    expect(doc.series.map((s) => s.segments.length).toList()..sort(), [1, 2]);
    for (final task in source.tasks) {
      final copy = doc.tasks.singleWhere((t) => t.id == task.id);
      final a = task.recurrence, b = copy.recurrence;
      expect(b == null, a == null);
      if (a == null) continue;
      expect(b!.seriesId, a.seriesId);
      expect(b.segmentId, a.segmentId);
      expect(b.ordinal, a.ordinal);
      expect(b.originalSlot, a.originalSlot);
      expect(b.overrides, a.overrides);
      expect(b.skipReason, a.skipReason);
      expect(b.schedule.toJson(), a.schedule.toJson());
    }
  });

  test('restore into an empty workspace continues every series', () async {
    final json = await seeded();
    final (other, target) = await fresh();
    final doc = BackupCodec.decode(json);
    final preview = await target.previewBackup(doc);
    expect(preview.series.added, 2);
    expect(
      await other.customSelect('SELECT * FROM recurrence_series').get(),
      isEmpty,
    );
    final plan = await target.importBackup(doc);
    expect(plan.series.added, 2);
    expect(plan.tasks.added, 5);
    expect(
      describe(await target.watchWorkspace().first),
      describe(await repo.watchWorkspace().first),
    );
    // History for the restored series exists and the journal is contiguous.
    final kinds = [
      for (final r
          in await other.customSelect('SELECT kind FROM history').get())
        r.read<String>('kind'),
    ];
    expect(kinds.where((k) => k == 'series.create'), hasLength(2));

    // Advancing works the same on both sides and never duplicates.
    for (final r in [repo, target]) {
      final head = (await r.watchTasks().first).singleWhere(
        (t) => t.title == 'Just the fern',
      );
      await r.setCompleted(head.id, completed: true);
    }
    expect(
      describe(await target.watchWorkspace().first),
      describe(await repo.watchWorkspace().first),
    );
    final march = (await target.watchTasks().first).singleWhere(
      (t) => t.due.date?.toString() == '2027-03-31',
    );
    expect(march.title, 'Water plants');

    expect(
      BackupCodec.decode(await export(target)).series,
      hasLength(2),
      reason: 'a restored workspace must export a valid backup',
    );

    // A second restore of the same file adds nothing.
    final again = await target.importBackup(doc);
    expect(again.added, 0);
    expect(again.series.same, 2);
  });

  test(
    'a series ended or changed here is kept; its tasks arrive plain',
    () async {
      final json = await seeded();
      final doc = BackupCodec.decode(json);
      final (other, target) = await fresh();
      // The same series IDs exist here: one ended, one with another template.
      final ids = doc.series.map((s) => s.id).toList();
      await other.customStatement(
        "INSERT INTO recurrence_series(id,template_json,deleted_at) VALUES (?, '{}', 1)",
        [ids[0]],
      );
      final template = jsonEncode(
        const RecurrenceTemplate(title: 'Local version').toJson(),
      );
      await other.customStatement(
        'INSERT INTO recurrence_series(id,template_json) VALUES (?, ?)',
        [ids[1], template],
      );
      final plan = await target.importBackup(doc);
      expect(plan.series.deleted, 1);
      expect(plan.series.different, 1);
      expect(plan.series.added, 0);
      expect(plan.tasks.added, 5);
      final restored = await target.watchTasks().first;
      expect(restored.every((t) => t.recurrence == null), isTrue);
      expect(
        await other.customSelect('SELECT * FROM occurrence_state').get(),
        isEmpty,
      );
      expect(
        (await other
                .customSelect(
                  'SELECT template_json FROM recurrence_series WHERE id=?',
                  variables: [Variable(ids[1])],
                )
                .getSingle())
            .read<String>('template_json'),
        template,
      );
    },
  );

  test('occurrences are not linked into a series rescheduled here, and '
      'this device can still back up', () async {
    final first = await repo.saveTask(
      TaskDraft(
        title: 'Daily',
        due: Due.date(CivilDate(2027, 1, 1)),
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
      ),
    );
    final early = BackupCodec.decode(await export(repo));
    final (_, target) = await fresh();
    await target.importBackup(early);
    // Here: move the series, which cuts the shared segment at ordinal 0.
    final local = (await target.watchTasks().first).single;
    await target.saveTask(
      TaskDraft.from(local)..due = Due.date(CivilDate(2027, 2, 1)),
      base: local,
      scope: RecurrenceScope.thisAndFuture,
    );
    // There: two more occurrences on the original segment.
    await repo.setCompleted(first.id, completed: true);
    final second = (await repo.watchTasks().first).singleWhere(
      (t) => t.recurrence!.isHead,
    );
    await repo.setCompleted(second.id, completed: true);

    final plan = await target.importBackup(
      BackupCodec.decode(await export(repo)),
    );
    expect(plan.series.different, 1);
    expect(plan.tasks.added, 2);
    final after = await target.watchTasks().first;
    expect(after.where((t) => t.recurrence != null).single.id, first.id);
    // The result is still a valid backup.
    expect(BackupCodec.decode(await export(target)).tasks, hasLength(3));
  });

  test(
    'an occurrence whose slot is taken here arrives as a plain task',
    () async {
      final first = await repo.saveTask(
        TaskDraft(
          title: 'Daily',
          due: Due.date(CivilDate(2027, 1, 1)),
          repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
        ),
      );
      final doc = BackupCodec.decode(await export(repo));
      final (other, target) = await fresh();
      await target.importBackup(doc);
      // Free the task ID but keep the slot's state row on the target.
      await other.customStatement(
        "UPDATE tasks SET id='99999999-9999-4999-8999-999999999999' WHERE id=?",
        [first.id],
      );
      final plan = await target.importBackup(doc);
      expect(plan.series.same, 1);
      expect(plan.tasks.added, 1);
      final added = (await target.watchTasks().first).singleWhere(
        (t) => t.id == first.id,
      );
      expect(added.recurrence, isNull);
      expect(BackupCodec.decode(await export(target)).tasks, hasLength(2));
    },
  );

  test('version 1 files without recurrence data are still read', () async {
    await repo.saveTask(TaskDraft(title: 'Old task'));
    final v1 = altered(await export(repo), (r) {
      r['version'] = 1;
      (r['data'] as Map).remove('series');
      (r['counts'] as Map).remove('series');
      for (final task in r['data']['tasks'] as List) {
        (task as Map)
          ..remove('occurrence')
          ..remove('reminders');
      }
    });
    final doc = BackupCodec.decode(v1);
    expect(doc.tasks.single.title, 'Old task');
    expect(doc.series, isEmpty);
    final (_, target) = await fresh();
    expect((await target.importBackup(doc)).tasks.added, 1);
    // A version 1 file may not carry version 2 keys.
    expect(
      () => BackupCodec.decode(altered(v1, (r) => r['data']['series'] = [])),
      throwsA(isA<BackupFormatException>()),
    );
  });

  test('rejects invalid recurrence data without changing anything', () async {
    final json = await seeded();
    Map<String, dynamic> occurrence(Map<String, dynamic> r) =>
        (r['data']['tasks'] as List).firstWhere(
              (t) => t['occurrence'] != null,
            )['occurrence']
            as Map<String, dynamic>;
    Map<String, dynamic> segment(Map<String, dynamic> r, [int series = 0]) =>
        r['data']['series'][series]['segments'][0] as Map<String, dynamic>;
    for (final change in <void Function(Map<String, dynamic>)>[
      (r) => r['counts']['series'] = 1,
      (r) => r['data']['series'][0]['id'] = 'series-1',
      (r) => r['data']['series'][1]['id'] = r['data']['series'][0]['id'],
      (r) => r['data']['series'][0]['segments'] = [],
      (r) => r['data']['series'][0]['template']['title'] = ' ',
      (r) => r['data']['series'][0]['template']['priority'] = 9,
      (r) => r['data']['series'][0]['template']['tag_ids'] = ['bad'],
      (r) => r['data']['series'][0]['extra'] = 1,
      (r) => segment(r)['engine_version'] = recurrenceEngineVersion + 1,
      (r) => segment(r)['engine_version'] = 0,
      (r) => segment(r)['tzdata_version'] = '',
      (r) => segment(r)['cutoff_ordinal'] = -1,
      (r) => segment(r)['schedule']['rule']['frequency'] = 'yearly',
      (r) => segment(r)['schedule']['rule']['interval'] = 0,
      (r) => segment(r)['schedule']['rule']['weekdays'] = [9],
      (r) => segment(r)['schedule']['start'] = '2027-02-30',
      (r) => segment(r)['schedule']['zone'] = 'Mars/Olympus',
      (r) => segment(r)['schedule']['time'] = '25:00',
      (r) {
        // Both series must keep at most one open segment, the newest.
        for (final s in r['data']['series'] as List) {
          for (final g in s['segments'] as List) {
            g['cutoff_ordinal'] = null;
          }
        }
      },
      (r) =>
          occurrence(r)['series_id'] = '00000000-0000-4000-8000-000000000000',
      (r) =>
          occurrence(r)['segment_id'] = '00000000-0000-4000-8000-000000000000',
      (r) => occurrence(r)['ordinal'] = -1,
      (r) => occurrence(r)['original_slot'] = 'soon',
      (r) => occurrence(r)['skip_reason'] = 'withdrawn',
      (r) => occurrence(r)['overrides'] = [],
      (r) => occurrence(r)['extra'] = 1,
      (r) {
        final tasks = (r['data']['tasks'] as List)
            .where((t) => t['occurrence'] != null)
            .toList();
        tasks[1]['occurrence'] = Map.of(tasks[0]['occurrence'] as Map);
      },
    ]) {
      expect(
        () => BackupCodec.decode(altered(json, change)),
        throwsA(
          isA<BackupFormatException>().having(
            (e) => e.message,
            'message',
            contains('damaged or was edited'),
          ),
        ),
        reason: jsonEncode(
          (jsonDecode(altered(json, change)) as Map)['counts'],
        ),
      );
    }
  });
}
