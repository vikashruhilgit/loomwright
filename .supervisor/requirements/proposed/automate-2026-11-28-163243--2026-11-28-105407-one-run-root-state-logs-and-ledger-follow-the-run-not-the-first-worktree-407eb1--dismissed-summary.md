# Dismissed findings below the tracking threshold: 2026-11-28-105407-one-run-root-state-logs-and-ledger-follow-the-run-not-the-first-worktree (5)

## Status: proposed

- **Run:** automate-2026-11-28-163243
- **Item:** .supervisor/requirements/2026-11-28-105407-one-run-root-state-logs-and-ledger-follow-the-run-not-the-first-worktree.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1016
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
- **Key:** ef8e6074

```
> hook-dispatch-on-pr-create.sh: run_root_link_dangling stderr line swallowed by emit_pr_created >/dev/null 2>&1 (AC11 named-line clause)
```

### Entry 2

- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** d0fa3a9b

```
> check-children-settled.sh re-anchors only the repo-shaped relative --log; D5 says any relative off-mode --log
```

### Entry 3

- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** af48561c

```
> test-supervisor-next-step.sh leg_scripts_unchanged re-scope is weaker for future branches (mv/tee/cp marker writes, agent_identity/session_end joins)
```

### Entry 4

- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 1f7f0b4a

```
> host-mode.sh ONE ROOT RULE header still says emitters anchor where loom_main_root prints
```

### Entry 5

- **Round:** 1
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 4bc9bb64

```
> Run root contract paragraph / evidence Honest limits do not state that host mode keeps one gate dir per repo
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
