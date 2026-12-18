# Dismissed findings below the tracking threshold: 2026-11-28-081548-selvedge-run-reads-selvedge-json-from-the-base-the-plan-was-frozen-against (3)

## Status: proposed

- **Run:** automate-2026-12-17-202218-L3
- **Item:** .supervisor/requirements/2026-11-28-081548-selvedge-run-reads-selvedge-json-from-the-base-the-plan-was-frozen-against.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1245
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
- **Key:** 91d4cf13

```
> auth-check.mjs SIGN_IN_HINT does not name --base for a run frozen with --base
```

### Entry 2

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 7b7fb974

```
> the recorded ref is read once by runPlan's loadConfig and again by every env hook --base spawn; a branch moving mid-run can give hooks from a newer tip
```

### Entry 3

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** nit
- **Evidence:** none recorded
- **Key:** 695a7d44

```
> sameConfigBase gives a contradictory message for a non-string config_base tampered identically into both records (still refused)
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
