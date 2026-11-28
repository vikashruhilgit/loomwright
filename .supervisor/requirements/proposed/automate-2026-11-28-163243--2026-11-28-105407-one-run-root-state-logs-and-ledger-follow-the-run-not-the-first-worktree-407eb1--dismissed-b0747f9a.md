# Dismissed finding: async-orchestration/SKILL.md mark lines use repo-relative scripts/run-root.sh, which exits 127 at ru

## Status: proposed

- **Run:** automate-2026-11-28-163243
- **Item:** .supervisor/requirements/2026-11-28-105407-one-run-root-state-logs-and-ledger-follow-the-run-not-the-first-worktree.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1016
- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** MEDIUM
- **Reason dismissed:** escalated_unfixed
- **Evidence:** none recorded
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> async-orchestration/SKILL.md mark lines use repo-relative scripts/run-root.sh, which exits 127 at runtime; D3 then skips that worker's spawn
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
