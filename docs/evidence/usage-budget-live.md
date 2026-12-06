# Usage budget A — live, pin-mutation and extraction evidence

Item: `.supervisor/requirements/usage-budget/2026-11-30-214716-budget-a-automate-start-boundaries.md`.
Branch: `feature/budget-a-automate-start-boundaries` (PR base `afda0a2`). Machine: the owner's Mac, macOS
Darwin 25.6.0, `/bin/bash` 3.2.57, Homebrew bash 5.3.20, node v24.11.1. Date: 2026-12-02.

This file covers three owner conditions: AC28 (moving the checkout resolver and the CLI watchdog out of
`pr-claim.sh` changes nothing), AC29 (each new static or capture check turns red under its pin mutation and
green without it), and AC27 (the running-system Validation steps 2 and 3). Two live legs could not be run
from an agent session. Section 3 says why and gives the exact commands for the owner.

## 0. Owner decisions after the Phase 4.5 escalation (2026-12-02)

The self-heal loop escalated three questions. The owner answered two of them:

- **AC15/AC16 — a later wave item answering unknown, error or with no estimate: cap at ONE lane.** The written
  rule (`skills/automate-loop/lanes.md` step 6, "Unknown or a CLI error ⇒ at most ONE lane") wins over the
  fitted prefix the code kept. `automate-budget.sh` now starts one lane (`start=1`) and writes a `budget_check`
  row for that answer, whichever item gives it. `17-usage-budget.sh` U13 covers it: two items fit, then the
  third answers unknown, error or has no estimate ⇒ `start=1` and exactly one row. The U13 run on the previous
  policy, with only its line wording updated, fails with `start=2`.
- **AC14 — the Status-line clause: amended.** The resume time is shown in `## Current`'s `budget_resume_at`
  line and in the park message; `## Status:` stays the plain `paused` that the run file's readers match
  exactly (`loomwright/docs/result-schemas/automate-run.md` "The usage budget").

The third, AC27's live legs (section 3), is still the owner's to run or waive.

## 1. AC28 — the extraction preserves behaviour

The owner amended AC28 at Phase 1.5 (`SUP-OVERLAP`, proceed-anyway), because #1071 (`afda0a2`) landed on
`main` after the brief was planned and changed `pr-claim.sh`, `test-pr-claim.sh` and `automate-run.md`:
"AC28 reads against the PR base afda0a2: git diff afda0a2..HEAD must show no change to
loomwright/scripts/adapters/orca/test-pr-claim.sh, and it must pass unchanged (lease vectors and live-claim
legs included)."

`test-pr-claim.sh` is byte-identical to the PR base:

```
$ git diff afda0a2 -- loomwright/scripts/adapters/orca/test-pr-claim.sh | wc -l
       0
$ git diff --stat afda0a2 -- loomwright/scripts/adapters/orca/test-pr-claim.sh
$
```

It passes unchanged, every leg included (the lease vectors and the live-claim legs), under bash 5 as CI
runs it:

```
$ PATH=/opt/homebrew/bin:$PATH bash loomwright/scripts/adapters/orca/test-pr-claim.sh
…
  ok: all 59 taken/renewed lease_until values match accept_re

test-pr-claim: 337 passed, 0 failed
rc=0
```

Under macOS `/bin/bash` 3.2 the file does not parse. This was already true at the base and is not caused by
this change: the file is byte-identical to `afda0a2`, and whether a file parses depends only on its text and
the interpreter. The 3.2 parser rejects a `case … esac` inside `$( … )` in the seams leg:

```
$ /bin/bash loomwright/scripts/adapters/orca/test-pr-claim.sh
…
loomwright/scripts/adapters/orca/test-pr-claim.sh: line 1174: syntax error near unexpected token `;;'
loomwright/scripts/adapters/orca/test-pr-claim.sh: line 1174: `check $(case "$OUT" in *" checkout=claim_guard") true ;; *) false ;; esac; echo $?) "seams: guard_marker — a settings hook command ending in it resolves the checkout" "$OUT"'
rc=2
```

**Statement:** `resolve_checkout`, `run_watched`, `kill_tree` and `descendants` moved from `pr-claim.sh` into
the sourced `orca-lib.sh`, and the move changes no `pr-claim.sh` behaviour. `test-pr-claim.sh` asserts every
subcommand's output lines, exit codes and watchdog behaviour, and it passes 337/337 with no edit. Every #1071
change in `pr-claim.sh` and `automate-run.md` is kept.

## 2. AC29 — pin mutations: red with the mutation, green without

Each mutation below was applied to the working tree by hand as a one-literal substitution, the guarding suite
run, the file restored (by the exact reverse substitution or `git checkout -- <file>`, then compared with a
saved copy), and the suite run again. No mutation was left in place: `git diff -- loomwright/scripts` was
empty after every revert.

### (a) The no-unset grep — `test-automate-lanes.d/06-phase-sessions.sh` AN37 (Pin mutations row 10)

Mutation: in `loomwright/scripts/automate-lanes.d/phase.sh`, `envu+=("LOOMWRIGHT_UNATTENDED=$ph_kind")` →
`envu+=(-u LOOMWRIGHT_UNATTENDED)` (the array `-u` form).

