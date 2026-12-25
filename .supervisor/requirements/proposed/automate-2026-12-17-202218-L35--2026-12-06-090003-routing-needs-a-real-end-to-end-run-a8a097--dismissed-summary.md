# Dismissed findings below the tracking threshold: 2026-12-06-090003-routing-needs-a-real-end-to-end-run (2)

## Status: proposed

- **Run:** automate-2026-12-17-202218-L35
- **Item:** .supervisor/requirements/2026-12-06-090003-routing-needs-a-real-end-to-end-run.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1322
- **Decision:** follow-up

## Depends on
none

## Touches
scripts/smoke-routed-provider.sh

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** de37d748

```
> The comment says every variable the run reads is set here and never inherited, but HOME, CLAUDE_CONFIG_DIR, TMPDIR and PATH are inherited; none affects the confirmation gate.
```

### Entry 2

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** acf3f489

```
> The new PROVIDER_ROUTING.md section mixes path bases: scripts/resolve-routing.sh is plugin-relative while bash scripts/smoke-routed-provider.sh and docs/evidence/ are repo-root paths.
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
