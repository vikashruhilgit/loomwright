# Dismissed finding: fix not re-reviewed (final heal iteration): an unquoted-delimiter here-doc body's $(...)/backtick/${

## Status: proposed

- **Run:** automate-2026-11-29-043208
- **Item:** .supervisor/requirements/2026-11-29-101500-test-integrity-guard-denies-git-apply-patch-and-other-in-place-writers.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1026
- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** HIGH
- **Reason dismissed:** escalated_unfixed
- **Evidence:** none recorded
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> fix not re-reviewed (final heal iteration): an unquoted-delimiter here-doc body's $(...)/backtick/${...$(...)} was skipped although bash expands it
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
