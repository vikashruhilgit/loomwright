# The review-and-fix loop honours the repo's routing for its fixes

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1306

Source: Claude-vs-Grok A/B, 2026-12-05 (clone `lw-ab-grok`, PR vikashruhilgit/loomwright#1112). Tracker: `_BACKLOG-2026-12-06-090000-routing-and-ab-findings.md`.

**As an** owner who routes the code-writing steps to another AI,
**I want** the detached review-and-fix loop (until-mergeable drain) to use that routing for every fix it pushes,
**so that** a PR that says "written by <provider>" really was, and a routed run never silently falls back to Claude.

### Problem (evidence: `lw-ab-grok/.supervisor/ab-log.md`)

1. The clone's `.supervisor/config.json` routed `drain_fix` to `grok:grok-4.7` (strict). The `gh pr create` hook dispatched the drain on #1112 with `regime=permissive_refused`, logged as review-only.
2. The drain still pushed 3 fix commits (`3e452411`, `7ae6262d`, `797ab5e2`). Its log has no `Write seat:` line and no `write-run.sh` artifacts, so Claude wrote them.
3. Two contradictions to explain: a review-only regime pushed fixes, and a strict `drain_fix` seat produced Claude edits.
4. Leading hypothesis, unverified: the drain runs in its own worktree, where the gitignored `.supervisor/config.json` does not exist (see memory "gitignored scratch absent in worktrees"). So `resolve-routing.sh seat drain_fix` there resolves `claude`, from `default`. The first step of this item is to confirm or refute that hypothesis from the drain's own log and marker.

## Acceptance Criteria

- [ ] The root cause is named with evidence (the drain's resolved `drain_fix` seat, its cwd, and the config it read) in the PR body.
- [ ] A drain dispatched for a repo whose config routes `drain_fix` resolves the same seat, whether it runs in the main checkout or its own worktree, and whichever dispatch path started it (step 5.5 or the `gh pr create` hook).
- [ ] A drain whose regime is review-only pushes nothing. A test pins that no fix commit is made under `permissive_refused`.
- [ ] Every drain logs one `seat_routing drain_fix provider=<p> source=<config|route|default> cwd=<dir>` line, so authorship can be read back.
- [ ] Tests: a fixture repo with `drain_fix` routed and the drain run from a worktree resolves the routed provider. The review-only regime makes zero pushes.

## Non-goals
- The time limit (`2026-12-05-203001`) and the settings-file and authorship fixes (`2026-12-05-203000`, PR #1115).

## Owner decisions
- 2026-12-06: the owner decided to fix every finding before rerunning the Claude-vs-Grok comparison; this item is required before the rerun.

## Assumptions
- Defect evidence: observed — `lw-ab-grok/.supervisor/ab-log.md` lines of 2026-12-05T16:29Z–17:47Z (3 drain commits on #1112 with no write seat); the worktree-config cause is a hypothesis, checked as the first step.

## Validation (must pass before merge)
1. `bash loomwright/scripts/test-dispatch-pr-review.sh`, `bash loomwright/scripts/test-resolve-routing.sh`.
2. Pre-push: `bash scripts/ci-local.sh --affected`.

## Priority: MVP

## Depends on
2026-12-05-203000-routed-write-seats-run-or-say-blocked-and-the-provider-writes-the-code.md

## Touches
loomwright/scripts/dispatch-pr-review.sh
loomwright/scripts/test-dispatch-pr-review.sh
loomwright/skills/review-heal/SKILL.md
loomwright/scripts/resolve-routing.sh
loomwright/scripts/test-resolve-routing.sh
changelog.d/review-loop-honours-routing.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-24T06:15:20Z
- **Brief:** .supervisor/jobs/done/2026-12-23-review-loop-honours-the-repos-routing.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1306
