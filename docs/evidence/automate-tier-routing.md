# Evidence — /automate routes each item by tier (Validation 4)

Requirement: `2026-12-04-143406-automate-routes-each-item-by-tier`, Validation 4 (AC24 of its brief).

## What Validation 4 asks for

A real `/automate` run (fresh phases, `- tiering: on`) in a sandbox repo with a GitHub remote, on a requirement that
changes one source file and its test: the item's `tier: trivial (…)` line, no Launch Pad session, the one Supervisor
phase that opened the PR, the drain's terminal line, and the wall-clock from `picked` to `drain READY`, measured
again for a standard item.

## What was run instead, and why

That run was not made. It needs a sandbox repository the run may push to and open a PR on, and a nested
`claude -p /automate` session started from the implementing worker's session. Neither was authorised for this
run: creating a repository, pushing to a remote and starting a nested `/automate` are outward-facing actions.

What WAS run is a local sandbox that drives the REAL `loomwright/scripts/automate-next-step.sh` (this branch) with
its phases stubbed: a throwaway git repo per item (one commit, `origin/main` pointing at it, no remote), the
`run-config-suppress-restore` golden run file with `- tiering: on` added to `## Run Config`, a `gh` stub that
answers every `pr list` with `[]`, and a `claude` stub that only answers `--help`. For the trivial item (Touches
`src/a.ts`, `tests/a.test.ts`) the driver is called with `--start pick`, then given a stubbed SUPERVISOR_RESULT
naming a PR; for the standard item (four source files) it is called with `--start pick` once. No phase session ran,
so no Supervisor work, PR, drain or wall-clock figure exists.

It shows the routing: the trivial item gets the `tier:` line, `tier brief written <brief>` and a Supervisor phase
spawn on that brief straight after `picked`, with no Launch Pad spawn and no `phase=launch-pad` session line; after
the stubbed report the next instruction is the unchanged owned drain. The standard item gets its `tier:` line and
the Launch Pad spawn, as before. The hermetic suite pins the same route with mutants:
`bash loomwright/scripts/test-automate-next-step.sh --part 19-tier-route` (TG1–TG8) and
`bash loomwright/scripts/test-supervisor-next-step.sh` (B15t, the `tier_exceeded` stop).

Not shown, because nothing real ran: the drain's terminal line, the `picked` → `drain READY` wall-clock for either
item, and whether the trivial Supervisor phase is in fact faster than Launch Pad + Supervisor.

Verdict: FAIL for 2026-12-04-143406-automate-routes-each-item-by-tier Validation 4 — no live nested /automate run was made (no pushable sandbox remote and no nested claude -p session were authorised), so no PR, drain line or wall-clock exists; the local sandbox below shows the routing only.

```text
=== trivial item: one source file and its test
$ automate-next-step.sh <runfile> --start pick --non-interactive --session-id coordsb1
  exit 0 (4s) do=spawn step=run what=/autonomous run phase=supervisor
  invocation: /loomwright:supervisor job: .supervisor/jobs/pending/2026-12-15-39b-run-lock-and-guard-arm-trivial.md --non-interactive
  brief on disk: .supervisor/jobs/pending/2026-12-15-39b-run-lock-and-guard-arm-trivial.md (66 lines; - **Workers:** 1 - **Mode:** single-agent - **Tier:** trivial )
$ automate-next-step.sh <runfile> --session-id coordsb1 --result {"supervisor_result_file":"<sandbox>/trivial-item/.supervisor/automate/automate-2026-10-13-181331.supervisor-result.md","session_id":"supsb1","run_note":"stubbed Supervisor phase"}
  exit 0 (1s) do=spawn step=drain what=owned drain phase=drain
  invocation: /review-pr https://github.com/sandbox/repo/pull/7 --until-mergeable --no-auto-postmortem
  ## Current / ## Progress after the pass's RUN:
    ## Current
    - item: .supervisor/requirements/automate-followups/39b-run-lock-and-guard-arm.md | status: running | pr: https://github.com/sandbox/repo/pull/7 | branch: feature/trivial-item-trivial
    - pause_reason: null
    - tier: trivial | tier_reasons: 1 source, 1 test, 2 total; low risk
    ## Progress
    - 2026-10-14T09:15:17Z resumed (--resume automate-2026-10-13-181331) — meta-entry: pulled loomwright-meta; closeout-others: nothing; resume-glob --finalize: this run only; current-rebuild: skipped; reconcile-status: 0 plan rows; dismissed-pending: 0
    - trail-gate: clear — no open trail PR; sync skipped — already synced (main at origin/main)
    - trail-unstage: skipped — branch mode
    - 2026-10-14T09:15:31Z picked .supervisor/requirements/automate-followups/39b-run-lock-and-guard-arm.md
    - trail-gate: clear — no open trail PR; sync skipped — git fetch failed
    - trail-unstage: skipped — nothing staged
    - 2026-12-15T18:12:47Z budget: off (no budget source configured)
    - 2026-12-15T18:12:47Z picked .supervisor/requirements/automate-followups/39b-run-lock-and-guard-arm.md
    - 2026-12-15T18:12:48Z tier: trivial (1 source, 1 test, 2 total; low risk)
    - 2026-12-15T18:12:48Z tier brief written .supervisor/jobs/pending/2026-12-15-39b-run-lock-and-guard-arm-trivial.md
    - 2026-12-15T18:12:48Z session_id coordsb1 (.supervisor/requirements/automate-followups/39b-run-lock-and-guard-arm.md) phase=driver
    - 2026-12-15T18:12:49Z auto_review suppressed (backup automate-2026-10-13-181331.config-backup.json) — running the supervisor phase (fresh session)
    - 2026-12-15T18:12:49Z auto_review restored (config-restore: original absent)
    - 2026-12-15T18:12:49Z session_id supsb1 (.supervisor/requirements/automate-followups/39b-run-lock-and-guard-arm.md) phase=supervisor
    - 2026-12-15T18:12:50Z ran /autonomous → PR https://github.com/sandbox/repo/pull/7 (stubbed Supervisor phase)
    - 2026-12-15T18:12:50Z rate-limit check: skipped — no session log .supervisor/logs/coordsb1.jsonl
  launch-pad sessions in ## Progress: 0
=== standard item: four source files
$ automate-next-step.sh <runfile> --start pick --non-interactive --session-id coordsb2
  exit 0 (2s) do=spawn step=plan what=launch pad phase phase=launch-pad
  invocation: /loomwright:launch-pad goal: .supervisor/requirements/automate-followups/39b-run-lock-and-guard-arm.md --source-requirement .supervisor/requirements/automate-followups/39b-run-lock-and-guard-arm.md --non-interactive
  ## Progress tail:
    - 2026-12-15T18:12:52Z budget: off (no budget source configured)
    - 2026-12-15T18:12:52Z picked .supervisor/requirements/automate-followups/39b-run-lock-and-guard-arm.md
    - 2026-12-15T18:12:52Z tier: standard (4 source > 3)
    - 2026-12-15T18:12:52Z session_id coordsb2 (.supervisor/requirements/automate-followups/39b-run-lock-and-guard-arm.md) phase=driver
```
