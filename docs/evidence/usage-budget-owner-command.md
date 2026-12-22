# Evidence — the usage budget answers from an owner-set command, with no command set

Item: `.supervisor/requirements/generic-claim-budget/2026-12-04-082908-the-usage-budget-answers-from-an-owner-set-command.md`.
Branch: `feature/usage-budget-owner-command` (base and HEAD `85ae3ca0`, with this change applied as uncommitted
working-tree edits). Machine: macOS Darwin 25.6.0; `bash` on PATH is GNU bash 5.3.20 (`/bin/bash` 3.2.57 is the
portability floor the suites also run on). Captured 2026-12-22 (UTC). Nothing in the fences is hand-written.

This is the requirement's Validation 2 ("an `/automate` run with `LOOMWRIGHT_BUDGET_CMD` unset records
`verdict=unknown source=none` at its budget step and picks the item"), run on a scratch git repo holding a one-item
Queue run file, with `LOOMWRIGHT_BUDGET_CMD` and `LOOMWRIGHT_BUDGET` both unset.

## Decisions taken inside the requirement's wording

- **`scripts/adapters/usage-budget.sh` is kept** as a one-line `exec` of core `scripts/usage-budget.sh`, after the
  `scripts/adapters/pr-claim.sh` precedent; the requirement's AC1 allows either and asks the choice to be stated.
- **`configured` stays the policy's probe, keyed on the command, so no command keeps the off line.**
  `LOOMWRIGHT_BUDGET_CMD` unset or empty answers `configured=no source=none`, so `automate-budget.sh` keeps writing
  `budget: off (no budget source configured)` and every item starts (`loomwright/docs/result-schemas/automate-run.md`:
  "No source is no budget, never an unknown reading"); a value that is not an executable regular file answers
  `configured=yes`, so a mis-set command is loud (unknown, logged). A direct question to the reader with no command
  answers `verdict=unknown … source=none`. This keeps `automate-budget.sh`'s policy byte-for-byte (the requirement's
  first non-goal), so Validation 2's `verdict=unknown source=none` is met at the reader, and the budget step's
  Progress line stays the existing `budget: off (no budget source configured)`. Both lines are shown below.

## How the outputs map to the budget step

`automate-budget.sh fit` below is exactly the call the PICK `budget` step makes (`loomwright/skills/automate-loop/per-item-loop.md` "PICK-time usage-budget check": `scripts/automate-budget.sh fit … --max 1 -- <next item>`; the driver `automate-next-step.sh` runs it as `automate-budget.sh fit --run-file "$RF" --run-id "$RUN_ID" --root "$ROOT" --max 1 -- "$it"`).
The real driver's budget step is then shown through `test-automate-next-step.sh --part 17-usage-budget`, whose
UB-U15 leg drives `automate-next-step.sh`'s PICK with the command setting empty (no command), asserts no budget
call, the one `budget: off (no budget source configured)` line, and the `picked` line.

Verdict: PASS for 2026-12-04-082908-the-usage-budget-answers-from-an-owner-set-command Validation 2

## The reader, its probe and the policy, with no command set

```
$ env | grep -c ^LOOMWRIGHT_BUDGET
0
$ cat /var/folders/jh/sbkxjbkj7y959rkxq2m61rbw0000gn/T/tmp.d10hTvAMcZ/scratch/run.md
# Automate Run: evidence
## Status: running
## Queue
- [ ] .supervisor/requirements/ev/a.md
## Progress
- 2026-12-22T00:00:00Z run created
$ bash loomwright/scripts/usage-budget.sh fit --estimate 0
verdict=unknown fit_count=null binding=null resume_at=null source=none estimate_pct=null confidence=null samples=null remaining_pct=null exit=null reason=no budget command: LOOMWRIGHT_BUDGET_CMD is not set
exit status: 0
$ bash loomwright/scripts/usage-budget.sh configured
configured=no source=none reason=no budget command: LOOMWRIGHT_BUDGET_CMD is not set
exit status: 0
$ bash loomwright/scripts/automate-budget.sh fit --run-file /var/folders/jh/sbkxjbkj7y959rkxq2m61rbw0000gn/T/tmp.d10hTvAMcZ/scratch/run.md --run-id automate-evidence --root /var/folders/jh/sbkxjbkj7y959rkxq2m61rbw0000gn/T/tmp.d10hTvAMcZ/scratch -- .supervisor/requirements/ev/a.md
verdict=off
start=1
progress=2026-12-22T14:05:59Z budget: off (no budget source configured)
exit status: 0
```