```
$ git diff loomwright/scripts/automate-lanes.d/phase.sh | grep '^[-+] '
-  envu+=("LOOMWRIGHT_UNATTENDED=$ph_kind")
+  envu+=(-u LOOMWRIGHT_UNATTENDED)
```

Red (`bash loomwright/scripts/test-automate-lanes.sh`, the 06 part runs inside the full suite; it refuses to
run standalone):

```
FAIL - AN37 no file under loomwright/ unsets or blanks LOOMWRIGHT_UNATTENDED or LOOMWRIGHT_RUN_ID (tests use env -i + a whitelist)
       expected [] got [loomwright/scripts/automate-lanes.d/phase.sh:144:  envu+=(-u LOOMWRIGHT_UNATTENDED)]
ok   - AN37b the scan's enumeration covers the phase launcher (non-vacuous)
ok   - AN37c every forbidden form is caught (unset, unset -v, env -u, array -u, --unset=, empty NAME=, NAME='')
ok   - AN37d the allowed forms are not flagged (a set word, a longer name, prose)
FAIL - AN37m no-unset mutant not built
passed: 1434  failed: 13
rc=1
```

The same mutation also turns the marker capture legs red (AN32, AN32b–d, AN33, AN35), because the phase env
loses its kind. AN36/AN36b/AN36d/AN37m are the suite's own in-suite mutation controls; they report "mutant not
built" or a wrong expectation when the file is already mutated, which is expected. The 13 failures:

```
FAIL - AN25 phase env: LOOMWRIGHT_CLAIM_HOLDER is the run file's claim_holder, not the coordinator's
FAIL - AN25b … the claim adapter's settings inherited with the same values (an unset one stays unset)
FAIL - AN32 launch-pad phase: LOOMWRIGHT_RUN_ID = the run file's own id, LOOMWRIGHT_UNATTENDED=launch-pad (foreign env ignored)
FAIL - AN32b supervisor phase: the run's id, kind automate
FAIL - AN32c drain phase: the run's id, kind automate
FAIL - AN32d the fix-now re-drain (a second drain launch): the run's id, kind automate
FAIL - AN33 a lane's phase: LOOMWRIGHT_RUN_ID = lane.json's parent_run_id (the coordinator's), never the lane's own run id
FAIL - AN35 a clean (env -i) launcher env: both markers still set from the run file
FAIL - AN36 phase kind mutant not built
FAIL - AN36b mutation (the phase spawn's LOOMWRIGHT_RUN_ID word deleted) ⇒ the launcher's foreign run id reaches the phase
FAIL - AN36d mutation (the lane.json parent_run_id read dropped) ⇒ a lane's phase carries the lane's own run id
FAIL - AN37 no file under loomwright/ unsets or blanks LOOMWRIGHT_UNATTENDED or LOOMWRIGHT_RUN_ID (tests use env -i + a whitelist)
FAIL - AN37m no-unset mutant not built
```

Green (the mutation reverted, the same suite):

```
$ git diff --quiet -- loomwright/scripts && echo CODE_CLEAN
CODE_CLEAN
$ bash loomwright/scripts/test-automate-lanes.sh
…
ok   - AN25 phase env: LOOMWRIGHT_CLAIM_HOLDER is the run file's claim_holder, not the coordinator's
ok   - AN32 launch-pad phase: LOOMWRIGHT_RUN_ID = the run file's own id, LOOMWRIGHT_UNATTENDED=launch-pad (foreign env ignored)
ok   - AN32b supervisor phase: the run's id, kind automate
ok   - AN33 a lane's phase: LOOMWRIGHT_RUN_ID = lane.json's parent_run_id (the coordinator's), never the lane's own run id
ok   - AN35 a clean (env -i) launcher env: both markers still set from the run file
ok   - AN36 mutation (the phase spawn's LOOMWRIGHT_UNATTENDED word deleted) ⇒ the launcher's foreign kind reaches the phase
ok   - AN37 no file under loomwright/ unsets or blanks LOOMWRIGHT_UNATTENDED or LOOMWRIGHT_RUN_ID (tests use env -i + a whitelist)
ok   - AN37b the scan's enumeration covers the phase launcher (non-vacuous)
ok   - AN37c every forbidden form is caught (unset, unset -v, env -u, array -u, --unset=, empty NAME=, NAME='')
ok   - AN37d the allowed forms are not flagged (a set word, a longer name, prose)
ok   - AN37m mutation (phase.sh's kind word flipped to the array -u form) ⇒ the scan reports it (a clean copy: none)
passed: 1447  failed: 0
rc=0
```

### (b) The retired-source grep — `adapters/orca/test-usage-budget.sh` leg G (Pin mutations row 11)

Mutation: in `loomwright/scripts/adapters/orca/usage-budget.sh`, the `BUDGET_REL=` line gains the retired
script's name as the row says (`budget.js'` → `budget.js' # <retired script>'`).

```
-BUDGET_REL='cli/lib/cli/src/budget.js'
+BUDGET_REL='cli/lib/cli/src/budget.js' # usage-ok.sh'
```

Red:

```
$ bash loomwright/scripts/adapters/orca/test-usage-budget.sh
…
  FAIL: seams: exit 0, six lines; budget_rel is BUDGET_REL; env_checkout / claim_step_rel / guard_marker are pr-claim.sh's — rc=0 budget_rel_not_the_constant
