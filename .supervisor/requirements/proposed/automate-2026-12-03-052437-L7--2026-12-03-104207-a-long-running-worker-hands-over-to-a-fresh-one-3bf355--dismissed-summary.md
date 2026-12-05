# Dismissed findings below the tracking threshold: 2026-12-03-104207-a-long-running-worker-hands-over-to-a-fresh-one (6)

## Status: proposed

- **Run:** automate-2026-12-03-052437-L7
- **Item:** .supervisor/requirements/2026-12-03-104207-a-long-running-worker-hands-over-to-a-fresh-one.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1106
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** ba4aef2d

```
> Single-Agent/Sequential note check does not require the {subtask_id}.handover-*.md file name, so a worker's ordinary summary file would be accepted as its note
```

### Entry 2

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 2c779e96

```
> supervisor agent measured stays 21153 in prompt-token-budgets.json and its ARCHITECTURE_CONTRACTS.md mirror while the raise-log and live measure say 21600
```

### Entry 3

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 719a7a3c

```
> Execute Manager note cleanup runs only when handovers[subtask_id] > 0, so a root-level note survives a rejected first handover or worker_handover_max 0
```

### Entry 4

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** f4264c1f

```
> worker-result.md and schema-versioning.md say rule 14 rejects a non-string handover value, but bare scalars are stringified and accepted
```

### Entry 5

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 0e957242

```
> An Execute Manager crash after a chain ends but before Step 5 leaves handover notes that a merge-the-completed-subset resume commits via FINALIZE git add -A in projects not ignoring .worker-summary*.md
```

### Entry 6

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** drift
- **Evidence:** none recorded
- **Key:** f27bdaae

```
> SV-794 and the changelog fragment still say notes are deleted once the chain ends; the rule is now at Step 5 when no worker of the subtask is running
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
