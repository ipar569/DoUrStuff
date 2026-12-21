import 'dart:convert';

import 'package:drift/native.dart';
import 'package:dourstuff/data/backup_codec.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/domain/ports.dart';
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
    await db.close();
  });

  ReminderRule rule(ReminderUnit unit, int value, {String? id}) =>
      ReminderRule(id: id, unit: unit, value: value, zone: 'UTC');
  final due = Due.date(CivilDate(2026, 12, 30));
  Future<List<Task>> tasks() => repo.watchTasks().first;
  Future<Task> one(String id) async =>
      (await tasks()).singleWhere((t) => t.id == id);
  Future<List<Map<String, Object?>>> rows(String sql) async =>
      (await db.customSelect(sql).get()).map((r) => r.data).toList();
  Future<List<Map<String, Object?>>> journal() async => [
    for (final r in await rows(
      'SELECT envelope_json FROM outbox ORDER BY sequence',
    ))
      jsonDecode(r['envelope_json']! as String) as Map<String, Object?>,
  ];
  Future<List<String>> commands() async => [
    for (final op in await journal()) op['command']! as String,
  ];
  Future<int> dirty(String id) async =>
      (await rows(
            "SELECT generation FROM notification_dirty WHERE entity_id = '$id'",
          )).singleOrNull?['generation']
          as int? ??
      0;

  test(
    'reminders are saved with the task, nearest the due time first',
    () async {
      final saved = await repo.saveTask(
        TaskDraft(
          title: 'Pay rent',
          due: due,
          reminders: [
            rule(ReminderUnit.days, 1),
            rule(ReminderUnit.minutes, 0),
            rule(ReminderUnit.minutes, 60),
          ],
        ),
      );
      final task = await one(saved.id);
      expect(
        [for (final r in task.reminders) r.label],
        ['At due time', '1 hour before', '1 day before'],
      );
      expect(task.reminders.every((r) => r.id != null), isTrue);
      expect(await commands(), [
        'task.create',
        'reminder.set',
        'reminder.set',
        'reminder.set',
      ]);
      final ops = await journal();
      // Each reminder command depends on the task's own latest operation.
      for (final op in ops.skip(1)) {
        expect(op['dependencies'], [ops.first['operation_id']]);
        expect((op['changes']! as Map)['task_id'], saved.id);
      }
      expect(await dirty(task.reminders.first.id!), 1);
    },
  );

  test('changing only reminders is not a task edit', () async {
    final saved = await repo.saveTask(
      TaskDraft(
        title: 'A',
        due: due,
        reminders: [rule(ReminderUnit.minutes, 0)],
      ),
    );
    final first = saved.reminders.single;
    final draft = TaskDraft.from(saved)
      ..reminders = [first, rule(ReminderUnit.days, 2)];
    final next = await repo.saveTask(draft, base: saved);
    expect(next.updatedAt, saved.updatedAt);
    expect(await commands(), ['task.create', 'reminder.set', 'reminder.set']);

    // Remove one, keep one: a delete and nothing for the unchanged rule.
    final kept = next.reminders.singleWhere((r) => r.id != first.id);
    await repo.saveTask(TaskDraft.from(next)..reminders = [kept], base: next);
    expect((await commands()).last, 'reminder.delete');
    expect(await commands(), hasLength(4));
    expect((await one(saved.id)).reminders.single.id, kept.id);
    expect(
      await rows('SELECT id FROM reminder_rules WHERE deleted_at IS NOT NULL'),
      [
        {'id': first.id},
      ],
    );

    // Saving again with nothing changed writes nothing.
    final current = await one(saved.id);
    await repo.saveTask(TaskDraft.from(current), base: current);
    expect(await commands(), hasLength(4));
  });

  test(
    'rejects reminders without a due date, too many, duplicates and bad zones',
    () async {
      Future<void> rejected(TaskDraft draft) async {
        await expectLater(repo.saveTask(draft), throwsA(isA<Error>()));
      }

      await rejected(
        TaskDraft(title: 'A', reminders: [rule(ReminderUnit.minutes, 0)]),
      );
      await rejected(
        TaskDraft(
          title: 'A',
          due: due,
          reminders: [
            for (var i = 0; i < 6; i++) rule(ReminderUnit.minutes, i),
          ],
        ),
      );
      await rejected(
        TaskDraft(
          title: 'A',
          due: due,
          reminders: [rule(ReminderUnit.days, 1), rule(ReminderUnit.days, 1)],
        ),
      );
      await rejected(
        TaskDraft(
          title: 'A',
          due: due,
          reminders: [rule(ReminderUnit.days, 1, id: 'not-a-known-reminder')],
        ),
      );
      await expectLater(
        repo.saveTask(
          TaskDraft(
            title: 'A',
            due: due,
            reminders: [
              const ReminderRule(
                unit: ReminderUnit.minutes,
                value: 0,
                zone: 'Nowhere/None',
              ),
            ],
          ),
        ),
        throwsFormatException,
      );
      expect(await tasks(), isEmpty);
      expect(await commands(), isEmpty);
    },
  );

  test('a stale editor cannot overwrite newer reminders', () async {
    final saved = await repo.saveTask(TaskDraft(title: 'A', due: due));
    await repo.saveTask(
      TaskDraft.from(saved)..reminders = [rule(ReminderUnit.minutes, 0)],
      base: saved,
    );
    await expectLater(
      repo.saveTask(TaskDraft.from(saved)..title = 'B', base: saved),
      throwsStateError,
    );
    expect((await one(saved.id)).title, 'A');
  });

  test('an unreadable stored reminder is hidden, not guessed', () async {
    final saved = await repo.saveTask(
      TaskDraft(
        title: 'A',
        due: due,
        reminders: [rule(ReminderUnit.minutes, 0)],
      ),
    );
    await db.customStatement(
      "INSERT INTO reminder_rules(id, task_id, rule_json) VALUES ('future', ?, '{\"unit\":\"weeks\"}')",
      [saved.id],
    );
    expect((await one(saved.id)).reminders, hasLength(1));
  });

  test(
    'snooze sets, replaces and clears without touching the due value',
    () async {
      final saved = await repo.saveTask(TaskDraft(title: 'A', due: due));
      final first = clock.now.add(const Duration(minutes: 10));
      await repo.snoozeTask(saved.id, first);
      var task = await one(saved.id);
      expect(task.snoozedUntil, first);
      expect(task.due.date.toString(), '2026-12-30');
      expect(task.updatedAt, saved.updatedAt);

      final second = clock.now.add(const Duration(hours: 1));
      await repo.snoozeTask(saved.id, second);
      expect((await one(saved.id)).snoozedUntil, second);
      expect(
        await rows(
          'SELECT until_instant, generation, suppressed_through FROM snoozes',
        ),
        [
          {
            'until_instant': second.millisecondsSinceEpoch,
            'generation': 2,
            'suppressed_through': second.millisecondsSinceEpoch,
          },
        ],
      );
      await repo.snoozeTask(saved.id, null);
      expect((await one(saved.id)).snoozedUntil, isNull);
      // Clearing again is not a command.
      await repo.snoozeTask(saved.id, null);
      expect(await commands(), [
        'task.create',
        'snooze.set',
        'snooze.set',
        'snooze.clear',
      ]);
      final ops = await journal();
      expect(ops[1]['entity_id'], 'snooze:${saved.id}');
      expect(ops[1]['dependencies'], [ops[0]['operation_id']]);
      expect(await dirty('snooze:${saved.id}'), 3);
    },
  );

  test('snooze needs an open task and a future time', () async {
    final saved = await repo.saveTask(TaskDraft(title: 'A'));
    await expectLater(
      repo.snoozeTask(saved.id, clock.now),
      throwsArgumentError,
    );
    await expectLater(
      repo.snoozeTask('missing', clock.now.add(const Duration(hours: 1))),
      throwsStateError,
    );
    await repo.setCompleted(saved.id, completed: true);
    await expectLater(
      repo.snoozeTask(saved.id, clock.now.add(const Duration(hours: 1))),
      throwsStateError,
    );
    expect(await rows('SELECT * FROM snoozes'), isEmpty);
  });

  test(
    'closing a task ends its snooze and reopening does not bring it back',
    () async {
      final until = clock.now.add(const Duration(days: 2));
      final a = await repo.saveTask(TaskDraft(title: 'A'));
      await repo.snoozeTask(a.id, until);
      await repo.setCompleted(a.id, completed: true);
      expect((await one(a.id)).snoozedUntil, isNull);
      await repo.setCompleted(a.id, completed: false);
      expect((await one(a.id)).snoozedUntil, isNull);

      // The same through the editor, which returns the committed task.
      final b = await repo.saveTask(TaskDraft(title: 'B'));
      await repo.snoozeTask(b.id, until);
      final open = await one(b.id);
      final closed = await repo.saveTask(
        TaskDraft.from(open)..status = TaskStatus.cancelled,
        base: open,
      );
      expect(closed.snoozedUntil, isNull);
      expect(await rows('SELECT * FROM snoozes'), isEmpty);
      expect(
        (await commands()).where((c) => c == 'snooze.clear'),
        hasLength(2),
      );
    },
  );

  test('the next occurrence of a repeating task keeps the reminders', () async {
    final first = await repo.saveTask(
      TaskDraft(
        title: 'Water plants',
        due: due,
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
        reminders: [rule(ReminderUnit.minutes, 0), rule(ReminderUnit.days, 1)],
      ),
    );
    await repo.snoozeTask(first.id, clock.now.add(const Duration(hours: 1)));
    await repo.setCompleted(first.id, completed: true);
    final next = (await tasks()).singleWhere((t) => t.id != first.id);
    expect(next.due.date.toString(), '2026-12-31');
    expect(
      [for (final r in next.reminders) r.label],
      ['At due time', '1 day before'],
    );
    expect(next.snoozedUntil, isNull);
    // New rows with their own IDs; the completed occurrence keeps its own.
    final old = (await one(first.id)).reminders;
    expect(old, hasLength(2));
    expect(
      {for (final r in next.reminders) r.id}
          .intersection({for (final r in old) r.id}),
      isEmpty,
    );

    // Undo and redo do not duplicate them.
    await repo.setCompleted(first.id, completed: false);
    expect(await tasks(), hasLength(1));
    await repo.setCompleted(first.id, completed: true);
    final again = (await tasks()).singleWhere((t) => t.id != first.id);
    expect(again.id, next.id);
    expect(
      {for (final r in again.reminders) r.id},
      {for (final r in next.reminders) r.id},
    );

    // A skip carries them forward as well.
    await repo.skipOccurrence(next.id);
    final third = (await tasks()).singleWhere((t) => t.status.isOpen);
    expect(third.due.date.toString(), '2027-01-01');
    expect(third.reminders, hasLength(2));
  });

  test('an occurrence brought back after an undo follows the changed '
      'reminders', () async {
    final first = await repo.saveTask(
      TaskDraft(
        title: 'Water plants',
        due: due,
        repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
        reminders: [rule(ReminderUnit.minutes, 0), rule(ReminderUnit.days, 1)],
      ),
    );
    await repo.setCompleted(first.id, completed: true);
    await repo.setCompleted(first.id, completed: false);
    final reopened = await one(first.id);
    await repo.saveTask(
      TaskDraft.from(reopened)..reminders = [reopened.reminders.first],
      base: reopened,
    );
    await repo.setCompleted(first.id, completed: true);
    var next = (await tasks()).singleWhere((t) => t.id != first.id);
    expect(next.reminders, hasLength(1));

    // And back to two: a removed copy returns under its old ID.
    await repo.setCompleted(first.id, completed: false);
    final again = await one(first.id);
    await repo.saveTask(
      TaskDraft.from(again)
        ..reminders = [...again.reminders, rule(ReminderUnit.days, 2)],
      base: again,
    );
    await repo.setCompleted(first.id, completed: true);
    next = (await tasks()).singleWhere((t) => t.id != first.id);
    expect(next.reminders, hasLength(2));
  });

  group('backup', () {
    String encode(Workspace w) => BackupCodec.encode(
      w,
      exportId: 'e',
      exportedAt: DateTime.utc(2026, 12, 1),
    );
    Future<(AppDatabase, LocalTaskRepository)> fresh() async {
      final other = AppDatabase(NativeDatabase.memory());
      addTearDown(other.close);
      await other.initializeProfile('guest');
      return (other, LocalTaskRepository(other, clock: clock));
    }

    String altered(
      String json,
      void Function(Map<String, dynamic> root) change,
    ) {
      final root = jsonDecode(json) as Map<String, dynamic>;
      change(root);
      root['checksum'] = BackupCodec.checksum(root['data']);
      return jsonEncode(root);
    }

    test('format v3 round-trips reminders and leaves snoozes out', () async {
      final saved = await repo.saveTask(
        TaskDraft(
          title: 'Pay rent',
          due: due,
          reminders: [
            rule(ReminderUnit.minutes, 30),
            rule(ReminderUnit.days, 3),
          ],
        ),
      );
      await repo.snoozeTask(saved.id, clock.now.add(const Duration(hours: 1)));
      final json = encode(await repo.watchWorkspace().first);
      final root = jsonDecode(json) as Map<String, dynamic>;
      expect(root['version'], 3);
      expect(json, isNot(contains('snooze')));
      final doc = BackupCodec.decode(json);
      final (_, target) = await fresh();
      expect((await target.previewBackup(doc)).tasks.added, 1);
      expect((await target.importBackup(doc)).tasks.added, 1);
      final restored = (await target.watchTasks().first).single;
      final source = await one(saved.id);
      expect(
        [
          for (final r in restored.reminders) [r.id, r.toJson()],
        ],
        [
          for (final r in source.reminders) [r.id, r.toJson()],
        ],
      );
      expect(restored.snoozedUntil, isNull);
      // The same file again changes nothing.
      final again = await target.importBackup(doc);
      expect((again.tasks.added, again.tasks.same), (0, 1));
    });

    test('a version 2 file without reminders is still read', () async {
      await repo.saveTask(
        TaskDraft(
          title: 'Old',
          due: due,
          reminders: [rule(ReminderUnit.days, 1)],
        ),
      );
      final v2 = altered(encode(await repo.watchWorkspace().first), (r) {
        r['version'] = 2;
        for (final task in r['data']['tasks'] as List) {
          (task as Map).remove('reminders');
        }
      });
      final doc = BackupCodec.decode(v2);
      expect(doc.tasks.single.reminders, isEmpty);
      // A version 2 file may not carry version 3 keys.
      expect(
        () => BackupCodec.decode(
          altered(v2, (r) => r['data']['tasks'][0]['reminders'] = []),
        ),
        throwsA(isA<BackupFormatException>()),
      );
      // Here the task has a reminder the file does not: different, kept.
      final plan = await repo.importBackup(doc);
      expect((plan.tasks.different, plan.tasks.added), (1, 0));
      expect((await tasks()).single.reminders, hasLength(1));
    });

    test(
      'invalid reminders are rejected before anything is restored',
      () async {
        await repo.saveTask(
          TaskDraft(
            title: 'A',
            due: due,
            reminders: [rule(ReminderUnit.days, 1), rule(ReminderUnit.days, 2)],
          ),
        );
        final json = encode(await repo.watchWorkspace().first);
        void rejects(
          void Function(List<dynamic> reminders, Map<String, dynamic> task)
          change,
        ) {
          expect(
            () => BackupCodec.decode(
              altered(json, (r) {
                final task = r['data']['tasks'][0] as Map<String, dynamic>;
                change(task['reminders'] as List<dynamic>, task);
              }),
            ),
            throwsA(isA<BackupFormatException>()),
          );
        }

        rejects((x, _) => x[0]['value'] = 0);
        rejects((x, _) => x[0]['unit'] = 'weeks');
        rejects((x, _) => x[0]['zone'] = 'Nowhere/None');
        rejects((x, _) => x[0]['time'] = '9am');
        rejects((x, _) => x[0]['extra'] = true);
        rejects((x, _) => x[0]['id'] = 'not-a-uuid');
        rejects((x, _) => x[1]['id'] = x[0]['id']);
        rejects((x, _) => x[1]['value'] = x[0]['value']);
        rejects(
          (x, _) => x.addAll([
            for (var i = 0; i < 4; i++) {...x[0] as Map},
          ]),
        );
        rejects((_, task) => task['due'] = {'kind': 'none'});
      },
    );

    test('a reminder ID already used here keeps the task out', () async {
      final saved = await repo.saveTask(
        TaskDraft(
          title: 'A',
          due: due,
          reminders: [rule(ReminderUnit.days, 1)],
        ),
      );
      final (_, source) = await fresh();
      final other = await source.saveTask(
        TaskDraft(
          title: 'B',
          due: due,
          reminders: [rule(ReminderUnit.days, 1)],
        ),
      );
      final doc = BackupCodec.decode(
        altered(encode(await source.watchWorkspace().first), (r) {
          r['data']['tasks'][0]['reminders'][0]['id'] =
              saved.reminders.single.id;
        }),
      );
      final plan = await repo.importBackup(doc);
      expect((plan.tasks.added, plan.tasks.different), (0, 1));
      expect((await tasks()).where((t) => t.id == other.id), isEmpty);
    });
  });
}
