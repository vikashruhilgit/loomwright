# Dismissed findings below the tracking threshold: 05-gate-verdict-mode-judges-any-pr-head-without-merging (7)

## Status: proposed

- **Run:** automate-2026-12-17-202218-L9
- **Item:** .supervisor/requirements/archive-approved/05-gate-verdict-mode-judges-any-pr-head-without-merging.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1268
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
- **Key:** a6449dd9

```
> MV15's static mode check does not match caller / BASH_LINENO / BASH_ARGV / BASH_COMMAND, so a condition function could still tell the modes apart through them
```

### Entry 2

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 3d933fdb

```
> The mv_twin capture makes test-automate-helpers group 1 about 45% slower (local 245 s -> 357 s; CI 05 22 -> 61 s, 05d 29 -> 71 s)
```

### Entry 3

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** nit
- **Evidence:** none recorded
- **Key:** 01b90099

```
> The stub gh compare-branch comment says W5 and W6 both delete compare-sleep at once; only W5 does
```

### Entry 4

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 53aff482

```
> RSB_FLAGS is reset in _ge_run but not listed in _GE_STATE_VARS (bare global); _mv_emit reads merge_verdict locals through dynamic scope without a comment
```

### Entry 5

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** f905a20e

```
> Re-states the two prior minor items (RSB_FLAGS scoping; _mv_emit dynamic-scope coupling) as still unaddressed; no new issue
```

### Entry 6

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 39663b61

```
> Minor: RSB_FLAGS not in _GE_STATE_VARS; _gec_cond2_ready_sha re-tests ready_sha == __MISSING__ after already returning on it (dead condition)
```

### Entry 7

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 2ee381e2

```
> Under merge-verdict a ctx with a gate-owned key sets ctx_ok=1 before the refusal loop, so other drain-backed conditions are still evaluated (undocumented side effect; verdict outcome correct); and no dedicated test for the unreadable branch of rules_gate_head_mismatch
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
