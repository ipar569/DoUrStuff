# Recurrence v1

Implemented by `lib/domain/recurrence.dart` (pure rule arithmetic) and
`lib/data/local/task_repository.dart` (SQLite commands). Account
profiles use the same rules through
[protocol v3](account-protocol-v3.md) (`account_recurrence.dart`). This narrows section
6 of the [accepted architecture](../proposals/2026-10-03-offline-first-architecture.md)
and follows [ADR 005](../adr/005-temporal-semantics.md). No schema change: it
uses the `recurrence_series`, `recurrence_segments` and `occurrence_state`
tables and `tasks.occurrence_id` that schema v1 reserved.

## Rules

| Field | Meaning |
| --- | --- |
| `frequency` | `daily`, `weekly` or `monthly` |
| `interval` | 1 to 999. "Custom" in the editor is an interval above one and/or chosen weekdays |
| `weekdays` | Weekly only, ISO numbers (Monday = 1). Empty means the start date's weekday |
| `month_day` | Monthly only, optional anchor day 1 to 31 when it differs from the start date's day. Set by the app when a segment starts on a clamped date; not editable |
| `until` or `count` | Optional inclusive end date, or total number of slots (1 to 10,000). Never both. Skipped slots count |

A schedule is a rule plus a start date and, for timed tasks, a wall time
`HH:mm` in a named IANA zone. Slot `n` (0-based) is computed directly from the
schedule and `n`; nothing depends on a clock or on when a task was completed.

- Daily: start plus `n × interval` days.
- Weekly: the chosen weekdays in every `interval`-th week, counted from the
  Monday of the start date's week. The first slot is the first match on or
  after the start date.
- Monthly: the anchor day (the start's day, or `month_day`) every `interval` months, clamped to the
  month's length while the anchor is kept (31 Jan → 28/29 Feb → 31 Mar).
- Date-only schedules produce civil dates. Timed schedules keep the wall time
  in the named zone: a time inside a DST gap advances by the gap, a repeated
  time uses the earlier instant.

Pinned fixtures: `test/fixtures/recurrence-v1.json` (engine version 1). Each
segment stores the engine version and the bundled zone-data version
(`TimePolicy.tzdataVersion`). A segment written by a newer engine is not
read: its series is hidden and nothing is generated from it.

## Storage and identity

- `recurrence_series.template_json`: title, description, priority, estimate,
  tag IDs and step titles for the next generated occurrence.
- `recurrence_segments.rule_json`: one immutable schedule. `cutoff_ordinal`
  (exclusive) is set when a later segment replaces it.
- `occurrence_state`: one row per materialised occurrence with its segment,
  ordinal, original slot, per-occurrence overrides and skip reason
  (`skipped`, `cancelled`, or the internal `withdrawn` and `superseded`).
- Occurrence ID = UUIDv5 of series, segment and ordinal
  (`lib/domain/recurrence_identity.dart`, unchanged). A generated task uses
  that ID as its task ID; its step IDs are UUIDv5 of the occurrence ID.

Each command writes its entity rows, outbox entries, history and
notification-dirty rows in one transaction. New journal commands:
`series.create`, `series.edit`, `series.reschedule`, `series.end` and
`occurrence.override`; a generated `task.create` carries an `occurrence` object.

## Behaviour

| Action | Result |
| --- | --- |
| Save a dated task with a rule | The task becomes occurrence 0 of a new series. If the due date is not a slot of the rule, it moves to the first slot |
| Complete the newest occurrence | The next slot is created from the template, even if that slot is already in the past, so missed slots surface one at a time and none is dropped |
| Skip (row menu), or cancel in the editor | The occurrence is cancelled with a skip reason and the next one is created |
| Reopen an occurrence | Its skip reason is cleared. A next occurrence that is still untouched (to do, no edits, no ticked step) is withdrawn (hidden); completing again brings the same row back. An edited, completed or deleted next occurrence is left alone |
| Edit, "this occurrence" | Ordinary edit; changed fields are recorded as overrides. The original slot and the series are unchanged |
| Edit, "this and future" (newest occurrence only) | The template is replaced by the edited content. If the rule or the due value changed, the old segment is cut at this ordinal and a new segment starts; the task becomes its occurrence 0. A changed due value is the new start. If only the rule changed, the new segment continues from this occurrence's original slot and keeps the monthly anchor, so a one-off moved date or a clamped date (28 Feb for the 31st) does not become the schedule. If the occurrence is not on a slot of the new rule (weekly on other days), it moves to the first new slot. With an unchanged `count`, slots already used still count |
| Add or extend a rule on a task that is already completed or cancelled | The next occurrence is created at once |
| Turn repeat off (newest occurrence) | The series is ended (`deleted_at`); every task and all history stay |
| Rule end reached | Nothing more is generated |

An occurrence is never generated twice: generation is skipped when a state
row for that segment and ordinal exists. It is also skipped, without failing
the completion, if another task or step already holds the deterministic ID
(only possible through a hand-made backup).

Skip reasons `cancelled` and their clearing are derived from the journalled
task status command and have no command of their own; `skipped` is carried on
the `task.status` payload, and cleared overrides on `occurrence.override`.

## Undo

Undo after completing or skipping reopens the occurrence with an ordinary
edit, which withdraws the untouched next occurrence, and puts back a snooze
that was still ahead. Moving one occurrence to another date changes only that
occurrence; the schedule stays.

## Not implemented

- The bounded look-ahead cache (visible range plus 90 days). Only the next
  occurrence is materialised. The [calendar](calendar-v1.md) computes later
  ones from the rule for display only; they are not tasks. **See next
  dates**, in the editor and the task menu, lists them the same way.
- Changing settings of all uncompleted occurrences at once; mapping
  superseded occurrences.
- Deleting a whole series with its past occurrences. Deleting the newest
  occurrence asks: **Delete only this occurrence** skips it, which adds the
  next one, then deletes it; **Delete this and stop repeating** leaves the
  series without an open occurrence until Undo brings the task back.
- Reminders for occurrences (L3). Reconciling future instants after a
  zone-data update: stored instants are not recomputed.
- Yearly as its own frequency (use every 12 months), ordinal weekdays such
  as "second Tuesday", and completion-relative repeats.
