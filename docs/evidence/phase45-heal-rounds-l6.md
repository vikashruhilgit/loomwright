# Phase 4.5 runs to the round cap and ends ESCALATED: findings (L6, PR #1101)

Run: lane L6 of `/automate` run `automate-2026-12-03-052437`, PR https://github.com/vikashruhilgit/loomwright/pull/1101, 2026-12-04. Sources: the lane session's subagent transcripts (three `code-reviewer` reviews and three `general-purpose` fixes), the lane's `.supervisor/heal-rounds/2026-12-04-workers-start-from-a-context-pack.jsonl`, and its `supervisor-result.md`.

## What happened

| round | review | fix | at-floor findings | where the HIGH was |
|---|---|---|---|---|
| 1 | 07:29–07:37 (7.7 min, 33 turns) | 07:38–07:59 (21 min) | HIGH CDPATH, HIGH test assertion, MEDIUM loop inventory | in the worker's commit `102bdec` |
| 2 | 08:01–08:08 (6.4 min, 23 turns) | 08:08–08:11 (3 min) | HIGH `ci-local.sh --wait` does not cover an `--affected` run | in `102bdec` (`agents/worker.md` Step 5) |
| 3 | 08:13–08:24 (10.7 min, 37 turns) | 08:24–08:36 (12 min) | HIGH pack section starves later subtasks at the default cap | in `102bdec` (`clip "$PACKS" "$B_PACKS"`) |

The result was `heal_decision: ESCALATED` with `heal_remaining_issues: 1`. That one issue is round 3's own HIGH, itemised as "fix not re-reviewed (final heal iteration)". It was fixed in `b90ef42`, but no review looked at that fix.

## Answers

**Do fixes introduce new issues?** Not here. Both later HIGHs were already in the worker's original commit (checked with `git show 102bdec:<file>`), and the round records mark both `in_would_scope: false`, meaning they sit in files the previous fix did not touch. Each round found defects that had been in the diff all along.

**Does round 1 under-explore?** Yes, but the cause is not the turn budget and not the pin mutations:
- The pin mutations ran before the reviewer was spawned and were all cached. They cost the review no turns.
- Round 1 stopped at 33 of its 40 turns and round 2 at 23, so the cap did not cut them off. Across every recorded Phase 4.5 review on this machine (378 of them), 116 (31%) end within 4 turns of the cap. The cap adds pressure but is not what drove L6.
- The misses fall into two input classes that `agents/code-reviewer.md` §5's adversarial-repro list never names:
  - **Scale.** Round 1 did probe the size cap, but only with the fixture's 2 subtasks ("caps 500–850 refuse, 900–1500 stay within the cap"). The bug needs 4 or more subtasks at the *default* cap.
  - **A command the diff tells a reader to run.** The new worker rule names `ci-local.sh --wait`, and round 1 only read the wording. It flagged a LOW about a dropped CLAUDE.md pointer but never checked that `--wait` skips `*-affected.log`.

**Would the last fix get a cheap targeted re-review instead of escalating?** Today it gets none. The loop exit escalates whenever the final allowed iteration pushed a fix. Round 3's fix changed 4 of the PR's 13 files. A review limited to those files would have been the only thing between this item and PASS.

## Root cause

The loop treats "a full review of the whole PR comes back clean" as its only way to finish. Each review is a fresh, budget-bounded sample of a diff that holds more defects than one sample finds. So round N+1 keeps finding defects that were there from the start, not regressions from round N's fix. The loop then runs out of rounds, and the last fix can only escalate, because nothing in the protocol reviews it.

Across the 14 Phase 4.5 runs with round records on this machine, 6 reached the 3-round cap.

## Fix (this PR)

1. **Final-fix verification** (`skills/self-heal-advisory/SKILL.md`, Loop exit). When the cap is reached right after a fix was pushed and no held human item waits, the loop runs one more review limited to the files that fix changed. It reuses the existing `heal-review-scope.sh scope` helper and the HEAL RE-REVIEW SCOPE line in every mode, writes the round record as `mode: files` so the shadow report never counts it, and never runs a fix after it.
   - Clean ⇒ PASS.
   - Not clean ⇒ ESCALATED, with that review's findings itemised as real findings instead of "unconfirmed".
   - The helper cannot scope ⇒ today's exit, unchanged.

   This is the same executing lens, scoped to what no review has seen. It is not a new lens or a new pass over the PR.
2. **Two missing repro classes** (`agents/code-reviewer.md` §5). Drive a cap, budget or limit with as many items as a real input carries, at the default value. For a command, flag or path the diff tells a reader to run, confirm it does what the text says for that case.

## Not changed, and why

- **Rounds ≥ 2 still re-review the whole PR.** Narrowing them to the last fix's files (`heal_review_scope: files`) is the biggest time lever. `--shadow-report` over the main checkout's records estimates about 45 review-minutes saved, but in 17 of 46 findings from rounds ≥ 2 the issue sat outside the last fix's files, so those rounds would not have reported it. Under the documented rule only the owner promotes `files`, from that report.
- **The reviewer's 40-turn cap is unchanged.** L6's reviews were not cut off by it.
- **Fix time is still dominated by tests.** Fix 1 spent about 10 minutes on `ci-local.sh --affected` while other lanes ran, and fixes 2 and 3 spent about 2 and 3 minutes. That is test runtime, not loop design.
