import 'dart:convert';

import 'package:drift/native.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/data/time_policy.dart';
import 'package:dourstuff/domain/ports.dart';
import 'package:dourstuff/domain/recurrence_identity.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter_test/flutter_test.dart';

class TestClock implements Clock {
  DateTime now = DateTime.utc(2026, 12, 21, 1);
  @override
  DateTime nowUtc() => now;
}

void main() {
  late AppDatabase db;
  late LocalTaskRepository repo;
  late TestClock clock;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.initializeProfile('guest');
    clock = TestClock();
    repo = LocalTaskRepository(db, clock: clock);
  });
  tearDown(() async {
    // Every command keeps journal, history and sequence in step.
    final outbox = await db
        .customSelect(
          'SELECT sequence, operation_id FROM outbox ORDER BY sequence',
        )
        .get();
    expect(
      [for (final r in outbox) r.read<int>('sequence')],
      [for (var i = 1; i <= outbox.length; i++) i],
    );
    final history = await db
        .customSelect('SELECT operation_id FROM history')
        .get();
    expect(
      {for (final r in history) r.read<String>('operation_id')},
      {for (final r in outbox) r.read<String>('operation_id')},
    );
    final next = await db
        .customSelect('SELECT next_sequence FROM profile_metadata')
        .getSingle();
    expect(next.read<int>('next_sequence'), outbox.length + 1);
    await db.close();
  });

  Future<List<Task>> tasks() => repo.watchTasks().first;
  Future<Task> one(String id) async =>
      (await tasks()).singleWhere((t) => t.id == id);
  Future<List<Map<String, Object?>>> rows(String sql) async =>
      (await db.customSelect(sql).get()).map((r) => r.data).toList();
  Future<List<String>> commands() async => [
    for (final r in await rows('SELECT kind FROM history ORDER BY rowid'))
      r['kind']! as String,
  ];
  RecurrenceRule daily({int? count, CivilDate? until}) => RecurrenceRule(
    frequency: RecurrenceFrequency.daily,
    count: count,
    until: until,
  );
  Future<Task> repeating(
    RecurrenceRule rule, {
    Due? due,
    List<String> tagIds = const [],
    List<Milestone> milestones = const [],
  }) => repo.saveTask(
    TaskDraft(
      title: 'Water plants',
      description: 'Notes',
      priority: TaskPriority.medium,
      estimateMinutes: 5,
      due: due ?? Due.date(CivilDate(2026, 12, 30)),
      repeat: rule,
      tagIds: tagIds,
      milestones: milestones,
    ),
  );

  test(
    'saving a repeat rule makes the task occurrence 0 of a series',
    () async {
      final task = await repeating(daily());
      final rec = task.recurrence!;
      expect(rec.ordinal, 0);
      expect(rec.isHead, isTrue);
      expect(rec.originalSlot, '2026-12-30');
      final segment = (await rows('SELECT * FROM recurrence_segments')).single;
      expect(segment['engine_version'], recurrenceEngineVersion);
      expect(segment['tzdata_version'], TimePolicy.tzdataVersion);
      expect(segment['cutoff_ordinal'], isNull);
      final row = (await rows('SELECT id, occurrence_id FROM tasks')).single;
      expect(
        row['occurrence_id'],
        occurrenceId(rec.seriesId, rec.segmentId, 0),
      );
      expect(await commands(), ['task.create', 'series.create']);
      expect(
        (await repo.watchWorkspace().first).series.single.template.title,
        'Water plants',
      );
    },
  );

  test('a repeat rule needs a due date and at least one occurrence', () async {
    await expectLater(
      repo.saveTask(TaskDraft(title: 'No date', repeat: daily())),
      throwsArgumentError,
    );
    await expectLater(
      repeating(daily(until: CivilDate(2026, 12, 29))),
      throwsArgumentError,
    );
    expect(await rows('SELECT * FROM tasks'), isEmpty);
    expect(await rows('SELECT * FROM recurrence_series'), isEmpty);
  });

  test('completing advances on schedule with template content, once', () async {
    final tag = await repo.saveTag('Home');
    final first = await repeating(
      daily(),
      tagIds: [tag],
      milestones: [const Milestone(title: 'Fill can')],
    );
    final rec = first.recurrence!;
    // Completed a week early: the series does not shift.
    await repo.setCompleted(first.id, completed: true);
    var all = await tasks();
    expect(all, hasLength(2));
    final nextId = occurrenceId(rec.seriesId, rec.segmentId, 1);
    final next = all.singleWhere((t) => t.id == nextId);
    expect(next.due.date.toString(), '2026-12-31');
    expect(next.title, 'Water plants');
    expect(next.description, 'Notes');
    expect(next.priority, TaskPriority.medium);
    expect(next.estimateMinutes, 5);
    expect(next.status, TaskStatus.todo);
    expect(next.tags.single.id, tag);
    expect(next.milestones.single.title, 'Fill can');
    expect(next.milestones.single.completedAt, isNull);
    expect(next.milestones.single.id, isNot(first.milestones.single.id));
    expect(next.recurrence!.isHead, isTrue);
    expect((await one(first.id)).recurrence!.isHead, isFalse);
    expect((await one(first.id)).status, TaskStatus.completed);

    // Completing the same occurrence again generates nothing new.
    await repo.setCompleted(first.id, completed: true);
    expect(await tasks(), hasLength(2));
    final create = (await rows(
      "SELECT detail_json FROM history WHERE entity_id='$nextId' AND kind='task.create'",
    )).single;
    expect(
      (jsonDecode(create['detail_json']! as String) as Map)['occurrence'],
      {
        'series_id': rec.seriesId,
        'segment_id': rec.segmentId,
        'ordinal': 1,
        'original_slot': '2026-12-31',
      },
    );
    all = await tasks();
    expect(all.where((t) => t.recurrence?.isHead ?? false), hasLength(1));
  });

  test('reopening withdraws an untouched next occurrence and completing '
      'again brings the same one back', () async {
    final first = await repeating(daily());
    await repo.setCompleted(first.id, completed: true);
    final nextId = (await tasks()).singleWhere((t) => t.id != first.id).id;
    await repo.setCompleted(first.id, completed: false);
    expect((await tasks()).single.id, first.id);
    expect((await tasks()).single.recurrence!.isHead, isTrue);
    expect(await rows('SELECT * FROM tombstones'), hasLength(1));
    await repo.setCompleted(first.id, completed: true);
    expect((await tasks()).map((t) => t.id).toSet(), {first.id, nextId});
    expect(await rows('SELECT * FROM tombstones'), isEmpty);
    expect(await rows('SELECT * FROM occurrence_state'), hasLength(2));
  });

  test('reopening keeps a next occurrence that was edited', () async {
    final first = await repeating(daily());
    await repo.setCompleted(first.id, completed: true);
    final next = (await tasks()).singleWhere((t) => t.id != first.id);
    await repo.saveTask(TaskDraft.from(next)..title = 'Edited', base: next);
    await repo.setCompleted(first.id, completed: false);
    expect(await tasks(), hasLength(2));
    await repo.setCompleted(first.id, completed: true);
    expect(await tasks(), hasLength(2));
  });

  test('undo through the editor path reopens and withdraws too', () async {
    final first = await repeating(daily());
    await repo.setCompleted(first.id, completed: true);
    final after = await one(first.id);
    await repo.saveTask(TaskDraft.from(first), base: after);
    expect((await tasks()).single.status, TaskStatus.todo);
  });

  test(
    'skip cancels with a reason, advances and counts toward the total',
    () async {
      final first = await repeating(daily(count: 2));
      await repo.skipOccurrence(first.id);
      final skipped = await one(first.id);
      expect(skipped.status, TaskStatus.cancelled);
      expect(skipped.recurrence!.skipReason, 'skipped');
      final second = (await tasks()).singleWhere((t) => t.id != first.id);
      expect(second.due.date.toString(), '2026-12-31');
      // The count of two is used up: one skipped, one completed.
      await repo.setCompleted(second.id, completed: true);
      expect(await tasks(), hasLength(2));
      await expectLater(repo.skipOccurrence(second.id), throwsStateError);
      // Completing the skipped one after all clears the skip reason.
      await repo.setCompleted(first.id, completed: true);
      expect((await one(first.id)).recurrence!.skipReason, isNull);
      expect(await tasks(), hasLength(2));
      final plain = await repo.saveTask(TaskDraft(title: 'Plain'));
      await expectLater(repo.skipOccurrence(plain.id), throwsStateError);
      expect((await commands()).where((c) => c == 'task.status'), hasLength(3));
    },
  );

  test(
    'cancelling in the editor also advances; an end date stops it',
    () async {
      final first = await repeating(daily(until: CivilDate(2026, 12, 31)));
      final cancelled = await repo.saveTask(
        TaskDraft.from(first)..status = TaskStatus.cancelled,
        base: first,
      );
      expect(cancelled.recurrence!.skipReason, 'cancelled');
      final second = (await tasks()).singleWhere((t) => t.id != first.id);
      await repo.setCompleted(second.id, completed: true);
      expect(await tasks(), hasLength(2));
    },
  );

  test('monthly on the 31st through the repository keeps its anchor', () async {
    var head = await repeating(
      RecurrenceRule(frequency: RecurrenceFrequency.monthly),
      due: Due.date(CivilDate(2027, 1, 31)),
    );
    final dues = <String>[];
    for (var i = 0; i < 3; i++) {
      await repo.setCompleted(head.id, completed: true);
      head = (await tasks()).singleWhere((t) => t.recurrence!.isHead);
      dues.add(head.due.date.toString());
    }
    expect(dues, ['2027-02-28', '2027-03-31', '2027-04-30']);
  });

  test('timed occurrences keep wall time across both Auckland changes', () async {
    Future<List<String>> run(String start) async {
      var head = await repeating(
        daily(),
        due: TimePolicy.resolve(start, '02:30', 'Pacific/Auckland'),
      );
      final instants = [head.due.instant!.toIso8601String()];
      for (var i = 0; i < 2; i++) {
        await repo.setCompleted(head.id, completed: true);
        head = (await tasks()).singleWhere(
          (t) =>
              t.recurrence!.seriesId == head.recurrence!.seriesId &&
              t.recurrence!.isHead,
        );
        expect(head.due.zone, 'Pacific/Auckland');
        TimePolicy.validate(head.due);
        instants.add(head.due.instant!.toIso8601String());
      }
      return instants;
    }

    expect(await run('2026-09-26'), [
      '2026-09-25T14:30:00.000Z',
      '2026-09-26T14:30:00.000Z', // 02:30 skipped: 03:30 NZDT
      '2026-09-27T13:30:00.000Z',
    ]);
    expect(await run('2027-04-03'), [
      '2027-04-02T13:30:00.000Z',
      '2027-04-03T13:30:00.000Z', // the earlier of the two 02:30s
      '2027-04-04T14:30:00.000Z',
    ]);
    final wall = await rows(
      "SELECT due_wall_time FROM tasks WHERE due_wall_time LIKE '2026-09-27%'",
    );
    expect(wall.single['due_wall_time'], '2026-09-27T02:30');
  });

  test(
    'editing this occurrence is an override; the series is unchanged',
    () async {
      final first = await repeating(daily());
      final edited = await repo.saveTask(
        TaskDraft.from(first)
          ..title = 'Water the fern only'
          ..due = Due.date(CivilDate(2027, 1, 2)),
        base: first,
      );
      expect(edited.recurrence!.overrides.keys, containsAll(['title', 'due']));
      expect(edited.recurrence!.originalSlot, '2026-12-30');
      expect(edited.recurrence!.ordinal, 0);
      expect(await rows('SELECT * FROM recurrence_segments'), hasLength(1));
      await repo.setCompleted(edited.id, completed: true);
      final next = (await tasks()).singleWhere((t) => t.id != first.id);
      expect(next.title, 'Water plants');
      // Still schedule-based: the moved date does not shift the series.
      expect(next.due.date.toString(), '2026-12-31');
      expect(await commands(), contains('occurrence.override'));

      await expectLater(
        repo.saveTask(
          TaskDraft.from(next)..repeat = daily(count: 3),
          base: next,
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'editing this and future changes the template, not the schedule',
    () async {
      final first = await repeating(daily());
      final saved = await repo.saveTask(
        TaskDraft.from(first)
          ..title = 'Water all plants'
          ..priority = TaskPriority.high,
        base: first,
        scope: RecurrenceScope.thisAndFuture,
      );
      expect(saved.recurrence!.segmentId, first.recurrence!.segmentId);
      expect(saved.recurrence!.overrides, isEmpty);
      await repo.setCompleted(saved.id, completed: true);
      final next = (await tasks()).singleWhere((t) => t.id != first.id);
      expect(next.title, 'Water all plants');
      expect(next.priority, TaskPriority.high);
      expect(await commands(), contains('series.edit'));
      expect(await rows('SELECT * FROM recurrence_segments'), hasLength(1));
    },
  );

  test(
    'a schedule change cuts the segment and keeps completed history',
    () async {
      final first = await repeating(daily(count: 5));
      await repo.setCompleted(first.id, completed: true);
      await repo.skipOccurrence(
        (await tasks()).singleWhere((t) => t.recurrence!.isHead).id,
      );
      final head = (await tasks()).singleWhere((t) => t.recurrence!.isHead);
      expect(head.recurrence!.ordinal, 2);
      final oldSegment = head.recurrence!.segmentId;
      // Same total of five, now every other day from 5 January.
      final moved = await repo.saveTask(
        TaskDraft.from(head)
          ..due = Due.date(CivilDate(2027, 1, 5))
          ..repeat = RecurrenceRule(
            frequency: RecurrenceFrequency.daily,
            interval: 2,
            count: 5,
          ),
        base: head,
        scope: RecurrenceScope.thisAndFuture,
      );
      expect(moved.id, head.id);
      final rec = moved.recurrence!;
      expect(rec.segmentId, isNot(oldSegment));
      expect(rec.seriesId, head.recurrence!.seriesId);
      expect(rec.ordinal, 0);
      expect(rec.isHead, isTrue);
      expect(rec.rule.count, 3, reason: 'two of five slots are already used');
      final segments = await rows(
        'SELECT id, cutoff_ordinal FROM recurrence_segments ORDER BY rowid',
      );
      expect(segments.map((s) => s['cutoff_ordinal']), [2, null]);
      // Earlier occurrences keep their identity, state and history.
      final earlier = (await tasks()).where((t) => t.id != head.id).toList();
      expect(earlier.map((t) => t.status).toSet(), {
        TaskStatus.completed,
        TaskStatus.cancelled,
      });
      expect(
        earlier.every((t) => t.recurrence!.segmentId == oldSegment),
        isTrue,
      );
      expect(earlier.every((t) => !t.recurrence!.isHead), isTrue);

      final dues = [moved.due.date.toString()];
      var current = moved;
      for (var i = 0; i < 3; i++) {
        await repo.setCompleted(current.id, completed: true);
        final heads = (await tasks()).where((t) => t.recurrence!.isHead);
        if (heads.isEmpty || heads.single.id == current.id) break;
        current = heads.single;
        dues.add(current.due.date.toString());
      }
      expect(dues, ['2027-01-05', '2027-01-07', '2027-01-09']);
      expect(await tasks(), hasLength(5));
      expect(await commands(), contains('series.reschedule'));

      // An earlier occurrence cannot rewrite the series.
      final old = earlier.first;
      await expectLater(
        repo.saveTask(
          TaskDraft.from(old)..title = 'x',
          base: old,
          scope: RecurrenceScope.thisAndFuture,
        ),
        throwsArgumentError,
      );
    },
  );

  test('weekly rule on other days moves the edited occurrence to its first '
      'slot', () async {
    // 23 December 2026 is a Wednesday.
    final task = await repeating(
      RecurrenceRule(frequency: RecurrenceFrequency.weekly, weekdays: {1}),
      due: Due.date(CivilDate(2026, 12, 23)),
    );
    expect(task.due.date.toString(), '2026-12-28');
    expect(task.recurrence!.originalSlot, '2026-12-28');
  });

  test('removing the rule ends the series and keeps history', () async {
    final first = await repeating(daily());
    await repo.setCompleted(first.id, completed: true);
    final head = (await tasks()).singleWhere((t) => t.recurrence!.isHead);
    final ended = await repo.saveTask(
      TaskDraft.from(head)..repeat = null,
      base: head,
      scope: RecurrenceScope.thisAndFuture,
    );
    expect(ended.recurrence, isNull);
    expect((await one(first.id)).status, TaskStatus.completed);
    await repo.setCompleted(head.id, completed: true);
    expect(await tasks(), hasLength(2));
    expect(await rows('SELECT * FROM occurrence_state'), hasLength(2));
    expect(
      (await rows('SELECT deleted_at FROM recurrence_series'))
          .single['deleted_at'],
      isNotNull,
    );
    expect((await repo.watchWorkspace().first).series, isEmpty);

    // The same task can start a new series later.
    final again = await repo.saveTask(
      TaskDraft.from(await one(first.id))
        ..status = TaskStatus.todo
        ..repeat = daily(),
      base: await one(first.id),
    );
    expect(again.recurrence!.ordinal, 0);
    expect(again.recurrence!.seriesId, isNot(first.recurrence!.seriesId));
  });

  test('a stale editor cannot save over a newer occurrence state', () async {
    final first = await repeating(daily());
    await repo.saveTask(
      TaskDraft.from(first)..title = 'Renamed',
      base: first,
      scope: RecurrenceScope.thisAndFuture,
    );
    await expectLater(
      repo.saveTask(TaskDraft.from(first)..title = 'Stale', base: first),
      throwsStateError,
    );
  });

  test('a failed advance rolls the completion back', () async {
    final first = await repeating(daily());
    await db.customStatement(
      "CREATE TRIGGER fail BEFORE INSERT ON occurrence_state BEGIN SELECT RAISE(ABORT,'injected'); END",
    );
    final before = await rows('SELECT * FROM outbox');
    await expectLater(
      repo.setCompleted(first.id, completed: true),
      throwsA(anything),
    );
    await db.customStatement('DROP TRIGGER fail');
    expect((await one(first.id)).status, TaskStatus.todo);
    expect(await rows('SELECT * FROM outbox'), before);
    expect(await rows('SELECT * FROM occurrence_state'), hasLength(1));
  });

  test(
    'an occupied deterministic ID stops generation, not completion',
    () async {
      final first = await repeating(daily());
      final rec = first.recurrence!;
      await db.customStatement(
        "INSERT INTO tasks(id,title,created_at,updated_at) VALUES (?, 'Blocker', 1, 1)",
        [occurrenceId(rec.seriesId, rec.segmentId, 1)],
      );
      await repo.setCompleted(first.id, completed: true);
      expect((await one(first.id)).status, TaskStatus.completed);
      expect(await rows('SELECT * FROM occurrence_state'), hasLength(1));
      expect(await tasks(), hasLength(2));
    },
  );

  test(
    'a rule-only change keeps the monthly anchor after a clamped slot',
    () async {
      final first = await repeating(
        RecurrenceRule(frequency: RecurrenceFrequency.monthly),
        due: Due.date(CivilDate(2027, 1, 31)),
      );
      await repo.setCompleted(first.id, completed: true);
      final head = (await tasks()).singleWhere((t) => t.recurrence!.isHead);
      expect(head.due.date.toString(), '2027-02-28');
      final edited = await repo.saveTask(
        TaskDraft.from(head)
          ..repeat = RecurrenceRule(
            frequency: RecurrenceFrequency.monthly,
            count: 6,
          ),
        base: head,
        scope: RecurrenceScope.thisAndFuture,
      );
      expect(edited.due.date.toString(), '2027-02-28');
      expect(edited.recurrence!.rule.monthDay, 31);
      await repo.setCompleted(edited.id, completed: true);
      final next = (await tasks()).singleWhere((t) => t.recurrence!.isHead);
      expect(next.due.date.toString(), '2027-03-31');
      // The editor's round trip of that rule is not seen as another change.
      final same = await repo.saveTask(
        TaskDraft.from(next)..title = 'Renamed',
        base: next,
        scope: RecurrenceScope.thisAndFuture,
      );
      expect(same.recurrence!.segmentId, next.recurrence!.segmentId);
    },
  );

  test(
    'after a rule edit the series can still be moved to another day',
    () async {
      final first = await repeating(
        RecurrenceRule(frequency: RecurrenceFrequency.monthly),
        due: Due.date(CivilDate(2027, 1, 15)),
      );
      final counted = await repo.saveTask(
        TaskDraft.from(first)
          ..repeat = RecurrenceRule(
            frequency: RecurrenceFrequency.monthly,
            count: 6,
          ),
        base: first,
        scope: RecurrenceScope.thisAndFuture,
      );
      expect(counted.recurrence!.rule.monthDay, isNull);
      final moved = await repo.saveTask(
        TaskDraft.from(counted)..due = Due.date(CivilDate(2027, 1, 20)),
        base: counted,
        scope: RecurrenceScope.thisAndFuture,
      );
      expect(moved.due.date.toString(), '2027-01-20');
      await repo.setCompleted(moved.id, completed: true);
      var head = (await tasks()).singleWhere((t) => t.recurrence!.isHead);
      expect(head.due.date.toString(), '2027-02-20');

      // The same with a retained 31st anchor: moving the date replaces it.
      final end = await repeating(
        RecurrenceRule(frequency: RecurrenceFrequency.monthly),
        due: Due.date(CivilDate(2027, 1, 31)),
      );
      await repo.setCompleted(end.id, completed: true);
      head = (await tasks()).singleWhere(
        (t) =>
            t.recurrence!.isHead &&
            t.recurrence!.seriesId == end.recurrence!.seriesId,
      );
      final anchored = await repo.saveTask(
        TaskDraft.from(head)
          ..repeat = RecurrenceRule(
            frequency: RecurrenceFrequency.monthly,
            interval: 2,
          ),
        base: head,
        scope: RecurrenceScope.thisAndFuture,
      );
      expect(anchored.recurrence!.rule.monthDay, 31);
      final march = await repo.saveTask(
        TaskDraft.from(anchored)
          ..due = Due.date(CivilDate(2027, 3, 15))
          ..repeat = RecurrenceRule(
            frequency: RecurrenceFrequency.monthly,
            interval: 2,
            monthDay: 31,
            until: CivilDate(2027, 3, 20),
          ),
        base: anchored,
        scope: RecurrenceScope.thisAndFuture,
      );
      expect(march.due.date.toString(), '2027-03-15');
      expect(march.recurrence!.rule.monthDay, isNull);
    },
  );

  test(
    'a rule-only change to other weekdays moves to the first new slot',
    () async {
      // Monday 4 January 2027, changed to Wednesday and Friday.
      final first = await repeating(
        RecurrenceRule(frequency: RecurrenceFrequency.weekly),
        due: Due.date(CivilDate(2027, 1, 4)),
      );
      final edited = await repo.saveTask(
        TaskDraft.from(first)
          ..repeat = RecurrenceRule(
            frequency: RecurrenceFrequency.weekly,
            weekdays: {3, 5},
          ),
        base: first,
        scope: RecurrenceScope.thisAndFuture,
      );
      expect(edited.due.date.toString(), '2027-01-06');
      expect(edited.recurrence!.originalSlot, '2027-01-06');
      await repo.setCompleted(edited.id, completed: true);
      final next = (await tasks()).singleWhere((t) => t.recurrence!.isHead);
      expect(next.due.date.toString(), '2027-01-08');
    },
  );

  test('extending a skipped occurrence keeps it skipped', () async {
    final only = await repeating(daily(count: 1));
    await repo.skipOccurrence(only.id);
    final skipped = await one(only.id);
    final extended = await repo.saveTask(
      TaskDraft.from(skipped)..repeat = daily(count: 3),
      base: skipped,
      scope: RecurrenceScope.thisAndFuture,
    );
    expect(extended.recurrence!.skipReason, 'skipped');
    expect((await tasks()).where((t) => t.status.isOpen), hasLength(1));

    // Completing it in the same save that changes the rule clears the reason.
    final other = await repeating(daily(count: 1));
    await repo.skipOccurrence(other.id);
    final again = await one(other.id);
    final completed = await repo.saveTask(
      TaskDraft.from(again)
        ..repeat = daily(count: 3)
        ..status = TaskStatus.completed,
      base: again,
      scope: RecurrenceScope.thisAndFuture,
    );
    expect(completed.status, TaskStatus.completed);
    expect(completed.recurrence!.skipReason, isNull);
  });

  test('a rule-only change ignores a one-off moved due date', () async {
    // Weekly on the start weekday: Monday 4 January 2027.
    final first = await repeating(
      RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      due: Due.date(CivilDate(2027, 1, 4)),
    );
    final moved = await repo.saveTask(
      TaskDraft.from(first)..due = Due.date(CivilDate(2027, 1, 6)),
      base: first,
    );
    final edited = await repo.saveTask(
      TaskDraft.from(moved)
        ..repeat = RecurrenceRule(
          frequency: RecurrenceFrequency.weekly,
          count: 4,
        ),
      base: moved,
      scope: RecurrenceScope.thisAndFuture,
    );
    // This occurrence keeps its moved date; the series stays on Mondays.
    expect(edited.due.date.toString(), '2027-01-06');
    expect(edited.recurrence!.originalSlot, '2027-01-04');
    expect(edited.recurrence!.overrides.keys, ['due']);
    await repo.setCompleted(edited.id, completed: true);
    final next = (await tasks()).singleWhere((t) => t.recurrence!.isHead);
    expect(next.due.date.toString(), '2027-01-11');
  });

  test('extending a finished series, or adding a rule to a closed task, '
      'creates the next occurrence', () async {
    final only = await repeating(daily(count: 1));
    await repo.setCompleted(only.id, completed: true);
    expect(await tasks(), hasLength(1));
    final done = await one(only.id);
    await repo.saveTask(
      TaskDraft.from(done)..repeat = daily(count: 5),
      base: done,
      scope: RecurrenceScope.thisAndFuture,
    );
    var open = (await tasks()).where((t) => t.status.isOpen);
    expect(open.single.due.date.toString(), '2026-12-31');

    final plain = await repo.saveTask(
      TaskDraft(
        title: 'Closed',
        status: TaskStatus.completed,
        due: Due.date(CivilDate(2027, 3, 1)),
      ),
    );
    await repo.saveTask(TaskDraft.from(plain)..repeat = daily(), base: plain);
    open = (await tasks()).where((t) => t.status.isOpen && t.title == 'Closed');
    expect(open.single.due.date.toString(), '2027-03-02');
  });

  test('reopening keeps a next occurrence with a ticked step', () async {
    final first = await repeating(
      daily(),
      milestones: [const Milestone(title: 'Step')],
    );
    await repo.setCompleted(first.id, completed: true);
    final next = (await tasks()).singleWhere((t) => t.id != first.id);
    await repo.saveTask(
      TaskDraft.from(next)
        ..milestones = [
          Milestone(
            id: next.milestones.single.id,
            title: 'Step',
            completedAt: DateTime.utc(2026, 12, 21),
          ),
        ],
      base: next,
    );
    await repo.setCompleted(first.id, completed: false);
    expect(await tasks(), hasLength(2));
  });

  test('a this-and-future save without changes writes no empty edit', () async {
    final first = await repeating(daily());
    final before = await commands();
    await repo.saveTask(
      TaskDraft.from(first),
      base: first,
      scope: RecurrenceScope.thisAndFuture,
    );
    expect(await commands(), before);
  });

  test('a deleted tag is left out of the next occurrence', () async {
    final tag = await repo.saveTag('Gone');
    final first = await repeating(daily(), tagIds: [tag]);
    await repo.deleteTag(tag);
    await repo.setCompleted(first.id, completed: true);
    final next = (await tasks()).singleWhere((t) => t.id != first.id);
    expect(next.tags, isEmpty);
  });
}
