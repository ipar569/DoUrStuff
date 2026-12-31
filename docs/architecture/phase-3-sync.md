# Phase 3 architecture: optional accounts and sync

Status: planned architecture, 9 October 2026. Accounts, transport and backend
components below are not implemented. The existing guest app supplies the
SQLite command/query foundation. See the [delivery plan](../proposals/2026-10-09-phase-3-plan.md)
for milestones and [verification tracker](../verification/phase-3.md) for evidence.

12–13 October update: [protocol v2 foundations](account-protocol-v2.md) and an
executable causal-chain fixture now exist. The integration components in these
diagrams remain planned; no client auth or replication adapter is enabled.
16 October: the local backend now has private account/device/log storage and
tested registration/pull RPCs. Apply, receipts, snapshots and recovery remain
unfinished; the complete paths below are still acceptance targets.
17 October: atomic apply for existing-task title/priority edits now has real
HTTP/PostgreSQL evidence for receipts, held/conflict candidates and contiguous
progress. Other commands, snapshots, resolution and all client integration remain
unfinished. The diagrams describe the complete target, not current app behavior.

18 October: the server also supports core task creation and atomic status/time
changes, with private durable history. Full draft creation, other commands,
history transport and all client paths in these diagrams remain unfinished.

19 October: optional description/estimate creation and independent edits also
have real server tests. The domain description limit exceeds the current wire
byte cap; representation parity remains an account-activation gate. No native
account storage, authentication or replication component is enabled.
(Superseded by B2 on 28 December 2026: account descriptions are capped at
8,000 UTF-16 units on both sides, which replaces the parity gate; see
[full replication](#full-replication-b2).)

20 October adds atomic due creation/edits, preserving none/date/timed tuples,
original bases, completion history and same-group conflicts. Cross-runtime
timezone compatibility outside the recorded fixtures remains an activation
gate. 22 October adds task deletion with retained content and original deletion
identity; late edits remain recoverable. The next 22 October slice adds exact
deletion restore with a 720-hour cutoff checked after the account lock. Parent/
child relationships, physical content purging and the remaining diagram paths
are pending.

23 October adds server milestone creation with immutable task parents, exact
causal dependencies and atomic held/recovery behavior. A private visibility
helper combines task and milestone existence; client projection in the diagrams
is still planned. Milestone editing/deletion/order and the other entities remain
open. No native account path is enabled.

The next 23 October server increment adds independent milestone title/completion
edits and durable deletion. Held create successors retain their causal bases even
without a canonical child row; parent restore preserves independent child deletes.
Ordering and the complete client replication/projection paths below remain planned.

24 October adds atomic task milestone ordering. Concurrent reorders retain whole
list candidates; independent additions append by ID and deleted children are
filtered without mutating accepted order. Shared SQL/Dart projection fixtures
specify this policy, but the complete native paths below remain planned.

## Component overview

The next 24 October increment pins native Dart/PostgreSQL tag-name normalization
and exact atomic name validation. It enables no server tag commands or client
account path; collision retention and memberships remain planned.

25 October adds server tag creation/edit/deletion. Normalized-name collisions
retain original UUID candidates, causal successors remain held, and deletion
retains durable identity. Memberships and the native paths below remain planned.

The next 25 October server increment adds exact task/tag memberships with
independent add/remove bases, parent dependencies and tombstone suppression.
No native account worker/projection is enabled by that increment.

The expanded client represents either Android or Windows. Each device has its
own SQLite files, outbox, credentials and worker. Both devices synchronize
through the account backend; they do not write directly to one another.

```mermaid
flowchart TB
  subgraph CLIENT["Android or Windows device"]
    UI["Flutter UI<br/>Tasks, account status, conflict recovery"]
    CMD["Domain commands / repository<br/>Validation and field patches"]
    DB[("Active profile SQLite<br/>Visible tasks, history, outbox<br/>Shadow, conflicts, checkpoint")]
    WORKER["Sync coordinator<br/>One worker per active profile<br/>Retry, catch-up, snapshot recovery"]
    PORT["SyncTransport port<br/>Supabase adapter"]
    SESSION["Profile and session manager<br/>Account identity + generation"]
    AUTHCLIENT["Auth adapter<br/>System browser + PKCE"]
    SECURE[("Platform secure storage<br/>Account-scoped credentials")]
    GUEST[("Separate guest SQLite")]
    ADOPT["Explicit adoption<br/>Preview + resumable mapping"]

    UI -->|"local mutations"| CMD
    CMD -->|"atomic commit"| DB
    DB -->|"SQLite query streams"| UI
    DB -->|"durable pending operations"| WORKER
    WORKER -->|"atomic remote apply + cursor"| DB
    WORKER <-->|"versioned requests / results"| PORT
    SESSION -->|"activate profile / stop stale work"| WORKER
    SESSION -->|"verify identity and open file"| DB
    SESSION <--> AUTHCLIENT
    AUTHCLIENT <--> SECURE
    AUTHCLIENT -->|"active account authorization"| PORT
    GUEST -->|"read only after consent"| ADOPT
    ADOPT -->|"new account commands"| CMD
  end

  subgraph CLOUD["Optional Supabase backend"]
    AUTH["Supabase Auth<br/>Google or GitHub OAuth"]
    RPC["Authenticated protocol RPCs<br/>Apply, pull, snapshots, resolve<br/>Owner checks + restricted grants"]
    PG[("PostgreSQL with RLS<br/>Canonical entities + field revisions<br/>Change log, receipts, tombstones<br/>Conflicts, snapshots, device watermarks")]
    HINT["Realtime<br/>Account revision hints only"]
    DELETE["Account deletion service<br/>Recent auth + resumable cleanup"]

    AUTH -->|"authenticated identity"| RPC
    RPC -->|"account lock + atomic commit"| PG
    PG -.->|"committed revision"| HINT
    DELETE -->|"revoke access and delete owned data"| PG
    DELETE -->|"delete auth account"| AUTH
  end

  AUTHCLIENT <-->|"sign-in / refresh"| AUTH
  PORT <-->|"HTTPS outside SQLite transactions"| RPC
  HINT -.->|"wake up and pull"| WORKER
  AUTHCLIENT -->|"explicit confirmed deletion"| DELETE

  OTHER["Second device<br/>Same client architecture<br/>Independent local SQLite + outbox"]
  OTHER <-->|"authenticated sync protocol"| RPC
  HINT -.->|"wake up and pull"| OTHER
```

Solid arrows carry commands, data or lifecycle control. Dotted arrows are
notification hints; they never replace the durable change log. The diagram
expands an account-active session. Guest mode uses the same local command/query
path against the guest file, with transport disabled. Other accounts have
separate inactive files, omitted here for readability.

## One edit travelling between devices

The UI reports Saved after the first local commit. Server acknowledgement and
download progress are separate; pending operations prevent a Synced claim.

```mermaid
sequenceDiagram
  autonumber
  participant UA as Device A UI
  participant LA as Device A SQLite
  participant WA as Device A worker
  participant S as Backend RPC / PostgreSQL
  participant WB as Device B worker
  participant LB as Device B SQLite
  participant UB as Device B UI

  UA->>LA: Validated command through repository
  Note over LA: One transaction: entity + history<br/>outbox sequence + reminder-dirty intent
  LA-->>UA: Committed query update: Saved
  LA-->>WA: Pending operation available
  WA->>S: Apply immutable operation with original bases
  Note over S: Lock account row; validate identity and sequence<br/>Commit fields, conflicts, revision, log and receipt together
  S-->>WA: Durable result / acknowledgement
  WA->>LA: Commit result and pending-state update
  S-->>WB: Optional realtime revision hint
  Note over WB: Also catch up on launch, resume and reconnect<br/>Foreground polling covers missed hints
  WB->>S: Pull complete revision groups after cursor
  S-->>WB: Committed changes and cursor
  WB->>LB: Apply shadow, replay pending edits, advance cursor
  Note over LB: One local transaction; original edit bases retained
  LB-->>UB: SQLite query stream updates visible tasks
```

A lost server response leaves the same operation retryable. Receipts and durable
device sequence watermarks prevent applying it twice. A same-field conflict
retains base/local/server alternatives for recovery; unrelated fields can merge.
Deletion dominates visibility without silently discarding concurrent edits.
Conflict resolution follows the same local command/outbox path and checks the
current field versions again.

## Transport adapter

`SupabaseSyncTransport` (`lib/data/sync`) implements the domain port
`AccountSyncTransport`. It is the only code that knows the provider's URL
layout and headers. It posts `{"request": …}` to
`<backend>/rest/v1/rpc/sync_<name>` with the project's public client key and
the caller's access token, and returns the protocol's reply types. It keeps
no state, stores nothing and logs nothing.

| Outcome | Reply |
| --- | --- |
| HTTP 200 with a protocol reply | That reply, success or failure, decoded by the shared codecs |
| No access token, one that cannot be a header value, or a token source that throws | `authenticationRequired`; nothing is sent |
| Token source does not answer within the timeout | `unavailable`; nothing is sent |
| HTTP 401 or 403 | `authenticationRequired` |
| HTTP 429 | `rateLimited`, with `Retry-After` in seconds when given (at most one day) |
| Timeout, connection failure, HTTP 404, 408, 409 or 5xx, body cut short or over 4 MiB | `unavailable`: the request may have committed, so the same payload is retried |
| Any other status, a redirect, or JSON that is not this protocol | `unsupportedProtocol`: repeating the request cannot help |

HTTP 404 and 409 count as passing states because PostgREST answers 404 while
a function is missing from its schema cache just after a deployment, and 409
for a row conflict. A client that is really too old is told so by the server
in a 200 reply. The timeout (20 seconds by default) covers the wait for the
token and then the whole exchange; when it passes, the request is aborted
and its connection dropped.

Redirects are never followed and environment proxies are not used, so the
token only reaches the configured host. The backend must be `https`, or
`http` on the loopback interface for the local test stack. An error body is
never interpreted. A request that cannot be encoded throws before anything
is sent. The first resolution contract (`resolveConflict`) has no server
function and is answered locally as `unsupportedProtocol`.

The Android emulator reaches the local stack through `adb reverse`, not its
`10.0.2.2` host alias: plain `http` stays limited to loopback.

Only the [development preview](#account-read-model-and-development-preview)
constructs the adapter in the app. The access token comes from the
[signed-in session](#sync-from-a-signed-in-session); the project origin,
client key and server epoch come from the
[build configuration](#build-configuration). Still to come in milestone
3.3: a sign-in entry point in the app.

## Sync worker

`AccountSyncWorker` (`lib/data/sync`) keeps one open `AccountStore` in step
with the server through the `AccountSyncTransport` port. In the app only the
[development preview](#account-read-model-and-development-preview)
constructs it; sign-in does not start one yet.

One pass does, in order:

1. Register the device, once per worker. If the server already holds a
   sequence from this device identity that the file has not reached, the
   file is a restored or copied profile and the pass stops for recovery.
2. If no snapshot is installed, download the first one. Pages are staged in
   SQLite, so a download cut short continues from the next page after a
   restart. A capture that runs out while paging, by the server's word or
   by this device's clock, is begun again once.
3. Upload pending operations, oldest first, without a sequence gap, at most
   32 and under the 1 MiB request bound per call, until none are pending.
4. Download changes from the checkpoint until the server reports no more.

Every network call is made outside a SQLite transaction. Each reply goes to
the store, which validates it and commits it atomically. The worker keeps no
progress of its own, so a pass can stop at any point and the next one
continues from SQLite. An upload whose answer was lost, or that was
committed just before the process died, is sent again unchanged; the server
answers a repeat with the original receipt.

| Outcome of a pass | State | What happens next |
| --- | --- | --- |
| Completed | `idle` | Next pass on `kick`, `resume`, or the poll interval (60 seconds by default) |
| `unavailable`, `rateLimited`, `snapshotExpired` twice | `retrying` | Retry after 2 seconds doubling to 5 minutes, shortened by up to half at random; never sooner than the server's `Retry-After` |
| `authenticationRequired` | `signInRequired` | Nothing until `resume` |
| `serverEpochChanged`, `cursorExpired`, `sequenceGap`, `payloadMismatch`, or recovery found locally | `recoveryRequired` | Nothing until `resume`; pending work is kept and not sent |
| `unsupportedProtocol`, a reply the store refuses, or a local error | `blocked` | Retry after 1 hour, or on `resume`. For a local error the status names its type, never its text |
| `accountDeleted` | `accountDeleted` | Final |
| The profile was opened again or closed | `closed` | Final |

`kick` reports a local save. It starts a pass only when the worker is idle,
so it never shortens a retry delay and never restarts a halted worker.
`resume` is for a new sign-in, regained connectivity or the app returning to
the foreground: it clears the delay and runs a pass now, and if a pass is
already running another follows it whatever that one ends in. `suspend`
cancels the timer; a pass in flight stores the reply it is waiting for and
stops before its next request. `close` waits for a call in flight (up to the
transport's timeout) and stores nothing from it. Status changes are
delivered asynchronously, so a listener may call the worker. The status
carries a state and the server's failure code, never content or error text.

A completed pass can still leave work that no upload can settle: operations
the server consumed without a receipt to show (`reconcile`), or operations
written under an earlier device identity. The worker does not send or alter
them. It reports them as `unreconciled` on the `idle` status so a screen
never shows such a profile as fully synced.

A file without a completed first sync takes no edits: a save fails with
`FirstSyncPending`, which the screens explain. The server keeps three
snapshots per account. With migration 20261230000100 it replaces the oldest,
so a new device waits minutes at most, unless the account is over the size
limit; without it, up to 24 hours ([limits](account-recovery-audit.md)). The
[handoff](../verification/phase-3.md) says which one the hosted project has.

First sync depends on the device clock: a snapshot capture lasts 24 hours by
the server's clock, and a device set more than that ahead treats every
capture as expired. The worker then stays in `retrying` and installs
nothing; it does not correct or work around the clock.

Decisions taken for the points the transport left open:

- A refused session cannot loop: only `resume` leaves `signInRequired`. A
  missing database grant or wrong client key therefore shows as one refusal
  per sign-in, not as repeated requests.
- `unsupportedProtocol` stops the pass and is tried again hourly rather than
  ending sync for good. Local commands are bounded at the same 64 KiB the
  server accepts, so an oversized operation should not reach it. If one
  does, uploads stay blocked behind it, because sequences cannot be
  skipped; setting such an operation aside belongs with recovery.

Recovery, keep mine / keep theirs choices and full command scope arrived
with B2; see [full replication](#full-replication-b2). Not done in the
worker: realtime hints (the re-plan keeps polling only), and a limit on how
long `blocked` or `retrying` may last before the user is told.

Still unchecked from the transport work:

- The server raises "snapshot capacity exceeded" and "replacement not
  accepted" as database errors. They are expected to arrive as HTTP 5xx and
  so as `unavailable`, which would retry without end. The statuses PostgREST
  gives them have not been checked against the local stack.

## Account read model and development preview

`AccountTaskRepository` (`lib/data/local`) implements the same
`TaskRepository` interface the task screen already uses, over one
`AccountStore`. The screen needs no account-specific code.

- **Reads.** `AccountStore.tasks` projects every task the profile knows in
  one read transaction: accepted state with this device's own operations
  laid over it. Only visible tasks are shown. The store marks its tables
  changed inside each write transaction (a local command, an upload
  result, a download, a snapshot install), and the workspace stream reads
  again after the commit. A download therefore reaches the screen without a
  refresh action.
- **Writes.** Each save is one local account command. Only the fields the
  user changed are proposed. The base of each is what the projection showed
  (`AccountProjection.baseOf`): the pending operation of this device that
  supplied the value, that operation's receipt once the server accepted
  it, otherwise the downloaded revision, otherwise absent. If a changed
  field no longer shows what the editor opened with, the save is refused
  and the draft kept, as in the guest editor.
- **Scope.** Since B2, every Phase 2 entity: task fields, tags and task
  tags, milestones and their order, saved views, the default view,
  deletion and undo; since B3 also repeating tasks, reminders and snooze
  ([protocol v3](account-protocol-v3.md)). A task this
  device has only downloaded has no creation time, because the protocol
  does not replicate one; it is shown as the Unix epoch.
- **No task before the first snapshot.** The store refuses a command until
  a snapshot is installed, so a profile that has never reached the server
  shows an empty list and cannot capture.

The development preview (`lib/app/account_preview.dart`) opens an account
profile without a sign-in. A debug build started with all
four of `--dart-define=DOURSTUFF_SYNC_URL`, `DOURSTUFF_SYNC_KEY`,
`DOURSTUFF_SYNC_TOKEN` and `DOURSTUFF_SYNC_EPOCH` opens that account's
profile in place of the guest profile, with a worker over the transport
adapter. Release and profile builds ignore the values.

- The backend must be plain `http` on the loopback interface, so only the
  local test stack qualifies and a real account's token is of no use.
- The account is read from the token's `sub` claim without verifying the
  token. The server verifies it on every call and serves only that
  account. The token is fixed for the run; when it expires the worker
  stops in `signInRequired` and the notice says to restart.
- The file lives under `development-preview/` in the app support
  directory, apart from the `profiles/` roots that sign-in uses.
- A save calls the worker's `kick`. The app being shown calls `resume`,
  being hidden calls `suspend`; regaining focus alone does neither, so it
  cannot cut a retry delay short. The preview polls every 10 seconds.
- A notice above the task list states that this is a preview, what is not
  available, and the worker's state in words. It says "last sync
  completed" only after a completed pass, "paused" while suspended, and
  does not change for background passes that follow a completed one. It
  never shows content, error text or the token.
- Backup, restore and reminders are not offered in the preview.

`python tool/run_account_preview.py start --device <adb serial>` creates a
synthetic account, builds the debug package with the four values, forwards
the backend port with `adb reverse`, installs and launches it. `peer`
acts as a second device and `stop` deletes the account and the session.
With the preview running under `flutter run` on two devices,
`dart run tool/drive_preview_devices.dart <vm-a> <vm-b> <step>` drives
both through their debug VM service URIs: it finds the one
`AccountTaskRepository` and `AccountSyncWorker` in each app and evaluates
calls on them (steps `state`, `commands`, `conflict`, `settle`, `cap`,
`guest`, `copied`, `repeat`). It
prints task lines and sync states, never tokens.

Not done: recovery states other than the conflict list only show a sentence.

## Full replication (B2)

Delivered on branch `claude/b2-full-replication` (PR 62), 28 and 29 December
2026. Checked against local PostgreSQL with two and more clients, and on 29
December in one scripted run of the development preview on the Android 11
emulator and Windows (debug builds, one synthetic account, local stack),
driven by `tool/drive_preview_devices.dart` through each app's debug VM
service ([evidence](../verification/phase-3.md)). Not on a physical device or
a release build.

**Commands.** `AccountTaskRepository` sends every command the task screen
has through the worker: task fields, deletion (one bulk intent) and undo of
a deletion that has synced, tags (create, rename, delete, a task's tags),
milestones (create, edit, delete, order), saved views and the default view.
A child of work the server has not accepted yet, such as a tag on a task
created offline, names the operation that creates it, so the server applies
them in order. Undo needs the deletion's receipt: before that it says
"Undo is available once the deletion has synced." Repeating tasks,
reminders and snooze followed in [B3](#account-features-b3).

**Descriptions.** At most 8,000 UTF-16 units, with no control character
other than tab, line feed and carriage return; NUL and unpaired surrogates
were already refused. Every remaining unit takes at most three bytes of
JSON, so the largest edit (base and new value) stays near 48 KB, under the
64 KiB operation bound. The client (`accountDescriptionProblem`) and the
server (`sync_private.valid_description`, migration
`20261228000100_account_description_cap.sql`) apply the same rule to new
decisions; accepted values are unchanged, and a task whose accepted
description is over the cap can still be edited: only a new or changed
description is checked. The guest limit is unchanged. This replaces the
representation-parity gate.

**Recovery in the worker.**

- An expired cursor downloads a fresh snapshot of the same server epoch,
  once per pass; pending work stays pending.
- A build for a new server epoch registers a new device identity there,
  then installs that epoch's snapshot together with the identity in one
  transaction. A build for the old epoch still stops in `recoveryRequired`
  and its notice says the backend was restored.
- A copied or restored file (the server's high water is past this file,
  another operation holds the same sequence, or a sequence gap) registers
  and takes a new identity. Work it had not delivered is set aside: never
  uploaded, never shown as a current value, never deleted, and listed for
  review.
- Changes an earlier backend acknowledged but a restored one lacks go to
  review rather than being dropped.

**Keep mine / keep theirs.** When the server keeps another device's value
and holds this device's change aside, or work is set aside after a copy,
the task screen says "N changes wait for your choice." with a **Review**
button. Each item shows what it is about, the field, this device's value
and the value kept now.

- *Keep theirs* closes the server's candidate (`discard`) or dismisses
  set-aside work.
- *Keep mine* sends this device's value over the current one (`replace`
  with the current value as base), or re-issues set-aside work against
  today's values and then dismisses it.
- A choice is queued in the local file (schema v4, `account_resolutions`)
  and sent by the worker once earlier work is accepted. Its precondition
  (the downloaded record and every held successor, which stay held) is
  bound when it is sent, and the worker downloads between two choices, so
  choices made together each see what the earlier one changed.
- Its sequence is taken only when it is sent. While its answer is unknown,
  it is sent again exactly, and new edits are refused with "A conflict
  choice is being sent. Try again once it has synced." An answer that says
  the conflict changed or the value is refused ends the choice, gives the
  sequence back and returns the item to the list.
- Only conflicts on this file's own operations are listed. Keep mine is not
  offered where the server needs a new creation (a create or name
  collision) or for an edit to something deleted meanwhile; those can be
  kept theirs.

**Polling.** A completed pass schedules the next one after the poll interval
(30 seconds for a signed-in profile, 10 for the preview, 60 by default). A
local save calls `kick`, the app being shown calls `resume` and being hidden
calls `suspend`. There are no realtime hints.

**Scale.** `test/account_scale_test.dart` captures 10,000 tasks, uploads them,
downloads them on a fresh device and times whole-workspace reads, against
the in-memory fake server. It asserts correctness only and runs as its own
CI step (`--dart-define=MEASURE_SCALE=true`); ordinary `flutter test` skips
it. Measuring it found two costs that grew with the workspace on every save:
no index for one entity's operations or history, and kind filters that
parsed every operation's envelope. Schema v4 adds
`account_operations(entity_key, device_epoch, sequence)` and
`account_command_history(entity_key)`, and kind filters read the short
identity instead. On the development PC (28 December 2026) capturing 10,000
tasks one command each took 122 s (11 ms per save at the start, 14 ms at
10,000; before the fix the run had not finished capturing after 15 minutes),
uploading them 32.5 s, and downloading them on a fresh device 2.5 s; one edit
there took 41 ms. The CI runner (Ubuntu) took 69 s, 20.8 s, 1.6 s and 15 ms
for the same steps. The whole-workspace read still projects every task: 8.1 s
to 11.0 s at 10,000 tasks on the development PC (5.3 s to 7.3 s on CI), and the task screen reads it again after every
change. That is the measured risk the plan named, not a gate; an
incremental read model is the follow-up. Milestone children are still found
by projecting every milestone.

## Account features (B3)

Delivered on branch `claude/b3-account-features`, 29 December 2026
([evidence](../verification/phase-3.md)). Server and wire rules for
repeating tasks, reminders and snooze are in
[protocol v3](account-protocol-v3.md).

**Copying guest tasks.** After sign-in the account offers "Copy tasks from
this device" once per guest profile. Nothing is copied or sent before the
user confirms a dialog that says how many tasks, tags and views would be
copied and what would change. `GuestCopy` (`lib/data/local/guest_copy.dart`)
then writes ordinary account commands into the account file:

- The guest file is only read. Its tasks stay on the device.
- One task is one transaction with its row in `import_journal`, so an
  interrupted copy continues where it stopped. A final row marks it done.
- Tasks keep their guest IDs. One the account already knows, also as
  deleted, is left as it is. Tags with the same normalized name are merged.
- An account description holds 8,000 units. A longer one is cut there and
  ends with a note that says so; the preview counts them. Control
  characters an account refuses are replaced.
- A repeating task's open occurrence starts a new segment in the account.
  Its earlier occurrences become ordinary tasks. A series that no longer
  repeats is copied as ordinary tasks.
- The guest's default view is used only if the account never had one.

**Status.** "Account status" shows the backend, whether sync is working,
when it last completed, how many changes wait on this device, and **Sync
now**.

**Sign-out.** The dialog says how many changes have not been sent. By
default the account's file stays on the device. "Remove the account's tasks
from this device" deletes that profile's folder after the account is
closed; unsent changes are then lost, and the dialog says so. The server
copy is not affected: deleting that is a
[manual procedure](../../supabase/README.md#deleting-an-account-by-hand).

**Reminders** follow the profile on screen. Opening an account withdraws the
guest profile's registrations and plans the account's; sign-out does the
reverse. Device settings such as "reminders on" are shared.

**Backup.** An account can be exported. Restoring into an account is not
offered. Restoring into the guest profile and copying from there works only
for an account that this guest profile was not copied to yet, and never
brings back a task that was deleted in the account.

Not done: sign-in in release builds (R1), deleting an account from the app,
copying back from an account to the guest profile.

## Sync from a signed-in session

Used by the app only through [development sign-in](#development-sign-in).
`AccountProfiles` (`lib/data/local`) can be given
a sync configuration: the server epoch, a function that builds the
transport around an access-token source, and the poll interval. A profile
opened for a verified lease then carries:

- `worker`: an `AccountSyncWorker` over that profile's store. Nothing is
  sent until `resume`.
- `tasks`: the account read model. A saved command calls the worker's
  `kick`.

**Access token.** The Auth server's answer to an exchange or refresh holds
a refresh token and a short-lived access token. The coordinator seals and
stores the refresh token as before. The access token stays in memory,
bound to the lease that the same coordinator verified, and is handed out
until one minute before the lifetime the server stated. It is never
sealed, written or logged, so a new process has a session but no token
until it refreshes.

**Opening at start.** A new process opens the kept session's profile with
`AccountProfiles.resume`, which sends nothing: the coordinator opens the
sealed refresh token with its context (backend, redirect, generation and
owner) and, if that works and the slot is still that active session,
lets the lease open its profile without an access token. The token is not
kept. The first request the worker makes then renews it as below, so
sync waits for the Auth server while the tasks are usable at once. A
token that cannot be opened (a locked or lost key, or a record sealed for
another context) is reported and kept: a key that was only unavailable
may open on the next **Try again**, and signing out clears it;
a slot being refreshed, signed out or replaced is ignored. The user
decided on 27 December 2026 that a start without a connection opens the
account; before that, opening needed a completed refresh.

**Renewal.** The transport asks for the token before every call. When
none is left, the profile manager refreshes through the coordinator. A
refresh token works once, so there is one refresh at a time for a lease:
further token requests and a caller's own `AccountProfiles.refresh` wait
for the one in flight and get its result. `close` waits for it too.

**Bound.** Every Auth request has a bound, 30 seconds by default
(`SignInCoordinator.defaultAuthTimeout`). A refresh that takes longer is
answered as unanswered, but the request is not abandoned: the slot stays
claimed until the Auth server answers, and no second refresh is sent
meanwhile (it would present a token the server may be rotating). A late
answer is stored as usual; a late "no answer" puts the sealed record
back. Closing the coordinator meanwhile also puts it back, and so does a
cap of ten times the bound (5 minutes), since the provider request itself
has no timeout and a stalled connection may never fail: that answer is
lost, and if the server did rotate, the next refresh is refused. A refresh
writes the slot only while the claim is still its own, so one that settles
after the cap cannot overwrite a newer refresh. Meanwhile
the worker reports `retrying`, not `signInRequired`. An
exchange that takes longer fails like a refused one, since its code works
once. Preparing a sign-in that takes longer fails. So `close`, which
waits for a refresh in flight, waits at most that long.

| Refresh outcome | Session | Worker |
| --- | --- | --- |
| New tokens | Stored token replaced | Continues |
| No answer: unreachable, timed out, a 5xx reply or HTTP 429 (`SignInUnavailable`) | Unchanged: the same sealed record is put back | `retrying`, with backoff |
| Any other error from the Auth server, taken as a refusal | Stored token gone; the open profile stays usable offline until sign-out | `signInRequired` |
| An answer that is not a usable session: another owner or backend, no refresh or access token, or a lifetime of a minute or less | Session ended; the profile is closed, its file kept | Closed |
| The stored token cannot be opened, or the new one cannot be sealed | Session ended; the profile is closed, its file kept | Closed |
| The session was signed out or replaced meanwhile | Whatever replaced it | `signInRequired`, then closed with the profile |

If the server rotated the token and only its answer was lost, the next
refresh presents a spent token and is refused, which ends in sign-in. A
process that dies during a refresh loses the stored token, as before:
it is removed when the refresh starts so that it cannot be replayed.

**Refused early.** If the server refuses a token the device still holds
as good (a wrong device clock, a session revoked elsewhere), the profile
forgets it, renews once and resumes. A second refusal stays in
`signInRequired` until the user acts.

**Sign-out on the server.** Sign-out clears the slot first. Then it asks
the Auth server to end that session (`POST /auth/v1/logout` with local
scope, so the account's other devices stay signed in): with the access
token the coordinator holds for it while that has time left, otherwise by
renewing the cleared refresh token once, in memory only, and revoking with
the answer. A renewal already in flight at sign-out is revoked when it is
answered, and so is any session the Auth server issues for a generation
that was signed out, replaced or cancelled meanwhile; not one whose
generation is still in the slot, which may hold the same server session
through a token put back. Nothing waits for any of this, and a failure
changes nothing on the device. Offline, nothing can end it: the local
stack sets no session time limit (`[auth.sessions]` in
`supabase/config.toml`) and rotated refresh tokens do not expire, so the
server keeps such a session until it is revoked, although this device no
longer holds its refresh token. A new sign-in that replaces a session
still good on the server does not revoke it; the menu offers that only
after the server refused the session. Decided by the user on 27 December
2026; before that, sign-out was local only.

**Closing.** Sign-out, a new sign-in and `close` stop the worker and
close the profile's transport, so a call in flight is cut off and its
reply is not stored. A request waiting for a renewal gets no token at
once, so sign-out and a new sign-in never wait for the Auth server; the
renewal finishes on its own and is ignored, because the journal has moved
on. Then further calls on `tasks` are refused, those in flight finish,
the store's generation is revoked and the file is closed. After that
every call on `tasks` fails and the worker sends nothing. A transport
holding connections implements `ClosableSyncTransport`; the Supabase
adapter does.

Each of these steps runs even if an earlier one fails. A failure while
closing never fails the sign-out, sign-in or `close` that caused it: the
journal has already changed by then. It goes to the `onCloseFailure`
callback, which the app's debug builds write to the console as the
error's type and place. After `close`, calls that need the journal throw
a `StateError`, `retainedSession` and `pendingGeneration` read as null,
and a second `close` waits for the first.

**Creating the file.** The first open for an account writes the profile
identity into `tasks.sqlite.new` in the profile's folder, closes it and
only then renames it to `tasks.sqlite`, so an interrupted first open
leaves no file that later opens would reject as unidentified. A lock
file, `tasks.sqlite.create-lock`, keeps two processes from creating it
at once and stays in the folder; a staging file left by an interrupted
attempt is deleted by the next one. A `-wal` or `-journal` log left
without its database is refused, not applied to the new file. An
existing file still has to carry this profile's identity; one with a
matching identity and no account state yet is opened as a new account.

`tasks` does not read the sign-in journal on each call, unlike the
profile's other methods. If another process signs out or starts a new
sign-in, the profile here is closed at the worker's next request or the
next sign-in call in this process. Until then `tasks` still reads and
writes this account's own file; nothing is sent, and no other account's
file or token is involved.

The device clock decides only when to stop handing out a token. The
server's verdict on each request is what counts.

### Build configuration

`SyncBuildConfig` holds the backend a build names: project origin,
publishable key and server epoch, compiled in as `DOURSTUFF_SYNC_URL`,
`DOURSTUFF_SYNC_KEY` and `DOURSTUFF_SYNC_EPOCH`
([how to pass them](../runbooks/setup.md#sync-backend-values)). From it come
the sign-in adapter and the sync configuration the profile manager takes,
so both always address the same backend.

| Values in the build | Result |
| --- | --- |
| None | No backend; guest |
| Some missing | No backend; guest. The problem names the missing ones |
| Origin not `https` (or not `http` on 127.0.0.1), or with a path, query, fragment or user | No backend; guest |
| Key with characters a header cannot carry, a secret key, or a signed key whose role is not `anon` | No backend; guest |
| Epoch not a lowercase UUID | No backend; guest |
| `DOURSTUFF_SIGN_IN` given, and naming a method twice or one the app does not know | No backend; guest |
| All three usable, and `DOURSTUFF_SIGN_IN` usable or absent | A configuration |

The epoch is build configuration because the server refuses device
registration under any other epoch and no client call reveals it. A build
made for a backend that was since restored under a new epoch is refused
at registration; it cannot join the new history by accident. The cost is
that such a restore needs a new build.

`lib/main.dart` reads the configuration at start and reports a problem by
value name only. A build with a configuration offers [sign-in](#development-sign-in); every other
build runs as a guest, apart from the debug-only
[development preview](#account-read-model-and-development-preview). The
preview uses the same three names and is asked for by its fourth value,
the access token: a debug build with the three values and no token starts
as the guest app and offers sign-in.

This replaces one line of the
[accepted design](../proposals/2026-10-03-offline-first-architecture.md),
which expected the example to hold `SYNC_ENABLED`, `SUPABASE_URL` and the
publishable key. There is no enabling switch: the three values together
are the switch. The server epoch was added by the user's decision of 21
December 2026.

<a id="development-sign-in"></a>

### Sign-in in the app

Any build with a usable build configuration offers sign-in (release builds
since B5). One without it is the guest app: no account control, no sign-in
record, no account profile.

| Part | Where | What it does |
| --- | --- | --- |
| `SignInBuild` | `lib/app/account_sign_in.dart` | The redirect address and data folder of debug and release builds |
| `AccountSession` | same file | One step at a time: sign-in, callback, reopen at start, sign-out; resumes and suspends the worker when the app is shown and hidden |
| `AccountMenu` | same file | The account button in the task screen's app bar |
| `DoUrStuffApp` | `lib/app/app.dart` | Shows the guest profile, or the open account profile's tasks with its status line; a new screen per profile |
| Callback | `lib/main.dart`, `android/app/src/main/AndroidManifest.xml`, `windows/runner/main.cpp`, `windows/msix/AppxManifest.xml` | Links reach the session through `app_links`, the cold-start link included |

| Build | Redirect | Folder in the app support directory |
| --- | --- | --- |
| Debug | `app.dourstuff.probe://auth/callback` | `development-sign-in/` |
| Release, profile | `app.dourstuff.dourstuff://auth/callback` | `account-sign-in/<backend>/` |

The folder holds the sign-in record and the account files, apart from the
guest profile and the preview. The two are separate because a record is bound
to its redirect and, on Windows, both builds share the support directory. It is
also bound to its backend, so a release build for another backend starts
signed out; the earlier account's files stay. The
Auth server must allow the redirect with a correlated `attempt`; the local
one allows the debug address only. On Android each build declares only its
own scheme (`signInScheme` in `android/app/build.gradle.kts`).
On Windows a launch whose only argument is that callback goes to the
window already open (the first instance signals readiness through a named
event) and exits. Every other launch shows the window already open and exits,
because a second process would reopen the account's file and so close the
account in the first; if that window is closing, the new process takes its
place. Two installations in different folders do not see each other. The
installed package
declares the release scheme. An unpackaged release build registers itself for
the current user when a sign-in starts (`lib/app/windows_sign_in_link.dart`);
for a debug build it is done by hand, as in the [receiver procedure](../verification/native-callback-routing.md).

The guest profile is read on this device to see whether a
[copy](#account-features-b3) can be offered. It is copied only when the user
asks, and is never changed by that. The
account profile has its own file and starts empty. Sign-out shows the guest profile first, then
closes the account; its file stays. At start a kept session opens the
account at once, with no request to the Auth server (see
[opening at start](#sync-from-a-signed-in-session)); its worker renews the
session before it syncs, and a refused renewal keeps the account open and
asks for sign-in. Only when the kept record cannot be opened does the
guest profile stay, with **Try again** in the account menu. Sign-out also
asks the Auth server to end the session, without waiting.

**Sign in** asks which method to use: Google or GitHub, or those that
`DOURSTUFF_SIGN_IN` names (`SignInMethod`); with one there is no question.
Only the page the browser opens differs. Supabase Auth decides which account
the answer belongs to: methods with the same verified email address open the
same account, and different addresses open different accounts (or are refused
where the project takes no new sign-ups). The method is
not stored, so **Sign in again** asks too.

The credential store needs a screen lock on Android: without one, sign-in
cannot start and says so.

While a sign-in waits for the browser the guest profile says "Finish
signing in with Google in the browser." (or GitHub). A sign-in has ten minutes
(`SignInCoordinator.attemptLifetime`). If the browser step stops without
a callback, the notice changes to say that sign-in took too long or was
replaced (a sign-in started in another window replaces it too). This is
checked just after the ten minutes, when the
app is shown again and when a callback the app does not use arrives; a
late callback for that attempt is not used. The local Auth server's own
errors in the browser, such as an expired OAuth state, go to its site URL,
`http://127.0.0.1:3000`. `python tool/local_auth_page.py` serves a page
there that tells the user to go back to the app and shows only the error
code; `tool/run_development_sign_in.py` maps that port for the emulator.
The site URL itself is unchanged, since changing it means recreating the
Auth container.

## Boundaries that the diagrams preserve

- **Local durability:** network calls never occur inside SQLite transactions.
  Backend/auth failure cannot prevent an already-open profile from local editing.
- **Account isolation:** file metadata, credentials, workers and callbacks are
  scoped to the account. Profile generations reject responses from an old session.
  Signing out retains pending work by default; reopening requires authentication.
- **Guest consent:** adoption copies through stable mappings and new authorized
  commands. Guest history is not uploaded as an account queue. Destination writes
  are atomic, while the manifest handles recovery across the two files.
- **Download recovery:** snapshots use durable staging and checkpoints. Installing
  accepted state preserves pending local edits and their original causal bases.
  Expired cursors or server-epoch changes trigger recovery rather than overwrite.
- **Server authorization:** RPCs derive ownership from authentication; RLS and
  restricted grants prevent cross-account reads and protocol-bypassing writes.
  Privileged deletion credentials stay server-side.
- **Phase boundary:** reminder-dirty intent stays durable, but OS scheduling,
  recurrence and calendar UI remain Phase 4. Dependency sequencing and precise
  wire/schema changes still need the plan's 3.0 contract fixtures.

The [accepted design](../proposals/2026-10-03-offline-first-architecture.md)
sections 5, 8 and 9 define the full policies. These diagrams describe intended
behavior; they do not establish runtime support or close any acceptance gate.
