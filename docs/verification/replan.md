# Re-plan track verification

Newest first. One short entry per increment of the
[accepted re-plan](../proposals/2026-12-20-replan.md): exact commands, results
and what was not verified. Sync tracks keep using the
[Phase 3 report](phase-3.md). D1 is recorded in [Phase 2 verification](phase-2.md).

## L1 large-restore speed — 21 December 2026

Branch `claude/fast-restore` from `origin/main` at `b94665b`. No schema
change.

Cause, confirmed with a temporary timer around the journal lookups (not
committed): in the 2,000-task restore, 46.0 s of 49.4 s went on the "latest
operation for this entity" queries in `_record` and `_latestOperation`. The
journal has no index on `entity_id`, so each query for an entity that is new
read every journal row.

Fix: `importBackup` reads the latest operation of every entity once, at the
start of its transaction, and keeps that map for the restore alone (a zone
value, discarded with the transaction). Commands in the restore read and
update the map instead of querying. Ordinary commands are unchanged and
still query the journal. A new test in `test/backup_restore_edges_test.dart`
recomputes every dependency in the journal after a restore into a database
that already has history.

| Check | Result |
| --- | --- |
| `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib` | 0 changed |
| `flutter analyze --no-pub` | No issues |
| `flutter test --no-pub` | 340 passed (339 before; 1 new) |
| `flutter test --no-pub tool/measure_restore.dart` | See below |

Same PC, runner and data shape as the entry below; one run each:

| Tasks | Restore before | Restore after | One new task afterwards | Journal rows |
| --- | --- | --- | --- | --- |
| 500 | 2.3 s | 0.8 s | 27 ms | 3,521 |
| 2,000 | 51.6 s | 2.4 s | 36 ms | 14,021 |
| 5,000 | Not finished after 9 minutes | 6.7 s | 117 ms | 35,021 |

Not verified or not done: release builds and Android devices (the numbers
are from the debug test runner on one Windows PC); backups with repeating
series at this size; restore still shows no progress. An ordinary command
still searches the journal, which costs more as the journal grows (117 ms to
add one task with 35,021 rows, which includes re-reading the workspace); an
`outbox(entity_id, sequence)` index (schema v4) would remove that and is not
needed yet.

## D1 and L1 follow-ups — 21 December 2026

Branch `claude/replan-followups` from `origin/main` after the PR 43 merge.
Tests and one measurement tool only; no application code changed.

- `test/home_summary_test.dart`: navigation open counts per built-in view
  (sidebar and drawer, zero hidden, updated after completion) and the header
  summary of open and closed tasks per view.
- `test/backup_restore_edges_test.dart`: an invalid saved view is not
  exported and not replaced by a restore; backup tags that share a
  normalized name become one tag; a restore started from a stale preview
  adds only what is still missing and reports the real counts.
- `tool/measure_restore.dart`: restore of a synthetic backup into a
  file-backed database with the app's settings (WAL, `synchronous=FULL`).

| Check | Result |
| --- | --- |
| `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib` | 0 changed |
| `flutter analyze --no-pub` | No issues |
| `flutter test --no-pub` | 339 passed (332 before; 7 new). The home tests use the real clock and can fail if a run crosses local midnight |
| `flutter test --no-pub tool/measure_restore.dart` | See below |

Restore speed on the development PC (Windows 11, debug-mode test runner, one
run each; each task has 2 tags and 3 steps, about 7 journal rows per task):

| Tasks | File | Decode | Preview | Restore | Journal rows |
| --- | --- | --- | --- | --- | --- |
| 500 | 576 KiB | 78 ms | 10 ms | 2.3 s | 3,520 |
| 2,000 | 2,298 KiB | 117 ms | 4 ms | 51.6 s | 14,020 |
| 5,000 | — | — | — | Not finished after 9 minutes; stopped | — |

Finding: restore time grows at least quadratically with the size (4 times
the tasks took 22 times as long). The likely cause, not yet profiled, is that each
journalled command looks up the entity's previous operation in `outbox` by
`entity_id`, which has no index. Decode and preview stay fast. A fix needs an
index (schema v4 with a migration) or one batched lookup per restore, and is
recorded in the backlog; it is not done here. The dialog shows no progress
during a restore. Not measured: Android, a release build, or real user data.

## L2 recurrence — 21 December 2026

Branch `claude/recurrence` from `origin/main` at
`9abcd3990af3d72bd51ee940120bac2f8cb3e98c` (PR 42 merge). No schema change
(the reserved recurrence tables of schema v1 are now used; `localSchemaVersion`
stays 3), no dependency change, guest profile only. Behaviour and limits:
[recurrence v1](../architecture/recurrence-v1.md); backup
[format v2](../architecture/backup-format-v2.md).

- `lib/domain/recurrence.dart`: daily/weekly/monthly rules with interval,
  weekdays and end date or count; slot arithmetic by ordinal.
- `lib/data/local/task_repository.dart`: start a series on save,
  complete-and-advance, `skipOccurrence`, edit this occurrence or this and
  future (segment cut), end series, undo-safe reopen.
- Editor repeat controls and scope question; row repeat label and skip action.
- Backup format version 2 with series, segments and occurrence state;
  version 1 files still decode; restore merges series additively.

