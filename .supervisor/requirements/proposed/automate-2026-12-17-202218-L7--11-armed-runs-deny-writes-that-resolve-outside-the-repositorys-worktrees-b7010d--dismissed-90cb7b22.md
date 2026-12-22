# Dismissed finding: mentions the documented limit that the guard judges only Write/Edit/MultiEdit/NotebookEdit, so Bash/

## Status: proposed

- **Run:** automate-2026-12-17-202218-L7
- **Item:** .supervisor/requirements/archive-approved/11-armed-runs-deny-writes-that-resolve-outside-the-repositorys-worktrees.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1266
- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** unspecified
- **Reason dismissed:** already-addressed: documented honest limit, explicitly not raised as a finding
- **Evidence:** loomwright/docs/HOOKS.md:44 "it judges only these four tools, never a Bash command's writes or an MCP tool's"
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> mentions the documented limit that the guard judges only Write/Edit/MultiEdit/NotebookEdit, so Bash/MCP writes bypass containment
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
