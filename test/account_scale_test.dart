import 'dart:io';

import 'package:dourstuff/data/local/account_task_repository.dart';
import 'package:dourstuff/data/sync/account_sync_worker.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter_test/flutter_test.dart';

import 'account_sync_worker_test.dart' show Client, FakeServer;

/// The accepted scale, measured and not gated: the re-plan keeps one
/// automated performance test and no release threshold. Timings are printed
/// for the verification record; only correctness is asserted. The server is
/// the in-memory fake, so this measures the local file, the worker and the
/// whole-workspace projection, not the network or PostgreSQL.
const scale = int.fromEnvironment('ACCOUNT_SCALE', defaultValue: 10000);

/// Minutes long, so ordinary runs skip it; the quality workflow runs it as
/// its own step: `flutter test --dart-define=MEASURE_SCALE=true
/// test/account_scale_test.dart`.
const measure = bool.fromEnvironment('MEASURE_SCALE');

void main() {
  late Directory dir;
  final clients = <Client>[];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('account-scale-');
  });
  tearDown(() async {
    for (final client in clients) {
      await client.close();
    }
    clients.clear();
    await dir.delete(recursive: true);
  });

  test(
    '$scale tasks: capture, upload, download and read (measured)',
    () async {
      final server = FakeServer()..now = DateTime.now().toUtc();
      Future<(Client, AccountTaskRepository)> client(String name) async {
        final c = Client(File('${dir.path}/$name.sqlite'), server);
        await c.open();
        clients.add(c);
        return (c, AccountTaskRepository(c.store));
      }

      final timings = <String, Duration>{};
      Future<T> timed<T>(String what, Future<T> Function() run) async {
        final watch = Stopwatch()..start();
        final result = await run();
        timings[what] = watch.elapsed;
        stdout.writeln('  $what: ${watch.elapsedMilliseconds} ms');
        return result;
      }

      final (a, tasks) = await client('a');
      expect(await a.sync(), SyncPhase.idle);
      await timed('capture $scale tasks, one command each', () async {
        final watch = Stopwatch()..start();
        for (var i = 0; i < scale; i++) {
          await tasks.createTask('Task $i');
          if ((i + 1) % 1000 == 0) {
            stdout.writeln('    ${i + 1}: ${watch.elapsedMilliseconds} ms');
          }
        }
      });
      final readA = await timed(
        'whole-workspace read on the capturing device',
        tasks.readWorkspace,
      );
      expect(readA.tasks, hasLength(scale));
      expect(await timed('upload through the worker', a.sync), SyncPhase.idle);

      final (b, other) = await client('b');
      expect(await timed('download on a fresh device', b.sync), SyncPhase.idle);
      final readB = await timed(
        'whole-workspace read on the fresh device',
        other.readWorkspace,
      );
      expect(readB.tasks, hasLength(scale));
      expect(
        {for (final t in readB.tasks) t.title},
        {for (var i = 0; i < scale; i++) 'Task $i'},
      );

      // One edit after the download: the read that follows a local write.
      final first = readB.tasks.first;
      await timed(
        'one edit on the fresh device',
        () => other.saveTask(
          TaskDraft.from(first)..title = 'Edited',
          base: first,
        ),
      );
      final again = await timed(
        'whole-workspace read after the edit',
        other.readWorkspace,
      );
      expect(again.tasks.where((t) => t.title == 'Edited'), hasLength(1));

      stdout.writeln('Account scale, $scale tasks (fake server, measured):');
      for (final MapEntry(:key, :value) in timings.entries) {
        stdout.writeln('  $key: ${value.inMilliseconds} ms');
      }
    },
    skip: measure ? false : 'Set MEASURE_SCALE=true to measure.',
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
