# Evidence: Validation 2 of "Selvedge `run` and `run --replay` read selvedge.json from the base the plan was frozen against"

Requirement: `2026-11-28-081548-selvedge-run-reads-selvedge-json-from-the-base-the-plan-was-frozen-against`,
Validation 2 (running system): in a scratch git repo with `selvedge sample-app`, a plan frozen with
`--base main` while `main` allows the sample-app origin and a second origin X the plan visits; a
later `main` commit drops X while the working-tree `selvedge.json` keeps (adds back) X; then
`selvedge run` refuses X (`BLOCKED host_not_allowed`) while the sample-app criterion runs.

## The run

- Recorded 2026-12-18, macOS, Node v24.11.1, Playwright 1.65.1 (`SELVEDGE_PLAYWRIGHT_MODULE`
  pointed at the selvedge test cache, `${TMPDIR}selvedge-test-pw`, with `PLAYWRIGHT_BROWSERS_PATH`
  at its `browsers/`), from the working tree on top of base `fb1f4a68` (the change under review,
  uncommitted at the time). A fresh temp `HOME`, so no hook approval or sign-in state of the
  machine was read or written.
- The sample app on port 4392 (`A = http://localhost:4392`), started in the background with
  `selvedge sample-app --port 4392` and stopped after the run. X is `http://localhost:4393`, where
  nothing listens: the run must refuse it before any browser opens, so it never needs to answer.
- A fresh git repo (branch `main`). Its first commit's `selvedge.json` allows A and X. Two criteria
  through `selvedge criteria from-text`, one run folder from `selvedge plan --init`, given a
  hand-written plan (no planner): criterion 1 goes to `A/cart`, criterion 2 to `X/cart`; each reads
  the text of the heading named "Shop" and expects it equals "Shop". The folder is frozen with
  `selvedge plan --freeze <run-dir> --base main`; the freeze lint accepts X because `main` allows it
  at that point (a plan cannot be frozen with an origin only the working tree has).
- Then a second `main` commit drops X, and the working-tree `selvedge.json` (left uncommitted) adds
  X back: the working tree allows X, the recorded base no longer does.