## The real driver's PICK with no command set

```
$ env -u LOOMWRIGHT_BUDGET_CMD -u LOOMWRIGHT_BUDGET bash loomwright/scripts/test-automate-next-step.sh --part 17-usage-budget
== test-automate-next-step.sh — driver: /Users/vikashruhil/studio-work/loomwright-lanes/automate-2026-12-17-202218/L15/loomwright/scripts/automate-next-step.sh — part 17-usage-budget
  ok: driver passes bash -n
-- UB. usage budget A: the start-boundary check before picked
  ok: UB-U1 (AC7, AC9): fits ⇒ estimate --kind automate-item --size M --repo acme/widgets, fit --estimate 0.8; the pinned estimate line before picked
  ok: UB-U2/U3 (AC10, AC12, AC14): does-not-fit ⇒ the budget_deferred park (no picked line, the pinned message, lock released, budget plan argv); --resume with the stub flipped asks fit again and picks the first Queue item
  ok: UB-U4 (AC15): exit 20 / crash / watchdog ⇒ the pinned fail-open line, one budget_check unknown row, picked
  ok: UB-U15: no budget source configured ⇒ no budget call, ONE budget: off (no budget source configured) line per run, picked; a 3-item wave starts 3
  ok: UB-U5 (AC16): exit 2 ⇒ the ERROR line on ## Progress and stderr, one error row, picked
  ok: UB-U14 (AC6, AC10, AC16): a reason holding ' verdict=fits … reason=' — exit 10 still parks budget_deferred, exit 2 still writes the ERROR line
  ok: UB-U6 (AC8): Touches unknown ⇒ no estimate call; fit --estimate 0 answering 10 defers, 0 starts one
  ok: UB-U7 (AC5): the switch off ⇒ no budget call, ONE budget: off line per run, picked
  ok: UB-U8 (AC13): inside a lane ⇒ no budget call and no budget line, picked
  ok: UB-U9 (AC11): the wave — fit 0, 0, 10 ⇒ start=2, plan --queued names the third; unknown first ⇒ start=1; --max caps the prefix
  ok: UB-U13 (AC12, AC16): an estimate's exit 2 ⇒ the ERROR line, no fit; budget plan failing ⇒ budget plan failed (1); no origin ⇒ no estimate, fit --estimate 0; a later item's unknown, error or missing estimate ⇒ at most one lane plus its budget_check row
  ok: UB-U10 (AC6): empty reader output ⇒ unknown (empty_output), start=1
  ok: UB-U11 (AC13, AC29(c)): PICK's one fit, then the stub answering 10 — every fresh phase still runs and no budget argv follows picked
  ok: UB-U12 (AC23): current-set --pause-reason budget_deferred is accepted (CURRENT_PAUSE_ENUM)
  (part 17-usage-budget: 120s)
PASS: 15 FAIL: 0 (part 17-usage-budget)
```

## Honest limits

- No live `/automate` session was started: the driver's PICK runs inside the part-17 harness (stub `gh`, scratch
  checkout, the real `automate-next-step.sh` and `automate-budget.sh`), not in an owner's session.
- No real budget command was run: none exists on this machine, which is the case this Validation covers. The
  command protocol itself is covered by `loomwright/scripts/test-usage-budget.sh` against a stub command.
