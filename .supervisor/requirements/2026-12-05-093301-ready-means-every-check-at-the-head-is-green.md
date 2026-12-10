# READY means every check at the head is green, not only the required ones

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1130

Source: owner report, 2026-12-05 ("CI is red but LW says all good"), and GitHub issue vikashruhilgit/loomwright#700 (open since 2026-10-24).

**As an** owner who reads Loomwright's final "READY" / "all good" line before merging,
**I want** READY (and the auto-merge gate's CI condition) to mean that no check at the judged head is failing or still running,
**so that** a PR is never declared good, parked `ready_for_release`, or merged while a check is red or pending.

### Problem (checked against origin/main, 8dc8bac)

1. The owned drain judges only the required set. `review-heal-next-step.sh` `rh_read` builds the scoped set as "required ∪ review-producing" (`required_names` from branch protection, plus checks matching `--review-check-pattern`). Every other check in `statusCheckRollup` is read but never judged, so READY can be declared while a non-required check is pending, and stays READY after it fails.
2. `rh_wait` (via `wait-for-checks.sh`) waits only on the same set, so the drain never waits for a slow non-required job (an e2e suite is the common case).
3. The auto-merge gate has the same scope. `automate-helpers.sh` `gate_eval` condition 5 cross-references only the protection payload's required contexts against the rollup when protection exists; only an EMPTY required list reads the whole rollup.
4. Nothing between the drain and the park re-reads the full rollup at the head. #700's timeline: required `ci` green, drain READY at +0:05, non-required `app` failed at +0:07, lane parked `ready_for_release` at +0:56 with `required checks: PASS`, `wave-build` merged the red head at +0:58.

## Acceptance Criteria

**Happy path**
- [ ] Given a PR whose required checks are green and one non-required check is still running, when the drain reaches its terminal round, then it waits for that check (within `check_wait_timeout`) before deciding, and `REVIEW_HEAL_RESULT.checks_waited` lists it.
- [ ] Given a non-required check that ends FAILURE / TIMED_OUT / CANCELLED / ACTION_REQUIRED at the judged head, when the drain decides, then it does not return READY. The red check is handled like a red required check: a fix round when the failure is code-caused, else ESCALATED with a named reason (`non_required_check_failed <name>`).
- [ ] Given every check at the head is SUCCESS, NEUTRAL or SKIPPED, when the drain decides, then today's READY path is unchanged.
- [ ] Given `--auto-merge`, when `gate-eval` evaluates condition 5, then it reads the WHOLE rollup at the live head: any failing, pending or in-progress check parks `checks_not_green` naming the check, whether or not branch protection lists it.
- [ ] Given the GATE step is about to park READY (`awaiting_merge` or a lane's `ready_for_release`), when it runs, then it re-reads `statusCheckRollup` at the head once more and refuses the READY park (`check_red_after_ready <name>` / `check_pending_after_ready <name>`) if anything is not green, so a check that turned red after the drain is caught.

**Owner control**
- [ ] Given `.supervisor/config.json` `ignore_checks: ["<name>", …]`, when any of the reads above judges the rollup, then a check named there is ignored (a deployment preview, a flaky third-party integration). An ignored check is printed in the result as `ignored: <name>`, never silently dropped.
- [ ] Given `ignore_checks` is malformed (not an array of non-empty strings), when a read runs, then nothing is ignored and one advisory line names the malformed key (fail toward judging, never toward ignoring).

**Must not change**
- [ ] Branch-protection discovery and `required_checks` (`review-heal-next-step.sh` around line 530) still decide what is REQUIRED for the merge-readiness line; this story only widens what must be green, never narrows it.
- [ ] `review-heal` / `/review-pr` still never merge; the `--auto-merge` gate stays the only executor of `gh pr merge --squash`.

## Non-goals
- #710 (an `escalated` `check_red` park that never re-gates once CI turns green). Different direction; separate item.
- Changing which checks GitHub requires.
- `wave-build` reading per-PR checks itself: a lane can no longer reach `ready_for_release` with a red check, which closes #700's third path.

## Owner decisions
- 2026-12-05 (this session): "green" = every check at the judged head finished and not failing; exceptions only through a named `ignore_checks` list. This is the first item of the batch because auto-merge (item 093304) must not ship on the required-only definition.

## Validation (must pass before merge)
1. **Static — drain:** `bash loomwright/scripts/test-review-heal-next-step.sh` passes, with cases: non-required pending ⇒ waited; non-required red ⇒ not READY; all green ⇒ READY unchanged; `ignore_checks` honoured and printed; malformed `ignore_checks` ⇒ nothing ignored.
2. **Static — gate:** `bash loomwright/scripts/test-automate-helpers.sh` passes with a protected-branch fixture whose non-required check is red ⇒ `PARK: checks_not_green`.
3. **Static — park re-read:** `bash loomwright/scripts/test-automate-next-step.sh` passes with a READY drain result whose rollup turned red ⇒ the park is refused with the named reason.
4. **Static — pre-push:** `bash scripts/ci-local.sh --affected` passes.
5. **Running system:** one `/review-pr --until-mergeable` on a real PR in a repo with a required fast check and a slower non-required check: the result's `checks_waited` names the slow check.

## Priority: MVP

**Rationale:** a correctness gate reporting "all good" on a red PR; prerequisite for any merge automation.

### Dependencies
- Depends on: none
- Blocks: 2026-12-05-093304 (automation profile — auto-merge from config)

## Depends on
none

## Touches
loomwright/scripts/review-heal-next-step.sh
loomwright/scripts/test-review-heal-next-step.sh
loomwright/scripts/wait-for-checks.sh
loomwright/scripts/test-wait-for-checks.sh
loomwright/scripts/automate-helpers.sh
loomwright/scripts/test-automate-helpers.sh
loomwright/scripts/automate-next-step.sh
loomwright/scripts/test-automate-next-step.sh
loomwright/skills/review-heal/SKILL.md
loomwright/skills/automate-loop/modes-and-merge-gate.md
loomwright/docs/RESULT_SCHEMAS.md
changelog.d/ready-means-every-check-green.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-10T12:44:40Z
- **Brief:** .supervisor/jobs/done/2026-12-09-ready-means-every-check-green.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1130
