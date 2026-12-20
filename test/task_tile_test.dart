import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dourstuff/app/task_tile.dart';
import 'package:dourstuff/domain/task.dart';

void main() {
  const l10n = DefaultMaterialLocalizations();
  final now = DateTime(2026, 12, 20, 23, 30);
  String label(int y, int m, int d) =>
      friendlyDue(Due.date(CivilDate(y, m, d)), now, l10n);

  test('due labels are relative to the local calendar day', () {
    expect(label(2026, 12, 20), 'Today');
    expect(label(2026, 12, 21), 'Tomorrow');
    expect(label(2026, 12, 19), 'Yesterday');
    expect(label(2026, 12, 23), 'Wednesday');
    expect(label(2026, 12, 27), 'Dec 27');
    expect(label(2026, 10, 4), 'Oct 4');
    expect(label(2027, 1, 5), 'Jan 5, 2027');
    expect(friendlyDue(const Due.none(), now, l10n), 'No due date');
  });

  test('timed due labels append the local 24-hour time', () {
    final instant = DateTime(2026, 12, 21, 9, 5);
    expect(
      friendlyDue(
        Due.timed(instant: instant, zone: 'UTC', wallTime: '2026-12-21T09:05'),
        now,
        l10n,
      ),
      'Tomorrow 09:05',
    );
  });
}
