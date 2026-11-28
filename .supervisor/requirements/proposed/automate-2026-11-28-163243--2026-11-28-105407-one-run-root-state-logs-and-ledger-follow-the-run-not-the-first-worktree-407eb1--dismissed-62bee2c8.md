# Dismissed finding: three non-blocking notes: guard-arm test-guard marker stays on repo identity; bare scripts/run-root.

## Status: proposed

- **Run:** automate-2026-11-28-163243
- **Item:** .supervisor/requirements/2026-11-28-105407-one-run-root-state-logs-and-ledger-follow-the-run-not-the-first-worktree.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1016
- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** unspecified
- **Reason dismissed:** invalid — (1) deliberate, writer (guard-arm.sh trace_log_dir, first-listed worktree) and reader (sn_test_guard via lw_repo_main) agree and test-run-root.sh asserts that shape; (2) annotated plugin-relative per file convention; (3) standalone scripts, harmless per reviewer
- **Evidence:** loomwright/scripts/test-run-root.sh:516 "reads repo identity for the guard-arm state through lw_repo_main"
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> three non-blocking notes: guard-arm test-guard marker stays on repo identity; bare scripts/run-root.sh path in skill examples; top-level _rr_rc reuse
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
