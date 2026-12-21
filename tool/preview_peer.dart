// A second device for a manual run of the account preview: one SQLite
// account profile with a sync worker, used through the account read model.
// Run only by tool/run_account_preview.py against the local test backend,
// with a synthetic account supplied through the environment.
//
// It prints the titles and states of that synthetic account's tasks, which
// is its purpose. It never prints tokens.
// An operation counted as acknowledged was answered by the server; that is
// not by itself proof that every field was applied.
import 'dart:io';

import 'package:dourstuff/data/local/account_store.dart';
import 'package:dourstuff/data/local/account_task_repository.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/sync/account_sync_worker.dart';
import 'package:dourstuff/data/sync/supabase_sync_transport.dart';
import 'package:dourstuff/domain/task.dart';

import 'check_backend_transport.dart' show check, env;

Future<void> main(List<String> args) async {
  if (args.length < 2) {
    throw ArgumentError(
      'Expected: <file> list | add <title> | rename <title> <new title> | '
      'complete <title> | reopen <title>',
    );
  }
  final backend = Uri.parse(env('DOURSTUFF_SYNC_URL'));
  if (backend.scheme != 'http' ||
      !(backend.host == '127.0.0.1' || backend.host == 'localhost')) {
    throw ArgumentError('Only the local test backend is allowed.');
  }
  final owner = env('DOURSTUFF_SYNC_OWNER');
  final db = AppDatabase.file(File(args[0]));
  AccountSyncWorker? worker;
  try {
    await db.initializeProfile(AccountStore.profileId(owner, backend: backend));
    final store = await AccountStore.open(db, owner, backend: backend);
    final sync = worker = AccountSyncWorker(
      store: store,
      transport: SupabaseSyncTransport(
        backend: backend,
        publishableKey: env('DOURSTUFF_SYNC_KEY'),
        accessToken: () async => env('DOURSTUFF_SYNC_TOKEN'),
      ),
      serverEpoch: env('DOURSTUFF_SYNC_EPOCH'),
      pollInterval: null,
    );
    final tasks = AccountTaskRepository(store);
    Future<void> pass(String label) async {
      sync.resume();
      await sync.settled();
      check(
        sync.status.phase == SyncPhase.idle,
        '$label (${sync.status.phase.name})',
      );
    }

    await pass('download');
    Future<Task> find(String title) async {
      final found = (await tasks.readWorkspace()).tasks.where(
        (t) => t.title == title,
      );
      check(found.length == 1, 'exactly one task has that title');
      return found.single;
    }

    switch (args[1]) {
      case 'list' when args.length == 2:
        break;
      case 'add' when args.length == 3:
        await tasks.createTask(args[2]);
      case 'rename' when args.length == 4:
        final task = await find(args[2]);
        await tasks.saveTask(TaskDraft.from(task)..title = args[3], base: task);
      case 'complete' when args.length == 3:
        await tasks.setCompleted((await find(args[2])).id, completed: true);
      case 'reopen' when args.length == 3:
        await tasks.setCompleted((await find(args[2])).id, completed: false);
      default:
        throw ArgumentError('Unknown action or wrong number of values.');
    }
    if (args[1] != 'list') await pass('upload');
    final rows = await db
        .customSelect(
          'SELECT transport_state, COUNT(*) AS n FROM account_operations GROUP BY transport_state',
        )
        .get();
    stdout.writeln(
      'Second device, operations: ${{for (final r in rows) r.read<String>('transport_state'): r.read<int>('n')}}',
    );
    for (final task in (await tasks.readWorkspace()).tasks) {
      stdout.writeln('  [${task.status.name}] ${task.title}');
    }
  } finally {
    try {
      await worker?.close();
    } finally {
      await db.close();
    }
  }
}
