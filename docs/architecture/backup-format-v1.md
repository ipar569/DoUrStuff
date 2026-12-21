# Backup format v1

Superseded by [format v2](backup-format-v2.md), which adds recurrence data.
Version 1 files are still read. The rest of this page is kept as written.

Implemented by `lib/data/backup_codec.dart`. Export and an additive restore
are available in the app. This narrows section 11 of the
[accepted architecture](../proposals/2026-10-03-offline-first-architecture.md)
to what the guest app stores today.

## File

UTF-8 JSON, pretty-printed. Top-level keys, all required, no others allowed:

| Key | Value |
| --- | --- |
| `format` | `"dourstuff-backup"` |
| `version` | `1`. A higher number is rejected with an "update the app" message |
| `export_id` | Unique ID of this export |
| `exported_at` | UTC ISO-8601 time |
| `counts` | `{tags, tasks, views}`; must match `data` |
| `checksum` | `sha256:` + hex SHA-256 of `data` serialized as compact JSON with recursively sorted keys |
| `data` | `{tags, tasks, views, default_view_id}` |

- Tag: `{id, name}`.
- Task: `{id, title, description, status, priority, created_at, updated_at,
  completed_at, due, estimate_minutes, tag_ids, milestones}`. `status` uses the
  wire names (`todo`, `in_progress`, `completed`, `cancelled`). `due` uses the
  same shape as the account protocol (`none`, `date`, or `timed` with instant,
  zone and wall time). Milestone: `{id, title, completed_at}`, in order.
- View: `{id, name, query}` where `query` is saved-view specification v1.

## Included and excluded

Included: current tasks with steps and tag membership, tags, valid saved views
and the default view. Excluded: deleted tasks, edit history, saved views that
are already invalid, credentials, device and profile identity, outbox and sync
state. The file is plaintext; the app says so before exporting.

## Validation

Decoding changes nothing. It rejects files over 64 million characters, unknown
or missing keys, wrong types, unknown enum values, entity IDs that are not lowercase UUIDs, duplicate IDs, non-UTC timestamps, due values that fail
the offline time rules, task tag references or a default view that do not resolve, count
mismatches and checksum mismatches. Title, description, estimate and step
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
| Task with a step ID that already belongs to something else | Left out and counted as different |

Tasks are never matched by title. The default view is not changed. A task's
membership of a tag that is deleted here is dropped. A failure rolls the whole
restore back.

## Not implemented

Overwrite, copy-as-new and replace-workspace choices; bringing back items
deleted here; a persistent source-lineage mapping; staging for very large
files; checking `completed_at` against status beyond the repository's own
rule; guarding against pathologically nested input; recurrence and reminder
data (not stored yet). Adding fields will bump `version`.
