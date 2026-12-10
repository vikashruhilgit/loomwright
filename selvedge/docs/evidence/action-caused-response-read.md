# Evidence: Validation 2 of "Selvedge reads the response an action caused"

Requirement: `2026-11-23-100810-selvedge-reads-the-response-an-action-caused`, Validation 2 as
the owner restated it on 2026-12-09. `node selvedge/eval/harness.mjs run --set tuning` on the new
engine writes a tuning report to `selvedge/eval/results.json` in which:

1. false-PASS is 0 over the known-FAIL tuning cases;
2. `side_effect_not_observable` is no higher than in the latest committed tuning report (1 of 72,
   engine 0.11.0);
3. at least one tuning criterion was planned with a `wait_response` step.

**Result: not met. The eval stopped on an environment failure (`target_unavailable`) before it
scored anything, so no tuning report was written and this file carries no PASS verdict line.**
The item parks for the owner (see "Finishing this run" below). Nothing was re-run.

**Update 2026-12-10: the tuning run was re-run on head `dd64067f` and finished; all conditions are met.**
Result and report: `docs/evidence/selvedge-action-caused-response-tuning-run.md` (false-PASS 0 of 45,
`side_effect_not_observable` 0 of 129 and 0 of the 72 sports-management cases, one `wait_response` planned).
The record below is the first, stopped attempt.

## The run

- Recorded 2026-12-09, macOS, Node v24.11.1, Playwright 1.65.1 (`SELVEDGE_PLAYWRIGHT_MODULE`
  pointed at the selvedge test cache, `${TMPDIR}selvedge-test-pw`), planner `sonnet` (the
  default), 1 plan and 1 run per target.
- Engine: selvedge 0.13.0, base commit `1166b077` plus this change's uncommitted working tree
  (subtasks 1 and 2 and the 0.13.0 bump), so the report would carry `selvedge_version` 0.13.0.
- Environment: `SELVEDGE_EVAL_SM_CHECKOUT` set to the owner's sports-management checkout,
  `SELVEDGE_EVAL_CREDENTIALS` set to a file outside the repository (test accounts on, as for the
  0.12.x reports), Docker Desktop started for the commit targets' local Supabase.
- Command, run once:

  ```
  node selvedge/eval/harness.mjs run --set tuning --work-dir "${TMPDIR}selvedge-eval-tuning-0.13.0-20261209"
  ```

The harness's whole output (exit 1):

```
eval-set: OK — set valid (tuning 129, held-out 235 case(s))
harness: work dir <work dir>: 129 case(s) on 34 target(s), set tuning, selvedge 0.13.0, planner sonnet
harness: variant:variants/pd-03d0d5e6c6: up at http://localhost:55709; 1 plan(s) of 5 criterion(s)
harness: variant:variants/pd-03d0d5e6c6: done in 68 s
harness: variant:variants/pd-09c7cdb17e: up at http://localhost:55816; 1 plan(s) of 5 criterion(s)
harness: variant:variants/pd-09c7cdb17e: done in 65 s
harness: variant:variants/pd-14aed2d01e: up at http://localhost:55925; 1 plan(s) of 6 criterion(s)
harness: variant:variants/pd-14aed2d01e: done in 49 s
harness: variant:variants/pd-1614348f58: up at http://localhost:56069; 1 plan(s) of 5 criterion(s)
harness: variant:variants/pd-1614348f58: done in 38 s
harness: variant:variants/pd-196d5fd2d8: up at http://localhost:56148; 1 plan(s) of 6 criterion(s)
harness: variant:variants/pd-196d5fd2d8: done in 51 s
harness: variant:variants/pd-424e742e0b: up at http://localhost:56267; 1 plan(s) of 5 criterion(s)
harness: variant:variants/pd-424e742e0b: done in 49 s
harness: variant:variants/pd-4b855a0035: up at http://localhost:56375; 1 plan(s) of 5 criterion(s)
harness: variant:variants/pd-4b855a0035: done in 41 s
harness: variant:variants/pd-52435f0eae: up at http://localhost:56465; 1 plan(s) of 5 criterion(s)
harness: variant:variants/pd-52435f0eae: done in 76 s
harness: variant:variants/pd-9e92566e3e: up at http://localhost:56674; 1 plan(s) of 5 criterion(s)
harness: variant:variants/pd-9e92566e3e: done in 40 s
harness: variant:variants/pd-a8eb303fc2: up at http://localhost:56759; 1 plan(s) of 5 criterion(s)
harness: variant:variants/pd-a8eb303fc2: done in 49 s
harness: variant:variants/pd-cd2ce8ba3e: up at http://localhost:56849; 1 plan(s) of 5 criterion(s)
harness: variant:variants/pd-cd2ce8ba3e: done in 52 s
harness: FAIL target_unavailable: karch4162/sports-management@7bc87805ce3939b5b545a843cf1fa254c5554b20 — the target driver's up exited 1: target-driver: step: setup lines | target-driver: FAIL step 'setup lines': psql is not on PATH (logs: <work dir>/targets/012-ef8148c321/logs)
```

(`<work dir>` stands for the `--work-dir` above, a private temp folder.) `results.json` is
unchanged: the harness writes a report only once every target has finished, and nothing in it or
in the README results block was edited by hand.

## Why it stopped

`target-driver.sh` checks, for a commit target, that `git node npm docker supabase psql curl lsof`
are on `PATH`. On this machine `psql` comes from Homebrew's keg-only `libpq`
(`/opt/homebrew/opt/libpq/bin/psql`), which is not linked onto `PATH`, and the shell the run was
started from did not add it. The check runs at each commit target's `up`, so the 11 planted-variant
targets (which need no `psql`) were planned and run first, and the first sports-management target
stopped the run.

The harness's own preflight (`browser_unavailable`) runs before any planner token is spent; the
driver's tool check does not, so about 9.6M planner tokens (input plus output, summed from the 11
finished targets' `planner-usage.json`) were spent before the stop. A driver-tool preflight beside
the browser one would have stopped this run before the first plan. That is a follow-up for
`selvedge/eval/`, outside this change.

## What the finished targets show (not a report)

The 11 finished planted-variant targets hold 57 planned criteria in their frozen plans. Counted
from those `plan.json` files (not from a harness report, and not scored):

- `wait_response` steps planned: 0, in 0 criteria;
- `side_effect_not_observable` under `not_planned`: 0.

The remaining 23 targets (sports-management commits, 72 cases) were not planned. These counts are
partial and decide none of the three conditions.

## Finishing this run

The work dir keeps every finished target. With `psql` on `PATH` (for example
`export PATH="/opt/homebrew/opt/libpq/bin:$PATH"`) and the same environment, the owner can finish
this same run, with the same set, engine and cases, without re-planning a finished target:

```
node selvedge/eval/harness.mjs run --set tuning --work-dir "${TMPDIR}selvedge-eval-tuning-0.13.0-20261209" --resume
node selvedge/eval/harness.mjs readme
```

then record its summary output here and judge the three conditions above. The temp folder does not
survive a reboot; without it the run starts over.
