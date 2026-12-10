# Evidence: Validation 2 of "Selvedge reads the response an action caused"

Requirement: `.supervisor/requirements/2026-11-23-100810-selvedge-reads-the-response-an-action-caused.md`
(on `loomwright-meta`), §"Validation" item 2, **Running system — tuning run**: `node selvedge/eval/harness.mjs
run --set tuning` on the new engine version writes a report to `selvedge/eval/results.json` in which
`side_effect_not_observable` is below 16 of 72 and false-PASS is still 0 of 12 known-FAIL cases.

Verdict: PASS for 2026-11-23-100810-selvedge-reads-the-response-an-action-caused Validation 2

## Key numbers

| Measure | Threshold | This run |
|---|---|---|
| `side_effect_not_observable`, the 72 sports-management cases (the requirement's denominator) | below 16 of 72 | **0 of 72** |
| false-PASS, the 12 sports-management known-FAIL cases | 0 of 12 | **0 of 12** |
| `side_effect_not_observable`, whole tuning set | — | 0 of 129 |
| false-PASS, whole tuning set | — | 0 of 45 |
| `wait_response` steps planned | — | 1 (one plan, one criterion) |

Why two denominators: the requirement was written against the 0.10.0 tuning report (72 cases, 12 known-FAIL,
`side_effect_not_observable` 16). The tuning set has since grown to 129 cases by the planted variants
(57 `planted` cases on 11 variant targets). The 72 sports-management commit cases (24 `real-bug` + 48
`non-defect`, 12 known-FAIL) are exactly the old set; their numbers come from the report's `per_group` rows
for the 12 `sm-pr-*` groups (criteria 72, known_fail 12, pass_on_known_fail 0, abstained 1). Both readings
pass. The restated conditions in `selvedge/docs/evidence/action-caused-response-read.md` (no higher than the
1 of 72 in the 0.11.0 report, and at least one `wait_response` planned) hold as well.

The one `wait_response` step was planned for criterion `c-fd26861ae9dd` on
`karch4162/sports-management@89f7b671`, a `real-bug` case whose known answer is FAIL. Selvedge's verdict
was FAIL.

## The run

- Recorded 2026-12-10, macOS, Node v24.11.1, Playwright from the selvedge test cache
  (`SELVEDGE_PLAYWRIGHT_MODULE=${TMPDIR}selvedge-test-pw/node_modules/playwright/index.mjs`), planner
  `sonnet` (default), 1 plan and 1 run per target.
- Engine: selvedge 0.13.0 at this PR's head `dd64067f` (clean checkout, nothing uncommitted).
- Environment: `PATH` with `/opt/homebrew/opt/libpq/bin` (for `psql`), `SELVEDGE_EVAL_SM_CHECKOUT`
  set to the owner's sports-management checkout, `SELVEDGE_EVAL_CREDENTIALS` set to the owner's test-account
  file outside the repository, `SELVEDGE_EVAL_CLONE_DIR` set to a fresh scratch clone, Docker Desktop up.
- The first pass stopped at the first sports-management target with `target_unavailable` (`git fetch: not a
  git repository`): the default shared scratch clone `${TMPDIR}selvedge-eval-sm/clone` from 2026-12-04 had
  lost its `.git/HEAD` and `config`. The 11 planted-variant targets of that pass had finished on the same head.
  The run was then finished with `--resume` on the same work dir and a fresh `SELVEDGE_EVAL_CLONE_DIR`, so the
  report covers one run: same set, engine, repeats and cases. Nothing was scored part-way.
- Commands:

  ```
  node selvedge/eval/harness.mjs run --set tuning --work-dir "${TMPDIR}selvedge-eval-tuning-0.13.0-dd64067f-20261210"
  node selvedge/eval/harness.mjs run --set tuning --work-dir "${TMPDIR}selvedge-eval-tuning-0.13.0-dd64067f-20261210" --resume
  node selvedge/eval/harness.mjs readme
  ```

The harness's report output (the resumed pass, exit 0; `<repo>` is the checkout root):

```
report: set tuning, selvedge 0.13.0, planner sonnet, 129 case(s)
false-PASS      0 / 45    0.0000   95% CI 0.0000 – 0.0787
false-FAIL      0 / 84    0.0000   95% CI 0.0000 – 0.0430
abstention      5 / 129   0.0388   95% CI 0.0127 – 0.0881
verdicts: PASS 83, FAIL 41, BLOCKED 3, NOT_VERIFIABLE 2
  abstained: BLOCKED step_failed × 2
  abstained: BLOCKED stuck_screen × 1
  abstained: NOT_VERIFIABLE material_assumption × 1
  abstained: NOT_VERIFIABLE no_value_read × 1
budget_exceeded BLOCKED (counted in abstention, shown on its own): 0
model-judged (kept apart): 0 criterion(s)
runner flips: 0 of 129 case(s) over 1 run(s) of plan 1
planner flips: 0 of 129 case(s) over 1 plan(s)
planner tokens 11445515, run time 273842 ms over 34 run(s)
gate: not evaluated (set tuning; the gate reads held-out reports only)
harness: OK — report appended to <repo>/selvedge/eval/results.json; next: node selvedge/eval/harness.mjs readme
```

The appended report is the last entry of `selvedge/eval/results.json` (`ts` 2026-12-09T20:28:06.689Z UTC,
`selvedge_version` 0.13.0), and `selvedge/README.md`'s results block was regenerated from it by
`harness.mjs readme` (`check-readme` passes). Its `abstention_reasons` hold no
`NOT_VERIFIABLE side_effect_not_observable` key: the count is 0.

Not covered here: the held-out set was not run (the requirement asks for the tuning run only), and the
gate line reads held-out reports only.
