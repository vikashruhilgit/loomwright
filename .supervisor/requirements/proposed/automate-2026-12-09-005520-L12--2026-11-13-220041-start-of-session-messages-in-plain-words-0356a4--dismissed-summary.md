# Dismissed findings below the tracking threshold: 2026-11-13-220041-start-of-session-messages-in-plain-words (3)

## Status: proposed

- **Run:** automate-2026-12-09-005520-L12
- **Item:** .supervisor/requirements/2026-11-13-220041-start-of-session-messages-in-plain-words.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1180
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
- **Key:** 8ec67f7c

```
> HOOKS.md and the changelog fragment say the startup envelope keeps every other block in full; startup_arm_emit also has a last-resort head -c cut that can cut other blocks when they alone pass 8000 characters, so the docs claim more than the code does.
```

### Entry 2

- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 7faa3a0d

```
> When orphan rows are dropped from the end, a row carrying salvage: N files can be hidden while the salvage trailer still tells the owner to save the marked folder first; the '… and k more' line points at git worktree list, which does not show the salvage mark.
```

### Entry 3

- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 2a01ed07

```
> The changelog fragment's test list (and the evidence file's prose) says the size bound is covered by (sb1)–(sb3); fix iteration 1 added (sb4)–(sb6), so both restated lists are incomplete.
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