…
== G: the retired budget source is named nowhere under loomwright/ ==
  FAIL: no file under loomwright/ names the retired script, its data dir or its env name (1899 files scanned) — loomwright/scripts/adapters/orca/usage-budget.sh
test-usage-budget: 39 passed, 2 failed
rc=1
```

(The row's literal leaves a stray `'`, so the seams leg reads the constant wrongly and fails too; leg G is the
pin.) Green:

```
$ bash loomwright/scripts/adapters/orca/test-usage-budget.sh
…
== G: the retired budget source is named nowhere under loomwright/ ==
  ok: no file under loomwright/ names the retired script, its data dir or its env name (1899 files scanned)
test-usage-budget: 41 passed, 0 failed
rc=0
```

### (c) The running-step capture — `test-automate-next-step.d/17-usage-budget.sh` U11 (Pin mutations row 12)

Mutation: in `loomwright/scripts/automate-next-step.sh`, `then NEXT=plan;` → `then NEXT=budget;` (the step
after `picked` re-enters the budget step).

```
-  if ns_fresh && [ -z "$(ns_checkpoint_task)" ]; then NEXT=plan; else NEXT=run; fi
+  if ns_fresh && [ -z "$(ns_checkpoint_task)" ]; then NEXT=budget; else NEXT=run; fi
```

Red (the mutation applied with an exact one-literal substitution):

```
$ bash loomwright/scripts/test-automate-next-step.sh --part 17-usage-budget
…
FAIL: UB-U11: --start pick ⇒ exit 0 '{"do":"park","step":"budget","run_id":"automate-2026-10-13-181331","item":".supervisor/requirements/parallel-automate/18-backlog-board-and-right-size.md","pr":null,"coordinator_model":"session","statu…
PASS: 12 FAIL: 1 (part 17-usage-budget)
rc=1
```

The walk re-entered the budget step after `picked`, so the stub's later `10` (does not fit) parked a running
item. Green (the reverse substitution applied, the file compared byte-for-byte with a saved copy):

```
$ cmp loomwright/scripts/automate-next-step.sh <saved copy> && echo RESTORED_IDENTICAL
RESTORED_IDENTICAL
$ bash loomwright/scripts/test-automate-next-step.sh --part 17-usage-budget
…
  ok: UB-U11 (AC13, AC29(c)): PICK's one fit, then the stub answering 10 — every fresh phase still runs and no budget argv follows picked
PASS: 13 FAIL: 0 (part 17-usage-budget)
rc=0
```

### (d) The dispatcher `LOOMWRIGHT_RUN_ID` pass-through — `test-dispatch-pr-review.sh` section 51 (Pin mutations row 13)

