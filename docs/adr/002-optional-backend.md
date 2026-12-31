# 002: Optional backend

Status: Accepted, 3 October 2026 (user architecture review).

Decision: Optional Supabase Auth/PostgreSQL after immediate guest start.

Free managed hosting reduces recurring costs. The app owns sync and recovery; free pauses/read-only limits must not block local edits. Browser OAuth avoids required production SMTP. No paid replication service.

On 1 January 2027 the owner asked for everyday social sign-in instead of only
GitHub. Google is offered first and GitHub stays, so existing accounts keep
working. Not added: Apple (its developer membership costs money), Facebook
(needs a data deletion route) and Microsoft (can pass on unverified email
addresses, which Supabase links accounts by). See the
[backend runbook](../runbooks/backend.md#google-sign-in).

Detailed behavior and official comparisons are in the
[accepted design](../proposals/2026-10-03-offline-first-architecture.md).
Acceptance is a design decision, not proof of implementation. See the
[phase report](../verification/phase-1.md) for evidence.
