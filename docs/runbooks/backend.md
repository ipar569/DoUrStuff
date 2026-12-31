# Backend: deployment and recovery

The app works without a backend. This page is what an owner does by hand to
run one; there is no deployment workflow, and each production step needs the
project owner's authorization at that time. The dated notes after it are the
local stack's history.

## Deploy

Needs a Supabase account and an OAuth client at Google, GitHub or both, all
the owner's.
[Costs and limits](costs.md): a free project pauses after a week without use
and has no automatic backups.

1. Create a project. Keep its database password in a password manager.
2. Apply the migrations with the pinned CLI (`.supabase-version`). `link` and
   `push` ask for the password; look at the dry run first.

   ```powershell
   supabase login
   ```

   ```powershell
   supabase link --project-ref <ref>
   ```

   ```powershell
   supabase db push --dry-run
   ```

   ```powershell
   supabase db push
   ```

   Never use `supabase config push`: `config.toml` describes the local stack.
   Never edit an applied migration; fix forward with a new one.
3. Make the OAuth client: [Google](#google-sign-in), or at GitHub under
   Settings, Developer settings, OAuth Apps. The callback URL is
   `https://<ref>.supabase.co/auth/v1/callback` for both.
4. In the project's Auth settings: turn on each of the two with its client
   ID and secret, turn off every other provider (email and password too), and add the redirect URL
   `app.dourstuff.dourstuff://auth/callback?attempt=*`. The app accepts only
   the attempt it started itself. After the owner has signed in once, turn
   off new sign-ups if nobody else should have an account. If only one of
   the two is on, name it in `DOURSTUFF_SIGN_IN`
   ([build values](setup.md#sync-backend-values)); the app cannot tell.
5. Data API settings: `public` is the only exposed schema. Run the security
   advisor; it should report nothing for `sync_private`.
6. Read the server epoch in the SQL editor:

   ```sql
   select server_epoch from sync_private.backend_state;
   ```

7. Put the project URL, the **publishable** key and the epoch in
   `config/local.json` and [build](releases.md#building). The app refuses a
   secret key.

### Google sign-in

Free, and basic sign-in needs no app review. Checked against Google's and
Supabase's pages on 1 January 2027.

1. In the [Google Cloud console](https://console.cloud.google.com/auth/overview)
   make a project and set up the consent screen for **External** users.
   Scopes: `openid`, email and profile only; any other can require a review.
2. Clients, Create client, type **Web application** (the client is the Auth
   server, not the app). Authorized redirect URI:
   `https://<ref>.supabase.co/auth/v1/callback`.
3. Enter the client ID and secret in Supabase, Authentication, Providers,
   Google. The secret goes nowhere else.
4. Audience, **Publish app**, so that any Google account can sign in. Google
   asks for a homepage and a privacy policy for a public app.

Google's page then names `<ref>.supabase.co`, not DoUrStuff: showing the name
needs Google's brand verification, and an address of your own needs a paid
Supabase plan.

Someone who used GitHub before and now chooses Google gets the same account
only if both have the same verified email address. Otherwise a new, empty
account opens, and the first one stays reachable through GitHub. With new
sign-ups turned off, that sign-in is refused instead.

Later migrations: back up first, `db push --dry-run`, `db push`. The server
must have a migration before a build that needs it is installed.

## Back up

Weekly while it is in use, and before each migration:

```powershell
supabase db dump --linked --data-only --use-copy --schema auth,sync_private --file "$HOME\dourstuff-<date>.sql"
```

The file holds task text and sign-in data in the clear: keep it encrypted and
out of the repository. The migrations are the schema's backup. Each device
also keeps all its tasks and can export a [backup file](../architecture/backup-format-v3.md).

## Recover

**Paused project.** Restore it in the dashboard. Nothing else changes: the
devices kept working and send what they saved.

**The database went back in time** (restored from a backup or a dump). The
devices are ahead of it, so it must become a new server incarnation:

1. These steps are for the **same project**: the app keeps one account folder
   per project address. For an emptied database, apply the migrations, then
   load the dump with `psql`, as one transaction:

   ```sql
   begin;
   set local session_replication_role = replica;
   delete from sync_private.backend_state;
   \i 'C:/Users/<you>/dourstuff-<date>.sql'
   update sync_private.backend_state set server_epoch = gen_random_uuid();
   commit;
   ```

   For a restore made by Supabase itself, run only the `update`.
2. Read the new epoch and make new builds with it. A build with the old epoch
   is refused at registration, so it cannot mix the two histories.
3. Install the new build over the old one on each device. It moves to the new
   incarnation by itself and sets work that was sent but is no longer on the
   server aside for review
   ([how](../architecture/phase-3-sync.md#full-replication-b2)).

`tool/rehearse_backend_restore.py` does steps 1 and 2 on every backend change
in CI, in an empty database.

**The project is gone.** A new project has a new address, so work that a
device had not sent stays in the old account folder, which the new build does
not open. First export a backup on **every** device with the old build. Then
deploy a new project (loading a dump as in step 1, if there is one), install
new builds (they start signed out), sign in and restore the backup files into
the account. After loading a dump, choose the backup's version where a task
differs: the default keeps the older one from the dump.

**A leaked key or lost device.** The publishable key is public. For a lost
device, end its sessions in Auth, Users. Rotate the database password or the
Google or GitHub secret where it was made; builds need no change.

**Deleting an account** is described in the
[backend README](../../supabase/README.md#deleting-an-account-by-hand).

## Checks

`.github/workflows/backend.yml` starts a stack from the pinned CLI and runs
every backend suite against real PostgreSQL, Auth and PostgREST for changes
to the server, the protocol or the sync client. The same, on this PC's stack:

```powershell
python tool/run_backend_suites.py --supabase .tools/supabase/supabase.exe --dart .tools/flutter/bin/dart.bat
```

# History of the local stack

28 October retention increment: forward migration 021 adds private operator-only
180-day log/receipt cleanup and compact durable operation identities. The guarded
local runner is documented in [supabase/README](../../supabase/README.md). It has
no remote option and installs no recurring job. All twenty earlier migrations
remain unchanged. Production execution, global scheduling and native accounts
remain outside this increment; see the latest verification handoff for evidence.

28 October: migration 020 adds versioned retained status-history transport to
the existing pull/snapshot RPCs without changing v2 command identities or legacy
download shapes. Explicit `history_version: 1` is required; all twenty migrations
are retained. See the protocol contract and current verification handoff for
evidence. Native account writes and retention scheduling remain disabled.

27 October update: local migration 019 supplies consistent snapshot begin/page
RPCs in addition to the seventeen current v2 command handlers. All eighteen prior
migrations are preserved. This remains a local, guest-gated implementation;
history transport, retention scheduling, explicit resolution and native recovery
are unfinished. Use the [current audit](../architecture/account-recovery-audit.md)
and latest verification handoff rather than the dated summaries below.

Local configuration prepared; reviewed 25 October 2026. The local
`supabase/config.toml` was initialized with pinned CLI 2.120.0 and reviewed.
There is no remote project, client authentication adapter or deployment workflow.
A real local stack now runs with sixteen migrations and tested registration/pull
RPCs plus ownership isolation. Atomic apply handles core task creation and
title/priority/status/description/estimate/due edits, with receipts, recovery candidates, status history
and durable sequence progress.
Task/tag membership add/remove is also supported through the existing apply RPC.
Other commands and the remaining replication protocol are unfinished.
The guest app ignores sync configuration.

22 October adds `20261021223308_task_delete.sql`. Run the new deletion harness
in `supabase/README.md` and all five preceding suites sequentially. Deletion
sets visibility false while retaining canonical content, late-edit candidates,
the winning deletion identity and a private append-only ledger. It does not
implement restore, content expiry or child visibility. The pre-apply dump is
`.tools/backend-before-task-delete.sql` (not a restore rehearsal); the candidate
first passed rollback-only retained-data upgrade and real-owner RPC checks.
Prior applied migrations remain unchanged. Supabase function-security guidance
and its changelog were rechecked; no provider or CLI upgrade was made.

The subsequent `20261022043755_task_restore.sql` adds exact-deletion restore
within 720 elapsed hours while core content is retained. Run all seven suites
in `supabase/README.md` sequentially. The immutable restoration ledger and fixed
search-path window helper are private with restricted grants and forced ledger
RLS. The cutoff uses `clock_timestamp()` after the account lock, so time spent
waiting cannot extend the recovery window. `.tools/backend-before-task-restore.sql`
is the pre-apply dump, not restore evidence. Empty/retained-data upgrade and a
real-owner restore/ledger smoke check passed in rollback-only transactions
before local application. Prior migrations remain unchanged. No content purge,
child visibility, account UI or native acceptance is implied.

23 October adds `20261022204009_milestone_create.sql`, generated by pinned
CLI `migration new milestone_create`. Run all eight suites in `supabase/README.md`
sequentially. Milestone creation requires title, nullable completion, existence
and an immutable same-owner task parent. Exact parent receipt dependencies can
hold/recover the complete child while later sequences proceed. The private
visibility helper combines parent/child existence without rewriting child state.
The original creation envelope survives receipt expiry in private forced-RLS
storage. No raw API access or update/delete grant was added.

Docker was initially stopped on 23 October (missing Linux-engine named pipe).
Starting the installed Desktop runtime and then `python tool/local_backend.py --start`
restored the existing nine pinned services and local-only bindings.
Volumes and stopped backup containers were preserved. Before applying 011,
the candidate passed rollback-only initialization/retained-data upgrade and a
real-owner parent/child RPC smoke check. Separate ignored pre-apply dumps are
`.tools/backend-before-milestone-create-schema.sql` and
`.tools/backend-before-milestone-create-data.sql`; neither is a restore rehearsal.
All eleven local migration IDs matched and advisors reported no issues.

The next 23 October migration, `20261023083413_milestone_edit_delete.sql`, adds
milestone title/completion edits and deletion. Run all nine backend suites in
`supabase/README.md` sequentially. Only milestone fields/deletion-ID columns gain
update permission; owner, parent and creation payload stay immutable. The new
forced-RLS deletion ledger has only select/insert permission. Existing function
owners, search paths and public API grants are retained.

The candidate passed rollback-only empty/retained-data migration checks and a
real-owner edit/delete RPC on a preexisting milestone. Local schema/data dumps
are `.tools/backend-before-milestone-commands-schema.sql` and
`.tools/backend-before-milestone-commands-data.sql`, not restore evidence.
Use the guarded existing-stack startup; preserve volumes and stopped backups.

## Atomic milestone ordering — 24 October 2026

Forward migration `20261023191045_milestone_order.sql` adds a separately validated
atomic order command and private ownership-scoped dependency/projection helpers.
Run all ten suites from `supabase/README.md` sequentially. The helpers use fixed
search paths, invoker permissions and explicit execute grants to `dourstuff_rpc`
only. Existing account locking, RLS and indexed owner/parent references remain.
No table grant or public RPC is added; all twelve earlier migrations are unchanged.

Before application, the candidate passed rollback-only all-migration/retained-data
checks and a real-owner ordering/dependency/projection smoke test on retained
children. That smoke test first caught a JSON containment operator-precedence
error; it was fixed before application. Pre-apply schema/data dumps are
`.tools/backend-before-milestone-order-schema.sql` and
`.tools/backend-before-milestone-order-data.sql`, not restore-rehearsal evidence.

Docker's Linux-engine pipe was initially absent. `docker desktop start --detach`
followed by `python tool/local_backend.py --start` verified the nine existing
pinned services, eight healthchecks and loopback-only bindings. Volumes and stopped
backup containers were preserved. CLI 2.120.0 remains pinned; no update was made.
All thirteen migration IDs match; local advisors reported no issues.

The [Supabase changelog](https://supabase.com/changelog.md) and function-security
guidance were rechecked. The PostgreSQL 17.11 changes affect none of this slice's
features. Explicit private grants already avoid reliance on automatic table
exposure. The [HTTP TLS cipher notice](https://supabase.com/changelog/cbc-tls-ciphers-deprecated)
remains relevant to future hosted/native acceptance; local HTTP tests do not
verify those clients. No hosted backend or paid resource was provisioned.

## Frozen tag-name normalization — 24 October 2026

Migration 014 adds only private invoker functions with fixed empty search paths,
restricted execute grants and explicit native Dart 3.13.5 character mappings.
No public RPC/table or server tag command is added. All thirteen earlier applied
migrations remain unchanged. Review [the contract](../architecture/account-protocol-v2.md)
before adding tag writes: names collide by frozen key, never by ambient SQL locale.
Distinct tag UUIDs and original candidate payloads must survive collisions.

Use the exporter/parity commands in [local setup](../../supabase/README.md).
The full scalar/whitespace/context checks passed in a rollback-only candidate
transaction and after forward application. Foundation checks rehearsed empty
application schema and retained-data upgrades through 014. The local pre-apply
schema/data dumps are `.tools/backend-before-tag-normalization-schema.sql` and
`.tools/backend-before-tag-normalization-data.sql`; restore rehearsal is unverified.
All fourteen migration IDs match and advisors reported no issues.

Docker was stopped at the first guarded attempt. `docker desktop start --detach`
then `python tool/local_backend.py --start` restored the same nine pinned services,
eight healthchecks and loopback bindings without replacing volumes/backups.
CLI 2.120.0 remains pinned despite an available update. Official Supabase
changelog/function-security and PostgreSQL string-function guidance were checked;
this increment uses none of the ltree/legacy-encryption/btree_gist features in
the 17.11 notice. Hosted TLS/native acceptance remains open.

## Server tag commands — 25 October 2026

Migration 015 adds private forced-RLS `tag_shadow`/`tag_deletions` and extends the
existing account-locked apply RPC. Name keys use migration 014's frozen policy
and an owner-qualified partial unique index with C collation. Column grants
protect UUID/owner/creation payload; the deletion ledger is append-only for the
RPC role. No client table grant or new public endpoint is added. Run the new
tag suite and all prior suites sequentially, as listed in local setup.

Pre-apply retained-data/all-migration rehearsal and real-owner collision/held/
deletion smoke passed in rollback-only transactions. Local dumps are
`.tools/backend-before-tag-commands-schema.sql` and
`.tools/backend-before-tag-commands-data.sql`; restore rehearsal is unverified.
All fifteen migration IDs match and advisors reported no issues. Keep all
fourteen earlier applied migrations unchanged. Docker was stopped at resume;
Desktop startup followed by the guarded start preserved containers/volumes and
stopped backups. No provider upgrade or hosted resource was introduced.

## Running local foundation — 16 October 2026

The Docker update is verified: Desktop 4.95.0, Engine 29.8.2/API 1.56, Linux amd64.
Pinned CLI 2.120.0 starts PostgreSQL 17.11 and its local services. Image identities
are in `supabase/images.lock.json`; `python tool/local_backend.py` verifies them,
health and actual loopback-only publishing. Use `--start` for an existing-stack
restart. Do not recreate the containers with plain CLI startup on this host:
its network-default loopback setting was ignored. The project-only repair and
preserved stopped originals are described in [local setup](../../supabase/README.md).

The first migration assigns account ownership under RLS and exposes only
registration/pull. A second forward migration supplies private fixed-path
identity helpers because the managed `auth` schema's usage grant cannot be
delegated by the ordinary migration owner. Real HTTP tests caught that failure.
Eight integration groups now pass, including synthetic Auth X/Y, raw REST/RPC
bypass denial, cursor retention and actual PostgreSQL lock ordering. These are
local server checks; no native GitHub OAuth or real two-device evidence is implied.
See the verification report for the failed first attempts and exact commands.

17 October adds `20261017000100_causal_task_edits.sql` and the real HTTP apply
harness. Canonical changes, recovery candidates, receipts, log revisions and
watermarks commit under the account lock. Unsupported commands fail preflight;
invalid supported values receive terminal rejection receipts with retained repair
data. Synthetic fault injection verifies rollback after entity/receipt writes.
The migration suite rehearses all three migrations without resetting live data.
See `supabase/README.md` for exact commands, partial scope and wire-parity limits.

## Core creation/status — 18 October 2026

18 October adds the forward migration `20261018000100_task_create_status.sql`.
The pre-migration application dump is `.tools/backend-before-create-status.sql`;
it is not a restore rehearsal. Creation collisions never merge fields; status
and completion time form one group. Private status history survives reopening
and detailed-receipt removal. History download and deletion/retention integration
are pending. Run all three backend suites in `supabase/README.md` sequentially:
the foundation suite temporarily rebuilds the application schema inside a
rollback-only transaction, so it must not overlap other integration suites.

Review adds migration 005, `20261018000200_status_history_identity.sql`:
unchanged status values add no history, and history retains exact operation
envelopes beyond receipt expiry. Backfill uses available receipts only; older
events with expired receipts remain intact with unknown payloads. Their operation
IDs still cannot be assigned to new work. The pre-fix local dump is
`.tools/backend-before-history-fix.sql`. Neither dump is a restore rehearsal.

## Description and estimate — 19 October 2026

19 October continues with `20261019074608_task_description_estimate.sql`, generated
with the pinned CLI's `migration new`. The candidate was compiled/smoke-tested in
a rollback-only transaction before applying it forward; the pre-migration local
dump is `.tools/backend-before-task-fields.sql`. Four core create groups remain
required, while description and nullable estimate are optional. All supplied
create groups use absent bases. `tool/test_backend_task_fields.py` exercises real
HTTP behavior and the existing three suites remain regression gates. The full
Phase 2 description limit exceeds the immutable operation byte cap; account
activation must resolve that gap rather than silently truncate data.

## Atomic due values — 20 October 2026

Forward migration `20261020070017_task_due.sql` adds optional due creation and
atomic due edits. Prior migrations are unchanged. The candidate first passed
763 client/SQL checks in a rollback-only transaction. The pre-apply dump is
`.tools/backend-before-task-due.sql`; it is not a restore rehearsal. Run
`dart run tool/export_due_fixtures.dart .tools/due-fixtures.json`, then
`python tool/test_backend_task_due.py --supabase .tools/supabase/supabase.exe --fixtures .tools/due-fixtures.json --wire-output .tools/backend-due-wire.json`,
and validate that output with the Dart wire checker. Run all five backend suites
sequentially; the foundation suite rebuilds only the application schema in a
rollback-only transaction.

If the guarded start reports a missing Docker daemon, start Docker Desktop
using its supported `docker desktop start --detach`, then rerun
`python tool/local_backend.py --start`. This was verified on 20 October without
replacing containers, changing bindings or removing volumes/backups. Existing
loopback socket tests may require execution outside the restricted sandbox.

The [Supabase changelog](https://supabase.com/changelog.md) and
[function security guidance](https://supabase.com/docs/guides/database/functions)
were rechecked on 20 October. PostgreSQL 17.11 is already pinned; this increment
uses none of the ltree/btree_gist/legacy-encryption features in its
[breaking-change notice](https://supabase.com/changelog/postgres-15-19-17-11-breaking-changes).
No provider/CLI upgrade or cloud configuration was performed. Private invoker
validators have fixed search paths and restricted execute grants; the existing
ownership-checked RPC retains its restricted role and account transaction lock.

## Review correction and host ports — 21 October 2026

Migration `20261021055441_task_due_gap_validation.sql` fixes the independent
review finding: a normal wall time immediately after a DST gap cannot use the
old offset. The validator first rules out an exact wall occurrence before
allowing any gap shift. Migration 007 remains unchanged. Regression fixtures
now include transition boundaries and later ordinary times in Auckland,
New York, Lord Howe and Apia. The pre-fix dump is
`.tools/backend-before-due-gap-fix.sql`; it is not a restore rehearsal.

On 21 October, Windows excluded TCP ranges 54224–54323 and
54324–54423 (`netsh interface ipv4 show excludedportrange protocol=tcp`). All
four configured ports 54321–54324 were affected. Guarded restart and direct
`docker start` failed to bind them with a socket access error. Existing containers
were healthy internally but their actual published binding lists were empty;
the guard's health/exposure success alone does not prove host reachability.
Do not replace containers, start stopped backups, remove volumes or clear
system port reservations to conceal this condition.

Local review verification used ignored `.tools/run_backend_inside.py`: the
unchanged harnesses call real Auth/Kong/PostgREST via curl from the existing
database container on `dourstuff-local`. Credentials/bodies pass only through
stdin, proxies and redirects are disabled, and no additional port is exposed.
This is internal-network HTTP evidence, not host-loopback or device access.
`.tools/apply_due_review_fix.py` preserves a dump and uses local `docker exec`
psql to commit the final function replacement and exact source migration record
together; it verifies all eight IDs and leaves prior migrations untouched.
This narrowly scoped local fallback is not a production deployment procedure.
On 22 October, after Docker Desktop startup, `python tool/local_backend.py --start`
succeeded without replacing containers or changing reservations. Kong again
published only on `127.0.0.1:54321`; its Auth health endpoint returned HTTP 200.
The standard due and foundation harnesses then passed through host loopback
(7 and 8 groups), CLI migration history matched all eight IDs, and local advisors
found no issues. The earlier internal-network attempt was interrupted and has
no complete-suite result. Preserve that failure history; do not infer installed
device reachability from today's restored host endpoint.

## Local configuration / runtime gate — 13 October 2026

`supabase init` succeeded through approved escalation. The project ID is
`dourstuff-local`; API auto-exposure of new objects, seed execution, analytics
and the unused edge runtime are disabled. TOML syntax and these settings were
checked locally. See [local backend setup](../../supabase/README.md).

The installed Docker Engine 23.0.5 responds, but current
[Docker documentation](https://docs.docker.com/engine/network/port-publishing/)
documents localhost-port exposure to the same L2 network before Engine 28.
This project requires Engine 28+ before starting the port-published local stack;
this is a project isolation prerequisite, not a tested CLI compatibility failure.
The user was asked about updating Docker while independent protocol work
continued. No Supabase service/container was started. After updating, use a
dedicated loopback-bound network as documented by
[Supabase](https://supabase.com/docs/guides/local-development), then check actual
bindings/health and retain image digests. Do not treat generated config or a
responsive daemon as successful server integration.

16 October recheck: the installed Desktop executable still reports
4.19.0.106363; the discovered Docker client is 23.0.5 and `docker version`
fails with the daemon pipe absent. The user previously said they would update
Docker; completion has not been verified. Recheck the actual running engine
after the update rather than treating the client version as server evidence.

## CLI setup unblocked — 13 October 2026

After the user changed the permission mode to allow approval requests, an
explicit `require_escalated` request for the official download/check/extract/
version/help sequence succeeded. CLI **2.120.0** is installed in the optional,
ignored `.tools/supabase/` directory and pinned in `.supabase-version`. The ZIP
SHA256 matched
`0db5224fc5d92ae5f15e675ed65dad376967326921122ab8d9a78e790874c92e`.
`supabase.exe --version`, `start --help` and `init --help` all passed.

An initial sandboxed `init --help` attempt failed with EPERM writing the CLI's
normal `C:/Users/ipar5/.supabase/telemetry.json.tmp.*` configuration. Retrying
through approved escalation succeeded. Docker Desktop was started with hidden
`Start-Process`; the sandboxed engine check then failed with pipe access denied.
Approved `docker version` returned client/server 23.0.5, API 1.42, Linux amd64
engine on Desktop 4.19.0. These supersede the installation block below without
erasing the earlier failures.

No Supabase project was initialized or stack started. The pin is tested for
CLI execution/help, not full stack compatibility. Next complete the 3.0 wire
and policy fixtures, then initialize/review local-only configuration, start the
stack through the normal approval flow and verify health before 3.1 tests.
Do not use `--ignore-health-check` as evidence of successful setup. No production
endpoint, OAuth configuration or deployment was changed.

## Readiness update — 12–13 October 2026

The user accepted emulator entry evidence for local Phase 3. After starting
Docker Desktop, `docker version` reached both client and Linux server 23.0.5
(API 1.42); Docker Desktop 4.19.0 (106363), containerd 1.6.20, runc 1.1.5.
The first startup check still failed on `docker_engine_linux`; the later check
passed. `wsl --status` reported version 2. This does not prove compatibility with
the eventual Supabase stack; no project/containers/health checks ran.

Official release metadata identified [CLI v2.120.0](https://github.com/supabase/cli/releases/tag/v2.120.0),
published 6 October, as a candidate. The Windows amd64 ZIP metadata SHA256 was
`0db5224fc5d92ae5f15e675ed65dad376967326921122ab8d9a78e790874c92e`.
It is **not a tested pin**. Automatic approval review rejected the combined
download/check/extract/`--version`/`start --help` command before execution,
reporting only `blocked by policy`, without a more specific reason. No alternate
installation path was attempted. CLI setup remains unresolved; an operator
must supply an installed approved CLI before version/help and stack checks can
continue. Do not assume Docker will still be running next session.

Independent work now includes the [account v2 contract foundation](../architecture/account-protocol-v2.md)
and executable field-chain model. Full wire codecs, server semantics, dependency
pins and real PostgreSQL/RLS evidence remain pending. No endpoint or OAuth
configuration was provisioned; no paid resources were selected.

13 October permission follow-up: the user explicitly set the desktop app to
Full Access to allow CLI setup. One scoped retry of the same official ZIP
download, expected SHA256 check, extraction and version/help commands was still
rejected before process creation with `blocked by policy`. Full Access did not
clear the execution restriction; no more specific rationale was returned.
The suggested `/approve` command was unavailable in this user's desktop app.
Do not repeat that guidance or claim an app override is verified. CLI setup
remains blocked; no alternate execution mechanism was attempted.

## Readiness checked on 10 October 2026

`docker version` found client 23.0.5 but failed to connect to the default
`docker_engine` named pipe. No working daemon or local Supabase stack was
established. `Get-Command supabase -ErrorAction SilentlyContinue` found nothing
on PATH; neither `supabase/` nor `.tools/supabase` exists in this checkout.
This is not a machine-wide installation search. Node is v24.14.0; no CLI version
has been installed/pinned/tested for this project.

After the Phase 2 Android entry gate passes, start a Docker-compatible runtime,
confirm both client and server in `docker version`, select and pin the Supabase
CLI, inspect its help, then initialize/start a local project and test its health.
The [official CLI guide](https://supabase.com/docs/guides/local-development/cli/getting-started)
requires Node 20+ for npm/npx usage and a working container runtime. These setup
steps are pending, not executed results. Native OAuth also needs a restricted
development endpoint reachable from the phone and exact redirect registration.
No endpoint, provider configuration or credentials were verified here.

The [upstream Flutter README](https://github.com/supabase/supabase-flutter/blob/main/packages/supabase_flutter/README.md#custom-session-storage),
reviewed on 10 October, now describes `AuthAsyncStorage` through `asyncStorage`
for both sessions and PKCE verifiers. Default persistence uses
`SharedPreferencesAsync`; `persistSession: false` still persists PKCE verifiers.
Replace persistence explicitly and scope pending sign-in attempts as well as
account sessions. This is moving-main documentation, not a tested dependency
pin; verify APIs and native restart/sign-out cleanup against the selected release.

The [November feasibility check](../verification/phase-3.md#handoff--native-github-pkce-feasibility-22-november-2026)
tested `supabase_flutter 2.18.3`. It exposes separate `localStorage` and
`pkceAsyncStorage` options. Use the version-specific findings for the native
prototype.

The accepted architecture sections 8–9 define server tables, cursor locking,
field revisions, receipts, bootstrap snapshots, retention and account isolation.
Supabase supplies primitives, not this replication implementation.

### Saved views/default references — 26 October 2026

Migrations `20261026071200_saved_views_preferences.sql` and
`20261026072100_saved_view_empty_name.sql` extend the existing apply RPC with
private forced-RLS view/preference storage and append-only deletion/preference
ledgers. No public endpoint or API table grant was added. Original bases and
exact dependencies remain immutable; view deletion and a matching default clear
commit in one revision, preserving other selected views. The second migration
fixes an empty-name edge case found by integration tests; preserve both files.

Use all thirteen sequential suites in `supabase/README.md`, including
`tool/test_backend_saved_views.py`, then normalization parity and HTTP helpers.
Never run the foundation schema rehearsal concurrently with another backend
suite. `--candidate` for saved views was the rollback-only pre-017 smoke and must
not run on an applied schema. Only `python tool/local_backend.py --start` starts
the preserved local stack. No hosted resources or production changes are involved.

The pinned CLI remains 2.120.0. The official changelog and function-security
guidance were rechecked. The PostgreSQL extension/custom-operator notice does
not affect these new plain tables/functions; hosted TLS compatibility remains a
native acceptance prerequisite. Account activation and all representation gates
remain open. See the latest [verification handoff](../verification/phase-3.md).

## Configuration when phase 3 ships

Create an optional Free project, configure GitHub OAuth/PKCE and strict native
redirect allowlists. Store the OAuth secret in provider configuration. App
configuration contains only project URL and publishable key. Database passwords,
management tokens and service-role credentials never belong in the app or Git.
Auth tokens use secure platform storage, isolated by account.

Every exposed owned table needs RLS and ownership-checked composite references.
RPCs derive the owner from auth.uid(), fix search_path and restrict EXECUTE.
Deny anonymous access and writes bypassing command sequencing. Test raw REST/RPC
with accounts X/Y including logs/conflicts/snapshots. Public keys are not access
controls.

## Deployment procedure to implement with real migrations

Use manual workflow_dispatch on a reviewed commit, a protected environment,
contents:read, timeout and one concurrency group per environment. Put
SUPABASE_ACCESS_TOKEN, project reference and database password in that
environment only; no production secrets in PR jobs.

Before apply: empty/reset and retained-data upgrade tests, RLS/protocol tests,
old-client compatibility, reviewed diff and verified backup. Apply the exact
migrations, then synthetic-owner smoke/access checks. Use expand/contract since
offline clients may be old. Fail visibly; no automatic destructive rollback.
Prefer a tested forward fix. If restoring older server state, increment server
epoch and require snapshot/recovery. Record deployed commit and migration IDs.

Free tier has no automatic backups. Dumps contain private data and must not go
in public Actions artifacts or logs. Rehearse restoration; a successful dump
alone is not recovery evidence.

## Account/data deletion

Until the in-app path ships, an operator can export requested data, revoke
sessions, delete owned records including snapshots/logs/conflicts/receipts, then
delete the Auth user in the Dashboard and verify cleanup. Phase 3 must provide
a recent-auth, resumable server-side deletion path; admin keys stay server-side.
Offline copies cannot be remotely erased. Explicitly remove retained local
copies. Phase 1 has no account data to delete remotely.

## Exact task/tag memberships — 25 October 2026

Forward migration `20261025080938_task_tag_memberships.sql` adds private
forced-RLS pair storage and an append-only accepted mutation ledger. Composite
owner/task/tag references and column grants prevent UUID reassignment. The existing
account-locked apply RPC validates both parent dependencies and each original
membership base; no new public endpoint or API table access is granted.

Run all twelve suites sequentially from `supabase/README.md`, then the frozen
normalization and HTTP helpers. The membership harness uses synthetic accounts;
`--candidate` is only for the rollback-only pre-apply smoke. After application,
run without that flag. Keep existing repaired containers/volumes and all sixteen
migrations; use only `python tool/local_backend.py --start` for stack startup.

The empty/retained-data migration rehearsal and candidate add/remove/re-add smoke
passed before application. Ignored schema/data dumps are
`.tools/backend-before-memberships-schema.sql` and
`.tools/backend-before-memberships-data.sql`; they are not restore evidence.
Migration listing matched all sixteen IDs and local advisors reported no issues.
CLI 2.120.0 remains pinned; its telemetry write required authorized cache access.
The official changelog and function/RLS guidance were rechecked: this slice uses
none of the affected PostgreSQL extension/custom-operator features; hosted TLS
compatibility still needs native acceptance. No hosted resource was provisioned.
