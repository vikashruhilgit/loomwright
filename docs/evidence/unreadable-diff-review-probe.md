# Evidence: a review that could not read the diff never counts as a clean pass

Question: if a review seat's diff read fails (the diff command exits non-zero, or it returns empty for a PR
that has changed files), can the seat still end as a clean PASS / READY in `/review-pr` or in Supervisor
Phase 4.5? Recorded 2026-12-25 on macOS (Darwin 25.6.0) on branch `feature/unreadable-diff-never-clean-pass`
over base `2a031d02`. The probe is `loomwright/scripts/test-unreadable-diff-review.sh`, and every outcome below
is one of its assertions.

**Which branch applied:** the probe found seats that could end green, so the fixes were made (AC2–AC5), not the
regression-test-only branch (AC6).

## How the probe drives each seat

No seam can make a spawned reviewer's diff read fail, so the probe takes the requirement's fallback. It feeds
recorded reviewer outputs into the layers that decide what a review's output becomes:

| Seat | Decided by | How the probe drives it |
|---|---|---|
| Validator | `loomwright/scripts/validate-code-review-result.py` (the SubagentStop hook, the `Stop` hook, and `--raw` on every routed seat) | each recorded block on stdin to `--raw` |
| `/review-pr` default loop | **prose**: `loomwright/skills/review-heal/SKILL.md`, the `loop_decision` lines of the loop | the deciding lines are pinned in order, and the mapping they state is applied to each block the validator lets through |
| `--until-mergeable` fallback review | `loomwright/scripts/review-heal-next-step.sh` (`rh_fallback`, its `then:` text) | the real driver in a sandbox with the stubs from the `fallback-no-review-lens` golden case (no review lens posted, so one fallback spawn), answered with the report the spawn's `then:` text gives for that review |
| Phase 4.5 loop | **prose**: `loomwright/skills/self-heal-advisory/SKILL.md`, the `iter_decision` branches | pinned and applied like the default loop |
| Reviewer prompt | **prose**: `loomwright/agents/code-reviewer.md` | the decision-matrix row and the §"Environment-Blocked Reviews" lines that make an unreadable diff `NEEDS_HUMAN` are pinned |

A block the validator rejects never reaches a loop. On SubagentStop the reviewer must re-emit it, and on a
routed seat a failed validation falls back to the Claude Task.

## Inputs (recorded stopped-review outputs)

| Input | What it is |
|---|---|
| `env_nh` | the reviewer prompt's own environment-blocked example, read from `agents/code-reviewer.md` — `NEEDS_HUMAN`, one BLOCKING `file: environment` issue with `needs_human: true` |
| `empty_pass` | the PASS a reviewer returns after reading an EMPTY diff ("no changes"), no issue |
| `pass_env_nh` | PASS carrying a BLOCKING `file: environment` issue marked `needs_human: true` |
| `pass_env` | PASS carrying the same issue with no `needs_human` key (the open case) |
| `pass_env_low` | the same as `pass_env` at LOW severity (the variant a loop reads as a clean PASS) |
| `fail_env` | FAIL carrying the same unmarked issue |
| `clean_pass` / `pass_low` | controls: a review that read a non-empty diff, with no issue / one LOW code finding |

## Outcomes, before and after

"Before" is the probe run on a copy of the plugin with the five changed files restored from base `2a031d02`.
"After" is this branch.

