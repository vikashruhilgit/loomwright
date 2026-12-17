# Dismissed finding: The code-reviewer token-budget measured figure reads 19984 in prompt-token-budgets.json, the ARCHITE

## Status: proposed

- **Run:** automate-2026-12-09-005520-L21
- **Item:** .supervisor/requirements/2026-11-02-170050-reviewer-checks-what-a-changed-contract-breaks.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1221
- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** MEDIUM
- **Reason dismissed:** drift
- **Evidence:** none recorded
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> The code-reviewer token-budget measured figure reads 19984 in prompt-token-budgets.json, the ARCHITECTURE_CONTRACTS.md mirror row and the raise log, but the live weight is 20174 after the fix round (the gate compares live weight to budget only, so it stays green)
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
