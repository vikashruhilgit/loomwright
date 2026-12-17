# Dismissed findings below the tracking threshold: 2026-11-02-170050-reviewer-checks-what-a-changed-contract-breaks (5)

## Status: proposed

- **Run:** automate-2026-12-09-005520-L21
- **Item:** .supervisor/requirements/2026-11-02-170050-reviewer-checks-what-a-changed-contract-breaks.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1221
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 4129780e

```
> Rule p checks contract and reason only with is_empty_scalar, so a list or a mapping passes where the schema doc says string and one line (rules m and n have the same gap)
```

### Entry 2

- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 9ea9b618

```
> Step 4b does not say whether consumer files read outside the diff are recorded in files_checked or scope_expanded; the fixture keeps scope_expanded empty
```

### Entry 3

- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 9d9ee43d

```
> Step 4b does not say whether a contract the diff only adds is a changed contract; as written a new flag or field with no callers becomes a zero-hit unverified entry
```

### Entry 4

- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** a0492caf

```
> sdk-spike/src/schemas.ts comment says its required keys mirror the CODE_REVIEW_RESULT v3 rules; after this change they do not (the brief chose no change for the spike)
```

### Entry 5

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** c560f039

```
> validate-code-review-result.py rule p accepts a contract_impact entry with verdict broken and consumers_found 0; there is a guard for ok-with-zero-consumers but no matching one for broken, and no section-P test case for it
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
