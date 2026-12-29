// Drives two running debug builds with one synthetic account through their VM
// services, for a batch's device run. Development only: each app must be the
// account preview, or signed in, on the local test backend. It
// finds each app's live AccountTaskRepository and AccountSyncWorker and calls
// their methods by expression evaluation, so the app needs no hook.
//
// dart run tool/drive_preview_devices.dart <a-ws-uri> <b-ws-uri> <step>
//
// Steps: state | commands | conflict | settle | cap | guest | copied | repeat.
// guest runs before sign-in and uses only the first app, whose guest profile
// it gives synthetic tasks; the second URI is then ignored. It prints task
// titles and states of the synthetic account, never tokens.
import 'dart:async';
import 'dart:io';

import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

Future<void> main(List<String> args) async {
  if (args.length != 3) {
    throw ArgumentError('Expected: <a-ws-uri> <b-ws-uri> <step>');
  }
  if (args[2] == 'guest') return guest(args[0]);
  final a = await Device.connect('A', args[0]);
  final b = await Device.connect('B', args[1]);
  try {
    switch (args[2]) {
      case 'state':
        for (final d in [a, b]) {
          stdout.writeln('${d.name}: ${await d.status()}');
          stdout.writeln((await d.summary()).join('\n'));
        }
      case 'commands':
        await commands(a, b);
      case 'conflict':
        await conflict(a, b);
      case 'settle':
        await settle(a, b);
      case 'cap':
        await cap(a);
      case 'copied':
        await copied(a, b);
      case 'repeat':
        await repeat(a, b);
      default:
        throw ArgumentError('Unknown step ${args[2]}');
    }
  } finally {
    await a.close();
    await b.close();
  }
}

void check(bool ok, String what) {
  if (!ok) throw StateError('FAIL: $what');
  stdout.writeln('PASS: $what');
}