Mutation: in `loomwright/scripts/dispatch-pr-review.sh`, `env LOOMWRIGHT_UNATTENDED=worker` →
`env -i LOOMWRIGHT_UNATTENDED=worker` (the runner no longer inherits the dispatching session's run id).

```
-env LOOMWRIGHT_UNATTENDED=worker "$_bin" -p --permission-mode "$_pmode" … --session-id "$_sid" "$_pr" >>"$_log" 2>&1 </dev/…
+env -i LOOMWRIGHT_UNATTENDED=worker "$_bin" -p --permission-mode "$_pmode" … --session-id "$_sid" "$_pr" >>"$_log" 2>&1 </dev/…
```

Red:

```
$ bash loomwright/scripts/test-dispatch-pr-review.sh
…
  FAIL: regime probe REAL permissive-refused wrong (rc=0 args='cwd=<tmp> args=-p --permission-mode dontAsk …
  FAIL: real launch holder env wrong (rc=0 holder='unset')
  FAIL: mutation control (no SessionStart pre-run): the mutant did not block [rc=0 armed=yes]
== 51. (usage budget A5) spawn markers: the detached runner carries LOOMWRIGHT_UNATTENDED=<worker kind> and inherits the dispatching session's LOOMWRIGHT_RUN_ID (never invented); mutation controls ==
  FAIL: runner markers wrong with a dispatching run id ('run=unset kind=worker')
  FAIL: MUTATION CONTROL (run id pass-through): mutant not built
  FAIL: MUTATION CONTROL (worker kind) did not discriminate ('run=unset kind=automate')
RESULT: 71 passed, 6 failed
rc=1
```

Section 51's first leg is the pin: the runner sees `run=unset`. `env -i` also clears the rest of the
inherited environment, so the permission-regime probe and the claim-holder leg go red too, and the two
section-51 mutation controls report "mutant not built" or a wrong expectation because the file is already
mutated. Green (the reverse substitution, byte-identical to the saved copy):

```
$ bash loomwright/scripts/test-dispatch-pr-review.sh
…
RESULT: 77 passed, 0 failed
rc=0
```

### Row 7 — a unique literal, pinned by `15-lane-seams.sh` again

As first written, row 7's mutation (flip ` budget_deferred ` → ` ` in `automate-helpers.d/runfile.sh`)
matches 4 times in that file, so `run-pin-mutations.sh` reports `unverified (mutation_does_not_apply: 4
matches)`. Since review round 1, `15-lane-seams.sh` asserts `budget_deferred` itself (its BUDGETDEFER legs), so
the row points back at that file and uses a literal that occurs exactly once (the `CURRENT_PAUSE_ENUM` line):

| Pin | Mutation |
|-----|----------|
| `loomwright/scripts/test-automate-helpers.d/15-lane-seams.sh` — `current-set --pause-reason budget_deferred` accepted (BUDGETDEFER) | flip ` claim_unreadable budget_deferred live_lane ` → ` claim_unreadable live_lane ` in `loomwright/scripts/automate-helpers.d/runfile.sh` |

`run-pin-mutations.sh` applies it now (the row above, plus the same mutation against `17-usage-budget.sh`'s
UB-U12, in a one-section scratch brief; each pin is run unmutated first and must be green, then on the mutant):

```
$ grep -c ' claim_unreadable budget_deferred live_lane ' loomwright/scripts/automate-helpers.d/runfile.sh
1
$ bash loomwright/scripts/run-pin-mutations.sh <scratch brief> --root "$PWD" --timeout 600
pin-mutation 1: held — loomwright/scripts/test-automate-helpers.d/15-lane-seams.sh :: flip ` claim_unreadable budget_deferred live_lane ` → ` claim_unreadable live_lane ` in `loomwright/scripts/automate-helpers.d/runfile.sh`
pin-mutation 2: held — loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh :: flip ` claim_unreadable budget_deferred live_lane ` → ` claim_unreadable live_lane ` in `loomwright/scripts/automate-helpers.d/runfile.sh`
pin-mutations: 2 held, 0 not_held, 0 unverified (0 cached)
$ git diff --stat -- loomwright/scripts/automate-helpers.d/runfile.sh
$
```

### The other rows (run by the Execute Manager with `scripts/run-pin-mutations.sh`)

Source: the per-subtask result files `.supervisor/pin-mutations/2026-12-02-budget-a-automate-start-boundaries.{1,2,3}.tsv`
(gitignored, so they are not in this PR). Their verdicts: subtask 1 has 3 held; subtask 2 has 3 held (rows 13–15;
the 06 part's rows have no verdict line); subtask 3 has 5 held and 1 not_held (row 7).

| Row | Pin | Result |
|-----|-----|--------|
| 1 | `test-usage-budget.sh` — timeout ⇒ `reason=timeout` | held |
| 2 | `test-usage-budget.sh` — `pr-claim.sh` and the adapter resolve the same checkout | held |
| 3 | `17-usage-budget.sh` — does-not-fit ⇒ `budget_deferred` park, no `picked` | held |
| 4 | `17-usage-budget.sh` — no budget call inside a lane | held |
| 5 | `17-usage-budget.sh` — `--parallel 3`, `fitCount` 2 ⇒ exactly lanes 1–2 | held |
| 6 | `17-usage-budget.sh` — unknown ⇒ starting 1 | held |
| 7 | the section above | held (`run-pin-mutations.sh`, the unique literal) |
| 8, 9 | `06-phase-sessions.sh` — phase kind word / lane run id word deleted | `unverified (pin_red_unmutated)`: the 06 part refuses to run standalone under `run-pin-mutations.sh`; the in-suite controls AN36 and AN36c apply the same mutations and pass in the green run of (a) |
| 10 | (a) above | red/green by hand above |
| 11, 12, 13 | (b), (c), (d) above | held; red/green by hand above |
| 14, 15 | `test-dispatch-pr-review.sh` / `test-dispatch-pr-postmortem.sh` — `LOOMWRIGHT_UNATTENDED=worker` | held |

## 3. AC27 — running system (Validation steps 2 and 3)

The live loomwright-orca checkout on this Mac is `/Users/vikashruhil/Documents/work/personal/loomwright-orca`
(at `d5ce666`). It was only read: no build, no write, no git, no npm in it. The installed claim guard in
`~/.claude/settings.json` names it.

### Validation 2 — what ran

The adapter's seams, and live answers from the real `budget.js` through the adapter, first with the checkout
resolved from the claim-guard entry, then from the checkout setting:

```
$ bash loomwright/scripts/adapters/usage-budget.sh seams
env_checkout=LOOMWRIGHT_ORCA_CHECKOUT
budget_rel=cli/lib/cli/src/budget.js
claim_step_rel=cli/lib/cli/src/claim-step.js
guard_marker=loomwright-claim-guard
env_watchdog=LOOMWRIGHT_BUDGET_WATCHDOG_S
env_switch=LOOMWRIGHT_BUDGET
$ bash loomwright/scripts/adapters/usage-budget.sh fit --estimate 0
verdict=fits fit_count=1 binding=null resume_at=null source=claim_guard estimate_pct=0 confidence=null samples=null remaining_pct=8 exit=0 reason=1 × 0% fits in 8% left today
$ bash loomwright/scripts/adapters/usage-budget.sh fit --estimate 0.8
verdict=fits fit_count=1 binding=null resume_at=null source=claim_guard estimate_pct=0.8 confidence=null samples=null remaining_pct=8 exit=0 reason=1 × 0.8% fits in 8% left today
$ bash loomwright/scripts/adapters/usage-budget.sh estimate --kind automate-item --size S --repo vikashruhilgit/loomwright
verdict=fits fit_count=null binding=null resume_at=null source=claim_guard estimate_pct=null confidence=none samples=0 remaining_pct=null exit=0 reason=exit 0
$ LOOMWRIGHT_ORCA_CHECKOUT=/Users/vikashruhil/Documents/work/personal/loomwright-orca bash loomwright/scripts/adapters/usage-budget.sh fit --estimate 0
verdict=fits fit_count=1 binding=null resume_at=null source=env estimate_pct=0 confidence=null samples=null remaining_pct=8 exit=0 reason=1 × 0% fits in 8% left today
```

A `/automate` PICK on a sandbox repo, driven by this branch's driver against the live CLI. The sandbox is a
throwaway git repo with one Queue item, a run file from the run-file template and an origin URL on a
non-GitHub host, so it is outside the PR-claim scope and nothing reaches a real PR. A `gh` stand-in answers
`[]` to the trail gate's one `pr list`. The driver only prints its next instruction (here the `/autonomous`
spawn) and nothing ran it, so no session started. The live estimate had no samples (`confidence none`), so the policy asked
`fit --estimate 0` and applied the fail-open rule:

```
$ cd <sandbox> && LOOMWRIGHT_GH_BIN=<gh stand-in> bash <branch>/loomwright/scripts/automate-next-step.sh \
    .supervisor/automate/automate-2026-12-02-120000.md --start pick --inline-phases --session-id live-sb1-0001
{"do":"spawn","step":"run","run_id":"automate-2026-12-02-120000","item":".supervisor/requirements/sandbox/01-hello.md",…,"what":"/autonomous run",…}
rc=0
$ sed -n '/^## Current/,$p' .supervisor/automate/automate-2026-12-02-120000.md
## Current
- item: .supervisor/requirements/sandbox/01-hello.md | status: running | pr: null | branch: null
- pause_reason: null
## Progress
- trail-gate: clear — no open trail PR; sync skipped — base_branch_unresolved
- trail-unstage: skipped — nothing staged
- 2026-12-02T06:31:00Z budget: unknown (no estimate: confidence none, fit --estimate 0: 1 × 0% fits in 8% left today; source=claim_guard) — fail-open, starting 1
- 2026-12-02T06:31:01Z picked .supervisor/requirements/sandbox/01-hello.md
- 2026-12-02T06:31:01Z auto_review suppressed (backup automate-2026-12-02-120000.config-backup.json) — running /autonomous --single-iteration
$ cat .supervisor/logs/live-sb1-0001.jsonl
{"event":"budget_check","verdict":"unknown","reason":"no estimate: confidence none, fit --estimate 0: 1 × 0% fits in 8% left today","source":"claim_guard"}
```

The real store was not written. The CLI's only write target, `usage-history.jsonl`, does not exist before or
after, and the two files it reads hash the same just before the sandbox run and after it (06:31:28Z; Orca's
own probe rewrites `usage-budget.json` about every 15 minutes, and its last probe was at 06:17:49Z):

```
$ cd "~/Library/Application Support/orca/plugins-data/vikashruhilgit.loomwright-orca"
$ ls usage-history.jsonl; shasum -a 256 usage-budget.json usage-budget-settings.json
ls: usage-history.jsonl: No such file or directory
9f86e92ca00520df016f7338cf339f23aabd4a69b474bc419f85df13e25dab8a  usage-budget.json
594c1e5ce11c293efd4a1939a523835d41a309524d19eed34cd58dbb7668c9d9  usage-budget-settings.json
```

### Validation 2 — the sandbox run (2026-12-02/03, `vikashruhilgit/studio-sandbox`)

The owner asked for both open legs to be run in the studio-sandbox repo, with the `/automate` commands typed on
their instruction. The plugin was loaded from this branch at `ae6fcb2` (`claude -p --plugin-dir <worktree>/loomwright`).

**A stand-in budget CLI, not Orca's store.** The guard boundary below still holds, so the budget answer came
from a stand-in `budget.js` placed in a temp checkout that `LOOMWRIGHT_ORCA_CHECKOUT` named (a setting the
guard does not protect). It answered `fit` with exit 10 (`does-not-fit`, `binding: daily_cap`, `resumeAt:
2026-12-03T06:00:00.000Z`) or exit 0 (`fits`), depending on a mode file. The answer still passed through this
branch's real shim, adapter and `automate-budget.sh`. What this run does NOT show is Orca's own CLI reading a
genuinely over-cap store; that stays with the owner's commands below.

**Pause (run `automate-2026-12-02-151432`, mode `over`).** PICK parked before `picked`:

```
- 2026-12-02T15:14:44Z budget: estimate 0.8% (S, medium, 12 samples) — does not fit (remaining today 0.2%)
- 2026-12-02T15:14:44Z budget: daily_cap — stories-budget/01-add-yawn.md and 0 more queued; resumes 2026-12-03 11:30 IST — run /automate --resume automate-2026-12-02-151432 then
## Status: paused
- pause_reason: budget_deferred
- budget_resume_at: 2026-12-03T06:00:00.000Z | binding: daily_cap
```

No `.supervisor/run.lock`, no branch, no PR. The stand-in's call log: `estimate --kind automate-item --size S
--repo vikashruhilgit/studio-sandbox`, `fit --estimate 0.8`, then `plan --run automate-2026-12-02-151432
--queued stories-budget/01-add-yawn.md --reason budget: daily_cap, resumes 2026-12-03T06:00:00.000Z`.

**Restart (mode `ok`, `/automate --resume automate-2026-12-02-151432`).** The resume asked again (`estimate`,
`fit` in the call log) and picked the item:

```
- 2026-12-02T15:16:15Z budget: estimate 0.8% (S, medium, 12 samples) — fits (remaining today 40%)
- 2026-12-02T15:16:15Z picked stories-budget/01-add-yawn.md
```

The item then ran Launch Pad, Supervisor and the owned drain (READY, 1 round, 0 findings, `ci` green), and
parked `awaiting_merge` on studio-sandbox PR #50. No budget call was logged after `picked`. The test PR was
closed unmerged and the item checked off `# abandoned:`; the run ended `## Status: done`.

**The spawn markers (run `automate-2026-12-03-084758`, one item, mode `ok`).** A recording `claude` first on
the coordinator's `PATH` appended `RUN_ID=${LOOMWRIGHT_RUN_ID-unset} UNATTENDED=${LOOMWRIGHT_UNATTENDED-unset}`
for every `claude` the run started, then exec'd the real binary. It was checked first both ways (unset ⇒ `unset`,
set ⇒ the value). The coordinator itself was started by absolute path, so it is not in the log:

