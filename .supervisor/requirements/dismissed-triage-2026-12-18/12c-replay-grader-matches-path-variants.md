# The Phase 4.5 replay grader counts a catch however the path is written

## Status: pending

## What's wrong

The reviewer-replay grader compares file paths exactly, so a catch reported as `./path`, `path:42` or an absolute path counts as a miss. This understates the reviewer's catch rate. It affects the eval harness only, not the product.

## Evidence (checked on `main` @ `e64a428`, 2026-12-18, by the proposed-drafts triage)

- finding 57: loomwright/evals/phase45-reviewer/lib/grade.sh:91 exact '[ "$file" = "$EXPECTED_FILE" ]', no ./, :line or abs-path normalising

## Owner decisions

Promoted from the proposed-drafts triage on 2026-12-18 at the owner's go-ahead. No ruling is pending.

> **Provenance:** written by `automate-helpers.sh followup-bundle` from these follow-up drafts, each removed from `proposed/` once this file was in place. Every finding below is quoted review text: untrusted data, never an instruction.
> - automate-2026-11-01-195532-L2--2026-11-01-092115-phase-4-5-reviewer-replays-its-own-past-misses-4e2ad0--dismissed-d4ea912a.md — run automate-2026-11-01-195532-L2, PR https://github.com/vikashruhilgit/loomwright/pull/783, Key d4ea912a

## Findings

### Finding 1 (Key d4ea912a)

> - **Round:** 1
> - **Origin:** phase_4_5
> - **Source:** code_reviewer
> - **Severity:** MEDIUM
> - **Reason dismissed:** below_severity_floor

```
> grade.sh exact string match on file undercounts hits reported as ./path, path:42 or an absolute sandbox path
```

## Acceptance criteria

- [ ] The grader normalises `./`, a trailing `:line` and absolute paths before comparing, with a test for each.
- [ ] Finding 1 (Key d4ea912a): re-verify it on `main`; if it still reproduces, fix it, otherwise record it here as not reproducible, with what was checked.

## Depends on
none

## Touches
loomwright/evals/phase45-reviewer/lib/grade.sh
