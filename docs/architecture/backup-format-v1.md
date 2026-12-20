# Backup format v1

Implemented by `lib/data/backup_codec.dart`. Export is available in the app;
**restore is not implemented yet**. This narrows section 11 of the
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
or missing keys, wrong types, unknown enum values, IDs outside
`[A-Za-z0-9_-]{1,64}`, duplicate IDs, non-UTC timestamps, due values that fail
the offline time rules, task tag references or a default view that do not resolve, count
mismatches and checksum mismatches. Title, description, estimate and step
limits are the editor's limits. Error messages never include task content.

A saved view may name a tag that was deleted later. The app keeps such views,
so export keeps them and decoding accepts them; restore must decide how to
treat the missing tag. Tag names use the repository's frozen trimming rule.

## Deferred to the restore increment

Source lineage and the persistent import mapping, preview of collisions,
normalized tag-name collision handling, checking `completed_at` against
status, guarding against pathologically nested input, staging and atomic installation,
recurrence and reminder data (not stored yet). Adding fields will bump
`version`.
