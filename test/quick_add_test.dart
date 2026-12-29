import 'dart:convert';
import 'dart:io';

import 'package:dourstuff/domain/quick_add.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final fixture = jsonDecode(
    File('test/fixtures/quick-add-v1.json').readAsStringSync(),
  ) as Map<String, Object?>;
  final now = DateTime.parse(fixture['now']! as String);
  for (final c in (fixture['cases']! as List).cast<Map<String, Object?>>()) {
    test('quick add: ${c['text']}', () {
      final parsed = QuickAdd.parse(
        c['text']! as String,
        now,
        date: switch (c['chosen']) {
          final String day => CivilDate.parse(day),
          _ => null,
        },
      );
      expect(
        {
          'title': parsed.title,
          'date': parsed.date?.toString(),
          'time': parsed.time,
          'priority': parsed.priority?.name,
          'tags': parsed.tags,
        },
        {
          'title': c['title'],
          'date': c['date'],
          'time': c['time'],
          'priority': c['priority'],
          'tags': c['tags'] ?? const <String>[],
        },
      );
    });
  }

  test('text kept as typed has no details', () {
    final parsed = QuickAdd.literal(' Pay rent tomorrow #home ');
    expect(parsed.title, 'Pay rent tomorrow #home');
    expect(parsed.hasDetails, isFalse);
  });

  test('long text does not slow the parser down', () {
    final watch = Stopwatch()..start();
    QuickAdd.parse('in 3 mar 1 at 5 #a! ' * 25, now);
    expect(watch.elapsedMilliseconds, lessThan(500));
  });

  test('letters that only match case-insensitively stay in the title', () {
    final now = DateTime(2026, 12, 29, 12);
    for (final text in ['x \u017Funday', 'x 3 \u017Fep', 'x \u017Fep 3']) {
      final parsed = QuickAdd.parse(text, now);
      expect((parsed.title, parsed.date), (text, null));
    }
  });
}
