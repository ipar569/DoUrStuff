# DoUrStuff

An offline-first personal task manager for everyday progress, built with Flutter
and SQLite. Start without an account; cloud sync will be optional.

**Current delivery: Phase 2 offline task application.** Capture, edit, complete,
reopen, cancel and delete tasks with local undo. Add descriptions, labelled
priorities, date-only or timed deadlines, effort estimates, reusable tags and
ordered independent milestones. Search, filter, group and sort tasks; use
Today/Upcoming/Overdue/All or named saved views with a persistent startup default.
No account or network is required.

Light and dark layouts adapt to narrow touch screens and desktop windows. Type
`Pay rent tomorrow 5pm #home !high` to set date, tag and priority in one line.
Ctrl+N focuses capture, Ctrl+K opens commands and task search, Ctrl+F opens
filters, and Ctrl+S saves task details. Android can share text into a new task.
See [capture, layout and motion](docs/architecture/local-ui.md). Failed saves keep
the draft. See the [offline guide](docs/architecture/phase-2-offline.md) for query,
date/time, saved-view and undo behavior.

Repeating tasks work locally: daily, weekly, monthly and custom rules,
complete-and-advance, skip, and edits to one occurrence or to this and future
ones. See [recurrence](docs/architecture/recurrence-v1.md) for exact behavior
and limits.

Reminders work locally once turned on for the device: up to five per task,
minutes or days before the due value, with snooze. Android delivers them
within a window, so they can be late; see
[reminders](docs/architecture/reminders-v1.md). Their delivery is
checked on Windows and an Android emulator, not on a physical phone.

The calendar shows due dates as an agenda, a week or a month, including later
occurrences of repeating tasks; see
[calendar](docs/architecture/calendar-v1.md).

Accounts and sync, including repeating tasks and reminders, exist in builds
made for a [backend of your own](docs/runbooks/backend.md). They were
tested with a hosted project on Windows and an Android emulator. No signed
release is published.

Android 11 x86_64 emulator offline/restart acceptance passed on 12 October.
The user accepted this evidence for local Phase 3 work and, on 30 December 2026,
an emulator in place of the physical phone. **Phase 3 is in progress: 3.1 to 3.5 are done locally, acceptance and
release (3.6) remain. Only builds that name a backend have accounts and sync.**

- 3.0 and 3.1, delivered locally: [account protocol v2](docs/architecture/account-protocol-v2.md)
  with its [v3 extension](docs/architecture/account-protocol-v3.md)
  and 29 local Supabase migrations covering every command, receipts,
  snapshots, history transport, bounded retention and explicit recovery, with
  real PostgreSQL ownership tests. Representation-parity and backend CI gates
  remain open.
- 3.2 to 3.5, done locally: account storage, Google or GitHub sign-in, a sync worker for
  every command, conflict choices, the one-time copy of guest tasks, account
  status and sign-out.
- 3.6, partly accepted: release builds sign in and sync with a hosted backend
  on Windows. The owner accepted an emulator for the phone's checks; most were not run on a physical phone. See the [milestone status](docs/proposals/2026-10-09-phase-3-plan.md#milestone-status-20-december-2026),
  [backlog](docs/backlog.md) and [verification](docs/verification/phase-3.md).

| Platform | Status |
| --- | --- |
| Android arm64 | Native compilation evidence and installed-device gaps in the Phase 2 report |
| Android x86_64 emulator | Fresh offline launch, editing, delete/undo and saved-default persistence after force-stop verified; the owner accepts the emulator in place of a physical phone |
| Windows x64 | Local release build and unpackaged launch verified; user confirmed offline editing and restart persistence on 9 October. Packaged-install checks remain open |
| iOS, macOS, Linux | Planned; native projects and runtime support unverified |

Actual Flutter widget render with synthetic SQLite data (not an installed-device screenshot):

![Desktop list, dark](docs/screenshots/ui-home-dark-1100.png)

[Light list](docs/screenshots/ui-home-light-1100.png), narrow
[light list](docs/screenshots/ui-home-light-390.png), the editor in
[dark](docs/screenshots/ui-editor-dark-1100.png) and
[light](docs/screenshots/ui-editor-light-800.png),
[filters](docs/screenshots/ui-filters-dark-390.png) and the week in
[light](docs/screenshots/ui-week-light-1100.png) and
[dark](docs/screenshots/ui-week-dark-390.png). Regenerate with
`flutter test tool/render_preview.dart`, which writes every screen, theme and
width to `build/previews`; set FLUTTER_ROOT to the SDK if needed.
Calendar: [agenda](docs/screenshots/calendar-agenda-1100.png),
[month](docs/screenshots/calendar-month-1100.png) and narrow
[agenda](docs/screenshots/calendar-agenda-390.png) and
[month](docs/screenshots/calendar-month-390.png), from
`flutter test tool/render_calendar.dart`.

## Quick start

Install Flutter **3.47.6** / Dart 3.13.5 and native prerequisites in
[setup](docs/runbooks/setup.md). From this repository:

```sh
flutter pub get --enforce-lockfile
flutter run -d windows
# Or select a connected Android device:
flutter devices
flutter run -d DEVICE_ID
```

No backend or configuration file is required. config/sync.example.json lists
the three values a build can name a sync backend with (see the
[setup runbook](docs/runbooks/setup.md#sync-backend-values)). Every build still
runs as a guest: sign-in is not offered in the app yet. The only exception is
the debug-only development preview against the local test backend.

```sh
dart run build_runner build
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
flutter test
```

Data lives in the platform application-support directory under
profiles/guest/tasks.sqlite. Do not copy only this file while the app is running:
committed data can still be in its WAL. See [recovery](docs/runbooks/recovery.md).
Android OS app-data backup is disabled to avoid restoring transport identity
without a recovery policy. Portable in-app export is phase 5 work.

## Project guide

- [Architecture](docs/architecture/README.md) and [accepted plan](docs/proposals/2026-10-03-offline-first-architecture.md)
- [Decision records](docs/adr/README.md)
- [Phase 2 verification](docs/verification/phase-2.md) and [backlog](docs/backlog.md)
- [Phase 3 delivery plan](docs/proposals/2026-10-09-phase-3-plan.md) and [current evidence](docs/verification/phase-3.md)
- [Fresh-session prompts for later phases](docs/prompts/README.md)
- [Two-device tests](docs/runbooks/two-device-testing.md)
- [Builds/releases](docs/runbooks/releases.md)
- [Optional backend](docs/runbooks/backend.md) and [costs](docs/runbooks/costs.md)
- [Repository conventions](AGENTS.md)

Nothing is published: there is no store listing or public release. Signed builds
and the hosted sync project are the owner's own, used for testing. Phase 1 hosted quality and native builds passed. Phase 2 local checks
are recorded in the verification report; see [GitHub Actions](https://github.com/ipar569/DoUrStuff/actions)
for current hosted run results.
Platform support requires installed-device evidence, not only passing widget tests.
