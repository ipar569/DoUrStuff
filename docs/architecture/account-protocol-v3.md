# Account protocol v3 — recurrence, reminders and snooze

Added with batch B3 on 29 December 2026 by migration
`20261229000100_recurrence_reminder_protocol.sql`. It extends
[protocol v2](account-protocol-v2.md): identity, bases, predecessors, held
work, receipts, recovery, snapshots and retention are as described there.
The local meaning of the values is in [recurrence v1](recurrence-v1.md) and
[reminders v1](reminders-v1.md).

## Versions

| Message | Version |
| --- | --- |
| Request and reply envelopes from this app | 3. The Dart readers accept 2 and 3 |
| An operation that uses only v2 commands | 2, byte for byte as before |
| An operation with a command from the table below | 3 |

The public functions only negotiate. The v2 bodies became private
`sync_private.core_*` functions; a v3 request is stated to them as v2 and
the reply restated. An operation keeps the version it was created with.

An account's `protocol_floor` becomes 3 in the transaction that first
consumes a v3 operation. From then on a v2 request for that account gets
`unsupportedProtocol`, because a v2 client would reject or lose the content.
Accounts without v3 content still serve v2 clients. A v2 request that read
the floor just before a concurrent v3 apply can still be answered; a v2
client then fails closed on the unknown entity.

## Entities and commands

| Command | Entity | Groups |
| --- | --- | --- |
| `series.create`, `series.edit`, `series.delete` | `series [uuid]` | `template`, `description`, `schedule`, `existence` |
| `task.occurrence` | task | `occurrence`: makes a task the first occurrence, or moves it to another segment; `null` is refused |
| `task.generate` | task | The groups of a new task plus `occurrence` and `milestone_order` |
| `milestone.generate`, `membership.generate`, `reminder.generate` | milestone, membership, reminder | What a generated occurrence starts with |
| `task.snooze` | task | `snooze`: UTC milliseconds or `null` |
| `reminder.create`, `reminder.edit`, `reminder.delete` | `reminder [uuid]` | `rule`, `parent`, `existence` |

- **Schedule** is one atomic group: segment, first task, rule with start,
  time and zone, engine version and timezone-data version. Changing "this
  and future" replaces it with a new segment.
- **Template** holds title, priority, estimate, tag IDs and step titles. The
  description is separate so that one operation stays under 64 KiB.
- **Occurrence** embeds the schedule it came from, so it keeps its meaning
  after the series moves on. It is immutable for an ordinary task.
- Values are judged when applied. A bad value is kept for recovery with an
  `invalid_…` receipt; a malformed envelope rolls the whole request back.
  `tool/check_backend_wire.dart` compares every server verdict in the
  captured replies with the Dart rules.

## The same occurrence made twice

The next occurrence has a deterministic ID from its segment and ordinal, and
so have its steps and reminders. Two devices that complete the same
occurrence offline therefore generate the same entities. A `*.generate`
command on an entity that already exists is judged per group:

| State on the server | Result |
| --- | --- |
| Same value | `equivalent` |
| Changed since it was generated | `equivalent`; the change stands |
| Deleted | `equivalent`; it stays deleted |
| Another generated value, unchanged since | conflict, for keep mine / keep theirs |

`equivalent` advances the device's base; it does not write. The device clock
takes no part in any of these.

Both devices also complete the earlier occurrence. The completion times
differ, so the second one is a **Status** conflict for the user to settle.
The next task exists once either way.

## Retention

Deleted series and reminders lose their content after 30 days like other
entities; a reminder also when its task was deleted that long ago. The
change log keeps earlier values until its own 180-day retention, as for v2.

## Limits

- The server does not check that an occurrence's series exists, or that the
  tag IDs in a template do. A client ignores what it cannot resolve.
- Reopening an occurrence shows the reminders it already had.
- Deleting a reopened occurrence shows the next one, which was already made.
  In the guest profile that one is withdrawn and the series stops. The task
  screen deletes both when the user chose to stop repeating; another client
  that deletes only the first still shows the next one.
- After a new server epoch, a generated occurrence that another device sent
  first cannot be kept over it: only keep theirs is offered.
- A template holds at most 24,000 bytes and 800 steps.
- Completing, skipping or closing a snoozed task clears the snooze with a
  second operation, so a device can briefly show a closed task's old snooze.
