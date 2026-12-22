# Dismissed findings below the tracking threshold: 2026-12-04-082908-the-pr-claim-is-loomwrights-own (7)

## Status: proposed

- **Run:** automate-2026-12-17-202218-L11
- **Item:** .supervisor/requirements/generic-claim-budget/2026-12-04-082908-the-pr-claim-is-loomwrights-own.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1275
- **Decision:** follow-up

## Depends on
none

## Touches
loomwright/scripts/automate-lanes.d/phase.sh
loomwright/scripts/automate-trail.d/sidecar.sh
loomwright/scripts/test-automate-next-step.sh

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 0
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 56fe462b

```
> Branch coverage: the documented safety branch for a killed hook whose exit is not 124 (park_fallback refused hook_failed, reached when RUN_TIMED_OUT=1 and RUN_RC is not 124) has no test; run_watched always sets 124 today, so the branch is unreachable, but the header and PR_CLAIM.md promise it. Pin row 16 names one code line where two assign hook_failed.
```

### Entry 2

- **Round:** 0
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 5d3c6314

```
> Stale cross-reference: loomwright/scripts/automate-trail.d/sidecar.sh still cites the other repo's 'CLAIM.md v1' as the claim's reference; the authority is now docs/PR_CLAIM.md.
```

### Entry 3

- **Round:** 0
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 669c64a4

```
> Stale comment: loomwright/scripts/test-automate-next-step.sh still says the claim is 'in scope by default'; scope is now opt-in through LOOMWRIGHT_CLAIM_OWNERS.
```

### Entry 4

- **Round:** 0
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 875c7d16

```
> Stale comment: loomwright/scripts/automate-lanes.d/phase.sh still says 'the claim adapter's other settings'; the claim is core now.
```

### Entry 5

- **Round:** 0
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** nit
- **Evidence:** none recorded
- **Key:** aca2c8ab

```
> dispatch-pr-review.sh comment says an in-scope drain 'generates its own' holder after the dispatcher's attempt failed; the driver runs the same holder --run-id call, so the likely result is claim_unreadable.
```

### Entry 6

- **Round:** 3
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** b03819e1

```
> Stale cross-references left by the claim move: pr-claim.sh header cites fixtures/lease-until-vectors.json (now fixtures/pr-claim/), ORCA_PR_CLAIM_DESIGN.md 2026-12-13 amendment still describes the removed pr-claim.sh guard, sidecar.sh comment says CLAIM.md v1
```

### Entry 7

- **Round:** 3
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 47b411f9

```
> Stale cross-reference: automate-trail.d/sidecar.sh comment still names CLAIM.md v1 instead of docs/PR_CLAIM.md
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