- Lines starting `$ ` are the commands (Selvedge's CLI is `selvedge/bin/selvedge`); `exit <N>` is the
  shell's `echo "exit $?"` after a command, not Selvedge output. Everything else is printed output,
  stdout and stderr together, as printed.

Verdict: PASS for 2026-11-28-081548-selvedge-run-reads-selvedge-json-from-the-base-the-plan-was-frozen-against Validation 2

```
$ selvedge sample-app --port 4392   (in the background)
selvedge sample app: serving on http://localhost:4392 (Ctrl-C to stop)
pages: http://localhost:4392/cart, http://localhost:4392/echo, http://localhost:4392/slow
in your demo repo: selvedge env init --port 4392
$ git show main:selvedge.json
{"schema_version":1,"origins":["http://localhost:4392","http://localhost:4393"]}
$ selvedge criteria from-text < criteria.txt > criteria.json
selvedge criteria: 2 criteria from stdin
$ selvedge plan --init criteria.json
/private/tmp/selv-val2.RN7GZ2/repo/.selvedge/runs/20261218T070544Z-9c6d0d
selvedge plan: run folder created with criteria.json; write plan.json there, then: selvedge plan --freeze /private/tmp/selv-val2.RN7GZ2/repo/.selvedge/runs/20261218T070544Z-9c6d0d
$ selvedge plan --freeze <run-dir> --base main
/private/tmp/selv-val2.RN7GZ2/repo/.selvedge/runs/20261218T070544Z-9c6d0d
selvedge plan: frozen: plan.json sha256 c65e69f4a2abb48cf72c92c3f7307e02ffb902d8645b9c815fc12da75737adc6, plan_revision 1, plan_time_actions 0, planner tokens not reported
exit 0
$ jq '{config_base}' <run-dir>/freeze.json; grep freeze .selvedge/runs.jsonl
{"config_base":"main"}
{"event":"freeze","ts":"2026-12-18T07:05:44.639Z","run_id":"20261218T070544Z-9c6d0d","criteria_sha256":"cf7811088c7f0b5d9790cc7db083260dc6654a1689126496e682d032ecb2ac9c","plan_sha256":"c65e69f4a2abb48cf72c92c3f7307e02ffb902d8645b9c815fc12da75737adc6","plan_revision":1,"plan_time_actions":0,"planner_tokens":null,"config_base":"main"}
$ git show main:selvedge.json   # main moved on: X dropped
{"schema_version":1,"origins":["http://localhost:4392"]}
$ cat selvedge.json             # the working tree (uncommitted) still allows X
{"schema_version":1,"origins":["http://localhost:4392","http://localhost:4393"]}
$ selvedge run --non-interactive <run-dir>
selvedge run: config source: main (git show main:selvedge.json), recorded at freeze
selvedge run: c-45c279d6066d: host_not_allowed: goto "http://localhost:4393/cart" is not an origin selvedge.json allows
selvedge run: playwright 1.65.1 from SELVEDGE_PLAYWRIGHT_MODULE (/var/folders/jh/sbkxjbkj7y959rkxq2m61rbw0000gn/T/selvedge-test-pw/node_modules/playwright/index.mjs)
selvedge run: c-ccd1e0e92e54: running 3 step(s)
PASS c-ccd1e0e92e54
BLOCKED host_not_allowed c-45c279d6066d
verdict BLOCKED /private/tmp/selv-val2.RN7GZ2/repo/.selvedge/runs/20261218T070544Z-9c6d0d/verdict.json
exit 2
```

## What it shows

- The freeze recorded the source: `freeze.json` and the `runs.jsonl` freeze line both carry
  `"config_base": "main"`.
- `selvedge run` read `main:selvedge.json`, not the working tree (`config source: main (git show
  main:selvedge.json), recorded at freeze`): the goto to X, an origin only the working tree still
  allows, is `BLOCKED host_not_allowed` before any browser opens, and the sample-app criterion ran in
  Chromium and PASSed. Overall `BLOCKED`, exit 2 (a BLOCKED criterion, the documented precedence).
- Before this change the same run read the working-tree file, where X is allowed, so X was
  launched. That contrast is pinned without a browser by `selvedge/tests/test-run.sh` (the
  hook-free moved-`main` arm turns red when `runPlan` loads the config without the recorded base);
  it was not re-run here against the base code.

## Proposed changelog entry

For the owner to place under the next selvedge release heading (this change bumps nothing:
`selvedge/.claude-plugin/plugin.json`, the selvedge entry in `.claude-plugin/marketplace.json` and
`selvedge/CHANGELOG.md` are unchanged, and no `changelog.d/` fragment is added).

> `selvedge run` and `selvedge run --replay` read `selvedge.json` from the source the plan was
> frozen against, so a pull request can no longer change its own origins, its hooks' command
> text, `read_only`, `ready` check or sign-in check between `plan --base <ref>` and `run` (the
> command text only: a hook that runs a repo script still runs the checkout's copy).
>
> - **The freeze records the source.** `freeze.json` and the `runs.jsonl` freeze line gain
>   `config_base`: the `--base <ref>` given to `plan` / `plan --freeze`, exactly as passed, or
>   `null` for the working tree. Both records must agree, so a `freeze.json` whose `config_base`
>   is changed, added or deleted is refused `plan_modified`, like an edited plan.
> - **`run` reads it.** A plan frozen with `--base <ref>` reads `git show <ref>:selvedge.json`, and
>   each reset / seed hook runs as `selvedge env hook <name> --base <sha> --base-name <ref>`, so the
>   hook command text and the approval it needs are the base config's (approve them with `selvedge
>   env approve --base <ref>`; the store holds one hooks hash per repo). A recorded ref that can no
>   longer be read is `base_config_unreadable` before anything is claimed. The ref is read as
>   recorded: a branch that moved reads its new tip; pass a commit sha to `--base` to pin it. Within
>   one run the ref is resolved to a commit once, and the run and every hook read that commit.
>   `run --replay` reads the frozen folder's recorded source. A needs_auth hint names
>   `selvedge auth setup --headed --base <ref>` for a base-frozen plan.
> - **Unchanged without `--base`.** A plan frozen without `--base` reads the working tree as
>   before. A folder frozen before this release records no source: it reads the working tree and
>   prints one stderr line saying so.
> - **`run --base <ref>`** (and `run --replay … --base <ref>`) is an assertion: when it is not the
>   recorded source the run exits 2 with the new reason **`base_mismatch`** and claims or creates
>   nothing.
