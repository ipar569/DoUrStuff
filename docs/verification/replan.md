# Re-plan track verification

Newest first. One short entry per increment of the
[accepted re-plan](../proposals/2026-12-20-replan.md): exact commands, results
and what was not verified. Sync tracks keep using the
[Phase 3 report](phase-3.md). D1 is recorded in [Phase 2 verification](phase-2.md).

## 0.2.0+7 installed checks (B5) — 2 January 2027

The ZIP forwarded a synthetic callback. Windows routed the registered
link to the MSIX. Android 13 guest restart and backup checks passed on
a separate x86_64 build of the release commit. The owner reported Google
is in Testing. The hosted error redirect still uses localhost. Fresh
sign-in and two-device acceptance remain open. See the
[Phase 3 report](phase-3.md#current-handoff--0207-acceptance-b5-2-january-2027).

## 0.2.0 published (R1) — 1 January 2027

The signed 0.2.0+7 files are on the
[releases page](https://github.com/ipar569/DoUrStuff/releases/tag/v0.2.0); the
public downloads match the local files. Details, and the checks it went
without, are in the [Phase 3 report](phase-3.md).

## Signed 0.2.0+7 — 1 January 2027

Built and signed once from `e3d2a7a` and installed over 0.2.0+6 on the PC with
its data and session kept. The new icon shows on the taskbar. The APK has not
run on a device. Results are in the [Phase 3 report](phase-3.md).

## App icon — 1 January 2027

The app had Flutter's stock icon. The owner chose a D that is a checkbox with
its check. It shows in Android's app list, in notifications and in the app
bar. The Windows program and package carry it; it has not been seen on the
taskbar yet. `tool/render_logo.dart` writes
the image files from `lib/app/logo.dart`. Results are in the
[Phase 3 report](phase-3.md).

## Signed 0.2.0+6 — 1 January 2027

Built and signed once from `6b41a35`, with a ZIP, and installed on the PC.
A Google sign-in completed by 0.2.0+5 was kept and syncs. Not run: a new
sign-in completed by this version, in the app or a ZIP copy, Google sign-in on Android, and the signed APK on a device. Results are in
the [Phase 3 report](phase-3.md).

## Release files prepared — 1 January 2027

A Windows ZIP next to the MSIX, able to receive the sign-in link, the exported
public certificate, release notes and a privacy page as drafts. Nothing is
built or published. See the [Phase 3 report](phase-3.md).

## Sign-in with Google — 1 January 2027

The account menu offers Google and GitHub, checked by tests only. No sign-in
through Google has run yet; the owner has turned it on. See the
[Phase 3 report](phase-3.md).

## B5 GitHub Cancel skipped — 1 January 2027

The owner skipped the last open check of the device session, **Cancel** on
GitHub's page: not run, not claimed as passed. Left are a real Site URL and
publication, whose rule of a device session on the published files is not met
for 0.2.0+5. See the [Phase 3 report](phase-3.md).

## B5 signed 0.2.0+5 — 31 December 2026

Built and signed once from `1ae6a7a` and installed on the PC over 0.2.0+4:
data, sign-in and sync survived, a second start shows the open window, and the
sidebar counts waiting changes. The APK has not run on a device. Results are in
the [Phase 3 report](phase-3.md).

## B5 one window and an honest sidebar — 31 December 2026

A second start on Windows shows the open window, and the sidebar counts the
changes not synced yet (0.2.0+5, not signed at that time). Checked by tests and in an
unsigned build on the PC. Results are in the [Phase 3 report](phase-3.md).

## B5 adding offline on the PC — 31 December 2026

With signed 0.2.0+4 a task added offline survived a restart and synced when the
connection came back. Two flaws were found: a second start took the account
away from the open window, and the sidebar always said "synced".
Results are in the [Phase 3 report](phase-3.md).

## B5 signed 0.2.0+4 — 31 December 2026

Built and signed once from `95a018d` and installed on the PC over 0.2.0+3:
data, sign-in and sync survived, and **More details** opens, closes and
saves an edit. The APK has not run on a device. Results are in the
[Phase 3 report](phase-3.md).

## B5 editor flaws — 31 December 2026

**More details** is one stop for TalkBack, checked on the Android 13 emulator,
and no empty divider is left where dates are unknown, checked by a test only.
Results are in the [Phase 3 report](phase-3.md).

## B5 refused permission — 31 December 2026

The app now keeps saying that notifications are blocked after a refusal
(0.2.0+4, not signed at that time), checked by tests and on the Android 13
emulator. Results are in the [Phase 3 report](phase-3.md).

## B5 Android 13 and TalkBack — 31 December 2026

On an Android 13 emulator with a debug-key build: a task was added, completed
and undone with TalkBack, and reminders work once allowed. One check failed:
after a refused permission the app does not say why reminders stay off.
Results are in the [Phase 3 report](phase-3.md).

## B5 signed 0.2.0+3 — 30 December 2026

Built and signed once from `81aafa2` and installed on the PC over 0.2.0+2:
data, sign-in and sync survived, and the open PC checks passed except adding
offline and **Cancel** on GitHub's page, which were not run. Results are in the [Phase 3 report](phase-3.md).

## B5 snapshot limit — 30 December 2026

A fourth new copy of an account within a day now replaces the oldest snapshot
instead of being refused, and the app names the real reason for a wait or a
refused save. The hosted project has the migration since the same day, and a
fourth and fifth copy synced there. Results are in the [Phase 3 report](phase-3.md).

## B5 phone checks on the emulator — 30 December 2026

The owner accepts the emulator for the phone's checks. The upgrade to 0.2.0+3
passed there. A new fault is open: a fourth new copy of one account within 24
hours cannot sync or save. Results are in the [Phase 3 report](phase-3.md).

## B5 device session — 30 December 2026

The signed MSIX passed its sync, sign-in and closed-app reminder checks. The
signed APK was used only for the first steps on the owner's phone; the other
Android checks ran on an emulator with another build of the same commit. Three
faults were found; two are fixed in 0.2.0+3, which needs a new signed build. Results are in the
[Phase 3 report](phase-3.md).

## B5 preparation — 29 December 2026

Signed builds, release sign-in and the backend suites in CI (R1, S5); the
checks and what is not verified are in the
[Phase 3 report](phase-3.md). The device session is open.

## B4 local UI — 29 December 2026

Branch `claude/b4-local-ui` from `origin/main` at `9f9c797`. L5, D2, D3 and the
open local items of L1 to L4. No schema, journal, protocol, backup format or
dependency change. Behaviour and limits are in
[capture, layout and motion](../architecture/local-ui.md) and the updated
[recurrence](../architecture/recurrence-v1.md),
[reminders](../architecture/reminders-v1.md),
[calendar](../architecture/calendar-v1.md) and
[backup](../architecture/backup-format-v3.md) pages.

| Check | Result |
| --- | --- |
| `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib` | 0 changed |
| `flutter analyze --no-pub` | No issues |
| `flutter test --no-pub` | 719 passed |
| `flutter test --no-pub tool/render_preview.dart tool/render_calendar.dart` | 28 renders: home, editor, filters and week at 390, 800 and 1100 px in both themes, plus the four calendar images; a selection inspected |
| `flutter build apk --debug`, `flutter build windows --release` | Both built |

New tests: `quick_add_test.dart` (41, over the shared fixture),
`local_ui_test.dart` (palette, editor sheet, drag, swipes, undo, delete
choices, requests from notifications and sharing, calendar add and drag, week
view, restore dialog; and contrast, labels and 200% text for both themes with
every accent at the three widths), `restore_choice_test.dart` and
`app_requests_test.dart`.

**Journal index: not added.** Time to complete a task whose last change is
the oldest in the journal, median of 15 on the development PC with a file
database: 9 ms with an almost empty journal, 15 ms with 10,000 more entries,
43 ms with 50,000, and 4 ms with the index. That is not slow enough for a
schema change.

Found by the tests: on Android the completion animation never ran, because
the row lost its swipe wrapper when it closed; and Enter in the palette could
run the previous result when it came right after typing. Both fixed.

Independent review of the first head (`ec5975d`) found four major and eight
minor faults; all are fixed, with tests except where only a device can show
it. Major: a failed Android save could delete an older backup picked for
overwriting; on Windows an added `.json` could replace a file the dialog had
not asked about; a notification's snooze could run again after Android
recreated the app; and adding a task in the palette erased a half-typed one.
The Android fixes are read and compiled only. A new test of undo in an
account also showed that "stop repeating" brought back the next occurrence
after an undone skip; the screen now deletes both, and Undo restores both.

The second review (`b8169bf`) confirmed those fixes and found one major fault
in them: in an account, a next occurrence whose only edit was a removed step
was hidden when the earlier one was reopened, and deleted if the repeat then
ended. Fixed with a test, as were two minor ones (an Undo left on screen
after a quick profile switch, and a wrong "next one was added").

Not verified until B5: any emulator or installed device, so notification
taps and the snooze button, sharing from another app, the Android save dialog,
swipes with a finger, and a screen reader. Quick add reads English only.

## L4 calendar — 21 December 2026

Branch `claude/calendar` from `origin/main` at `1228536`, PR 47. No schema,
journal, backup or dependency change. Behavior and limits are in
[calendar v1](../architecture/calendar-v1.md).

Delivered: **Calendar** in the navigation with an agenda (overdue, then days
from today, 30 days at a time) and a month grid with a selectable day. Later
occurrences of repeating tasks are computed from the rule for the range on
screen and shown as upcoming lines; they are not tasks.

| Check | Result |
| --- | --- |
| `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib` | 0 changed |
| `flutter analyze --no-pub` | No issues |
| `flutter test --no-pub` | 421 passed (402 before; 19 new) |
| `flutter test --no-pub tool/render_calendar.dart` | 4 renders written to `docs/screenshots/calendar-*.png` |

New tests: `test/calendar_projection_test.dart` (10: range bounds, display
zone, ordering, projection after a moved occurrence, count and end date,
closed or older occurrences, wall time across the London DST change,
neighbouring-day placement, the slot limit) and
`test/calendar_widget_test.dart` (6: agenda sections and paging, completing
and opening from the agenda, upcoming occurrences becoming tasks, month
counts, selection and navigation, return to the list, 390 px at 200% text
without overflow). The renders were inspected at 1100 and 390 px.

Independent review found two accessibility defects, both fixed with tests:
a screen reader could read a month day but not select it, and a full day in
the wide grid overflowed at 125 to 130% text. Also fixed from it: Ctrl+F no
longer opens the hidden list filters, later occurrences are found when the
series zone and device zone are more than a day apart, and the line for a
later occurrence reads "Repeats · not created yet" because it can fall on a
past day. Left open: no caching of the projection.

Not verified or not done: any emulator or installed device; a screen
reader; locales other than US English (first day of week comes from the
locale but only Sunday-first was rendered); the widget tests use the real
clock, so a run that crosses local midnight can fail.

## L3 reminders — 21 December 2026

Branch `claude/reminders` from `origin/main` at `e617b26`, PR 46. No schema
change: reminders use the `reminder_rules`, `snoozes`,
`device_notifications` and `device_preferences` tables reserved in schema
v1. Behavior and limits are in [reminders v1](../architecture/reminders-v1.md);
backups move to [format v3](../architecture/backup-format-v3.md).

Delivered: up to five reminders per task (minutes or days before the due
value), one snooze per task, a planner for the nearest 48 reminders within
30 days, registration with Android and Windows notifications, and repair of
those registrations on the first run after start. Reminders are off until
turned on per device in **Reminders**. New dependencies, pinned:
`flutter_local_notifications` 23.2.0 and `flutter_timezone` 5.1.1. Android
now builds with AGP 9.1.1, compile SDK 37 and core library desugaring.

| Check | Result |
| --- | --- |
| `flutter pub get --enforce-lockfile` (root and `development/callback_receiver`) | Passed; receiver lockfile regenerated |
| `dart run build_runner build` | No generated file changed |
| `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib` | 0 changed |
| `flutter analyze --no-pub` (root and receiver) | No issues |
| `flutter test --no-pub` | 391 passed (340 before; 51 new) |
| Android debug build, x64, through `android\gradlew.bat assembleDebug` with JDK 21 and `-Pkotlin.incremental=false` | Built |
| `flutter build windows --release` on the development PC | **Failed**: `atlbase.h` not found. The notification plugin needs the Visual Studio C++ ATL component, which this PC does not have. Nothing was installed |

Android 11 emulator (API 30 x86_64, AVD `DoUrStuff_API_30_x64` started
read-only, build `RSR1.240422.006`). The probe `tool/reminder_probe.dart` is
an alternate target that runs the real planner, reconciler and notifier on
two synthetic tasks in its own database; probe APK SHA-256
`406c4428594b855c797635b6eb47b1be70d4c0582420d08c38cfd1f3e554231a`.

| Step | Observed |
| --- | --- |
| Schedule two reminders (2 minutes and 1 hour ahead) | Result `scheduled 2, failed false`; `dumpsys alarm` listed two alarms for the plugin's receiver |
| Wait for the first | Notification posted 3.4 s after its time on channel `reminders`, lock-screen visibility private |
| Complete both tasks | 0 posted notifications, 0 pending alarms, no registration rows |
| Turn reminders off | 0 alarms |
| Schedule, then `adb reboot` | Both alarms present after boot; the first posted 0.1 s after its time |

The emulator run was made before the review fixes below; those are covered
by unit tests, not by a second emulator run.

Independent review found nothing blocking. Fixed from it: a shown
notification is now removed when its task closes however long ago it was
shown; an interrupted registration that cannot be removed is replaced
instead of blocking that reminder; an occurrence brought back after an undo
takes the closed occurrence's current reminders; a reminder due within two
seconds is registered two seconds ahead because the OS refuses a past time;
snooze presets count from the moment of the choice and a past custom time
is refused with its own message. Left open from it: the Android status-bar
icon is the launcher icon; the device time zone is read once at start.

Android gives these alarms a delivery window because the app uses inexact
scheduling (no exact-alarm permission). `dumpsys alarm` showed a window of
about 45 seconds for the alarm 2 minutes ahead and about 44 minutes for the
alarm 1 hour ahead, so a reminder can arrive late by that much.

Windows, on a GitHub-hosted `windows-latest` runner only (unpackaged
release build; this PC cannot build it). The `windows` job of PR 46 builds
the app and the probe, then `tool/test_windows_reminders.ps1` runs the probe
against the Windows notification service. Run 50701776784 on the first
commit: schedule `scheduled 2, failed false`; complete `scheduled 0`, no
registration rows; off `enabled false`, no rows. After review the probe also
reports how many notifications Windows itself lists as scheduled and the
script requires 2, 0 and 0; the job must pass with that check before merge.
A hosted runner has no visible desktop, so no toast was seen.

Not verified or not done: the app's own reminder screens on an emulator or
device (the probe bypasses them; widget tests cover them); the Android 13+
permission prompt (API 30 has none); battery-saver and Doze behavior; a
displayed Windows toast; any physical device; a packaged Windows build.
Tapping a notification opens the app but does not open the task. Snoozes are
not in backups. Reminders do not sync (S4). The physical-device gate stays
separate.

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