| Seat | Input | Before (base) | After (this branch) |
|---|---|---|---|
| Validator | `env_nh` | allow | allow |
| Validator | `empty_pass` | allow | allow (a block cannot show that the diff was empty, so the reviewer prompt guards this case) |
| Validator | `pass_env_nh` | block, v3 rule o | block, v3 rule o |
| Validator | `pass_env` | **allow** | block, v3 rule q |
| Validator | `pass_env_low` | **allow** | block, v3 rule q |
| Validator | `fail_env` | **allow** | block, v3 rule q |
| Validator | `pass_env_low` with `file: Environment` (capitalised) | **allow** | block, v3 rule q (the sentinel is matched in any letter case) |
| Validator | `clean_pass`, `pass_low` | allow | allow |
| `/review-pr` loop | `env_nh` | ESCALATED | ESCALATED |
| `/review-pr` loop | `empty_pass` | **PASS** | PASS if a reviewer still emits it, but the reviewer prompt now returns `env_nh` for an empty diff with changed files, which ends ESCALATED |
| `/review-pr` loop | `pass_env`, `fail_env` | a fix round for an environment problem | not reached (validator) |
| `/review-pr` loop | `pass_env_low` | **PASS** | not reached (validator) |
| `/review-pr` loop | `clean_pass`, `pass_low` | PASS | PASS |
| Fallback review | `empty_pass` / `clean_pass`, report `[]` | **READY** | READY (`empty_pass` is closed by the reviewer prompt, as above) |
| Fallback review | `env_nh`, the `then:` text's literal template (confirmed, `auto_fixable: true`) | a fix worker is spawned for an environment problem | the same report still spawns one, but the `then:` text no longer gives it |
| Fallback review | `env_nh`, `[]` ("found no new issue" — the text had no NEEDS_HUMAN branch) | **READY** | the `then:` text now says `never []` for a NEEDS_HUMAN review |
| Fallback review | `env_nh`, each `needs_human` issue confirmed, `auto_fixable: false` | ESCALATED (the driver's existing confirmed-not-auto-fixable branch), but nothing told the main thread to send it | ESCALATED, and the `then:` text now says to send it |
| Phase 4.5 | `env_nh` | ESCALATED, but the comment did not say the PR was not reviewed | ESCALATED, and the comment opens by saying the PR was not reviewed and why |
| Phase 4.5 | `empty_pass` | **PASS** | as for the `/review-pr` loop: the reviewer prompt makes it `env_nh` |
| Phase 4.5 | `pass_env`, `fail_env` | a fix round | not reached (validator) |
| Phase 4.5 | `pass_env_low` | **PASS** | not reached (validator) |
| Phase 4.5 | `clean_pass`, `pass_low` | PASS | PASS |
| Reviewer prompt | an empty diff with changed files | **nothing said it is unreadable**, so a PASS ("no changes") was allowed | `NEEDS_HUMAN` under §"Environment-Blocked Reviews", never `PASS`; the issue's `description` and the `summary` say the diff could not be read |

Rows in bold could end green on a failed diff read.

## The fixes (one per green seat)

- **Reviewer prompt** (`loomwright/agents/code-reviewer.md` §"Environment-Blocked Reviews"): a diff command that
  exits non-zero, or one that `returns empty while` the same scope's changed-file list is non-empty, is an
  unreadable diff. The reviewer returns `NEEDS_HUMAN`, never `PASS`.
- **Validator** (`validate-code-review-result.py`, new v3 rule q, listed in
  `loomwright/docs/result-schemas/code-review-result.md`): a `file: environment` issue is allowed only under
  `decision: NEEDS_HUMAN`. No new decision value: `VALID_DECISION` is still `("PASS", "FAIL", "NEEDS_HUMAN")`.
- **Drain fallback** (`review-heal-next-step.sh`, one more sentence on the fallback spawn's `then:` text): a
  NEEDS_HUMAN review's `needs_human` issues are reported confirmed with `auto_fixable: false — never []`. The
  four fallback golden cases' `expected.out` were regenerated, and each differs from base only by that sentence.
- **Phase 4.5** (`loomwright/skills/self-heal-advisory/SKILL.md`, the NEEDS_HUMAN branch's escalation comment):
  a `file: environment` item opens the comment, saying the PR was not reviewed and why. The branch logic and
  the reviewer spawn prompt are unchanged, so `fixtures/phase45-reviewer-prompt-base.txt` stays byte-identical.
- Not changed: `.github/workflows/claude-code-review.yml` (AC8), `loomwright/docs/RESULT_SCHEMAS.md` (no
  decision or reason value changed), and `loomwright/skills/review-heal/SKILL.md` (the default loop already maps
  NEEDS_HUMAN to ESCALATED, which the probe pins).

## Limits

- No spawned reviewer was made to hit a real failing `git diff`. The reviewer-prompt seat is prose, so the
  probe proves only that the rule is written, not that a model follows it. The validator cannot back it up
  for an empty diff, because a `PASS` with no issue looks the same whether the diff was empty or clean.
- The `/review-pr` and Phase 4.5 mappings are prose. The probe pins the lines that decide them and applies the
  mapping those lines state; it does not run either loop.
- Rule q is on the v3 path only. A legacy `schema_version: 2` block is not checked for it (the reviewer emits v3).

## Commands

```
bash loomwright/scripts/test-unreadable-diff-review.sh              # after: PASS: 40 FAIL: 0
# before: the same test on a scratch copy of loomwright/ with the five changed files restored from base
#   (git show 2a031d02:loomwright/<file> > <copy>/loomwright/<file>) — PASS: 22 FAIL: 18, the rows in bold above
python3 loomwright/scripts/validate-code-review-result.py --raw < <block file>   # the validator rows
bash loomwright/scripts/test-review-heal-next-step.sh --all         # leg G: the regenerated fallback goldens
bash loomwright/scripts/test-validate-code-review-result.sh
bash loomwright/scripts/test-heal-review-scope-seam.sh
bash loomwright/scripts/test-contract-impact-lens.sh
bash loomwright/scripts/test-brief-conformance-seam.sh
```

Each one-line delete in the brief's Pin mutations table (`(v3 rule q)`, `auto_fixable: false — never []`,
`returns empty while`, `the PR was not reviewed`, `| Environment prevents a normal review (diff unreadable`),
applied to a scratch copy of the plugin, turns the probe red.
