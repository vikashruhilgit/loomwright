# Dismissed findings below the tracking threshold: 2026-12-05-093306-capabilities-declare-host-callable-reports-and-actions (2)

## Status: proposed

- **Run:** automate-2026-12-09-005520-L16
- **Item:** .supervisor/requirements/2026-12-05-093306-capabilities-declare-host-callable-reports-and-actions.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1193
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 0
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** nit
- **Evidence:** none recorded
- **Key:** 6cd76f2d

```
> cmd_get_json can print a second error object (error: the profile could not be encoded) that the header's get --json SUBCOMMANDS entry does not document; only the jq-unavailable constant is listed. Practically unreachable.
```

### Entry 2

- **Round:** 1
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** c080894f

```
> ap_value --json ignores ap_value_json exit status, so an invalid future default would silently emit an empty value instead of failing
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
