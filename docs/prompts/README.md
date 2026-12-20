# Fresh-session prompts

Open this repository in a new session. Paste one of the short launch messages
below, or paste the **entire contents** of its linked prompt. Each prompt is
self-contained and supports both starting and resuming work; the original
conversation is not required. The accepted architecture remains the source of
product requirements. Inspect current code and verification reports every time:
these prompts are instructions, not evidence that an earlier phase has passed.

| Order | Prompt | When to use it |
| --- | --- | --- |
| Platform work | [Platform and CI verification](platform-verification.md) | Verify physical Android, packaged Windows and retained platform checks |
| As needed | [Phase 2: complete offline application](phase-2-offline-app.md) | Resume offline-feature fixes or incomplete acceptance; preserve delivered UI refinements |
| Current product phase | [Phase 3: accounts and proven sync](phase-3-account-sync.md) | Resume the earliest unfinished milestone from the latest handoff |
| After phase 3 gate | [Phase 4: recurrence, calendar and reminders](phase-4-recurrence-reminders.md) | Only after real two-device sync verification |
| Final | [Phase 5: portability, hardening and releases](phase-5-hardening-releases.md) | After the preceding product phases |

Start with the newest [Phase 3 handoff](../verification/phase-3.md) and
[delivery plan](../proposals/2026-10-09-phase-3-plan.md). The user accepted
[Android emulator evidence](../verification/phase-2.md) on 12 October 2026
for local Phase 3 work. Physical Android and packaged Windows acceptance
remain separate. The [architecture diagrams](../architecture/phase-3-sync.md)
describe intended behavior. Check the report for what has been verified.

## Copy-and-paste launch messages

Resume platform verification

```text
Read docs/prompts/platform-verification.md and follow it as my task instructions. Resume outstanding physical Android, packaged Windows and native acceptance checks from the latest evidence.
```

Resume Phase 3

```text
Read docs/prompts/phase-3-account-sync.md and follow it as my task instructions. Check the latest handoff at the top of docs/verification/phase-3.md and the current PR, then resume the earliest unfinished Phase 3 increment. Preserve newer work and update the handoff.
```

Start or resume Phase 4:

```text
Read docs/prompts/phase-4-recurrence-reminders.md and follow it as my task instructions. Verify the real Phase 3 acceptance gate before implementing Phase 4. Resume unfinished work and update the verification handoff.
```

Start or resume Phase 5:

```text
Read docs/prompts/phase-5-hardening-releases.md and follow it as my task instructions. Resume portability, hardening and release preparation from current code and evidence. Prepare reviewable artifacts. Follow AGENTS.md for task PRs; do not tag, publish or deploy production changes.
```

Reuse the same launch message after an interruption. Each prompt requires a
durable handoff in its verification report: current milestone, completed work,
exact checks, remaining failures/prerequisites and the next executable action.
Do not run multiple implementation sessions against the same checkout at once;
use separate worktrees if concurrent work is explicitly arranged.

Each phase should leave an updated backlog and a durable verification report
with the exact next action. Missing accounts, credentials, build hosts or devices
must be recorded as prerequisites. Continue independent work while those are
missing; never substitute mock evidence for the external gate.

Running a prompt authorizes its scoped local implementation and testing, including
necessary prerequisite fixes. Editing these prompt files does not start a phase.
Follow [AGENTS.md](../../AGENTS.md) for source PRs, independent review and
guarded merges. Honor explicit task restrictions. Production deployment,
production migrations, releases and store distribution need separate authorization.
