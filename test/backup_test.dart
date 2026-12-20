import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dourstuff/app/app.dart';
import 'package:dourstuff/data/backup_codec.dart';
import 'package:dourstuff/data/backup_files.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/data/time_policy.dart';
import 'package:dourstuff/domain/query.dart';
import 'package:dourstuff/domain/task.dart';

void main() {
  late AppDatabase db;
  late LocalTaskRepository repo;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.initializeProfile('guest');
    repo = LocalTaskRepository(db);
  });
  tearDown(() => db.close());

  Future<String> seededBackup() async {
    final home = await repo.saveTag('Home');
    final work = await repo.saveTag('Work');
    await repo.saveTask(
      TaskDraft(
        title: 'Plan meals',
        description: 'Line one\nLine "two" ✓',
        priority: TaskPriority.high,
        status: TaskStatus.inProgress,
        due: Due.date(CivilDate(2026, 10, 4)),
        estimateMinutes: 30,
        tagIds: [home, work],
        milestones: const [
          Milestone(title: 'Choose recipes'),
          Milestone(title: 'Shopping list'),
        ],
      ),
    );
    await repo.saveTask(
      TaskDraft(
        title: 'Call the dentist',
        due: TimePolicy.resolve('2026-11-02', '09:30', 'Pacific/Auckland'),
        status: TaskStatus.completed,
      ),
    );
    final deleted = await repo.saveTask(TaskDraft(title: 'Deleted task'));
    await repo.deleteTasks([deleted.id]);
    final view = await repo.saveView(
      'Home only',
      TaskQuery(tags: {home}, sort: TaskSort.priority),
    );
    await repo.setDefaultView(view);
    return BackupCodec.encode(
      await repo.watchWorkspace().first,
      exportId: 'export-1',
      exportedAt: DateTime.utc(2026, 12, 20, 10),
    );
  }

  /// Applies [change] to the parsed file and re-encodes it, optionally with a
  /// recomputed checksum so validation after the checksum is exercised.
  String altered(
    String json,
    void Function(Map<String, dynamic> root) change, {
    bool resign = false,
  }) {
    final root = jsonDecode(json) as Map<String, dynamic>;
    change(root);
    if (resign) {
      root['checksum'] = BackupCodec.checksum(root['data']);
    }
    return jsonEncode(root);
  }

  test('export round-trips every exported field from real SQLite', () async {
    final json = await seededBackup();
    final source = await repo.watchWorkspace().first;
    final doc = BackupCodec.decode(json);
    expect(doc.exportId, 'export-1');
    expect(doc.exportedAt, DateTime.utc(2026, 12, 20, 10));
    expect(doc.tags.map((t) => '${t.id}:${t.name}'), [
      for (final t in source.tags) '${t.id}:${t.name}',
    ]);
    expect(doc.tasks.map((t) => t.title), isNot(contains('Deleted task')));
    expect(doc.tasks, hasLength(source.tasks.length));
    for (final (i, task) in source.tasks.indexed) {
      final copy = doc.tasks[i];
      expect(copy.id, task.id);
      expect(copy.title, task.title);
      expect(copy.description, task.description);
      expect(copy.status, task.status);
      expect(copy.priority, task.priority);
      expect(copy.estimateMinutes, task.estimateMinutes);
      expect(copy.due.toJson(), task.due.toJson());
      expect(copy.createdAt.isAtSameMomentAs(task.createdAt), isTrue);
      expect(copy.updatedAt.isAtSameMomentAs(task.updatedAt), isTrue);
      expect(
        copy.completedAt?.toUtc().toIso8601String(),
        task.completedAt?.toUtc().toIso8601String(),
      );
      expect(copy.tags.map((t) => t.id), task.tags.map((t) => t.id));
      expect(
        copy.milestones.map((s) => '${s.id}:${s.title}:${s.completedAt}'),
        task.milestones.map(
          (s) => '${s.id}:${s.title}:${s.completedAt?.toUtc()}',
        ),
      );
    }
    expect(doc.views.single.query.toJson(), source.views.single.query.toJson());
    expect(doc.defaultViewId, source.defaultViewId);
    // Re-encoding the decoded document reproduces the same checksum.
    final again = BackupCodec.encode(
      Workspace(doc.tasks, doc.tags, doc.views, doc.defaultViewId),
      exportId: 'export-1',
      exportedAt: doc.exportedAt,
    );
    expect(jsonDecode(again)['checksum'], jsonDecode(json)['checksum']);
  });

  test('checksum ignores formatting but detects edited content', () async {
    final json = await seededBackup();
    expect(
      BackupCodec.decode(jsonEncode(jsonDecode(json))).tasks,
      hasLength(2),
    );
    expect(
      () => BackupCodec.decode(
        altered(json, (r) => r['data']['tasks'][0]['title'] = 'Edited'),
      ),
      throwsA(isA<BackupFormatException>()),
    );
  });

  test('rejects foreign, newer and structurally invalid files', () async {
    final json = await seededBackup();
    void rejects(String text, [String? containing]) => expect(
      () => BackupCodec.decode(text),
      throwsA(
        isA<BackupFormatException>().having(
          (e) => e.message,
          'message',
          containing == null ? anything : contains(containing),
        ),
      ),
    );
    rejects('not json', 'not a DoUrStuff backup');
    rejects('{"format":"other"}', 'not a DoUrStuff backup');
    rejects('[]', 'not a DoUrStuff backup');
    rejects(altered(json, (r) => r['version'] = 2), 'newer DoUrStuff version');
    rejects(altered(json, (r) => r['extra'] = true));
    rejects(altered(json, (r) => r['counts']['tasks'] = 9));
    for (final change in <void Function(Map<String, dynamic>)>[
      (r) => r['data']['tasks'][0]['tag_ids'] = ['missing'],
      (r) => r['data']['tasks'][0]['title'] = ' ',
      (r) => r['data']['tasks'][0]['status'] = 'paused',
      (r) => r['data']['tasks'][0]['created_at'] = '2026-10-04T10:00:00',
      (r) => r['data']['tasks'][0]['due'] = {'kind': 'date', 'date': 'soon'},
      (r) => r['data']['tasks'][0]['unknown'] = 1,
      (r) => r['data']['tasks'][1]['id'] = r['data']['tasks'][0]['id'],
      (r) => r['data']['tasks'][0]['id'] = '../escape',
      (r) => r['data']['tasks'][0]['estimate_minutes'] = 0,
      (r) => r['data']['views'][0]['query']['tags'] = ['bad id!'],
      (r) => r['data']['views'][0]['query']['version'] = 2,
      (r) => r['data']['default_view_id'] = 'missing',
      (r) => r['data']['tags'][0]['name'] = '',
    ]) {
      rejects(altered(json, change, resign: true), 'damaged or was edited');
    }
  });

  test(
    'exports a view whose tag was deleted, and data at its limits',
    () async {
      final tag = await repo.saveTag('T' * 80);
      final gone = await repo.saveTag('Gone');
      await repo.saveView('Uses a deleted tag', TaskQuery(tags: {gone, tag}));
      await repo.deleteTag(gone);
      final task = await repo.saveTask(
        TaskDraft(
          title: 'x' * 500,
          description: 'd' * 100000,
          estimateMinutes: 5256000,
          tagIds: [tag],
          milestones: const [Milestone(title: 'Step')],
        ),
      );
      final draft = TaskDraft.from(task);
      draft.milestones = [
        Milestone(
          id: task.milestones.single.id,
          title: 'Step',
          completedAt: DateTime.utc(2026, 12, 1, 8),
        ),
      ];
      await repo.saveTask(draft, base: task);
      final workspace = await repo.watchWorkspace().first;
      final doc = BackupCodec.decode(
        BackupCodec.encode(
          workspace,
          exportId: 'e',
          exportedAt: DateTime.utc(2026),
        ),
      );
      expect(doc.views.single.query.tags, {gone, tag});
      expect(doc.tags.single.name, 'T' * 80);
      expect(doc.tasks.single.description, hasLength(100000));
      expect(doc.tasks.single.milestones.single.completedAt, isNotNull);
    },
  );

  test('rejects oversized input before parsing', () {
    expect(
      () => BackupCodec.decode(' ' * (BackupCodec.maxCharacters + 1)),
      throwsA(
        isA<BackupFormatException>().having(
          (e) => e.message,
          'message',
          contains('too large'),
        ),
      ),
    );
  });

  test('backup files are never overwritten', () async {
    final dir = await Directory.systemTemp.createTemp('dourstuff-backup-test');
    addTearDown(() => dir.delete(recursive: true));
    final now = DateTime(2026, 12, 20, 9, 5, 7);
    final first = await writeBackupTo(dir, 'one', now);
    final second = await writeBackupTo(dir, 'two', now);
    expect(first, endsWith('dourstuff-backup-20261220-090507.json'));
    expect(second, endsWith('dourstuff-backup-20261220-090507-2.json'));
    expect(File(first).readAsStringSync(), 'one');
    expect(File(second).readAsStringSync(), 'two');
    expect(dir.listSync(), hasLength(2));
    // A directory squatting on the temporary name makes the write fail; the
    // reserved final name must not be left behind.
    final later = DateTime(2026, 12, 20, 9, 5, 8);
    await Directory('${dir.path}/dourstuff-backup-20261220-090508.json.partial')
        .create();
    await expectLater(
      writeBackupTo(dir, 'three', later),
      throwsA(isA<FileSystemException>()),
    );
    expect(
      File('${dir.path}/dourstuff-backup-20261220-090508.json').existsSync(),
      isFalse,
    );
  });

  testWidgets('export dialog saves a readable backup and reports failure', (
    t,
  ) async {
    await repo.saveTask(TaskDraft(title: 'Keep me'));
    t.view.physicalSize = const Size(1100, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    String? written;
    var fail = false;
    await t.pumpWidget(
      DoUrStuffApp(
        repository: repo,
        backupWriter: (json) async {
          if (fail) throw const FileSystemException('disk full');
          written = json;
          return r'C:\Backups\dourstuff-backup.json';
        },
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Back up data'));
    await t.pumpAndSettle();
    expect(find.textContaining('not encrypted'), findsOneWidget);
    expect(find.textContaining('not available'), findsOneWidget);
    await t.tap(find.text('Save backup file'));
    await t.pumpAndSettle();
    expect(
      find.text('Backup saved with 1 task, 0 tags and 0 saved views.'),
      findsOneWidget,
    );
    expect(find.text(r'C:\Backups\dourstuff-backup.json'), findsOneWidget);
    expect(BackupCodec.decode(written!).tasks.single.title, 'Keep me');

    fail = true;
    await t.tap(find.text('Save backup file'));
    await t.pumpAndSettle();
    expect(find.textContaining('could not be saved'), findsOneWidget);
    expect(find.text(r'C:\Backups\dourstuff-backup.json'), findsNothing);

    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await t.tap(find.text('Copy backup text'));
    await t.pumpAndSettle();
    expect(find.textContaining('Backup text copied'), findsOneWidget);
    expect(BackupCodec.decode(copied!).tasks.single.title, 'Keep me');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