```
03:18:15Z RUN_ID=unset                       UNATTENDED=unset        (launch.sh's `claude --help` probe)
03:18:16Z RUN_ID=automate-2026-12-03-084758  UNATTENDED=launch-pad   (Launch Pad phase session)
03:19:02Z RUN_ID=automate-2026-12-03-084758  UNATTENDED=launch-pad   (a claude it started — inherited)
03:21:01Z RUN_ID=unset                       UNATTENDED=unset        (probe)
03:21:01Z RUN_ID=automate-2026-12-03-084758  UNATTENDED=automate     (Supervisor phase session)
03:21:47Z RUN_ID=automate-2026-12-03-084758  UNATTENDED=automate     (inherited)
03:28:21Z RUN_ID=unset                       UNATTENDED=unset        (probe)
03:28:21Z RUN_ID=automate-2026-12-03-084758  UNATTENDED=automate     (drain phase session)
03:29:07Z RUN_ID=automate-2026-12-03-084758  UNATTENDED=automate     (inherited)
```

The run file's `phase=launch-pad` / `phase=supervisor` / `phase=drain` session lines (03:20:56Z, 03:28:12Z,
03:30:21Z) match those three launches. The `worker` kind was not exercised: the owned drain suppresses the
detached `dispatch-pr-review.sh` path (`suppressed_default_dispatch: true`), so that spawn stays covered by
`test-dispatch-pr-review.sh` section 51 only. Test PR #51 was closed unmerged and the run ended `done`.

