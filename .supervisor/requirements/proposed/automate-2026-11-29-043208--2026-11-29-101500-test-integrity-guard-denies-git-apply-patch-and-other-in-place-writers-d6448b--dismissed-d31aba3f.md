# Dismissed finding: a lone '&' background operator is not a command separator: echo x & git apply evil.patch is allowed 

## Status: proposed

- **Run:** automate-2026-11-29-043208
- **Item:** .supervisor/requirements/2026-11-29-101500-test-integrity-guard-denies-git-apply-patch-and-other-in-place-writers.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1026
- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** HIGH
- **Reason dismissed:** pre_existing
- **Evidence:** none recorded
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> a lone '&' background operator is not a command separator: echo x & git apply evil.patch is allowed (also on main)
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
