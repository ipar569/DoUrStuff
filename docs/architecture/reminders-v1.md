# Reminders v1

Implemented by `lib/domain/reminder.dart` (rules), `lib/data/reminder_planner.dart`
(pure planning), `lib/data/local/task_repository.dart` (SQLite commands),
`lib/data/local/reminder_reconciler.dart` (device registrations) and
`lib/data/os_reminder_notifier.dart` (Android and Windows through
`flutter_local_notifications`). Account profiles store the same rules and
snooze through [protocol v3](account-protocol-v3.md); only the profile on
screen has its reminders registered. This narrows section 10 of the
[accepted architecture](../proposals/2026-10-03-offline-first-architecture.md)
and follows [ADR 006](../adr/006-notifications.md). No schema change: it uses
the `reminder_rules`, `snoozes`, `notification_dirty`, `device_notifications`
and `device_preferences` tables that schema v1 reserved.

## Rules

A task has up to five reminders, each relative to its due value. An undated
task cannot have one. Stored as `reminder_rules.rule_json`:

| Field | Meaning |
| --- | --- |
| `unit` | `minutes` (elapsed time before the due instant) or `days` (calendar days earlier at the same wall time) |
| `value` | Minutes 0 to 40,320 (0 is "at due time"); days 1 to 365 |
| `time` | `HH:mm` used as the time of day when the due value is date-only. `09:00` when added in the app |
| `zone` | IANA zone of `time`: the device's zone when the reminder was added. Travel does not move it |

- A timed task is its own reference: `time` and `zone` are ignored, and
  `days` keeps the task's wall time in the task's zone.
- "1 day before" and "24 hours before" differ across a daylight-saving
  change, as the labels say. A wall time skipped by a change moves forward by
  the gap; a repeated one uses the earlier instant (the rules of
  [ADR 005](../adr/005-temporal-semantics.md)).
- Two reminders of one task cannot have the same unit and value.
- A reminder whose zone the bundled zone rules do not know is never
  scheduled; saving and restoring reject it.

## Snooze

One row per task in `snoozes`: the instant, a generation and the suppression
cutoff (equal to the instant). Snoozing never changes the due value.

- Reminders of that task up to the snooze instant are replaced by one
  notification at that instant. Later reminders stay; one at the same instant
  is the same alert.
- A second snooze replaces the first. "Clear snooze" removes it.
- Completing, cancelling or skipping the task removes its snooze, and
  reopening does not bring it back. Only an open task can be snoozed, and
  only to a future time.
- Presets in the app: 10 minutes, 1 hour, tomorrow at 09:00 device time, or a
  chosen date and time. Any open task can be snoozed, with or without
  reminders.

## Commands

Each command writes its rows, outbox entries, history and notification-dirty
rows in one transaction. New journal commands: `reminder.set`,
`reminder.delete` (entity: the reminder), `snooze.set` and `snooze.clear`
(entity: `snooze:<task id>`). All carry `task_id`, so they depend on the
task's latest operation. Changing only reminders or a snooze is not a task
edit: `updated_at` stays, and an occurrence gets no override.

Repeating tasks: reminders belong to the occurrence. When completing or
skipping creates the next occurrence, it gets copies of the closed
occurrence's reminders with IDs derived from the occurrence ID (UUIDv5,
`reminder:<n>`), so two devices generating the same occurrence agree. An
occurrence that an undo withdrew and a later completion brings back gets
the copies again, replacing the ones it had. The
"this occurrence or future" question is not asked for a reminder change.

## Planning and registration

`ReminderPlanner.plan` computes the wanted notifications from open tasks and
the clock: future reminder and snooze instants, soonest first, the nearest 48
within 30 days (ADR 006). When more exist the status says through when
reminders are covered. Nothing is reserved for snoozes; they compete by time
like any reminder.

`ReminderReconciler.reconcile` makes the OS match the plan:

1. Off for this installation (the default): remove everything registered.
2. Read tasks and plan. The dirty markers that commands write are cleared
   here; nothing reads them yet, because a run starts on every committed
   change while the app is open and always compares the whole plan.
3. For each row of `device_notifications`: keep it if the plan still wants
   exactly that notification (same instant, title and body). Otherwise remove
   it from the OS first, then forget it. A notification that was already
   shown stays while its task is open; when the task is completed, cancelled
   or deleted it is removed from the notification area.
4. For each wanted notification without a row: write the row as `pending`,
   register it with the OS, then mark it `registered`. A notification due
   within two seconds is registered for two seconds ahead, because the OS
   refuses a time that has passed. A `pending` row left
   by a crash is removed and registered again by the next run.

OS calls are never inside a SQLite transaction. A failed OS call never fails
a task save: it is reported in the reminder status and tried again on the
next run. Runs happen when the app starts, when it returns to the
foreground, and after every committed change while it is open.

The notification shows the task title and its due date or time. Its payload
is the task ID only. On Android each notification asks for private
lock-screen visibility, so the title is hidden where the user hides sensitive
content. On Windows the title appears wherever the user's notification
settings show toasts, which can include the lock screen and the
notification centre.

## Platform behaviour

| Platform | What the code does | Known limits |
| --- | --- | --- |
| Android | Asks for notification permission when reminders are turned on (Android 13+); after a refusal the settings say that notifications are blocked until they are allowed, the app restarts or another profile opens; turning reminders on again brings it back. Inexact alarms that may fire in idle mode; no exact-alarm permission is requested. Receivers re-register alarms after a restart or app update | Delivery can be minutes late and later still under battery saving; force-stopped apps get nothing until opened; vendor restrictions vary |
| Windows | One-shot scheduled toasts with a fixed app ID. A notification group lets an unpackaged build remove single notifications | The OS gives no permission answer, so blocked notifications cannot be detected; behaviour of an installed MSIX is a separate check |
| Others | No notifier: the Reminders entry is not shown. Rules and snoozes are still stored | |

## Backup

[Backup format v3](backup-format-v3.md) carries each task's reminders. Snoozes
and device registrations are not exported.

## Not in v1

- Completing a task from its notification, and snoozing without opening the
  app. A tap opens the task and **Snooze 1 hour** snoozes it, both in the app
  ([notifications](local-ui.md#notifications)).
- A setting for the date-only reminder time (fixed at 09:00 when added) and
  for hiding titles; an "exact time" mode on Android.
- In-app list of reminders missed while the device was off.
- Re-planning in the background: reminders beyond the nearest 48 or 30 days
  are registered the next time the app is opened.
- Reconciling stored instants after a zone-data update.