| Check | Result |
| --- | --- |
| `dart run build_runner build` then `git diff -- lib/data/local/database.g.dart drift_schemas` | No change |
| `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib` | 0 changed |
| `flutter analyze --no-pub` | No issues |
| `flutter test --no-pub` | 332 passed (269 before) at the final commit. New: 21 rule tests on pinned fixtures in `test/fixtures/recurrence-v1.json` (month-end clamping with retained anchor, leap years, week anchoring, count and end date, Auckland spring-forward gap and fall-back repeat, New York wall time); 28 real-SQLite command tests (identity, advance once, reopen/withdraw/restore, skip and count, overrides, template edit, segment cut with remaining count, end series, stale-editor rejection, rollback of a failed advance, journal/history/sequence in step after every test); 7 backup tests (v2 round trip, restore then advance equals the source, kept local series, v1 file, 27 rejected edits); 6 widget tests (row at 200% text, custom rule, invalid rule keeps the draft, scope question, earlier occurrence, skip from the home row) |
| `flutter build windows --release --no-pub` | Built `dourstuff.exe` |
| `flutter build apk --debug --no-pub` | **Not built locally**: this machine's Java 11.0.15 is rejected by Gradle 9.3.1. Left to PR CI |
| `flutter test --no-pub tool/render_preview.dart` | 3 renders regenerated with a weekly task (`docs/screenshots/phase-2-*.png`) |

Independent review of `16a4ea1` found one blocking and five smaller issues,
all fixed with regression tests in the next commit: restore no longer links
an occurrence into a series that changed here (which had made that device's
later backups undecodable); a rule-only "this and future" edit keeps the
original slot and monthly anchor (new optional `month_day`); an occupied
deterministic ID stops generation instead of failing completion; cleared
overrides are journalled and an unchanged save writes no empty edit; a closed
task that starts or extends a series gets its next occurrence; a next
occurrence with a ticked step is not withdrawn. A second review of `006aa04` confirmed those and found that the
retained anchor could override a later date move; fixed (a moved due value
replaces the anchor, a rule-only change to other weekdays moves to the first
new slot, a cut keeps a one-off due override and the skip reason), with
three more tests. Known and left open: a restore
can add a series whose only occurrence already exists here as a plain task,
leaving a series that never generates.

Not verified: any installed Android or Windows build, the real system clock
crossing a DST change (fixtures resolve fixed dates through the bundled zone
data), screen-reader output, very long series, and behaviour after a
zone-data update. Not implemented and recorded as open: the 90-day look-ahead
cache, a delete-series choice, undo for skip, sync of recurrence (S4) and
reminders for occurrences (L3).

## L1 backup restore — 20 December 2026

Branch `claude/backup-restore` from `origin/main` after the PR 41 merge.
No schema change. Adds the pinned dependency `file_selector 1.1.0` (official
Flutter plugin) for choosing a file; the Windows plugin registrant changed.

- `LocalTaskRepository.previewBackup` / `importBackup`: additive merge per
  [format v1](../architecture/backup-format-v1.md#restore-additive-merge).
- `pickBackupFile` in `lib/data/backup_files.dart`; restore section in the
  backup dialog with file or pasted text, preview, then "Add N items".

| Check | Result |
| --- | --- |
| `flutter pub get --enforce-lockfile` | Passed at the root after the lockfile update. The first push failed the CI quality job because `development/callback_receiver/pubspec.lock` (which depends on the app by path) had not been regenerated; it was regenerated and `flutter pub get --enforce-lockfile` and `flutter analyze --no-pub` then passed there |
| `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib` | 0 changed |
| `flutter analyze --no-pub` | No issues |
| `flutter test --no-pub` | 269 passed; new restore tests cover empty-workspace restore with original IDs and journal rows, idempotent repeat, kept edits/deletions, tag mapping by name, rollback on injected failure, and the dialog flow |
| `flutter build windows --release --no-pub` | Built `dourstuff.exe` with the plugin |

Not verified: the native file picker on Windows or Android (tests inject the
reader), any installed device, large backups, and the Android debug build
locally (left to PR CI). A large restore writes several journal rows per
task in one transaction with no progress display and no index on
`outbox.entity_id`; its speed is unmeasured.

## L1 backup export — 20 December 2026

Branch `claude/backup-export-import` from `origin/main` at
`29baf2ca7c91595a5391b6b37916870ca11bb5f9` (PR 40 merge). No schema, command or
sync change; export reads the existing workspace stream.

- `lib/data/backup_codec.dart`: [format v1](../architecture/backup-format-v1.md)
  encode and strict decode with checksum.
- `lib/data/backup_files.dart`: writes a new timestamped file via a temporary
  name; never overwrites. Destination is the platform Downloads directory, or
  the app documents directory when there is none.
- `lib/app/backup_dialog.dart`: "Back up data" in navigation; save to file or
  copy text; each export is decoded again before success is shown.

| Check | Result |
| --- | --- |
| `flutter pub get --enforce-lockfile` | Passed; no dependency change |
| `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib` | 0 changed |
| `flutter analyze --no-pub` | No issues |
| `flutter test --no-pub` | All passed, including 5 new tests in `test/backup_test.dart` (real SQLite round trip, tamper and structure rejection, no-overwrite file writes, dialog success/failure/copy) |

Not implemented: restore/import. Not verified: any installed device; the real
Downloads location on Windows; on Android the file lands in an app-specific
folder that is hard to reach, so copy text is the practical path there until a
share or file-picker integration is added. Copying a large workspace through
the Android clipboard is unverified and may fail above roughly 1 MB. Native builds are left to PR CI.
