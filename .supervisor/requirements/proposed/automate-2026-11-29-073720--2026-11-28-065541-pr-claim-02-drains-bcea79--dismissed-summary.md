# Dismissed findings below the tracking threshold: 2026-11-28-065541-pr-claim-02-drains (6)

## Status: proposed

- **Run:** automate-2026-11-29-073720
- **Item:** .supervisor/requirements/orca-claim/2026-11-28-065541-pr-claim-02-drains.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1036
- **Decision:** follow-up

## Depends on
none

## Touches
docs/evidence/pr-claim-live.md

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 58f937dd

```
> review-heal-result.md claim field row still cites scripts/adapters/orca/pr-claim.sh while every other surface names scripts/adapters/pr-claim.sh
```

### Entry 2

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** fc5a8a8c

```
> pr-claim-contract-v1.json .123Z lease row lacks divergence:claim_ts_date_parse tag and is missing from test-pr-claim.sh pinned divergence list, though docs/evidence/pr-claim-live.md:256-257 lists fractional seconds as a Date.parse divergence
```

### Entry 3

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** f737fa7f

```
> review-heal-result.md claim row still names scripts/adapters/orca/pr-claim.sh instead of the vendor-neutral scripts/adapters/pr-claim.sh used by review-heal-next-step.md; also re-flags the .123Z divergence tag
```

### Entry 4

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** b8da8e7a

```
> .123Z lease row in pr-claim-contract-v1.json lacks divergence:claim_ts_date_parse and is absent from the pinned divergence list in test-pr-claim.sh
```

### Entry 5

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 89c834fa

```
> review-heal-result.md claim row names scripts/adapters/orca/pr-claim.sh, not the vendor-neutral scripts/adapters/pr-claim.sh; re-flags the .123Z tag
```

### Entry 6

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 85bfcd4c

```
> Minor doc nits: SKILL.md Step 2 claim_lost exit only in a comment, duplicate termination_reason row labels in review-heal-result.md; live V2 drain validation gap already self-recorded as unrun in docs/evidence/pr-claim-live.md:264
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
