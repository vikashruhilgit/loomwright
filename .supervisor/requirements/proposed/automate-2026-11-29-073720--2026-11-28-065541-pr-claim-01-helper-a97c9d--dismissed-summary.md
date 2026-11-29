# Dismissed findings below the tracking threshold: 2026-11-28-065541-pr-claim-01-helper (12)

## Status: proposed

- **Run:** automate-2026-11-29-073720
- **Item:** .supervisor/requirements/orca-claim/2026-11-28-065541-pr-claim-01-helper.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1034
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 14638964

```
> park fallback adds loomwright:parked even when the release's comment read failed (owner-accepted follow-up)
```

### Entry 2

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 82fbc600

```
> two extra mutants survive: strict lease-form regex in ts_epoch (single-digit fields), length == 1 in claim_step_ok
```

### Entry 3

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 863d6e07

```
> evidence Known-divergence note is not exhaustive (lower-case t/z, +00YYYY, date-only, RFC-1123; reverse: :60 seconds)
```

### Entry 4

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** d3bca137

```
> changelog fragment overclaims: every external call under a 20-second watchdog — gh calls are unwatched
```

### Entry 5

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 6363a486

```
> ORCA_PR_CLAIM_DESIGN.md Status line still says proposed, not implemented though this PR ships the helper (the check-subcommand drift half was already fixed in 9ed0882)
```

### Entry 6

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 47f1886d

```
> Re-raise: stale Status: proposed, not implemented line in the design doc
```

### Entry 7

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 46e94f95

```
> Stale design-doc Status line, plus header PARK step-1 nests the no-jq release_failed note under claim_step_unavailable although JQ_OK applies to every park fallback reason
```

### Entry 8

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** f9b7b3b9

```
> Stale Status line in the design doc contradicted by this PR
```

### Entry 9

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 2cdb1af8

```
> Design doc Status line still says proposed, not implemented though this PR ships the helper
```

### Entry 10

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 620da3e9

```
> Re-raise: stale design-doc Status line
```

### Entry 11

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 6b0f4a5d

```
> Stale Status line, plus PARK step-1 header nests the no-jq release_failed note under claim_step_unavailable although it applies to every fallback reason
```

### Entry 12

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 814b6d98

```
> Re-raise: PARK header no-jq parenthetical scoped to one cause though general
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