**`ps` does not read another process's environment on this Mac.** `ps -e` is POSIX "every process" (692 lines
for one `-p`), and `ps eww <pid>` / `ps -E` showed no environment even for a process started under `env
NAME=value`. The capture this file used to give (below) would therefore report the markers missing; it is
replaced by the `PATH` recorder above.

### Validation 2 — what did not run, and why

Validation 2 is **not** marked PASS here. The pause, the restart and the markers ran (above); one leg is still
open. As first written, two legs were open:

1. **The over-cap PICK park.** It needs `LOOMWRIGHT_GUARD_STORE` pointing at an over-cap temp store. On this
   Mac the Orca settings guard refuses any agent command that sets that name: "Only the owner sets it, outside
   Claude Code (docs/GUARD.md)." That refusal is a deliberate boundary, so it was not worked around. The
   park's message and its `budget plan` call are covered statically by `17-usage-budget.sh` U2/U3 with a stub
   CLI.
2. **`env` inside a real Supervisor phase session** (closed by the sandbox run above). Starting one needs `phase-launch --owner-command` with the
   `/automate` command the owner typed, and no agent may invent one (launch authority,
   `skills/automate-loop/lanes.md` §"Launch authority"). The launch env each spawn path gets is captured with a
   stub `claude` by `06-phase-sessions.sh` AN32–AN35 (green in section 2 (a)).

The owner can finish the first from a terminal outside Claude Code (the guard only reads agent commands):

