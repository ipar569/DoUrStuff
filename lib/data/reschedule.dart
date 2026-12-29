import '../domain/task.dart';
import 'time_policy.dart';

DateTime _utc(CivilDate d) => DateTime.utc(d.year, d.month, d.day);

/// [due] moved so that it is shown on [day]. A timed due value keeps its wall
/// time and zone; a task without one becomes due on that day.
///
/// [display] converts an instant to the zone the days are shown in (the
/// device zone by default), which can differ from the zone of the due value.
Due moveDue(Due due, CivilDate day, {DateTime Function(DateTime)? display}) {
  if (due.instant == null) return Due.date(day);
  final local = display ?? (d) => d.toLocal();
  var wall = _utc(CivilDate.parse(due.wallTime!.substring(0, 10)));
  var moved = due;
  // A clock change between the two zones can leave the first try one day off.
  for (var i = 0; i < 2; i++) {
    final shown = _utc(CivilDate.parse(moved.day(local)!));
    final days = _utc(day).difference(shown).inDays;
    if (days == 0) break;
    wall = DateTime.utc(wall.year, wall.month, wall.day + days);
    moved = TimePolicy.resolve(
      '${CivilDate.of(wall)}',
      due.wallTime!.substring(11),
      due.zone!,
    );
  }
  return moved;
}
