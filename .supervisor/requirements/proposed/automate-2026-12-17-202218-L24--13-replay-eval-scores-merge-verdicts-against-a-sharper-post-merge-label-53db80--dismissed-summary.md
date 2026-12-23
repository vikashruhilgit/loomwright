# Dismissed findings below the tracking threshold: 13-replay-eval-scores-merge-verdicts-against-a-sharper-post-merge-label (4)

## Status: proposed

- **Run:** automate-2026-12-17-202218-L24
- **Item:** .supervisor/requirements/archive-approved/13-replay-eval-scores-merge-verdicts-against-a-sharper-post-merge-label.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1291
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
- **Key:** 4520333b

```
> outcome-label.sh: `for p in $prs` word-splits and glob-expands the PR arguments against the caller's cwd before the digits-only check (`outcome-label.sh '*'` from a directory holding a file named 7 labels PR 7)
```

### Entry 2

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 11a37ea0

```
> outcome-label.sh: the unquoted revert pattern has no optional trailing ' (#M)', so a revert PR squashed as 'revert: feat: d (#13) (#14)' labels #13 follow_up_fix/line_overlap instead of reverted (still bad); with --merge-sha it is reverted
```

### Entry 3

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 6b8aab02

```
> replay-eval-result.md / outcome-label.sh header: landing_unclaimed is described only as a rebase merge; a GitHub squash whose title was edited to drop (#N) also lands there (conservative unknown, reason text imprecise)
```

### Entry 4

- **Round:** 3
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** already-addressed in commit 4fb21c6d
- **Evidence:** commit 4fb21c6d broadened the header at loomwright/scripts/outcome-label.sh:51
- **Key:** 8e7cc78c

```
> outcome-label.sh header documents git_unavailable too narrowly
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
