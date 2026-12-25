# Dismissed finding: iteration-3 re-review carrying forward the out_held_by_other_run() early-refusal race and the EM pol

## Status: proposed

- **Run:** automate-2026-12-17-202218-L32
- **Item:** .supervisor/requirements/2026-12-05-203001-routed-edit-runs-in-the-background-with-a-configurable-time-limit.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1315
- **Round:** 3
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** unspecified
- **Reason dismissed:** already-addressed: the race is closed at the current head (launch_lock_path resolved inside out_held_by_other_run); EM limit disclosed as a follow-up
- **Evidence:** loomwright/scripts/adapters/providers/write-run.sh:973
- **Decision:** undecided

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> iteration-3 re-review carrying forward the out_held_by_other_run() early-refusal race and the EM poll budget
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
