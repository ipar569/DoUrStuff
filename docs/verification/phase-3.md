# Phase 3 verification

Newest first. Only the top **Current handoff** describes the present state;
each later section is retained evidence as of its date. When adding a handoff,
prepend it, rename the previous one to **Handoff** and update links to it.
Evidence from 9–29 October 2026, including the original acceptance ledger,
is in the [Phase 3 archive](phase-3-archive.md).

## Current handoff — 0.2.0+7 acceptance (B5), 2 January 2027

**Partly accepted.** This continues [the published build](#handoff--signed-0207-r1-1-january-2027).
The Windows tests used the published files. The Android build below is for
the emulator only. No hosted configuration changes or publication.

| Check | Result |
| --- | --- |
| `gh release view v0.2.0 --json isPrerelease,assets`, `Get-FileHash`, `dart run tool/verify_release.dart v0.2.0` | Pre-release. SHA-256 matched for all five assets including the checksum file. Version and changelog check passed. |
| Hosted Auth, GET without following redirects | `/auth/v1/settings` returned 200. Google and GitHub enabled. The enabled providers differ from the [runbook](../runbooks/backend.md#deploy). Both `/auth/v1/authorize?provider=google` and the GitHub equivalent returned 302 to the provider. A bare `/auth/v1/callback` returned 303 to localhost port 3000. The fallback is still unusable. |
| Google Auth Platform, Audience | Owner checked in Chrome and reported **Testing**. Public access unverified. Keep the warning in the release notes. |
| Windows 11, `Get-AppxPackage *dourstuff*`, `Expand-Archive`, `Get-FileHash` | 0.2.0.7 installed. All 28 files extracted from the ZIP matched their installed counterparts. Three local task profile backups passed SQLite `quick_check` before launch. After the Windows checks, all three databases passed `quick_check` and their task counts matched the backups. |
| ZIP launched from its folder, then the same executable started with a synthetic cancellation URI | Forwarder exited 0. One responsive process remained. Closed it before checking the system handler. |
| Windows shell opened the release URI with a synthetic cancellation and no pending login | Started the installed MSIX. No unpackaged open command was registered. This tests routing only. Use a [separate Windows profile](../runbooks/releases.md#checking-sign-in-before-publication) to check a real ZIP sign-in. |

Flutter 3.47.6, `git archive e3d2a7a`, `flutter pub get --enforce-lockfile`,
`flutter build apk --release --no-pub --target-platform android-x64 --dart-define-from-file=config/local.json`
(absolute path to the original config). Signed separately with the emulator
test key. `apksigner verify` passed. SHA-256
`fba46f80faa54b997db34bb773ed5f45cca5cabe52b38a405fbeba8618c52236`.

Android 13, x86_64, Pacific/Auckland. The existing AVD accepted
`adb install -r` over version code 7 while offline but stayed
`RUNNING_LOCKED` after boot. The activity could not be resolved there.
Used a clean guest AVD for these checks.

| Check | Result |
| --- | --- |
| `adb install --no-incremental`, `adb shell am start -W -n app.dourstuff.dourstuff/.MainActivity` | Installed. Airplane mode was on but a default network still showed immediately before installation. Three launch waits timed out, including after reboot. The app eventually opened each time. One other offline cold launch reported 8.8 s. |
| `adb install --no-incremental -r` with no default network, then `adb reboot` | Same-version reinstall succeeded. Guest task still present after the offline reboot. No version upgrade tested. |
| Offline `ACTION_SEND` via adb with synthetic plain text, Save, `adb shell am force-stop app.dourstuff.dourstuff`, reopen, unsolicited `ACTION_VIEW` on the release callback | New task opened for review. After save and restart the guest task was still there. Android delivered the link to the running activity. The app stayed signed out. |
| Drag the task in both directions using the emulator window | No visible change. Swipe and Undo unconfirmed on this build. |
| Back up to Downloads, reopen, overwrite and reopen | Both previews recognized one existing task. With the picker open, `adb shell am kill app.dourstuff.dourstuff` stopped the process. Choosing a new file then showed “The backup was not saved”. Only the old file remained, with the same SHA-256. |
| Reconnect and choose Google | Both providers offered. No secure lock on this fresh AVD. Sign-in stopped with the screen lock and connection notice. |
| Notifications | Android asked for permission. No answer given. Denial, allowance, closed delivery, tap, snooze, restart and reboot untested here. Windows open and closed delivery untested this session. |

On the same archived source, `dart run build_runner build` passed and
generated Dart matched the checkout. `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib`
changed no files. `flutter analyze --no-pub` clean. `flutter test --no-pub -r expanded`
passed 735, skipped the opt-in scale measurement. `flutter build apk --debug --no-pub`
and `flutter build windows --release --no-pub` passed.

### Next

1. Owner to review the hosted fallback, enabled providers and Google audience.
2. Complete fresh sign-in with the same test account on the MSIX and a
   device running Android with a secure lock configured and the screen unlocked. Finish the
   [device session](../runbooks/two-device-testing.md), including pending
   edits, sign-out, guest isolation, TalkBack and the notification matrix.
   The 20 changes and conflict result still belong to
   [earlier builds](#handoff--b5-device-session-s5-r1-30-december-2026).
   Emulator evidence is accepted. The signed ARM64 APK remains untested.
3. Verify a browser return to an extracted ZIP without the MSIX registered.
   No fresh sign-in was verified on either Windows distribution here.

## Handoff — signed 0.2.0+7 (R1), 1 January 2027

Built once from `main` at `e3d2a7a` (PR 83), signed with the same keys as
0.2.0+6, and published the same day as 0.2.0.

| File | SHA-256 |
| --- | --- |
| Windows ZIP | `4bc0c798e4425056c783d112044ac865ea6aa4b518024c683774d35fda56633a` |
| APK 0.2.0+7 | `52724ff8c96ba9de382c7e015c7e680537652e7b7972cd3b88e1d3b3e0e9aa20` |
| MSIX 0.2.0.7 | `b4af244b51dd1015703a54b0a8473b25b647441ef65f492f51bb9a33915938a7` |
| `DoUrStuff.cer` | `76bd42b1969fc768a8025bf74de9da315886444e77c2c938b9f10034ac14c89f` |

File checks: hashes and signatures valid, APK for arm64-v8a only with
versionCode 7, no credential files and no privileged key in any, no private
key in the certificate file.

| Check | Result |
| --- | --- |
| MSIX 0.2.0.7 installed over 0.2.0.6 on the PC | Record counts of all three databases and the guest tasks unchanged, still signed in with Google, sync completed |
| Taskbar at 125% scaling, dark | The new icon, sharp, full size and without a plate |

**Not run:** any new sign-in completed by 0.2.0+6 or 0.2.0+7, a sign-in that
returns to a ZIP copy (skipped by the owner), a complete Google sign-in on
Android, the 0.2.0+7 ZIP started from its folder, and the signed APK on any
device. The emulator ran the first commit of PR 83 in a build of its own; the
second changed only Windows icon sizes and documents.

### Published

[DoUrStuff 0.2.0](https://github.com/ipar569/DoUrStuff/releases/tag/v0.2.0),
marked as a pre-release, on 1 January 2027 with the owner's authorization. Tag
`v0.2.0` is on `4c5d722`; since `e3d2a7a` only documents changed. The tag's
[workflow](https://github.com/ipar569/DoUrStuff/actions/runs/53043823903) passed
every check and made the draft. Its unsigned files were replaced by the files
above and `SHA256SUMS.txt`. Downloaded again without an account after
publication, all four match these hashes.

The owner published without three things the
[runbook](../runbooks/releases.md#publishing) asks for: a sign-in from an
extracted ZIP, a device session on these files and an emulator build of the same
commit. None is claimed as passed.

### Next

1. The owner publishes Google's consent screen, so that people other than its
   test users can sign in with Google, and sets a real Site URL in the hosted
   project. Then remove the note on Google from the release.
2. The first new sign-in with the published files, and the APK on a phone.

## Handoff — an icon of its own, 1 January 2027

Branch `claude/logo`, version 0.2.0+7, not signed yet. The app still had
Flutter's stock icon. The owner asked for a better one before publication and
chose a D that is a checkbox with its check.

- `lib/app/logo.dart` draws it for the app bar; `tool/render_logo.dart` writes
  the Windows icon and Android's images from the same shapes. Android's
  adaptive, themed and notification icons are vectors of the same shapes.
- The MSIX now holds the icon for taskbars at 100, 125, 150 and 200% scaling, without the small plate
  Windows puts behind it otherwise, and the index Windows needs to find them.

| Check | Result |
| --- | --- |
| `flutter test`, `flutter analyze` | 735 passed, 1 skipped; no issues |
| Windows release build, unsigned test package | All 35 images are in the package's index, each size with its form for light and dark taskbars |
| Android 13 emulator, release build for its processor with a debug key, installed over 0.2.0+6 | Tasks kept; the icon shows in the app list and the app bar, and a reminder set there arrived with the notification icon |

**Not run:** the icon on the Windows taskbar from an installed package, the
themed icon on Android, a reminder set by an older version that comes due before
the updated app is opened (it uses the launcher icon), and any signed 0.2.0+7 file.

### Next

1. Build the signed files as 0.2.0+7, which replace 0.2.0+6 for publication,
   and install them on the PC.
2. Publication (R1): the owner allowed publishing 0.2.0 on GitHub without the
   sign-in from an extracted ZIP that the
   [runbook](../runbooks/releases.md#publishing) asks for, then asked for the
   icon first. Ask once more when the new files are ready.
3. Left to the owner: a real Site URL in the hosted project, and publishing
   Google's consent screen.

## Handoff — signed 0.2.0+6 (R1), 1 January 2027

Built once from `main` at `6b41a35` (PR 81) with the owner, signed with the
same keys as 0.2.0+5. Nothing was published.

| File | SHA-256 |
| --- | --- |
| Windows ZIP | `7e20a3882686e3afe4d9f9498d77251eaa4bc959227fdc707019ef0a8c3cde9d` |
| APK 0.2.0+6 | `61d8d75c6cfeeab7bfa8c5817268f3ae20f23720d92b4d2f97748f158a630715` |
| MSIX 0.2.0.6 | `5246057c3313564245b7725a6bf971085a08be76830022ee607509a53f46f22d` |
| `DoUrStuff.cer` | `76bd42b1969fc768a8025bf74de9da315886444e77c2c938b9f10034ac14c89f` |

File checks: hashes and signatures valid, APK for arm64-v8a only with
versionCode 6, no credential files and no privileged key in any, no private
key in the certificate file.

| Check | Result |
| --- | --- |
| Google sign-in on the PC, started from an unsigned test copy extracted from a ZIP | The owner signed in. It opened a new, empty account next to the GitHub one, which was unchanged. The owner chose not to move its tasks |
| Which app got that sign-in | The installed 0.2.0+5, so this older version completed it, although the test copy had registered itself. With both on one PC the installed app gets the link |
| 0.2.0+5 removed, the final ZIP extracted and started | Data unchanged, still signed in with Google |
| MSIX 0.2.0.6 installed after that | Data unchanged, still signed in |
| Add and delete a test task in the installed app | Both synced, the addition in about 0.6 seconds |
| Second start | The same process and one window |
| Android 13 emulator, build of the same code for its processor with a debug key, over 0.2.0+4 | The task was kept; a new task survived a restart; **Sign in** offers Google and GitHub and opens the browser |

**Not run:** any new sign-in completed by 0.2.0+6 itself, in the installed app
or in a ZIP copy on a PC without it (the owner skipped the latter), a complete Google sign-in on
Android (the browser's first-run terms were not accepted), a GitHub sign-in
with this version, the MSIX as an upgrade over 0.2.0+5 (that one was removed
first), and the signed APK on any device.

### Next

1. One new Google sign-in in the installed 0.2.0.6.
2. The owner approved the [privacy page](../privacy.md) and the release notes
   on 1 January 2027; the notes on sign-in were corrected after that. Left to the owner: a real Site URL in the hosted project,
   and publishing Google's consent screen, which asks for a homepage and a
   privacy policy.
3. Publication (R1) only when the owner authorizes it, with these files. The
   [runbook](../runbooks/releases.md#publishing) asks for a sign-in from an
   extracted ZIP and a device session on the published files first; the owner
   decides to run them or to publish without.

## Handoff — sign-in with Google (S4), 1 January 2027

PR 80, merged on 1 January 2027 (branch `claude/social-sign-in` from `main` at
`76845f8`). The owner wants the
release to sync with the hosted project, with everyday sign-in instead of only
GitHub.

- **Sign in** in the account menu asks: Google or GitHub. A build can name the
  ones its backend has turned on (`DOURSTUFF_SIGN_IN`).
- The browser asks which account to use, also after signing out in the app.
- The callback, the sign-in record, the server and its migrations are
  unchanged. An installed app stays signed in.
- A sign-in chosen after an earlier one has completed no longer replaces the
  opened account.
- A calendar test failed from 1 January, on `main` too: in a month of six
  weeks it scrolled the view switch instead of the page. The test is fixed; the
  calendar was right.

Checked by tests only: 729 passed, 1 skipped, and that calendar test failed;
it passes since its fix, with the other calendar tests. The hosted project
passes the account question on to GitHub and reports Google as not enabled.
The owner has since turned Google on, and the project now sends the browser to
Google's page. **Not run:** a complete sign-in through Google, and one through
GitHub with this change.

The owner also decided for the release: the Windows files are the MSIX and a
ZIP, and the emulator is accepted in place of a phone for the published
Android file, which the release notes must say.

### Release files (branch `claude/release-files`)

Version 0.2.0+6, not built yet. The release script also makes the Windows ZIP
and exports the public certificate. A copy from the ZIP could not have
finished a sign-in, because only the package tells Windows who opens the
link; such a copy now registers itself when a sign-in starts. Checked by a
test that writes and reads a synthetic registry entry on Windows. **Not run:**
a sign-in from a ZIP copy. The release notes and a [privacy page](../privacy.md)
are drafts for the owner to approve.

### Next

1. Sign in with Google on the PC, also from an extracted ZIP, and on the
   emulator.
2. The owner sets a real Site URL in the hosted project.
3. Release files and notes. Publication (R1) only when the owner authorizes it.

## Handoff — GitHub Cancel skipped (S5), 1 January 2027

The owner chose to skip the last open check of the device session: pressing
**Cancel** on GitHub's page. It was **not run and is not claimed as passed**.
Partly covered by: a test in which the sign-in is refused, and on 22 December
a simulated refusal sent through the Windows link handler to a debug build. On
Android only the synthetic profile probe covered a cancellation. Nothing was
built, installed or run for this entry.

No check of the device session is waiting any more. Those that never ran are
marked so in the entries below; signed 0.2.0+5 runs on the owner's PC.

Before publication, the [release runbook](../runbooks/releases.md#publishing)
asks that the device session passed on the files to be published. That is not
so for 0.2.0+5: its APK has run on no device, and the 20 changes ran with
0.2.0+2 on the PC and another build on the emulator. Accepting the emulator
and skipping **Cancel** did not waive this.

### Next

1. The owner sets a real Site URL in the hosted project.
2. Publication (R1), only when the owner authorizes it. First, the owner
   decides whether the signed files are run through the session, or published
   without that; then the runbook's other steps.

## Handoff — signed 0.2.0+5 on the PC (R1, S5), 31 December 2026

Built once from `main` at `1ae6a7a` with the owner, signed with the same keys
as 0.2.0+4, and installed on the owner's PC over it. Nothing was published.

| File | SHA-256 |
| --- | --- |
| APK 0.2.0+5 | `164ab3dd521cac903a4dfaa5641e15e20603ac08215f281e1e162a79b65d3b6a` |
| MSIX 0.2.0.5 | `1720680544d7ae4c695005e2b68e14d4db35759cef6e472be458a9406096287d` |

File checks: hashes and signatures valid, APK for arm64-v8a only with
versionCode 5, no credential files and no privileged key in either.

| Check on the PC, signed MSIX | Result |
| --- | --- |
| Install over 0.2.0.4 with the app closed, data folder copied first | Row counts and the guest tasks' hash unchanged after the install and the starts below; still signed in |
| Start again with the window minimized | The same process came to the front, one window, the account stayed open |
| Start again 0 and 100 ms after closing | The first process ended and one new window opened each time |
| Add a test task and watch the sidebar | "Nothing waiting to sync", "1 change not synced yet", and "Nothing waiting to sync" again about 0.7 seconds later |
| Delete the test task | Acknowledged by the server |

Not run: the signed APK on any device, **Cancel** on GitHub's page, a second
start from a notification, as administrator or from another Windows session,
the missing divider on a task from another device, a screen reader on Windows,
and TalkBack after the last colour and animation change of **More details**.

## Handoff — one window and an honest sidebar (S5), 31 December 2026

Branch `claude/one-window` from `main` at `54db399`, version 0.2.0+5, which is
not signed yet. Fixes both flaws of the
[offline check](#handoff--adding-offline-on-the-pc-s5-31-december-2026).

- On Windows a second start shows the window already open and ends. If that
  window is closing, the new process waits and takes its place. Sign-in links
  still go to the open window. Copies in different folders, such as a
  development build next to the installed app, still count as different apps.
- The sidebar says how many changes are not synced yet, or "Nothing waiting to
  sync". It does not claim that changes from other devices have arrived.
  A change that waits for a keep mine / keep theirs choice counts too.
- The message after an account is closed by another process no longer says only
  that it was signed out.

| Check | Result |
| --- | --- |
| `dart format …`, `flutter analyze --no-pub` | 0 changed, no issues |
| `flutter test --no-pub` | 729 passed, 1 skipped |
| Release build with sync on the owner's PC, unpackaged and unsigned: start again with the window minimized | The window came to the front, the second process ended, the account stayed open |
| Start again through a folder link (junction) | The open window was shown, also when the first start used the link |
| Start again 0, 10, 20, 30, 60 and 150 ms after closing | The first process ended and one new window opened each time |
| Add a task and watch the sidebar | One waiting change, then none about 0.3 seconds later; the test task was deleted. Run before the wording changed; the numbers come from the same count |

Three earlier versions of the second start left no app running when it came
just after closing; the steps above found that. The review of `b34ff0b` found
the folder link, a remaining race while closing, the wording for a change that
waits for a choice, and a first start as administrator.

`tool/test_windows_package.ps1` now checks both kinds of second start on the
installed package in CI.

Not run: a second start of the signed package on the PC, one from a
notification, one while the first runs as administrator (a sign-in cannot
finish then, because Windows blocks the link to that window), and one by the same
user in another Windows session, which is not covered. If the first process
hangs after its window is gone, a second start ends after about ten seconds
without a message. The CI check of a start during closing may come after it.

## Handoff — adding offline on the PC (S5), 31 December 2026

Signed 0.2.0+4 on the owner's PC, one window, signed in to the hosted
project. The Wi-Fi was switched off for about 20 seconds with the owner's
agreement; a connection to the server failed at the start and end of that time.

| Check | Result |
| --- | --- |
| Add a task without a connection | Shown at once; one change waiting on the device; "The backend could not be reached. Changes are kept on this device; retrying." |
| Close the app and open it, still offline | The account opened with the task; the change still waiting |
| Connection back | The server acknowledged the change within about 2 seconds, without **Sync now** |
| Delete the test task, checked by hand after the script | Acknowledged by the server |

Two flaws were found, both fixed in 0.2.0+5 (see above):

- **Starting the app while it is open** opens a second window. From the code,
  it opens the same account file, which closes it in the first window. That
  window changes to the guest tasks and says "The account was signed out
  elsewhere on this device", although nobody signed out. Seen twice. In an
  earlier try the test task went to the guest tasks this way; it was deleted there and never
  uploaded. That two launches open two windows was known; the effect on an
  open account had not been seen in the app; only the sync worker's part has
  a test.
- The sidebar always says "Saved on this device and synced" in an account, also
  while a change is waiting (`lib/app/task_home.dart`). The status line above
  the tasks is right.

## Handoff — signed 0.2.0+4 on the PC (R1, S5), 31 December 2026

Built once from `main` at `95a018d` with the owner, signed with the same keys
as 0.2.0+3, and installed on the owner's PC over it. Nothing was published.

| File | SHA-256 |
| --- | --- |
| APK 0.2.0+4 | `fdefa62764220514c7b320a7e0927f6188ee6caae1fb6ac70db6d774cad0c064` |
| MSIX 0.2.0.4 | `c6c429a96e931f78859d959449d885cebf5eae7b199e8d3bae36e0f4f454f836` |

File checks: hashes and signatures valid, APK for arm64-v8a only with
versionCode 4, no credential files and no privileged key in either.

| Check on the PC, signed MSIX | Result |
| --- | --- |
| Install over 0.2.0.3 with the app closed, data folder copied first | Row counts and the guest tasks' hash unchanged after the install and the first start; still signed in |
| Add a test task, edit its description under **More details** | The server acknowledged each change |
| **More details** opens and closes, seen in two pictures and the accessibility tree | Header, summary and arrow shown; the summary names the notes once there are some |
| Close and start again | Signed in; the description was kept |
| Delete the test task afterwards | Acknowledged by the server |

Not run: the signed APK on any device, adding offline on the PC, **Cancel** on
GitHub's page, the refused-permission message on Windows (it gives no
permission answer), the missing divider on a task from another device, a screen
reader on Windows, and TalkBack after the header's last colour and animation
change.

## Handoff — two editor flaws fixed (D2, S5), 31 December 2026

Branch `claude/editor-details` from `main` at `57cb438`, still version
0.2.0+4, which is not signed yet.

- **More details** is one stop for TalkBack. Flutter's `ExpansionTile` adds a
  node on Android that only says "Collapsed" or "Expanded"; the editor now
  builds the header on `Expansible`. The header says its state after its
  name, and a tap announces the new one.
- The divider above the dates is left out when no date is known, as for a task
  from another device.

| Check | Result |
| --- | --- |
| The new header test and the extended date test, on the old code | Failed |
| `dart format …`, `flutter analyze --no-pub` | 0 changed, no issues |
| `flutter test --no-pub` | 726 passed, 1 skipped |
| Android 13 emulator with TalkBack 14.2, x86_64 release build without sync, debug key | One stop: "More details, Notes, priority, tags & milestones, Collapsed". Opening says "Expanded", closing "Collapsed"; focus stays on the header |

Two earlier versions of this change passed their tests but not TalkBack: in one
the focus moved to the whole card on opening, and in both the state was not
spoken.

After the emulator run only the header's colours and animation were changed, back to
those of `ExpansionTile`.

Not run: the divider on a device, which needs a task synced from another one,
and a screen reader on Windows.

## Handoff — a refused notification permission is explained (L3, S5), 31 December 2026

Branch `claude/blocked-reminders` from `main` at `1df0c4e`, version 0.2.0+4.
Fixes the failed check of the
[Android 13 session](#handoff--android-13-permission-and-talkback-s5-l3-31-december-2026).
`ReminderReconciler` now remembers a refusal, and its later runs keep
reporting it until notifications are allowed. It is kept in memory only:
after a restart or a change of profile (sign-in, sign-out) the dialog says
"Off" until reminders are turned on again.

| Check | Result |
| --- | --- |
| The new reconciler test and the extended widget test, on the old code | Failed as on the emulator |
| `dart format …`, `flutter analyze --no-pub` | 0 changed, no issues |
| `flutter test --no-pub` | 725 passed, 1 skipped |
| Android 13 emulator, x86_64 release build without sync, debug key: refuse; open the dialog again; refuse a second time; turn on when Android no longer asks | "Notifications are blocked for DoUrStuff…" each time |
| Allow in Android's settings and return | "Off", no longer blocked; turning on stays on |

Not run: a signed 0.2.0+4. The PC keeps 0.2.0+3, and Windows gives no
permission answer, so nothing changes there.

## Handoff — Android 13 permission and TalkBack (S5, L3), 31 December 2026

On a new Android 13 emulator (`google_apis_playstore`, x86_64, TalkBack
14.2), with the 0.2.0+3 x86_64 build of `d13408f` signed with the debug key,
as a guest. It is not the signed file, which is built from the later
`81aafa2`; the code added in between does not touch reminders.

**One check failed:** after a refused permission the app does not say that
notifications are blocked. The message is set, but closing Android's question
resumes the app, and the recheck in `ReminderReconciler._reconcile` replaces
it with "Off. No notifications are shown on this device." After a second
refusal Android no longer asks, so the switch does nothing and gives no
reason. Opening the dialog again also rechecks, so a fix must cover that too.
Not fixed yet.

| Check | Result |
| --- | --- |
| Turn reminders on | Android asks for permission |
| Refuse | Reminders stay off. **Failed:** no reason given |
| Refuse twice, then turn on again | Android does not ask. **Failed:** no reason given |
| Allow in Android's settings, turn on again | Stays on |
| Reminder at 00:08 with the app in the background | Shown: first seen at 00:09:22 by a check every few seconds. Android's window for the alarm ended at 00:09:20 |
| TalkBack: main screen | Every control has a spoken name, in reading order |
| TalkBack: add a task | Added; "Task saved on this device" is spoken |
| TalkBack: complete a task, then **Undo** | Undo is reached and works. This settles the bar that was sometimes missing from the screen dumps |
| TalkBack: task editor with **More details** closed | Every control has a name, but **More details** has two stops, and the first says only "Collapsed" (minor) |

In a first attempt, Android recorded the permission as granted although
**Don't allow** was tapped by script. The cause is not known; it did not
happen again in the two later refusals, and the app followed Android's answer.

Not run with TalkBack: the fields inside **More details**, the calendar and
the dialogs.

## Handoff — signed 0.2.0+3 on the PC (R1, S5), 30 December 2026

Built once from `main` at `81aafa2` with the owner, signed with the same keys
as 0.2.0+2, and installed on the owner's PC over it. Nothing was published.

| File | SHA-256 |
| --- | --- |
| APK 0.2.0+3 | `8663e0f06fa6f05ab2c328f4ea49c97fe8ba8c35f470d431c7ff1815c61660ee` |
| MSIX 0.2.0.3 | `9094fe7479c44435fa79a78c8daf1472a744a5a3f45a31a31ff821ecb5a0edc5` |

File checks: hashes and signatures valid, APK for arm64-v8a only with
versionCode 3, no credential files and no privileged key in either.

| Check on the PC, signed MSIX | Result |
| --- | --- |
| Install over 0.2.0.2 with the app closed, data folder copied first | Installed. Row counts unchanged in both databases, and the same guest tasks |
| First start | Still signed in, synced, the account task added before the update present |
| Reminder at its due time with the app open | On time: Windows reported the notification on screen at 23:18:00. No picture of it was kept |
| Drag a timed task to the next day in the week view, with the real mouse | Moved, the time kept, **Undo** offered and working |
| Sign out, keeping the account's file | The PC's two existing guest tasks were shown again, unchanged |
| Sign in, then leave the browser's question whether to open DoUrStuff unanswered | After ten minutes the app said that sign-in took too long and to try again. Both databases unchanged |
| Sign in again, with the owner approving in the browser | Signed in and synced in the same window; row counts unchanged |

The test task was deleted and the PC's reminders turned off again, as they
were before.

Not run:

- The signed APK on any device: the emulator here cannot run arm64 files.
- Adding offline on the PC: it needs the PC's internet cut. It passed in a
  debug build on 22 December.
- **Cancel** on GitHub's page: the app was already authorized, so GitHub
  returned at once without showing a page to cancel.

## Handoff — the hosted project has the fix (S5), 30 December 2026

With the owner's authorization, migration `20261230000100_snapshot_eviction.sql`
([what it does](#handoff--a-new-copy-is-no-longer-locked-out-s5-30-december-2026))
was applied to the hosted project from `main` at `9080093`.

| Step | Result |
| --- | --- |
| `db push --linked --dry-run` | Only this migration |
| `db dump --data-only`, schemas `auth` and `sync_private` | Complete; the rows of the main tables match the live counts. Kept outside the repository. Not restored as a test |
| `db push --linked` | Applied; 29 migrations. Epoch, revision, tasks, devices and the function's owner and grants unchanged |
| Emulator, 0.2.0+3 (`d13408f`, debug key): fourth new copy of the account within a day | First sync done 10 s after choosing **Sign in**; a task was saved |
| **Sign out and remove**, then sign in as a fifth copy | First sync after 8 s; the task arrived. The server removed the oldest snapshots and kept three |
| That task's editor | No creation or change date shown, no 1970 |
| PC, signed 0.2.0+2 | Still syncing |

The test task was deleted and the emulator signed out. The app's new messages
are newer than the tested build and were not seen on a device.

Minor, open: the editor leaves an empty divider where the hidden dates were.

## Handoff — a new copy is no longer locked out (S5), 30 December 2026

Branch `claude/snapshot-limit` from `main` at `d13cadd`. Fixes the lockout
found in the [emulator checks](#handoff--b5-phone-checks-on-the-emulator-s5-r1-30-december-2026).
The hosted project did not have the migration at this point.

- Server, migration `20261230000100_snapshot_eviction.sql`: when three
  unexpired snapshots exist, the oldest makes room for a new one. One begun in
  the last five minutes may still be downloading and is kept: a fourth device
  within that time waits minutes, not a day. A slower download that loses its
  snapshot begins again by itself. The size limits are unchanged.
- App: a server that asks the device to wait is no longer called unreachable,
  and a save before the first sync says that this is the reason and keeps the
  draft.

| Check | Result |
| --- | --- |
| The new case in `test_backend_snapshots.py` on the old schema | Failed as in the emulator checks: the fourth snapshot was refused |
| Migration on the preserved local stack, after a dump | Applied; epoch unchanged |
| `test_backend_` `foundation`, `snapshots`, `history`, `retention`, `resolved_content`, `recurrence`, each with the Dart wire rules, and `worker` | Passed |
| `dart format …`, `flutter analyze --no-pub` | 0 changed, no issues |
| `flutter test --no-pub` | 723 passed, 1 skipped |

Not run: the fixed app or the migration against the hosted project, and any
device.

## Handoff — B5 phone checks on the emulator (S5, R1), 30 December 2026

**The owner accepts the emulator for the phone's checks**; the S22 is no
longer part of S5. This is a relaxed gate, not a passed one: the signed APK
is arm64 only and cannot run on this PC's emulator, so nothing below tests
the signed file, and no run of the corrected signed APK is planned. This also
replaces the physical-device evidence that older status rows leave to B5. Checks on the physical phone stay as the
[device session](#handoff--b5-device-session-s5-r1-30-december-2026) recorded
them.

Android 11 emulator, x86_64 release builds with the same debug key:
0.2.0+2 (`881db79`), then 0.2.0+3 (`d13408f`) installed over it.

| Check | Result |
| --- | --- |
| Upgrade while signed in | Still signed in afterwards; the guest task was still there after signing out |
| Upgrade with a guest task and a reminder waiting | The alarm was set again without opening the app; it was shown at 20:40:00 for 20:40 with the app closed, and a tap opened the task |
| A fourth new copy of one account within 24 hours | **Failed**: it cannot sync or save (below) |
| Unknown creation date hidden | Not run on a device, because of that failure; covered by the widget test |
| Cancel on GitHub's page | Not run |
| Android 13+ permission, TalkBack | Not run: only Android 11 images without TalkBack are installed |

Found: **a new copy of an account can be locked out for up to a day.**
`sync_snapshot_begin` keeps each account's snapshots for 24 hours and answers
`rateLimited` when three unexpired ones exist and none matches the current
revision and device list, which a newly registered device always changes
([recorded design](../architecture/account-recovery-audit.md)). Three first
syncs on 30 December (phone, PC, emulator) used them up. The emulator then
removed the account and signed in again: its device was registered, no fourth
snapshot was made, and it never finished a first sync. The refusal itself
was not captured; it follows from the server's code and from rows read on the
hosted project. The app then:

- says "The backend could not be reached", which is wrong, and "Changes are
  kept on this device";
- refuses to add a task ("Could not save. Your draft is kept. Try again."),
  because an account's file takes no edits before its first sync.

It should end when the oldest snapshot expires (31 December, 04:30 UTC here).
Normal syncing on other devices is not affected: the PC kept syncing. A device
that must download everything again needs a snapshot too.

## Handoff — B5 device session (S5, R1), 30 December 2026

The [two-device session](../runbooks/two-device-testing.md) with the files
built from `881db79` (0.2.0+2) against the owner's hosted Supabase project.
Most of it ran, but **the phone's part did not**: the owner did the first
steps on the phone and asked not to do every check by hand. With no USB
debugging on the phone, the rest ran on an emulator. S5 therefore stays open.

| Used | What it is |
| --- | --- |
| PC | The signed MSIX 0.2.0.2 on Windows 11 (10.0.26300), operated through the accessibility interface |
| Phone | The signed APK on the owner's Samsung S22; Android version and time zone not recorded; steps done and reported by the owner |
| Emulator | Android 11, x86_64. **Not the signed APK**, which cannot run there (below): an x86_64 release build of the same commit with a debug key |

Fixed during setup: the GitHub provider had the app's name as its client ID,
and the GitHub OAuth app had the app's own address in place of the project's
callback.

| Check | PC, signed | Phone, signed (owner's report) | Emulator, other build |
| --- | --- | --- | --- |
| Add offline, close, open | Not run | Passed; installing in flight mode not confirmed | Passed, installed without a network too |
| Existing guest tasks at first start | Reported by the owner; not confirmed, because the package's sign-in folder shows a first start later than the report | – | – |
| Sign in with GitHub; guest tasks not uploaded | Passed, same window; 0 tasks on the server | Passed | Passed |
| Account opens after a restart | Passed (DPAPI) | Passed, offline (Keystore) | Passed |
| Cancel on GitHub's page | Not run | Not confirmed | Not run; an expired attempt said so |
| 20 changes, PC and emulator | Passed, both directions: 1.5 to 29.2 s | Not run | Passed |
| Two edits to one task merge; two names ask once; **Keep mine** | Passed | Not run | Passed; only the emulator was offline |
| Reminder, app open | Delivered on time; not seen on screen by the check | Not run | – |
| Reminder, app closed; open it | Passed: shown in 1 s, the click started the app with the task | Not run | Passed: 9 to 69 s late |
| Snooze 1 hour, app killed twice | – | Not run | Passed, one alarm, time unchanged |
| Restart with a reminder waiting | – | Not run | Passed, 22 s late |
| Share, swipes with Undo | – | Not run | Passed; the share was sent by adb, not from another app |
| Backup to a new file and over a longer one, both opened again | – | Not run | Passed |
| App killed with the file picker open | – | Not run | Passed: "not saved", no file left, older files unchanged |
| Sign out with an unsent change, sign in | – | Not run | Passed: the count was shown, the change arrived |
| Sign out and remove | – | Not run | Passed: file and alarms gone, guest task kept |

The 20 times in seconds, in the runbook's order: 25.5, 9.8, 8.4, 8.2, 14.0,
12.7, 14.0, 7.2, 14.2, 16.9, 10.9, 19.8, 19.5, 11.7, 4.8, 22.1, 1.5, 29.2,
1.7, 25.8. Numbers 5 and 9 were read by reopening the task, so they include a
few seconds of that. Number 12 was dragged on the emulator: the simulated
mouse drag was not picked up on the PC, so a calendar drag there is not run.

Not run or not confirmed anywhere: cancelling on GitHub's page, the Android
13+ permission, TalkBack, and an upgrade (this is the first installed
version). The **Undo** bar was visible but sometimes
missing from Android's accessibility tree; check it with TalkBack.

Found:

1. **The signed APK installs on phones it cannot run on.** It holds the app
   for arm64 only, but a plugin adds a small library for x86_64 and
   32-bit ARM, so Android accepts it there and it crashes at start (seen on
   x86_64; 32-bit ARM has the same gap in the file). arm64 phones are not
   affected. **Fixed in the source on 30 December** (0.2.0+3): the APK has only
   the platform it is built for, checked in CI and by
   `tool/build_release.py`. The signed file of 0.2.0+2 still has the fault.
2. A task made on another device shows "Created: 1970-01-01": the unknown
   time is printed instead of hidden. "Updated" has the same fallback.
   **Fixed** (0.2.0+3): an unknown time is not shown.
3. When a sign-in attempt has expired at the server, the browser ends on
   `http://localhost:3000`, the hosted project's default Site URL.

Checks of the fixes: format and `flutter analyze --no-pub` clean,
`flutter test --no-pub` 720 passed, 1 skipped; unsigned release builds for
arm64 and x64 each name only their own platform. A `--split-per-abi`
build gives one APK per platform, each with only its own libraries. The fixed APK was not
installed.

A session signed out without a connection stays on the server, as
[documented](../architecture/phase-3-sync.md). The test tasks were deleted.

### Next

1. Build and sign 0.2.0+3 from `main`, with the owner.
2. On the phone, with USB debugging: the rows marked not run or not
   confirmed, starting with reminders, and the Android 13+ permission and
   TalkBack. The new build over 0.2.0+2 also gives the upgrade check.
3. On the PC: existing guest tasks at a first start, add offline, cancel a sign-in, see the reminder with the app
   open, and drag in the calendar.
4. Set a real Site URL in the hosted project (finding 3).
5. Publication, only when the owner authorizes it.

## Handoff — B5 preparation (S5, R1), 29 December 2026

Branch `claude/b5-installed-acceptance` from `origin/main` at `53fd9c6`, PR 65.
Everything of [B5](../proposals/2026-12-20-replan.md#batched-delivery-accepted-27-december-2026)
that needs no device, key or hosted project. Nothing was published, deployed
or signed with a real key.

Delivered:

- **Sign-in in release builds** that name a backend, through an address of
  their own. The release Android build had no internet permission, so it could
  not have synced; it has it now. Each backend has its own sign-in folder, so
  a build for another backend can sign in
  ([design](../architecture/phase-3-sync.md#development-sign-in)).
- **Signed builds**: `tool/build_release.py` makes the APK and the MSIX of one
  commit, once, with hashes ([how](../runbooks/releases.md)). A missing,
  incomplete or wrong key stops it. The Windows build now carries the Visual
  C++ runtime.
- **Backend suites in CI** against real PostgreSQL, Auth and PostgREST, in the
  tested images by digest, for changes to the server, protocol or client.
- **Runbooks**: [deployment and recovery](../runbooks/backend.md) and the
  [device session](../runbooks/two-device-testing.md) with its 20 changes.
- Version 0.2.0+2.

| Check | Result |
| --- | --- |
| `dart format …`, `flutter analyze --no-pub` | 0 changed, no issues |
| `flutter test --no-pub` | 719 passed, 1 skipped |
| `run_backend_suites.py --part server`, in CI and on the local stack | Passed: 23 steps, each captured reply also checked with the Dart wire rules |
| CI, `run_backend_suites.py --part client` | Passed: transport, worker, read model, sign-in, two local pulls, 27 local-command scenarios |
| CI, `rehearse_backend_restore.py` | Passed: dump, empty database, load, new epoch; the account signed in and had its task; the old epoch was refused |
| CI, Android | A signed build without credentials is refused; with a throwaway key it is signed, has the internet permission and only the release address |
| CI, Windows package with a throwaway certificate | Passed on Windows Server: signing without or with another certificate refused, an untrusted package refused; the installed app started from the sign-in link, a second link started no second app, tasks stayed in the ordinary folder, and an upgrade and a removal kept them |

Independent review of `8e59db3` found no secret leak, debug-key fallback or
data loss, and two faults to fix first: the documented release command did not
start on Windows, and the recovery steps would have left unsent work behind
when a project is replaced. Both are fixed, with its smaller findings. CI
itself found that the registry now serves another PostgreSQL image under the
tested version's tag; the job pulls the tested one by digest.

Not verified: `tool/build_release.py` from start to end (it needs the owner's
keys), a release build signing in, a toast starting the closed Windows app,
and everything in the device session.

### Next

1. The owner creates the two signing keys ([steps](../runbooks/releases.md#one-time-setup-the-signing-keys))
   and chooses the backend for the session: a hosted Supabase project of their
   own, or this PC's local stack over USB. The local Auth server first needs
   the release address in its allowed list, which means replacing its
   container.
2. Build once from `main` and run the
   [device session](../runbooks/two-device-testing.md) on those files.
3. Publication, only when the owner authorizes it.

## Handoff — B3 account features and protocol v3 (S4), 29 December 2026

Branch `claude/b3-account-features` from `origin/main` at `5f4e7ec`. Batch
B3 of the [batched delivery](../proposals/2026-12-20-replan.md#batched-delivery-accepted-27-december-2026):
automated two-client checks against local PostgreSQL and one scripted
device run. Behaviour is in
[account features](../architecture/phase-3-sync.md#account-features-b3), the
wire and server rules in [protocol v3](../architecture/account-protocol-v3.md).

Delivered:

- **Protocol v3**: repeating series, occurrences, reminders and snooze, with
  the forward migration `20261229000100_recurrence_reminder_protocol.sql`
  (applied to the local database only). Two devices that make the same next
  occurrence make it once.
- **One-time guest copy**, asked for and previewed; resumable, one
  transaction per task. Descriptions over 8,000 units are shortened in the
  account and stay whole on the device.
- **Sign-in entry** in debug builds that name a backend (the development flag
  is gone), **account status**, **sign-out** with the number of unsent
  changes and optional removal from the device, reminders that follow the
  profile on screen, and backup export from an account.
- **Manual server deletion** documented in the
  [backend README](../../supabase/README.md#deleting-an-account-by-hand).

SQLite schema stays v4.

| Check | Result |
| --- | --- |
| `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib` | 0 changed |
| `flutter analyze --no-pub` | No issues |
| `flutter test --no-pub` | 593 passed, 1 skipped (the scale test) |
| `python tool/test_backend_recurrence.py … --dart …` (new) | 9 groups passed, including the two-client check `tool/check_backend_recurrence.dart`: a repeating task, a lost answer, a snooze, both devices completing one occurrence, a new rule, an interrupted, continued and repeated guest copy, and a fresh client |
| The earlier backend suites on the applied migration, one at a time | All passed: apply, task create/fields/due/delete/restore, milestone create/commands/order, tag commands, tag normalization, memberships, saved views, snapshots, history, retention, deleted content, resolved content, resolution, compound recovery, foundation, HTTP, transport, read model, local pull, worker, sign-in |
| `python tool/test_backend_local_commands.py`, all 27 scenarios | Passed. Ten first failed only because three ran at once and their `dart run` calls collided over `sqlite3.dll`; each passed when run alone |
| `dart run tool/check_backend_wire.dart` on 21 captured suites | Passed. It now also compares the server's verdicts on v3 values with the Dart rules |

**Device run, 29 December 2026.** Debug builds on one synthetic account and
the local stack: A signed in through the app on the Android 11 emulator
(`tool/run_development_sign_in.py start`, `complete --second-device`), B the
account preview on Windows. A's screens were driven by tapping what
`uiautomator` found, both apps by `tool/drive_preview_devices.dart`.

| Step | Result |
| --- | --- |
| `guest` | PASS. The guest profile got a tagged task, one with an 8,050-unit description and a daily task with a step and a reminder, next to its two earlier tasks |
| Sign in from the account menu | Signed in, "Last sync completed", and the notice that the device's tasks are not in the account. Nothing had been sent (server revision 0) |
| **Copy tasks from this device** | The preview said 5 tasks, 2 tags, 1 saved view, one keeps repeating, "Run notes" is shortened. The result said the same |
| `copied` | PASS. B showed the tasks, the daily task with its step and reminder, and the description at 8,000 |
| `repeat` | PASS. B's snooze reached A after 31 s (A polls every 30 s). Both completed one occurrence without syncing: one next task, and B was asked about **Status** only. A skip on A moved both to the following day after 10 s. Both ended with the same workspace |
| **Account status** | "Everything on this device has been sent.", time of the last sync, **Sync now** |
| **Sign out** | The guest tasks came back; the account's file stayed. The guest file was unchanged: the description still 8,050 units, the daily task still open on 30 January |
| **Sign out and remove** | On another account (below): only that account's folder was deleted |

One thing went differently. The emulator's Chrome still held a real GitHub
session from the December checks, so the first sign-in used that GitHub
account by itself. It was noticed before any task was copied: nothing had
been written to it. It was signed out with removal, and its user row in the
local Auth server was deleted. The run was repeated with the emulator off
the internet; `run_development_sign_in.py` now says to do that.

Cleanup: both apps stopped, synthetic account, session folder and Windows
preview folder deleted, server epoch unchanged (`23319a55-…`), emulator shut
down. By the user's decision the emulator `DoUrStuff_API_30_x64` now keeps a
permanent test PIN, `1234`, so later runs need not set one. Its guest profile
keeps the three "Run …" tasks; the `guest` step reuses them.

Independent review of `7e3b8f0` found nothing blocking. Fixed from it before
the device run, the first three with tests:

- Removing an account from the device left copies that a schema upgrade had
  made (`tasks.sqlite.backup-*`).
- An occurrence whose tags were changed counted as untouched, so reopening
  the one before could hide and later delete it.
- Guest notifications could stay registered after an account opened if the
  OS could not list them, and could briefly replace the account's at a start.
- Keep mine is no longer offered where it would have done nothing; a template
  with too many steps is refused when saved, not when completed; the client
  also checks an occurrence's date.

A second review, of the fixes at `3a2508a`, confirmed them and found nothing
blocking. After it, and after the device run: notifications left by an
earlier process are also cancelled by number where the OS cannot list them
(tested), and four statements in the docs were corrected.

Known limits: those in [protocol v3](../architecture/account-protocol-v3.md#limits);
completing the same occurrence on two devices asks about the completion time;
the change log keeps deleted text until its 180-day retention, as before;
B2's open follow-ups (incremental read model, edits queued behind a choice,
keep mine for creations and deleted items) remain.

Not verified: a physical device, a release build, the real GitHub page in
this run, a notification actually shown for an account's reminder, Windows
sign-in after these changes, and the manual deletion on a hosted project.

### Next

1. B4 (local UI): done 29 December 2026, see
   [re-plan verification](replan.md).
2. B5, the only batch left: S5 and R1 with all installed-device checks, including a sign-in
   redirect for release builds.

## Handoff — B2 full replication (S3), 29 December 2026

Branch `claude/b2-full-replication` from `origin/main` at `3912588`, PR 62.
Batch B2 of the [batched delivery](../proposals/2026-12-20-replan.md#batched-delivery-accepted-27-december-2026):
automated two-client checks against local PostgreSQL during the work, and
one scripted device run at the end. What it does and its limits are in
[full replication (B2)](../architecture/phase-3-sync.md#full-replication-b2).

Delivered:

- **Every command through the worker.** Task fields, tags, task tags,
  milestones and their order, saved views and the default view, deletion
  and undo of a synced deletion. Repeating tasks, reminders and snooze
  stay refused for accounts (B3).
- **Snapshot and epoch recovery in the worker.** An expired cursor installs
  a fresh snapshot; a build for a new server epoch moves there with a new
  device identity; a copied or restored file takes a new identity and sets
  its undelivered work aside for review.
- **Keep mine / keep theirs.** "N changes wait for your choice." with a
  **Review** list; each choice is queued durably (schema v4,
  `account_resolutions`), its precondition bound when it is sent, and the
  worker downloads between choices.
- **Polling** after a completed pass (30 s signed in, 10 s preview), on a
  local save and when the app is shown; no realtime hints.
- **Description cap** of 8,000 UTF-16 units without control characters
  other than tab, line feed and carriage return, on the client and in
  migration `20261228000100_account_description_cap.sql`. It replaces the
  representation-parity gate.
- **Scale test** `test/account_scale_test.dart` (10,000 tasks; timings only,
  its own CI step). Measuring it led to schema v4's two indexes and kind
  filters on the short identity; without them capture had not finished in
  15 minutes.
- The preview notice no longer says tags, steps, saved views and delete are
  unavailable.

Schema v4 is new in this batch (`drift_schemas/drift_schema_v4.json`;
earlier snapshots unchanged): `account_resolutions` and the indexes
`account_operations_entity` and `account_command_history_entity`.

| Check | Result |
| --- | --- |
| `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib` | 0 changed (128 files) |
| `flutter analyze --no-pub` | No issues |
| `flutter test --no-pub` | 565 passed, 1 skipped (the scale test, which runs only with `MEASURE_SCALE`); 563 before the review fixes |
| `python tool/test_backend_worker.py` (local stack, rerun after the review fixes) | PASS: two workers converged; a lost answer and a crash after commit each made one revision (13 uploads); an invalid token halted the worker; a copied file took a new identity and set its work aside; an expired cursor recovered through a new snapshot; a new server epoch stopped the old build and moved the new one; tags, milestones, views, the default view, deletion and undo reached a fresh client; keep mine and keep theirs settled a two-client conflict. Server epoch unchanged afterwards (`23319a55-…`) |
| `flutter test --dart-define=MEASURE_SCALE=true test/account_scale_test.dart`, development PC | Passed in 3 min 8 s. Capture 10,000 tasks 121.8 s; whole-workspace read 11.0 s; upload 32.5 s; download on a fresh device 2.5 s; read there 8.1 s; one edit 41 ms; read after it 9.7 s |
| The same step on CI (Ubuntu, run 52282330241 at `3554114`) | Capture 69.1 s; read 7.3 s; upload 20.8 s; download 1.6 s; read 5.3 s; one edit 15 ms; read after it 5.3 s |
| CI at `3554114` | quality, android and windows passed |

**Device run, 29 December 2026.** The development preview on the Android 11
emulator (A, `emulator-5554`) and on Windows (B), both debug builds under
`flutter run` on one synthetic account against the local stack
(`tool/run_account_preview.py start`), driven by
`tool/drive_preview_devices.dart` through each app's VM service. Choices on
A were made by tapping the app's own buttons (`adb shell input tap`).

| Step | Result |
| --- | --- |
| `state` | Both idle, empty |
| `commands` | PASS. A created a tag, two tasks and two steps; B showed them. B completed a step and saved a default view; A showed both after 1 s. B deleted a task and undid it once the deletion had synced; A showed it back after 0 s. A renamed the tag and deleted the view; B showed both after 9 s (its 10 s poll). Both ended with the same lines: `Groceries\|todo\|none\|House\|Milk*+Bread` and `Old task` |
| `conflict` | PASS. With both workers suspended, A set title "Groceries from A" and priority High, B "Groceries from B" and Low; B synced first. A then listed `Task "Groceries from B" · Priority: mine High, kept Low` and `· Title: mine Groceries from A, kept Groceries from B`, and the screen showed "2 changes wait for your choice." with **Review** |
| Choices on A (taps) | **Review** opened "Changes to review" with both items; **Keep theirs** on Priority removed it from the list; **Keep mine** on Title closed the list |
| `settle` | PASS. Nothing waits on A; B and A both show `Groceries from A\|todo\|low\|House\|Milk*+Bread` (0 s each: the choices had synced in the seconds before the step started); A is reconciled |
| `cap` | PASS. On A, an 8,000-unit description saved; 8,001 was refused with "In an account, a description can have at most 8,000 characters." |
| Final `state` | Both idle, not waiting; the same two lines on both |

Cleanup: both `flutter run` sessions and the Windows debug app stopped,
`tool/run_account_preview.py stop` deleted the synthetic account, session
and built package, the Windows `development-preview` folder was deleted,
the emulator was shut down, and the server epoch was unchanged with no
synthetic users left. The package installed on the emulator still embeds
the synthetic account's token until it expires (within the hour): reinstall
a normal build before using it.

Known limits, recorded in the architecture note:

- The whole-workspace read takes 8 to 11 s at 10,000 tasks on the
  development PC and runs after every change; an incremental read model is
  the follow-up. Milestone children are found by projecting every
  milestone.
- Undo of a deletion waits until it has synced; there is no offline undo of
  an unsent deletion.
- Snapshots of an old epoch still count toward the bounds.
- Keep mine is not offered for a create or name collision, or for an edit
  to something deleted meanwhile; held successors always stay held.
- While a choice's answer is unknown, new edits are refused.
- Only conflicts on this file's own operations are listed; no realtime
  hints.

Independent review of the whole batch at `88bc3dd` found nothing blocking
and no data loss or invariant break. Fixed from it, with tests that fail
without the fix:

- A task whose accepted description is over the cap (accepted before it)
  could not be edited at all, because every save checked the whole
  description. Now only a new or changed description is checked.
- Kept set-aside child work (a task's tag, a milestone order) dropped the
  dependency on the pending work it needs; only creations kept it. Now
  only plain edits name nothing.

Also from it: queued choices are sent in queue order (`rowid`), not by the
device clock; kind filters compare the canonical identity suffix instead of
parsing the key as JSON, which could fail on the bare-UUID keys of other
record kinds if a query plan changed. Left as a recorded limit: new edits
are refused while a choice's answer is unknown, for as long as the device
is offline after sending it. Letting edits queue behind the choice is the
follow-up.

Not verified: a physical device or release build (B5); B showing A's
8,000-unit description (the driver's lines do not include descriptions;
the worker check covers description transport); propagation time after a
choice (the step started after it had synced); the scale test on a device.

### Next

1. B3 (S4 and protocol v3): sign-in entry, one-time guest copy, status UI,
   sign-out with local removal, recurrence and reminder state in the
   protocol with their server migrations. B2's device run is done, so B3
   gets its own single run.
2. B4 (local UI) in parallel; B5 (S5, R1 and all installed-device checks)
   last.

## Handoff — B1 closes 3.2 and 3.3 locally, 27 December 2026

Branch `claude/b1-close-sign-in` from `origin/main` at `3d58a89`. Batch B1
of the [batched delivery](../proposals/2026-12-20-replan.md#batched-delivery-accepted-27-december-2026):
unit, widget and local-stack checks, no device run, as the batch table
says. Physical-device evidence for 3.2 and 3.3 is in B5.

The user decided on 27 December 2026:

- **A start without a connection opens the account.** `AccountSession.restore`
  now calls `AccountProfiles.resume`, which sends nothing: the coordinator
  opens the kept session's sealed refresh token with its context (backend,
  redirect, generation, owner) and, if that works and the slot is still
  that active session, lets the lease open its profile with no access
  token. The token is not kept. The worker's first request renews the
  session; until then it reports the backend as unreachable, and a refused
  renewal keeps the account open and asks for sign-in. A record that does
  not open (locked or lost key, sealed for another context) is kept and
  the guest profile shows **Try again**. Previously the account opened only
  after a completed refresh.
- **Sign-out also ends the session on the server, as a best effort.** After
  the slot is cleared, the coordinator sends `POST /auth/v1/logout?scope=local`
  with the access token it holds while that has time left; otherwise it
  renews the cleared refresh token once in memory and revokes with the
  answer. A renewal answered after the sign-out, or for any generation no
  longer in the slot, is revoked too. Nothing waits for it; a failure
  changes nothing on the device. Local scope leaves the account's other
  devices signed in. Offline, nothing ends it, and the local stack sets no
  session time limit, so such a session stays valid on the server until
  revoked. (The option offered to the user said it would run out on its
  own; review found that wrong for this stack, so the renewal path was
  added within the same decision.)

Local Auth's browser errors: `python tool/local_auth_page.py` serves a page on
`127.0.0.1:3000`, the stack's site URL, for any path. It tells the user to go
back to the app, shows only a plain error code, sends a restrictive CSP, and
logs requests by method and status only. `tool/run_development_sign_in.py`
maps port 3000 for the emulator. The site URL is unchanged, because changing
it means recreating the Auth container.

| Check | Result |
| --- | --- |
| `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib` | 0 changed (123 files) |
| `flutter analyze` | No issues |
| `flutter test` | 548 passed |
| `python tool/test_local_auth_page.py` | 4 passed (also a new step in the quality workflow) |
| `python tool/test_backend_sign_in.py` (local stack, synthetic password user) | PASS (3 refreshes, 5 access tokens on the first installation). A restarted installation could not open before resuming, resumed with no refresh sent, and its first sync renewed the token. Sign-out with a held token sent one revocation; the server then refused the old refresh token, and the other installation still synced. Sign-out straight after another restart and resume, with no token held, renewed once in the background and revoked; the server then refused the renewed refresh token. The synthetic user was deleted |
| `GET /auth/v1/callback?state=invalid&code=x` on the local stack, with the page running | 303 to `http://127.0.0.1:3000/?error=invalid_request&error_code=bad_oauth_state…`; the page answered 200 with "Sign-in did not finish", the message for an attempt that ran out, and the code `bad_oauth_state` |

New tests: in `test/sign_in_coordinator_test.dart`, resume without the
Auth server, then renewal; resume refusing another owner, generation,
pending attempt, closed coordinator, locked vault and a record sealed for
another context (kept, not destroyed); resume giving no permission when a
sign-out, a new sign-in or another process's refused renewal happens while
the record is being opened (fails if the re-check after opening is
removed); sign-out revoking once, not waiting, and surviving a failed
revocation; without a usable access token (expired or resumed), one
background renewal then revocation, nothing offline, nothing for another
generation; a renewal answered after sign-out revoked, a kept one not, nor
one answered after the time cap put its token back; the
adapter's request (`POST /auth/v1/logout?scope=local`, bearer token and
key). In
`test/account_profile_sync_test.dart`, a profile opened offline at start
saves, retries, then renews and uploads; one opened offline and then
refused stays open and asks for sign-in. In `test/account_sign_in_test.dart`,
a restart opens the account at once with its tasks and no request; a record
that cannot be read shows **Try again** and opens once readable; sign-out
sends the revocation.

Independent review of `aa2e288` found nothing blocking. Fixed from it: the
claim that an unrevoked server session runs out on its own (wrong here, see
above), a test for the re-check in `resume`, doc wording on a record that
does not open, a stale comment, and the page's handling of a query with
many fields, its 405 `Allow` header, a positive log assertion and no
address reuse on Windows. A second review of `efb9d88` found nothing
blocking; from it the orphan check became best effort (a failed read no
longer reaches the caller) and the put-back case got a test.

Not verified: any device or installed build (B5); the in-app offline start on
the emulator or Windows (B1 has no device run); the error page in the
emulator's browser. Because a sign-out made offline cannot end the server
session, B5's deployment runbook should decide session limits
(`timebox`, `inactivity_timeout`) for the hosted project. The four Windows reports stay on watch with the debug
diagnostics (relaxed, not resolved).

### Next

1. B2 (S3): all commands through the worker, snapshot and epoch recovery, the
   keep mine / keep theirs list, polling on foreground, after local writes
   and on a timer, the description cap and NUL rejection on both sides, and
   the automated performance test.
2. B3 (S4 and protocol v3) after B2; B4 (local UI) in parallel; B5 (S5, R1
   and all installed-device checks) last.

## Handoff — batched delivery, 27 December 2026

Planning only: no app code change. The user accepted delivering the
remaining work in the re-plan's
[batches](../proposals/2026-12-20-replan.md#batched-delivery-accepted-27-december-2026),
each with one review, at most one device run and its evidence in the PR
that completes it. CI now skips changes to `docs/**` and Markdown only.

The four Windows reports of an add or sign-out doing nothing stay on watch
with the debug diagnostics; the user relaxed them so they no longer block
activation (relaxed, not resolved).

### Next

1. B1: a page for local Auth's browser errors, and the user's decisions on
   opening the account offline at start and on revoking the session at
   sign-out. This closes 3.2 and 3.3 locally.
2. B2 (S3), then B3 (S4 and protocol v3); B4 (local UI) in parallel; B5
   (S5, R1 and all installed-device checks) last.

## Handoff — expired sign-in notice, 23 December 2026

Branch `claude/expired-sign-in-notice` from `origin/main` at `98210bc`. The
activation item from the 22 December Android run, where the app kept
"Finish signing in with GitHub in the browser." after the attempt had
expired on GitHub:

- `AccountSession` (`lib/app/account_sign_in.dart`) now replaces that notice
  with "Sign-in took too long or was replaced, and was not completed here.
  Choose Sign in to try again." once the attempt is no longer pending
  (usually it ran out; a sign-in started in another window on the device
  also replaces it). It checks just after
  `SignInCoordinator.attemptLifetime` (ten minutes, now public), when the
  app is shown again, and when a callback it does not use arrives. Any
  other notice, a new sign-in, a completed sign-in or closing cancels the
  check.
- Tests in `test/account_sign_in_test.dart`: the notice changes when the
  time is up and a late callback is then not used; it stays while the
  attempt is pending and changes when the app is shown after the time is
  up; a late callback alone changes it; it does not appear after a
  completed sign-in.

Local Auth still sends its own browser errors (an expired OAuth state)
to `http://127.0.0.1:3000`, which nothing serves. Reproduced today without
GitHub: `GET /auth/v1/callback?state=invalid&code=x` on the local stack
answered 303 to that address with `error_code=bad_oauth_state`. Changing
the site URL means recreating the Auth container, which the guarded local
restart does not do; left open in the backlog with the options.

Checks at the branch head: `dart format --output=none
--set-exit-if-changed lib test tool development/callback_receiver/lib`
changed 0 files, `flutter analyze` found no issues, `flutter test` passed
537 tests. No schema, migration or wire change.

### Not verified

- Not run in the app or on a device; the ten-minute wait and a real
  GitHub detour were not repeated.
- On Android a timer may not fire while the app is in the background;
  the check when the app is shown again covers that, in host tests only.

### Next

1. Remaining activation items: a page for local Auth's browser errors;
   decisions on an offline cold start and on server-side revocation at
   sign-out (the user's); the open Windows reports.
2. S3 (3.4 remainder), then S4, S5 and R1; local tracks L5, D2, D3.

## Handoff — profile manager activation fixes, 23 December 2026

Branch `claude/activation-profile-fixes` from `origin/main` at `80dd77c`.
Four of the profile manager's activation items in the
[backlog](../backlog.md#phase-3-accounts-and-tested-two-device-sync), all in
`lib/data/local/account_profiles.dart` (design in
[phase-3-sync](../architecture/phase-3-sync.md#sync-from-a-signed-in-session)):

| Item | Change | Test (`test/`) |
| --- | --- | --- |
| A first open interrupted before the identity is written left a file every later open rejected | The identity is written to `tasks.sqlite.new`, which is renamed to `tasks.sqlite` after closing; a lock file keeps two processes from creating it at once; a leftover staging file is deleted; a `-wal` or `-journal` log left without its database is refused and kept | `sign_in_coordinator_test`: an interrupted first open leaves nothing that blocks the next |
| `begin` reported a failed start as `ParallelWaitError` | Waits for the start and the old profile's closing separately; the coordinator's `StateError` reaches the caller | a failed start reports its own error |
| A failure closing the old profile surfaced from sign-out, callback or refresh after the journal had changed | Every closing step runs, and the worker is waited for even if cutting its connections fails; failures go to `onCloseFailure` (a failing callback is ignored), which the app's debug builds write as type and place | `account_profile_sync_test`: a failure closing the old profile does not fail the sign-out |
| Calls after `close` reached the closed journal | They throw `StateError`; the session getters read null; a second `close` waits for the first | calls after close are refused without reaching the journal |

Also new tests for a log left without its database (refused, kept), a
newer-schema file on the account path (refused, file unchanged, no backup)
and a matching profile with an empty `account_state` (opened as a new
account). Against the previous `account_profiles.dart` four of the new tests in
`sign_in_coordinator_test.dart` fail (interrupted first open, failed start,
calls after close, orphaned log); the newer-schema and empty-state tests
pass on both.

Checks at the branch head: `dart format --output=none
--set-exit-if-changed lib test tool development/callback_receiver/lib`
changed 0 files, `flutter analyze` found no issues, `flutter test` passed
533 tests. No schema, migration or wire change; the new files sit in the
profile folder next to `tasks.sqlite`.

### Not verified

- No run in the app or on a device; host tests only. Interrupting a real
  first open (process killed) was not tried; the test stands in a leftover
  staging file.
- The lock relies on `RandomAccessFile.lock` across processes on Android
  and Windows; two processes creating one account at once was not run.
  On Android the lock is per process, so it does not separate two profile
  managers in one process; the app creates one per installation.
- The branch where the staging log is not folded in on close is not
  tested.

### Next

1. Remaining activation items: decisions on an offline cold start and on
   server-side revocation at sign-out (the user's), the expired-attempt
   notice, and the open Windows reports.
2. S3 (3.4 remainder), then S4, S5 and R1; local tracks L5, D2, D3.

## Handoff — S1 checks and a two-installation run, 23 December 2026

Branch `claude/s1-windows-reports` from `origin/main` at `0a1d176`. One code
change: debug builds now write a caught failure's place, error type and
first stack frames (never its text), each sign-in step's progress, and a
quick add ignored while an earlier save runs, to the debug console
(`lib/app/diagnostics.dart`, used by the quick add, the task and name
editors, task changes, the task list and the sign-in steps). Release builds
write nothing. No schema, migration or wire change. At the branch head:
`dart format --output=none --set-exit-if-changed lib test tool
development/callback_receiver/lib` changed 0 files, `flutter analyze` found
no issues and `flutter test` passed 526 tests (including
`test/diagnostics_test.dart`: the line carries the type and frames, never
the message).

### Setup

Windows 11 Home 10.0.26300: debug build under `flutter run -d windows`
with the local stack's three sync values and
`DOURSTUFF_DEVELOPMENT_SIGN_IN=true`. The current user's
`app.dourstuff.probe` handler was pointed at this build from the user's
terminal and restored afterwards to its earlier command. Android 11 x86_64
emulator `DoUrStuff_API_30_x64`: debug build from
`python tool/run_development_sign_in.py start`, with a throwaway PIN set for
the run (with the user's approval) and cleared at the end. Local stack
`dourstuff-local` with the development OAuth app and the user's own GitHub
account, not named here. Offline means the local API gateway container was
stopped (`curl` exit 7 on port 54321). The user drove both apps; the state
was read from each app's SQLite files (operation states and counts only),
the server and the debug log.

### Windows, with a person at the keyboard

| Step | Observed |
| --- | --- |
| Sign-in | From the account menu; the callback reached the open window (one process). New Auth user, device registered |
| Online add | Saved and `acknowledged`/`applied`; one task row on the server |
| Cold restart | `flutter run` restarted; the account reopened at start without the browser (store generation 1 to 2) |
| First offline attempt | Sign-out finished (journal `guest`), but no add was made on the account; the user repeated the step after signing in again |
| Offline add | Saved as `pending` (operation 2) |
| Offline sign-out with that edit | Journal `guest`; operation 2 still `pending` in the account's file |
| Sign-in again, online | Operation 2 uploaded: both `acknowledged`/`applied`, 2 task rows |

No failure was written to the debug log in any step.

### The four Windows reports of 22 December

Not reproduced. In today's first attempt the user worked in another
DoUrStuff window, not the one under `flutter run`, and that attempt also
left no trace in the app's files or on the server. That is one
explanation for the earlier reports; it is not proven. If an action does
nothing again in a debug build, the console names any failure's type and
place on the instrumented paths, a quick add ignored while a save runs,
and whether a sign-in step is stuck behind another.

### Two installations with development sign-in

The emulator signed in through the app to the same account as Windows
(same profile owner on both). Chrome on the emulator returned without
showing a GitHub page: it was still signed in to github.com from the
22 December run.

| Step | Observed |
| --- | --- |
| Emulator after sign-in | Showed the 2 tasks from Windows |
| Add on the emulator | Appeared on Windows |
| Add and complete on Windows | Appeared on the emulator |
| End state | Server: 4 tasks, 2 devices, one Auth user. Windows operations 1–4 and the emulator's operation 1 `acknowledged`; both clients at cursor 5 with the same 9 records |
| Android offline sign-out with an unsent edit | Gateway stopped, a task added on the emulator, Sign out: journal `guest`, operation 2 `pending` in the account's file |

### Not run (the user's decision, 23 December)

The user judged the remaining Android in-app checks not worth the time:
cancellation, a stale callback and a cold restart with the GitHub session
on Android. Cancellation and stale callbacks remain covered only by the
synthetic profile probe on Android (and in the app on Windows, 22 December);
the cold restart only by the 22 December magic-link run on the emulator.
This relaxes the 3.2 exit as recorded; it is not a pass.

### Cleanup

Both apps stopped, the emulator stopped, its PIN cleared, the handler
restored. The test account's Auth user and server data were deleted: no
Auth users remain and no rows for that owner remain in the 25
`sync_private` tables with an `owner_id` column. Local app data is left on
both devices: the account files (the emulator's with one unsent edit for
the deleted account) and the guest profiles, which include a task the user
added on Windows. The emulator's Chrome may still be signed in to
github.com: the user should sign out there and remove any saved password,
and revoke the development OAuth app's grant on GitHub when testing ends.

### Seen in passing

A debug-only Drift warning at sign-in that `AppDatabase` was created twice.
The guest and account profiles each open their own file, so each has its
own executor; the warning's race needs a shared one. Left as is.

### Not verified

- Release or packaged (MSIX) builds with sign-in; a physical Android device
  or OEM Keystore.
- Android in-app cancellation, stale callback and cold restart (above).

### Next

1. The activation items in the [backlog](../backlog.md#phase-3-accounts-and-tested-two-device-sync).
2. S3 (3.4 remainder), then S4, S5 and R1; local tracks L5, D2, D3.

## Handoff — S1 in-app sign-in on Windows, 22 December 2026

Branch `claude/s1-windows-sign-in` from `origin/main` at `589bd9e`.
Evidence only: no code, schema, migration or wire change.

### Setup

Windows 11 Home 10.0.26300, with the user's approval to install the VS C++
ATL component, which the local build lacked; `flutter build windows
--release --no-pub` then succeeded. Debug build of `589bd9e` with
`DOURSTUFF_SYNC_URL=http://127.0.0.1:54321`, the local publishable key and
epoch, and `DOURSTUFF_DEVELOPMENT_SIGN_IN=true` (runner SHA-256
`26e9567c7abaf0809e284518f802421b8bb807925c3a344bec68aab2d51350ff`).
Local stack `dourstuff-local` with the development OAuth app. The
current user's `app.dourstuff.probe` handler was pointed at this build for
the run and restored afterwards to its earlier command. The GitHub account
was the user's own, as in the [Android run](#handoff--s1-github-sign-in-on-the-android-emulator-22-december-2026);
it is not named here. The user's default browser was already signed in to
GitHub, so after the first sign-in GitHub returned without a page.

The first run was started from a terminal and driven by the user. The
second ran under `flutter run`. After its first sign-in the steps were
called through the debug VM service: the session's own `signIn()` and
`signOut()`, the quick-add form's own save (`capture()`) with the title
set in its field, and, for the cancellation only,
`AccountProfiles.begin()`, which records a pending attempt without
opening the browser. Two temporary hooks were loaded by hot reload
only to reach those objects and were then reverted; the built files did
not contain them. Offline means the local API gateway container was
stopped (`curl` exit 7 on port 54321).

| Step | Observed |
| --- | --- |
| Sign-in | From the account menu. The browser's callback started a second process, which handed it to the open window and exited: one process remained. Local Auth logged `/callback` 302 and `/token` 200. Journal `active` with a 294-byte sealed secret |
| Upload | A task added in the app was `acknowledged` with an applied receipt, one task row on the server. The guest profile had no tasks |
| Cold restart | The app was closed and started again under `flutter run`. It reopened the account profile without the browser: one new `/token` 200, journal still `active` |
| Online add | Saved and `acknowledged` (operation 2) |
| Offline add | Saved as `pending` (operation 3) with no form error; the notice went from "Syncing." to "The backend could not be reached. Changes are kept on this device; retrying." |
| Offline sign-out | "Signed out. These are the tasks saved on this device." Journal `guest,1,1,1`; operation 3 still `pending` in the account's file |
| Sign-in again | With the gateway back, the same account profile opened. Operation 3 uploaded: all three `acknowledged`/`applied`, 3 task rows on the server, "Last sync completed" |
| Cancellation | After `signOut()`, `AccountProfiles.begin()` began a sign-in without opening the browser (journal `pending`). `Start-Process` on `...?attempt=<that generation>&error=access_denied` went through the Windows handler to the open window: "Sign-in was cancelled or refused. Nothing was changed.", journal `guest,1,1,1`, no `/token` request, one process |
| Stale callback | The same cancelled generation with a synthetic `code`: ignored. Journal, notice and `/token` count (70) unchanged |
| Replay | After a new sign-in (`active`, `/token` 71), a callback for that active generation with a synthetic `code`: ignored. Same generation, still signed in, `/token` still 71 |
| Cleanup | Signed out (`guest,1,1,1`), app stopped, handler restored, temporary hooks reverted. The account's Auth user and `account_state` were deleted: no Auth users remain and no rows for that owner remain in the 24 `sync_private` tables with an `owner_id` column. The local app data under `%APPDATA%\app.dourstuff` was left in place: a guest profile with one task the user added, and the signed-out account file |

### Reported but not reproduced

Four user reports in two runs, all on the account profile:

1. First run, online, before the first successful add: twice, adding did
   not work.
2. First run, gateway stopped: an add and then Sign out left no trace.
   The journal stayed `active`, the account file had no new operation,
   and the user saw the app still signed in.
3. Second run, gateway stopped: an add failed. The sign-out that followed
   worked (journal `guest` at 23:00:42).

What the screen showed ("Could not save", or nothing at all) was not
recorded for any of them. That matters: the form shows only "Could not
save" and logs nothing when the save throws, but `capture()` also returns
without a message while an earlier save is still running, and a sign-in
step such as sign-out waits behind any earlier step. The app was idle
each time and synced once the gateway was back. The same steps through
the form's own save and the session's own calls worked (table above).
This is in the backlog.

### Not verified or not done

- No packaged (MSIX) or release build with sign-in; debug build only.
- The stale and replayed callbacks used synthetic codes. The coordinator
  checks the attempt before any network call, which the unchanged
  `/token` counts show; a replay with a real captured code ran on Android.
- The cancellation was a simulated denial delivered through the handler,
  not the Cancel button on GitHub's page.
- Sign-out is local only (as on Android): the refresh token stays valid on
  the server until it expires.
- On Android, cancellation and sign-out with unsent edits ran only in the
  synthetic profile probe, not in the app.
- No physical Android device or OEM Keystore. No two-installation run
  with sign-in.

### Next checks

1. The user-reported add and sign-out failures on Windows: reproduce
   with a person at the keyboard under `flutter run`, then find the cause.
2. A two-installation run with development sign-in (emulator and Windows)
   against the local stack.
3. Android in the app: cancellation, a stale callback and sign-out with
   unsent edits (so far only the synthetic profile probe), and a cold
   restart with the GitHub session. Needed for the 3.2 exit.
4. Before any further browser work on `DoUrStuff_API_30_x64`: confirm the
   user has signed out of github.com there and removed the saved
   password. The user's grant to the development OAuth app still stands
   (it was used again here); revoke it on GitHub when testing ends.
5. The remaining activation items in the backlog, then S3 and R1.

## Handoff — S1 GitHub sign-in on the Android emulator, 22 December 2026

Branch `claude/s1-android-exchange` from `origin/main` at `669b293`.
Evidence only: no code, schema, migration or wire change. Both runs used
builds of `669b293` (PR 54).

### GitHub exchange in the app

Android 11 x86_64 emulator `DoUrStuff_API_30_x64` (Google APIs build
`RSR1.240422.006/12134477`, Chrome 83.0.4103.106). Debug build from
`python tool/run_development_sign_in.py start` against the local stack
(`127.0.0.1:54321` through `adb reverse`). Local Auth had GitHub enabled
with the development OAuth app "DoUrStuff Local Development"; its secret
stays in the container environment. With the user's approval a throwaway
PIN was set for the Keystore check and cleared at the end.

| Step | Observed |
| --- | --- |
| Internet | The emulator's Wi-Fi and mobile data were off, so it had no default route. `svc wifi enable` and `svc data enable` restored it. The emulator was started with `-dns-server 8.8.8.8,1.1.1.1` |
| GitHub account | The user signed in on github.com in the emulator's Chrome. By the user's choice this was their own GitHub account, not a synthetic one. Only the local stack saw it. Its local Auth user and server data were deleted afterwards, and it is not named here |
| Two-factor | GitHub showed only its passkey page. Chrome 83 has no WebAuthn, and the page's More options menu did not open. Loading `https://github.com/sessions/two-factor/app` in the same tab gave the authenticator-code page |
| Expired attempt | GitHub came back to local Auth's `/callback` long after the attempt began, after the two-factor detour. Local Auth's own OAuth state had expired, and it answered "OAuth state has expired" and sent the browser to its site URL `127.0.0.1:3000`, which nothing serves. The app got no callback and still showed "Finish signing in with GitHub in the browser." |
| Sign-in | A new attempt from the account menu went straight through, because GitHub kept its session. Local Auth logged `/authorize` 302, `/callback` 302 and `/token` 200. The app showed "Signed in (development) and syncing with 127.0.0.1" and "Last sync completed". Journal `active` with a 40-byte sealed secret |
| Upload | A task added in the app reached the server: one task row with that title for the owner. The guest task was neither on the server nor in the account view |
| Sign-out | The guest profile and its task shown with "Signed out. These are the tasks saved on this device." Journal `guest,1,1,1` |
| Replay | A second sign-in reopened the same account profile with its task. Its callback URL was captured from Chrome's DevTools socket (`adb forward`) into a private file and never printed. Its `attempt` matched the journal's generation. It was delivered again with an implicit VIEW intent and the app came to the front. The journal's phase, generation and sealed secret were unchanged, and local Auth got no new `/token` request (66 before, 66 after). The app stayed signed in. The file was then deleted |
| Cleanup | Signed out (`guest,1,1,1`). `run_development_sign_in.py stop` removed the port mapping and session folder. The account's Auth user and `account_state` were deleted: no Auth users remain, and no rows for that owner remain in the 25 `sync_private` tables with an owner. PIN cleared, emulator stopped. **Not cleaned:** the emulator's Chrome is still signed in to github.com with that account and holds its saved password, and the account's grant to the development OAuth app was not revoked. The user is to sign out and remove the password in the emulator (or wipe the AVD) and revoke the grant on GitHub; until then, do not reuse this AVD's Chrome for other work |

### Keystore profile probe

Same emulator, PIN set, `dumpsys trust` `deviceLocked=0`. Built with
`flutter build apk --debug --no-pub --target-platform android-x64 -t tool/credential_record_probe.dart`
(APK SHA-256 `e17aa3e0c1b04f2826711a71af39c0e887110cfb1c2711a97d22d1edb9fa03c5`).
Installed over the sign-in build, with a new
`files/credential-record-probe`. Each phase ran in its own process using the
[native probe procedure](#native-recovery-evidence):
`profile-seed` gave `passed profile-seed`; after a force-stop,
`profile-reopen` gave `passed profile-reopen`. As
[described](#synthetic-native-profile-probe), these modes cancel a login,
reject its stale callback, sign in, install an empty snapshot and commit an
offline task. They then reject a cold open, refresh through the Android
Keystore vault, match the pending operation, sign out and reject the old
handle. Synthetic inputs only; no browser or backend.

### Not verified or not done

- No physical device, OEM Keystore or hardware protection level.
- Windows: the in-app sign-in was not run (the local build lacks VS C++
  ATL). Only the earlier warm exchange through the development receiver
  ran on Windows.
- This run did not repeat a cold restart with the GitHub session,
  cancellation, or sign-out with unsent edits. The restart was seen with
  the magic-link stand-in on `e890d51`; the coordinator tests and the probe
  cover the rest.
- Sign-out is local only. The session's refresh token stays valid on the
  server until it expires. This follows the design (sign-out never waits for
  the Auth server); revoking on the server is not built.
- An attempt that expires while the user is still on GitHub leaves the
  browser on an unreachable page. The app keeps its "Finish signing in"
  notice until the next sign-in. Both are in the backlog.
- No two-installation run with sign-in.

### Next checks

1. Before any further browser work on `DoUrStuff_API_30_x64`: confirm the
   user has signed out of github.com there (see Cleanup above).
2. The in-app sign-in on Windows, needed for the 3.2 exit (the local build
   needs the VS C++ ATL component, which needs the user's approval to
   install; or use a CI-built artifact). With it, repeat a cold restart,
   cancellation and sign-out with unsent edits in the app.
3. A two-installation run with development sign-in (emulator and a second
   client) against the local stack.
4. The remaining activation items in the backlog, then S3 and R1.

## Handoff — Phase 3.3 development sign-in, 22 December 2026

Branch `claude/account-sign-in` (PR 54) from `origin/main` at `520743c`. No
schema, migration or wire change. New dependencies: `app_links` 7.2.2 and
`url_launcher` 6.3.3, the versions the development receiver already uses.

### What changed

- **Development sign-in.** A debug build with
  `DOURSTUFF_DEVELOPMENT_SIGN_IN=true` and a usable `SyncBuildConfig` has
  an account button in the task screen. It signs in with GitHub through
  `AccountProfiles`, opens the account profile on the task screen through
  its read model and worker, resumes and suspends the worker when the app
  is shown and hidden, reopens the account at start after renewing the
  session, and signs out back to the guest profile. Any other build is the
  guest app. See [development sign-in](../architecture/phase-3-sync.md#development-sign-in).
- **Callback routing in the app.** `app_links` delivers the callback,
  including a cold start's. The debug Android manifest declares the
  existing development redirect `app.dourstuff.probe://auth/callback`.
  The Windows runner forwards a launch whose only argument is that
  callback to the window already open of the same executable, as the
  receiver does; other launches start as before.
- **Profile-manager activation items** from the 21 December review of PR 52:
  every Auth request is bounded (30 s by default), so `close` cannot wait
  on a stalled renewal; the profile's transport is closed with it; a
  request waiting for a renewal is released when the profile is given up,
  so sign-out and a new sign-in during a renewal do not wait for the Auth
  server, and the late renewal is ignored. A refresh past the bound stays
  claimed until it is answered, or for at most ten times the bound, and
  is not sent twice (review of PR 54).
- **Review of PR 54.** Besides the late refresh: a profile closed by
  another process is given up in turn with the other sign-in steps, and
  only if it is still the one shown; the screen swap does not wait for a
  frame while the app is hidden; the Windows forwarding event is named per
  executable; while a session is kept offline the menu offers Try again
  and Sign out, not a new sign-in that would end it.
- **Test fixture.** `FakeServer` issues snapshots that expire a day after
  its own time, which was fixed at 21 December. Tests whose workers read
  the real clock started failing at 00:00 UTC on 22 December, on `main`
  too (11 in `test/account_profile_sync_test.dart` were seen failing on
  unchanged code). Those tests now start the fake server at the real time.
- `tool/run_development_sign_in.py` builds, installs and launches the
  sign-in build on an emulator against the local stack, and can stand in
  for the GitHub page (below).

### Local checks

- `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib`:
  121 files, 0 changed.
- `flutter analyze --no-pub`: no issues.
- `flutter test --no-pub --timeout 120s`: 525 passed (504 before). New:
  `test/account_sign_in_test.dart` (12: the flag, sign-in and callback,
  ignored links, refusal, no browser, restart online and offline,
  sign-out order, signed out by another process, hidden app, the task
  screen swapping profiles, no account control in the guest app) and 9 in
  `test/account_profile_sync_test.dart` (a refresh past the bound answered
  late and not sent twice, a late "no answer" and closing during a late
  refresh keeping the token, the cap on a refresh that never settles, a
  refresh settling after the cap leaving a newer one alone (fails with its
  claim check removed), the
  worker offline rather than signed out during a late renewal, an
  unanswered exchange, close bounded during
  a stalled renewal, sign-out and a new sign-in during a renewal). With
  the release removed, the last two time out.
- `python tool/test_backend_sign_in.py --supabase <CLI> --dart <dart.bat>`:
  PASS, two installations converged; 2 refreshes, 4 access tokens.

### Emulator run, 22 December

Run on the PR's first head (`e890d51`), before the review fixes above.

Android 11 x86_64 emulator `DoUrStuff_API_30_x64`, debug build from
`python tool/run_development_sign_in.py start` against the local stack
(`127.0.0.1:54321` through `adb reverse`). The build carried the flag,
the local URL, the local publishable key and the epoch; no token.

| Step | Observed |
| --- | --- |
| Guest start | The existing guest task shown, with the account button |
| Sign-in without a screen lock | Refused at the Keystore check (`isDeviceSecure`); the app stayed on the guest profile with a message. With the user's approval a throwaway PIN was then set, and cleared at the end |
| Sign-in | A sealed verifier was stored and Chrome opened the local authorize URL, which sent it on to github.com. The emulator has no internet, so the GitHub page did not load. Chrome's first-run terms were accepted with the user's approval, statistics unticked, sync declined |
| Stand-in for GitHub | `complete` read the GitHub tab's `state`, took the PKCE challenge and redirect from the local Auth server's flow record, had the server issue a code through a magic link to a new synthetic user, and opened the resulting callback with an implicit VIEW intent |
| Callback | The app exchanged the code with the local Auth server, opened an empty account profile and showed "Last sync completed" |
| Upload | A task added in the app reached the server: one device, one receipt, one task row with that title for the synthetic owner. The guest task appears nowhere on the server |
| Cold restart | After force-stop, the app renewed the session and reopened the account with its task |
| Sign-out | The guest profile and its task shown again; journal `guest,1,1,1`; the account's file kept under `development-sign-in/profiles/` |
| Replay | A second sign-in (new synthetic user, empty profile); the same callback delivered again 8 s later was ignored: still signed in, journal `active` |
| Cleanup | Signed out (`guest,1,1,1`), synthetic users deleted, port mapping removed, PIN cleared |

### Not verified or not done

- The GitHub page itself: the magic link stood in for it. A real GitHub
  exchange in the app, on Android or Windows, is still S1.
- Windows: the runner change and the `app_links` and `url_launcher`
  plugins were not built here (the local Windows build fails for missing
  VS C++ ATL); CI builds Windows. No Windows routing or sign-in was run.
- The first-instance election on Windows is only for callback launches;
  two ordinary launches still open two windows, as before.
- An offline cold start shows the guest profile and offers **Try again**;
  opening the account offline is still undecided (backlog).
- No physical device, no packaged build, no two-device run with sign-in.
- A debug build without the flag also declares the development redirect
  in its manifest and turns off Flutter's own deep-link handling; the app
  does not listen for it, and with the receiver installed too Android asks
  which app opens the link.
- A profile given up by another process closes its file before the task
  screen swaps to the guest profile, so the screen can show the closed
  profile's error for a frame. Sign-out and a new sign-in swap first.
- Not covered by a test: a worker that stops on its own because another
  process replaced the account file (`StaleAccountProfile`), the case
  `AccountProfiles.retire` is for; a late refresh that is refused or that
  answers after sign-out (handled by the same claim checks as before).

### Next checks

1. S1: the real GitHub exchange on the Android emulator with replay and
   sign-out, now in the app itself (needs the synthetic GitHub account in
   the emulator's browser and internet on the emulator), and the Keystore
   probe.
2. A two-installation run with development sign-in (emulator and a
   second client) against the local stack.
3. The remaining activation items in the backlog.

## Handoff — Phase 3.3 build configuration, 21 December 2026

Branch `claude/sync-build-configuration` from `origin/main` at `e15dd28`.
No schema, migration or wire change. The app is still guest-only, apart
from the debug-only development preview.

The user decided on 21 December that an installation learns the server
epoch from build configuration, not from a new server call.

### What changed

- `lib/data/sync/sync_build_config.dart`: `SyncBuildConfig` reads
  `DOURSTUFF_SYNC_URL`, `DOURSTUFF_SYNC_KEY` and `DOURSTUFF_SYNC_EPOCH`
  from the build. None given means no backend. Some missing, an origin
  neither adapter would accept, a key a header cannot carry, a secret key
  (`sb_secret_`), a signed key whose role is not `anon`, or an epoch that
  is not a lowercase UUID also mean no backend, with a problem that names
  the value and never repeats it. A configuration gives the sign-in
  adapter and the profile manager's sync configuration.
- `lib/main.dart` reads it at start, prints a problem to the debug log and
  continues as a guest either way. It does nothing else with it.
- `tool/check_backend_sign_in.dart` builds its installations from a
  `SyncBuildConfig` read from the same three values.
- The debug-only preview is now asked for by `DOURSTUFF_SYNC_TOKEN`
  alone. It shares the other three names, and before this a debug build
  carrying them without a token threw at start and showed the storage
  failure screen. The independent review found this.
- `config/sync.example.json` lists the three names for
  `--dart-define-from-file`; the
  [setup runbook](../runbooks/setup.md#sync-backend-values) and the
  [architecture note](../architecture/phase-3-sync.md#build-configuration)
  describe them.

### Local checks

- `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib`:
  119 files, 0 changed.
- `flutter analyze --no-pub`: no issues.
- `flutter test --no-pub --timeout 120s`: 504 passed (495 before). New:
  `test/sync_build_config_test.dart` (8) and one preview test.
- A throwaway script run with `dart run -D...` read the compiled values:
  all three gave a configuration; the origin alone gave
  `Missing DOURSTUFF_SYNC_KEY, DOURSTUFF_SYNC_EPOCH.`; none gave no
  backend and no problem. The script was not kept.
- `python tool/test_backend_sign_in.py --supabase <CLI> --dart <dart.bat>`:
  PASS with the installations built from the configuration: two
  installations signed in to one synthetic account and converged; 2
  refreshes on the first installation, 4 access tokens.

### Not verified or not done

- No APK or Windows build was made with the values, locally or in CI; CI
  builds pass none. That `flutter build --dart-define-from-file` delivers
  them to the app was not checked, only `dart run -D`. In particular, a
  debug build with the three values and no preview token reaching guest
  startup was never built or launched; it rests on the test of the
  preview's reader and on reading `lib/main.dart`.
- A debug build with the preview token but without all three other
  values still fails at start, as before. Development only.
- The app does not act on the configuration: no sign-in entry point, no
  callback routing in the main app. Everything listed as not verified in
  the handoff below still stands, except the epoch decision.
- No hosted project exists in this evidence; only the local stack and
  synthetic values were used.
- The role check reads a signed key's claims without verifying it. It
  catches a wrong key pasted by mistake; the server still decides what a
  key may do.

### Next checks

1. A sign-in entry point in the app behind a development flag, built
   from `SyncBuildConfig`, with callback routing taken from
   `development/callback_receiver`.
2. The profile-manager activation items in the backlog.
3. S1: the Android browser exchange and the Keystore probe.

## Handoff — Phase 3.3 sync from a signed-in session, 21 December 2026

Branch `claude/account-from-sign-in` from `origin/main` at `6c0f287`. No
schema, migration or wire change. The app is still guest-only: nothing in
`lib/app` or `lib/main.dart` changed, and no sign-in screen exists.

### What changed

- A sign-in or refresh result now carries the Auth server's access token
  and its lifetime (`VerifiedSession`). The coordinator keeps the token in
  memory for the lease it verified, hands it out until one minute before
  it expires, and never seals, writes or logs it. Sign-out, a new sign-in,
  closing and a refused refresh forget it. A session without an access
  token or lifetime is not accepted.
- A refresh the Auth server did not answer (`SignInUnavailable`) puts the
  same sealed record back and returns the new result `unavailable`.
  Before, any failed refresh destroyed the stored token, so being offline
  when a token ran out ended the session. A refused refresh still does.
- `AccountProfiles` takes an optional sync configuration (server epoch,
  a transport factory, poll interval). An opened `AccountProfile` then has
  a `worker` whose requests carry that session's token, and `tasks`, the
  read model, whose saves wake the worker. There is one refresh at a time
  for a lease: token requests and a caller's own `refresh` share it, and
  `close` waits for it. Closing the profile (sign-out, a new sign-in,
  `close`, a session replaced by another process) stops the worker, waits
  for task calls in flight, then closes the file.
- The real adapter reports no answer, a 5xx reply and HTTP 429 as
  `SignInUnavailable`; any other Auth error counts as a refusal.
- When the server refuses a token the device still believes in, the
  profile renews once and resumes; a second refusal waits in
  `signInRequired`.
- The transport reports a token that could not be renewed for lack of an
  answer as `unavailable`, so the worker retries instead of asking for
  sign-in.

### Local checks

- `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib`:
  117 files, 0 changed.
- `flutter analyze --no-pub`: no issues, in the app and in
  `development/callback_receiver`.
- `flutter test --no-pub --timeout 120s`: 495 passed (476 before). New:
  `test/account_profile_sync_test.dart` (17), one transport test, one
  test of the real adapter telling a refused refresh (HTTP 400) from
  HTTP 429 and from no answer (closed port).
- `python tool/test_backend_sign_in.py --supabase <CLI> --dart <dart.bat>`:
  PASS. Two installations signed in to one synthetic account on the local
  Auth server and synced through the profile manager against local
  PostgreSQL. Seen: the first installation's task on the second; with the
  first installation's clock two hours ahead, exactly one refresh through
  the app's adapter, a different access token, and the next task arriving
  on the second; after a restart, opening refused until a refresh, then
  the tasks still there and a completion from the second installation
  arriving; sign-out closing the worker and the task repository; signing
  in again finding the same tasks.
- `tool/test_backend_worker.py`, `tool/test_backend_read_model.py` and
  `tool/test_backend_transport.py`: PASS, unchanged.

### Not verified or not done

- No GitHub browser exchange: the backend check signs in with a synthetic
  password account, and an in-memory stand-in replaces DPAPI and Keystore.
  The refresh is the app's real adapter.
- The app does not use any of this. A sign-in screen, callback routing in
  the main app, and the project URL and client key as build configuration
  are not built.
- How a new installation learns the server epoch is undecided. The server
  refuses registration without the exact epoch and has no call that
  reveals it; tests and the backend check read it from PostgreSQL.
- An offline cold start still cannot open the account profile: opening
  needs a completed refresh. What changed is that the attempt no longer
  destroys the session.
- A process that dies during a refresh still loses the stored token, so
  the next start asks for sign-in. A lock error in the sign-in journal
  during a renewal is reported as a refused session, not an outage.
- The transport built for a profile is not closed with it; the sync
  configuration has no hook for that yet.
- `AccountProfiles.close` waits for a renewal in flight with no time
  limit of its own, and the Auth client sets none: a stalled connection
  holds the close until the operating system gives up. A refresh started
  in the instant after that wait is not waited for.
- An HTTP 429 with an empty body is still taken as a refusal. After a
  profile closes, a watched task stream gets an error, not an end.
- Not tested: sign-out or a new sign-in while a renewal is held, and two
  profile managers on one journal renewing at once.
- A token outliving its lifetime on the real clock (one hour) was not
  waited out; expiry was simulated by moving the installation's clock.
- No Android or Windows build was made locally for this change.
- The other [activation items](../backlog.md) for the profile manager.
- Everything listed as open in the handoffs below still applies.

### Review

The independent review found nothing blocking. Changed after it: a
caller's own refresh now shares the worker's renewal instead of racing
it; `close` waits for a renewal instead of losing the session when the
Auth server does not answer; a session replaced by another process closes
the profile at the worker's next request; HTTP 429 is no longer taken as
a refusal; a lifetime too short to use is rejected; the test of
concurrent renewal now has concurrent callers. While testing those, one
run in three printed an unhandled "database has already been closed"
error from the database isolate: a task read begun while the profile was
being closed. The task repository now refuses calls once closing starts
and closing waits for those in flight; five repeats of the three affected
test files and the full suite printed none. The review of those changes
found no defect; its remaining points are in the list above.

### Next checks

1. Decide how an installation learns the server epoch: build
   configuration alongside the URL and key, or a server call.
2. Build configuration for the project URL and client key, and a sign-in
   entry point in the app behind a development flag, with callback
   routing taken from the development receiver.
3. The remaining activation items, then milestone 3.2's Android exchange.

## Handoff — Phase 3.3 preview on the Android emulator, 21 December 2026

Branch `claude/preview-emulator-run` from `origin/main` at `6607170`. No
application code changed. Added: `tool/run_account_preview.py`, a launcher
for a manual run of the account preview on an Android device or emulator,
and `tool/preview_peer.dart`, a second device for it.

### Emulator run

Emulator: AVD `DoUrStuff_API_30_x64`, serial `emulator-5556`, Android 11,
x86_64, started without a window. Backend: the local Supabase stack on this
PC, reached from the emulator through `adb reverse tcp:54321 tcp:54321`.
One synthetic Auth account, created and deleted by the launcher. The second
device was `tool/preview_peer.dart` on this PC: a real SQLite account
profile with its own worker, used through the account read model. The
screen was read from `adb exec-out screencap` captures; input was `adb
shell input`.

| Step | Observed |
| --- | --- |
| `python tool/run_account_preview.py start --device emulator-5556 --supabase <CLI> --flutter <flutter.bat> --adb <adb.exe>` | Debug package built with the four values, installed and launched. A capture 8 seconds later showed the preview notice containing "Last sync completed." and an empty list |
| Second device: `peer <session> add "From the second device"` | A capture 14 seconds later showed the task on the emulator. Nothing was touched on the emulator in between |
| Typed a title on the emulator and tapped Add task | The next capture showed it listed. The second device listed it when run 6 seconds later |
| Ticked the downloaded task on the emulator | Shown as completed; the second device listed it as completed on its next run |
| Second device renamed the emulator's task | A capture 14 seconds later showed the new title on the emulator, untouched in between |
| Home key, then the second device added a task, 15 seconds, app brought back | A capture 6 seconds after return showed the task |
| `adb reverse --remove`, then a task saved on the emulator | Saved and listed |
| `am force-stop`, relaunch, still without the backend | Four tasks counted in the header, three of them on screen, and the notice read "The backend could not be reached. Changes are kept on this device; retrying." |
| `adb reverse` restored, app hidden and shown again | The second device listed the offline task on its next run |
| `python tool/run_account_preview.py stop <session>` | Synthetic account and session directory deleted |
| `flutter build apk --debug`, `adb install -r`, launch | A normal build opened the guest profile with the task from the October acceptance run still present. Emulator shut down with `adb emu kill` |

Seen in each direction:

| Change | Second device to emulator | Emulator to second device |
| --- | --- | --- |
| Create | Yes | Yes |
| Rename | Yes | Not tried |
| Completion | Yes (second run, below) | Yes |

Only the emulator shows convergence without a refresh: it received every
change with no input. The second device is a command that downloads each
time it is run, which is a refresh by another name.

A second, shorter run used the launcher as revised after review, with the
default `flutter` and `dart` names: `start`; the second device added a
task and completed it; a capture 14 seconds later showed it completed on
the emulator; `stop` left no session directory, no built package, no port
forward and no running app process. A normal build was then reinstalled.

This is the 3.3 exit behaviour (create, title and status reaching a second
client, and reaching the app without a manual refresh) seen on an
emulator, with a fixed token in place of sign-in.

### Not verified or not done

- Whether the worker actually stopped while the app was hidden was not
  observed; only that the task arrived after return.
- The "paused", "session refused" and recovery wordings were not seen on
  the device. Token expiry (one hour) was not waited out.
- No latency was measured. Each result is one screen capture taken a
  fixed number of seconds after the step.
- The offline task was uploaded after the port forward was restored and
  the app was hidden and shown, which resumes sync. Upload by the retry
  timer alone was not observed.
- A rename made on the emulator was not tried.
- Edits in the task editor (description, priority, estimate, due) and the
  refused actions were not exercised on the device.
- A physical device, a release build, Windows, a hosted backend and two
  app installations talking to each other. The second device was a
  command-line client, not a second copy of the app.
- The emulator's app data still holds the preview's profile file with the
  synthetic tasks, under `development-preview/`. The guest profile was
  not touched.
- The launcher writes the synthetic account's access token to a session
  directory; the debug package and build intermediates embed it, and the
  build may pass it to its own child processes on their command line.
  It is for the local stack only and lasts an hour. `stop` deletes the
  account, the directory and the built package, not the intermediates or
  the package on the device. The launcher has no automated test.
- After the second run, a review of the revised launcher led to two more
  changes that were compiled but not run: `peer` and `stop` resolve the
  session path, and `stop` carries on to delete the account when adb
  cannot be started or does not answer. Left as they are: `stop` runs
  the adb program recorded in the session file, a failed `start` can
  leave the port forward in place, and the launcher must be started from
  the repository root.
- Everything listed as open in the handoff below still applies, except
  the run of the preview in the app.

### Checks and review

- `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib`
  and `flutter analyze --no-pub` passed with the two new tools. No test
  was added or changed, and `flutter test` was not rerun.
- The independent review found nothing blocking. It corrected these
  statements (direction of each change, "without a refresh", captures
  described as latencies) and led to the launcher changes in the second
  run: cleanup that cannot be skipped, the account taken from the
  session's own token, the built package deleted, the app stopped and
  the port forward removed on `stop`, and program names resolved on
  Windows.

### Next checks

The remaining 3.3 items: an access token from sign-in, backend
configuration and the server epoch without build-time values, starting
the worker from sign-in, and the open [activation items](../backlog.md)
for the profile manager. Milestone 3.2's Android exchange and Keystore
probe remain open as described below.

## Handoff — Phase 3.3 account read model, 21 December 2026

Branch `claude/account-read-model` from `origin/main` at `4b3bcf5`, PR 50
(merged as `6607170`).
Third
sub-item of milestone 3.3 (re-plan track S2). No schema, wire protocol,
backend migration or dependency change. A normal build still opens as a
guest and is unchanged.

`AccountTaskRepository` puts an account profile behind the task screen
through the existing `TaskRepository` interface, and a debug build given
four `--dart-define` values opens one against the local test backend with a
sync worker. What it reads, how it chooses bases and what the preview
refuses are in the
[architecture notes](../architecture/phase-3-sync.md#account-read-model-and-development-preview).
`AccountStore` gained `tasks`, `watchChanges` and
`AccountProjection.baseOf`, and now marks its tables changed in each write
transaction.

One fault in existing code was found and fixed: `AccountStore` refused a
download whose status history came from this device's own `task.edit`
(it allowed only `task.create` and `task.status`), although the protocol,
the codec and the server allow an edit to carry the status group. A device
that saved status together with another field then stopped in `blocked`.
The backend check found it; the in-memory test server now sends status
history, and the assertions added for it fail without the fix.

A local account profile cannot accept a task before its first server
snapshot, so a flag that only swapped the repository would have shown an
empty, read-only screen. The preview therefore also starts the worker; it
takes a fixed access token for a synthetic account in place of sign-in.

### Local checks

- `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib`
  and `flutter analyze --no-pub` passed. `flutter test --no-pub --timeout 120s`
  passed 476 (467 before; 9 new in `test/account_task_repository_test.dart`).
- The new tests use real SQLite files and the in-memory server from the
  worker tests, which accepts every operation and does not check bases. It
  now sends a status history event with each status change, as the server
  does.
  They cover: an empty profile refusing a task before its snapshot; create,
  edit of five fields and completion shown by the stream as each commits,
  with the bases written (pending predecessor, absent, downloaded revision)
  and every field projecting as applied; an edit based on a receipt while
  the download is failing; a second device's stream showing a task after
  its worker's pass with no read request, then its rename and completion
  reaching the first; an edit of a field that changed since the editor
  opened refused, an untouched field not blocking, an unchanged save
  writing nothing, and status with another field saved as one edit and
  downloaded again; tags, milestones, repeat, delete, tag and snooze calls
  refused with nothing written; a downloaded task edited here keeping no
  creation time; the preview accepting only a loopback `http` backend
  (`127.0.0.1`, `localhost`, `::1`) and a token naming an account, without
  echoing the token; a save starting an upload without rewriting the
  notice, the notice saying paused after `suspend`, and following the
  worker into a refused session. One widget test runs the real task screen over an account
  profile (in-memory SQLite): a task from another device appears after
  this device's pass, a task is captured and one completed from the screen,
  the other device receives both, and the notice text updates.
- `python tool/local_backend.py` reported nine pinned services, eight
  healthy healthchecks and loopback-only ports (Docker Desktop was already
  running).
- `python tool/test_backend_read_model.py --supabase <CLI> --dart <dart>`
  passed. It creates one synthetic Auth user and runs
  `tool/check_backend_read_model.dart`: two real SQLite stores, each read
  and written only through `AccountTaskRepository`, each with a worker over
  `SupabaseSyncTransport`, against local PostgreSQL. Client A creates a
  task with description, estimate and due date, renames and re-prioritises
  it and completes it before any upload; the server applied every field of
  the three chained commands. A renames again, uploads with the download
  failing, renames once more on the receipt, and the server applied that
  too. Client B's stream shows every field after its first sync without a
  read call. B reopens the task and changes its notes in one edit; A's
  stream shows both after A's pass (5 commands from A, 1 from B, every
  field applied). Rerun after the review changes, together with
  `tool/test_backend_worker.py`; both passed.
- The independent review found no blocking defect. Changed after it: the
  notice no longer says synced for a suspended worker or rewrites itself
  on every background pass, and says that a change the server did not
  accept is not shown; refused actions show that they are not available
  instead of asking to try again; an unusable preview configuration is
  printed to the debug console (without the token); the worker is resumed
  and suspended on show and hide, not on focus; `baseOf` names its error
  when a value comes from another entity; an untouched title with outer
  spaces is no longer proposed; creation time is taken only from a
  creation on this device; one task is re-read after a save, not all.
  A second review of those changes found a leftover diagnostic step in
  the backend check that asserted a second pass instead of the first; it
  was removed and the check rerun, and passed.
- `flutter build apk --debug` built `app-debug.apk`. It was not installed or run.

### Not verified or not done

- The preview has not been run in the app on Windows or Android. The entry
  point's flag handling, the lifecycle calls (`resume` when shown,
  `suspend` when hidden) and the 10-second poll are compiled and analyzed
  only. No launcher creates the synthetic account and starts the app; the
  values must be supplied by hand, and how to pass the token without
  putting it on a command line is undecided.
- A local Windows build is still not possible on this PC (Visual Studio
  ATL component missing); Windows compilation rests on CI.
- Sign-in does not open an account profile. The access token is fixed for
  the run and is not refreshed; project configuration and the server epoch
  come from the command line.
- Tags, milestones, saved views, deletion, restore, repeating tasks,
  reminders and snooze are refused in the preview. The task screen still
  offers them and shows its ordinary failure message.
- A downloaded task shows the Unix epoch as its creation time, and
  "Created" and "Updated" in the editor are this device's command times
  only.
- Conflicts, held operations and recovery states are not shown; the notice
  gives one sentence per worker state. An edit the server answers with a
  conflict disappears from the list with no other sign. No test covers a
  conflict or equivalent outcome through the read model.
- The test server sends status history only with downloads, always with
  the original operation. A snapshot that carries such history, and
  history whose operation the server no longer retains, are not exercised
  through the read model.
- The store's status-history fix is covered through the worker and the
  backend check, not by a test of `applyPull` on its own.
- A task whose values this build cannot read is left out of the list
  without a count. The guest wording ("Saved on this device", the sync
  dialog in the app bar) still shows in the preview. Two spellings of the
  same backend address open different preview files.
- The notice is not a live region, so a change of sync state is not
  announced to a screen reader. A failure while opening the preview
  profile shows the storage-failure screen with no message; only an
  unusable configuration is printed.
- `baseOf` for a default-view preference whose value comes from a view
  deletion throws; nothing calls it for preferences yet.
- Reading projects every task on each change. It was not measured on a
  large profile.
- The account in the preview is taken from the token without verifying it
  locally.
- Everything listed as open for the worker below still applies.

### Next checks

Run the preview in the app against the local backend on one platform (a
second client can be `tool/check_backend_read_model.dart` or a second
window) and record it. Then the remaining 3.3 items: an access token from
sign-in, backend configuration and the server epoch without command-line
values, and the open [activation items](../backlog.md) for the profile
manager. Milestone 3.2's Android exchange and Keystore probe remain open
as described below.

## Handoff — Phase 3.3 sync worker, 21 December 2026

Branch `claude/sync-worker` from `origin/main` at `13a2101`, PR 49 (merged
as `4b3bcf5`). Second
sub-item of milestone 3.3 (re-plan track S2). No schema, wire protocol,
backend migration or dependency change. The app does not use the worker: it
still opens as a guest.

`AccountSyncWorker` drives one `AccountStore` through the transport port:
device registration, first snapshot, upload of pending batches and download.
Its states and retry rules are in the
[architecture notes](../architecture/phase-3-sync.md#sync-worker).
`AccountStore` gained two read methods for it, `syncState` and
`pendingBatch`.

### Local checks

- `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib`
  and `flutter analyze --no-pub` passed. `flutter test --no-pub` passed 467
  (437 before; 30 new in `test/account_sync_worker_test.dart`).
- The new tests use real SQLite files and an in-memory server written for
  the test, which keeps contiguous device sequences, returns the original
  receipt for a repeat, and serves a revision log and paged snapshots. It is
  not the SQL implementation. Time is driven by the test. They cover: first
  pass and no repeated registration or snapshot; two clients converging on
  create and rename; a lost upload answer retried into one mutation; a
  process ending inside an upload the server committed, then resuming from
  the reopened file into one mutation; retry delays growing, capped,
  jittered and reset; `Retry-After` respected and not shortened by a local
  save; a refused session waiting for `resume`; `unsupportedProtocol`
  blocking with an hourly retry; a deleted account being final; four server
  conditions and a restored profile stopping for recovery with pending work
  kept; batches of 32 in order and under the request size bound; work saved
  during a pass; paged downloads; a first snapshot continued from staged
  pages after a restart; an expired capture begun again; polling and
  `suspend`; a reply the store refuses, then recovery on the slow retry; a
  superseded profile; and `close` during a call. Added after review:
  `resume` during a pass that is then refused; a status listener calling
  `kick`, `suspend` and `resume`; `suspend` during a pass (one batch sent,
  the rest kept); an `already_processed` answer leaving the operation in
  `reconcile` and reported as `unreconciled`; a download longer than one
  pass; a server that promises more and sends nothing; a capture that keeps
  expiring; expiry by the device clock between pages and with the clock a
  day ahead; and the default scheduler polling on a real 40 ms timer and
  stopping on `suspend`.
- The independent review found no path that uploads on a guess, loses,
  duplicates or skips an operation. It found three state-machine faults,
  all fixed here and covered by the tests above: a `resume` during a pass
  that then halted was lost; calls from a status listener could throw or
  start a second pass; and any error while probing the store ended the
  worker for good. It also corrected statements in these documents.
- `python tool/local_backend.py` reported nine pinned services, eight
  healthy healthchecks and loopback-only ports (Docker Desktop was already
  running from the previous check).
- `python tool/test_backend_worker.py --supabase <CLI> --dart <dart>`
  passed. It creates one synthetic Auth user and runs
  `tool/check_backend_worker.dart`: two real SQLite stores, each with a
  worker over `SupabaseSyncTransport`, against local PostgreSQL. Client A
  bootstraps and creates a task; the server commits and the answer is
  discarded, the worker goes to `retrying`, and the next pass acknowledges
  it with one revision. A renames the task; the worker is closed inside the
  call after the server committed and the file reopened, the operation is
  still pending, and the new worker's pass acknowledges it with one
  revision. Client B bootstraps as a second device, sees the renamed task
  and completes it. A downloads; both end with the same title, status and
  revision (3 commands, 3 revisions, 4 uploads from A). A worker with an
  invalid token stops in `signInRequired` with nothing installed. Rerun
  after the review changes, together with `tool/test_backend_transport.py`;
  both passed.

### Not verified or not done

- The worker is not wired to the app, sign-in, the profile manager or app
  lifecycle events. Where the app gets an access token, the project URL and
  client key, and the server epoch is still to be built.
- "Crash" here means the worker closed inside the call and the SQLite file
  reopened in the same process. The process was not killed.
- Recovery is not implemented: the worker stops in `recoveryRequired`.
  Operations the store marks `reconcile` are left as they are.
- Retry and poll delays were checked with a test scheduler. A real timer
  fired only in one test, with a 40 ms poll; the backend harness runs with
  polling off and its one retry timer is cancelled before it fires. The
  60-second default and the real retry delays have not been waited out.
- The in-memory test server does not check the request cursor or payload
  identity and is not the SQL implementation; the server's own ordering of
  `cursorExpired`, `sequenceGap` and `payloadMismatch` is exercised only by
  the backend's SQL tests, not through the worker.
- A device clock more than 24 hours ahead cannot complete a first sync; the
  worker keeps retrying. No screen tells the user why.
- A hosted project, TLS, real rate limiting, Android, and long offline
  periods.
- The backend harnesses are not part of CI.
- The HTTP statuses of two server errors noted in the
  [architecture notes](../architecture/phase-3-sync.md#sync-worker) are
  still unchecked.

### Next checks

Milestone 3.3 continues with the account read model behind a development
flag, and with what the worker needs from the app: an access token source,
backend configuration, the server epoch, and the open
[activation items](../backlog.md) for the profile manager. Milestone 3.2's
Android exchange and Keystore probe remain open as described below.

## Handoff — Phase 3.3 transport adapter, 21 December 2026

Branch `claude/sync-slice` from `origin/main` at `6a375d3`, PR 48 (merged as
`13a2101`). First
sub-item of milestone 3.3 (re-plan track S2). No schema, wire protocol,
backend migration or dependency change. The app does not use the adapter:
it still opens as a guest.

`SupabaseSyncTransport` implements `AccountSyncTransport` over HTTPS with
`dart:io`; its outcome mapping is in the
[architecture notes](../architecture/phase-3-sync.md#transport-adapter).
The port gained the five calls that negotiate both the history and
resolution extensions, which is the form `AccountStore` stages and applies.

### Local checks

- `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib`
  and `flutter analyze --no-pub` passed. `flutter test --no-pub` passed 437
  (421 before; 16 new in `test/supabase_sync_transport_test.dart`). Those
  tests use a loopback HTTP server: request shape and headers; the function
  name and extension flags of all twelve remote calls, and the locally
  refused `resolveConflict`; status mapping; bounded `Retry-After`; no
  second request and no forwarded credentials for redirects 301, 302, 303,
  307 and 308; a missing, malformed, failing or stalled token source;
  cut-short and foreign bodies; a valid reply padded past the size limit;
  timeout, a closed transport and a refused connection; a raw socket server
  that sees its connection dropped after a timeout before the headers and
  inside the body; and rejected backend URLs and client keys.
- With redirects followed, the size limit removed and the abort on timeout
  removed, exactly the redirect, oversized-body and dropped-connection tests
  failed; the code was then restored.
- The independent review asked for the stronger redirect and size tests,
  the abort on timeout, 404 and 409 as retryable, and a local-only guard in
  the Dart harness. All are in this change, and the checks here were rerun
  after them.
- Docker Desktop was started for this run. `python tool/local_backend.py`
  reported nine pinned services, eight healthy healthchecks and
  loopback-only ports.
- `python tool/test_backend_transport.py --supabase <CLI> --dart <dart>`
  passed. It creates one synthetic Auth user and runs
  `tool/check_backend_transport.dart`, which drives two real SQLite account
  stores through the adapter against local PostgreSQL: client A registers,
  installs a snapshot, creates a task and uploads it with the first answer
  discarded and the retry returning identical receipts; client B registers
  as a second device, installs a snapshot that already holds the task,
  renames and completes it; both download and end with the same title,
  status and revision (3 commands, 3 pull pages, revision 3) and no
  recovery. A call with an invalid token returned `authenticationRequired`.
  The synthetic session reaches the Dart process only through its
  environment.

### Not verified or not done

- The check plays the part of the worker by hand: there is no worker,
  retry schedule, restart handling or crash-after-commit test yet.
- A hosted Supabase project, TLS, real rate limiting and real latency.
- The adapter on Android (the tests and the check ran on Windows).
- The harness supplies the server epoch and the session. Where the app
  gets an access token, the project URL and client key, and the server
  epoch is still to be built.
- The backend harness is not part of CI; CI runs the 16 loopback tests.
- `resolveRecovery` and `resolveCreateRecovery` are checked for the request
  they send, not against the backend.
- Nothing consumes the failure codes yet. The
  [architecture notes](../architecture/phase-3-sync.md#transport-adapter)
  list what the worker must decide, including HTTP statuses for two server
  errors that were not checked against the local stack.

### Next checks

Milestone 3.3 continues with the per-profile foreground worker (pending
batch selection, retry and restart, dropped response and crash after
commit), then the account read model behind a development flag. The open
[activation items](../backlog.md) for the profile manager come first where
the worker depends on them. Milestone 3.2's Android exchange and Keystore
probe remain open as described in the next section.

## Handoff — Phase 3.2 profile isolation, 20 December 2026

Based on [PR 37](https://github.com/ipar569/DoUrStuff/pull/37) merge
`c203092449df4ccff63eefb0aa435d11dba051f6`. The new
[profile lifecycle](../architecture/account-local-storage-v2.md#authenticated-profile-lifecycle)
is exercised through host tests with real SQLite files and synthetic
identity and credential adapters. The development receiver and shipping
guest entry point do not activate account profiles. SQLite stays at v3.
No wire protocol, backend migration or production changes.

Eleven new tests in `test/sign_in_coordinator_test.dart` cover cold refresh,
pending edits across X/Y switches, unchanged guest bytes, tokenless offline
work, cross-connection revocation, late disposal, missing or copied identity,
cancelled callbacks and sign-out racing a queued open. The deliberate
two-instance test emits Drift's debug warning about multiple instances.
Each file connection uses its own native executor.

Independent review found that a foreign legacy file could be backed up and
migrated before store binding rejected it. The native connection now checks
identity first. Tests compare bytes, directory contents, version and retained
rows for a guest v1 file, a v2 file with the wrong owner and an empty file.
The first run expected direct StateErrors. Drift wraps setup failures in
DriftRemoteException. After correcting the matcher all 26 coordinator tests
passed, including the new pre-migration cases.

### Local checks

- Flutter 3.47.6, Dart 3.13.5. `flutter pub get --enforce-lockfile`,
  `dart run build_runner build`,
  `dart format --output=none --set-exit-if-changed lib test tool development/callback_receiver/lib`
  and `flutter analyze` passed. Lockfile and generated sources unchanged.
- `flutter test --no-pub --concurrency=1 --reporter expanded test/sign_in_coordinator_test.dart test/account_store_test.dart test/account_commands_test.dart test/schema_test.dart test/domain_test.dart test/local_database_test.dart`
  passed 92 tests. `flutter test --no-pub --reporter expanded` passed 266.
- `flutter build apk --debug --no-pub` and
  `flutter build windows --release --no-pub` passed with the existing
  isolated JDK 21 settings. Android warned that the installed tools read
  SDK XML through v3 and encountered v4. Neither build tests the new manager.
- `python tool/local_backend.py --start` verified all nine pinned local
  services and loopback bindings. For each of `foundation`, `apply` and
  `snapshots` in order, ran
  `python tool/test_backend_<suite>.py --supabase .tools/supabase/supabase.exe --wire-output .tools/profile38-<suite>.json`
  and `dart run tool/check_backend_wire.dart .tools/profile38-<suite>.json`.
  Passed 8, 11 and 14 integration groups and 10, 32 and 84 decoded replies.
- `python tool/test_backend_local_commands.py --supabase .tools/supabase/supabase.exe --dart .tools/flutter/bin/dart.bat --scenario chain --output .tools/profile38-chain.json`
  passed seven SQLite commands, real PostgreSQL receipts, duplicate
  acknowledgement and four pull pages. These harnesses exercise the storage
  and server contracts separately from the new profile manager.

- 21 December, after merging `main` (through PR 46) into this branch: the
  format check and `flutter analyze --no-pub` passed, the six-file account
  run above passed 92 tests and `flutter test --no-pub` passed 402. The
  Windows build was not repeated on this PC: since PR 46 it needs the Visual
  Studio C++ ATL component, which is not installed. The hosted `windows` job
  builds it and runs the probe modes below.

- 21 December independent review of `86d5b34`: nothing blocking. It ran the
  26 coordinator tests. Its follow-ups, all required before activation, are
  listed in the [backlog](../backlog.md). The setup-failure matcher in the
  tests now requires one of the three exact identity messages.

### Synthetic native profile probe

The alternate target `tool/credential_record_probe.dart` adds two modes.
Run `profile-seed` and `profile-reopen` in separate processes in the same
fresh fixture using the [native probe procedure](#native-recovery-evidence).
The first cancels a login, rejects its stale callback, completes a new
synthetic login, installs an empty snapshot and commits an offline task.
The second rejects a cold open with retained metadata, refreshes through
the native vault, checks the pending operation digest, signs out and
rejects the old handle. Only synthetic inputs are used. No browser or
backend is involved in these two modes.

### Next checks

No physical Android device was available through ADB. The
[last emulator attempt](https://github.com/ipar569/DoUrStuff/pull/37#issuecomment-7882491521)
verified expiry and an ignored denial. Windows warm exchange passed earlier.
Use a secure physical Android test device with a working synthetic GitHub
session for the [receiver checks](native-callback-routing.md#maintained-development-receiver).
Verify one correlated exchange, ignored replay, sign-out and a cleared slot.
Repeat the synthetic profile probe with Android Keystore in a disposable
test installation separate from any real guest data. Keep the browser and
synthetic results distinct. Exercise offline edits and X/Y isolation during
native profile changes before connecting account data to the task UI.
Keep guest activation unchanged. Packaged Windows, native account projection,
workers, two-device acceptance and Phase 4 remain pending.

## Handoff — Phase 3.2 browser checks, 20 December 2026

[PR 36](https://github.com/ipar569/DoUrStuff/pull/36) merged at
`b1daae88d88c566d04d8bc4b5b83cd0abbb02fcf` after independent review of
`4140dd3bde48fcb4adc0616627e5c0de703d3b87` and successful Quality,
Android and Windows jobs. Used the retained debug builds from that work
with the [maintained receiver procedure](native-callback-routing.md#maintained-development-receiver).
The shipping app still opens as a guest.

- After Docker Desktop started, `python tool/local_backend.py --start`
  verified the nine pinned services and loopback bindings. Local Auth
  reported GitHub enabled. Used the synthetic account and local public key.
- Windows NT 10.0.26300, unpackaged x64 debug executable SHA-256
  `d25002fb98ae45eeec946ae4419060d55cd95c1a0cfbabc2525f28a038ff6378`.
  The first startup check ran before the event file appeared. Once ready,
  PID 27328 received the warm browser callback in its original process.
  One commit matched the pending generation, replay was ignored and local
  sign-out succeeded. The read-only slot query returned `guest,1,1,1`.
  A second attempt began after the original per-user URI handler was
  restored. That handler ignored the unmatched callback and stayed in guest
  state. After the ten-minute deadline, reopening the maintained receiver
  cleared the extra attempt. Both journals returned `guest,1,1,1`.
- Android 11 API 30 x86_64, build `RSR1.240422.006/12134477`, APK SHA-256
  `1cdf5136c2a2fff51d71f87cde0dda0c0aa0036c95704a9f08d8b4f0736f88a5`.
  The old emulator was locked after restart. Preserved its userdata and
  used a fresh disposable AVD. After an interrupted boot and offline ADB
  attempts, `adb -s emulator-5590 install <debug-apk>` and
  `adb -s emulator-5590 reverse --no-rebind tcp:54321 tcp:54321` passed.
  With a secure lock enrolled, PID 6025 prepared a protected verifier and
  opened Chrome 83.0.4103.106, which required first-run setup. A fresh
  attempt then opened a browser tab. After two empty netcat responses,
  keeping stdin open for the response confirmed HTTP 200 from local Auth
  settings on the emulator. Android resolved the implicit browsable
  callback to the test package. Live Android return is pending.
- `flutter test --no-pub --concurrency=1 --reporter expanded test/domain_test.dart test/local_database_test.dart test/sign_in_coordinator_test.dart`
  passed all 27 tests after retrying with SDK network and cache access.
  No backend migrations or new PostgreSQL regression runs in this session.

Next, verify the Android browser callback, replay, sign-out and cleared
journal with the synthetic account. For Phase 3.2 profile lifecycle work,
keep the guest entry point unchanged. Exercise restart, cancellation and
stale callbacks in the development target. Bind profile opening to a currently authenticated owner
and backend, invalidate stale sessions and store generations on switch, and
verify that sign-out preserves pending edits. Retained session metadata alone
cannot authorize reopening a profile. Physical Android, packaged Windows,
account activation, workers and two-device sync remain open.

## Handoff — maintained development receivers, 3 December 2026

Based on PR 35 merge `6441e0e679d8eb000f83f603eb86578290b1ce83`.
The [development receiver](../../development/callback_receiver/lib/main.dart)
shares the native credential implementation and sign-in coordinator with the
guest app. Its separate Flutter package and Android application ID keep the
receiver and callback dependencies out of the guest build.
[Build and verification procedure](native-callback-routing.md#maintained-development-receiver)

| Gate | Local evidence |
| --- | --- |
| Windows startup and failed forward | Built the debug target. `python ../../development/callback_receiver/test_windows_routing.py` passed. With no primary window, the secondary timed out and exited 1 before Dart. A fresh primary was held before Flutter initialization until a secondary had waited for readiness. The startup and warm forwards both exited 0. PID 23240 recorded one receiver start and two distinct exact raw-string matches, including the case of percent escapes. |
| Warm Windows browser | The retained probe log ended in a simulated denial in PID 28080. Its SQLite slot was guest with null generation, owner and secret. No successful warm callback was recorded. Renewed the local start page for a fresh synthetic-account attempt. |
| Android browser | Built the x86_64 debug APK and installed it on fresh API 30 emulator userdata with a secure screen lock. Android resolved the implicit callback to the development package. After provisioning the local public key, the app's sign-in button opened Chrome in PID 6187's attempt. A read-only inspection found the pending generation and protected verifier with null owner. Chrome reached first-run setup. The live exchange, replay and sign-out still need observation. |
| Flutter | Root locked dependency resolution, code generation, formatting, analysis and all 255 tests passed, including a separate run of the 27 domain, SQLite and coordinator tests. Both development debug builds passed. Android first selected JDK 11, then hit a cross-drive Kotlin incremental cache error. The successful local build used the isolated JDK 21 settings and `kotlin.incremental=false` in the staged Gradle properties. |

The root package passed `flutter analyze --no-pub` in a clean copy with
only its root dependencies resolved. The receiver passed its separate
`flutter analyze --no-pub` and formatting checks. The normal guest
`flutter build windows --release --no-pub` and `flutter build apk --debug --no-pub`
also passed.

Next, finish each live browser flow with the synthetic GitHub identity. Verify
one correlated commit, ignored replay, local sign-out and a cleared SQLite
slot per platform. Start a fresh attempt if the pending verifier expired.
Account activation, packaged Windows and physical-device gates are pending.

## Handoff — development callback delivery, 30 November 2026

Baseline: PR 34 merged at `8effb9fa337792e1173b7c08a2e8bbf4da2352b7`.
The Windows cold probe completed a live GitHub PKCE exchange against
`http://127.0.0.1:54321` using the synthetic account and
`app.dourstuff.probe://auth/callback`. The earlier local authorize redirect
and simulated provider denial also passed.

| Gate | Observed result |
| --- | --- |
| Windows cold browser exchange | The registered cold receiver recorded exactly one decoded `attempt` equal to the journal's pending generation, `coordinator=committed`, `replay=ignored`, and local sign-out. A separate read-only SQLite query found the fixture in `guest` with null generation, owner and secret. |
| Windows cold and warm shell routing | An isolated debug copy of the native runner received two distinct synthetic shell activations and a third direct invocation. The complete URI, including lowercase `%2f` and uppercase `%2B`, matched each time in PID 26352. Only one Dart entry was recorded. The direct forwarding process (PID 3844) exited 0. Its native forwarding branch returns before Flutter initialization. |
| Windows warm provider denial | A fresh primary (PID 28080) prepared a protected verifier. The Windows shell delivered the local Auth service's complete simulated denial redirect to that PID. Exactly one `attempt` matched and the coordinator returned `reauthenticate`. |
| Windows failure controls | With the instance mutex held and no receiving window, the secondary exited 1 without entering Dart. A running primary ignored a callback with invalid UTF-8 in its query encoding, then accepted the next correlated synthetic denial in the same engine. |
| Android cold and warm routing | Installed the separate debug package on disposable Android 11/API 30 x86_64 userdata (build `RSR1.240422.006/12134477`). With no process after force-stop, Android resolved the unqualified browsable VIEW intent. A second implicit intent reached the same PID 4500. Both raw strings matched their fresh fixtures and exactly one Dart engine entry was recorded. |

The [reproduction procedure and probe source](native-callback-routing.md)
cover the exact builds, registration, manifest, forwarding and receiver
checks. The Windows tests used an unpackaged per-user registration. The
Android run exercised OS routing with synthetic callback strings. These
receivers and `app_links` were confined to a disposable checkout. The
shipping app still starts as a guest. The successful browser exchange was
cold. A successful warm browser exchange requires a separate observation.

`flutter test --no-pub --concurrency=1 --reporter expanded test/domain_test.dart test/local_database_test.dart test/sign_in_coordinator_test.dart`
passed all 27 tests. The Android and Windows debug probe builds passed.

Next, carry the verified receivers into a maintained development target.
Exercise delivery during Windows primary startup and recovery from a failed forward,
then run a live synthetic browser exchange on Android with the configured
loopback Auth service. Packaged Windows and physical-device acceptance,
account activation, profile projection, workers and two-device sync remain
open.

## Handoff — native callback routing, 27 November 2026

Tested the guest build and native runners at PR 33 merge
`c167498c0961ad4b0a394767771bcd2c3b8b786d`. The live GitHub PKCE exchange
is blocked before redirect. The synthetic native routing checks below used
the existing test URI `app.dourstuff.probe://auth/callback` with a fresh
`attempt`. The authorized development callback URI still needs confirmation.

| Boundary | Evidence |
| --- | --- |
| Development Auth | After Docker Desktop started, `python tool/local_backend.py --start` verified nine pinned services and loopback-only bindings. On that stack, `GET /auth/v1/settings` returned HTTP 200 with GitHub disabled. A GitHub S256 request to `GET /auth/v1/authorize` with the probe redirect returned HTTP 400 (provider disabled). No provider redirect or exchange occurred. |
| Android cold and warm | Built the guest target with `flutter build apk --debug --no-pub --target-platform android-x64` using the isolated JDK 21 configuration. Installed on disposable Android 11/API 30 x86_64 userdata. Sent `am start -W -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d <probe-uri> -p app.dourstuff.dourstuff` after force-stop and again after launching MainActivity and confirming a live PID. Both attempts returned “unable to resolve”. The warm PID survived. |
| Windows protocol activation | For the current user, `AssocQueryStringW` with `ASSOCF_IS_PROTOCOL` and the open command returned `0x80070483` (no association) for `app.dourstuff.probe`. The HTTPS control resolved. Shell callback delivery is blocked at registration. |
| Windows runner forwarding | Built the current native runner with `flutter build windows --debug --no-pub -t <disposable-probe.dart>`. The probe wrote a PID-named marker and a callback-present flag when Dart started, then kept the window alive. Launched the executable with a synthetic callback argument, waited for its marker, and launched it again with a fresh callback. Both processes were alive together and produced distinct markers. The second launch started another engine. This direct-argument test bypassed shell registration and used no vault or guest database. |

`flutter test --no-pub --concurrency=1 --reporter expanded
test/sign_in_coordinator_test.dart` passed all 15 coordinator tests, including
exact callback matching, replay handling and retention of pending edits. The
first warm Android attempt used a pre-existing APK whose Flutter library had
the wrong ABI. The explicit x86_64 build above supplied the warm result.
The initial build selected JDK 11 and failed before compilation.

Resume with the authorized development Supabase origin, its registered native
redirect, and browser access to a synthetic GitHub identity. Keep the OAuth
secret in provider configuration. Verify that the returned URI carries the
original `attempt` exactly once and that the claimed verifier completes the
live exchange. Register and exercise the development receivers cold and warm.
On Windows, verify forwarding to the original instance before a second engine
opens a vault or database. Installed-native acceptance, account activation
and two-device gates remain open. Production changes and releases require
separate authorization.

## Handoff — native credential records, 24 November 2026

PR 32 merged at `de09ad906f0e8c9d7f9f9262997f8a88161536ed`.
The dormant coordinator now has a native `CredentialProtection` implementation.
The guest entry point still opens only its guest profile. On Windows each record
uses current-user DPAPI. The full journal context supplies optional entropy.
A fresh 32-byte key inside each protected payload authenticates the complete
DPAPI blob with HMAC-SHA256. The runner checks the Windows session lock before
and after each operation. The PR's Windows check exercises a second standard
Windows user on a disposable hosted machine and requires successful same-user
DPAPI controls for both identities. See the PR for that run's result.
[Microsoft's integrity guidance](https://learn.microsoft.com/en-us/windows/win32/api/dpapi/nf-dpapi-cryptunprotectdata)

Android uses one app-private, non-exportable Android Keystore AES-256 key.
Each seal uses a fresh provider-generated 96-bit IV and GCM with a 128-bit tag
and the full journal context as associated data. Native credential operations
require API 28+, an enrolled secure screen lock and an unlocked device.
Earlier APIs and devices without a secure lock fail closed. Opening a restored
record never creates a key. A fresh sign-in can provision a missing key.
Both platforms return ciphertext to the coordinator for its conditional SQLite
commit. The app does not store a token map or use ATL.
[Android Keystore lock behavior](https://developer.android.com/reference/android/security/keystore/KeyGenParameterSpec.Builder#setUnlockedDeviceRequired(boolean))

### Native recovery evidence

The alternate target `tool/credential_record_probe.dart` uses a synthetic sign-in
provider, the production platform channel, sign-in journal and account store.
It creates an offline task operation and compares its complete payload identity
digest and pending transport state after reopening. The probe uses no network
credentials. Keep this target out of distributed guest artifacts.

- Windows NT 10.0.26300, unpackaged runner. Build with `flutter build windows
  --release --no-pub -t tool/credential_record_probe.dart`. Pass a fresh fixture
  directory as the runner's only argument. Put each phase in its `mode` file
  before starting a new process. `seed → verify → interrupt → verify` passed.
  X rejected a Y context, a changed byte and appended bytes. Y still opened.
  Exiting with a sealed replacement inside an uncommitted SQLite transaction
  recovered the original credential. `interrupt-refresh → recover-refresh`
  exercises the other crash boundary. After the committed one-time claim, a
  process lost before the replacement commits must sign in again.
- Android 11 API 30, Google APIs x86_64 build `RSR1.240422.006/12134477`.
  Built with `flutter build apk --debug --no-pub --target-platform android-x64
  -t tool/credential_record_probe.dart`. Installed only in disposable emulator
  sessions. With a secure test PIN, `seed` and `verify` passed across process
  restarts. With `dumpsys trust` reporting `deviceLocked=1`, `locked` rejected
  both native operations and the coordinator returned `storageUnavailable`
  before a provider refresh. With `deviceLocked=0`, `unlock` reopened the
  original X ciphertext and completed a fresh sign-in.
- Copied only the closed synthetic fixture to a fresh API 30 userdata image.
  `lost` rejected the original ciphertext and refresh, signed in again to
  provision a new key, rejected the old record again, and refreshed the new
  session. The pending operation still matched. This was a file-level restore.
  Android Auto Backup is disabled in the manifest. Physical OEM transfer,
  hardware protection level, packaged Windows lifecycle and installed callback
  acceptance remain open.

To repeat the Android phases on a disposable debug install, create
`files/credential-record-probe` with `adb shell run-as app.dourstuff.dourstuff`.
Write the phase name to `mode` there, force-stop the probe, and start
`app.dourstuff.dourstuff/.MainActivity`. Wait for `result` to read
`passed <phase>`. For restore, archive only that fixture directory once the
probe exits, install on fresh userdata with a secure PIN, extract the fixture
into the same app-private location with `run-as`, and run `lost`. Keep the
retained installation and its Keystore intact.

### Regression evidence and next increment

`flutter pub get --enforce-lockfile`, `dart run build_runner build`, the
generated Dart diff, `dart format --output=none --set-exit-if-changed lib test
tool`, and `flutter analyze --no-pub` passed. `flutter test --no-pub
--concurrency=1 --reporter expanded` passed 255 tests, including the separate
27-test domain, local database and coordinator run. After Docker Desktop
started, `python tool/local_backend.py --start` passed. The foundation, apply
and snapshots harnesses ran sequentially with `--supabase
.tools/supabase/supabase.exe --wire-output <capture>`. They passed 8, 11 and
14 groups. `dart run tool/check_backend_wire.dart <capture>` validated 10, 32
and 84 replies. The HTTP, local backend and retention helper suites passed
10 tests. The PR records final builds, independent review and CI.

Next, verify the exact attempt parameter through a configured development
Supabase redirect and installed cold/warm callback delivery, including Windows
single-instance forwarding. Live GitHub exchange needs an authorized development
OAuth app and synthetic identity. Keep account activation, profile projection,
workers, two-device acceptance and all production/release gates open.

## Handoff — bounded sign-in coordinator, 22 November 2026

The guest entry point still opens only the guest database. The Phase 3.2
prototype adds a Dart GoTrue 2.27.3 adapter and a separate installation-wide
SQLite journal. Its baseline is PR 31 at
`bd3bf2d6b3a59168a6d8c3ea146cd5f2b45a6e97`.
[Feasibility review](https://github.com/ipar569/DoUrStuff/pull/31#issuecomment-7072891178)

Beginning sign-in replaces the outgoing credential and commits a fresh random
generation, the optional expected owner and a ten-minute attempt deadline.
Before returning the browser URL, the coordinator binds the sealed verifier
to that generation, backend and redirect. The configured callback endpoint
must match exactly and carry the original `attempt` query parameter. An
unmatched success or provider error leaves the current attempt available.
The installed receiver must preserve the original spelling of the URI. A
fragment always disqualifies a code exchange. For a correlated error the
coordinator also recognizes the pinned server's fragment that mirrors the
query error fields and carries its empty `sb` marker. A device clock reading
before attempt creation invalidates the pending verifier and any late commit.
[Pinned Supabase error redirect](https://github.com/supabase/auth/blob/v2.197.0/internal/api/external.go#L758-L780)

Each exchange or refresh claims its input once under a SQLite write lock.
The network and credential protection run outside that transaction. A
second conditional write commits the protected refresh token only while the
generation and phase still match. The adapter uses a memory-only SDK client
in a private isolate, with automatic refresh disabled. Only the authenticated
Supabase owner and refresh credential cross back into the coordinator.
The journal holds one active session. Switching accounts signs out the old
generation. Sign-out never opens an account or guest task file.

On restart, an unclaimed callback can resume. Losing the process after a
claim requires a fresh sign-in unless the credential commit already succeeded.
Persisted owner metadata allows a scoped refresh. Reopening that owner's
task database still requires successful authentication. The coordinator has
no authority to open profiles, run a worker, adopt guest data or start the UI.

### Verification on the Windows host

- `flutter test --no-pub --concurrency=1 --reporter expanded test/sign_in_coordinator_test.dart`
  exercises the actual SDK against a synthetic loopback HTTP server, plus
  cancellation, restart, duplicate claims, malformed and stale callbacks,
  expiry, late X exchanges, refreshes and protected writes after switching
  to Y, owner/backend mismatch, and injected protection and SQLite failures.
  The retention case reopens X's real SQLite profile and compares the complete
  pending operation with the original after sign-out and a Y login.
- `python tool/local_backend.py --start` passed after Docker Desktop started.
  The foundation, apply and snapshots harnesses ran sequentially with
  `--supabase .tools/supabase/supabase.exe --wire-output <capture>`.
  They passed 8, 11 and 14 real PostgreSQL integration groups respectively.
  `dart run tool/check_backend_wire.dart <capture>` validated 10, 32 and 84 replies.
- The task PR records final Flutter, native build, CI and review results.
  The Android build initially picked Java 11. The local Flutter configuration
  under `.tools/pr28-flutter-config` selects the project's JDK 21 via `APPDATA`.

### Next increment

Implement and test native record protection for the journal's
`CredentialProtection` contract. Test Windows per-owner key or ciphertext
failure, interrupted replacement and another Windows user. The earlier DPAPI
reopen probe passed. The earlier storage plugin candidate still needs the MSVC
ATL headers to compile. Test Android Keystore lock, key loss and restore with
retained SQLite edits. Then verify the exact attempt parameter survives the
development Supabase redirect and installed cold/warm Android and Windows
delivery, including Windows single-instance forwarding. This prototype uses
synthetic record protection and exercises no installed callback or live
GitHub exchange. Keep account activation, native projection, lifecycle,
worker and two-device acceptance open. No production or release action.

## Handoff — native GitHub PKCE feasibility, 22 November 2026

Proceed with an isolated auth-attempt coordinator and storage
adapter prototype. Keep the app in guest mode. The pinned SDK can generate the
GitHub PKCE challenge, and a second Windows process recovered its verifier
through DPAPI. Routing a system-browser callback into the correct profile and
preserving credentials across native lifecycle failures still need evidence.
The baseline is `23a941b4961e10e1192f3cf8c29641fff86551d2`.
[PR 30 handoff](https://github.com/ipar569/DoUrStuff/pull/30#issuecomment-7059106653)

### What each runner needs

| Surface | Observed in this checkout | Next native check |
| --- | --- | --- |
| Android | `app.dourstuff.dourstuff` has a launcher-only, exported `singleTop` FlutterActivity. The main manifest sets `allowBackup="false"`. Debug/profile manifests declare Internet access. Both candidate plugins and the pinned app target a minimum API of 24. | Prefer a verified HTTPS App Link when an owned development domain and signing fingerprint are available. Register its exact host/path for VIEW, DEFAULT and BROWSABLE. With `app_links` as the receiver, disable Flutter's competing deep-link handler. Test a terminated app and a warm activity, including an activity recreated while the browser is open. Inspect the merged manifest used for the test. [Android App Links](https://developer.android.com/training/app-links/add-applinks) |
| Windows | The Win32 runner passes argv to Dart, creates a new window, and the guest entry point consumes no callback arguments. CI packages an unpackaged executable. | Register one development protocol for the test installation. Verify cold activation and forwarding to the existing instance before a second engine opens a vault or database. The pinned `app_links` example uses `SendAppLinkToInstance()`; simultaneous starts or a failed forward still require a single writer. Exercise install, upgrade and uninstall with the intended package identity. MSIX protocol declaration and unpackaged registration are distinct gates. [Windows URI activation](https://learn.microsoft.com/en-us/windows/apps/develop/launch/handle-uri-activation) |

GitHub returns to the development Supabase Auth callback (`/auth/v1/callback`).
Supabase then redirects to the app URI supplied through `redirectTo`. The
checked-in local configuration has loopback web redirects and no GitHub provider
stanza. A live test needs a synthetic GitHub identity, a configured development
OAuth app, exact native redirect entries, and an Auth endpoint reachable from
both devices. Keep the GitHub secret at the provider. Launch the system browser
and handle only the PKCE authorization code. The code is single-use and valid
for five minutes after issuance. [GitHub setup](https://supabase.com/docs/guides/auth/social-sign-in/auth-github)
· [Redirect URLs](https://supabase.com/docs/guides/auth/redirect-urls)
· [PKCE exchange](https://supabase.com/docs/guides/auth/sessions/pkce-flow)

### SDK and credential storage

The isolated Flutter 3.47.6 probe resolved `supabase_flutter 2.18.3`,
`gotrue 2.27.3`, `app_links 7.2.2`, `flutter_secure_storage 11.2.0` and
`flutter_secure_storage_windows 4.2.2`. Use these versions to reproduce the
experiment. The Supabase Flutter v3 changelog flags breaking API changes. The
October notes about a single `asyncStorage` hook were based on upstream main.
The published v2 package uses the two hooks below. [Published SDK](https://pub.dev/packages/supabase_flutter/versions/2.18.3)
· [Supabase changelog](https://supabase.com/changelog/supabase-flutter-v3)

- `FlutterAuthClientOptions.localStorage` receives serialized session JSON.
  `pkceAsyncStorage` independently receives the verifier under one fixed SDK
  key. Both default to shared preferences. Turning off session persistence
  alone leaves the verifier there. Scope the latter adapter to the immutable
  sign-in attempt. Use memory-only SDK session storage during exchange and
  explicitly persist the checked Supabase session to the owner's secure slot.
  Exclude unnecessary GitHub provider tokens. Never log a callback URL, session,
  code or verifier, including through the SDK's verbose logging.
- The SDK's default link observer accepts token fragments even in PKCE mode,
  as confirmed by its mocked callback suite. For the prototype use
  `detectSessionInUri: false` and one callback receiver. Match the configured
  scheme, authority, port and path exactly. Reject userinfo, fragments,
  ambiguous/duplicate parameters and missing or empty codes. Handle a provider
  error without exchanging a code or cancelling a newer attempt. Call
  `exchangeCodeForSession` on an attempt-scoped client with auto-refresh
  disabled. Its signed-in event must pass the same checks as the returned
  session before it can reach the active profile.
- Android secure storage uses Keystore-backed key protection and AES-GCM.
  The candidate's default `resetOnError` is true. Select explicit fail-closed
  options and test key loss, lock/unlock, restart, OEM device transfer and
  backup/restore with synthetic credentials. Key loss must surface reauthentication
  while retaining the owner's SQLite work. [Storage plugin](https://pub.dev/packages/flutter_secure_storage/versions/11.2.0)
  · [Android backup behavior](https://developer.android.com/identity/data/autobackup)
- On Windows the selected Dart FFI path uses current-user DPAPI over **one
  encrypted map**. Its regular write flushes directly to that file, its lock
  is per plugin instance, and its loader deletes the file on certain decryption
  or decoding errors. Keys for X and Y provide logical isolation during normal
  operation. A damaged file can cost both sessions. Before choosing this
  backend for the app, prove crash-safe replacement and per-owner failure
  isolation, or test a per-record Windows storage implementation. Keep the
  fresh app's legacy compatibility path disabled. [Windows plugin source archive](https://pub.dev/api/archives/flutter_secure_storage_windows-4.2.2.tar.gz)
  · [DPAPI scope](https://learn.microsoft.com/en-us/windows/win32/api/dpapi/nf-dpapi-cryptprotectdata)

### Profile switching and acceptance

`lib/main.dart` opens only the guest database. `AuthSessionStore` in
`lib/domain/ports.dart` covers refresh tokens. It has no native implementation
or attempt-verifier contract. `AccountStore.open` validates the owner and
advances a generation **in that owner's file**. Opening Y therefore cannot
invalidate an outstanding X authentication, refresh, or callback by itself.

1. Before browser launch, durably associate one active attempt with the
   backend identity, redirect, unpredictable attempt ID, activation generation,
   optional expected owner and secure verifier. Bind writes to that context
   even before the user's identity is known. Retain the single pending attempt
   across process death with an expiry. Cancellation, replacement, expiry and
   sign-out invalidate the attempt and retire its verifier.
2. Serialize callback claims across processes. Verify the outstanding attempt
   before exchange and again after every asynchronous boundary that could
   commit a session or open a profile. An old callback sent to the same URI
   can fail with the newer verifier. Its error must leave the newer attempt
   available. On ambiguous post-exchange process death, reconcile a durably
   committed session or require a fresh sign-in. Never replay a consumed code.
3. Bind the session to the authenticated Supabase user UUID and backend
   established by the exchange. Ignore any identity supplied by the callback URI.
   For reauthentication require the expected owner. Invalidate outgoing
   workers, listeners and pending credential writes before switching from X
   to Y or guest. Serialize secure writes/deletions so a late X refresh cannot
   recreate X's signed-out session. Close the old database and clear its
   projections/notifications. Preserve offline work, keep guest adoption
   explicit, and distinguish offline use of an open profile from reopening a
   signed-out one.

Next bounded increment: implement the coordinator behind a disabled account
path. Exercise cancel/restart, duplicate delivery, an X exchange or refresh
finishing after switching to Y, unexpected owner, storage failure and
sign-out with pending edits using synthetic inputs. Then run the native
callback/storage matrix on installed Android and Windows clients, including
a separate Windows user. Live GitHub exchange, installed-native acceptance,
account activation, native task projection and the two-client worker remain open.

### Verification

See the [isolated probe and exact commands](native-pkce-probe.md). The two
published SDK suites passed 17 tests using mock link delivery, transport and
preferences. Separate Windows processes passed the write and reopen checks
using the real secure-storage plugin and DPAPI. The recovered verifier
reproduced the SDK's S256 challenge. Deleting X and the attempt preserved Y.
The initial Flutter test selected Android options on the Windows host and
failed on a missing legacy method channel. The corrected fixture selects
Windows options and runs in a fresh scratch directory.

With the baseline runners and candidate plugins in scratch packages:

| Command | Result |
| --- | --- |
| `flutter build apk --debug --no-pub --target-platform android-arm64` (Java 21) | Compiled with both native plugins registered. The merged debug manifest contained Internet permission, disabled backup and a launcher-only main activity. The first bare-shell build lacked plugin registration and was excluded. The first registered build failed closing Kotlin incremental caches. The scratch-only non-incremental retry passed. |
| `flutter build windows --release --no-pub` | **Blocked on this host**. The Windows secure-storage C++ plugin requires `atlstr.h`. Visual Studio 18 Build Tools produced C1083 and `vswhere -all -products * -requires Microsoft.VisualStudio.Component.VC.ATL` returned no installation. Test on an ATL-equipped toolchain if retaining this candidate. The passing DPAPI probe runs through Dart FFI and does not compile that C++ plugin. |

The repository command `flutter test --no-pub --concurrency=1 --reporter expanded
test/account_store_test.dart test/domain_test.dart test/local_database_test.dart`
passed 26 tests, including owner mismatch and stale-generation checks on
SQLite. The feasibility probes used synthetic values outside the application
package. The production dependency lock, retained schemas and backend were
untouched.

## Handoff — account bulk status, delete and undo, 21 November 2026

This increment builds on [PR 29](https://github.com/ipar569/DoUrStuff/pull/29#issuecomment-7051521612)
at merge `199fcbe82c15eba13fa62f6775c0fa270090addb`.
The [storage contract](../architecture/account-local-storage-v2.md#bulk-task-status-delete-and-undo)
describes selection identity, local atomicity and per-task undo proof.

- With Flutter 3.47.6, locked dependency resolution, Drift generation, format,
  analysis and `flutter test --reporter expanded` passed (240 tests).
  The focused `flutter test test/account_commands_test.dart test/domain_test.dart
  test/local_database_test.dart test/schema_test.dart --reporter expanded`
  passed 52. Tests inject a second-member failure at the dirty write, assert
  rollback of both members and the sequence, reopen the database, reject
  changed retries and check captured pending predecessor values. An initial
  test exposed strict UUID namespace parsing for valid protocol IDs. Subsequent
  member IDs now derive from a fixed v5 namespace and the batch UUID/index.
- Run `python tool/test_backend_local_commands.py --supabase .tools/supabase/supabase.exe
  --dart .tools/flutter/bin/dart.bat --scenario <scenario> --output .tools/pr30-final-<scenario>.json`
  sequentially on Windows. `bulk-status` drives four forward commands and two
  inverses. `bulk-delete` drives three forward commands and two inverses.
  Independent review identified an already-completed task with a fresh base
  that receives an applied status receipt. The real PostgreSQL regression
  confirms that this task receives no inverse.
  A second device wins the third task, then supersedes the first inverse target.
  Checks cover mixed outcomes, the exact prior status/completion, the original
  deletion UUID/revision, retry identity, durable recovery originals, pre-ack
  projections and terminal pull/snapshot parity across six total pull pages.
- `python tool/local_backend.py --start` verified nine local services and
  loopback bindings. Supabase CLI 2.120.0 `migration list --local` matched all
  26 retained migration IDs. A separate `dart run drift_dev schema dump
  lib/data/local/database.dart .tools/pr30-v3.json` matched the committed v3
  snapshot byte for byte. The existing v2 wire vocabulary carries all members.
- `python tool/test_backend_<suite>.py --supabase .tools/supabase/supabase.exe
  --wire-output .tools/pr30-<suite>-wire.json` passed 74 groups across
  foundation, apply, task_create, task_delete, task_restore, retention and
  snapshots. `dart run tool/check_backend_wire.dart .tools/pr30-<suite>-wire.json`
  validated all 419 replies. The HTTP, local binding guard and retention runner
  Python suites passed 3, 3 and 4 tests respectively.
- The existing `restore-stale` and `chain` SQLite regression scenarios passed
  two and seven commands respectively. The first chain run received HTTP 400
  from snapshot_begin during the backend snapshot suite. The isolated rerun
  passed all four pull pages. Run snapshot fault-injection and client harnesses
  at different times on the shared stack.

Next bounded Phase 3.2 work is GitHub PKCE and secure session/verifier storage
feasibility for Android and Windows. Inspect the native callback and profile
lifecycle before enabling account mode. Native materialization, installed-device
acceptance, recovery/export, adoption, the worker and Phase 4 gates remain open.
Production changes and releases require separate authorization.

## Handoff — exact-deletion task restore, 21 November 2026

Based on the [PR 28 handoff](https://github.com/ipar569/DoUrStuff/pull/28#issuecomment-7003233772)
and merge `777967d0e61669d31cac1d8a4d27774eb70d548b`. Account SQLite v3
commits protocol v2 `task.restore` with the caller's original deletion UUID
and revision. The [storage contract](../architecture/account-local-storage-v2.md#exact-deletion-task-restore)
describes receipt-backed and downloaded deletion evidence, dependent visibility
and the server's exclusive 720-hour cutoff.

- Pinned Flutter 3.47.6. `flutter pub get --enforce-lockfile`,
  `dart run build_runner build`, `dart format --output=none --set-exit-if-changed lib test tool`,
  `flutter analyze` and `git diff --check` passed. `flutter test
  test/account_commands_test.dart test/domain_test.dart test/local_database_test.dart
  test/schema_test.dart --reporter expanded` passed 48 tests. The full
  `flutter test --reporter expanded` passed 236. Android debug and Windows
  release compilation passed with `flutter build apk --debug` (process-local
  Java 21 Flutter config) and `flutter build windows --release`.
- `python tool/local_backend.py --start` verified nine pinned services after
  starting Docker Desktop's engine. `supabase migration list --local` matched
  all 26 retained SQL files. A fresh `dart run drift_dev schema dump
  lib/data/local/database.dart .tools/pr29-v3.json` matched the v3 snapshot
  byte for byte. All snapshots, migrations, containers and volumes were retained.
- `python tool/test_backend_local_commands.py --supabase .tools/supabase/supabase.exe
  --dart .tools/flutter/bin/dart.bat --scenario <scenario> --output .tools/pr29-<scenario>.json`
  passed for `restore-visible`, `restore-cycle`, `restore-stale`,
  `restore-expired`, `restore-compacted` and `restore-receipt` (22 commands,
  12 pull pages).
  Checks cover exact-ID and exact-revision mismatches, repeated restore, dependent
  commands, independent hidden children/removals, an unresolved late edit,
  a second device replacing the deletion after local commit, server-only expiry
  and compacted content. Retry bytes, receipt overlays, page projections and
  final snapshot/recovery records were checked against PostgreSQL.
- Independent review of `5e14e41e921a1fc236dc19d0c087ecda241614a2`
  identified a dependency-free child hidden between restore acknowledgement
  and pull, and a parity assertion that skipped terminal rejection receipts.
  The child now uses the effective accepted existence evidence. The harness
  verifies recovery for each rejected patch, including wrong-ID and wrong-
  revision restores on the same task. The server-only expiry case checks the
  provisional preview separately. Follow [PR 29](https://github.com/ipar569/DoUrStuff/pull/29)
  for the final review and checks.
- `python tool/test_backend_<suite>.py --supabase .tools/supabase/supabase.exe
  --wire-output .tools/pr29-<suite>-wire.json` passed for task_restore,
  foundation, apply, retention and snapshots (8/8/11/16/14 groups).
  `dart run tool/check_backend_wire.dart .tools/pr29-<suite>-wire.json` validated
  57/10/32/65/84 actual replies. The HTTP (3), binding guard (3) and retention
  runner (4) Python tests passed. The sandbox blocked loopback in the first HTTP
  unit run and access to Flutter telemetry in the first dependency run. Both
  passed with local environment access.

Next bounded Phase 3.2 increment is bulk/undo. Bind each selected task to its
original bases or exact deletion proof, preserve atomic local intent and check
partial/stale outcomes against PostgreSQL. Account activation, native
materialization, installed-device verification and Phase 4 gates remain open.
Production changes and releases require separate authorization.

## Handoff — local account saved views and preferences, 19 November 2026

This increment starts from the verified [PR27 handoff](https://github.com/ipar569/DoUrStuff/pull/27#issuecomment-7002823000)
and merge `a9148a7b4036deef07dcea4a830d2ed33436acc7`. SQLite v3 now commits
`view.create`, `view.edit`, `view.delete` and `preference.set` on the existing
account command path. Query edits compare the entire canonical query. Selecting
a pending view can bind its exact existence operation. Deletion conditionally
clears the effective default in sequence order and invalidates it atomically.
See the [storage contract](../architecture/account-local-storage-v2.md#saved-views-and-shared-defaults).

- Pinned Flutter 3.47.6. Locked dependency resolution and Drift generation
  passed. A fresh schema dump matched the retained v3 snapshot byte for byte.
  The v1/v2/v3 snapshots, generated helpers and 26 backend migrations are intact.
- `flutter test test/account_view_commands_test.dart test/account_saved_views_test.dart
  test/domain_test.dart test/local_database_test.dart test/schema_test.dart`
  passed 26 tests, including rollback at the default dirty marker, idempotent
  retry after reopen and guest/account status-filter compatibility.
- The guarded starter verified nine pinned services and loopback bindings.
  `python tool/test_backend_<suite>.py --supabase .tools/supabase/supabase.exe
  --wire-output .tools/pr28-<suite>-wire.json` passed for saved_views (15 groups),
  foundation (8), apply (11), retention (16) and snapshots (14).
  `dart run tool/check_backend_wire.dart .tools/pr28-<suite>-wire.json` decoded
  172, 10, 32, 65 and 84 real replies respectively.
- Five new scenarios in `tool/test_backend_local_commands.py` exercised 24
  SQLite commands across 13 PostgreSQL pull pages. They compare pre-acknowledgement
  field decisions, effective view/default values, exact originals, duplicate
  acknowledgements and the resulting snapshot. Run with `--supabase
  .tools/supabase/supabase.exe --dart .tools/flutter/bin/dart.bat --scenario
  <scenario> --output .tools/pr28-<scenario>.json`. Scenarios are `views-chain`,
  `views-switch`, `views-clear`, `views-collision` and `views-query`.
- Local Windows release and Java 21 Gradle Android debug compilation passed.
  The default Flutter Android build selected Java 11 and failed. With process-local
  `APPDATA` set to an ignored directory under `.tools`, `flutter config --jdk-dir`
  pointed to the retained Java 21 SDK and `flutter build apk --debug` succeeded.
  An early concurrent capture replay hit a Windows SQLite DLL lock. Sequential
  runs check effective values before acknowledgement and after each pull page.
- Independent review of `a9168916fffc9dd388e765ad3cd01fe93e4559d2` found that
  a guest query's `inProgress` status would be rejected by PostgreSQL. Account
  query encoding and validation now use `in_progress` and preserve stored guest
  queries. The real `views-chain` scenario includes this filter. Final suite,
  re-review, CI and merge evidence are in [PR28](https://github.com/ipar569/DoUrStuff/pull/28).

Next bounded Phase 3.2 increment after merge is exact-deletion task restore,
including its original deletion identity and dependency/visibility projection.
Bulk/undo follows. OAuth/secure persistence, native materialization, recovery/
export, adoption, sync worker and installed native acceptance remain open.
Production changes and releases require separate authorization.

## Handoff — account tags/memberships, 19 November 2026

Base refreshed to PR26 merge `e4e729032c394ad5e04698f3df0496a3446480b4`;
the primary checkout was clean. Work continues on
`codex/phase-3-account-tags-memberships`, [PR27](https://github.com/ipar569/DoUrStuff/pull/27). PR26's
[final handoff](https://github.com/ipar569/DoUrStuff/pull/26#issuecomment-6906554884)
supersedes its pending-review notes below.

Local commands now support tag create/edit/delete and exact-pair membership
add/remove through the existing atomic original/sequence/history/dirty transaction.
Collision/dependency previews preserve whole creates, original bases, retained
receipt evidence after closure, hidden-parent removals and UUID identity. No
schema, wire version, migration, native UI or account activation change.

Verification so far (pinned `.tools/flutter/bin` executables):

- `flutter pub get --enforce-lockfile`, `dart run build_runner build` and
  `flutter analyze`: passed. Initial analysis reported five missing-brace lint
  findings, all fixed; final analysis has no issues.
- `flutter test test/account_tag_membership_commands_test.dart`: **13 passed**.
  Combined tag/domain/local-database/schema suite: **33 passed**.
  Final `flutter test --reporter expanded`: **231 passed** (ignored log
  `.tools/account-tags-flutter-tests.log`). Earlier focused commands/order/tags
  suite: **48 passed**.
- `dart format --output=none --set-exit-if-changed lib test tool`: passed,
  **63 files unchanged**. `git diff --check`: passed.
- `dart run drift_dev schema dump lib/data/local/database.dart
  .tools/account-tags-schema-v3.json`: passed, hash equals committed v3 snapshot.
  All retained snapshots/helpers/generated Dart, lockfile and **26 migrations**
  remain unchanged.
- `python tool/test_backend_http.py`, `python tool/test_local_backend.py`,
  `python tool/test_retention_runner.py`: **3/3/4 passed**. Initial HTTP tests
  failed under sandbox socket restrictions and passed with loopback permission.
- `flutter build windows --release`: passed (**9.6s**).
  `$env:JAVA_HOME=(Get-Content .tools/android-java-home.txt -Raw).Trim();
  android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64
  --no-daemon`: passed (**36s**), existing Gradle deprecation warnings retained.
  The direct Flutter Java-selection limitation is not claimed fixed.

Independent review of initial head `6106b99e3fa706ce8389105695a7301bc4750eb6`
found one P2: missing-tag edits/deletes using observed/absent bases could preview
conflict rather than recovery, holding subsequent work incorrectly. The fix
checks absent identity before collision comparison while retaining exact held
predecessor behavior. The real `tags-evidence` regression confirmed that missing
edits, deletes and successors need recovery. Independent re-review of code head
`0decbb857a2cdeb387dbf34871a20d4ad033d849` found no remaining actionable
findings. Hosted Quality, Android and Windows checks passed on that head.
[Review and final local build evidence](https://github.com/ipar569/DoUrStuff/pull/27#issuecomment-6967187459).

The user authorized launching Docker Desktop on 19 November. Only
`python tool/local_backend.py --start` started the backend. It verified nine
pinned services, eight passing health checks and loopback-only port bindings.

Five SQLite-to-PostgreSQL scenarios passed on the reviewed implementation:

| Scenario | Local commands | Pull pages |
| --- | ---: | ---: |
| tags-chain | 9 | 5 |
| tags-collision | 7 | 4 |
| tags-causal | 8 | 4 |
| tags-evidence | 8 | 4 |
| tags-closed | 6 | 4 |

Run each with `python tool/test_backend_local_commands.py --supabase
.tools/supabase/supabase.exe --dart .tools/flutter/bin/dart.bat --scenario
<scenario> --output .tools/pr27-reviewed-<scenario>.json`. Before acknowledging
receipts, the harness compared field decisions, effective tag names, exact pair
values and parent visibility with real PostgreSQL. It also checked retries,
duplicate acknowledgements, original bytes, local history and convergence with a
fresh snapshot. The closure scenario includes two source creates and their real
receipts before the four successor commands. See the PR timeline for the final
regression counts, reviewed head, hosted checks and merge status.

Next after delivery: views/preferences, exact-deletion restore, bulk/undo.
OAuth/secure persistence, materialization, recovery/export, adoption, worker/
lifecycle, installed/native acceptance and Phase 4 remain open. Production
changes and releases remain unauthorized.

## Handoff — bounded account ordering, 16 November 2026

PR26 independent review of initial head `a2dbc641113a96e3f3eacccf021dd4893e4715d0`
found one P2: a downloaded recovery closure suppressed a dependency's retained
receipt evidence, producing local `recovery` where PostgreSQL returns `held`.
Two new SQLite tests (task and milestone creates) and a real `order-closed`
scenario reproduced the failure before the fix. Dependency classification now
uses retained receipt outcomes even for closed proposals; closure still suppresses
replay and never invents missing proof. The regression passes with **six local
commands / four pull pages**, including two original create collisions, two
remote-device discard closures and four later reorders. Original envelopes and
history remain intact. Focused tests now pass **95**; final full/build/scenario
reruns, exact-head re-review and hosted checks are recorded in PR26's timeline.
The initial head's Quality/Android/Windows checks passed, but do not substitute
for updated-head review/checks. Earlier implementation evidence follows.

Refreshed clean local/remote main at PR25 merge
`9efc6f82add2c428a3e17c31d7910d9a52bd650e` and read its
[final handoff](https://github.com/ipar569/DoUrStuff/pull/25#issuecomment-6888217796).
That timeline closes PR25's older pending review/CI notes below. This increment
uses branch `codex/phase-3-account-ordering` and preserves newer/unrelated work.

`task.milestone_order` now validates and commits through `commitCommand`, keeping
its exact original base, dependencies, envelope, sequence, local before/after
intent history and reminder-dirty state atomic. Dependency projection checks
same-device operation/sequence and immutable child parent identity, distinguishes
held from missing proof and keeps original reorder conflicts. Per-read causal
prefix caching avoids recursive repeated work. `visibleMilestoneOrder` filters
hidden/deleted children and appends unlisted live children by UUID without
rewriting accepted or proposed order. No native account activation or scheduler
is introduced; local intent history is not accepted status history.

Local checks on the implementation:

- Pinned `flutter pub get --enforce-lockfile`, `dart run build_runner build`,
  `dart format --output=none --set-exit-if-changed lib test tool` passed.
  `flutter analyze`: no issues. `flutter test --reporter expanded`: **216 passed**.
- `flutter test test/account_order_commands_test.dart test/account_commands_test.dart
  test/account_pull_test.dart test/account_store_test.dart test/schema_test.dart
  test/local_database_test.dart test/domain_test.dart --reporter expanded`:
  **93 passed**, including 11 new ordering tests for rollback at both final writes,
  immutable retry/reopen, invalid commands, conflicting/held chains, exact
  dependency proof, a 32-command chain, tombstones/additions and receipt/snapshot lag.
- `python tool/test_backend_http.py`, `python tool/test_local_backend.py`,
  `python tool/test_retention_runner.py`: **3 / 3 / 4 passed**.
- `dart run drift_dev schema dump lib/data/local/database.dart
  .tools/account-ordering-schema-v3.json`: byte-identical to the committed v3
  snapshot. Generated Dart, all v1/v2/v3 snapshots/helpers, lockfile and all **26**
  backend migrations are unchanged. No upgrade or backend migration was needed.
- `flutter build windows --release`: passed in **23.1 seconds**. Android's
  documented process-only Java 21 Gradle build and final backend regression totals
  are recorded below or in this PR's final timeline when completed.

The SQLite-to-PostgreSQL harness adds `ordering`, `order-held`, `order-causal`
and `order-recovery` scenarios: **23 commands / 12 whole-revision pull pages**.
All four pass on the revised implementation. They compare field decisions and
visible order **before** receipt application against real PostgreSQL, then check
duplicate submission/acknowledgement, receipt-lag order, unchanged original bytes,
local intent history and snapshot-equivalent pull. The four prior command
scenarios and foundation/apply/ordering/retention/snapshot regressions also run
sequentially; final totals and exact-head independent review/CI/merge evidence
belong in this increment's PR timeline. Do not infer success for pending checks.

Docker's engine was stopped; the installed engine was launched and only
`python tool/local_backend.py --start` started/verified the preserved nine
services/eight healthchecks and loopback bindings. Containers, volumes and stopped
backups remain. Synthetic accounts are cleaned up by each harness. Initial
sandboxed SDK checks failed on telemetry permissions; authorized runs passed.
One harness caught a source file between two edits and failed compilation; the
syntax was corrected and the complete scenario set rerun. No failed check is
counted as passing. Supabase changelog and current RPC docs were consulted; no
SDK/CLI/dependency upgrade occurred. Ignored logs/captures use `.tools/account-ordering-*`.

Next bounded 3.2 increment: atomic account tags and task/tag memberships with
exact dependency/normalized-name collision projection and real PostgreSQL parity;
then views/preferences, exact-deletion restore, bulk/undo and native materialization.
Keep native OAuth/secure persistence feasibility on the plan before activation.
Auth, recovery/export, adoption, worker/lifecycle, representation parity,
capacity/scheduling, external/native acceptance and Phase 4 remain open.
Compilation is not installed-device, notification, physical-crash or restored-
backup acceptance. Production changes, releases and store distribution remain
unauthorized.

Resume by refreshing Git/GitHub, preserving newer work and checking this PR's final
timeline. Reuse this branch/PR until independent review, applicable checks and
expected-head guarded merge finish. Follow AGENTS.md, sync-protocol,
database-migrations, Supabase and finish-task. Preserve snapshots, all 26 backend
migrations and containers/volumes; start only through the guarded helper.

## Handoff — bounded account commands, updated 12 November 2026

Resumed PR25 at unchanged clean head `a2fcc2be34a646a661d895e1066a28a7060fae69`
and unchanged PR24 base. Hosted Quality/Android/Windows had all passed. The
interrupted independent review reported two concrete projection defects: a local
equivalent value invented a pending revision and blocked a subsequent valid edit;
the missing-milestone guard ran before predecessor binding, turning transitive
held edits/deletes into recovery. Both were reproduced with failing tests before
the fixes. Equivalence now preserves the accepted revision, and missing-child
predecessors bind first while successful/absent-base comparisons still cannot
manufacture a child. The existing downloaded-conflict chain expectation now
retains `held`, matching server semantics.

The real SQLite-to-PostgreSQL harness adds `--scenario equivalent` (two commands,
one pull page) and `--scenario held` (five commands, three pull pages). Both pass,
comparing local previews to server field outcomes **before** storing receipts.
The original seven-command/four-page chain also passes again. All three retain
original bytes, duplicate receipts and snapshot-equivalent downloads. Docker was
stopped on resume; the installed engine was launched and only the guarded starter
started/verified the preserved services. No migration/container/volume was replaced.
The revised full quality/build results, completed independent review and exact-head
hosted checks must be recorded in PR25 before guarded merge. Its final timeline
supersedes pending notes here. The initial implementation evidence follows.

The fresh full review of `cdee13f259f783005aa602bfab7802e68d77791c` cleared
those two findings and identified one adjacent equivalence issue: equivalent
pending edits replaced the original predecessor source, so a later valid reference
to that original became held. Two more failing-before tests cover references to
either equivalent operation and invalidation by a subsequent applied write. The
fix tracks ephemeral causal identities separately from the displayed pending
source: equivalent operations share one identity, while applied writes replace
it and accepted receipts carry their real revisions. These identities are never
serialized or exposed as server revisions. The focused command/pull/store/schema/
local-database/domain suite now passes **82 tests**. The real harness additionally
supports `--scenario causal` to compare all four pre-acknowledgement field outcomes
against PostgreSQL. Final re-review and final-head check results belong in PR25.

Refreshed clean local/remote main at PR24 merge
`2cf59e9c2416858799d5c9a2375f1988a8d59f1e`; read its
[final handoff](https://github.com/ipar569/DoUrStuff/pull/24#issuecomment-6703812247)
and created `codex/account-command-projection`. PR24's timeline supersedes its
older pending notes below. No newer checkout work was discarded.

This bounded 3.2 increment implements seven local command names: task
create/edit/status/delete and milestone create/edit/delete. `commitCommand`
accepts explicit original bases/dependencies and a stable caller operation UUID.
Envelope, contiguous sequence, original identity, before/after local intent
history and kind-qualified reminder-dirty intent commit together. Retry is
idempotent; changed intent cannot reuse the UUID. There is no network or OS
action inside the transaction, guest translation or app account activation.

SQLite v3 adds two account tables. Both supported v1/v2 upgrades retain existing
tables/bytes, including opaque journals, receipts, candidate archives, cursor and
snapshot staging. A WAL-consistent backup precedes transactional DDL/version
advancement. Failure preserves the source; no reset/recreation is used. The
retained v1/v2 snapshots/helpers, lockfile and all 26 backend migrations are
unchanged; v3 has a new snapshot/helper and the CI dump target advances to v3.

Complete task/milestone creates project all-or-nothing, with exact dependency
and accepted-receipt binding. Parent pending state is evaluated before the
child's sequence; final visibility uses current parent state. Independent child
deletes survive hidden parents. Older observed/predecessor bases cannot overwrite
intervening pending fields. Receipt values bridge download lag without inventing
revisions or rewriting original envelopes. Invalid whole creates and uncertain
receipts remain recoverable. See the [storage contract](../architecture/account-local-storage-v2.md).

Validation performed using the pinned `.tools/flutter/bin` SDK:

- `flutter pub get --enforce-lockfile`, `dart run build_runner build`,
  `dart format --output=none --set-exit-if-changed lib test tool`,
  `flutter analyze`, `flutter test --reporter expanded`: passed. Final analysis
  and full test rerun after the older-predecessor regression: **200 tests passed**.
- Focused command/pull/store/schema/local-database/domain run passed **76 tests**
  before that final extra regression; the full rerun includes it. Coverage includes
  injected history/dirty failure rollback, restart, idempotent UUID retries,
  collisions, parent conflict/missing/expired receipts, stale generation/recovery,
  literal escapes versus NUL/unpaired Unicode and retained v1/v2 migration data.
- `dart run drift_dev schema dump lib/data/local/database.dart
  drift_schemas/drift_schema_v3.json` and `dart run drift_dev schema generate
  drift_schemas test/generated`: passed after inspecting the pinned CLI help.
- `python tool/test_backend_http.py`, `python tool/test_local_backend.py`,
  `python tool/test_retention_runner.py`: passed **3 / 3 / 4** checks.
- `flutter build windows --release`: passed in **37.6 seconds**.
  `$env:JAVA_HOME='D:/Projects/DoUrStuff/.tools/jdk/jdk-21.0.12.1+1';
  android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64
  --no-daemon`: passed in **1m 9s**, with existing Gradle deprecation warnings.
  This uses the documented process-only JDK override, not a global setting change.
- `python tool/test_backend_local_commands.py --supabase
  .tools/supabase/supabase.exe --dart .tools/flutter/bin/dart.bat --output
  .tools/account-commands-real.json`: passed. Seven SQLite-created commands
  reach real local HTTP/JWT/PostgreSQL, duplicate submission is immutable, seven
  correlated receipts survive duplicate local acknowledgement, and **four pull
  pages** match a fresh authoritative snapshot without changing original bytes.
  The synthetic fixture uses one explicit owner; credentials stay in the Python
  harness. Unique ignored SQLite files retain each run's local evidence.

Initial checks exposed a test constructor typo, an older test expecting held
rather than recovery for an invalid create, analyzer brace/printing diagnostics,
and Windows batch-path spelling in the new harness. These were corrected and
the corresponding tests/analysis/integration rerun successfully. The initial
sandboxed Git fetch/backend startup and changelog fetch were permission/network
restricted; approved execution succeeded. Supabase changelog/docs were consulted;
the pinned local CLI/stack and dependencies were not upgraded.

Only `python tool/local_backend.py --start` started/verified the preserved nine
services/eight healthchecks and loopback bindings. No migration/reset/container
or volume replacement occurred. Additional backend suites,
independent exact-head review and hosted Quality/Android/Windows checks are
recorded in this task PR's timeline; they must pass before guarded merge.
Ignored evidence uses `.tools/account-command-*` and `.tools/account-commands-*`.
Compilation and synthetic integration do not close installed-device, physical
crash or backup-restoration acceptance gates.

Next bounded 3.2 increment: account ordering, tags/memberships, views/preferences,
exact-deletion restore and remaining dependency/whole-command projection, then
bulk/undo and native materialization. Investigate native GitHub PKCE/secure
persistence feasibility before app activation. Auth, recovery/export, adoption,
worker/lifecycle, representation parity, capacity/scheduling, external/native
acceptance and Phase 4 remain open. Production changes/releases remain unauthorized.

Resume by refreshing Git/GitHub and preserving newer work; reuse this branch/PR
until review/checks/merge finish. Read AGENTS.md, the delivery plan/backlog, this
handoff, storage contract/recovery audit and the PR's final timeline. Follow
sync-protocol, database-migrations, Supabase and finish-task. Preserve every
SQLite snapshot, all backend migrations and containers/volumes; start the local
stack only through the guarded helper. App account writes remain disabled.

## Handoff — bounded incremental pull, updated 7 November 2026

Refreshed clean Git/GitHub at PR23 merge
`1fd12bfe1e7a4be6f80e8067028bb39b6aba25e5` and created
`codex/account-incremental-pull`. [PR23's final timeline](https://github.com/ipar569/DoUrStuff/pull/23#issuecomment-6670176876)
supersedes its older pending review/check/merge notes below.

This bounded 3.2 increment applies negotiated incremental pages atomically to
the existing SQLite v2 tables. Exact profile generation/epoch/cursor, contiguous
whole revisions, codec 4 MiB and local 10,000-record bounds prevent partial or
stale application. Shadows, histories, original identity/recovery archives,
closures and cursor commit together. Rejected stale responses require refetch
from the durable checkpoint; rolled-back pages retry safely. Snapshot staging
survives and an older capture cannot overwrite a newer pull checkpoint.

The [storage contract](../architecture/account-local-storage-v2.md) describes
pending-safe effective values, explicit pending sources, receipt lag handling,
same-field predecessor chains, conflict/held/reconciliation/closure suppression
and exact parent visibility. Unacknowledged whole creates/restores and parent
dependencies remain held pending account command validation/binding. No guest
row is repurposed and no account task UI or account write path is enabled.

Initial full pinned quality passed **172 Flutter tests**, locked dependencies,
codegen, unchanged generated/schema files, format, analysis and HTTP/startup/
retention-runner helpers. The focused SQLite/store/schema/domain/durability suite
passed **49 tests**. One new history substitution fixture initially failed at
codec validation rather than its intended storage boundary; its valid revised
event reaches that boundary and passes. The first sandboxed SDK invocation hit
an existing telemetry-cache permission error; approved SDK execution succeeded.
The deletion/history identity checks passed the final focused **49-test** and
full **172-test** quality reruns. Consult this task PR's final timeline for
exact-head review, hosted checks and final native build results.

`python tool/test_backend_local_pull.py --supabase .tools/supabase/supabase.exe
--output .tools/account-pull-real.json` and
`dart run tool/check_backend_pull.dart .tools/account-pull-real.json` passed:
**three real pages / seven records** match a fresh authoritative snapshot, with
original pending bytes and conflict preserved. Synthetic captures explicitly
correlate one owner; a shared epoch/revision is never used to guess ownership.
The six existing foundation/apply/snapshot/history/resolution/compound suites
passed **67 groups / 343 production-decoded replies**; eight real snapshots with
460 records installed in SQLite. Final pre-review builds passed in 7.7 seconds
(Windows) and 20 seconds (process-local Java21 Android); hosted Quality/Android/
Windows passed on `4cd6c6f0d955231185e78be94f0a1f4fb8421e8e`.
Only `python tool/local_backend.py --start` started/verified the existing nine
services/eight healthchecks with loopback bindings. No reset, migration, container
or volume replacement occurred. Local Windows release compiled in 26.9 seconds;
the documented process-only Java21 Gradle APK build passed in 1m54s.
Ignored logs use `.tools/account-pull-*`; actual final evidence belongs in the PR.

The first independent review attempt hit a usage limit without returning a
review. On 7 November, refreshed Git/GitHub was unchanged and the resumed
read-only review found three P2 issues: valid inherited milestone compaction
was rejected; downloaded own-device identities ahead of local sequence history
did not latch recovery; old acknowledged fields could reappear after compaction.
The fixes validate inherited deletion against accepted parent state/the complete
revision, latch recovery with the cursor without advancing local sequences or
inventing outcomes, and bridge receipts only while the applied cursor is behind.
The focused suite passes **54 tests**, including own-device history/recovery/
closure proof rollback, child-before-parent ordering and receipt compaction.

The real inherited-compaction capture (`test_backend_local_pull.py
--inherited-compaction`) passes the production SQLite consumer: **two pages /
three records** match a fresh snapshot, alongside the original three-page/seven-
record fixture. Docker was stopped on resume; after launching the installed
engine, only the guarded helper verified/started the preserved services. No
container or volume was replaced. Revised full quality, exact-head independent
re-review and hosted checks must pass before merge; see PR24's final timeline.

SQLite v1/v2 snapshots/helpers, generated schema, lockfile and all **26** backend
migrations remain unchanged. App account writes remain disabled. Next bounded
3.2 work is account-aware command transactions and whole-command/dependency
projection, including original-base and receipt binding. Keep native auth/secure
persistence feasibility on the plan. Native materialization, recovery/export,
adoption and worker/lifecycle remain unfinished; representation, capacity/
scheduling, external/native acceptance and Phase 4 stay open. Production
deployment/migrations and releases remain unauthorized.

Resume by refreshing Git/GitHub and preserving newer work; reuse this branch/PR
until review/checks/merge finish. Read AGENTS.md, delivery plan/backlog, this
handoff, storage contract, recovery audit and this PR's final timeline. Follow
sync-protocol, database-migrations, Supabase and finish-task. Preserve both SQLite
snapshots, all backend migrations and existing containers/volumes; start only
with the guarded helper. Compilation/tests are not installed-device or physical
crash/backup-restoration acceptance.

## Handoff — account SQLite foundation, 4 November 2026

Refreshed clean Git/GitHub at PR22 merge
`ebb3641714bfa2571dfe4d1aa74541ca74dbc020`, read its final timeline and created
`codex/account-storage-foundation`. PR22's final review/check/merge timeline
supersedes its older pending notes. This is the first bounded 3.2 increment,
described in [account local storage v2](../architecture/account-local-storage-v2.md).

SQLite v2 adds nine account tables without rebuilding or interpreting any guest
v1 table. The v1 snapshot/helper and every backend migration remain unchanged.
Explicit transactional migration and pre-migration WAL-consistent backup preserve
legacy envelopes, IDs, sequences, metadata, histories, tombstones and journals.
Account binding refuses ambiguous legacy rows. Guarded local storage preserves
operation bytes and canonical identities, separate per-field outcomes, original
proofs and recovery archives. Snapshot staging/install is resumable, bounded and
atomic; the projection read model keeps accepted state separate from proposals.
Epoch replacement and lost local sequence history latch explicit recovery.

5 November independent review of PR23 head `8512839f60501e7031ce46e683700d0d23c21aff`
found one migration boundary issue: pinned Drift writes `user_version` after the
upgrade callback, outside the DDL transaction. A new injected post-commit failure
test reproduced v1 beside committed v2 tables. The fix writes `user_version = 2`
inside the same transaction; Drift's subsequent write is idempotent. The fixture
checks reopening, all legacy rows, all nine tables and the retained v1 backup.
The corrected focused suite passed **32 tests**; the reproduction failed before
the fix with version 1 instead of 2. Logs are
`.tools/account-storage-version-before.log` and
`.tools/account-storage-review-focused.log`.
Updated-head review/check results belong in PR23's final timeline. The earlier
review attempt and schema reproducibility command were blocked by a usage limit;
on resume, schema/helper regeneration was reproducible and the review completed.

Focused real SQLite/domain tests: **31 passed**. Full pinned quality:
`flutter pub get --enforce-lockfile`, `dart run build_runner build`,
`dart format --output=none --set-exit-if-changed lib test tool`, `flutter analyze`
and `flutter test --reporter expanded` passed (**154 tests**). HTTP/startup helper
tests (three each) and retention-runner tests (four) passed. V2 snapshot/helper
generation used the pinned CLI's inspected help; v1 snapshot/helper, lockfile and
all 26 backend migrations are unchanged. Logs are ignored
`.tools/account-storage-{focused,quality-final,analyze,codegen}.log`.

Initial implementation verification exposed a generated-name import collision,
a heterogeneous migration-table list type, and misplaced test imports; these
were corrected. The injected migration collision also showed that Drift's
`CREATE TABLE IF NOT EXISTS` could silently retain an unexpected table. Explicit
name checks now reject it inside the migration transaction; the late failure
fixture proves earlier DDL and schema version roll back with the source and
pre-migration backup preserved. These tests are not physical-crash acceptance.
The first real snapshot install correctly exposed an incorrect assumption that
an original candidate could not coexist with a closure. The protocol intentionally
retains both. Installation now validates their version pairing; projection
subtracts closed IDs and retains originals. A regression fixture and real captured
snapshots verify this correction, including closure-only compacted captures.
The subsequent compound backend run timed out in a read-only `docker exec psql`
state check after six groups. Read-only session diagnostics found no blocking
transactions and the guarded starter reported healthy services; a separate retry
log preserves its disposition. No stack/container/volume reset was used.

Only `python tool/local_backend.py --start` starts/verifies the preserved nine
services/eight healthchecks/loopback bindings. No backend migration is added or
applied. Targeted real PostgreSQL foundation/apply/snapshot/history/resolution/
compound suites and production wire decoding run sequentially in
`.tools/account-storage-backend.log`. `tool/check_backend_storage.dart` installs
complete negotiated captures from those real replies into isolated SQLite stores.
Consult the task PR's final timeline for completed totals and final native build,
review, hosted-check and merge evidence; those checks remain pending at this note.
Local Windows release compilation passed in 35.8 seconds. Direct Flutter Android
selected incompatible Java 11 and failed; the documented process-only Java 21
Gradle fallback passed in 45 seconds. Logs are
`.tools/account-storage-android*.log` and `.tools/account-storage-windows.log`.
Compilation does not close native gates.

App account writes remain disabled. This read model does not implement native
materialized projection, pending replay, incremental pull, account command binding,
auth/secure persistence, adoption, recovery/export or worker/lifecycle behavior.
The next bounded 3.2 work is incremental pull transactions and native shadow/pending
projection foundations, with originals/closure proofs preserved. Keep native auth
feasibility on the plan; do not claim 3.2 complete. Representation parity,
capacity/scheduling, external/native acceptance and Phase 4 remain open.
Production deployment/migrations and releases remain unauthorized.

Resume by refreshing Git/GitHub and preserving newer work. Reuse this branch/PR
until review/checks/merge finish. Read AGENTS.md, delivery plan/backlog, this
handoff, storage contract, recovery audit and final PR timeline. Follow
sync-protocol, database-migrations, Supabase and finish-task. Preserve both SQLite
snapshots, all 26 backend migrations and existing containers/volumes; start only
with the guarded helper.

## Handoff — compound create/copy recovery, 3 November 2026

Refreshed Git/GitHub from PR21 merge
`ff4116ff7a26de1c12fd39ff4ecee1c0facf406b`, with a clean checkout, then created
`codex/compound-recovery`. PR21's final timeline closes its retained pending
regression/review/merge notes. Work began on 1 November; an automatic approval
review usage-limit failure prevented the first database rehearsal from executing.
The user resumed on 3 November. Refreshed origin/main was unchanged and all
in-progress task files were preserved.

Forward migration `20261101020241_compound_recovery.sql` (026) adds the restricted
`sync_resolve_create` RPC with recovery v2 negotiation. One exact original-operation
candidate set and complete source/held preview authorize a complete task, tag,
milestone or view create at an absent original identity or a distinct unoccupied
copy UUID. Canonical/history/receipt/identity changes and chosen closures commit
in one revision. Source content, original receipts/bases, kept held work and
prior closures remain immutable. The permanent reply mapping is not a UUID alias;
no relationships or late successors are redirected. Existing v1 download closure
shapes remain valid; mappings are retained in initiating decision receipts.
See the [contract](../architecture/account-protocol-v2.md#compound-create-recovery-v2--3-november-2026)
and [recovery audit](../architecture/account-recovery-audit.md).

Only `python tool/local_backend.py --start` started/verified the existing nine
pinned services, eight healthchecks and loopback-only bindings. All containers,
volumes and stopped backups remain. Pre-026 application schema/data dumps are
ignored `.tools/backend-before-compound-recovery-{schema,data}.sql`. The candidate
compound-create rollback rehearsal and eight-group foundation retained-data
rehearsal passed; six candidate replies passed production Dart decoding. These
are not backup-restoration acceptance. Pinned CLI 2.120.0 advisors were clean
before and after apply. `migration up --local --network-id dourstuff-local`
applied only 026, and `migration list --local` matched all 26 IDs. All 25 earlier
migrations are unchanged. Never rewrite applied 026 or rerun its candidate mode.

The new real PostgreSQL/HTTP suite passed **11 groups and 59 production-decoded
replies**: full task repair/copy, tag collision repair, held milestone and saved-view
create, deleted-source copy, immutable originals, explicit held choices and new
arrival invalidation, stale/occupied destination rejection, 90/180-day retry proof,
current epochs/mappings, injected late failure, concurrent duplicate requests,
late commit/download ordering, ownership and malformed/version preflight.
Commands: `python tool/test_backend_compound_recovery.py --supabase
.tools/supabase/supabase.exe --wire-output .tools/backend-compound-wire.json`, then
`dart run tool/check_backend_wire.dart .tools/backend-compound-wire.json`.
Log: `.tools/backend-compound.log`. All nineteen prior backend suites plus full
normalization parity are running sequentially in `.tools/backend-compound-regressions.log`;
consult the task PR's final timeline for their completed evidence and reviewed head.

Local pinned quality passed: `flutter pub get --enforce-lockfile`,
`dart run build_runner build`, generated-file diff, `dart format --output=none
--set-exit-if-changed lib test tool`, `flutter analyze`, `flutter test --reporter
expanded` (**137 tests**), v1 schema dump/retained snapshot/lockfile diff,
HTTP/startup helper tests (three each) and retention runner (four).
Log: `.tools/compound-quality.log`. The two recovery codec files pass eight tests;
`flutter test test/domain_test.dart test/local_database_test.dart test/schema_test.dart`
passes 14. Initial codec helper-name compile errors and analyzer missing braces
were corrected. The first executed migration rehearsal lacked the temporary
schema grant needed for restricted RPC ownership; it rolled back, and the
repository's grant/transfer/revoke pattern fixed it before apply. An initial
integration assertion compared the advancing account cursor rather than the
stable original receipt; the corrected receipt/candidate check passes.

`flutter build windows --release` passed in 12.7 seconds. `flutter build apk
--debug` failed because Flutter selected Java 11.0.15 against Gradle 9.3.1.
The documented process-only fallback `$env:JAVA_HOME='D:/Projects/DoUrStuff/.tools/jdk/jdk-21.0.12.1+1';
android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64
--no-daemon` passed in 50 seconds with existing Gradle deprecation warnings.
No global settings changed. Compilation does not close native acceptance.

Independent review, final hosted checks and guarded merge remain required; the
final PR timeline will supersede these pending notes. SQLite stays v1 and account
writes remain disabled. Next native increment under the delivery plan is 3.2:
retained-data account SQLite storage/staging and projection foundations. Native
auth, recovery/export UI, mapping presentation and full worker/lifecycle remain
unfinished. Representation parity, scheduling/capacity measurement, all external/
native acceptance and Phase 4 remain open. Production deployment/migrations,
releases and distribution remain unauthorized.

Resume by refreshing Git/GitHub and preserving newer work. Reuse this branch/PR
until review/checks/merge finish; read AGENTS.md, delivery plan/backlog, this
handoff, audit and final PR timeline. Follow sync-protocol, database-migrations,
Supabase and finish-task. Preserve all 26 applied migrations and existing stack;
start only with the guarded starter.

## Handoff — resolved-content retention, 31 October 2026

Refreshed Git/GitHub with a clean checkout at PR20 merge
`ec64ac7d7d6e67bc7afe7db2b1a9ef2435b654e1`. PR20's final timeline confirms reviewed
head `6a21e8b4f448dd99f091d877962c96b2e4a3fc9d`, successful final checks and verified
merge; its earlier pending notes below are historical. Current branch:
`codex/resolved-content-retention`.

Forward migration `20261031074053_resolved_content_retention.sql` (025) adds
operator-only, per-account bounded 90-day resolved candidate/decision payload
compaction. Permanent operation/request hashes, content-free closure replies and
same-device dependency links survive. Unresolved originals remain complete;
held-preview traversal crosses compacted intermediates and includes later held
arrivals. One empty revision prevents stale snapshot reuse when candidates are
compacted; old pages and independent log/receipt/history lifetimes remain intact.
See the [contract](../architecture/account-protocol-v2.md#resolved-content-retention--migration-025)
and [recovery audit](../architecture/account-recovery-audit.md).

Docker's Linux-engine pipe was initially absent. After the user started Desktop,
only `python tool/local_backend.py --start` started/verified the existing nine
pinned services/eight healthchecks and exact loopback bindings. No container,
volume or stopped backup was removed/recreated. Pre-025 application schema/data
dumps are ignored `.tools/backend-before-resolved-content-{schema,data}.sql`.
The new rollback-only candidate/backfill/compaction/retry rehearsal and eight-group
foundation retained-data rehearsal passed. These are not backup-restoration
acceptance. Pinned CLI 2.120.0 advisors were clean before and after apply.
`migration up --local --network-id dourstuff-local` applied only 025;
`migration list --local` matched all 25 IDs. All 24 earlier files are unchanged;
do not rewrite applied 025 or rerun its candidate mode.

The new real PostgreSQL/HTTP suite passed **9 groups and 277 production-decoded
replies**, including exact 2,160-hour microsecond boundaries across three zones,
205 candidates/decisions across frozen pages and bounded batches, unresolved
originals, transitive/late held successors, discard/replacement retries beyond
log/receipt expiry, current-epoch replay, mismatches, rollback, both lock orders,
X/Y ownership, forced RLS and private maintenance grants. Commands:
`python tool/test_backend_resolved_content.py --supabase .tools/supabase/supabase.exe
--wire-output .tools/backend-resolved-content-wire.json`, then
`dart run tool/check_backend_wire.dart .tools/backend-resolved-content-wire.json`.
Log: `.tools/backend-resolved-content.log`. Existing 18-suite regressions plus
normalization are running sequentially in `.tools/backend-resolved-regressions.log`;
consult this task's final PR timeline for their completed results and exact head.

Pinned local quality passed: `flutter pub get --enforce-lockfile`,
`dart run build_runner build`, generated diff, `dart format --output=none
--set-exit-if-changed lib test tool`, `flutter analyze`, `flutter test --reporter
expanded` (**133 tests**), v1 schema dump/retained snapshot/lockfile diff, three
HTTP-isolation tests, three guarded-start tests and four retention-runner tests.
Log: `.tools/resolved-quality.log`. `flutter test test/domain_test.dart
test/local_database_test.dart test/schema_test.dart` passed **14 tests**.

`flutter build windows --release` passed in 39.4 seconds. `flutter build apk
--debug` failed because Flutter selected Java 11.0.15 against Gradle 9.3.1.
The documented process-only fallback `$env:JAVA_HOME='D:/Projects/DoUrStuff/.tools/jdk/jdk-21.0.12.1+1';
android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64
--no-daemon` passed in 65 seconds with existing Gradle deprecation warnings.
No global setting changed. Compilation does not close installed-device gates.

Independent review, final hosted checks and guarded merge remain required;
consult this branch's PR timeline for their final disposition. SQLite remains v1
and account writes remain disabled. Compound create/copy-as-new recovery, native
recovery/export and account staging/projection are next unfinished work under the
delivery plan. Scheduling/capacity measurements, all representation/external/native
acceptance and Phase 4 remain open. Production deployment/migrations, releases
and distribution remain unauthorized.

Resume by refreshing Git/GitHub and preserving newer work; reuse this branch/PR
until its review/checks/merge finish. Read AGENTS.md, delivery plan/backlog, this
handoff, recovery audit and final PR timeline; follow sync-protocol,
database-migrations, Supabase and finish-task. Preserve all 25 applied migrations
and existing services/volumes; start only with the guarded starter.

## Handoff — explicit recovery, 31 October 2026

Refreshed Git/GitHub from PR19 merge
`0818f539d6bada38bdbf685e5658ac090c99f1db`, with a clean checkout. Its final
timeline confirms independent review, CI, 129 Flutter tests, 178 backend groups
and 1,504 replies; earlier pending PR19 notes below are historical. New branch:
`codex/explicit-conflict-resolution`.

Migration `20261030025201_explicit_conflict_resolution.sql` (023) implements
recovery v1: version-checked single-group replacement or discard, exact transitive
held-successor keep/discard choices, immutable original candidates/bases, private
decision/closure ledgers and negotiated snapshot/pull closure facts. Account
locks serialize preview checks, canonical changes, history, watermarks and
closures. Original retries remain original outcomes; replacement rejection rolls
back completely. See the [contract](../architecture/account-protocol-v2.md).

Docker Desktop initially had no Linux-engine pipe. The user started Docker;
only `python tool/local_backend.py --start` started/verified the existing nine
pinned services and eight healthchecks with exact loopback bindings. All
containers, volumes and stopped backups remain. Pre-023 schema/data dumps are
ignored `.tools/backend-before-resolution-{schema,data}.sql`. The rollback-only
candidate replacement/discard/snapshot rehearsal and eight-group retained-data
foundation rehearsal passed. These are not backup-restoration acceptance.
Pinned CLI advisors found no issues before apply. `migration up --local
--network-id dourstuff-local` applied only 023; `migration list --local` matched
all 23 IDs. All 22 earlier migrations remain unchanged; do not rewrite 023.

Local pinned quality passed: `flutter pub get --enforce-lockfile`,
`dart run build_runner build`, generated-file diff, `dart format --output=none
--set-exit-if-changed lib test tool`, `flutter analyze`, `flutter test --reporter
expanded` (**133 tests**), v1 schema dump/retained snapshot/lockfile diff,
`python tool/test_backend_http.py` and `python tool/test_local_backend.py`
(three each). Log: `.tools/resolution-quality.log`. The focused protocol/SQLite
run passed 41 tests. Initial analysis found missing braces; an initial test
assertion omitted extension failures; a subsequent format check found the
updated assertion unformatted. These were corrected before the successful suite.

The new suite's final **12 groups and 68 production-decoded replies** passed,
including 205 closures across snapshot
pages, whole-revision pull, missing collided-tag/held-membership discard,
concurrent resolutions, stale field/delete/held previews, exact retries through
receipt expiry, injected rollback, locks, ownership and legacy token binding.
All seventeen previous backend suites also passed sequentially: **178 groups
and 1,504 decoded replies**, plus 1,399 normalization cases covering all 1,112,063
PostgreSQL-representable scalars, 23 name cases and 26 whitespace boundaries.
Combined coverage is **190 backend groups and 1,572 replies** (existing regressions
on 023; final 12-group recovery suite on 024). Logs are
`.tools/backend-resolution-regressions.log`, `.tools/backend-resolution-final.log`
and corresponding wire JSON files. `python tool/test_retention_runner.py` passed
three tests. No failed or cancelled suite is included in these totals.

PR20 initial head `3821c1a05ceb298b68db284e04160a086e472ba1` passed hosted Quality
run `40996081797` and Native builds `40996081895`. Its first independent review
attempt and a local Windows build request hit a usage limit; the user resumed on
31 October. Independent review then found one P2: a retained resolution replay
returned an old server epoch after a current-epoch snapshot refresh, so production
reply correlation rejected it. A synthetic rollback-only reproduction confirmed
the bug. Forward migration `20261030231250_recovery_retry_epoch.sql` (024) changes
only the retry reply's epoch, preserving the original decision and revision.
Applied 023 is unchanged. The corrected rollback-only epoch regression passes
production Dart correlation. The full 12-group suite then passed on applied 024.
Pre-024 dumps are `.tools/backend-before-resolution-epoch-{schema,data}.sql`;
the eight-group foundation retained-data rehearsal including all 24 migrations
passed before apply. All **24 migration IDs** match and post-apply advisors are
clean. No earlier migration, container or volume changed.

Local native compilation: `flutter build windows --release` passed in 63.3s.
`flutter build apk --debug` failed because Flutter selected Android Studio's
Java 11, including after a process JAVA_HOME override. The documented project-only
fallback `$env:JAVA_HOME='D:/Projects/DoUrStuff/.tools/jdk/jdk-21.0.12.1+1';
android/gradlew.bat -p android assembleDebug -Ptarget-platform=android-arm64
--no-daemon` passed in 56s with existing Gradle deprecation warnings. No global
Flutter/Java setting changed. Builds do not close installed-device acceptance.

Corrected-head independent re-review and final-head hosted checks remain required
before the guarded merge. See [PR20's final timeline](https://github.com/ipar569/DoUrStuff/pull/20)
for the reviewed SHA, finding disposition, check runs and verified merge commit.

The server lifecycle preserves all resolved originals; 90-day cleanup is not
implemented. Next after this increment: design bounded resolved-candidate and
decision-payload retention while preserving permanent retry/identity proofs,
unresolved descendants and fixed snapshots/pull. Compound create/copy repair,
native recovery/export UX, staging/projection, scheduling/capacity measurement,
all representation/external/native acceptance and Phase 4 remain open. SQLite
stays v1 and account writes remain disabled. Production deployment/migrations,
releases and distribution remain unauthorized.

Resume by refreshing Git/GitHub and preserving newer work, reusing this branch/PR
until PR20's review/checks/guarded merge finish. Read AGENTS.md, delivery plan,
backlog, recovery audit and current PR timeline; follow sync-protocol,
database-migrations, Supabase and finish-task. Preserve all applied migrations
and the existing stack; use only the guarded starter. Do not run candidate modes
against already-applied 023 or 024.
