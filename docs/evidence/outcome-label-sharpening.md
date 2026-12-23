# Outcome label sharpening: the line-level label against the frozen `durable` label

Evidence for requirement `13-replay-eval-scores-merge-verdicts-against-a-sharper-post-merge-label`.
This file carries **label rates only, never a gate score**: it compares how often two post-merge labels call
the same merged PRs bad. It does not score the trusted-merge gate.

- **Old label:** `loomwright/scripts/build-loop-evidence.sh`, its `durable` column (unchanged, byte-identical to
  main). A run is "not durable" when any fix-style commit (`^([Rr]evert|fix|Fix|hotfix)`) inside 14 days touches
  any FILE the landing touched.
- **New label:** `loomwright/scripts/outcome-label.sh`. A PR is bad only when a commit in its 14-day window
  reverts its landing (`reverted`), or has a fix-style subject and either names `#N` (`follow_up_fix` /
  `names_pr`) or rewrites a line the PR wrote, outside the hot files in `loomwright/docs/outcome-label-ignore.json`
  (`follow_up_fix` / `line_overlap`). Same fix-style pattern and window as the old label, so the two differ only
  in the line rule, the `#N` rule, the revert rule and the ignore list.

## Validation 4: the label discriminates on this repo

Verdict: PASS for 13-replay-eval-scores-merge-verdicts-against-a-sharper-post-merge-label Validation 4

- **HEAD:** `f7e5557a70717c2167cbd8e34856ab26a039e878` (both commands read this one history).
- **Date:** 2026-12-23T03:17:22Z. The new label ran with `--now 1797995842` (that instant); the old builder reads
  the clock itself and ran within the same minute. Every window involved closed weeks earlier, so no PR is
  `pending` under either label.
