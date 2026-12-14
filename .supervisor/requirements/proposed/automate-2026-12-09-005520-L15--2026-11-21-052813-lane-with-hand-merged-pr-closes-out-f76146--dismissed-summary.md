# Dismissed findings below the tracking threshold: 2026-11-21-052813-lane-with-hand-merged-pr-closes-out (8)

## Status: proposed

- **Run:** automate-2026-12-09-005520-L15
- **Item:** .supervisor/requirements/2026-11-21-052813-lane-with-hand-merged-pr-closes-out.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1189
- **Decision:** follow-up

## Depends on
none

## Touches
docs/evidence/hand-merged-lane-closeout.md
loomwright-lanes/hooks/register.tsx

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 43eb8f24

```
> handmerge.sh: the headRefOid check rejects only non-hex characters, so an abbreviated id that prefixes the lane tip is accepted as ok (hardening only)
```

### Entry 2

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** nit
- **Evidence:** none recorded
- **Key:** 0f3ec8b6

```
> handmerge.sh: _lanes_hm_prepare re-reads the ## Current status with its own awk instead of reusing _lanes_runfile_fields
```

### Entry 3

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** b0daa7c4

```
> loomwright-lanes/hooks/register.tsx: the 'kept' label and its warning tone have no pane test; only 'held' is covered
```

### Entry 4

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 4b281650

```
> janitor-report.sh: the wave-prune act line does not name the handmerge markers it now also deletes
```

### Entry 5

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** f2b1bb21

```
> scope.sh: serialize --after a hand-merged lane (incl. held/kept) now treats it as ready instead of refusing it as ended; undocumented
```

### Entry 6

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** e1b750bd

```
> status-read.sh: each lane-status poll makes an uncached gh call per dead lane with a recorded or adoptable PR
```

### Entry 7

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 01ba5ada

```
> handmerge.sh: the tip clause of _lanes_hm_covered is untested; still fail-closed via _lanes_hm_drop's tip guard and lane-remove's per-commit check
```

### Entry 8

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** nit
- **Evidence:** none recorded
- **Key:** 3efa9d75

```
> docs/evidence/hand-merged-lane-closeout.md: the supporting group-4 snapshot predates the fix-2 HO cases
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
