# Dismissed finding: evidence.sh fence-group continuation ignores the label, so an adjacent different item's fence backs 

## Status: proposed

- **Run:** automate-2026-11-30-145428
- **Item:** .supervisor/requirements/2026-11-30-144937-automate-validation-verdicts-and-done-pause-reason-are-scoped-to-their-owner.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1061
- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** unspecified
- **Reason dismissed:** already-addressed
- **Evidence:** commit 1d1d567 keys group continuation on the label: loomwright/scripts/automate-lanes.d/evidence.sh:68 (if (!pv || l != gl) g++)
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> evidence.sh fence-group continuation ignores the label, so an adjacent different item's fence backs another item's PASS
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
