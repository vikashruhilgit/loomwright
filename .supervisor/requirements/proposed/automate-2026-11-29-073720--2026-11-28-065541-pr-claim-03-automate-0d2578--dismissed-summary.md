# Dismissed findings below the tracking threshold: 2026-11-28-065541-pr-claim-03-automate (3)

## Status: proposed

- **Run:** automate-2026-11-29-073720
- **Item:** .supervisor/requirements/orca-claim/2026-11-28-065541-pr-claim-03-automate.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1040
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
- **Key:** 22f7da74

```
> ns_claim_finish reads parked=/handover=/handoff= from the helper's released line with greedy sed, so a reason containing ' handoff=' or ' parked=' text would be misread
```

### Entry 2

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** c47fd150

```
> ns_claim_stop_release treats a successful ns_lock acquire as 'run lock free'; run-lock.sh re-entry lets a same-session-id caller succeed while that holder is alive (not reachable today)
```

### Entry 3

- **Round:** 1
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 6aec4e66

```
> ns_claim_gate take-success writes --pause-reason "$STATUS" verbatim — implicit invariant (STATUS ∈ pause enum) untested at fix-now/merge-gate retake-after-claimed-park
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
