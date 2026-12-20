import 'dart:convert';

import 'package:drift/native.dart';
import 'package:dourstuff/app/app.dart';
import 'package:dourstuff/data/backup_codec.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/domain/query.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter/material.dart';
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

  const viewId = 'aaaaaaaa-1111-4222-8333-444444444444';
  const taskId = '11111111-2222-4333-8444-555555555555';
  const homeA = 'bbbbbbbb-1111-4222-8333-444444444444';
  const homeB = 'cccccccc-1111-4222-8333-444444444444';
  final at = DateTime.utc(2026, 12, 1);
  String encode(Workspace w) =>
      BackupCodec.encode(w, exportId: 'e', exportedAt: at);
  Task task(List<Tag> tags) => Task(
    id: taskId,
    title: 'From backup',
    status: TaskStatus.todo,
    priority: TaskPriority.none,
    createdAt: at,
    updatedAt: at,
    tags: tags,
  );
  Future<int> rows(String table) async =>
      (await db.customSelect('SELECT COUNT(*) AS n FROM $table').getSingle())
          .read<int>('n');

  test('restored commands depend on the latest earlier operations', () async {
    // History before the restore, including an entity with two operations.
    final tag = await repo.saveTag('Home');
    await repo.saveTag('House', id: tag);
    final other = await repo.saveTag('Other');
    Task item(String id, List<Tag> tags, List<String> steps) => Task(
      id: id,
      title: 'Restored',
      status: TaskStatus.todo,
      priority: TaskPriority.none,
      createdAt: at,
      updatedAt: at,
      tags: tags,
      milestones: [for (final s in steps) Milestone(id: s, title: 'Step')],
    );
    const added = Tag(homeA, 'Added');
    final doc = BackupCodec.decode(
      encode(
        Workspace(
          [
            item(taskId, [Tag(tag, 'House'), added], [homeB, viewId]),
            item('22222222-2222-4333-8444-555555555555', [
              Tag(other, 'Other'),
              added,
            ], const []),
          ],
          [Tag(tag, 'House'), Tag(other, 'Other'), added],
          const [],
          null,
        ),
      ),
    );
    final before = await rows('outbox');
    expect((await repo.importBackup(doc)).tasks.added, 2);

    // Recompute every dependency from the journal alone.
    final journal = [
      for (final r
          in await db
              .customSelect(
                'SELECT envelope_json FROM outbox ORDER BY sequence',
              )
              .get())
        jsonDecode(r.read<String>('envelope_json')) as Map<String, Object?>,
    ];
    expect(journal.length, greaterThan(before + 8));
    final latest = <String, String>{};
    for (final op in journal) {
      final changes = op['changes']! as Map<String, Object?>;
      expect(op['dependencies'], [
        ?latest[op['entity_id']],
        for (final parent in ['task_id', 'tag_id'])
          if (changes[parent] case final String id) ?latest[id],
      ], reason: '${op['command']} at ${op['sequence']}');
      latest[op['entity_id']! as String] = op['operation_id']! as String;
    }
    // The membership on the renamed tag depends on the rename, and a command
    // after the restore continues from the restored history.
    final rename = journal.lastWhere((o) => o['command'] == 'tag.edit');
    final membership = journal.firstWhere(
      (o) => o['entity_id'] == 'membership:$taskId:$tag',
    );
    expect(membership['dependencies'], contains(rename['operation_id']));
    await repo.setCompleted(taskId, completed: true);
    final last = jsonDecode(
      (await db
              .customSelect(
                'SELECT envelope_json FROM outbox ORDER BY sequence DESC LIMIT 1',
              )
              .getSingle())
          .read<String>('envelope_json'),
    ) as Map<String, Object?>;
    expect(last['dependencies'], [latest[taskId]]);
  });

  test('an invalid saved view is not exported and is not replaced', () async {
    await db.customStatement(
      "INSERT INTO saved_views(id,name,spec_version,spec_json) VALUES (?, 'Broken', 99, '{}')",
      [viewId],
    );
    final local = await repo.watchWorkspace().first;
    expect(local.invalidViews, {viewId: 'Broken'});
    final exported = BackupCodec.decode(encode(local));
    expect(exported.views, isEmpty);

    // A backup holding a valid view under the same ID leaves it alone.
    final doc = BackupCodec.decode(
      encode(
        Workspace(const [], const [], [
          SavedView(viewId, 'Valid', TaskQuery()),
        ], null),
      ),
    );
    final journal = await rows('outbox');
    expect((await repo.previewBackup(doc)).views.different, 1);
    final plan = await repo.importBackup(doc);
    expect(plan.added, 0);
    expect(plan.views.different, 1);
    final row = await db
        .customSelect('SELECT name, spec_version FROM saved_views')
        .getSingle();
    expect(row.read<String>('name'), 'Broken');
    expect(row.read<int>('spec_version'), 99);
    expect(await rows('outbox'), journal);
  });

  test('backup tags that share a normalized name become one tag', () async {
    const a = Tag(homeA, 'Home'), b = Tag(homeB, '  HOME ');
    final doc = BackupCodec.decode(
      encode(
        Workspace(
          [
            task([a, b]),
          ],
          const [a, b],
          [
            SavedView(viewId, 'Home things', TaskQuery(tags: {homeB})),
          ],
          null,
        ),
      ),
    );
    expect(doc.tags, hasLength(2));
    final preview = await repo.previewBackup(doc);
    expect(preview.tags.added, 1);
    expect(preview.tags.same, 1);
    final plan = await repo.importBackup(doc);
    expect(plan.tags.added, 1);
    expect(plan.tags.same, 1);
    final ws = await repo.watchWorkspace().first;
    expect(ws.tags.single.id, homeA);
    expect(ws.tags.single.name, 'Home');
    // The task is a member once, and the view filter follows the mapping.
    expect(ws.tasks.single.tags.map((t) => t.id), [homeA]);
    expect(await rows('task_tags'), 1);
    expect(ws.views.single.query.tags, {homeA});
    final memberships = await db
        .customSelect("SELECT COUNT(*) AS n FROM history WHERE kind='task.tag'")
        .getSingle();
    expect(memberships.read<int>('n'), 1);
    // Restoring the same file again changes nothing.
    final again = await repo.importBackup(doc);
    expect(again.added, 0);
    expect(again.tags.same, 2);
  });

  testWidgets('a stale preview adds only what is still missing', (t) async {
    t.view.physicalSize = const Size(1100, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final json = encode(Workspace([task(const [])], const [], const [], null));
    await t.pumpWidget(
      DoUrStuffApp(repository: repo, backupReader: () async => json),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Back up data'));
    await t.pumpAndSettle();
    await t.tap(find.text('Choose backup file'));
    await t.pumpAndSettle();
    expect(
      find.text('Will be added: 1 task, 0 tags, 0 saved views'),
      findsOneWidget,
    );

    // The same task arrives another way while the preview is on screen,
    // and is then edited.
    await repo.importBackup(BackupCodec.decode(json));
    final current = (await repo.watchTasks().first).single;
    await repo.saveTask(
      TaskDraft.from(current)..title = 'Edited since the preview',
      base: current,
    );
    await t.pumpAndSettle();
    final journal = await rows('outbox');

    await t.tap(find.text('Add 1 item'));
    await t.pumpAndSettle();
    // The restore recomputes against current data: nothing is overwritten
    // or duplicated, and the message reports what actually happened.
    expect(
      find.text('Restored 0 tasks, 0 tags and 0 saved views.'),
      findsOneWidget,
    );
    final tasks = await repo.watchTasks().first;
    expect(tasks.single.title, 'Edited since the preview');
    expect(await rows('outbox'), journal);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
