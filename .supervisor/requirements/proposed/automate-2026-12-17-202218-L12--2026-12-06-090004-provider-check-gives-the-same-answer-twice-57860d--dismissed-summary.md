# Dismissed findings below the tracking threshold: 2026-12-06-090004-provider-check-gives-the-same-answer-twice (6)

## Status: proposed

- **Run:** automate-2026-12-17-202218-L12
- **Item:** .supervisor/requirements/2026-12-06-090004-provider-check-gives-the-same-answer-twice.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1271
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
- **Key:** d9fe369f

```
> A cache-write failure at the final write or rename prints its 'not recorded' note after the rows, not in the header
```

### Entry 2

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** drift
- **Evidence:** none recorded
- **Key:** b05a47ac

```
> commands/setup.md called providers status read-only though its check now writes the verdict cache
```

### Entry 3

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 0abaaf2c

```
> LOOMWRIGHT_PROVIDER_VERDICT_REUSE_MINUTES has no upper bound; very large values overflow N*60
```

### Entry 4

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 8d269b4d

```
> The reuse key (name + providers dir + CLI version + age) ignores edits to provider-<name>.sh inside the window
```

### Entry 5

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 1296a29d

```
> The /tmp test cache file is removed only inline, not in cleanup(); its skip message can name the wrong reason
```

### Entry 6

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 9634e319

```
> The owner re-checks after mkdir and before the rename have no test (an id shim on PATH could pin them)
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
