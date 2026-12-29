# Calendar v1

Track L4 of the [re-plan](../proposals/2026-12-20-replan.md). The calendar
is a read view over tasks already on the device. It stores nothing and adds
no schema, journal command or backup field.

## What it shows

**Calendar** in the navigation replaces the task list with three views:

- **Agenda**: open tasks due before today under **Overdue**, then each day
  from today that has something due. Today is always listed. It covers 30
  days and grows by 30 on request, up to 360.
- **Week**: seven columns on a wide window, a list of days on a narrow one or
  with large text.
- **Month**: a grid of the month, with the first day of the week taken from
  the device locale. A day shows its titles when there is room and a count
  otherwise. Selecting a day lists it below the grid.

A task is placed on its due day. A timed due value is placed on its day in
the device's time zone, like the Today and Upcoming views. Tasks without a
due value do not appear. Completed and cancelled tasks stay on their day.
The agenda's **Overdue** section holds days before today only: a timed task
due earlier today stays under today, although the task list counts it as
overdue. A day's count in the month grid includes the lines for later
occurrences.
The search, filter and saved-view tools belong to the task list and are
hidden here; the calendar always shows every dated task.

Rows are the ordinary task rows, so completing, opening, snoozing, skipping
and deleting work as in the list. **Add a task on** a day puts the cursor in
quick capture with that day chosen. Dragging an open task to another day
changes its due day and keeps its time and zone; **Move to date** in the task
menu does the same. The seven columns have no task menu: open the task there to
change its date. A mouse drags at once; a finger drags after a long press.
Both ways can be undone.

## Future occurrences of repeating tasks

Only the current occurrence of a repeating task exists as a task
([recurrence v1](recurrence-v1.md)). `CalendarProjection` computes the later
ones from the stored rule for the range on screen and shows each as a
**Repeats · not created yet** line. Such a line:

- is not a task: it cannot be completed, edited or deleted, has no
  reminders, and opens the current occurrence when selected;
- is computed only from an open current occurrence of a running series, and
  starts after that occurrence's place in the series, even if its due date
  was moved;
- stops where the rule stops (count or end date);
- for a timed series keeps the wall time in the series' zone across DST
  changes, then is placed on its day in the device zone;
- uses the rule's dates, so it ignores what will only be known later, such
  as an occurrence the user moves or skips;
- can fall on a past day when the current occurrence is overdue, because
  the occurrences after it have not been created.

At most 5,000 slots per series are examined for one range. A daily series
is therefore not projected more than about 13 years past its current
occurrence. A series whose zone this build does not know is not projected.

## Not implemented

- Time-block scheduling (excluded from v1), and dragging a later occurrence
  that is not a task yet.
- Caching: the range on screen is recomputed on every rebuild, and a
  series far from its current occurrence is walked slot by slot. The 24-hour
  time on a later-occurrence line is not localised.
- An injectable clock: the view reads the device clock, as the rest of the
  home screen does.
- Installed-device checks. Evidence is unit tests, widget tests and
  [renders](../screenshots/calendar-month-1100.png) of the real widgets.