```sh
REAL="$HOME/Library/Application Support/orca/plugins-data/vikashruhilgit.loomwright-orca"
OVER=$(mktemp -d); echo '{}' > "$OVER/storage.json"
cp "$REAL/usage-budget-settings.json" "$OVER/"
jq '.utilization = 0.40 | .readings[-1].u = 0.40' "$REAL/usage-budget.json" > "$OVER/usage-budget.json"
shasum -a 256 "$REAL"/usage-budget*.json; ls "$REAL"/usage-history.jsonl   # before
# a sandbox repo with one Queue item (as in "what ran" above), then:
LOOMWRIGHT_GUARD_STORE="$OVER/storage.json" bash <branch>/loomwright/scripts/automate-next-step.sh \
  .supervisor/automate/<run_id>.md --start pick --inline-phases --session-id <sid>
# expect: {"do":"park","step":"budget","pause_reason":"budget_deferred",…}, no `picked` line, and the line
#   budget: <binding> — <item> and 0 more queued; resumes <time> — run /automate --resume <run_id> then
cat "$OVER/usage-history.jsonl"                                               # the budget plan line
shasum -a 256 "$REAL"/usage-budget*.json; ls "$REAL"/usage-history.jsonl   # after: unchanged
```

(The phase-env capture that used to follow here read `ps eww <pid>`, which shows no environment on this Mac;
the sandbox run above used a `PATH` recorder instead.)

Then add the outputs and the column-0 `Verdict: PASS for 2026-11-30-214716-budget-a-automate-start-boundaries
Validation 2` line here.

### Validation 3 — Orca's gate: pending

The gate's files are present in the checkout (`hooks/claim-guard/lib/hooks/claim-guard/src/main.js` and
`budget-prompt.js`; both read `LOOMWRIGHT_RUN_ID`), and the `loomwright-budget-prompt` hook is installed in
`~/.claude/settings.json`. The step needs the same owner-only over-cap store after PICK, so it is **pending**
for the owner, as Validation 3 allows. It does not hold the merge of the static proof and the step-2 proof.

## Story B — record actuals, standalone `/launch-pad` and `/review-pr` checks (2026-12-06)

Branch: `feature/usage-budget-b-record-launch-pad-review-pr`. This section is AC19 of
`2026-12-05-usage-budget-b-record-launch-pad-review-pr`. The static proof is the stub-CLI legs (AC18):
`test-review-heal-next-step.sh` (the `drain-round` record per round, none under `LOOMWRIGHT_RUN_ID`, the
`budget_deferred` enum-mirror leg), `test-dispatch-pr-review.sh` (the dispatcher's start check, the
`.supervisor/review-dispatch-deferred/<pr_hash>` file and nothing new under `.supervisor/review-dispatch/`),
`test-launch-pad-phase.sh`, `19-budget-record.sh` and `adapters/orca/test-usage-budget.sh`.

### What ran from the agent session (read-only, against the owner's live store)

Before any Story B record exists, the live source answers with no history (the "before" baseline):

```
$ bash loomwright/scripts/adapters/usage-budget.sh configured
configured=yes source=claim_guard reason=checkout resolved
$ bash loomwright/scripts/adapters/usage-budget.sh estimate --kind drain-round --size M
verdict=fits … source=claim_guard estimate_pct=null confidence=none samples=0 … exit=0 reason=exit 0
$ bash loomwright/scripts/adapters/usage-budget.sh estimate --kind automate-item --size M
verdict=fits … source=claim_guard estimate_pct=null confidence=none samples=0 … exit=0 reason=exit 0
$ bash loomwright/scripts/automate-budget.sh check --kind drain-round --pr <a real PR url> --cant-ask
decision=start
```

(`--size S` and `--size L` answer the same `samples=0` for both kinds. `estimate` without `--size` is a
caller error, `exit=2`.) The agent session ran inside an `/automate` run (`LOOMWRIGHT_RUN_ID` and
`LOOMWRIGHT_UNATTENDED` set), so that `decision=start` is the **running-step exemption** (no `fit` call, no
line), not a live fit. A standalone check needs both names unset, and the settings guard refuses an agent
command that unsets `LOOMWRIGHT_UNATTENDED` ("Only the owner changes it"), so it was not worked around. The
same guard refuses setting the kill switch from an agent command. Nothing above wrote to the store.

### What did not run, and why — the live step is the owner's

The live step records into the owner's history, and it needs one `/automate` item, which only the owner may
launch (`skills/automate-loop/lanes.md` §"Launch authority"). An agent session does not write the owner's
store, so **this step is the owner's**. Run it in the sandbox repo (`vikashruhilgit/studio-sandbox`, as in
Validation 2 above), from a Claude Code session on this branch's plugin:

```sh
REAL="$HOME/Library/Application Support/orca/plugins-data/vikashruhilgit.loomwright-orca"
wc -l "$REAL/usage-history.jsonl" 2>/dev/null || echo "no history yet"           # before
for k in automate-item drain-round; do
  bash <branch>/loomwright/scripts/adapters/usage-budget.sh estimate --kind "$k" --size M
done                                       # samples=N before (use the PR's own size bucket)
# 1. one /automate item, typed by the owner in the sandbox:   /automate --folder <dir with one item> --limit 1
#    expect, after the item's closeout or terminal park: exactly ONE new automate-item line, and NO
#    launch-pad / drain-round line from inside it (LOOMWRIGHT_RUN_ID is set in every phase session)
# 2. one standalone review on an open sandbox PR:              /review-pr <sandbox PR url>
#    expect: the budget check before round 1 (decision=start, or a BUDGET ask when over budget), then one
#    drain-round line per round, each with that round's own --started/--ended span
for k in automate-item drain-round; do
  bash <branch>/loomwright/scripts/adapters/usage-budget.sh estimate --kind "$k" --size M
done                                                                              # samples=N+1 each
tail -n 5 "$REAL/usage-history.jsonl"   # the automate-item line names the item's top-level session ids
                                        # (the pass's `session_id … phase=` Progress lines), never agent-*
```

