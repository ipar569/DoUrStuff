// Render actual Flutter widgets with synthetic SQLite data; no native-device claim.
// Run: flutter test tool/render_preview.dart
// Every screen, theme and width goes to build/previews. Those the
// documentation shows (_kept) are also written to docs/screenshots.
// Set FLUTTER_ROOT if the SDK is not in the local .tools/flutter directory.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dourstuff/app/app.dart';
import 'package:dourstuff/app/query_editor.dart';
import 'package:dourstuff/app/task_editor.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/domain/task.dart';
import 'package:dourstuff/domain/query.dart';
import 'package:dourstuff/data/local/task_repository.dart';

const _kept = {
  'ui-home-dark-1100',
  'ui-home-light-1100',
  'ui-home-light-390',
  'ui-editor-dark-1100',
  'ui-editor-light-800',
  'ui-filters-dark-390',
  'ui-week-light-1100',
  'ui-week-dark-390',
};

enum _Screen { home, editor, filters, week }

void main() {
  setUpAll(() async {
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '.tools/flutter';
    for (final (family, file) in [
      ('PreviewRoboto', 'roboto-regular.ttf'),
      ('MaterialIcons', 'materialicons-regular.otf'),
    ]) {
      final bytes = File('$sdk/bin/cache/artifacts/material_fonts/$file')
          .readAsBytesSync();
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
  });

  for (final screen in _Screen.values) {
    for (final light in [false, true]) {
      for (final size in [
        const Size(390, 844),
        const Size(800, 1200),
        const Size(1100, 900),
      ]) {
        final name =
            'ui-${screen.name}-${light ? 'light' : 'dark'}-${size.width.toInt()}';
        testWidgets('render $name', (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final db = AppDatabase(NativeDatabase.memory());
          await db.initializeProfile('guest');
          addTearDown(db.close);
          final repository = LocalTaskRepository(db);
          await _seed(repository);

          // Real shadows instead of the test binding's solid outlines.
          debugDisableShadows = false;
          final boundaryKey = GlobalKey();
          final theme = light ? buildLightTheme() : buildDarkTheme();
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundaryKey,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: theme.copyWith(
                  textTheme: theme.textTheme.apply(fontFamily: 'PreviewRoboto'),
                ),
                home: TaskHome(repository: repository),
              ),
            ),
          );
          await tester.pumpAndSettle();
          Future<void> tap(Finder finder) async {
            await tester.tap(finder);
            await tester.pumpAndSettle();
          }

          switch (screen) {
            case _Screen.home:
              await tester.enterText(
                find.byKey(const ValueKey('capture')),
                'Pay rent tomorrow #home !high',
              );
            case _Screen.editor:
              final row = find.text('Plan meals for the week');
              await tester.ensureVisible(row);
              await tester.pumpAndSettle();
              await tap(row);
              expect(find.byType(TaskEditor), findsOneWidget);
            case _Screen.filters:
              final filters = find.text('Filters & sort');
              await tester.ensureVisible(filters);
              await tester.pumpAndSettle();
              await tap(filters);
              expect(find.byType(QueryEditor), findsOneWidget);
            case _Screen.week:
              if (size.width < 1000) {
                await tap(find.byTooltip('Open navigation menu'));
              }
              await tap(find.widgetWithText(ListTile, 'Calendar'));
              await tap(find.text('Week'));
          }
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.runAsync(() async {
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            for (final folder in [
              'build/previews',
              if (_kept.contains(name)) 'docs/screenshots',
            ]) {
              final file = File('$folder/$name.png');
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes!.buffer.asUint8List());
            }
            image.dispose();
          });
          await tester.pumpWidget(const SizedBox());
          await tester.pumpAndSettle();
          debugDisableShadows = true;
        });
      }
    }
  }
}

Future<void> _seed(LocalTaskRepository repository) async {
  final now = DateTime.now();
  Due day(int offset) =>
      Due.date(CivilDate.of(DateTime(now.year, now.month, now.day + offset)));
  final home = await repository.saveTag('Home');
  final learning = await repository.saveTag('Learning');
  for (final draft in [
    TaskDraft(
      title: 'Plan meals for the week',
      description: 'Choose three easy recipes and write a shopping list.',
      priority: TaskPriority.high,
      due: day(0),
      estimateMinutes: 30,
      tagIds: [home],
      repeat: RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      milestones: [
        const Milestone(title: 'Choose recipes'),
        const Milestone(title: 'Shopping list'),
      ],
    ),
    TaskDraft(title: 'Return library books', due: day(-2)),
    TaskDraft(
      title: 'Read a chapter',
      priority: TaskPriority.medium,
      due: day(1),
      estimateMinutes: 20,
      tagIds: [learning],
      status: TaskStatus.inProgress,
    ),
    TaskDraft(
      title: 'Water the plants',
      tagIds: [home],
      status: TaskStatus.completed,
    ),
    TaskDraft(
      title: 'Take a walk outside',
      priority: TaskPriority.low,
      estimateMinutes: 30,
    ),
  ]) {
    await repository.saveTask(draft);
  }
  await repository.saveView('Home & everyday', TaskQuery(tags: {home}));
  await repository.saveView('Small steps', TaskQuery(sort: TaskSort.duration));
}
