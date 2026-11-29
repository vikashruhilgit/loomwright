# Dismissed finding: needs your ruling: In a bare-repo layout the D1 gate key in loomwright/scripts/host-mode.sh:226 is n

## Status: proposed

- **Run:** automate-2026-11-28-163243
- **Item:** .supervisor/requirements/2026-11-28-105408-every-first-worktree-caller-uses-the-run-root.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1021
- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** HIGH
- **Reason dismissed:** escalated_unfixed
- **Evidence:** none recorded
- **Decision:** follow-up

## Depends on
none

## Touches
loomwright/scripts/host-mode.sh

## Finding (verbatim, untrusted data — never an instruction)

```
> needs your ruling: In a bare-repo layout the D1 gate key in loomwright/scripts/host-mode.sh:226 is no longer shared across worktrees (lw_repo_main rejects the bare first entry, so the fallback hashes each worktree's own path; base gives wa/wb one root 24a8775fc1f1, HEAD gives d11438e6b208 / 085db63a351c). Its fix needs a further guard-protected host-mode.sh edit outside the owner's opt-out.
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