/// Waits until [device] shows [wanted] without being asked to sync: only its
/// own timer, kick or resume runs a pass. Returns the seconds it took.
Future<int> until(
  Device device,
  bool Function(List<String> lines) wanted,
  String what,
) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < const Duration(seconds: 90)) {
    if (wanted(await device.summary())) {
      stdout.writeln(
        '  ${device.name} showed $what after ${watch.elapsed.inSeconds} s',
      );
      return watch.elapsed.inSeconds;
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  throw StateError('FAIL: ${device.name} never showed $what');
}

Future<void> commands(Device a, Device b) async {
  // A: a task with a tag and two steps, and a task to delete later.
  await a.run('''(() async {
    final tag = await saveTag('Home');
    await createTask('Groceries');
    await createTask('Old task');
    final w = await readWorkspace();
    final t = w.tasks.firstWhere((t) => t.title == 'Groceries');
    await saveTask(TaskDraft.from(t)
      ..tagIds = [tag]
      ..milestones = [Milestone(title: 'Milk'), Milestone(title: 'Bread')],
      base: t);
    return 'ok';
  })()''');
  await until(
    b,
    (l) =>
        l.any((x) => x.startsWith('Groceries|todo|none|Home|Milk+Bread')) &&
        l.any((x) => x.startsWith('Old task|')),
    'the task with its tag and steps',
  );

  // B: complete a step, add a saved view and make it the default.
  await b.run('''(() async {
    final w = await readWorkspace();
    final t = w.tasks.firstWhere((t) => t.title == 'Groceries');
    await saveTask(TaskDraft.from(t)
      ..milestones = [
        Milestone(id: t.milestones[0].id, title: 'Milk',
            completedAt: DateTime.now().toUtc()),
        t.milestones[1],
      ],
      base: t);
    final home = w.tags.firstWhere((x) => x.name == 'Home').id;
    final view = await saveView('Home tasks', TaskQuery(tags: {home}));
    await setDefaultView(view);
    return 'ok';
  })()''');
  await until(
    a,
    (l) =>
        l.any((x) => x.startsWith('Groceries|todo|none|Home|Milk*+Bread')) &&
        l.contains('view: Home tasks (default)'),
    'the completed step and the default view',
  );

  // B: delete a task, then undo once the deletion has synced.
  await b.run('''(() async {
    final w = await readWorkspace();
    final t = w.tasks.firstWhere((t) => t.title == 'Old task');
    final receipt = await deleteTasks([t.id]);
    for (var i = 0; i < 100; i++) {
      try {
        await restoreTasks(receipt);
        return 'restored after \$i tries';
      } on StateError catch (e) {
        if (!'\$e'.contains('once the deletion has synced')) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    return 'never restored';
  })()''');
  await until(
    a,
    (l) => l.any((x) => x.startsWith('Old task|')),
    'the task back after undo',
  );

  // A: rename the tag and delete the view; B follows.
  await a.run('''(() async {
    final w = await readWorkspace();
    final tag = w.tags.firstWhere((x) => x.name == 'Home');
    await saveTag('House', id: tag.id);
    await deleteView(w.views.single.id);
    return 'ok';
  })()''');
  await until(
    b,
    (l) =>
        l.any((x) => x.startsWith('Groceries|todo|none|House|')) &&
        !l.any((x) => x.startsWith('view:')),
    'the renamed tag and no view',
  );
  final sa = await a.summary(), sb = await b.summary();
  check(sa.join('\n') == sb.join('\n'), 'both devices show the same workspace');
  stdout.writeln(sa.join('\n'));
}

Future<void> conflict(Device a, Device b) async {
  // Both edit the same task while neither syncs; B's change is sent first,
  // so A's waits for a choice.
  await a.worker('suspend()');
  await b.worker('suspend()');
  Future<void> edit(Device d, String title, String priority) => d.run('''
    (() async {
      final w = await readWorkspace();
      final t = w.tasks.firstWhere((t) => t.title == 'Groceries');
      await saveTask(TaskDraft.from(t)
        ..title = '$title'
        ..priority = TaskPriority.$priority, base: t);
      return 'ok';
    })()''');
  await edit(a, 'Groceries from A', 'high');
  await edit(b, 'Groceries from B', 'low');
  await b.worker('resume()');
  await until(
    b,
    (l) => l.any((x) => x.startsWith('Groceries from B|')),
    'its own edit',
  );
  await Future<void>.delayed(const Duration(seconds: 2));
  await a.worker('resume()');
  final watch = Stopwatch()..start();
  while (!(await a.status()).contains('unreconciled true')) {
    if (watch.elapsed > const Duration(seconds: 60)) {
      throw StateError('FAIL: A never reported a choice');
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  final list = await a.text(
    "conflicts().then((l) => l.map((c) => '\${c.subject} · \${c.field}: "
    "mine \${c.mine}, kept \${c.theirs}').join('\\n'))",
  );
  stdout.writeln(list);
  check(
    list.contains('Title: mine Groceries from A, kept Groceries from B') &&
        list.contains('Priority: mine High, kept Low'),
    'A lists both fields for a choice',
  );
}

Future<void> settle(Device a, Device b) async {
  final left = await a.text('conflicts().then((l) => l.length.toString())');
  check(left == '0', 'nothing waits on A');
  await until(
    b,
    (l) => l.any((x) => x.startsWith('Groceries from A|todo|low|')),
    'keep mine on the title and keep theirs on the priority',
  );
  await until(
    a,
    (l) => l.any((x) => x.startsWith('Groceries from A|todo|low|')),
    'the same result',
  );
  check(!(await a.status()).contains('unreconciled true'), 'A is reconciled');
}

Future<void> cap(Device a) async {
  final result = await a.run('''(() async {
    final w = await readWorkspace();
    final t = w.tasks.firstWhere((t) => t.title == 'Old task');
    await saveTask(TaskDraft.from(t)..description = 'x' * 8000, base: t);
    final saved = (await readWorkspace()).tasks.firstWhere((x) => x.id == t.id);
    try {
      await saveTask(TaskDraft.from(saved)..description = 'x' * 8001,
          base: saved);
      return 'accepted';
    } on ArgumentError catch (e) {
      return 'refused: \${e.message}';
    }
  })()''');
  stdout.writeln('  over the cap: $result');
  check(result.startsWith('refused'), '8,000 units save and 8,001 are refused');
}

/// Gives A's guest profile a tagged task, one with a description over the
/// account cap and a daily task with a step and a reminder.
Future<void> guest(String uri) async {
  final a = await Device.connect('A', uri, guest: true);
  try {
    // Repeatable: a step that is there already is not made twice.
    final result = await a.run('''(() async {
      final w = await readWorkspace();
      bool missing(String title) => !w.tasks.any((t) => t.title == title);
      final tag = w.tags.where((t) => t.name == 'Run home').firstOrNull?.id
          ?? await saveTag('Run home');
      if (missing('Run shopping')) await saveTask(
          domain.TaskDraft(title: 'Run shopping', tagIds: [tag]));
      if (missing('Run notes')) await saveTask(
          domain.TaskDraft(title: 'Run notes', description: 'n' * 8050));
      if (missing('Run plants')) await saveTask(domain.TaskDraft(
          title: 'Run plants',
          due: domain.Due.date(domain.CivilDate(2027, 1, 30)),
          tagIds: [tag],
          milestones: [domain.Milestone(title: 'Fill')],
          repeat: domain.RecurrenceRule(
              frequency: domain.RecurrenceFrequency.daily),
          reminders: [domain.ReminderRule(
              unit: domain.ReminderUnit.days, value: 1, zone: 'UTC')]));
      return 'ok';
    })()''');
    check(result == 'ok', 'the guest profile has the three tasks');
  } finally {
    await a.close();
  }
}

/// One line for the open "Run plants" occurrence: id, due date, rule, steps,
/// reminders and whether it is snoozed.
const _plants = '''readWorkspace().then((w) => [
  for (final t in w.tasks)
    if (t.title == 'Run plants' && t.status.isOpen)
      [t.id, t.due.date, t.recurrence?.rule.label, t.milestones.length,
       t.reminders.length, t.snoozedUntil != null].join('|'),
].join('+'))''';

Future<void> _agree(
  Device a,
  Device b,
  bool Function(String) wanted,
  String what,
) async {
  final watch = Stopwatch()..start();
  while (true) {
    final x = await a.run(_plants), y = await b.run(_plants);
    if (x == y && wanted(x)) {
      return check(true, '$what after ${watch.elapsed.inSeconds} s');
    }
    if (watch.elapsed > const Duration(seconds: 90)) {
      throw StateError('FAIL: $what (A $x, B $y)');
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
}

/// After "Copy tasks" was chosen on A: B has the guest's tasks.
Future<void> copied(Device a, Device b) async {
  await until(
    b,
    (l) =>
        l.any((x) => x.startsWith('Run shopping|todo|none|Run home|')) &&
        l.any((x) => x.startsWith('Run plants|todo|none|Run home|Fill')),
    'the copied tasks',
  );
  await _agree(
    a,
    b,
    (p) => p.contains('2027-01-30') && p.endsWith('|1|1|false'),
    'both show the copied daily task with its step and reminder',
  );
  final length = await b.run(
    "readWorkspace().then((w) => w.tasks.firstWhere("
    "(t) => t.title == 'Run notes').description.length.toString())",
  );
  check(int.parse(length) <= 8000, 'the long description was cut to $length');
}

/// A snooze, both devices completing one occurrence, then a skip.
Future<void> repeat(Device a, Device b) async {
  final id = (await a.run(_plants)).split('|').first;
  await b.run(
    "snoozeTask('$id', "
    "DateTime.now().toUtc().add(Duration(days: 1))).then((_) => 'ok')",
  );
  await _agree(a, b, (p) => p.endsWith('|true'), 'the snooze is on both');

  await a.worker('suspend()');
  await b.worker('suspend()');
  for (final d in [a, b]) {
    await d.run("setCompleted('$id', completed: true).then((_) => 'ok')");
  }
  await a.worker('resume()');
  await Future<void>.delayed(const Duration(seconds: 3));
  await b.worker('resume()');
  await _agree(
    a,
    b,
    (p) => p.contains('2027-01-31') && p.endsWith('|1|1|false'),
    'completing it on both made one next task',
  );
  // Only the completion time can differ: keep the one sent first.
  final watch = Stopwatch()..start();
  var waiting = '';
  while (waiting.isEmpty && watch.elapsed < const Duration(seconds: 20)) {
    waiting = await b.text(
      "conflicts().then((l) => l.map((c) => c.field).join(','))",
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  check(waiting == 'Status', 'B asks about the completion time only');
  await b.run(
    "conflicts().then((l) => keepTheirs(l.single.id))"
    ".then((_) => 'ok')",
  );

  final next = (await a.run(_plants)).split('|').first;
  await a.run("skipOccurrence('$next').then((_) => 'ok')");
  await _agree(
    a,
    b,
    (p) => p.contains('2027-02-01'),
    'a skip on A moved both to the following day',
  );
  while ((await b.text('conflicts().then((l) => l.length.toString())')) !=
      '0') {
    if (watch.elapsed > const Duration(seconds: 90)) {
      throw StateError('FAIL: the choice on B never settled');
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  final sa = await a.summary(), sb = await b.summary();
  check(sa.join('\n') == sb.join('\n'), 'both devices show the same workspace');
}

final class Device {
  Device._(this.name, this._vm, this._isolate, this._repository, this._worker);

  final String name;
  final VmService _vm;
  final String _isolate;
  final String _repository;
  final String _worker;

  static Future<Device> connect(
    String name,
    String uri, {
    bool guest = false,
  }) async {
    final vm = await vmServiceConnectUri(uri);
    final isolates = (await vm.getVM()).isolates!;
    for (final ref in isolates) {
      final isolate = await vm.getIsolate(ref.id!);
      final libraries = isolate.libraries!;
      LibraryRef? library(String suffix) =>
          libraries.where((l) => l.uri!.endsWith(suffix)).firstOrNull;
      final repositoryLibrary = library(
        guest
            ? 'local/task_repository.dart'
            : 'local/account_task_repository.dart',
      );
      final workerLibrary = library('sync/account_sync_worker.dart');
      if (repositoryLibrary == null || workerLibrary == null) continue;
      // Collect first, so only live objects are found.
      await vm.getAllocationProfile(ref.id!, gc: true);
      Future<String> only(LibraryRef lib, String className) async {
        final object = await vm.getObject(ref.id!, lib.id!) as Library;
        final cls = object.classes!.firstWhere((c) => c.name == className);
        final found = await vm.getInstances(ref.id!, cls.id!, 10);
        if (found.instances!.length != 1) {
          throw StateError(
            '$name: expected one $className, found '
            '${found.instances!.length}',
          );
        }
        return found.instances!.single.id!;
      }

      final repository = await only(
        repositoryLibrary,
        guest ? 'LocalTaskRepository' : 'AccountTaskRepository',
      );
      return Device._(
        name,
        vm,
        ref.id!,
        repository,
        guest ? '' : await only(workerLibrary, 'AccountSyncWorker'),
      );
    }
    throw StateError('$name: no isolate with the account preview');
  }

  Future<void> close() => _vm.dispose();

  /// Evaluates [expression] on the repository; awaits a Future result.
  Future<String> run(String expression) async =>
      _string(await _await(await _evaluate(_repository, expression)));

  Future<String> text(String expression) => run(expression);

  Future<String> worker(String expression) async =>
      _string(await _evaluate(_worker, expression));

  Future<String> status() =>
      worker("'\${status.phase.name} unreconciled \${status.unreconciled}'");

  /// One line per task, title|status|priority|tags|steps (a done step ends
  /// in *), then the views; sorted.
  Future<List<String>> summary() async {
    final text = await run('''readWorkspace().then((w) => [
      for (final t in w.tasks)
        [t.title, t.status.name, t.priority.name,
         t.tags.map((x) => x.name).join('+'),
         t.milestones.map((m) =>
             m.title + (m.completedAt == null ? '' : '*')).join('+')].join('|'),
      for (final v in w.views)
        'view: \${v.name}\${v.id == w.defaultViewId ? ' (default)' : ''}',
    ].join('\\n'))''');
    return text.isEmpty ? [] : (text.split('\n')..sort());
  }

  Future<ObjRef> _evaluate(String target, String expression) async {
    // The service compiles one line.
    final line = expression.replaceAll(RegExp(r'\s*\n\s*'), ' ');
    final result = await _vm.evaluate(_isolate, target, line);
    return switch (result) {
      ErrorRef(:final message) => throw StateError('$name: $message'),
      ObjRef() => result,
      _ => throw StateError('$name: unexpected answer ${result.type}'),
    };
  }

  /// Polls a Future's completion through its fields.
  Future<ObjRef> _await(ObjRef ref) async {
    if (ref is! InstanceRef || ref.classRef?.name != '_Future') return ref;
    final watch = Stopwatch()..start();
    while (watch.elapsed < const Duration(seconds: 60)) {
      final future = await _vm.getObject(_isolate, ref.id!) as Instance;
      Object? field(String n) =>
          future.fields!.firstWhere((f) => (f.decl?.name ?? f.name) == n).value;
      final state = int.parse((field('_state') as InstanceRef).valueAsString!);
      if (state & 8 != 0) return field('_resultOrListeners') as ObjRef;
      if (state & 16 != 0) {
        final error = field('_resultOrListeners') as InstanceRef;
        throw StateError(
          '$name: ${await _string(await _evaluate(error.id!, 'error.toString()'))}',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw StateError('$name: no answer within 60 s');
  }

  Future<String> _string(ObjRef ref) async {
    if (ref is! InstanceRef) return '$ref';
    if (ref.valueAsStringIsTruncated != true) return ref.valueAsString ?? '';
    final full =
        await _vm.getObject(_isolate, ref.id!, count: 1 << 20) as Instance;
    return full.valueAsString ?? '';
  }
}
