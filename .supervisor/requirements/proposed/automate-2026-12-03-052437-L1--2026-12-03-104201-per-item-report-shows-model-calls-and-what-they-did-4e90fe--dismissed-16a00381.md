# Dismissed finding: pi_extract noid fallback could collapse two same-named id-less tool_use blocks in one message

## Status: proposed

- **Run:** automate-2026-12-03-052437-L1
- **Item:** .supervisor/requirements/2026-12-03-104201-per-item-report-shows-model-calls-and-what-they-did.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1076
- **Round:** 1
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** unspecified
- **Reason dismissed:** invalid — reviewer itself declined to file it; only reachable on malformed transcripts lacking tool_use ids, where the fallback exists to degrade gracefully
- **Evidence:** loomwright/scripts/read-token-ledger.sh:426
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> pi_extract noid fallback could collapse two same-named id-less tool_use blocks in one message
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
