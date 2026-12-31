import 'dart:async';

import 'package:dourstuff/app/app.dart';
import 'package:dourstuff/app/app_requests.dart';
import 'package:dourstuff/app/appearance.dart';
import 'package:dourstuff/app/backup_dialog.dart';
import 'package:dourstuff/app/calendar_view.dart';
import 'package:dourstuff/app/query_editor.dart';
import 'package:dourstuff/app/task_editor.dart';
import 'package:dourstuff/data/backup_codec.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/device_settings.dart';
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/domain/query.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  Finder field(String label) => find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label,
  );
  final captureField = find.byKey(const ValueKey('capture'));
  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  }

  void size(WidgetTester t, double width, [double height = 1000]) {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  Future<void> app(
    WidgetTester t, {
    AppRequests? requests,
    Appearance? appearance,
  }) async {
    await t.pumpWidget(
      DoUrStuffApp(
        repository: repo,
        requests: requests,
        appearance: appearance,
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> menu(WidgetTester t, String item) async {
    await tap(t, find.byTooltip('Task actions').first);
    await tap(t, find.text(item));
  }

  Future<void> ctrl(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(key);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
  }

  Future<List<Task>> tasks() async => (await repo.readWorkspace()).tasks;
  CivilDate day(int offset) {
    final now = DateTime.now();
    return CivilDate.of(DateTime(now.year, now.month, now.day + offset));
  }

  Future<Task> daily([int offset = 0]) => repo.saveTask(
    TaskDraft(
      title: 'Water plants',
      due: Due.date(day(offset)),
      repeat: RecurrenceRule(frequency: RecurrenceFrequency.daily),
    ),
  );

  group('quick add', () {
    testWidgets('reads date, time, tag and priority and shows them first', (
      t,
    ) async {
      await repo.saveTag('Home office');
      await app(t);
      await t.enterText(
        captureField,
        'Pay rent tomorrow 5pm #home_office #bills !high',
      );
      await t.pumpAndSettle();
      final preview = find.byKey(const ValueKey('capture-preview'));
      Finder chip(String text) =>
          find.descendant(of: preview, matching: find.text(text));
      expect(chip('high priority'), findsOneWidget);
      expect(chip('Home office'), findsOneWidget);
      expect(chip('bills (new tag)'), findsOneWidget);
      expect(find.textContaining('Tomorrow '), findsNothing); // UTC below.
      await tap(t, find.text('Add task'));
      final task = (await tasks()).single;
      expect(task.title, 'Pay rent');
      expect(task.due.wallTime, '${day(1)}T17:00');
      expect(task.due.zone, 'UTC');
      expect(task.priority, TaskPriority.high);
      expect(task.tags.map((g) => g.name).toSet(), {'Home office', 'bills'});
      expect(preview, findsNothing);
      await close(t);
    }, skip: DateTime.now().timeZoneOffset == Duration.zero);

    testWidgets('can keep the text as typed', (t) async {
      await app(t);
      await t.enterText(captureField, 'Read today');
      await t.pumpAndSettle();
      await tap(t, find.text('Keep as typed'));
      expect(find.text('Read dates and tags'), findsOneWidget);
      await tap(t, find.text('Add task'));
      final task = (await tasks()).single;
      expect((task.title, task.due.kind), ('Read today', 'none'));
      // The next one is read again.
      await t.enterText(captureField, 'Read today');
      await t.pumpAndSettle();
      expect(find.text('Keep as typed'), findsOneWidget);
      await close(t);
    });

    testWidgets('a tag that cannot be saved keeps the draft', (t) async {
      await db.customStatement(
        "CREATE TRIGGER fail BEFORE INSERT ON tags "
        "BEGIN SELECT RAISE(ABORT, 'injected'); END",
      );
      await app(t);
      await t.enterText(captureField, 'Paint #home');
      await tap(t, find.text('Add task'));
      expect(
        find.text('Could not save. Your draft is kept. Try again.'),
        findsOneWidget,
      );
      expect(await tasks(), isEmpty);
      await close(t);
    });
  });

  group('command palette', () {
    testWidgets('opens with Ctrl+K before anything was clicked', (t) async {
      size(t, 1100);
      await repo.createTask('Call the bank');
      await app(t);
      await ctrl(t, LogicalKeyboardKey.keyK);
      final input = find.byKey(const ValueKey('palette'));
      expect(input, findsOneWidget);
      await ctrl(t, LogicalKeyboardKey.keyK);
      expect(input, findsOneWidget);

      // A command.
      await t.enterText(input, 'go to over');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(input, findsNothing);
      expect(find.text('Nothing overdue.'), findsOneWidget);

      // A task, chosen with the arrow keys.
      await ctrl(t, LogicalKeyboardKey.keyK);
      await t.enterText(input, 'bank');
      await t.pumpAndSettle();
      expect(find.text('Add task: bank'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.byType(TaskEditor), findsOneWidget);
      await tap(t, find.byTooltip('Close editor'));

      // New text becomes a task, read like quick add.
      await ctrl(t, LogicalKeyboardKey.keyK);
      await t.enterText(input, 'Buy soap today');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      final added = (await tasks()).singleWhere((x) => x.title == 'Buy soap');
      expect(added.due.date, isNotNull);
      await close(t);
    });

    testWidgets('adding a task leaves a half-typed draft and its date alone', (
      t,
    ) async {
      size(t, 1100);
      await app(t);
      await t.enterText(captureField, 'A long half typed draft');
      await tap(t, find.text('Due date'));
      await tap(t, find.text('Tomorrow').last);
      await ctrl(t, LogicalKeyboardKey.keyK);
      final input = find.byKey(const ValueKey('palette'));
      await t.enterText(input, 'zzz other !low');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      final added = (await tasks()).single;
      expect((added.title, added.due.kind), ('zzz other', 'none'));
      expect(added.priority, TaskPriority.low);
      expect(find.text('A long half typed draft'), findsOneWidget);
      await tap(t, find.text('Add task'));
      final draft = (await tasks()).singleWhere((x) => x.id != added.id);
      expect(draft.title, 'A long half typed draft');
      expect(draft.due.date.toString(), '${day(1)}');
      await close(t);
    });

    testWidgets('scrolls to the chosen row and fits large text', (t) async {
      size(t, 390, 600);
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await app(t);
      await tap(t, find.byTooltip('Search and commands (Ctrl+K)'));
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pumpAndSettle();
      expect(find.text('Back up data').hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
      await close(t);
    });
  });

  group('editor', () {
    testWidgets('is a side sheet on a wide window and asks only when changed', (
      t,
    ) async {
      size(t, 1100);
      await repo.createTask('Read');
      await app(t);
      await tap(t, find.text('Read'));
      expect(t.getSize(find.byType(TaskEditor)).width, 560);
      expect(find.text('DoUrStuff').hitTestable(), findsNothing);
      // Outside the sheet, nothing changed: closes at once.
      await t.tapAt(const Offset(100, 500));
      await t.pumpAndSettle();
      expect(find.byType(TaskEditor), findsNothing);

      await tap(t, find.text('Read'));
      await t.enterText(field('Title'), 'Read more');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.text('Discard this draft?'), findsOneWidget);
      await tap(t, find.text('Cancel'));
      await tap(t, find.text('Save task'));
      expect((await tasks()).single.title, 'Read more');
      expect(find.byType(TaskEditor), findsNothing);
      await close(t);
    });

    testWidgets('steps are reordered by dragging and with the buttons', (
      t,
    ) async {
      size(t, 800, 1400);
      final task = await repo.saveTask(
        TaskDraft(
          title: 'Trip',
          milestones: [
            for (final s in ['A', 'B', 'C']) Milestone(title: s),
          ],
        ),
      );
      await app(t);
      await tap(t, find.text('Trip'));
      expect(find.text('3 milestones'), findsOneWidget);
      await tap(t, find.text('More details'));
      final grip = find.byKey(const ValueKey('drag-milestone-1'));
      await t.ensureVisible(find.byKey(const ValueKey('drag-milestone-3')));
      await t.pumpAndSettle();
      final gesture = await t.startGesture(t.getCenter(grip));
      await t.pump(const Duration(milliseconds: 200));
      final distance =
          t.getCenter(find.byKey(const ValueKey('drag-milestone-3'))).dy -
          t.getCenter(grip).dy;
      for (var step = 0; step < 12; step++) {
        await gesture.moveBy(Offset(0, distance / 10));
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.pump(const Duration(milliseconds: 500));
      await gesture.up();
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('Move milestone 2 up'));
      await tap(t, find.byTooltip('Remove milestone 2'));
      await tap(t, find.text('Save task'));
      final saved = (await tasks()).singleWhere((x) => x.id == task.id);
      expect(saved.milestones.map((m) => m.title), ['C', 'A']);
      await close(t);
    });

    testWidgets('shows the next dates of the rule as entered', (t) async {
      size(t, 800, 1200);
      await daily();
      await app(t);
      await tap(t, find.text('Water plants'));
      expect(find.textContaining('Then '), findsOneWidget);
      await tap(t, find.text('See next dates'));
      expect(find.text('Next dates'), findsOneWidget);
      await tap(t, find.text('Show 10 more'));
      expect(t.takeException(), isNull);
      await tap(t, find.text('Close'));
      await close(t);
    });
  });

  group('looks', () {
    for (final (name, theme) in [
      for (final accent in AppAccent.values) ...[
        ('dark ${accent.name}', buildDarkTheme(accent: accent)),
        ('light ${accent.name}', buildLightTheme(accent: accent)),
      ],
    ]) {
      for (final width in [390.0, 800.0, 1100.0]) {
        testWidgets('$name at ${width.toInt()}: contrast, labels, large text', (
          t,
        ) async {
          final semantics = t.ensureSemantics();
          size(t, width, 1400);
          final tag = await repo.saveTag('Home');
          final task = await repo.saveTask(
            TaskDraft(
              title: 'Late',
              due: Due.date(day(-1)),
              priority: TaskPriority.high,
              tagIds: [tag],
              repeat: RecurrenceRule(frequency: RecurrenceFrequency.weekly),
              milestones: [const Milestone(title: 'Step')],
            ),
          );
          for (final (title, priority, status) in [
            ('Medium', TaskPriority.medium, TaskStatus.inProgress),
            ('Low', TaskPriority.low, TaskStatus.completed),
          ]) {
            await repo.saveTask(
              TaskDraft(title: title, priority: priority, status: status),
            );
          }
          final screens = <String, Widget>{
            'home': TaskHome(repository: repo),
            'editor': TaskEditor(repository: repo, task: task),
            'filters': QueryEditor(
              query: TaskQuery(tags: {tag}, statuses: {TaskStatus.todo}),
              tags: [Tag(tag, 'Home')],
            ),
          };
          for (final MapEntry(key: screen, value: child) in screens.entries) {
            for (final scale in [1.0, 2.0]) {
              await t.pumpWidget(
                MaterialApp(
                  key: ValueKey('$screen $scale'),
                  theme: theme,
                  home: Builder(
                    builder: (context) => MediaQuery(
                      data: MediaQuery.of(context)
                          .copyWith(textScaler: TextScaler.linear(scale)),
                      child: child,
                    ),
                  ),
                ),
              );
              await t.pumpAndSettle();
              if (screen == 'editor') {
                await t.scrollUntilVisible(
                  find.text('More details'),
                  200,
                  scrollable: find.byType(Scrollable).first,
                );
                await tap(t, find.text('More details'));
              }
              expect(t.takeException(), isNull, reason: '$screen $scale');
              await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
              await expectLater(t, meetsGuideline(textContrastGuideline));
            }
          }
          semantics.dispose();
          await close(t);
        });
      }
    }

    testWidgets('follows the device until a theme is chosen, and keeps it', (
      t,
    ) async {
      final appearance = Appearance(DeviceSettings(db));
      await appearance.load();
      t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
      size(t, 1100);
      await app(t, appearance: appearance);
      Brightness shown() =>
          Theme.of(t.element(find.byType(TaskHome))).brightness;
      expect(shown(), Brightness.dark);
      t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await t.pumpAndSettle();
      expect(shown(), Brightness.light);
      await tap(t, find.text('Appearance'));
      await tap(t, find.text('Dark'));
      await tap(t, find.text('Teal'));
      expect(shown(), Brightness.dark);
      await tap(t, find.text('Close'));
      final reopened = Appearance(DeviceSettings(db));
      await reopened.load();
      expect(
        (reopened.mode, reopened.accent),
        (ThemeMode.dark, AppAccent.teal),
      );
      // Not a synced change.
      final outbox = await db.customSelect('SELECT * FROM outbox').get();
      expect(outbox, isEmpty);
      await close(t);
    });

    test('an unknown stored theme keeps the default', () async {
      final settings = DeviceSettings(db);
      await settings.write('theme_mode', 'sepia');
      await settings.write('theme_accent', 7);
      final appearance = Appearance(settings);
      await appearance.load();
      expect(appearance.mode, ThemeMode.system);
      expect(appearance.accent, AppAccent.indigo);
    });
  });

  group('row gestures', () {
    testWidgets('swiping completes or moves a task, with undo', (t) async {
      await repo.saveTask(TaskDraft(title: 'Swipe me', due: Due.date(day(0))));
      await app(t);
      final row = find.text('Swipe me');
      await t.ensureVisible(row);
      await t.drag(row, const Offset(500, 0));
      await t.pumpAndSettle();
      expect((await tasks()).single.status, TaskStatus.completed);
      expect(row, findsOneWidget);
      await tap(t, find.text('Undo'));
      expect((await tasks()).single.status, TaskStatus.todo);
      await t.drag(row, const Offset(-500, 0));
      await t.pumpAndSettle();
      expect(find.text('Move to date'), findsWidgets);
      await tap(t, find.text('Tomorrow').last);
      expect((await tasks()).single.due.date.toString(), '${day(1)}');
      await tap(t, find.text('Undo'));
      expect((await tasks()).single.due.date.toString(), '${day(0)}');
      await close(t);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('there is no swipe on Windows; the menu does the same', (
      t,
    ) async {
      await repo.saveTask(TaskDraft(title: 'Row'));
      await app(t);
      expect(find.byType(Dismissible), findsNothing);
      await menu(t, 'Move to date…');
      await tap(t, find.text('Today').last);
      expect((await tasks()).single.due.date.toString(), '${day(0)}');
      await close(t);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('completing animates, and not when motion is reduced', (
      t,
    ) async {
      for (final reduced in [false, true]) {
        t.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduced);
        await repo.createTask('Task $reduced');
        await app(t);
        await t.ensureVisible(find.text('Task $reduced'));
        await t.tap(find.bySemanticsLabel('Complete Task $reduced'));
        var grew = false;
        for (var frame = 0; frame < 30; frame++) {
          await t.pump(const Duration(milliseconds: 20));
          grew |= t
              .widgetList<ScaleTransition>(
                find.ancestor(
                  of: find.byType(Checkbox),
                  matching: find.byType(ScaleTransition),
                ),
              )
              .any((s) => s.scale.value > 1);
        }
        expect(grew, !reduced);
        await t.pumpAndSettle();
        await close(t);
      }
      t.platformDispatcher.clearAccessibilityFeaturesTestValue();
    });
  });

  group('repeating tasks', () {
    testWidgets('skip can be undone, with its snooze', (t) async {
      final task = await daily();
      final until = DateTime.now().toUtc().add(const Duration(hours: 5));
      await repo.snoozeTask(task.id, until);
      await app(t);
      await menu(t, 'Skip this occurrence');
      expect(await tasks(), hasLength(2));
      await tap(t, find.text('Undo'));
      final now = (await tasks()).single;
      expect(now.id, task.id);
      expect(now.status, TaskStatus.todo);
      expect(now.recurrence!.isHead, isTrue);
      expect(
        now.snoozedUntil!.millisecondsSinceEpoch,
        until.millisecondsSinceEpoch,
      );
      await close(t);
    });

    testWidgets('delete one occurrence: the next stays; undo takes it back', (
      t,
    ) async {
      final task = await daily();
      await app(t);
      await menu(t, 'Delete task');
      await tap(t, find.text('Delete only this occurrence'));
      final next = (await tasks()).single;
      expect(next.due.date.toString(), '${day(1)}');
      await tap(t, find.text('Undo'));
      final back = (await tasks()).single;
      expect((back.id, back.status), (task.id, TaskStatus.todo));
      await close(t);
    });

    testWidgets('delete and stop repeating: nothing follows until undo', (
      t,
    ) async {
      final task = await daily();
      await app(t);
      await menu(t, 'Delete task');
      await tap(t, find.text('Delete this and stop repeating'));
      expect(await tasks(), isEmpty);
      await tap(t, find.text('Undo'));
      final back = (await tasks()).single;
      expect(back.id, task.id);
      expect(back.recurrence!.isHead, isTrue);
      await menu(t, 'Delete task');
      await tap(t, find.text('Cancel'));
      expect(await tasks(), hasLength(1));
      await close(t);
    });

    testWidgets('the last occurrence does not promise another', (t) async {
      for (final delete in [false, true]) {
        await repo.saveTask(
          TaskDraft(
            title: 'Once',
            due: Due.date(day(0)),
            repeat: RecurrenceRule(
              frequency: RecurrenceFrequency.daily,
              count: 1,
            ),
          ),
        );
        await app(t);
        if (delete) {
          await menu(t, 'Delete task');
          await tap(t, find.text('Delete only this occurrence'));
          expect(
            find.text('Occurrence deleted. It was the last one.'),
            findsOneWidget,
          );
        } else {
          await menu(t, 'Skip this occurrence');
          expect(
            find.text('Occurrence skipped. It was the last one.'),
            findsOneWidget,
          );
          await repo.deleteTasks([(await tasks()).single.id]);
        }
        expect(await tasks(), isEmpty);
        await close(t);
      }
    });

    testWidgets('skipping an earlier occurrence adds nothing', (t) async {
      final first = await daily();
      await repo.setCompleted(first.id, completed: true);
      final next = (await tasks()).singleWhere((x) => x.id != first.id);
      await repo.saveTask(TaskDraft.from(next)..title = 'Edited', base: next);
      await repo.setCompleted(first.id, completed: false);
      await app(t);
      await menu(t, 'Skip this occurrence');
      expect(find.text('Occurrence skipped.'), findsOneWidget);
      expect(await tasks(), hasLength(2));
      await close(t);
    });

    testWidgets('an undo does not outlive its profile', (t) async {
      await daily();
      Widget home(String key) => MaterialApp(
        home: TaskHome(key: ValueKey(key), repository: repo),
      );
      await t.pumpWidget(home('one'));
      await t.pumpAndSettle();
      await menu(t, 'Skip this occurrence');
      expect(find.text('Undo'), findsOneWidget);
      // A second message still waits for the first to leave.
      await t.ensureVisible(find.byType(Checkbox).last);
      await t.tap(find.byType(Checkbox).last);
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 1));
      }
      await t.pumpWidget(home('two'));
      await t.pumpAndSettle();
      expect(find.text('Undo'), findsNothing);
      await close(t);
    });

    testWidgets('the row lists later dates and says when the rule ends', (
      t,
    ) async {
      await repo.saveTask(
        TaskDraft(
          title: 'Course',
          due: Due.date(CivilDate(2027, 1, 4)),
          repeat: RecurrenceRule(
            frequency: RecurrenceFrequency.weekly,
            count: 3,
          ),
        ),
      );
      await app(t);
      await menu(t, 'See next dates');
      expect(find.text('Monday, January 11, 2027'), findsOneWidget);
      expect(find.text('Monday, January 18, 2027'), findsOneWidget);
      expect(find.text('The repeat ends there.'), findsOneWidget);
      expect(find.text('Show 10 more'), findsNothing);
      await tap(t, find.text('Close'));
      await close(t);
    });

    testWidgets('moving one occurrence leaves the schedule alone', (t) async {
      await daily();
      await app(t);
      await menu(t, 'Move to date…');
      expect(find.textContaining('Only this occurrence moves'), findsOneWidget);
      await tap(t, find.textContaining('In a week'));
      final task = (await tasks()).single;
      expect(task.due.date.toString(), '${day(7)}');
      expect(task.recurrence!.schedule.start.toString(), '${day(0)}');
      await close(t);
    });
  });

  group('requests from outside', () {
    testWidgets('a notification opens its task, also one that came early', (
      t,
    ) async {
      final task = await repo.saveTask(TaskDraft(title: 'From reminder'));
      final requests = AppRequests()..add(TaskRequest(task.id));
      await app(t, requests: requests);
      expect(find.byType(TaskEditor), findsOneWidget);
      expect(field('Title'), findsOneWidget);
      await tap(t, find.byTooltip('Close editor'));
      requests.add(const TaskRequest('00000000-0000-4000-8000-000000000000'));
      await t.pumpAndSettle();
      expect(find.text('That task is no longer here.'), findsOneWidget);
      await close(t);
    });

    testWidgets('its button snoozes an open task and leaves a closed one', (
      t,
    ) async {
      final task = await repo.saveTask(TaskDraft(title: 'Snooze me'));
      final requests = AppRequests();
      await app(t, requests: requests);
      final request = TaskRequest(task.id, snooze: const Duration(hours: 1));
      requests.add(request);
      await t.pumpAndSettle();
      final until = (await tasks()).single.snoozedUntil!;
      expect(
        until.difference(DateTime.now()).inMinutes,
        inInclusiveRange(58, 60),
      );
      expect(find.byType(TaskEditor), findsNothing);
      await repo.setCompleted(task.id, completed: true);
      await t.pumpAndSettle();
      requests.add(request);
      await t.pumpAndSettle();
      expect(find.text('That task is already closed.'), findsOneWidget);
      expect((await tasks()).single.snoozedUntil, isNull);
      await close(t);
    });

    testWidgets('the sidebar claims no sync that has not happened', (t) async {
      t.view.physicalSize = const Size(1100, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final unsent = ValueNotifier<int?>(null);
      addTearDown(unsent.dispose);
      Widget home({required bool inAccount}) => MaterialApp(
        home: TaskHome(repository: repo, inAccount: inAccount, unsent: unsent),
      );
      await t.pumpWidget(home(inAccount: true));
      await t.pumpAndSettle();
      expect(find.text('Saved on this device'), findsOneWidget);
      for (final (count, end) in [
        (1, '1 change not synced yet'),
        (2, '2 changes not synced yet'),
        (0, 'Nothing waiting to sync'),
      ]) {
        unsent.value = count;
        await t.pump();
        expect(find.text('Saved on this device · $end'), findsOneWidget);
      }
      await t.pumpWidget(home(inAccount: false));
      await t.pumpAndSettle();
      expect(find.text('Local only · No account needed'), findsOneWidget);
      await close(t);
    });

    testWidgets('waits while another profile may still open', (t) async {
      final requests = AppRequests()
        ..add(const TaskRequest('00000000-0000-4000-8000-000000000000'));
      Widget home(bool changing) => MaterialApp(
        home: TaskHome(
          repository: repo,
          requests: requests,
          profileChanging: changing,
        ),
      );
      await t.pumpWidget(home(true));
      await t.pumpAndSettle();
      expect(requests.next, isNotNull);
      await t.pumpWidget(home(false));
      await t.pumpAndSettle();
      expect(requests.next, isNull);
      expect(find.text('That task is no longer here.'), findsOneWidget);
      await close(t);
    });

    testWidgets('shared text is reviewed, not saved by itself', (t) async {
      final requests = AppRequests();
      await app(t, requests: requests);
      requests.add(
        const SharedText('https://example.com/a', subject: 'Read tomorrow'),
      );
      await t.pumpAndSettle();
      expect(await tasks(), isEmpty);
      await tap(t, find.byTooltip('Close editor'));
      expect(find.text('Discard this draft?'), findsOneWidget);
      await tap(t, find.text('Cancel'));
      await tap(t, find.text('Save task'));
      final task = (await tasks()).single;
      expect(task.title, 'Read tomorrow');
      expect(task.due.kind, 'none');
      expect(task.description, 'https://example.com/a');
      await close(t);
    });
  });

  group('calendar', () {
    Future<void> calendar(
      WidgetTester t,
      String mode, {
      double width = 1100,
    }) async {
      await app(t);
      if (width < 1000) {
        await tap(t, find.byTooltip('Open navigation menu'));
      }
      await tap(t, find.widgetWithText(ListTile, 'Calendar'));
      await tap(t, find.text(mode));
    }

    testWidgets('adds a task on a chosen day', (t) async {
      size(t, 1100, 1400);
      await calendar(t, 'Month');
      final now = DateTime.now();
      final target = CivilDate(now.year, now.month, now.day == 15 ? 16 : 15);
      await tap(t, find.byKey(ValueKey('day-$target')));
      final l10n = MaterialLocalizations.of(
        t.element(find.byType(CalendarView)),
      );
      final name = l10n.formatMediumDate(
        DateTime(target.year, target.month, target.day),
      );
      await tap(t, find.byTooltip('Add a task on $name'));
      expect(t.widget<TextField>(captureField).focusNode!.hasFocus, isTrue);
      await t.enterText(captureField, 'On that day');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect((await tasks()).single.due.date.toString(), '$target');
      await close(t);
    });

    for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
      testWidgets('dragging moves a task to another day', (t) async {
        size(t, 1100, 1600);
        final now = DateTime.now();
        final from = CivilDate(now.year, now.month, 10);
        final to = CivilDate(now.year, now.month, 20);
        await repo.saveTask(TaskDraft(title: 'Drag me', due: Due.date(from)));
        await calendar(t, 'Month');
        await tap(t, find.byKey(ValueKey('day-$from')));
        final gesture = await t.startGesture(
          t.getCenter(find.text('Drag me').last),
          kind: platform == TargetPlatform.windows
              ? PointerDeviceKind.mouse
              : PointerDeviceKind.touch,
        );
        await t.pump(const Duration(milliseconds: 700));
        await gesture.moveBy(const Offset(0, -30));
        await t.pump();
        await gesture.moveTo(t.getCenter(find.byKey(ValueKey('day-$to'))));
        await t.pump();
        await gesture.up();
        await t.pumpAndSettle();
        expect((await tasks()).single.due.date.toString(), '$to');
        await tap(t, find.text('Undo'));
        expect((await tasks()).single.due.date.toString(), '$from');
        await close(t);
      }, variant: TargetPlatformVariant.only(platform));
    }

    testWidgets('a finger scrolls on Windows and drags after a long press', (
      t,
    ) async {
      size(t, 1100, 1600);
      final now = DateTime.now();
      final from = CivilDate(now.year, now.month, 10);
      final to = CivilDate(now.year, now.month, 20);
      await repo.saveTask(TaskDraft(title: 'Drag me', due: Due.date(from)));
      await calendar(t, 'Month');
      await tap(t, find.byKey(ValueKey('day-$from')));
      for (final (hold, expected) in [
        (const Duration(milliseconds: 20), from),
        (const Duration(milliseconds: 700), to),
      ]) {
        final gesture = await t.startGesture(
          t.getCenter(find.text('Drag me').last),
        );
        await t.pump(hold);
        await gesture.moveTo(t.getCenter(find.byKey(ValueKey('day-$to'))));
        await t.pump();
        await gesture.up();
        await t.pumpAndSettle();
        expect((await tasks()).single.due.date.toString(), '$expected');
      }
      await close(t);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    for (final width in [390.0, 1100.0]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('week view at ${width.toInt()} and $scale', (t) async {
          size(t, width, 1400);
          t.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          await repo.saveTask(TaskDraft(title: 'Now', due: Due.date(day(0))));
          await daily();
          await app(t);
          if (width < 1000 || scale > 1.5) {
            await tap(t, find.byTooltip('Open navigation menu'));
          }
          await tap(t, find.widgetWithText(ListTile, 'Calendar'));
          await tap(t, find.text('Week'));
          await t.scrollUntilVisible(
            find.text('Now'),
            200,
            scrollable: find.byType(Scrollable).last,
          );
          expect(t.takeException(), isNull);
          await t.scrollUntilVisible(
            find.byTooltip('Next week'),
            -200,
            scrollable: find.byType(Scrollable).last,
          );
          await tap(t, find.byTooltip('Next week'));
          expect(find.text('Now'), findsNothing);
          expect(find.textContaining('Water plants'), findsWidgets);
          await tap(t, find.text('This week'));
          expect(t.takeException(), isNull);
          await close(t);
        });
      }
    }
  });

  group('backup dialog', () {
    Future<String> file() async => BackupCodec.encode(
      await repo.readWorkspace(),
      exportId: 'test',
      exportedAt: DateTime.now(),
    );
    Future<void> open(WidgetTester t, {String? text, BackupSaver? saver}) =>
        t.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(),
            home: Scaffold(
              body: BackupDialog(
                repository: repo,
                reader: () async => text,
                saver: saver,
              ),
            ),
          ),
        );

    testWidgets('asks what to do with different items and confirms replace', (
      t,
    ) async {
      size(t, 800, 1200);
      final task = await repo.saveTask(TaskDraft(title: 'Original'));
      final text = await file();
      await repo.saveTask(TaskDraft(title: 'Changed'), base: task);
      await open(t, text: text);
      await tap(t, find.text('Choose backup file'));
      expect(find.text('Nothing is missing here.'), findsOneWidget);
      // Keeping mine has nothing to do.
      expect(find.text('Add 0 items'), findsNothing);
      await tap(t, find.text("Use the backup's version"));
      await tap(t, find.text('Replace 1'));
      await tap(t, find.text('Cancel'));
      expect((await tasks()).single.title, 'Changed');
      await tap(t, find.text('Replace 1'));
      await tap(t, find.text('Replace'));
      expect((await tasks()).single.title, 'Original');
      expect(find.textContaining('Replaced 1 item.'), findsOneWidget);
      await close(t);
    });

    testWidgets('keep both adds a copy', (t) async {
      size(t, 800, 1200);
      final task = await repo.saveTask(TaskDraft(title: 'Original'));
      final text = await file();
      await repo.saveTask(TaskDraft(title: 'Changed'), base: task);
      await open(t, text: text);
      await tap(t, find.text('Choose backup file'));
      await tap(t, find.text('Keep both'));
      await tap(t, find.text('Add 1 item'));
      expect(find.textContaining('Added 1 copy.'), findsOneWidget);
      expect(await tasks(), hasLength(2));
      await close(t);
    });

    testWidgets('saves where the user chooses; cancelling says nothing', (
      t,
    ) async {
      size(t, 800, 1200);
      var answer = Completer<String?>();
      await open(t, saver: (_) => answer.future);
      expect(find.text('Save backup file'), findsNothing);
      await tap(t, find.text('Choose where to save'));
      answer.complete(null);
      await t.pumpAndSettle();
      expect(find.textContaining('Backup saved'), findsNothing);
      answer = Completer();
      await tap(t, find.text('Choose where to save'));
      answer.complete('mine.json');
      await t.pumpAndSettle();
      expect(find.textContaining('Backup saved'), findsOneWidget);
      expect(find.text('mine.json'), findsOneWidget);
      await close(t);
    });
  });
}
