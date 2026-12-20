# Phase 2 verification — 3 October 2026

Status (reviewed 13 October 2026): offline application features implemented;
host checks pass. Windows offline/restart persistence is user-confirmed.
Android 11 x86_64 emulator acceptance passed on 12 October and the user accepted
it for entry into local Phase 3 work. Physical Android and retained native gates
remain open; this is not full platform acceptance. See the latest review below.

## Starting state and scope

Repository: D:\Projects\DoUrStuff. Initial branch `main`, clean working tree,
HEAD `86f7eed69cf0f0de966a706ede7499e5745ea210`. Read AGENTS, the full Phase 2
prompt, README, backlog, architecture/ADRs and Phase 1 evidence before editing.
Applied the sync-protocol workflow to commands; retained the account guard.
Schema remains v1 with no structural change, migration or snapshot replacement.
No old web code was restored.

Before edits, `gh run list --limit 6` and `gh run view` with
`--json conclusion,headSha,jobs,url` confirmed:

- [Quality 37097428010](https://github.com/ipar569/DoUrStuff/actions/runs/37097428010): success.
- [Native builds 37097428015](https://github.com/ipar569/DoUrStuff/actions/runs/37097428015): Android debug and Windows release jobs succeeded.

Those runs validate the committed Phase 1 baseline only. Phase 2 changes remain
local/uncommitted/unpushed. No hosted run validates them yet. No push, deployment,
release, store operation, account setup or publication was performed.

## Delivered

Full task viewing/editing, all statuses/priorities, description, civil and timed
due values, effort estimates and provenance timestamps; reusable tags with
rename/delete and independent membership; ordered milestones with independent
completion; guarded saves, soft deletion, status undo and deletion undo with a
tombstone precondition; destructive bulk confirmation.

Token search, combined status/tag/priority/date/undated/overdue filters, any/all
tags, status/due-day/tag/priority groups and due/priority/created/title/effort
sorts; Today, Upcoming, Overdue and All Tasks; versioned saved views with
create/update/delete/select and a shared default persisted across restarts.
Malformed views remain recoverable without blocking tasks. Dark responsive
sidebar/drawer/editor, priority labels/icons, keyboard shortcuts, 200% text,
local-save feedback and failed-save draft retention are implemented.

Every domain mutation remains atomic with journal, sequence, history and
notification-dirty intent. Account writes still fail atomically. See the
[offline behavior and command contract](../architecture/phase-2-offline.md)
for semantics, limitations and the expanded guest command vocabulary.

## Exact checks and results

Commands ran from the repository root in PowerShell. `flutter` below resolves to
`.tools/flutter/bin/flutter.bat`; `dart` to `.tools/flutter/bin/dart.bat`.
That ignored SDK location remains optional on other machines.

| Command/check | Actual result |
| --- | --- |
| `flutter --version` | Flutter 3.47.6, Dart 3.13.5; framework 5fc346839b |
| `flutter pub get` | Pass; pinned timezone 0.11.1 and transitive http 1.6.0 added to lockfile |
| `flutter pub get --enforce-lockfile` | Pass |
| `dart run build_runner build` | Pass, 93 seconds; committed database.g.dart unchanged |
| `dart format --output=none --set-exit-if-changed lib test tool` | Pass, zero changes |
| `flutter analyze` | Pass, no issues |
| `flutter test test/local_database_test.dart test/domain_test.dart test/schema_test.dart --reporter expanded` | 14 passed |
| `flutter test test/widget_test.dart --reporter expanded` | 3 passed |
| `flutter test test/phase2_repository_test.dart test/phase2_query_test.dart --reporter expanded` | Initial completed batch: 24 passed; subsequent SQLite projection/dependency test is included in the final suite |
| `flutter test test/phase2_widget_test.dart --reporter expanded` | Initial completed batch: 7 passed; subsequent failed-view-save retry test is included in the final suite |
| `flutter test --reporter expanded` | **50 passed**: original 17 plus 33 new tests |
| `flutter test tool/render_preview.dart --reporter expanded` | **3 renders passed**: 1100×760 list, 390×844 list, 800×1200 editor; visually inspected |
| `git diff --exit-code -- lib/data/local/database.g.dart drift_schemas` | Pass; generated database and retained schema unchanged |
| `flutter build windows --release` | **Blocked/fail**: no suitable Visual Studio toolchain |
| `flutter build apk --debug --target-platform android-arm64` | **Fail**: Flutter selects Java 11.0.15; Gradle 9.3.1 requires JVM 17+ |
| `./android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64 --no-daemon` with the JDK override below | **Pass**, BUILD SUCCESSFUL in 1m 23s |
| `C:/Users/ipar5/AppData/Local/Android/sdk/platform-tools/adb.exe devices` | No connected Android devices |
| `Get-FileHash build/app/outputs/flutter-apk/app-debug.apk -Algorithm SHA256` | Hash below |
| `git diff --check` | Pass after normalizing documentation line endings/EOF |

For the successful Gradle retry, the same PowerShell process first executed
`$env:JAVA_HOME = (Get-Content .tools/android-java-home.txt -Raw).Trim()`.
It uses the existing local Microsoft JDK 21.0.12.1+1. No global Flutter JDK
setting, PATH or Visual Studio installation changed. Gradle reports existing
AGP/Kotlin/Gradle deprecations; future Gradle 10 compatibility remains work.
No Windows Phase 2 binary was produced.

Intermediate checks caught timezone API differences (Duration offsets and the
special UTC location), lint issues, test import/scrolling issues and a missing
priority font glyph in the first preview. These were corrected before final
passing checks. The initial native command failures remain reported above.

## Meaningful coverage

Real SQLite tests cover full edits and field patches; independent milestone
completion/order/deletion; reusable normalized tags and membership removal;
deduplicated bulk deletion, hidden children, tombstones and guarded restore;
stale editor/foreign milestone rejection; and late child-journal failure rolling
back the parent. Fault injection covers tag/view/default/delete/restore commands
and compares complete before/after state including sequence/history/dirty rows.
Saved defaults, malformed views, account guards and invalid fields are tested.
File close/reopen preserves tasks, timed instants, steps, tags, views, metadata
and journal content. Existing v1 schema/snapshot, backup and downgrade tests pass.

Query tests cover AND tokens/dimensions, OR choices, any/all tags, built-ins,
inclusive due bounds, undated tasks, reversed null placement, priority/ID tie
breaking, normalized title order, tag duplication/unique counts, fixed grouping
and malformed specs. A SQLite stream test verifies a committed edit changes the
query projection and checks membership dependencies on parent operations.

Time fixtures cover New York/Auckland gaps and folds, explicit later fold choice,
Lord Howe's half-hour gap, invalid dates/times, civil-day travel invariance and
UTC/device-day boundaries. This is host IANA resolution evidence, not native
clock-change testing or recurrence/reminder implementation.

Widgets exercise capture/completion/reopen, full edits, failed detail-save retry,
filter validation, view update/default/delete, failed view-name retention,
grouped bulk selection/confirmation/undo, keyboard capture, empty search, and
390px/200% editor/filter layouts. Actual Flutter renders use synthetic SQLite:

- [Desktop list](../screenshots/phase-2-1100.png)
- [Narrow list](../screenshots/phase-2-390.png)
- [Task editor](../screenshots/phase-2-800.png)

## Local artifact

`build/app/outputs/flutter-apk/app-debug.apk`

- Size: **102,574,785 bytes**.
- SHA256: `7bc233c992572238426f464a8c6231694b47b05529badff4cba382cbb786f6c0`.
- Debug output from the working tree; not a published release, signed production
  package, installed-device result or Windows MSIX.

## Remaining acceptance and limitations

1. Install offline on Android, exercise all flows, kill/restart the process and
   verify tasks/defaults. No device was connected.
2. Add Windows C++ prerequisites, compile these changes and verify installed
   launch/persistence and packaging. Hosted Windows evidence is Phase 1 only.
3. Check TalkBack/Narrator, native scaling, keyboard/focus, date/time entry,
   sleep/resume and OS clock/zone changes on installed targets. Widget tests and
   screenshots do not establish these behaviors.
4. Keep Phase 1 secure-storage and notification feasibility gates visible.
   Accounts/sync remain Phase 3; recurrence/calendar/reminders remain Phase 4.
   No server integration, network transport or notification delivery is claimed.
5. Queries project a whole consistent SQLite snapshot in Dart, with lazy list
   rendering. No SQL pushdown, FTS, pagination or large-workspace performance
   measurement. Preserve tested semantics when scaling this implementation.
6. Entry zones are explicit and start at UTC; display uses the device zone.
   Views refresh on resume and every minute, so date/deadline transitions can
   appear up to one minute later. Bundled IANA data is version 2025c.
7. Undo covers in-session deletion/status actions. No persistent trash,
   arbitrary edit-history restoration or portable export/import UI. There is
   no adjustable split pane/layout preference; the implemented persistent
   preference is the shared default view. Device storage remains separate.
8. No real disk-full, power loss, interrupted physical migration, installed
   native upgrade or Phase 2 hosted CI was tested. Schema stayed at v1: retained
   compatibility is verified, not a fictitious v1→v2 upgrade.

Next: review local changes and close installed-platform gates. Phase 3 requires
real accounts/two-device sync and recovery before recurrence/reminder work.

## Windows launch follow-up — 5 October 2026

The user requested opening the app and explicitly authorized installing the
missing Windows prerequisites. Modified the existing Visual Studio Build Tools
2026 18.3.2 installation using its Microsoft installer:

```text
setup.exe modify --installPath "C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools" --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended --passive --norestart
```

The installer was launched elevated with `Start-Process -Verb RunAs`. Existing
workloads were preserved; no restart was requested. This added the compiler,
CMake tools, Windows SDK and recommended workload dependencies. Afterward:

- `.tools/flutter/bin/flutter.bat doctor -v`: Visual Studio check passed,
  Windows SDK 10.0.26100.0 detected. The Android Java 11 warning is unchanged.
- `.tools/flutter/bin/flutter.bat build windows --release`: **passed in 63.8s**.
- Started `build/windows/x64/runner/Release/dourstuff.exe` in its release
  directory with a normal visible window. `Get-Process` reported a responding
  process, window title `dourstuff`, and a nonzero main-window handle.
- Executable SHA256:
  `ddc8de4e08cb15784652ed20c7f126b0daba22ec429cb3fb36a39a00330b20ec`.

The app was left open for the user to test. This supersedes the earlier local
Windows toolchain/compile blocker and establishes an unpackaged window launch.
It does not establish successful interactive task operations, process-restart
persistence, accessibility, signed MSIX installation or notification behavior.
No application source changed during this launch follow-up, and nothing was
pushed or published. Keep the executable with its generated DLLs/data folder.

## Capture and editor refinement — 5 October 2026

User feedback: due date should accompany the title during capture; the separate
Add with details flow exposed too much at once. Capture now groups title, due
date and Add task in one area (one row on desktop, wrapping on narrow/large-text
layouts). Dates offer Today, Tomorrow, a calendar with text-entry mode, and
removal. Dates remain optional. Title and date commit through one existing
SQLite saveTask transaction; success clears both inputs and failure retains both.

The editor initially shows title and due date, with Add time available for a
selected date. Notes, status, priority, estimate, tags, milestones and metadata
are collapsed under More details. Collapsing keeps draft values. Existing timed
deadlines still show their time and zone. No schema or command contract changed.

Checks for this refinement:

- `.tools/flutter/bin/dart.bat format --output=none --set-exit-if-changed lib test tool`:
  **passed**, 26 files, zero changed.
- `.tools/flutter/bin/flutter.bat analyze`: **passed**, no issues (6.8s).
- `.tools/flutter/bin/flutter.bat test --reporter expanded`: **55 passed**.
  Five added widget scenarios exercise date capture and a single journal entry,
  rollback/draft retention/retry, custom date cancellation/entry/removal,
  preservation of collapsed details, and timed/date-only/undated editor changes.
  Existing SQLite, query, failure recovery and 200% text checks still pass.
- `.tools/flutter/bin/flutter.bat test tool/render_preview.dart --reporter expanded`:
  **3 passed**. Regenerated and visually inspected the 1100px and 390px home
  previews and 800px editor preview in `docs/screenshots/phase-2-*.png`.
- The first targeted widget run had one failing new assertion because it queried
  a nonexistent `changes_json` column. Corrected the test to inspect the existing
  `envelope_json`; the targeted rerun and final full suite passed.
- `.tools/flutter/bin/flutter.bat build windows --release`: **passed in 28.5s**.
- The previous app process was already closed. Opened the rebuilt release
  directory's `dourstuff.exe`; process 48068 reported `Responding=True`, window
  title `dourstuff` and a nonzero window handle. Left it open for user testing.
- `git diff --check`: **passed**.

These are host/widget results. Native interaction, accessibility and Android
installation gates remain open; earlier Android artifacts predate this UI change.
No push, deployment or publication was performed.

## Collapsible search refinement — 5 October 2026

Search initially occupies a compact button in the filter toolbar. Clicking it
expands and focuses the input. Collapse search returns focus to the button and
preserves the query/results; the collapsed button reads Search (active) while
search text is applied, including saved-view searches. No data contract changed.

Checks from the repository root using the pinned local SDK:

- `.tools/flutter/bin/flutter.bat pub get --enforce-lockfile`: **passed**.
- `.tools/flutter/bin/dart.bat run build_runner build`: **passed**.
- `.tools/flutter/bin/dart.bat format --output=none --set-exit-if-changed lib test tool`:
  **passed**, 26 files, zero changes.
- `.tools/flutter/bin/flutter.bat analyze`: **passed**, no issues.
- `.tools/flutter/bin/flutter.bat test test/phase2_widget_test.dart --reporter expanded`:
  **13 passed**. Updated existing scenarios check initial collapse, input focus,
  retained text/results after collapse/reopen and a saved default search.
- `.tools/flutter/bin/flutter.bat test --reporter expanded`: **55 passed**.
- `git diff --exit-code -- lib/data/local/database.g.dart drift_schemas`:
  **passed**, generated database/schema unchanged.
- Initial `.tools/flutter/bin/flutter.bat test tool/render_preview.dart --reporter expanded`:
  **failed** accessing `build/native_assets/windows/sqlite3.dll` while native
  build/test commands overlapped. Retrying serially after those commands finish.

Native interaction/accessibility and installed-platform acceptance remain open.
Android compilation was not repeated for this presentation-only refinement.

## Phase completion review — 9 October 2026

Reviewed the current working tree at HEAD
`08826fd1355757873368d3f9227c70a4e8001461`, including the pre-existing uncommitted
collapsible-search change and its widget tests. Compared the Phase 2 prompt and
accepted proposal section 13 with task/query/time code, repository transactions,
UI flows and tests. No missing core Phase 2 feature or blocking source defect was
identified in this review. This is not a claim that every native path was tested.
Preserved the existing source/test changes; no application code changed during
this review.

The user explicitly confirmed Windows testing included offline editing, fully
closing/reopening the application, and persistence of tasks and the default
saved view. This is user-reported acceptance evidence; exact tested executable,
Windows version and device details were not supplied. It does not establish
fresh installation, abrupt process-kill recovery, screen-reader behavior or MSIX
installation. `adb devices -l` found no Android device.

Fresh checks from the repository root (the optional pinned SDK is under
`.tools/flutter/bin`; these commands use its `.bat` launchers):

| Exact command | Result |
| --- | --- |
| `.tools/flutter/bin/flutter.bat --version` | Flutter 3.47.6 / Dart 3.13.5; framework 5fc346839b |
| `.tools/flutter/bin/flutter.bat pub get --enforce-lockfile` | Pass; lockfile unchanged |
| `.tools/flutter/bin/dart.bat run build_runner build` | Pass; zero outputs written |
| `.tools/flutter/bin/dart.bat format --output=none --set-exit-if-changed lib test tool` | Pass; 26 files, zero changed |
| `.tools/flutter/bin/flutter.bat analyze` | Pass; no issues, 46.2s |
| `.tools/flutter/bin/flutter.bat test --reporter expanded` | **55 passed** |
| `.tools/flutter/bin/flutter.bat test tool/render_preview.dart --reporter expanded` | **3 passed**; all three generated previews visually inspected |
| `git diff --exit-code -- lib/data/local/database.g.dart drift_schemas` | Pass; retained schema and generated code unchanged |
| `.tools/flutter/bin/flutter.bat build windows --release` | Pass; 16.6s; no new native interaction test |
| `./android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64 --no-daemon` | Pass; BUILD SUCCESSFUL in 1m 15s, exit 0; session JDK 21 override as below |
| `C:/Users/ipar5/AppData/Local/Android/sdk/platform-tools/adb.exe devices -l` | No connected devices |
| `Get-FileHash build/app/outputs/flutter-apk/app-debug.apk -Algorithm SHA256` | Hash below |
| `git diff --check` | Pass |

The Android command used
`$env:JAVA_HOME = (Get-Content .tools/android-java-home.txt -Raw).Trim()`
in the same PowerShell process, as in the original successful build. No global
Java/Flutter setting changed. The existing AGP/Kotlin/Gradle deprecation warnings
remain; the direct `flutter build apk` Java-selection issue was not retested or
claimed fixed.

Current debug APK: `build/app/outputs/flutter-apk/app-debug.apk`,
**102,580,888 bytes**, SHA256
`2a362ba53fccd2e05834637ef68408bab70f7dbdce9b4615011e23d0d24ed151`.
This artifact includes the current capture/editor/search refinements and is
ready for Android acceptance testing. It was not installed or published.

The successful serial preview run closes the unresolved render failure in the
5 October collapsible-search entry. Earlier failures remain recorded above.

### Remaining Phase 2 acceptance and next phase

Phase 2 is feature-implemented, but its fresh-install/offline/process-restart
gate is not fully met. Phase 3 implementation was not started because the user
conditioned it on Phase 2 being finished. The next product phase is optional
accounts and real two-device sync, using the existing Phase 3 prompt.

To close the remaining core gate, use synthetic data on an Android device:

1. Record device model, Android version, app version and tested APK SHA256.
   Use a fresh test install/profile without deleting any existing personal data.
2. Disable network access before first launch. Create/edit tasks, complete and
   reopen them, delete/undo, and exercise tags, milestones, priorities and dates.
3. Exercise search/filter/sort and save a view as the startup default.
4. Fully stop the app after a successful local save and reopen while offline.
   Verify tasks, details, milestone states and the default view persisted.
5. Record expected/actual results and any failure. Also retain the native
   keyboard/scaling/accessibility and clock/zone checks listed above.

Windows fresh-install/abrupt-kill evidence and the retained Phase 1
secure-storage/notification feasibility checks are still separate open items.
Signed packaging/release acceptance belongs to the later release work; a build
alone does not satisfy it. No push, deployment or publication was performed.

## Phase 3 entry recheck — 10 October 2026

Started from clean HEAD `894766a27e7a241e5f8c8dc260e523d209220f84`.
Read AGENTS, the Phase 3 task prompt, accepted proposal/ADRs, delivery plan,
architecture diagrams, runbooks and current code/tests. Applied the sync-protocol
and database-migrations skills. The user explicitly replied **"Not completed;
keep the entry gate open"** about Android acceptance. No Android device was
connected. Phase 2 remains feature-implemented but not fully accepted; Phase 3
implementation was therefore not started. Only documentation changed.

Fresh checks from the repository root, using the optional pinned SDK:

| Exact command | Actual result |
| --- | --- |
| `.tools/flutter/bin/flutter.bat --version` | Pass: Flutter 3.47.6, Dart 3.13.5, framework 5fc346839b |
| `.tools/flutter/bin/flutter.bat pub get --enforce-lockfile` | Pass; lockfile unchanged |
| `.tools/flutter/bin/dart.bat run build_runner build` | Pass; 5s, zero outputs written |
| `.tools/flutter/bin/dart.bat format --output=none --set-exit-if-changed lib test tool` | Pass; 26 files, zero changed |
| `.tools/flutter/bin/flutter.bat analyze` | Pass; no issues, 8.4s |
| `.tools/flutter/bin/flutter.bat test --reporter expanded` | **55 passed**, including real SQLite persistence/rollback/profile guards, v1 schema and widget checks |
| `.tools/flutter/bin/flutter.bat build windows --release` | Pass; 21.3s; incremental build, no app launch or interaction |
| `./android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64 --no-daemon` | Pass; BUILD SUCCESSFUL in 1m 9s; exit 0 |
| `C:/Users/ipar5/AppData/Local/Android/sdk/platform-tools/adb.exe version` | 1.0.41 / 31.0.2-7242960 |
| `C:/Users/ipar5/AppData/Local/Android/sdk/platform-tools/adb.exe devices -l` | Empty device list |
| `git diff --exit-code -- lib test pubspec.lock drift_schemas` | Pass; application, tests, generated database, lockfile and snapshots unchanged |
| `Get-Item build/app/outputs/flutter-apk/app-debug.apk,build/app/outputs/apk/debug/app-debug.apk,build/windows/x64/runner/Release/dourstuff.exe` and `Get-FileHash` on those paths with `-Algorithm SHA256` | Artifact metadata below |
| `git diff --check` | Pass |

Android used the same session-only override as before:
`$env:JAVA_HOME = (Get-Content .tools/android-java-home.txt -Raw).Trim()`.
No global JDK configuration changed. Direct `flutter build apk` was not rerun;
its previously recorded Java-selection failure is not claimed fixed. Builds ran
serially after host tests. Existing AGP/Kotlin/Gradle deprecations remain; this
run also warned that SDK tooling understands XML v3 but encountered XML v4.
Those warnings did not fail compilation and remain tooling maintenance work.

Current debug APK, version `0.1.0+1`, application ID `app.dourstuff.dourstuff`:
`build/app/outputs/flutter-apk/app-debug.apk`, **121,978,607 bytes**, SHA256
`854dbf2f1e18a6c4b401e812ec633e55129e2c6ae3a72a85e039209697862f40`.
The Gradle output at `build/app/outputs/apk/debug/app-debug.apk` has the same
size/hash. Use this artifact identity for subsequent acceptance; the 9 October
hash above describes an earlier artifact. This build was not installed.

Windows runner: **90,112 bytes**, SHA256
`ddc8de4e08cb15784652ed20c7f126b0daba22ec429cb3fb36a39a00330b20ec`.
This is the runner hash only; the release directory's DLLs/data are required.
An incremental build can retain the runner hash while rebuilding Dart assets.
No packaged Windows install, new interaction test, hosted CI, preview render,
native accessibility, clock-change, secure-storage or notification test ran.

Next action: connect an authorized Android test device and follow the five-step
checklist above using synthetic data and this APK. Record model/OS and actual
offline first-launch/edit/default-view/force-stop/reopen results. Preserve any
personal profile. The retained Windows fresh-install/abrupt-kill and other native
gates remain separate from prior user-confirmed Windows normal restart.

## Android emulator acceptance — 10–12 October 2026

Recorded 13 October after resuming the session. Tested the guest app at HEAD
`894766a27e7a241e5f8c8dc260e523d209220f84` with documentation-only changes at
APK build time. The later account-contract files are unused by the app and were
added after these interactions. No personal profile was cleared.

The user's original `Pixel_4_XL_API_30` emulator was 32-bit x86, unsupported by
the pinned Flutter Android build. It was left untouched. Created a separate
`DoUrStuff_API_30_x64` AVD, serial `emulator-5556`, with Google APIs Android 11
(API 30), x86_64 image revision 16, emulator 37.2.12 and WHPX. Screen was
1440×3040 at density 560. Fingerprint:
`google/sdk_gphone_x86_64/generic_x86_64_arm64:11/RSR1.240422.006/12134477:userdebug/dev-keys`.

Installed app: `app.dourstuff.dourstuff`, version `0.1.0+1`, min SDK 24,
target SDK 36, primary ABI x86_64. APK **102,584,136 bytes**, SHA256
`75f5bd8a21810f9bb8bfa36d02b3bb934d810b97edf929eb7b2ad389dc9b1ba6`.
Preserved locally as ignored `.tools/phase-2-accepted-x64.apk`; later builds can
replace the usual build output. ADB version remained 1.0.41 / 31.0.2-7242960.

Commands below used the machine's SDK under
`C:/Users/ipar5/AppData/Local/Android/sdk`; `adb` denotes its `platform-tools/adb.exe`.
These are executed evidence, not requirements for another machine's paths.

| Command/check | Actual result |
| --- | --- |
| `cmdline-tools/23.0/bin/android.exe sdk install 'system-images;android-30;google_apis;x86_64'` | Official x86_64 image installed |
| `'no' \| & "$env:LOCALAPPDATA/Android/sdk/cmdline-tools/latest/bin/avdmanager.bat" create avd -n DoUrStuff_API_30_x64 -k '"system-images;android-30;google_apis;x86_64"' -d pixel_4_xl` | Separate synthetic-data AVD created; session JDK 21 |
| `emulator.exe -avd DoUrStuff_API_30_x64 -port 5556 -no-window -no-snapshot -no-boot-anim` | Started through hidden `Start-Process`; resumed on 12 October with retained AVD data |
| `./android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-x64 --no-daemon` | Pass on 10 October, 36s; session `JAVA_HOME` from `.tools/android-java-home.txt` |
| `adb -s emulator-5556 shell getprop sys.boot_completed`; `adb -s emulator-5556 install build/app/outputs/flutter-apk/app-debug.apk` | Boot value 1; successful fresh installation |
| `adb -s emulator-5556 shell svc wifi disable`; `adb -s emulator-5556 shell svc data disable` | Disabled before first app launch; `settings get global wifi_on` and `mobile_data` both 0 |
| `adb -s emulator-5556 shell ip route get 1.1.1.1` | Expected exit 1, `Network is unreachable` on 12 October |
| `adb -s emulator-5556 shell am force-stop app.dourstuff.dourstuff`; `adb -s emulator-5556 shell am start -n app.dourstuff.dourstuff/.MainActivity` | Process 3452 stopped (`pidof` empty); relaunch process 5657; saved state restored offline |

UI actions used `adb shell input` and fresh `uiautomator dump` observations;
the ignored `.tools/android-ui.ps1` helper selected unique labels and saved a
screenshot. All data was synthetic.

| Scenario | Observed result |
| --- | --- |
| Fresh launch with networking disabled | Empty usable guest app; no account required |
| Create/edit | `Offline test task`, Tomorrow (2026-10-11), notes, high priority, 25-minute estimate and `Acceptance` tag saved |
| Milestone and task status | `First step` completed; task completed/reopened to todo while retaining 1/1 steps |
| Emulator shutdown/restart between sessions | Task and details retained on 12 October |
| Delete/undo | Confirmed deletion showed zero tasks; Undo restored task and completed milestone |
| Query and saved default | Created a second undated task; search `Offline`, high-priority/tag filters and Title sort produced one match; saved `Offline acceptance` and made it startup default |
| Force-stop/relaunch offline | Default view, search-active indicator, Title sort and single matching task restored; notes/date/priority/tag/estimate and checked milestone preserved |

After stopping the app, retained the entire guest SQLite profile with WAL/SHM:

```powershell
adb -s emulator-5556 exec-out run-as app.dourstuff.dourstuff tar -cf - files/profiles/guest > .tools/android-acceptance-profile.tar
python .tools/check_android_acceptance.py
```

PowerShell 7.6.5 preserved the native binary stream. The ignored assertion helper
read a copy, not the installed live database. `PRAGMA integrity_check` returned
`ok`, foreign-key check had no violations, schema was 1; two active tasks,
one completed milestone and the expected tag/default-view specification survived.
There were **13 guest-only local outbox rows**, contiguous sequences 1–13,
next sequence 14, 13 history rows and no remaining tombstones after undo.
Delete/restore/status/tag/milestone/view/default commands were present. All
assertions passed. The app was relaunched afterward.

![Offline saved view after force-stop/relaunch](../screenshots/phase-2-android-restart.png)

Setup failures retained: the older SDK wrapper split the semicolon package name
and reported missing packages despite exit 0; a guessed `android.bat` path was
absent. The newer `android.exe` command succeeded. An early APK install before
boot completion failed `Can't find service: package`; it succeeded after the
boot check. An initial Delete dialog was cancelled; only the later confirmed
delete/undo counts as acceptance. SDK XML/deprecation warnings remain.

On 12 October, the user explicitly selected **"Use emulator evidence; proceed
with local Phase 3"**. This closes the entry gate for authorized local Phase 3
work. It does not close physical Android acceptance, Windows fresh-install/
abrupt-kill, native accessibility/scaling/keyboard, travel/clock changes,
secure storage, notifications, signed packaging or real disk-full/power-loss
gates. No account sync, hosted CI or notification behavior was tested here.

## Design refresh (re-plan track D1) — 20 December 2026

Scope: presentation only. No schema, command, repository or sync change.
Branch `claude/replan-design-refresh` from `origin/main` at
`8b20ee4e4dd3d2da6a453bfa74bb0ca7c3dc8e4a`, in an isolated worktree.

- `lib/app/theme.dart` now holds the dark theme, shared radii and an
  `AppTokens` theme extension for priority, success, danger and muted colours.
- `lib/app/task_tile.dart` replaces the inline task row. Rows show a round
  priority-coloured checkbox, relative due labels (exact value in a tooltip),
  and compact labelled facts for status, priority, estimate, steps and tags.
  The "To do" line and "none priority" text were removed as noise.
- Navigation shows open-task counts per built-in view. The heading shows the
  date with open and closed counts. Content width is capped on wide windows.
- Editor and filter screens inherit the theme only; their layout is unchanged.
- Review follow-up: facts wrap instead of truncating, control borders use the
  stronger outline colour, and round checkboxes are scoped to task rows.

| Check | Result |
| --- | --- |
| `flutter pub get --enforce-lockfile` | Passed |
| `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib` | 0 changed |
| `flutter analyze --no-pub` | No issues |
| `flutter test --no-pub` | All tests passed, including the 200 percent text-scale checks and new due-label tests |
| `flutter test --no-pub tool/render_preview.dart` | 3 renders regenerated in `docs/screenshots` |

Not run locally: Android and Windows builds (left to the PR's native CI jobs).
Not verified: any installed device, screen reader behaviour or real fonts; the
renders use synthetic data and the test font, so bold text is synthesized.

