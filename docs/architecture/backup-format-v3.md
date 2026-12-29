# Backup format v3

Implemented by `lib/data/backup_codec.dart`. Export and an additive restore
are available in the app. This narrows section 11 of the
[accepted architecture](../proposals/2026-10-03-offline-first-architecture.md)
to what the guest app stores today. Version 2 added
[recurrence](recurrence-v1.md) data and version 3 adds
[reminders](reminders-v1.md). Version 1 and 2 files are still read; the app
writes version 3 only.

## File

UTF-8 JSON, pretty-printed. Top-level keys, all required, no others allowed:

| Key | Value |
| --- | --- |
| `format` | `"dourstuff-backup"` |
| `version` | `3`. A higher number is rejected with an "update the app" message. `1` and `2` are accepted and must not contain the keys marked for a later version below |
| `export_id` | Unique ID of this export |
| `exported_at` | UTC ISO-8601 time |
| `counts` | `{tags, tasks, views, series}`; must match `data`. `series` is v2 |
| `checksum` | `sha256:` + hex SHA-256 of `data` serialized as compact JSON with recursively sorted keys |
| `data` | `{tags, tasks, views, default_view_id, series}`. `series` is v2 |

- Tag: `{id, name}`.
- Task: `{id, title, description, status, priority, created_at, updated_at,
  completed_at, due, estimate_minutes, tag_ids, milestones, occurrence,
  reminders}`. `occurrence` (v2) is `null` or `{series_id, segment_id,
  ordinal, original_slot, overrides, skip_reason}`. `reminders` (v3) is a
  list of `{id, unit, value, time, zone}`. `status` uses the
  wire names (`todo`, `in_progress`, `completed`, `cancelled`). `due` uses the
  same shape as the account protocol (`none`, `date`, or `timed` with instant,
  zone and wall time). Milestone: `{id, title, completed_at}`, in order.
- View: `{id, name, query}` where `query` is saved-view specification v1.
- Series (v2): `{id, template, segments}`. `template` is `{title,
  description, priority, estimate_minutes, tag_ids, milestones}` with
  `priority` 0 to 3 and step titles in `milestones`. Segment: `{id, schedule,
  engine_version, tzdata_version, cutoff_ordinal}`, in creation order, where
  `schedule` is `{rule, start, time, zone}` and `rule` is `{frequency,
  interval, weekdays, month_day, until, count}`.

## Included and excluded

Included: current tasks with steps and tag membership, tags, valid saved views
and the default view, running repeating series with all their segments, and
each task's place in its series, and each task's reminders. Excluded: snoozes, which reminders are scheduled on a device, ended series (their tasks are
exported as plain tasks), withdrawn occurrences, deleted tasks, edit history, saved views that
are already invalid, credentials, device and profile identity, outbox and sync
state. The file is plaintext; the app says so before exporting.

## Validation

Decoding changes nothing. It rejects files over 64 million characters, unknown
or missing keys, wrong types, unknown enum values, entity IDs that are not lowercase UUIDs, duplicate IDs, non-UTC timestamps, due values that fail
the offline time rules, task tag references or a default view that do not resolve, count
mismatches and checksum mismatches. For recurrence data it also rejects
invalid rules, schedules without a first slot, unknown zones, a newer
`engine_version`, more than one open segment or an open segment that is not
the newest, occurrences that do not resolve to a segment of their series,
that lie at or past the segment's cutoff, or that share a segment and
ordinal, and skip reasons other than `skipped` and `cancelled`. For reminders it rejects invalid units, values, times and unknown zones, duplicate reminder IDs, more than five or two at the same offset on one task, and reminders on a task without a due value. Title, description, estimate and step
limits are the editor's limits. Error messages never include task content.

A saved view may name a tag that was deleted later. The app keeps such views,
so export keeps them, decoding accepts them and restore keeps the filter as
it was. Tag names use the repository's frozen trimming rule.

## Restore (additive merge)

`LocalTaskRepository.importBackup` runs in one SQLite transaction and writes
through ordinary journalled commands with fresh operation identities. The
preview runs the same code without writing.

| Item in the backup | Result |
| --- | --- |
| ID unknown on this device | Created with its original ID, creation time and completion times |
| ID present with the same content | Left alone |
| ID present with different content | Left alone; the current version wins |
| ID deleted on this device | Stays deleted |
| Tag with an unknown ID whose normalized name already exists | Mapped onto the existing tag; tasks and view filters follow the mapping |
| Task with a step or reminder ID that already belongs to something else | Left out and counted as different |
| Task present here whose reminders differ from the backup's | Left alone and counted as different, like any other difference |
| Series with an unknown ID | Created with its segments and original IDs; template tags follow the tag mapping |
| Series already here, ended here, or sharing a segment ID with another series | Left alone |
| Added task that is an occurrence | Keeps its place only when its series was added by this restore or is identical here, and that segment and ordinal are free; otherwise it is added as a plain task. A series that changed here is never extended from a backup |

Items here with different content are left alone unless the user chooses
otherwise in the restore dialog. The choice applies to the whole restore:

| Choice | Different task | Different tag or saved view |
| --- | --- | --- |
| Keep mine (default) | Left alone | Left alone |
| Use the backup's version | Takes the backup's content through an ordinary edit. A repeating occurrence keeps its status, rule and place in the series, so no other occurrence is added or withdrawn. Asks for confirmation | Takes the backup's name or settings |
| Keep both | The backup's version is added as a new, plain task with new IDs | A view is added as a new one; a tag stays |

The preview is recomputed for each choice. A tag cannot take back a name that
another tag has now, and a task whose steps or reminders belong to another
task has nothing to replace; the dialog counts these.

Items deleted here stay deleted whatever is chosen. The dialog shows progress
while it writes.

Tasks are never matched by title. The default view is not changed. A task's
membership of a tag that is deleted here is dropped. A failure rolls the whole
restore back.

## Not implemented

A choice per item; replacing the whole workspace; bringing back items
deleted here; a persistent source-lineage mapping; staging for very large
files; checking `completed_at` against status beyond the repository's own
rule; guarding against pathologically nested input; checking an
occurrence's due value against its schedule; snoozes.
Adding fields will bump `version`.
