# Phased backlog

Use the [fresh-session prompts](prompts/README.md) to continue each phase in a
new session. Always check current verification evidence before its next gate.

## Current order: accepted re-plan (20 December 2026)

The user accepted the [re-plan](proposals/2026-12-20-replan.md) on 20 December
2026. Remaining work runs in parallel tracks, and local features no longer wait
for the two-device sync gate. The phase sections below are retained as history
and as the detailed scope for each feature; where they state an order or a gate
that the re-plan removed or relaxed, the re-plan wins. Evidence for track work
goes in [re-plan verification](verification/replan.md).

| Track item | State |
| --- | --- |
| D1 design refresh | Done (PR 40); navigation count and header summary tests added 21 December |
| L1 backup | Done (PRs 41 and 42): validated format v1, export to file or text, previewed additive restore from file or pasted text. B4 added Android export to a chosen location, keep / use the backup's / keep both choices and restore progress. Open: installed-device checks (B5). Restore edge tests added 21 December. Large restores made fast 21 December without a schema change: 5,000 tasks restore in 6.7 s on the development PC, 2,000 in 2.4 s, down from 51.6 s ([measurement](verification/replan.md)). The `outbox(entity_id, sequence)` index was measured in B4 and is not needed: 15 ms per save with 10,000 journal entries |
| L2 recurrence | Done locally (PR 43): daily/weekly/monthly/custom rules, complete-and-advance, skip, edit this or this-and-future, backup format v2. See [recurrence v1](architecture/recurrence-v1.md). B4 added the list of next dates, the delete choice and undo for skip. Open: installed-device checks (B5). Synced since B3 |
| L3 reminders | Done locally (PR 46): reminders before the due value, snooze, registration with Android and Windows notifications, repair on start, backup format v3. See [reminders v1](architecture/reminders-v1.md). B4 added opening the task and snoozing from a notification. Windows showed a reminder on time in B5, and Android 13 asks for permission. After a refusal the app says why reminders stay off (0.2.0+4). Synced since B3 |
| L4 calendar | Done locally (PR 47): agenda and month views over due dates, with later occurrences of repeating tasks computed for display. See [calendar v1](architecture/calendar-v1.md). B4 added adding on a day, drag to reschedule and a week view. Open: installed-device checks (B5) |
| L5 faster capture | Done locally (B4, 29 December 2026): quick add, Ctrl+K palette, Android share-to-add ([design](architecture/local-ui.md), [evidence](verification/replan.md)). Open: installed-device check of sharing (B5) |
| D2 editor/filter redesign and light theme, D3 motion | Done locally (B4, 29 December 2026): grouped editor and filters, side sheet on wide windows, light and system themes with accents, completion animation, Android swipes, drag to reorder steps, empty states. Tasks have no manual order: that needs a synced field. Open: swipes on a device (B5) |
| S1 finish Phase 3.2 | Done locally with B1 on 27 December 2026; physical-device evidence is in B5. Android emulator part done 22 December: dormant profile lifecycle merged (PR 38); the real GitHub page in the app signed in, uploaded a task without the guest task, signed out and ignored a replayed callback; the synthetic profile probe passed with Android Keystore. Windows part done 22 December (debug build): sign-in from the app, upload, a cold restart that reopened the account, an offline add kept through sign-out and uploaded after the next sign-in, a cancellation through the Windows handler, and ignored stale and replayed callbacks ([evidence](verification/phase-3.md)). On 23 December ([evidence](verification/phase-3.md)): the Windows reports of an add or sign-out doing nothing were not reproduced with a person at the keyboard; Android signed out in the app with an unsent edit kept. The user judged Android in-app cancellation, stale callback and cold restart with the GitHub session not worth running: cancellation and stale callbacks are covered only by the synthetic probe, the cold restart only with the magic-link stand-in; recorded as relaxed, not passed. The Windows reports stay on the activation list on watch with debug diagnostics; on 27 December 2026 the user relaxed them so they no longer block activation (relaxed, not resolved). B1 on 27 December 2026 ([evidence](verification/phase-3.md)): a start without a connection opens the account, sign-out also ends the session on the Auth server when it can, and local Auth's browser errors get a page. A physical device and OEM Keystore stay a separate gate, in B5 |
| S2 first sync slice (3.3) | Done locally with B1 on 27 December 2026. Transport adapter (PR 48) and per-profile [sync worker](architecture/phase-3-sync.md#sync-worker) (PR 49) merged: two SQLite clients with workers converge against local PostgreSQL, including a lost answer and a restart after the server committed. The [account read model](architecture/phase-3-sync.md#account-read-model-and-development-preview) puts an account profile behind the task screen in a debug build pointed at the local test backend: scalar task fields only (PR 50). On 21 December the preview ran on the Android 11 emulator against local PostgreSQL with a command-line second device: the emulator showed the second device's new, renamed and completed tasks without a refresh, its own new and completed tasks reached the second device, and an offline save survived a restart and uploaded after the connection returned and the app was shown again ([evidence](verification/phase-3.md)). The profile manager now [syncs from a signed-in session](architecture/phase-3-sync.md#sync-from-a-signed-in-session): the access token comes from sign-in and is renewed, and an opened profile has its own worker and read model; two installations signed in to one synthetic account converged against the local Auth server and PostgreSQL, with a password login in place of the GitHub browser step. Project origin, client key and server epoch are now [build configuration](architecture/phase-3-sync.md#build-configuration); a build without all three usable values runs as a guest. On 22 December a debug build with a development flag got [sign-in in the app](architecture/phase-3-sync.md#development-sign-in): an account button, the callback routed in the app, the account profile on the task screen with its worker, sign-out back to the guest profile. On the Android 11 emulator against the local stack it signed in, uploaded a task, reopened after a restart, signed out and ignored a replayed callback, with a magic link standing in for the GitHub page ([evidence](verification/phase-3.md)). On 22 December the real GitHub page ran in the app on the emulator, and the app signed in, uploaded and signed out on Windows (S1); Windows had no second client. On 23 December the emulator and Windows, both signed in through the app to one account, converged both ways: each showed the other's new tasks and a completion, and both ended at the same server revision ([evidence](verification/phase-3.md)). The activation items closed with B1 on 27 December 2026; full replication is S3 (B2) |
| S3 full replication (3.4) | Done locally with B2 on 29 December 2026 (PR 62): every task-screen command through the worker, snapshot and epoch recovery, the keep mine / keep theirs list, polling, the 8,000-unit description cap on client and server in place of the representation-parity gate, and a 10,000-task performance test (timings only). Checked by two-client runs against local PostgreSQL and one scripted run of the preview on the emulator and Windows ([evidence](verification/phase-3.md), [design](architecture/phase-3-sync.md#full-replication-b2)). Open: an incremental read model (a whole-workspace read takes 8 to 11 s at 10,000 tasks), realtime hints, keep mine for creations and edits to deleted items, edits queued behind a choice whose answer is unknown (refused today); physical-device evidence is in B5 |
| S4 account features and protocol v3 (3.5) | Done locally with B3 on 29 December 2026: repeating tasks, reminders and snooze in [protocol v3](architecture/account-protocol-v3.md), one-time guest copy, sign-in entry in debug builds, account status, sign-out with optional local removal, manual server deletion runbook ([evidence](verification/phase-3.md), [design](architecture/phase-3-sync.md#account-features-b3)). Sign-in in release builds since B5. On 1 January 2027 the app got a choice between Google and GitHub, and the owner signed in with Google on the PC. Open: a sign-in through Google on Android, account deletion from the app; physical-device evidence is in B5 |
| S5 sync acceptance, R1 signed releases | Prepared (B5, 29 December 2026): sign-in in release builds, signed APK and MSIX builds, every backend suite and a restore rehearsal in CI, the [deployment and recovery runbook](runbooks/backend.md) and the [device session](runbooks/two-device-testing.md) ([evidence](verification/phase-3.md)). The [device session](verification/phase-3.md) of 30 December used the signed files on the owner's PC and hosted project: 20 changes and the conflict passed between the PC and an emulator with another build. The owner then accepted the emulator for the phone's checks. A fourth new copy of one account within 24 hours could not sync or save; fixed, also on the hosted project. Signed 0.2.0+3 (which no longer installs on phones it cannot run on, and hides the unknown creation date of tasks from another device) was built and installed on the PC the same day; its APK has not run on a device. On 31 December the Android 13 permission and TalkBack were checked on an emulator: a refused permission was not explained, which 0.2.0+4 fixes. Signed 0.2.0+4 was built and installed on the PC the same day; its APK has not run on a device either. Adding offline on the PC passed. Two flaws found there (a second start took the account away from the open window; the sidebar always said "synced") are fixed in 0.2.0+5, which was signed and installed on the PC the same day; its APK has not run on a device either. On 1 January 2027 the owner skipped cancelling a sign-in on GitHub's page: not run, not claimed as passed. Still open: a real Site URL in the hosted project, and publication, which needs the owner's authorization and a decision on the device session for the published files (not met for 0.2.0+6, which replaced 0.2.0+5 on the PC on 1 January 2027) |

Since 27 December 2026 the remaining items are delivered in the re-plan's
[batches](proposals/2026-12-20-replan.md#batched-delivery-accepted-27-december-2026):
B1 closes 3.2/3.3 locally (S1, S2 and the activation items; their
physical-device evidence is in B5), B2 is S3, B3 is S4,
B4 is L5, D2, D3 and the open local items of L1 to L4, and B5 is S5 and R1
with all installed-device checks.

**Physical phone:** on 30 December 2026 the owner accepted the emulator for
the phone's checks. That replaces the physical-device evidence the rows above
leave to B5 and the physical Android checks listed under Phase 2 below; it was not run and is not claimed as passed.

**Next:** build and sign 0.2.0+7, which gives the app an icon of its own, and install it on the PC; it replaces 0.2.0+6 for publication. Signed 0.2.0+6 (APK, MSIX, ZIP) runs on the PC, with a Google sign-in that 0.2.0+5 completed. The owner approved the privacy page and the release notes. Left: a real Site URL, publishing Google's consent screen, and publication (R1), which needs the owner's authorization and a decision to publish without the device session and ZIP sign-in the release runbook asks for. Not run: a new sign-in completed by 0.2.0+6, in the app or a ZIP copy, a Google sign-in on Android, and the APK on a phone.

**State:** B1 (27 December 2026), B2, B3 and B4 (29 December 2026) are done. B5's device session ran on 30 December 2026 on the PC and an emulator. Its two app faults are fixed in 0.2.0+3. The owner accepts the emulator for the phone's checks. The Android 13 and TalkBack checks ran on 31 December. The fault they found is fixed in 0.2.0+4. Adding offline on the PC passed. The two flaws found there are fixed in 0.2.0+5, which was signed and ran on the PC until 0.2.0+6 replaced it. On 1 January 2027 the owner skipped the last open check, cancelling a sign-in on GitHub's page (not run, not claimed as passed). What remains: the owner sets a real Site URL in the hosted project, and publication (R1), which needs the owner's authorization and a decision: the release runbook asks for a device session on the published files, which 0.2.0+6, installed since 1 January 2027, has not had.

## Phase 1: foundation

Source delivered: Flutter guest shell, capture/complete/reopen, schema v1,
atomic journal/history/dirty writes, profile guard, migration/downgrade boundary,
protocol/occurrence fixtures, docs/skills and quality/native/release CI.

Remaining gates: installed Android/Windows package evidence,
secure-storage and notification feasibility on installed targets. Hosted quality
and Android/Windows native jobs passed for the Phase 1 baseline.
See the phase report for actual compilation results. Phase 1 is not fully
platform-verified and does not implement cloud sync or reminders.

## Phase 2: offline application

Source delivered: full task capture/view/edit/status/delete, guarded deletion and
status undo; civil and timed due values with IANA gap/fold resolution; estimates,
labelled priority, reusable tags and independent ordered milestones; token
search and combined filters, deterministic sorts/groups; built-in and saved
views with a persistent default; responsive dark navigation/editor, keyboard
shortcuts, failed-save draft retention and bulk-delete confirmation.
The 5 October capture refinement places title and optional due date together,
with Today/Tomorrow/custom-date shortcuts. Editors initially collapse the other
fields under More details; existing values remain intact when saving.
Search now starts as a compact button beside Filters & sort. Clicking opens and
focuses the field; collapsing preserves the query and shows Search (active).

All mutations use SQLite transactions with local journal/history/sequence/dirty
intent. Schema remains v1; tags, milestones and views now have commands and validators.
No Riverpod dependency was needed for this screen-owned state.

See [Phase 2 verification](verification/phase-2.md) for exact host checks and
native build evidence. Remaining acceptance: physical Android offline launch/edit,
process-kill/restart, travel/clock-change behavior, native accessibility and
packaged Windows behavior. Windows prerequisites, local release compilation and
an unpackaged responding window were verified on 5 October; interactive task
testing was confirmed by the user on 9 October, including offline editing,
closing/reopening, and persistence of tasks and the default saved view. Exact
Windows build/device details were not supplied. Android 11 x86_64 emulator
fresh-install/offline and process-restart acceptance passed on 12 October;
the user accepted this for entry into local Phase 3 work. Physical Android
acceptance remains open. Host/widget tests do not close these gates. Large
workspace performance and real disk-full/power-loss behavior remain unmeasured.

## Phase 3: accounts and tested two-device sync

**Now:** milestone 3.3 first sync slice: the transport adapter (PR 48),
the per-profile sync worker (PR 49) and the account read model are in. A
debug build pointed at the local test backend shows an account profile on
the task screen, and that was run on the Android emulator with a second
client on 21 December. The profile manager can now sync from a signed-in
session, with the access token taken from sign-in and renewed. The
backend's origin, client key and server epoch are build configuration,
decided by the user on 21 December; a build without them runs as a
guest. A debug build with a development flag now signs in, shows the
account profile on the task screen and signs out; on the emulator it ran
against the local stack with a magic link in place of the GitHub page, and
on 22 December with the real GitHub page (S1): sign-in, upload, sign-out and
an ignored replay, plus the profile probe with Android Keystore. The same
day it ran on Windows: sign-in, upload, cold restart, an offline add kept
through sign-out, cancellation, and ignored stale and replayed callbacks.
On 23 December a person at the keyboard on Windows did not reproduce the
earlier add and sign-out reports, Android signed out in the app with an
unsent edit kept, and the emulator and Windows, both signed in through the
app, converged both ways. The user judged the remaining Android in-app
checks (cancellation, stale callback, cold restart) not worth running; they
stay covered by the synthetic probe, and the cold restart by the
magic-link run. Later on 23 December four of the profile manager's
activation items were fixed: atomic creation of a new account file, start
errors, close failures and calls after `close`. The sign-in notice now
changes when an attempt runs out in the browser. B1 closed 3.2 and 3.3
locally on 27 December: by the user's decisions that day, a start without
a connection opens the account and sign-out also ends the session on the
Auth server when it can, and local Auth's browser errors have a page.
B2 (S3) delivered full replication locally on 29 December. Next is B3
(S4 and protocol v3). Milestone 3.2 also has open a
physical device with OEM Keystore evidence; the dormant profile lifecycle merged in
PR 38. See the
[milestone status](proposals/2026-10-09-phase-3-plan.md#milestone-status-20-december-2026),
the [latest handoff](verification/phase-3.md) and the
[delivery plan](proposals/2026-10-09-phase-3-plan.md). The user accepted the
emulator entry evidence on 12 October. The app is still guest-only; account
writes stay disabled. Under the re-plan, local features no longer wait for
the two-device gate.

Scope and exit gate:

Real Supabase migrations/RPC/RLS tests; secure tokens and GitHub PKCE; explicit
adoption; resumable bootstrap; field conflicts and recovery UI; cursor/receipts/
tombstones/high-water; catch-up/realtime/retries; sign-out/switch/deletion.
Prove p95 <=5 seconds over 100 changes under the documented test conditions.
Add protected migration deployment only with real tested migrations and recovery.
This gate precedes recurrence and reminders.

Keep this block current when a milestone changes. Append dated entries to the
log below (oldest first); put full evidence in the verification report.

### Increment log (oldest first)

10 October review: user reconfirmed Android acceptance is incomplete; keep the
entry gate open. [Readiness notes](proposals/2026-10-10-phase-3-readiness.md)
inventory command/schema gaps and a candidate dependency-sequencing fixture.
No Phase 3 implementation or executable protocol fixture was added during that
review. Superseding 12–13 October work adds immutable account v2 operations,
typed RPC contracts and 16 causal/identity tests. Docker's Linux daemon now
responds. CLI download/execution was initially blocked, then succeeded through
interactive approval on 13 October; version 2.120.0 is pinned. At that point,
complete RPC wire fixtures, relationship/delete/restore and resolution-race
fixtures, and real stack/dependency verification remained unfinished.
The later 13 October increment adds all six RPC codecs/goldens, response
correlation, pure relationship/delete/restore/default/tag/resolution checks and
a terminal-rejection fixture. Local Supabase configuration is initialized.
Remaining readiness: upgrade the old Docker engine for loopback port isolation,
then prove real stack health and image pins. Full server command validation,
PostgreSQL normalization parity and transactional policy/RLS evidence remain
3.1 work. No backend or account adapter is implemented; account writes stay
guarded. See the backend runbook and verification report.
16 October resume adds registration/snapshot-creation epoch checks and rejects
expired snapshot manifests before staging; the full suite passes 100 tests.
The installed Docker Desktop still reports 4.19.0 with its daemon stopped, so
the runtime update and stack health remain the next prerequisites.
Later on 16 October the user completed the update: Engine 29.8.2 and the local
stack now pass health/image checks. The network-default binding failed on this
host and was repaired with explicit loopback bindings while preserving volumes.
Use the guarded restart procedure in `supabase/README.md`. Two real migrations
now provide restricted registration/pull RPCs and private ownership-enforced
storage. Eight backend integration groups pass, with Dart validation of real
responses. Next: atomic apply, field/entity validation, receipts/watermarks and
the conflict/dependent/unrelated fixture against PostgreSQL. These remain 3.1;
there is no client account integration or two-device sync yet.
17 October implements the first atomic apply increment: existing-task title and
priority edits, immutable receipts, contiguous device watermarks and retained
conflict/held/rejected repair data. Real HTTP tests reproduce the causal fixture,
lost-reply retries, receipt expiry, rollback, late commits and ownership denial.
Next in 3.1: task creation/status and remaining command semantics, then snapshots
and explicit resolution, full wire/normalization parity and retention policy.
Account UI/transport stays gated throughout this partial backend work.
PR #2 delivery review adds safe native integer bounds, a separate recovery-reply
depth budget and local HTTP proxy/redirect isolation with regression checks.
The full Flutter suite now passes 102 tests; see the latest verification handoff
and PR timeline for backend reruns, independent review and CI/merge status.
The [prompt index](prompts/README.md) includes copy-and-paste launch messages for
new sessions; each phase prompt requires a durable verification handoff to resume.

18 October continues 3.1 with forward migration 004: all-or-nothing core task
creation, immutable retries/collisions and atomic status/completion. Durable
status history retains completion snapshots across reopening and receipt expiry.
Real HTTP fixtures cover both completion/edit orders, partial content merges,
invalid command boundaries, rollback and same-UUID account isolation. The
supported create shape has four required groups; full Phase 2 draft fields,
history download/snapshot/retention integration, remaining commands, resolution
and transport representability still gate account activation. Milestones 3.2–3.6
and the installed two-device/latency gates remain open; Phase 4 stays gated.
Independent review adds migration 005 to avoid no-op status history and retain
authoritative operation payloads/identity protection after receipt expiry. The
wire checker also accepts correctly rejected commands with several invalid groups.

PR #3 merged at `47e9e7aebaa52969260359e1539950d3772f6bf0` on 19 October after
independent re-review and passing Quality/Android/Windows CI. The next 3.1
increment implements optional description/estimate creation and independent edits,
preserving completion, conflict bases, held successors and nullable clearing.
Full due/relationship/delete/restore semantics, history/snapshot/resolution and
retention remain open. The 100,000-unit description domain versus 64-KiB wire
limit is now an explicit representation gate before enabling accounts/adoption.
(29 December 2026: B2 replaced this gate with an 8,000-unit account
description cap on client and server.)
Local verification passes 106 Flutter tests, 35 backend integration groups,
220 real Dart-validated replies and three HTTP/encoding helper tests. See the
latest verification handoff and PR timeline for review and CI/merge evidence.

20 October: PR #4 independently reviewed at `8dc5a5b` with no actionable
findings, then merged at `5e5478f` after passing Quality/Android/Windows CI.
The next increment adds forward migration 007 for atomic none/date/timed due
creation and edits, strict tuple validation, gap/fold handling, conflict/held
recovery, clearing and account isolation. Local verification passes 108 Flutter
tests, 42 backend integration groups and 294 real Dart-validated replies,
including 763 due cases across all 342 client zone names. Full historical/future
timezone-data parity remains an activation gate alongside the existing text/
JSONB representation gaps. Next: relationships/parent dependencies,
delete/restore and remaining entities/commands, followed by account storage/auth
and the real two-client slice. Phase 3.1 remains partial; the app is guest-only.

21 October PR #5 review found a gap-validation bug for ordinary times after a
DST transition. Forward migration 008 fixes it while preserving 007; the
regression matrix now has 785 due cases and the Flutter suite passes 109 tests.
Windows reserved the backend's host ports on 21 October; guarded restart on
22 October restored normal loopback access without changing containers or
reservations. All 7 affected due and 8 foundation groups passed on that path,
including the eight-migration retained-data upgrade; 85 real replies passed
client validation. Installed-device reachability remains unverified.
See the latest verification entry and PR review/check timeline before resuming.

22 October continues with task deletion as the visibility prerequisite for
relationship work. Migration 009 preserves content, original late edits and a
private deletion ledger with immutable operation identity and trusted server
time. Restore, 30-day expiry and child visibility remain unsupported. Next:
exact-deletion restore preconditions and parent/child semantics, then remaining
commands. Representation gaps still block account activation; app guest-only.

The next 22 October increment adds exact-deletion restore with an observed
false-to-true base and trusted-server 720-hour cutoff after the account lock.
Stale undo cannot revive later deletions; late-edit recovery remains explicit.
Migration 010 adds immutable restoration identity and keeps old deletion IDs.
Physical content purging and child visibility remain open. Next: parent/child
relationship commands and remaining entities, with retention/snapshot/recovery
integration before account activation. The app is still guest-only.

23 October adds milestone creation and parent dependencies (migration 011).
All four mandatory groups commit together; missing/expired parent evidence goes
to recovery, parent conflicts hold children while unrelated work advances.
Kind-qualified identities, immutable parent/creation payload and private inherited
visibility have real server coverage. Parent restore does not change independent
child tombstones or replay held children. Next: milestone title/completion edits,
deletion and task milestone ordering; then tags/memberships and remaining commands.
Client visibility projection, snapshots, recovery and account activation remain
unfinished. The representation gaps and installed-device gates stay open.

The next 23 October increment (012) adds milestone title/completion edits and
durable child deletion. Different fields merge; conflicts, held create successors
and hidden edits retain original candidates. A child's independent deletion
survives parent restore in either arrival order. Narrow column grants protect
owner/parent/creation identity and the deletion ledger remains append-only.
Next: task milestone ordering, then tags/memberships and remaining commands.
Native account activation, representation parity and installed acceptance stay gated.

24 October: PR #9 independently reviewed at `1821b3d` with no actionable findings
and merged at `2596b66` after passing Quality/Android/Windows CI. The next increment
(013) adds atomic task milestone ordering, original-base reorder conflicts,
exact child-create dependencies, deterministic additions and deletion filtering.
Accepted lists remain immutable through membership changes and parent restore.
Next: tags/memberships and remaining commands, then snapshot/retention/resolution
and client integration. See the latest verification handoff for exact review,
test and merge state. Native accounts and Phase 4 remain gated.

24 October: PR #10 merged at `eb128f0` after exact-head independent review and
passing Quality/Android/Windows CI. Migration 014 freezes tag normalization to
native Dart 3.13.5, with exhaustive scalar parity and exact atomic name validation.
Existing guest keys and membership identities remain stable. Server tag commands
remain disabled. Next: tag creation/edit/deletion with retained normalized-name
collision candidates, then membership dependencies/add/remove without UUID
aliasing; saved views/preferences and remaining command semantics follow.
Representation and installed-device gates remain open.

25 October: PR #11 merged at `69e9572` after exact-head independent review and
passing Quality/Android/Windows CI. Migration 015 adds tag create/rename/delete,
whole-name collision candidates without UUID aliasing, held causal successors,
active-name uniqueness, and retained deletion/creation identities. Next:
versioned task/tag memberships with exact parent dependencies and suppression
by either parent tombstone, then saved views/preferences and remaining command
semantics. Native account activation and installed acceptance remain gated.

25 October: PR #12 merged at `259bd6b` with 118 Flutter tests, 97 backend groups
and 868 Dart-validated real replies; PR #13's continuation instructions merged
at `c50b106`. Migration 016 adds exact task/tag membership identities, independent
boolean revisions and original add/remove bases, held parent dependencies and
visibility suppression by either tombstone. Explicit removal survives task
restore; same-name tags never redirect relationships. Next: saved views/preferences
and remaining command semantics, then snapshot/retention/resolution and native
integration. See the latest verification handoff/PR timeline for final evidence.
All account-write representation and external/native gates remain open.

26 October membership verification: 121 Flutter tests, 110 real backend groups
and 1,006 Dart-validated replies passed, plus normalization/HTTP checks. The old
tag capability test now gates saved views because membership is implemented.
See the current handoff and PR timeline for exact-head review, CI and merge.

26 October saved-view increment: PR #15 merged at `4ac3a9e` after independent
review and passing Quality/Android/Windows CI. Forward migrations 017–018 add
atomic canonical view queries, independent names, retained deletion identities
and versioned default-view references/clearing. Deletion clears only the matching
selection in the same revision; stale references are recoverable rejections and
exact conflicted create dependencies remain held. The second migration corrects
empty-name validation without rewriting applied history. SQLite stays v1 and
account writes remain disabled. Next audit remaining Phase 2 command and
representation gaps, then implement snapshot/retention/explicit-resolution
recovery before native account integration. See the latest verification handoff
and PR timeline for exact checks, reviewed head and merge evidence.

27 October server recovery increment: migration 019 provides immutable,
owner-bound snapshot manifests/pages for six shadow kinds and unresolved
recovery, fixed revision/device watermarks, 24-hour tokens and bounded capture
storage. All eighteen prior migrations are preserved. Windows NAT's excluded
port range was diagnosed and the user-approved brief WinNAT restart restored
the existing local stack. No container/volume recreation was needed.
The [command/recovery audit](architecture/account-recovery-audit.md) identifies
status-history transport as the earliest remaining representation increment;
retention cleanup and explicit conflict resolution follow. Current v2 has all
17 command handlers but no complete history bootstrap. Native staging/account
writes, representation parity, external/installed acceptance and Phase 4 stay
gated. See the latest verification handoff and PR timeline for final evidence.

28 October history transport increment: forward migration 020 extends pull and
snapshots with explicitly negotiated history v1 while preserving legacy v2
shapes/tokens. Retained event IDs, known original operations and null unknown
originals survive receipt/log expiry; concurrent status changes and fixed-revision
pages preserve history independently of current shadows. SQLite stays v1 and
account writes stay disabled. Next: bounded 180-day log/receipt retention with
durable watermark/deletion/history/recovery preservation, then remaining content
retention and explicit resolution. See the latest verification handoff/PR timeline;
all representation, external, native and Phase 4 gates remain open.

28 October bounded retention increment: migration 021 adds operator-only
180-day log/receipt cleanup with an atomic contiguous cursor floor and compact
durable operation identities. The bounded local runner installs no schedule.
Watermarks, history, every deletion/mutation ledger, unresolved originals and
immutable snapshots survive. Exact boundary/concurrency/expired-cursor and
missing-predecessor tests use synthetic local accounts. See the latest Phase 3
verification handoff and this task's PR timeline for final results/review/merge.
Next in 3.1: audit and implement bounded 30-day deleted-content cleanup while
preserving minimal identities, retained history and unresolved candidates; then
explicit version-checked resolution/held-successor choices and 90-day resolved
cleanup. Automatic scheduling/measurement and all native/representation/external
gates remain open. No account writes, production deployment or release enabled.

29 October deleted-content work in progress: applied local migration 022 adds bounded
720-hour canonical/ledger compaction with permanent keys and compact operation
proofs. History/unresolved originals stay intact, restore fails closed and new
log revisions keep snapshot continuation consistent. The local runner selects
this policy explicitly. All 21 earlier migrations remain unchanged. After the user started Docker,
rollback rehearsals, local apply, matching 22 IDs and clean advisors passed. The
new suite passes 12 groups and 87 production-decoded replies. Finish this
increment's full regressions/final review/PR before explicit resolution and held-successor choices,
then 90-day resolved cleanup. See the latest verification handoff. Account writes,
representation/external/native acceptance and production/release gates stay open.

30 October recovery increment: local migration 023 adds version-checked explicit
single-group replacement/discard, transitive held-successor keep/discard choices,
immutable original candidates/bases and negotiated snapshot/pull closure facts.
PR19's final timeline closes its older pending notes above. The current task's
review/verification is recorded in the [latest handoff](verification/phase-3.md).
Next: bounded 90-day resolved-content cleanup with permanent identity/retry
proof; compound create/copy repair and native recovery/export UX remain account
activation gates. Scheduling/measurement, representation/external/native gates
and Phase 4 remain open. No account write guard or production/release change.
31 October independent review identified a retained-resolution response carrying
an old server epoch after snapshot refresh. Forward migration 024 corrects the
reply while preserving the original decision; real rollback-only epoch tests
and production Dart correlation cover it. The earlier 23 migrations remain
unchanged. See PR20's final timeline for corrected-head review and merge evidence.

31 October resolved-content increment: forward migration 025 and a guarded local
runner policy implement bounded 90-day candidate/decision payload compaction.
Permanent hashes, content-free closures and dependency links preserve retries
and exact held previews; unresolved originals and frozen captures survive.
PR20 is complete at `ec64ac7d7d6e67bc7afe7db2b1a9ef2435b654e1`; its final timeline
supersedes earlier pending notes. See current verification for this increment's
actual tests/review/merge status. Next: compound create/copy-as-new recovery and
native recovery/export, followed by account staging/projection under the delivery
plan. Automatic scheduling/capacity, representation/external/native gates and
Phase 4 remain open. Account writes stay disabled; no production/release action.

3 November compound recovery increment: migration 026 and provider-free recovery
v2 codecs support complete task/tag/milestone/view create repair at an absent
original identity, or copy to a distinct unoccupied UUID. Exact all-group and held
previews, atomic rollback and immutable mappings preserve originals and retry
proofs through retention. PR21 is complete at
`ff4116ff7a26de1c12fd39ff4ecee1c0facf406b`; its final timeline supersedes prior pending
notes. See current verification for this task's tests/review/merge. Next native
increment is 3.2 retained-data account SQLite storage and staging/projection
foundations; native auth, recovery/export UI and full worker/lifecycle follow.
Representation parity, scheduling/capacity, external/native gates and Phase 4
remain open. Account writes stay disabled; no production/release action.

4 November 3.2 increment (before Phase 4): SQLite v2 retains all guest v1 data and
adds account identity/original archives, per-field receipt outcomes, resumable
snapshot staging/atomic installation and a typed accepted/proposal read model.
See [storage contract](architecture/account-local-storage-v2.md) and current
verification. Next bounded work: incremental pull transactions and native
shadow/pending projection/command foundations. Auth/secure persistence, adoption,
recovery/export UI and worker/lifecycle remain unfinished. Account writes stay
disabled; all representation/external/native gates and Phase 4 remain open.

6 November bounded 3.2 increment: atomic negotiated incremental pages update
accepted records, retained proofs/archives and cursor together; pending-safe
effective values keep original bases, receipt lag, conflicts and closures distinct.
Exact parent visibility is derived without UUID aliasing. PR23 merged at
`1fd12bfe1e7a4be6f80e8067028bb39b6aba25e5`; its final timeline closes prior pending
notes. See the current verification handoff for this increment's evidence.
Next: account-aware command transactions and complete create/restore/dependency
projection, with native auth/secure persistence feasibility in parallel planning;
native read-model integration, recovery/export, adoption and worker/lifecycle follow.
Both SQLite snapshots and all 26 backend migrations stay unchanged. Account app
writes, representation/external/native acceptance and Phase 4 remain gated.

9 November bounded 3.2 increment: SQLite v3 adds account local intent history
and reminder-dirty tables while preserving v1/v2 data/snapshots and all 26 backend
migrations. Task create/edit/status/delete and milestone create/edit/delete now
commit explicit original bases, identity/sequence, history and dirty intent
together. Whole creates and exact dependencies project without implicit rebasing;
receipts bridge pull lag. PR24 merged at `2cf59e9c2416858799d5c9a2375f1988a8d59f1e`.
See the latest verification/PR timeline for this increment's checks and merge.
Next bounded 3.2 work: remaining account commands (ordering, tags/memberships,
views/preferences and exact-deletion restore), bulk/undo and their dependency
projection. Keep native OAuth/secure-storage feasibility on the plan before app
activation; native materialization, recovery/export, adoption and worker/lifecycle
remain unfinished. Representation, external/native acceptance and Phase 4 stay
open. No production changes or releases are authorized.

16 November bounded 3.2 ordering increment: account milestone reorders now use
the atomic intent/envelope/history/dirty transaction with exact task/child-create
dependencies, causal reorder chains and pending-safe visible order. Deleted
children filter out and independent additions append by UUID without rewriting
original order candidates. SQLite v3, retained snapshots and all 26 backend
migrations remain unchanged. PR25 merged at
`9efc6f82add2c428a3e17c31d7910d9a52bd650e`; its final timeline closes prior pending
notes. See the current verification handoff and this increment's PR timeline.
Next bounded command increment: tags and task/tag memberships, then
views/preferences, exact-deletion restore and bulk/undo. Native OAuth/secure
persistence feasibility, materialization, recovery/export, adoption and
worker/lifecycle remain unfinished. App activation, representation/native gates
and Phase 4 stay open; production changes and releases remain unauthorized.

19 November tags/memberships increment: the local account command
surface now covers tag create/edit/delete and exact task/tag add/remove, with
atomic history/dirty intent, causal normalized-name collision checks and parent
dependency projection. No schema/migration change or app activation. Five real SQLite-to-PostgreSQL scenarios passed with 38 local commands across
21 pull pages. See [verification](verification/phase-3.md) and [PR27](https://github.com/ipar569/DoUrStuff/pull/27)
for final review and delivery. Next bounded increment: views/preferences, followed
by exact-deletion restore and bulk/undo. Existing native,
OAuth/secure persistence, materialization, recovery/export, adoption and
worker/lifecycle gates stay open. Production changes/releases remain unauthorized.

19 November account saved views and shared preferences. The local command
transaction now supports view creation, independent name and whole-query edits,
deletion and default selection or clearing. SQLite projection follows exact
view dependencies and preserves the causal effect of deleting the selected
view. See the [Phase 3 verification handoff](verification/phase-3.md).
The next bounded Phase 3.2 increment is exact-deletion task restore, followed
by bulk/undo. Account activation and native acceptance remain open.

21 November account task restore. SQLite commits the original deletion UUID
and revision and projects task, child, membership and order visibility. The
next bounded Phase 3.2 increment is bulk/undo with immutable per-task targets,
transactional intent and PostgreSQL recovery verification. Account activation
and native gates remain open. See the [verification handoff](verification/phase-3.md).

21 November account bulk/undo. SQLite now commits the selected tasks' status
or deletion intents together and binds undo to each winning operation. Real
PostgreSQL verification covers partial success, competing status changes and
replacement tombstones. Next Phase 3.2 work is the Android/Windows GitHub PKCE
and secure session/verifier storage feasibility check before activation. Native
materialization, recovery/export, adoption, worker and installed acceptance
remain open. See the [verification handoff](verification/phase-3.md).

22 November native GitHub PKCE feasibility. The published SDK needs separate
session and verifier storage hooks. A two-process Windows probe recovered the
verifier through DPAPI. Next, prototype a sign-in attempt bound to profile
generation, callback validation and owner-checked session persistence behind
the disabled account path. Resolve Windows vault failure isolation and the
candidate plugin's C++ ATL build prerequisite. Test Android Keystore recovery
before activation. The installed callback and live
GitHub tests remain open. See the [feasibility handoff](verification/phase-3.md#handoff--native-github-pkce-feasibility-22-november-2026).

22 November bounded sign-in coordinator. The disabled account path now has
a durable PKCE attempt, one-time callback claim and owner-checked refresh
credential commit. Sign-out retains pending SQLite edits. Next, implement
native record protection and test Windows per-owner failure isolation and
Android Keystore recovery, followed by installed callback routing and a live
development GitHub exchange. Account activation and installed-native
acceptance remain open. See the [coordinator handoff](verification/phase-3.md#handoff--bounded-sign-in-coordinator-22-november-2026).

24 November native credential protection. The disabled sign-in path can seal
individual journal records with Windows current-user DPAPI or Android Keystore.
The native probe exercises interrupted writes, owner-bound ciphertext and
retention of exact pending edits after lock and missing-key restore. Next,
verify development redirects and installed Android/Windows callback delivery.
Account activation, physical/OEM and packaged Windows acceptance, workers and
two-device gates remain open. See the [native record handoff](verification/phase-3.md#handoff--native-credential-records-24-november-2026).

27 November callback checks. Local Supabase Auth rejected GitHub authorization
before redirect. Android could not resolve the probe URI cold or warm. Windows
had no probe protocol association and a second direct launch started a second
Flutter engine. Resume with an authorized development OAuth app and synthetic
identity to verify the exact returned `attempt`, then complete native routing
and single-instance forwarding. Installed-native and account activation gates
remain open. See the [callback handoff](verification/phase-3.md#handoff--native-callback-routing-27-november-2026).

30 November development receivers. The Windows cold browser exchange
committed with one exact attempt and ignored replay. A disposable Windows
receiver forwarded warm callbacks to its original engine and handled the
local Auth denial. The installed API 30 probe received cold and warm Android
intents with their original URI spelling. Next, integrate the development
receivers, exercise Windows startup and forwarding failures, and verify
the Android browser exchange. Account activation remains pending.
See the [development callback handoff](verification/phase-3.md#handoff--development-callback-delivery-30-november-2026).

3 December. The separate development target now builds on Windows and Android.
Windows startup delivery, recovery after a failed forward, and warm delivery
passed. The Android receiver opened Chrome with a protected pending verifier.
Complete the synthetic browser exchanges on warm Windows and Android and
verify replay and sign-out in each journal before proceeding to activation.
See the [receiver handoff](verification/phase-3.md#handoff--maintained-development-receivers-3-december-2026).

20 December. The maintained Windows receiver passed the warm browser
exchange, replay and sign-out checks. A subsequent unmatched callback was
ignored and the new attempt expired. Android reached Chrome on fresh API 30
userdata. Finish the Android exchange before profile activation work.
See the [browser checks](verification/phase-3.md#handoff--phase-32-browser-checks-20-december-2026).

20 December follow-up. The dormant Phase 3.2 profile manager binds a fresh
authentication result to a backend and owner, rejects stale handles, and
retains offline edits through sign-out and account switches. The guest app
remains unchanged. A Windows DPAPI probe covers cancellation and reopening
across processes. Next, verify live Android sign-in on a secure physical
test device and exercise the lifecycle with Android Keystore.
See the [profile handoff](verification/phase-3.md#handoff--phase-32-profile-isolation-20-december-2026).

Required before the profile manager is activated (21 December review of
PR 38):

Done on 23 December ([evidence](verification/phase-3.md)): atomic creation
of a new account file, `begin` reporting its own error, closing that never
fails a sign-out or sign-in that already happened, refusal after `close`,
and tests for a newer-schema file and an empty `account_state`.

Done on 27 December with B1 ([evidence](verification/phase-3.md)), by the
user's decisions that day: a cold start opens the kept session's account
without the Auth server, after opening its sealed token locally, and its
worker renews the session before syncing; sign-out also asks the Auth
server to end that session (local scope) without waiting, renewing once
in memory first when no usable access token is held (offline, nothing can
end it); `tool/local_auth_page.py` serves a page at local Auth's
site URL. The items as they stood:

- Decide whether an offline cold start may open the account profile. It
  cannot today, because opening needs a completed refresh. Since
  21 December a refresh the Auth server did not answer keeps the stored
  token, so the attempt can be repeated; a refused one still destroys it.
- From the S1 run (22 December): when an attempt expires while the user is
  on GitHub, local Auth reports its OAuth state as expired and sends the
  browser to its site URL, `http://127.0.0.1:3000`, which nothing serves.
  The app's notice now changes when its own attempt runs out (23 December).
  Still open: a page the browser can show. The site URL is set in
  `supabase/config.toml`, but the running Auth container keeps the value
  it was created with, and `tool/local_backend.py` only restarts existing
  containers, so changing it means recreating the stack (see
  `supabase/README.md`). Pointing it at the app's redirect would hand
  such errors back to the app; serving a page on that port is the
  alternative.
- Decide whether sign-out also revokes the session on the server. Today it
  is local only, so the refresh token stays valid until it expires. The
  design requires only that sign-out never waits for the Auth server;
  revocation is not built.

Still open, not blocking:

- From the Windows S1 run (22 December): four user reports of an add or a
  sign-out doing nothing on the account profile. Not reproduced on
  23 December with a person at the keyboard; that day's first attempt was
  made in another DoUrStuff window and also left no trace, one possible
  explanation. Debug builds now write a failure's type and place (never
  its text) for the quick add, the task and name editors, task changes,
  the task list and sign-in steps, each sign-in step's progress, and a
  quick add ignored while an earlier save runs. On watch until the cause
  is known or it does not recur; since 27 December 2026 (the user's
  decision) it no longer blocks activation: relaxed, not resolved.

23 December expired sign-in notice. A sign-in waiting for the browser
whose ten minutes run out now says it took too long, checked just after
the ten minutes, when the app is shown and when an unused callback
arrives. Local Auth's error page for an expired OAuth state is still
unserved.

23 December activation fixes. A new account file is created under a
staging name and renamed once its identity is written, behind a lock file;
`begin` reports the coordinator's own `StateError`; closing the old profile
runs every step and passes failures to `onCloseFailure` instead of the
sign-out or sign-in that caused it; calls after `close` throw a
`StateError`. New tests cover these and a newer-schema file and an empty
`account_state` on the account path.

22 December S1. On the Android 11 emulator the real GitHub page signed in
through the app against the local stack, uploaded a task without the guest
task, signed out, and ignored a replayed callback captured from a second
sign-in. The synthetic profile probe passed `profile-seed` and
`profile-reopen` with Android Keystore. GitHub's passkey page does not work
in the emulator's Chrome 83; its authenticator-code page does. See the
[S1 handoff](verification/phase-3.md#handoff--s1-github-sign-in-on-the-android-emulator-22-december-2026).

22 December S1 on Windows. With the VS C++ ATL component installed, a debug
build signed in from the app with the real GitHub page, uploaded, reopened
the account after a cold restart, kept an offline add through sign-out
and uploaded it after the next sign-in. A denial delivered through the
Windows handler cancelled a pending sign-in; stale and replayed callbacks
were ignored without a token request. Four user reports of an add or a
sign-out doing nothing were not reproduced. See the [Windows handoff](verification/phase-3.md#handoff--s1-in-app-sign-in-on-windows-22-december-2026).

23 December S1 and S2. With a person at the keyboard under `flutter run`,
Windows added online, reopened after a cold restart, kept an offline add
through sign-out and uploaded it after the next sign-in; the earlier
reports did not recur. Debug builds now write failure types and sign-in
step progress. The emulator and Windows, signed in through the app to one
account, converged both ways, and Android kept an unsent edit through an
offline sign-out. The user ended the remaining Android in-app checks as
not worth the time. See the [current handoff](verification/phase-3.md).

27 December B1. By the user's decisions that day, a start without a
connection opens the kept account (`AccountProfiles.resume` opens the
sealed token locally and sends nothing; the worker renews before syncing),
and sign-out asks local Auth to end the session without waiting: with the
access token held in memory, or after one renewal in memory when none is
usable. A page for local Auth's browser errors is served by
`tool/local_auth_page.py`. The real-stack check confirmed the resume sends
no refresh, both revocation paths leave a refresh token the server
refuses, and the other installation keeps syncing. Offline, a sign-out
cannot end the server session and the stack sets no session limit: B5's
runbook should decide `timebox`/`inactivity_timeout` for the hosted
project. Closes 3.2 and 3.3 locally; physical devices
are in B5. See the [current handoff](verification/phase-3.md).

## Phase 4: recurrence, calendar and reminders

Bounded deterministic generation/history; immutable future segments and offline
series conflicts; month/agenda; DST/month-end fixtures; OS adapters, permissions,
snooze and reconciliation; closed/reboot/force-stop installed-device evidence.

## Phase 5: backup, hardening and releases

Versioned export/import validation, mapping/preview/safe replace; migration and
crash recovery; accessibility; signed APK/MSIX and upgrade evidence; protected
signing and optional store jobs with real credentials; screenshots and docs.

Deferred: iOS/macOS/Linux verification, light theme, other auth providers,
optional encryption/E2EE ADR and OS-permitted background improvements. No
sharing, attachments, AI or calendar time-block scheduling in v1.
