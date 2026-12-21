// Render the calendar's agenda and month views with synthetic SQLite data;
// no native-device claim. Dates are relative to the day of the run.
// Run: flutter test tool/render_calendar.dart
// Set FLUTTER_ROOT if the SDK is not in the local .tools/flutter directory.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:dourstuff/app/app.dart';
import 'package:dourstuff/data/local/database.dart' show AppDatabase;
import 'package:dourstuff/data/local/task_repository.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final size in [const Size(1100, 1000), const Size(390, 844)]) {
    for (final month in [false, true]) {
      final name =
          'calendar-${month ? 'month' : 'agenda'}-${size.width.toInt()}';
      testWidgets('render $name', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final sdk = Platform.environment['FLUTTER_ROOT'] ?? '.tools/flutter';
        for (final (family, file) in [
          ('PreviewRoboto', 'roboto-regular.ttf'),
          ('MaterialIcons', 'materialicons-regular.otf'),
        ]) {
          final loader = FontLoader(family)
            ..addFont(
              Future.value(
                ByteData.sublistView(
                  File('$sdk/bin/cache/artifacts/material_fonts/$file')
                      .readAsBytesSync(),
                ),
              ),
            );
          await loader.load();
        }
        final db = AppDatabase(NativeDatabase.memory());
        await db.initializeProfile('guest');
        addTearDown(db.close);
        final repository = LocalTaskRepository(db);
        final now = DateTime.now();
        Due day(int offset) => Due.date(
          CivilDate.of(DateTime(now.year, now.month, now.day + offset)),
        );
        await repository.saveTask(
          TaskDraft(
            title: 'Plan meals for the week',
            priority: TaskPriority.high,
            due: day(0),
            repeat: RecurrenceRule(frequency: RecurrenceFrequency.weekly),
          ),
        );
        await repository.saveTask(
          TaskDraft(title: 'Return library books', due: day(-2)),
        );
        await repository.saveTask(
          TaskDraft(
            title: 'Water the plants',
            due: day(1),
            repeat: RecurrenceRule(
              frequency: RecurrenceFrequency.daily,
              interval: 3,
            ),
          ),
        );
        await repository.saveTask(
          TaskDraft(
            title: 'Book the dentist',
            priority: TaskPriority.medium,
            due: day(4),
          ),
        );
        await repository.saveTask(
          TaskDraft(
            title: 'Send the birthday card',
            due: day(0),
            status: TaskStatus.completed,
          ),
        );
        await repository.saveTask(TaskDraft(title: 'Read a chapter'));
        final boundaryKey = GlobalKey();
        final theme = buildDarkTheme();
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
        if (size.width < 1000) {
          await tester.tap(find.byTooltip('Open navigation menu'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.widgetWithText(ListTile, 'Calendar'));
        await tester.pumpAndSettle();
        if (month) {
          await tester.tap(find.text('Month'));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final boundary =
              boundaryKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('docs/screenshots/$name.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      });
    }
  }
}
