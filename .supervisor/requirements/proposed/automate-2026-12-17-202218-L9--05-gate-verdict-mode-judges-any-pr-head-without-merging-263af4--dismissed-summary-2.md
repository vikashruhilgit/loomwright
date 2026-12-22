# Dismissed findings below the tracking threshold: 05-gate-verdict-mode-judges-any-pr-head-without-merging (4)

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

- **Round:** 4
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** already-addressed
- **Evidence:** commit d49c371e: loomwright/scripts/automate-helpers.sh:883 now lists RSB_FLAGS in _GE_STATE_VARS; loomwright/scripts/automate-helpers.d/merge-verdict.sh:63 documents the dynamic scope
- **Key:** ec6376ac

```
> RSB_FLAGS not in _GE_STATE_VARS; _mv_emit dynamic-scope coupling uncommented
```

### Entry 2

- **Round:** 4
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** already-addressed
- **Evidence:** commit d49c371e: loomwright/scripts/automate-helpers.sh:883 and loomwright/scripts/automate-helpers.d/merge-verdict.sh:63
- **Key:** 107d2c3b

```
> Re-states RSB_FLAGS scoping and _mv_emit dynamic-scope coupling as unaddressed
```

### Entry 3

- **Round:** 4
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** already-addressed
- **Evidence:** commit d49c371e: loomwright/scripts/automate-helpers.sh:883 lists RSB_FLAGS; loomwright/scripts/automate-helpers.sh:1027 is now the only __MISSING__ test
- **Key:** e965d9eb

```
> RSB_FLAGS not in _GE_STATE_VARS; dead second __MISSING__ test in _gec_cond2_ready_sha
```

### Entry 4

- **Round:** 4
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** already-addressed
- **Evidence:** commit d49c371e: loomwright/scripts/automate-helpers.sh:1735 propagates the refusal (_ge_ctx_why); loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh:605 tests the unreadable branch
- **Key:** be5ad514

```
> Refused ctx still read by later drain conditions; no test for rules_gate_head_mismatch unreadable branch
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
