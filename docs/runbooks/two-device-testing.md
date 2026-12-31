# Installed two-device session

One session on the owner's phone and PC with the exact files of one
[release build](releases.md#building). The accepted
[re-plan](../proposals/2026-12-20-replan.md) replaced the earlier 100-change
latency study with the 20 changes in part 3. Synthetic tasks only. Write down
what happened for every line; a step that was not done is "not run".

Since 30 December 2026 the owner accepts an emulator for the phone's part. The
signed APK is arm64 only, so an x86_64 emulator needs a build of its own;
record it as such.

**Prepare.** Note the build folder's `build.json`, the phone's model, Android
version and time zone, and the Windows version. Export a backup of any tasks
already in the Windows app: the package uses the same data folder. Turn
reminders off in an unpackaged Windows build and stop using it: the package
cannot cancel notifications the other one scheduled. The phone
needs a screen lock. An app installed from a debug build must be removed
first, with its data.

With a hosted backend the phone needs only its own internet. With the local
stack it must stay on USB, with ports 54321 and 3000 mapped back to the PC,
and the local Auth server must allow the release address.

## 1. Install and work offline

| Step | Expect |
| --- | --- |
| Phone in flight mode: install the APK, open it, add a task | Works without a connection |
| Close it from the recent apps, open it | The task is there |
| Install the MSIX, start it from the Start menu | Opens with the PC's existing guest tasks |

## 2. Sign in (Keystore and DPAPI)

| Step | Expect |
| --- | --- |
| Start a sign-in on the phone and cancel it on the Google or GitHub page | The app says so and stays usable |
| Sign in on the phone through Google or GitHub | The browser returns to the app; the guest task was not uploaded |
| Close the app, turn the internet off, open it | The account opens (the record was read back from the phone's Keystore) |
| Sign in on the PC, with the app open | The browser returns to the same window, not a second one |

## 3. Twenty changes

Both apps open and online. Make each change on one device and time it until
it shows on the other, without touching **Sync now**. Both poll about every
30 seconds: up to 35 seconds is a pass.

| # | On | Change | # | On | Change |
| --- | --- | --- | --- | --- | --- |
| 1 | Phone | Add a task | 11 | Phone | Reopen it |
| 2 | PC | Rename it | 12 | PC | Move a deadline in the calendar |
| 3 | Phone | Set a priority | 13 | Phone | Add a daily task |
| 4 | PC | Set a date and time | 14 | PC | Complete today's occurrence |
| 5 | Phone | Write a description | 15 | Phone | Skip the next one |
| 6 | PC | Add a tag | 16 | PC | Add a reminder |
| 7 | Phone | Add two steps | 17 | Phone | Delete a task |
| 8 | PC | Complete one step | 18 | PC | Undo a deletion of its own |
| 9 | Phone | Reorder the steps | 19 | Phone | Save a view |
| 10 | PC | Complete a task | 20 | PC | Remove the tag |

Then, with both offline: rename the same task differently on each, and change
the priority of another on one and its date on the other. Reconnect the
phone, then the PC. The second task has both changes; the first asks once,
and **Keep mine** ends the same on both.

## 4. Notifications

| Step | Expect |
| --- | --- |
| Phone, Android 13 or later: turn reminders on | Android asks for permission. Deny: the app says so. Allow it in Android's settings and turn reminders on again: they stay on |
| Reminder in 5 minutes, app closed from the recent apps | It appears, possibly some minutes late |
| Tap it | The task opens |
| Another one: **Snooze 1 hour** | The task shows one snooze an hour ahead |
| Let Android close the app (developer option "Don't keep activities"), return from the recent apps | The snooze time did not change |
| Restart the phone with a reminder waiting | It still appears |
| Windows: a reminder in 5 minutes, with the app open | The notification is shown on screen |
| Windows: another one, app closed; click it | It is shown and starts the app with the task |

## 5. The phone's screens

| Step | Expect |
| --- | --- |
| Share text from another app to DoUrStuff | A new task with the text to review; nothing saved by itself |
| Swipe a task each way | Complete and reschedule, both with Undo |
| Export a backup to a new file, then over an older backup | Both files open again with **Restore** and show the right tasks |
| Export again; with the file picker open, let Android close the app; choose a place | The app says it was not saved, or the file is complete. An older file is not damaged |
| Turn on TalkBack and add a task | Every control has a name |

## 6. Update and leave

| Step | Expect |
| --- | --- |
| Sign out on the phone with an unsent change, sign in again | The number was shown; the change arrives on the PC |
| **Sign out and remove** on the phone | Only the account is gone; the guest task stays |
| Install the next build over this one, when there is one | Tasks and sign-in are kept. Otherwise "not run": this is the first installed version |

Record the results in the [Phase 3 report](../verification/phase-3.md).
