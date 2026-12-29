# Capture, layout and motion (B4)

Batch B4 of the [re-plan](../proposals/2026-12-20-replan.md): tracks L5, D2
and D3 and the open local items of L1 to L4. Nothing here changes the SQLite
schema, the journal commands, the account protocol or the backup format.

## Quick add

`QuickAdd` (`lib/domain/quick_add.dart`) reads the capture line. It is pure:
the same text, day and time give the same result. The shared cases are in
`test/fixtures/quick-add-v1.json`. English only.

| Written | Means |
| --- | --- |
| `today`, `tomorrow`, `friday`, `next friday`, `in 3 days`, `in 2 weeks`, `31 dec`, `dec 31 2027`, `2026-12-31` | Due date. `friday` is the first one after today; `next friday` is in the week that starts next Monday |
| `5pm`, `5:30 pm`, `17:30`, `at noon` | Due time in the device's zone. Without a date: the next time the clock shows it |
| `!high`, `!medium`, `!med`, `!low` | Priority |
| `#home`, `#home_office` | Tag. `_` can stand for a space in an existing tag's name; an unknown tag is created when the task is saved. `#42` is not a tag |

- The last date, time or priority counts; earlier ones stay in the title.
- What was read is shown under the field before saving. **Keep as typed**
  turns reading off for that line.
- A date chosen with the date button wins over a date in the text.
- Text that would leave no title is kept as typed.

## Command palette

Ctrl+K or the search button in the title bar. It runs the screen's commands,
finds tasks by title and adds the typed text as a task (read like quick add).
Arrow keys choose and Enter runs.

## Sharing into the app (Android)

`ShareActivity` accepts plain text from other apps, passes it to the running
app and finishes, so a second Flutter engine never opens the database. The
text opens a prefilled editor for review. It is never saved by itself and is
not read for dates or tags.

## Notifications

A tap opens the task. **Snooze 1 hour** snoozes it; the button opens the app,
because only the app may write its database. Requests wait until the profile
has finished opening. A task that is gone or already closed gives a message.

## Themes

Light and dark follow the device unless the user picks one in **Appearance**,
with a choice of four accent colours. The choice belongs to this installation
(`device_preferences` in the guest database); it is not synced or backed up.
Before B4 the app was always dark.

## Editor and filters

From 1000 px both open as a side sheet over the list, below that as a full
screen. Fields are grouped, **More details** says what it holds, and the save
bar stays visible. Closing asks only when something changed. A new timed task
starts in the device's zone.

## Motion and gestures

- Completing a task animates its check mark; nothing moves when the device
  asks for reduced motion.
- On Android a row swipes right to complete and left to move it to another
  date. Every gesture has a button, menu entry or editor field that does the same.
- Drag to reorder applies to a task's steps, beside the move buttons. Tasks
  have no manual order: that would need a new synced field, so it is not
  part of this batch.

## Not implemented

- Quick add in other languages, repeat rules or reminders in the text.
- Snoozing from a notification without opening the app.
- Sharing files or images; sharing on Windows.
- Installed-device checks of any of this (B5).
