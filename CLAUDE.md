@AGENTS.md

## Claude Code notes

`AGENTS.md` above is the shared instruction file for every coding agent; keep
project rules there, not here. Repository skills live in `.agents/skills`,
which Claude Code does not discover automatically. Read the relevant
`SKILL.md` directly before the matching work:

- [database-migrations](.agents/skills/database-migrations/SKILL.md): Drift schema or migration changes
- [sync-protocol](.agents/skills/sync-protocol/SKILL.md): wire, replication, account or sign-in changes
- [release-verification](.agents/skills/release-verification/SKILL.md): release candidates and artifacts
- [finish-task](.agents/skills/finish-task/SKILL.md): every completed repository change
