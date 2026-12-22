# Dismissed findings below the tracking threshold: 07-unattended-runs-refuse-to-continue-with-the-test-integrity-guard-unarmed (5)

## Status: proposed

- **Run:** automate-2026-12-17-202218-L17
- **Item:** .supervisor/requirements/archive-approved/07-unattended-runs-refuse-to-continue-with-the-test-integrity-guard-unarmed.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1286
- **Decision:** follow-up

## Depends on
none

## Touches
loomwright/scripts/host-mode.sh

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 8b679188

```
> loomwright/scripts/host-mode.sh header comment still says 'a failed arm proceeds visibly unguarded', now true for attended runs only (protected file; needs an owner edit).
```

### Entry 2

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 5b424a31

```
> A Supervisor test_guard_unarmed stop reaches /automate as supervisor_failed_other; the run file's no-PR line names supervisor_failed_other rather than test_guard_unarmed.
```

### Entry 3

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** already-addressed: the shared-helper comment the nit asks for already exists; reviewer states no correctness bugs and budgets are within ceiling
- **Evidence:** loomwright/scripts/automate-next-step.sh:4257
- **Key:** 8f33a6bf

```
> naming nit: ns_stg_* reuse ns_cheap_held, worth a comment; plus informational note that review-heal skill and review-pr command budgets are near ceiling
```

### Entry 4

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 75bec565

```
> PITFALLS.md says the drain has three --force worktree-remove sites; dispatch-pr-review.sh now has four (test_guard_unarmed teardown added)
```

### Entry 5

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** already-addressed: the shared-helper comment already exists; reviewer states no correctness bugs and budgets are within ceiling
- **Evidence:** loomwright/scripts/automate-next-step.sh:4257
- **Key:** f89478fb

```
> naming nit: ns_stg_* reuse ns_cheap_held, worth a comment; budgets near ceiling (informational)
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
