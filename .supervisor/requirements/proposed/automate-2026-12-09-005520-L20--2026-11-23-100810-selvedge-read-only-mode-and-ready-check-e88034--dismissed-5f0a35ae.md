# Dismissed finding: ready.mjs:209 redacting a 64 KiB body can take ~3.5 s (email pattern backtracks on a long run with n

## Status: proposed

- **Run:** automate-2026-12-09-005520-L20
- **Item:** .supervisor/requirements/2026-11-23-100810-selvedge-read-only-mode-and-ready-check.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1215
- **Round:** 3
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
> ready.mjs:209 redacting a 64 KiB body can take ~3.5 s (email pattern backtracks on a long run with no '@'); the excerpt is also built on the ready path where it is never printed.
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