Then paste the before/after `samples=` values and the history lines here, with the column-0 line
`Verdict: PASS for 2026-12-05-usage-budget-b-record-launch-pad-review-pr AC19`.

### Validation 2 — the live run (2026-12-06, plugin 18.10.0 at `56ea596`)

The owner asked for the run in chat. It ran in a fresh clone of `vikashruhilgit/studio-sandbox` (`main` at
`ac0f663`), so the two sandbox checkouts with live runs were untouched. The item was one requirement: add a
`hum.sh` that prints `hmm`.

**Before.** No `usage-history.jsonl` existed. Every `estimate` answered `samples=0 confidence=none`:

```
$ bash <plugin 18.10.0>/scripts/adapters/usage-budget.sh configured
configured=yes source=claim_guard reason=checkout resolved
$ … estimate --kind automate-item|drain-round|launch-pad --size S|M|L
confidence=none samples=0          (all nine)
$ wc -l "$REAL/usage-history.jsonl"
no history file yet
```

**1. One `/automate` item.** Run `automate-2026-12-06-113225` produced studio-sandbox PR #63. CI was green and
the drain ended READY after 1 round, so the PR parked `awaiting_merge`. The start check and the record wrote
these run-file lines:

```
- 2026-12-06T11:32:33Z budget: unknown (no estimate: confidence none, fit --estimate 0: no fresh usage reading (last 4686 min ago): budget not enforced; source=claim_guard) — fail-open, starting 1
- 2026-12-06T11:42:32Z budget record automate-item recorded (ok=true) — automate-item .supervisor/requirements/v2/01-add-hum-sh.md (pass 2026-12-06T11:32:33Z)
```

**2. One standalone review.** `dispatch-pr-review.sh --pr-url <#63>` was run from a session with no
`LOOMWRIGHT_RUN_ID`. Its start check printed
`budget: unknown (no fresh usage reading (last 4697 min ago): budget not enforced; source=claim_guard) — fail-open, starting 1`.
The drain ended READY after 1 round.

**After.** `usage-history.jsonl` holds exactly two lines (token totals listed below them):

```
{"v":1,"at":"2026-12-06T11:42:29.937Z","kind":"automate-item","repo":"vikashruhilgit/studio-sandbox","runId":"automate-2026-12-06-113225","size":{"files":1,"phases":3,"bucket":"S"},"startedAt":"2026-12-04T17:43:32.430Z","endedAt":"2026-12-06T11:42:24.175Z","ok":true,"pct":null,"confidence":"low","sessions":["01d65cee-…","d1b1d42b-…","2b817679-…","de3d0f03-…"]}
{"v":1,"at":"2026-12-06T11:44:53.291Z","kind":"drain-round","repo":"vikashruhilgit/studio-sandbox","runId":null,"size":{"files":1,"phases":null,"bucket":"S"},"startedAt":"2026-12-06T11:43:57.000Z","endedAt":"2026-12-06T11:44:53.000Z","ok":true,"pct":null,"confidence":"low","sessions":["e9f1383c-…"]}
tokens: automate-item {input 654, output 123009, cacheRead 51140040, cacheWrite 1449370}
        drain-round   {input 28, output 5530, cacheRead 502631, cacheWrite 95343}
```

What this shows:

- **Exactly one `automate-item` record per pass**, `ok=true`, `phases: 3`, `files: 1`. There is no
  `launch-pad` or `drain-round` line from inside the item.
- **One `drain-round` record for the standalone review's one round.** It carries that round's own session and
  its span (11:43:57–11:44:53).
- **Both start checks ran first**, and both followed the fail-open rule on `unknown`.

**What did not pass — no Verdict line yet:**

1. **`estimate` still answers `samples=0` for both kinds.** loomwright-orca's `budget-history.ts` counts only
   records with a numeric `pct`. Both lines have `pct: null`, because the source's usage reading was about 78
   hours old, so it could not turn tokens into a percentage of the cap. This is the source's input, not
   Loomwright's record. The "samples=N+1" check passes only after a run made while Orca has a fresh usage
   reading.
2. **The `automate-item` line named the coordinator's session** (`01d65cee-…`, the `phase=driver` line) next
   to the three phase sessions (`d1b1d42b-…` launch-pad, `2b817679-…` supervisor, `de3d0f03-…` drain). That
   session had been open since 2026-12-04, so the record's `startedAt` and its ~51M cache-read tokens are the
   coordinator's whole history, not the item's. The record contract names only the phase sessions. The fix is
   vikashruhilgit/loomwright PR #1123, which ships as v18.11.1.

**Still owed:** once PR #1123 is released and Orca has a fresh usage reading, run one more `/automate` item and
one standalone review. Check that `samples=` goes up by one for each kind and that the `automate-item` line names
only phase sessions. Then add the column-0 `Verdict: PASS …` line here.