- **PRs:** the `pr_url` values of the `session_end` runs behind `build-loop-evidence.sh`, read from the
  owner's original checkout's `.supervisor/` (the state dir the requirement's count came from). Of 106 runs, 20
  have no `pr_url` and 1 has no landing in history; the other **85 runs** have an old `durable` verdict
  (`yes` or `no`), one PR each, no PR repeated. Those 85 PRs are the set both labels were run on.

### Result

| | old `durable` | new `label` |
|---|---|---|
| PRs | 85 | 85 |
| bad | 73 (not durable) | 41 (`follow_up_fix` 41, all `line_overlap`; `reverted` 0) |
| good | 12 (durable) | 43 (`stayed`) |
| neither | 0 | 1 (`unknown` / `landing_not_found`: #222) |
| **bad rate** | **73/85** | **41/84** |
| largest number of PRs one commit decides | 7 (`4f855bb`) | 2 |

Cross-tab over the same 85 PRs: 41 are bad under both, 31 the old label called not durable are `stayed` under
the new label, 1 old "not durable" is `unknown`, and the 12 old "durable" are all `stayed`. The new label calls
no PR bad that the old one called durable.

**Per-commit clusters** (a commit that decides more than one PR):

- Old (`durable = no (follow-up fix <sha> …)`): `4f855bb`×7, `1b9188c`×5, `daba373`×5, `4ad9a7e`×4,
  `42265f2`×3, and `2fdba52`, `6316b73`, `9c360bd`, `a755bba`, `e3f523b` ×2 each.
- New (`--summary` `clusters`): `54b4b39` (#319, #365), `5dd4601` (#434, #440), `60866f4` (#288, #314), 2 each.
- **`4f855bb`** (the v14.39.0 release commit touching `CHANGELOG.md`, `CLAUDE.md`, `plugin.json`,
  `marketplace.json`): still clusters under the old label (7 PRs) at this HEAD; decides **0** PRs under the new
  label.
- **`660fddd`** (the 25-file mechanical fix of 2026-11-09): decides **0** PRs under either label at this HEAD.
  The old label walks each window's fix-style commits newest first, stops at the first file overlap and reads
  at most 50 of them. Five of the PRs whose windows hold `660fddd` share a file with it (#746, #752, #770, #816,
  #820), and each is now decided by a later commit (2026-11-10 to 2026-11-18). For #818 `660fddd` is the 95th of
  139 candidates, past the 50 read, so the old label calls it durable.

### How to read it (honest limits)

- **The old count moved** from the requirement's 49/57 (2026-11-09) to 73/85 here because the state dir has
  gained runs since; the rate is the comparison, re-read at this HEAD as the validation asks.
- **Spot-checked hits are real line overlaps.** #1116's `39ef651` ("automate-item record sends only the pass's
  phase sessions") rewrites lines `automate-next-step.sh` got from #1116's own branch commits; #770's
  `f75a307` (the repo-wide mkdir-to-O_EXCL lock sweep) rewrites lock lines `write-run.sh` got from #770.
  The second is a sweep, not a fix aimed at #770: the label counts lines a later fix rewrote, not intent, so a wide
  sweep still counts once per PR whose lines it rewrites. It no longer counts a PR whose only overlap is a hot
  shared file or a line someone else wrote.
- **#222 is `unknown`, not guessed.** Its `Merge pull request #222` commit is reachable from HEAD but not on its
  first-parent line, and no first-parent commit claims `(#222)`, so the new label reports
  `landing_not_found`. The old label found it through any-parent history.
- **Under-counting stays possible.** A follow-up with a non-fix subject, or one that only inserts lines, is not
  counted (the requirement's PO defaults). `by`, `evidence_sha` and `--summary` keep every bad label
  inspectable.

### Reproduce

The old builder reads the git history of the directory that contains its state dir, so both labels were run in a
scratch clone of this repo checked out at HEAD, with copies of the three inputs the builder reads (`logs/`,
`postmortem/`, `heal-signal/`) placed in its `.supervisor/`. Nothing was written to either real checkout. The
run-to-PR mapping is the builder's own phase-1/phase-2 dedupe (newest `ts` per `pr_url`), taken in the builder's
row order. The run labels match its `--jsonl` `run` lines one for one.

```
git clone -q <this repo> <scratch>/repo && git -C <scratch>/repo checkout -q --detach f7e5557a70717c2167cbd8e34856ab26a039e878
mkdir -p <scratch>/repo/.supervisor && cp -R <state-dir>/{logs,postmortem,heal-signal} <scratch>/repo/.supervisor/
bash loomwright/scripts/build-loop-evidence.sh --state-dir <scratch>/repo/.supervisor --jsonl
bash loomwright/scripts/outcome-label.sh --root <scratch>/repo --base HEAD --now 1797995842 --summary <PRs below>
bash loomwright/scripts/outcome-label.sh --root <scratch>/repo --base HEAD --now 1797995842 <PRs below>
```

PR list (85): 7 12 26 27 28 35 39 45 54 61 66 69 76 77 82 89 95 96 98 99 102 103 104 105 186 215 217 219 220 222 223 272 288 294 314 319 327 365 426 434 440 455 528 533 542 555 713 741 746 752 764 770 816 818 820 822 830 852 863 865 873 875 876 880 891 895 905 912 916 924 938 939 944 946 950 954 999 1004 1007 1008 1009 1011 1021 1034 1116

### Per PR

| PR | old `durable` | new `label` |
|---|---|---|
| #7 | yes | stayed |
| #12 | yes | stayed |
| #26 | no (`c636629`) | stayed |
| #27 | no (`9c360bd`) | stayed |
| #28 | no (`9c360bd`) | follow_up_fix / line_overlap (`04b79d4`) |
| #35 | no (`4f855bb`) | follow_up_fix / line_overlap (`68bca8e`) |
| #39 | no (`4f855bb`) | stayed |
| #45 | no (`4f855bb`) | follow_up_fix / line_overlap (`b748060`) |
| #54 | no (`4f855bb`) | stayed |
| #61 | no (`4f855bb`) | stayed |
| #66 | no (`4f855bb`) | stayed |
| #69 | no (`4f855bb`) | follow_up_fix / line_overlap (`9c360bd`) |
| #76 | yes | stayed |
| #77 | yes | stayed |
| #82 | yes | stayed |
| #89 | yes | stayed |
| #95 | no (`e3f523b`) | stayed |
| #96 | no (`3389117`) | stayed |
| #98 | no (`de24cc3`) | stayed |
| #99 | no (`e3f523b`) | stayed |
| #102 | no (`4373f45`) | stayed |
| #103 | no (`1ac246a`) | follow_up_fix / line_overlap (`e3f523b`) |
| #104 | no (`335cd79`) | follow_up_fix / line_overlap (`6108756`) |
| #105 | yes | stayed |
| #186 | no (`f8f4ac8`) | follow_up_fix / line_overlap (`3a5f22b`) |
| #215 | no (`7278123`) | stayed |
| #217 | no (`6316b73`) | follow_up_fix / line_overlap (`508b4e4`) |
| #219 | no (`6316b73`) | follow_up_fix / line_overlap (`5907202`) |
| #220 | no (`03af207`) | stayed |
| #222 | no (`5ec599e`) | unknown / landing_not_found |
| #223 | no (`a01f1b0`) | follow_up_fix / line_overlap (`0761c94`) |
| #272 | no (`01fcd5f`) | follow_up_fix / line_overlap (`ae8fe1a`) |
| #288 | no (`8993d5b`) | follow_up_fix / line_overlap (`60866f4`) |
| #294 | no (`cc3cba2`) | follow_up_fix / line_overlap (`f96ff5a`) |
| #314 | no (`35b8303`) | follow_up_fix / line_overlap (`60866f4`) |
| #319 | no (`403f3ab`) | follow_up_fix / line_overlap (`54b4b39`) |
| #327 | no (`fa89438`) | follow_up_fix / line_overlap (`d53f6fe`) |
| #365 | no (`febc378`) | follow_up_fix / line_overlap (`54b4b39`) |
| #426 | no (`b7a26c2`) | follow_up_fix / line_overlap (`e98f04d`) |
| #434 | no (`75048a9`) | follow_up_fix / line_overlap (`5dd4601`) |
| #440 | no (`2fdba52`) | follow_up_fix / line_overlap (`5dd4601`) |
| #455 | no (`2fdba52`) | follow_up_fix / line_overlap (`01fcd5f`) |
| #528 | no (`1582fc6`) | follow_up_fix / line_overlap (`cb5b07c`) |
| #533 | yes | stayed |
| #542 | no (`257fddb`) | follow_up_fix / line_overlap (`b6fdd05`) |
| #555 | no (`46ac260`) | follow_up_fix / line_overlap (`c272255`) |
| #713 | no (`58424f6`) | stayed |
| #741 | no (`d7ab518`) | stayed |
| #746 | no (`0ca68e8`) | follow_up_fix / line_overlap (`494f318`) |
| #752 | no (`5bbd786`) | stayed |
| #764 | no (`166b83b`) | stayed |
| #770 | no (`1f830a2`) | follow_up_fix / line_overlap (`f75a307`) |
| #816 | no (`6a41571`) | follow_up_fix / line_overlap (`b7ae789`) |
| #818 | yes | stayed |
| #820 | no (`8233f3f`) | stayed |
| #822 | no (`42265f2`) | follow_up_fix / line_overlap (`b9361fe`) |
| #830 | no (`42265f2`) | stayed |
| #852 | no (`fbb6a29`) | stayed |
| #863 | no (`1b9188c`) | stayed |
| #865 | no (`4ad9a7e`) | follow_up_fix / line_overlap (`8233f3f`) |
| #873 | no (`4ad9a7e`) | stayed |
| #875 | no (`4ad9a7e`) | follow_up_fix / line_overlap (`9dfc237`) |
| #876 | no (`1b9188c`) | stayed |
| #880 | no (`4ad9a7e`) | stayed |
| #891 | no (`42265f2`) | stayed |
| #895 | no (`1b9188c`) | follow_up_fix / line_overlap (`f07d7d6`) |
| #905 | yes | stayed |
| #912 | no (`daba373`) | stayed |
| #916 | no (`daba373`) | follow_up_fix / line_overlap (`388206e`) |
| #924 | no (`daba373`) | follow_up_fix / line_overlap (`988f0e0`) |
| #938 | no (`daba373`) | follow_up_fix / line_overlap (`a739a7a`) |
| #939 | no (`daba373`) | stayed |
| #944 | no (`1b9188c`) | follow_up_fix / line_overlap (`c11445b`) |
| #946 | no (`a755bba`) | stayed |
| #950 | no (`1b9188c`) | stayed |
| #954 | no (`a755bba`) | follow_up_fix / line_overlap (`f9d5f9f`) |
| #999 | no (`e5c7e51`) | stayed |
| #1004 | yes | stayed |
| #1007 | no (`28da4b5`) | stayed |
| #1008 | yes | stayed |
| #1009 | no (`03da12d`) | follow_up_fix / line_overlap (`02edc06`) |
| #1011 | no (`06ae239`) | follow_up_fix / line_overlap (`d69f317`) |
| #1021 | no (`a10fffb`) | follow_up_fix / line_overlap (`5cb0ee3`) |
| #1034 | no (`fbba7c8`) | follow_up_fix / line_overlap (`fbba7c8`) |
| #1116 | no (`360c723`) | follow_up_fix / line_overlap (`39ef651`) |

### Output: `build-loop-evidence.sh --jsonl`

```
{"type":"run","era":"pre_rules","run":"v14-20260516-221852","version":"date_fallback:2026-05-16","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"yes","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"7/7","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"2026-06-04-system-twin-foundation.jsonl","version":"date_fallback:2026-06-04","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"no (follow-up fix c636629 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"obsidian-vault","version":"date_fallback:2026-06-04","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"no (follow-up fix 9c360bd touched same files <14d)","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"twin-inline-delta","version":"date_fallback:2026-06-05","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"no (follow-up fix 9c360bd touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"insights-twin-scoreboard","version":"date_fallback:2026-06-07","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"no (follow-up fix 4f855bb touched same files <14d)","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"unknown","run":"m2b-part2-ci-fitness","version":"unknown","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"no (follow-up fix 4f855bb touched same files <14d)","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"6/6","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"pr-postmortem-analyzer","version":"date_fallback:2026-06-09","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"no (follow-up fix 4f855bb touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"setup-observability","version":"14.24.0","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"no (follow-up fix 4f855bb touched same files <14d)","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"7/7","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"learning-loop-phase1-2","version":"14.28.0","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"no (follow-up fix 4f855bb touched same files <14d)","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"7/7","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"auto-2026-06-18-135602","version":"14.33.0","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"no (follow-up fix 4f855bb touched same files <14d)","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"phase4-churn-ledger","version":"14.36.0","landed":"yes","clean":"no (fix_cycles=4)","durable":"no (follow-up fix 4f855bb touched same files <14d)","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"-","fix_cycles":"4","classes":"-","rubric_score":"6/6","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"20260426-004614-supervisor.jsonl","version":"date_fallback:2026-04-26","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"yes","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"review-rigor-and-severity","version":"14.43.0","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"yes","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"8/8","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"automate-learning-e6763b7","version":"14.44.0","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"yes","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"10/10","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"supervisor-handoff-digest.jsonl","version":"14.49.0","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"yes","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"7/7","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"bfea05cf-ee71-4ae5-87e6-25d6993f695f","version":"18.1.2","landed":"yes","clean":"no (review_rounds=1)","durable":"yes","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"4d79809e-c2b1-48e8-ac58-aae03a184d0d","version":"18.1.2","landed":"yes","clean":"yes","durable":"no (follow-up fix 28da4b5 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"0","fix_cycles":"0","classes":"self_heal_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-28-split-part-guards-ci-check","version":"date_fallback:2026-11-28","landed":"yes","clean":"yes","durable":"yes","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"0","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-28-ready-sha-missing-not-head-sha-moved","version":"18.1.2","landed":"yes","clean":"yes","durable":"no (follow-up fix 03da12d touched same files <14d)","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"0","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-28-supervisor-acquire-linked-worktree","version":"18.1.2","landed":"yes","clean":"no (review_rounds=1 heal_iterations=2)","durable":"no (follow-up fix 06ae239 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"2","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"unknown","run":"auto-2026-07-18-143648","version":"unknown","landed":"yes","clean":"no (review_rounds=8)","durable":"no (follow-up fix 4373f45 touched same files <14d)","cheap":"proxy:694536B","heal_iterations":"-","review_rounds":"8","fix_cycles":"0","classes":"quality_gap,convention_mismatch,convention_mismatch,quality_gap,convention_mismatch,quality_gap,quality_gap,convention_mismatch","rubric_score":"7/7","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"81d1e7b2-fff0-4fca-8a7f-46509ac6827b","version":"18.1.2","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix a10fffb touched same files <14d)","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"auto-2026-07-20-140859","version":"date_fallback:2026-07-20","landed":"yes","clean":"no (review_rounds=3)","durable":"no (follow-up fix 1ac246a touched same files <14d)","cheap":"proxy:2810387B","heal_iterations":"-","review_rounds":"3","fix_cycles":"0","classes":"drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"1d6cfb63-10f8-4120-8072-723ddaac5cab","version":"18.1.2","landed":"yes","clean":"no (review_rounds=1 heal_iterations=3)","durable":"no (follow-up fix fbba7c8 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"auto-2026-07-20-205727","version":"date_fallback:2026-07-20","landed":"yes","clean":"no (review_rounds=5 drain_cycle_commits)","durable":"no (follow-up fix 335cd79 touched same files <14d)","cheap":"proxy:2031054B","heal_iterations":"-","review_rounds":"5","fix_cycles":"0","classes":"drain_churn","rubric_score":"6/6","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"prove-the-loop","version":"15.12.0","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"yes","cheap":"proxy:135261814B","heal_iterations":"1","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"6/6","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-12-05-usage-budget-b-record-launch-pad-review-pr","version":"18.8.0","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix 360c723 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"retire-graphify-tier","version":"15.36.0","landed":"no(not_in_history)","clean":"no (heal_iterations=2)","durable":"-","cheap":"insufficient_data","heal_iterations":"2","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"5/5","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"auto-2026-09-05-121712","version":"date_fallback:2026-09-05","landed":"yes","clean":"no (heal_iterations=3)","durable":"no (follow-up fix f8f4ac8 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"8/8","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"brief-conformance-phase45-review","version":"15.68.0","landed":"yes","clean":"no (review_rounds=2)","durable":"no (follow-up fix 7278123 touched same files <14d)","cheap":"proxy:111370330B","heal_iterations":"1","review_rounds":"2","fix_cycles":"0","classes":"drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"auto-2026-09-13-060322","version":"date_fallback:2026-09-13","landed":"yes","clean":"no (review_rounds=3)","durable":"no (follow-up fix 6316b73 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"3","fix_cycles":"0","classes":"drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"auto-2026-09-13-120056","version":"date_fallback:2026-09-13","landed":"yes","clean":"yes","durable":"no (follow-up fix 6316b73 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"0","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"verify-env-contract","version":"15.72.0","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix 03af207 touched same files <14d)","cheap":"proxy:25890351B","heal_iterations":"1","review_rounds":"1","fix_cycles":"0","classes":"drain_churn","rubric_score":"5/5","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"verify-evidence-store","version":"15.72.0","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix 5ec599e touched same files <14d)","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"1","fix_cycles":"0","classes":"drain_churn","rubric_score":"5/5","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"auto-2026-09-14-160719","version":"date_fallback:2026-09-14","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix a01f1b0 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"1","fix_cycles":"0","classes":"drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"automate-followups-01","version":"15.98.0","landed":"yes","clean":"yes","durable":"no (follow-up fix 01fcd5f touched same files <14d)","cheap":"proxy:1049115B","heal_iterations":"0","review_rounds":"0","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"ab5ba810-eb4c-4c80-ad03-e9ce1a6c253b","version":"15.108.1","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix 8993d5b touched same files <14d)","cheap":"proxy:2375695B","heal_iterations":"-","review_rounds":"1","fix_cycles":"0","classes":"drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"auto-2026-09-28-141143","version":"date_fallback:2026-09-28","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix cc3cba2 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"1c7be561-fe22-4637-ba33-1992b8e798dc","version":"date_fallback:2026-09-30","landed":"yes","clean":"no (review_rounds=3 heal_iterations=2)","durable":"no (follow-up fix 35b8303 touched same files <14d)","cheap":"proxy:3627759B","heal_iterations":"2","review_rounds":"3","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"automate-followups-13","version":"15.115.0","landed":"yes","clean":"yes","durable":"no (follow-up fix 403f3ab touched same files <14d)","cheap":"proxy:2631641B","heal_iterations":"1","review_rounds":"0","fix_cycles":"0","classes":"self_heal_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"parallel-automate-01","version":"15.115.0","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix fa89438 touched same files <14d)","cheap":"proxy:1550053B","heal_iterations":"-","review_rounds":"1","fix_cycles":"0","classes":"drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"parallel-automate-04","version":"15.119.2","landed":"yes","clean":"no (review_rounds=2 heal_iterations=2)","durable":"no (follow-up fix febc378 touched same files <14d)","cheap":"proxy:3931710B","heal_iterations":"2","review_rounds":"2","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"pa05-lane-coordinator","version":"15.125.1","landed":"yes","clean":"no (review_rounds=2)","durable":"no (follow-up fix b7a26c2 touched same files <14d)","cheap":"proxy:2540273B","heal_iterations":"1","review_rounds":"2","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"pa23","version":"15.125.1","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"no (follow-up fix 75048a9 touched same files <14d)","cheap":"proxy:2646827B","heal_iterations":"1","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"iq02-iq01-throughput-merged","version":"15.125.1","landed":"yes","clean":"no (review_rounds=1 heal_iterations=3)","durable":"no (follow-up fix 2fdba52 touched same files <14d)","cheap":"proxy:3035759B","heal_iterations":"3","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"automate-followups-38","version":"15.126.0","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix 2fdba52 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"1","fix_cycles":"0","classes":"drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"af36-03","version":"16.3.0","landed":"yes","clean":"no (review_rounds=1 heal_iterations=3)","durable":"no (follow-up fix 1582fc6 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"verified-rule-checks","version":"17.0.0","landed":"yes","clean":"no (review_rounds=1 heal_iterations=3)","durable":"yes","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"af39b-run-lock-holder","version":"17.2.0","landed":"yes","clean":"no (review_rounds=1 heal_iterations=2)","durable":"no (follow-up fix 257fddb touched same files <14d)","cheap":"insufficient_data","heal_iterations":"2","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"af39a","version":"17.2.0","landed":"yes","clean":"no (review_rounds=1 heal_iterations=3)","durable":"no (follow-up fix 46ac260 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-10-26-module-layout-standard","version":"17.17.0","landed":"yes","clean":"no (review_rounds=1 heal_iterations=3)","durable":"no (follow-up fix 58424f6 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-10-28-af39c-guard-arm-trace","version":"17.21.1","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"no (follow-up fix d7ab518 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-10-28-provider-routing-readonly-seats","version":"17.21.2","landed":"yes","clean":"yes","durable":"no (follow-up fix 0ca68e8 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"0","fix_cycles":"0","classes":"self_heal_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-10-28-config-writer-symlink-containment","version":"17.21.2","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix 5bbd786 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-10-31-provider-launch-parity","version":"17.22.0","landed":"yes","clean":"no (review_rounds=1 heal_iterations=3)","durable":"no (follow-up fix 166b83b touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_escalation","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-01-provider-routing-write-seats","version":"17.23.1","landed":"yes","clean":"no (heal_iterations=3)","durable":"no (follow-up fix 1f830a2 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"0","fix_cycles":"0","classes":"self_heal_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-04-follow-up-decision-becomes-tracked-work","version":"17.26.0","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix 6a41571 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-04-auto-keep-summary-dismissed-drafts","version":"17.26.0","landed":"yes","clean":"no (review_rounds=1 heal_iterations=2)","durable":"yes","cheap":"insufficient_data","heal_iterations":"2","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"88fbe2c0-cf43-4dae-b69a-a7777912db0e","version":"date_fallback:2026-11-04","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix 8233f3f touched same files <14d)","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"1","fix_cycles":"0","classes":"drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-04-lane-scope-regate","version":"17.31.0","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix 42265f2 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-05-touches-name-shared-files-at-intake","version":"17.31.0","landed":"yes","clean":"yes","durable":"no (follow-up fix 42265f2 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"0","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-08-folder-stories-get-their-done-stamp","version":"17.34.2","landed":"yes","clean":"yes","durable":"no (follow-up fix fbb6a29 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"0","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-09-dismissed-followups-02-gate-closeout","version":"17.35.1","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix 1b9188c touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"1","fix_cycles":"0","classes":"drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-10-dismissed-followups-03-lanes-meta-sync","version":"17.35.1","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix 4ad9a7e touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-10-dismissed-followups-06a-docs-drift","version":"17.35.1","landed":"yes","clean":"no (heal_iterations=3)","durable":"no (follow-up fix 4ad9a7e touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"0","fix_cycles":"0","classes":"self_heal_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-10-dismissed-followups-06b-docs-drift","version":"17.35.3","landed":"yes","clean":"yes","durable":"no (follow-up fix 4ad9a7e touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"0","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-10-dismissed-followups-06c-docs-drift","version":"17.35.3","landed":"yes","clean":"yes","durable":"no (follow-up fix 1b9188c touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"0","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-11-bundle-04ab-drivers-and-gate-tooling","version":"17.35.3","landed":"yes","clean":"no (heal_iterations=3)","durable":"no (follow-up fix 4ad9a7e touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"0","fix_cycles":"0","classes":"self_heal_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"unknown","run":"cheap-passthrough-autonomous-automate","version":"unknown","landed":"yes","clean":"insufficient_data(no_postmortem)","durable":"yes","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"8/8","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-11-approach-challenged-postmortem-baseline","version":"17.36.2","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix 42265f2 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_escalation","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-12-approach-02-design-decisions","version":"17.36.2","landed":"yes","clean":"no (review_rounds=1 heal_iterations=3)","durable":"no (follow-up fix 1b9188c touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-13-drain-named-required-checks","version":"17.37.0","landed":"yes","clean":"no (heal_iterations=2)","durable":"yes","cheap":"insufficient_data","heal_iterations":"2","review_rounds":"0","fix_cycles":"0","classes":"self_heal_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-13-qa-split-01-scaffold-selvedge","version":"17.38.0","landed":"yes","clean":"no (heal_iterations=3)","durable":"no (follow-up fix daba373 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"0","fix_cycles":"0","classes":"self_heal_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-14-qa-split-02-target-safety-allowlist-hooks","version":"17.38.0","landed":"yes","clean":"no (review_rounds=1 heal_iterations=3)","durable":"no (follow-up fix daba373 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"1a112a2e-60ca-46b7-b700-43fa98e3951c","version":"17.38.0","landed":"yes","clean":"no (heal_iterations=3)","durable":"no (follow-up fix daba373 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"0","fix_cycles":"0","classes":"self_heal_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-17-qa-split-06-claude-adapter-pr-comment","version":"17.38.0","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix daba373 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"1","fix_cycles":"0","classes":"drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-18-qa-split-06c-timed-quick-start","version":"17.38.0","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix daba373 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_escalation","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-18-qa-removal-manifest-and-checker","version":"17.38.0","landed":"yes","clean":"yes","durable":"no (follow-up fix 1b9188c touched same files <14d)","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"0","fix_cycles":"0","classes":"self_heal_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-18-qa-split-11b1-remove-qa-surfaces","version":"17.38.0","landed":"yes","clean":"no (review_rounds=1 heal_iterations=3)","durable":"no (follow-up fix a755bba touched same files <14d)","cheap":"insufficient_data","heal_iterations":"3","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_rules_seams","run":"auto-2026-07-06-204810","version":"15.4.0","landed":"yes","clean":"no (review_rounds=5)","durable":"no (follow-up fix e3f523b touched same files <14d)","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"5","fix_cycles":"0","classes":"convention_mismatch,convention_mismatch,quality_gap,quality_gap,convention_mismatch","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-19-qa-split-11b2-remove-qa-scripts-ci","version":"17.38.0","landed":"yes","clean":"no (heal_iterations=2)","durable":"no (follow-up fix 1b9188c touched same files <14d)","cheap":"insufficient_data","heal_iterations":"2","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-19-qa-split-12-re-point-qa-couplings","version":"17.38.0","landed":"yes","clean":"yes","durable":"no (follow-up fix a755bba touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"0","fix_cycles":"0","classes":"self_heal_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_rules_seams","run":"script-test-gaps","version":"15.5.0","landed":"yes","clean":"no (review_rounds=2)","durable":"no (follow-up fix 3389117 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"2","fix_cycles":"0","classes":"convention_mismatch,convention_mismatch","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"unknown","run":"auto-2026-07-07-162407","version":"unknown","landed":"yes","clean":"no (review_rounds=6)","durable":"no (follow-up fix de24cc3 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"6","fix_cycles":"0","classes":"execution_bug,quality_gap,execution_bug,convention_mismatch,quality_gap,convention_mismatch","rubric_score":"6/6","rubric_bucket":"-"}
{"type":"run","era":"post_rules_seams","run":"2026-07-07-fable-parity-sdk-spike","version":"15.8.0","landed":"yes","clean":"no (review_rounds=4)","durable":"no (follow-up fix e3f523b touched same files <14d)","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"4","fix_cycles":"0","classes":"convention_mismatch,quality_gap,convention_mismatch,convention_mismatch","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-28-po-orchestrator-publish-to-meta-branch","version":"18.1.2","landed":"yes","clean":"no (review_rounds=1)","durable":"no (follow-up fix e5c7e51 touched same files <14d)","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"1","fix_cycles":"0","classes":"self_heal_churn,drain_churn","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-03-auto-answer-routine-question-gates","version":"17.26.0","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-16-qa-split-04-model-free-run-and-verdict","version":"17.38.0","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-17-qa-split-05-scripted-auth-outside-repo","version":"17.38.0","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-21-qa-split-07-known-answer-set","version":"18.1.2","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"2026-11-28-qa09-verify-kind-unknown-prefix","version":"18.1.2","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_rules_seams","run":"auto-2026-07-07-094534.jsonl","version":"date_fallback:2026-07-07","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"auto-2026-09-01-232700","version":"date_fallback:2026-09-02","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"auto-2026-09-13-120711","version":"date_fallback:2026-09-13","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"auto-2026-09-28-161402","version":"date_fallback:2026-09-28","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"auto-2026-10-15-003512","version":"17.2.0","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"insufficient_data","heal_iterations":"-","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"automate-followups-07","version":"15.108.4","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"proxy:2344779B","heal_iterations":"1","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"automate-followups-09","version":"15.108.4","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"proxy:1324228B","heal_iterations":"1","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"automate-followups-10","version":"15.108.4","landed":"insufficient_data(no_pr_url)","clean":"no (heal_iterations=2)","durable":"-","cheap":"proxy:1676724B","heal_iterations":"2","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"automate-followups-11","version":"15.113.0","landed":"insufficient_data(no_pr_url)","clean":"no (heal_iterations=3)","durable":"-","cheap":"proxy:3285169B","heal_iterations":"3","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"eval-harness","version":"date_fallback:2026-06-06","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"pa24-lane-validation-fixes-b","version":"15.125.1","landed":"insufficient_data(no_pr_url)","clean":"no (heal_iterations=2)","durable":"-","cheap":"proxy:2812983B","heal_iterations":"2","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"parallel-automate-02","version":"15.115.0","landed":"insufficient_data(no_pr_url)","clean":"no (heal_iterations=3)","durable":"-","cheap":"proxy:3573714B","heal_iterations":"3","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"post_orientation_memos","run":"parallel-automate-03","version":"15.117.2","landed":"insufficient_data(no_pr_url)","clean":"no (heal_iterations=3)","durable":"-","cheap":"proxy:3330091B","heal_iterations":"3","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"polish-gate-and-delta","version":"date_fallback:2026-06-06","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"insufficient_data","heal_iterations":"0","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"run","era":"pre_rules","run":"supervisor-c52ff8b.jsonl","version":"14.24.0","landed":"insufficient_data(no_pr_url)","clean":"insufficient_data(no_postmortem)","durable":"-","cheap":"insufficient_data","heal_iterations":"1","review_rounds":"-","fix_cycles":"0","classes":"-","rubric_score":"-","rubric_bucket":"-"}
{"type":"era_bucket","era":"post_orientation_memos","runs":"81","landed":"64","clean":"13","durable":"6","avg_heal_iterations":"1.9","avg_review_rounds":"0.9","fix_cycles":"0","class_mix":"drain_churn(37) self_heal_churn(38) drain_escalation(3)","advisory_tokens":"proxy:319100456B"}
{"type":"era_bucket","era":"post_rules_seams","runs":"4","landed":"3","clean":"0","durable":"0","avg_heal_iterations":"0.3","avg_review_rounds":"3.7","fix_cycles":"0","class_mix":"quality_gap(3) convention_mismatch(8)","advisory_tokens":"insufficient_data"}
{"type":"era_bucket","era":"pre_rules","runs":"17","landed":"14","clean":"0","durable":"5","avg_heal_iterations":"0.5","avg_review_rounds":"-","fix_cycles":"4","class_mix":"-","advisory_tokens":"insufficient_data"}
{"type":"era_bucket","era":"unknown","runs":"4","landed":"4","clean":"0","durable":"1","avg_heal_iterations":"0.3","avg_review_rounds":"7.0","fix_cycles":"0","class_mix":"convention_mismatch(6) execution_bug(2) quality_gap(6)","advisory_tokens":"proxy:694536B"}
{"type":"meta","heal_signal_trend":"10 points; first 2026-06-19T16:12:19Z (n=8, recall=0%, coverage=24%) -> last 2026-08-14T11:42:34Z (n=0, recall=?%, fp=?%, coverage=?%)","rubric_column":"self_graded_unverified"}
{"type":"data_quality","notes":["72 stranded close-out record(s) (reason session_ended_without_completion, written by close-stranded-run.sh) excluded — a session that stopped without its own session_end, not a run; a log holding only one contributes no run and no token sum","one or more runs lack plugin_version — bucketed by ship-date fallback (labeled date_fallback), less precise than a version stamp","squash-merged PRs collapse branch history — drain-cycle commit signal unavailable there (clean relies on fix_cycles/heal_iterations for those)","durable is a file-overlap heuristic and is SENSITIVE to hot shared files — one wide fix/revert commit touching e.g. CLAUDE.md can mark many PRs non-durable at once; read clustered durable=no rows as a prompt to inspect, not a verdict","one or more runs lack BOTH plugin_version and a parseable ts — era bucket unknown","token spend for one or more runs is a transcript-byte PROXY (labeled proxy:), not real usage","a session log file holds multiple session_end runs — its token sum is file-level, shared across those runs for per-run display; era totals count each file's sum exactly ONCE (attributed to the file's latest run)"]}
```

### Output: `outcome-label.sh --summary`

```
{"total":85,"labels":{"reverted":0,"follow_up_fix":41,"stayed":43,"pending":0,"unknown":1},"unknown_reasons":{"landing_not_found":1},"by":{"line_overlap":41},"bad_rate":"41/84","evidence":[{"sha":"54b4b3937f06d70827be378d4ba05d493846bc38","count":2,"prs":[319,365]},{"sha":"5dd46010bd3b77bee3c23daecaa4dcb82549d70f","count":2,"prs":[434,440]},{"sha":"60866f4bad26cde024839e832ea5d285247fa91a","count":2,"prs":[288,314]},{"sha":"01fcd5f7edfe85d839dc2478d10d65e8e0b5c2b8","count":1,"prs":[455]},{"sha":"02edc06ed52b6e3ef95f0287e6ce1bec58511a1f","count":1,"prs":[1009]},{"sha":"04b79d4458582f1f6bc100fe08a50af985af896f","count":1,"prs":[28]},{"sha":"0761c94962ad410186b95f1f2b0c38e4e370cf55","count":1,"prs":[223]},{"sha":"388206ecc4298bbcce2bfa7e6c1a3abf3528b6ab","count":1,"prs":[916]},{"sha":"39ef6517d8a44218d85c7bf15d1b67f475f2546a","count":1,"prs":[1116]},{"sha":"3a5f22b3cec4c4502de547d99978dc9b2a27d1ea","count":1,"prs":[186]},{"sha":"494f318979a5e88cf13a467108bae54da4450a45","count":1,"prs":[746]},{"sha":"508b4e4372766f2239ef2d6e0f2f747c0287d8af","count":1,"prs":[217]},{"sha":"5907202ecb92bcecdd5c80bebc292287a6562d1e","count":1,"prs":[219]},{"sha":"5cb0ee371de607a9d58da8b96e3eb56020ce9282","count":1,"prs":[1021]},{"sha":"61087563041ce31afca557f9cc860a345742e06f","count":1,"prs":[104]},{"sha":"68bca8e9c709e4652dea13f4c9a627441312d2ea","count":1,"prs":[35]},{"sha":"8233f3fca5af55e8197ec3a7390f6d3009745a85","count":1,"prs":[865]},{"sha":"988f0e046ba1990785c503b9b5184ebd3fe4c008","count":1,"prs":[924]},{"sha":"9c360bd0d15a805c163777d051931f5cad958264","count":1,"prs":[69]},{"sha":"9dfc23779308ccbf4993b86e54eeb24c7340f322","count":1,"prs":[875]},{"sha":"a739a7a8b2ab24d1ed682e5224b89de6b0701a37","count":1,"prs":[938]},{"sha":"ae8fe1a88d61666e2e89cc2e230f49d81dcbf4ca","count":1,"prs":[272]},{"sha":"b6fdd05c22e032e46f86a1002c37d068337c6297","count":1,"prs":[542]},{"sha":"b748060aace56c56023a40a82fce455db186a8bf","count":1,"prs":[45]},{"sha":"b7ae78940660069b6a34a9202ebbf85fab6ca14e","count":1,"prs":[816]},{"sha":"b9361fedbad06960e40d0fc668fc60b78218c3e0","count":1,"prs":[822]},{"sha":"c11445b4e1a9ac4b6ad1472ac6d501c7d5e5fb0e","count":1,"prs":[944]},{"sha":"c2722553ce01065f0d68d3a8e808742adeb9f528","count":1,"prs":[555]},{"sha":"cb5b07cb2c888ac53e268486a2b38c9b446bba2a","count":1,"prs":[528]},{"sha":"d53f6fe5cc83f93887971028d217f5ec14d900d0","count":1,"prs":[327]},{"sha":"d69f3177163c963410401f82f8d7201e968a0392","count":1,"prs":[1011]},{"sha":"e3f523b8667502d9cb688997c1a4b74dd4606f60","count":1,"prs":[103]},{"sha":"e98f04d8ce09a5505e37cde855bc4513a71a9509","count":1,"prs":[426]},{"sha":"f07d7d60f5dbbe4dc4419d22e2c193d0572cbecf","count":1,"prs":[895]},{"sha":"f75a3070e7b028eeb8564918dc6e20cab5c3d457","count":1,"prs":[770]},{"sha":"f96ff5a70162f4b9f0540e12d700b5e2abb76b60","count":1,"prs":[294]},{"sha":"f9d5f9f7cafc2b1f7e1cb1f05f981aa39a555136","count":1,"prs":[954]},{"sha":"fbba7c8b331a2ba4fd6c571c4cb45f98bf2f0a26","count":1,"prs":[1034]}],"clusters":[{"sha":"54b4b3937f06d70827be378d4ba05d493846bc38","count":2,"prs":[319,365]},{"sha":"5dd46010bd3b77bee3c23daecaa4dcb82549d70f","count":2,"prs":[434,440]},{"sha":"60866f4bad26cde024839e832ea5d285247fa91a","count":2,"prs":[288,314]}]}
```

### Output: `outcome-label.sh` (per PR)

```
{"pr":12,"landing_sha":"491bddb806cc16257b2b4fc80bf6dcdbde466db0","merged_at":"2026-05-17T07:12:39Z","window_end":"2026-05-31T07:12:39Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":26,"landing_sha":"ad3fa70026f2596a6bfad447d7db42aa6eb50bfd","merged_at":"2026-06-04T12:13:29Z","window_end":"2026-06-18T12:13:29Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":27,"landing_sha":"8bf342a26e493c8ffa7a46efa11915692664cd17","merged_at":"2026-06-05T06:53:32Z","window_end":"2026-06-19T06:53:32Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":28,"landing_sha":"8c3a44877f65507f6226bc1d028894b52f183a5d","merged_at":"2026-06-05T09:25:56Z","window_end":"2026-06-19T09:25:56Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"04b79d4458582f1f6bc100fe08a50af985af896f","reason":null}
{"pr":35,"landing_sha":"2b30dcb9928c1d31bf802238a2aad24b60b4023d","merged_at":"2026-06-07T09:18:04Z","window_end":"2026-06-21T09:18:04Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"68bca8e9c709e4652dea13f4c9a627441312d2ea","reason":null}
{"pr":39,"landing_sha":"074feeeb42e67df87472bb2a346d6d5e7400e558","merged_at":"2026-06-07T20:32:00Z","window_end":"2026-06-21T20:32:00Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":45,"landing_sha":"0d76a34ae04f0b3e872217af00f8ecdfc31288c2","merged_at":"2026-06-10T08:11:33Z","window_end":"2026-06-24T08:11:33Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"b748060aace56c56023a40a82fce455db186a8bf","reason":null}
{"pr":54,"landing_sha":"b3e4dd2165e95f0fd6cecd28bf185da7133d596d","merged_at":"2026-06-13T16:59:13Z","window_end":"2026-06-27T16:59:13Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":61,"landing_sha":"7040df3a22e993ea4ec680b1d7ecd4505f11b2f9","merged_at":"2026-06-17T10:01:50Z","window_end":"2026-07-01T10:01:50Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":66,"landing_sha":"5ad082707223978284312c70c9372706a55bff33","merged_at":"2026-06-18T11:06:21Z","window_end":"2026-07-02T11:06:21Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":69,"landing_sha":"4404b93ffa25fa85e454a54d74082afe9cd1ce19","merged_at":"2026-06-18T19:31:38Z","window_end":"2026-07-02T19:31:38Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"9c360bd0d15a805c163777d051931f5cad958264","reason":null}
{"pr":7,"landing_sha":"0641b0063226d4fbcde8454853fb4b65d23b2268","merged_at":"2026-04-27T04:42:08Z","window_end":"2026-05-11T04:42:08Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":76,"landing_sha":"f5e10d6d08592278b348a49cf950fafdff32281e","merged_at":"2026-06-21T19:26:49Z","window_end":"2026-07-05T19:26:49Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":77,"landing_sha":"d09f92d1ce6823d9e624cd4d2fcc72fccd25a3cd","merged_at":"2026-06-22T16:46:50Z","window_end":"2026-07-06T16:46:50Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":82,"landing_sha":"69fbe0a1202d7b65646c41e18bd9494515bfce42","merged_at":"2026-06-29T05:54:07Z","window_end":"2026-07-13T05:54:07Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":1004,"landing_sha":"1887fca47a52d35df2faeeebe15639544caae0cd","merged_at":"2026-11-28T12:02:07Z","window_end":"2026-12-12T12:02:07Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":1007,"landing_sha":"f816e00cb20d84ffef48faf30ad484dc9530f41b","merged_at":"2026-11-28T13:13:32Z","window_end":"2026-12-12T13:13:32Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":1008,"landing_sha":"6f490005a2b0df3acec2c8e316fda7adf80bfb02","merged_at":"2026-11-28T14:36:40Z","window_end":"2026-12-12T14:36:40Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":1009,"landing_sha":"e9f4f77ee11841237486ac42a5eb2afc2312ebae","merged_at":"2026-11-28T16:25:35Z","window_end":"2026-12-12T16:25:35Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"02edc06ed52b6e3ef95f0287e6ce1bec58511a1f","reason":null}
{"pr":1011,"landing_sha":"a755bbacb0c5c424f50c3a925a39023ec219ebbf","merged_at":"2026-11-28T19:05:12Z","window_end":"2026-12-12T19:05:12Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"d69f3177163c963410401f82f8d7201e968a0392","reason":null}
{"pr":102,"landing_sha":"bb9b699c0a810f80c0983a5ca7c32e9ef0252855","merged_at":"2026-07-19T07:52:02Z","window_end":"2026-08-02T07:52:02Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":1021,"landing_sha":"6368cb68173ff3933dbd154cbd6235793ab21a63","merged_at":"2026-11-29T04:26:55Z","window_end":"2026-12-13T04:26:55Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"5cb0ee371de607a9d58da8b96e3eb56020ce9282","reason":null}
{"pr":103,"landing_sha":"eedd3ac69693a68ba4ef4d749b95a859c17d32f4","merged_at":"2026-07-20T12:39:25Z","window_end":"2026-08-03T12:39:25Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"e3f523b8667502d9cb688997c1a4b74dd4606f60","reason":null}
{"pr":1034,"landing_sha":"d834b5b55b51d0874ba92d763bf04b5718094586","merged_at":"2026-11-29T10:53:14Z","window_end":"2026-12-13T10:53:14Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"fbba7c8b331a2ba4fd6c571c4cb45f98bf2f0a26","reason":null}
{"pr":104,"landing_sha":"f55380b2e9b79d33aa84425b91b1a8eb04864165","merged_at":"2026-07-23T10:38:19Z","window_end":"2026-08-06T10:38:19Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"61087563041ce31afca557f9cc860a345742e06f","reason":null}
{"pr":105,"landing_sha":"07297a2639bd00e186bb77936aa2a1d424c9a2b4","merged_at":"2026-07-21T14:40:04Z","window_end":"2026-08-04T14:40:04Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":1116,"landing_sha":"965dfdd3b419ee43ff03f8b150dfb334688d5d86","merged_at":"2026-12-06T07:13:19Z","window_end":"2026-12-20T07:13:19Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"39ef6517d8a44218d85c7bf15d1b67f475f2546a","reason":null}
{"pr":186,"landing_sha":"21aa08f440e19a2adf61d0378913bc2efd15fa7a","merged_at":"2026-09-05T09:20:10Z","window_end":"2026-09-19T09:20:10Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"3a5f22b3cec4c4502de547d99978dc9b2a27d1ea","reason":null}
{"pr":215,"landing_sha":"67032187b1a9b99c1ad0325b4c9f80a98de3a805","merged_at":"2026-09-13T05:59:35Z","window_end":"2026-09-27T05:59:35Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":217,"landing_sha":"25b5cfa8c26e9ba84fceb154608661c39bc0dc70","merged_at":"2026-09-13T11:51:01Z","window_end":"2026-09-27T11:51:01Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"508b4e4372766f2239ef2d6e0f2f747c0287d8af","reason":null}
{"pr":219,"landing_sha":"c30a1dba4d07505bd41cae83712bc75209debbb9","merged_at":"2026-09-13T15:42:03Z","window_end":"2026-09-27T15:42:03Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"5907202ecb92bcecdd5c80bebc292287a6562d1e","reason":null}
{"pr":220,"landing_sha":"be8329bc53c023f22e2c5ce2f0ad001817f8d159","merged_at":"2026-09-14T08:05:20Z","window_end":"2026-09-28T08:05:20Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":222,"landing_sha":null,"merged_at":null,"window_end":null,"label":"unknown","by":null,"evidence_sha":null,"reason":"landing_not_found"}
{"pr":223,"landing_sha":"83764bd1f51e2e88cb687ad5118a8f282f8b5a1e","merged_at":"2026-09-15T01:36:21Z","window_end":"2026-09-29T01:36:21Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"0761c94962ad410186b95f1f2b0c38e4e370cf55","reason":null}
{"pr":272,"landing_sha":"ae7ed6c53da79be354bfc6d566b1e3dfae9deb2f","merged_at":"2026-09-26T14:48:58Z","window_end":"2026-10-10T14:48:58Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"ae8fe1a88d61666e2e89cc2e230f49d81dcbf4ca","reason":null}
{"pr":288,"landing_sha":"4fd9baa6cb6397ddcc36ad6c3c70bfac91e67ba6","merged_at":"2026-09-28T02:44:50Z","window_end":"2026-10-12T02:44:50Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"60866f4bad26cde024839e832ea5d285247fa91a","reason":null}
{"pr":294,"landing_sha":"6f857fc69b238ca9ad4d5f510ddbaab4b4e36e66","merged_at":"2026-09-28T15:57:16Z","window_end":"2026-10-12T15:57:16Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"f96ff5a70162f4b9f0540e12d700b5e2abb76b60","reason":null}
{"pr":314,"landing_sha":"6f6f192825c2b6a208d34583d51d11303c3e9580","merged_at":"2026-09-30T15:50:24Z","window_end":"2026-10-14T15:50:24Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"60866f4bad26cde024839e832ea5d285247fa91a","reason":null}
{"pr":319,"landing_sha":"79098f49be848f7ae373a12553dfdf01b0dda491","merged_at":"2026-10-01T03:30:46Z","window_end":"2026-10-15T03:30:46Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"54b4b3937f06d70827be378d4ba05d493846bc38","reason":null}
{"pr":327,"landing_sha":"fd98d35255f4efe4657f601ef2430ae1af94cf3c","merged_at":"2026-10-01T19:05:00Z","window_end":"2026-10-15T19:05:00Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"d53f6fe5cc83f93887971028d217f5ec14d900d0","reason":null}
{"pr":365,"landing_sha":"311d2c03bdd9e76c5d2a679ba2a89f782c613dab","merged_at":"2026-10-03T17:32:30Z","window_end":"2026-10-17T17:32:30Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"54b4b3937f06d70827be378d4ba05d493846bc38","reason":null}
{"pr":426,"landing_sha":"91adff5a584c1596294a72a4351cb3d0d51429bf","merged_at":"2026-10-08T07:10:09Z","window_end":"2026-10-22T07:10:09Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"e98f04d8ce09a5505e37cde855bc4513a71a9509","reason":null}
{"pr":434,"landing_sha":"9a65ecb7c9b43bf55fee6314a7ed283731498992","merged_at":"2026-10-08T11:58:33Z","window_end":"2026-10-22T11:58:33Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"5dd46010bd3b77bee3c23daecaa4dcb82549d70f","reason":null}
{"pr":440,"landing_sha":"0887523790732685473bb4b2a3f42ebcd6f66656","merged_at":"2026-10-09T16:05:52Z","window_end":"2026-10-23T16:05:52Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"5dd46010bd3b77bee3c23daecaa4dcb82549d70f","reason":null}
{"pr":455,"landing_sha":"161ce272ae29b7816e1ae6b24b64e7deeaa5ecaf","merged_at":"2026-10-10T11:37:57Z","window_end":"2026-10-24T11:37:57Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"01fcd5f7edfe85d839dc2478d10d65e8e0b5c2b8","reason":null}
{"pr":528,"landing_sha":"abf758f45dcf538b56987a9724723c86743767f0","merged_at":"2026-10-13T12:38:32Z","window_end":"2026-10-27T12:38:32Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"cb5b07cb2c888ac53e268486a2b38c9b446bba2a","reason":null}
{"pr":533,"landing_sha":"6224ff00fc8a211c57417b32b4803fbf42ea40bb","merged_at":"2026-10-14T01:02:06Z","window_end":"2026-10-28T01:02:06Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":542,"landing_sha":"ef3d47b0fba851d16d3de0d98ecf3abc40e019b3","merged_at":"2026-10-14T15:50:54Z","window_end":"2026-10-28T15:50:54Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"b6fdd05c22e032e46f86a1002c37d068337c6297","reason":null}
{"pr":555,"landing_sha":"514781c794da375bceff9a411d80420802e704fb","merged_at":"2026-10-15T10:49:38Z","window_end":"2026-10-29T10:49:38Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"c2722553ce01065f0d68d3a8e808742adeb9f528","reason":null}
{"pr":713,"landing_sha":"80fe4129b581192bd57e0447a50f9e16fd195acb","merged_at":"2026-10-27T01:33:13Z","window_end":"2026-11-10T01:33:13Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":741,"landing_sha":"4ce7b6fc94c14b56618677c9de144daf255f6e17","merged_at":"2026-10-28T09:06:30Z","window_end":"2026-11-11T09:06:30Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":746,"landing_sha":"9c384150e879f8fc12ce4af399a3d6773b0e015e","merged_at":"2026-10-28T15:24:16Z","window_end":"2026-11-11T15:24:16Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"494f318979a5e88cf13a467108bae54da4450a45","reason":null}
{"pr":752,"landing_sha":"c8fe7b485a7423ddc6652014bbcad3a213170f60","merged_at":"2026-10-29T11:08:04Z","window_end":"2026-11-12T11:08:04Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":764,"landing_sha":"a3e8ed5cc0b03ed4c1fb35adaa79addcb32565d3","merged_at":"2026-10-31T07:26:27Z","window_end":"2026-11-14T07:26:27Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":770,"landing_sha":"93462894066708f03324b824c05115d1c4b861ff","merged_at":"2026-11-01T10:34:47Z","window_end":"2026-11-15T10:34:47Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"f75a3070e7b028eeb8564918dc6e20cab5c3d457","reason":null}
{"pr":816,"landing_sha":"e8342b9a855539080e05714cd9ca7ee5e0704466","merged_at":"2026-11-04T05:49:46Z","window_end":"2026-11-18T05:49:46Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"b7ae78940660069b6a34a9202ebbf85fab6ca14e","reason":null}
{"pr":818,"landing_sha":"5a28cd8e83712d48ed10c4ba9c982196a5484fbc","merged_at":"2026-11-04T11:32:28Z","window_end":"2026-11-18T11:32:28Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":820,"landing_sha":"cb6eb25c2fb423ef5838ead06b258b17f92c79ab","merged_at":"2026-11-04T15:24:48Z","window_end":"2026-11-18T15:24:48Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":822,"landing_sha":"4fc0c26297378774dc4e078adf9b8560772bc345","merged_at":"2026-11-05T13:56:46Z","window_end":"2026-11-19T13:56:46Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"b9361fedbad06960e40d0fc668fc60b78218c3e0","reason":null}
{"pr":830,"landing_sha":"a90fc1f1daaa03bd3009affafa9ceee2e7c90bd8","merged_at":"2026-11-05T16:17:20Z","window_end":"2026-11-19T16:17:20Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":852,"landing_sha":"22b488a0163f9542fe962fd40b6edccb0944773c","merged_at":"2026-11-09T02:22:34Z","window_end":"2026-11-23T02:22:34Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":863,"landing_sha":"f071613abefa18cb4e4a94e2191364771db5e458","merged_at":"2026-11-10T02:45:13Z","window_end":"2026-11-24T02:45:13Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":865,"landing_sha":"5e0c778294d32da4b12f5a1df1b0af1035665dda","merged_at":"2026-11-10T08:58:39Z","window_end":"2026-11-24T08:58:39Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"8233f3fca5af55e8197ec3a7390f6d3009745a85","reason":null}
{"pr":873,"landing_sha":"edcdc2f3d20a23517f77bf0f3c5268cb4236fc67","merged_at":"2026-11-10T11:33:19Z","window_end":"2026-11-24T11:33:19Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":875,"landing_sha":"e1e0750f9f9636020f99cca29404506e85ff029a","merged_at":"2026-11-10T15:10:02Z","window_end":"2026-11-24T15:10:02Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"9dfc23779308ccbf4993b86e54eeb24c7340f322","reason":null}
{"pr":876,"landing_sha":"e2128cf421363ae9b5993e0c33197f3c20f9102a","merged_at":"2026-11-10T17:59:14Z","window_end":"2026-11-24T17:59:14Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":880,"landing_sha":"a2d959448b3cada018961fe5903c97745ea412b9","merged_at":"2026-11-11T10:32:05Z","window_end":"2026-11-25T10:32:05Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":89,"landing_sha":"1080855e4cd406b734bf233ade7e347aa56af5a2","merged_at":"2026-07-06T02:39:23Z","window_end":"2026-07-20T02:39:23Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":891,"landing_sha":"0c83614897cb732923510e1ac0be47be04f39432","merged_at":"2026-11-11T19:17:27Z","window_end":"2026-11-25T19:17:27Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":895,"landing_sha":"27fbbec0bd82dd75e8f061d6c5c3078bbd1d73b4","merged_at":"2026-11-12T17:30:53Z","window_end":"2026-11-26T17:30:53Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"f07d7d60f5dbbe4dc4419d22e2c193d0572cbecf","reason":null}
{"pr":905,"landing_sha":"97fcdbe97e05aa84623b0c536cf049ffab6a8abe","merged_at":"2026-11-13T15:30:03Z","window_end":"2026-11-27T15:30:03Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":912,"landing_sha":"b59355bfd71d6b74a175e7768671c2bd4b40600b","merged_at":"2026-11-14T02:36:56Z","window_end":"2026-11-28T02:36:56Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":916,"landing_sha":"6cd17006e1c3add49eedbdd0c1bcb95262ea9dd0","merged_at":"2026-11-14T17:24:17Z","window_end":"2026-11-28T17:24:17Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"388206ecc4298bbcce2bfa7e6c1a3abf3528b6ab","reason":null}
{"pr":924,"landing_sha":"bb6ce2b5ce07e7a5e1d27baadbd5254ce7352018","merged_at":"2026-11-15T13:19:37Z","window_end":"2026-11-29T13:19:37Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"988f0e046ba1990785c503b9b5184ebd3fe4c008","reason":null}
{"pr":938,"landing_sha":"18fb95ca592522e545177eb71a5168d55c0f0875","merged_at":"2026-11-18T04:28:30Z","window_end":"2026-12-02T04:28:30Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"a739a7a8b2ab24d1ed682e5224b89de6b0701a37","reason":null}
{"pr":939,"landing_sha":"e3b1db9d3cd68c617281336269a7a93aadd3c3cd","merged_at":"2026-11-18T08:34:11Z","window_end":"2026-12-02T08:34:11Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":944,"landing_sha":"4951d864ad493d477d1cdf839b9d6980665b094a","merged_at":"2026-11-18T13:27:25Z","window_end":"2026-12-02T13:27:25Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"c11445b4e1a9ac4b6ad1472ac6d501c7d5e5fb0e","reason":null}
{"pr":946,"landing_sha":"92e7a4d5dc4ccbe2a6e9d5ee42de8eef09e16010","merged_at":"2026-11-19T09:42:55Z","window_end":"2026-12-03T09:42:55Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":95,"landing_sha":"a799b338568ff375854d980a639b192261a83f5d","merged_at":"2026-07-07T03:40:42Z","window_end":"2026-07-21T03:40:42Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":950,"landing_sha":"22c70ce4de56477b4a45e71933e899b29f00cd5f","merged_at":"2026-11-19T16:40:39Z","window_end":"2026-12-03T16:40:39Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":954,"landing_sha":"3ecb0ffa87954e29ab4cfb7f7475f45c5f8bb5a7","merged_at":"2026-11-20T02:05:06Z","window_end":"2026-12-04T02:05:06Z","label":"follow_up_fix","by":"line_overlap","evidence_sha":"f9d5f9f7cafc2b1f7e1cb1f05f981aa39a555136","reason":null}
{"pr":96,"landing_sha":"7846db92ddf4cef6a0560d8b3a636303eb05616a","merged_at":"2026-07-07T06:56:45Z","window_end":"2026-07-21T06:56:45Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":98,"landing_sha":"ddb73f2416b8665f0ebd371f33eba95dfdec3159","merged_at":"2026-07-07T14:22:54Z","window_end":"2026-07-21T14:22:54Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":99,"landing_sha":"774a35ef482911c4d719866ffce61e7561a90000","merged_at":"2026-07-07T17:23:59Z","window_end":"2026-07-21T17:23:59Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
{"pr":999,"landing_sha":"6febfe0709670560951cdeaa8b9ced02f8711996","merged_at":"2026-11-28T08:07:25Z","window_end":"2026-12-12T08:07:25Z","label":"stayed","by":null,"evidence_sha":null,"reason":null}
```

## Validation 5: one local eval, read-only

Verdict: PASS for 13-replay-eval-scores-merge-verdicts-against-a-sharper-post-merge-label Validation 5

`loomwright/scripts/replay-eval.sh --limit 5` ran once on this repo (`vikashruhilgit/loomwright`), in this branch
checkout at HEAD `3d0508292d54f71d7e33faf121e58d9d56ac3fd5` with review-fix iteration 2's changes in the working
tree (the commit that adds this text; the run used `replay-eval.sh` blob `46111365581a121da0627bbd6c29e19d8bd40a78`
and `outcome-label.sh` blob `56ecae49ac0f3e017d034eefc4f920dfd366e589`, the ones that commit carries), on
2026-12-23T05:17:43Z, with `CI` and `GITHUB_ACTIONS` unset and gh 2.102.0 behind a wrapper that logs every call's
argv. **This section carries no score:** the run's matrix, precision, recall and coverage stayed on the machine
(in `.supervisor/eval/`, which is gitignored and outside meta-sync's managed set). Only what Validation 5 asks to
show is here: the `gh` argv, the checkout before and after, that both local files exist, and the result line's
`status` and keys.

- **GET reads only.** Every logged call is a read, by the definition in
  `loomwright/docs/result-schemas/trusted-merge-verdict.md` §"Read-only contract": the eval's own one
  `gh pr list`; then, from `merge-verdict --replay` per PR, `gh pr view` reads, REST paths with no method (GET) or
  `--method GET` and no `-f` / `-F` field, and one `gh api graphql` whose `-f query=` carries a `query` and no
  `mutation` (its `-F` fields are GraphQL variables; GitHub serves that read as an HTTP POST, the one non-GET
  transport, and it changes nothing). `grep -c mutation` on the log is `0`. No `pr comment`, `pr review`,
  `pr merge`, `pr edit`, and no `api -X POST|PATCH|PUT|DELETE`. The one `gh repo view --json defaultBranchRef` is
  `resolve-base-branch.sh`'s last step, run by condition 2 inside a replay clone that could not name its base
  because the PR's merge commit (#1282's) was not yet in this checkout's object store (a PR merged after the
  checkout's last fetch); that PR's verdict was not cached, so a later run after a fetch replays it.
- **The checkout is unchanged.** `git worktree list` and `git status --porcelain` are byte-identical before and
  after (also `git rev-parse HEAD` and a `cksum` of `git for-each-ref`); `git status --porcelain` lists the
  uncommitted fix files named above, the same before and after. Every replay ran in its own `mktemp -d` clone,
  removed after its call.
- **Both local files exist** after the run (each gained this run's lines: the files were already there from the
  earlier run, so `wc -l` before and after is shown), and the result line's `status` is `ok`.

### Reproduce

```
$ T="$(mktemp -d)"; mkdir -p "$T/wr"
$ cat "$T/wr/gh"
#!/bin/bash
{ printf 'gh'; for a in "$@"; do printf ' %q' "$a"; done; printf '\n'; } >> "$(dirname "$0")/argv.log"
exec /opt/homebrew/bin/gh "$@"
$ { git worktree list; echo ---; git status --porcelain; echo ---; git rev-parse HEAD; git for-each-ref | cksum; } > "$T/before.txt"
$ env -u CI -u GITHUB_ACTIONS PATH="$T/wr:$PATH" bash loomwright/scripts/replay-eval.sh --limit 5 >"$T/out.txt" 2>"$T/err.txt"; echo "rc=$?"
rc=0
$ { git worktree list; echo ---; git status --porcelain; echo ---; git rev-parse HEAD; git for-each-ref | cksum; } > "$T/after.txt"
```

### Output: the logged `gh` argv

```
gh pr list --state merged --limit 5 --json number\,url\,mergeCommit\,mergedAt\,baseRefName\,headRefOid
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1282 --json state\,mergedAt\,mergeCommit\,headRefOid\,baseRefName
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1282 --json headRefOid\,baseRefName\,statusCheckRollup
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1282 --json reviewDecision
gh repo view --json defaultBranchRef --jq .defaultBranchRef.name
gh api graphql -f $'query=\n  query($owner:String!,$repo:String!,$number:Int!){\n    repository(owner:$owner,name:$repo){\n      pullRequest(number:$number){\n        reviewThreads(first:100){\n          pageInfo{ hasNextPage }\n          nodes{ isResolved comments(first:1){ nodes{ author{ login __typename } } } }\n        }\n      }\n    }\n  }' -F owner=vikashruhilgit -F repo=loomwright -F number=1282
gh api repos/vikashruhilgit/loomwright/branches/main/protection
gh api --method GET repos/vikashruhilgit/loomwright/rules/branches/main\?per_page=100 --paginate
gh api --method GET repos/vikashruhilgit/loomwright/rulesets/12578391
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1283 --json state\,mergedAt\,mergeCommit\,headRefOid\,baseRefName
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1283 --json headRefOid\,baseRefName\,statusCheckRollup
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1283 --json reviewDecision
gh api graphql -f $'query=\n  query($owner:String!,$repo:String!,$number:Int!){\n    repository(owner:$owner,name:$repo){\n      pullRequest(number:$number){\n        reviewThreads(first:100){\n          pageInfo{ hasNextPage }\n          nodes{ isResolved comments(first:1){ nodes{ author{ login __typename } } } }\n        }\n      }\n    }\n  }' -F owner=vikashruhilgit -F repo=loomwright -F number=1283
gh api repos/vikashruhilgit/loomwright/branches/main/protection
gh api --method GET repos/vikashruhilgit/loomwright/rules/branches/main\?per_page=100 --paginate
gh api --method GET repos/vikashruhilgit/loomwright/rulesets/12578391
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1284 --json state\,mergedAt\,mergeCommit\,headRefOid\,baseRefName
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1284 --json headRefOid\,baseRefName\,statusCheckRollup
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1284 --json reviewDecision
gh api graphql -f $'query=\n  query($owner:String!,$repo:String!,$number:Int!){\n    repository(owner:$owner,name:$repo){\n      pullRequest(number:$number){\n        reviewThreads(first:100){\n          pageInfo{ hasNextPage }\n          nodes{ isResolved comments(first:1){ nodes{ author{ login __typename } } } }\n        }\n      }\n    }\n  }' -F owner=vikashruhilgit -F repo=loomwright -F number=1284
gh api repos/vikashruhilgit/loomwright/branches/main/protection
gh api --method GET repos/vikashruhilgit/loomwright/rules/branches/main\?per_page=100 --paginate
gh api --method GET repos/vikashruhilgit/loomwright/rulesets/12578391
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1286 --json state\,mergedAt\,mergeCommit\,headRefOid\,baseRefName
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1286 --json headRefOid\,baseRefName\,statusCheckRollup
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1286 --json reviewDecision
gh api graphql -f $'query=\n  query($owner:String!,$repo:String!,$number:Int!){\n    repository(owner:$owner,name:$repo){\n      pullRequest(number:$number){\n        reviewThreads(first:100){\n          pageInfo{ hasNextPage }\n          nodes{ isResolved comments(first:1){ nodes{ author{ login __typename } } } }\n        }\n      }\n    }\n  }' -F owner=vikashruhilgit -F repo=loomwright -F number=1286
gh api repos/vikashruhilgit/loomwright/branches/main/protection
gh api --method GET repos/vikashruhilgit/loomwright/rules/branches/main\?per_page=100 --paginate
gh api --method GET repos/vikashruhilgit/loomwright/rulesets/12578391
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1281 --json state\,mergedAt\,mergeCommit\,headRefOid\,baseRefName
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1281 --json headRefOid\,baseRefName\,statusCheckRollup
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1281 --json reviewDecision
gh api graphql -f $'query=\n  query($owner:String!,$repo:String!,$number:Int!){\n    repository(owner:$owner,name:$repo){\n      pullRequest(number:$number){\n        reviewThreads(first:100){\n          pageInfo{ hasNextPage }\n          nodes{ isResolved comments(first:1){ nodes{ author{ login __typename } } } }\n        }\n      }\n    }\n  }' -F owner=vikashruhilgit -F repo=loomwright -F number=1281
gh api repos/vikashruhilgit/loomwright/branches/main/protection
gh api --method GET repos/vikashruhilgit/loomwright/rules/branches/main\?per_page=100 --paginate
gh api --method GET repos/vikashruhilgit/loomwright/rulesets/12578391
```

### Output: `git worktree list` and `git status --porcelain`, before and after

```
$ cat "$T/before.txt"
/Users/vikashruhil/studio-work/loomwright-lanes/automate-2026-12-17-202218/L24 3d050829 [feature/replay-eval-sharp-outcome-label]
---
 M loomwright/docs/result-schemas/replay-eval-result.md
 M loomwright/scripts/outcome-label.sh
 M loomwright/scripts/replay-eval.sh
 M loomwright/scripts/test-outcome-label.sh
 M loomwright/scripts/test-replay-eval.sh
---
3d0508292d54f71d7e33faf121e58d9d56ac3fd5
1331503821 3730
$ cat "$T/after.txt"
/Users/vikashruhil/studio-work/loomwright-lanes/automate-2026-12-17-202218/L24 3d050829 [feature/replay-eval-sharp-outcome-label]
---
 M loomwright/docs/result-schemas/replay-eval-result.md
 M loomwright/scripts/outcome-label.sh
 M loomwright/scripts/replay-eval.sh
 M loomwright/scripts/test-outcome-label.sh
 M loomwright/scripts/test-replay-eval.sh
---
3d0508292d54f71d7e33faf121e58d9d56ac3fd5
1331503821 3730
$ cmp "$T/before.txt" "$T/after.txt" && echo identical
identical
```

(Each file is `git worktree list`, then `git status --porcelain` (the uncommitted fix files), then HEAD and a
`cksum` of `git for-each-ref`, each section after a `---` line.)

### Output: both local files, and the result line's status and keys

```
$ wc -l .supervisor/eval/replay-*.jsonl     # before the run
       4 .supervisor/eval/replay-prs.jsonl
       1 .supervisor/eval/replay-results.jsonl
       5 total
$ ls .supervisor/eval/replay-*.jsonl; wc -l .supervisor/eval/replay-*.jsonl     # after the run
.supervisor/eval/replay-prs.jsonl
.supervisor/eval/replay-results.jsonl
       8 .supervisor/eval/replay-prs.jsonl
       2 .supervisor/eval/replay-results.jsonl
      10 total
$ sed -n 's/^REPLAY_EVAL_RESULT: //p' "$T/out.txt" | jq -r .status
ok
$ sed -n 's/^REPLAY_EVAL_RESULT: //p' "$T/out.txt" | jq -c keys
["base","cache_hits","coverage","helpers_hash","ignore_hash","limit","matrix","now","plugin_version","precision","prs","reason","recall","replayed","repo","risk_policy_hash","schema_version","selected","since","status","window_days"]
```
