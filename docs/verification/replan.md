# Re-plan track verification

Newest first. One short entry per increment of the
[accepted re-plan](../proposals/2026-12-20-replan.md): exact commands, results
and what was not verified. Sync tracks keep using the
[Phase 3 report](phase-3.md). D1 is recorded in [Phase 2 verification](phase-2.md).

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
