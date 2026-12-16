<!-- Copy of selvedge/docs/evidence/read-only-and-ready.md, placed where the /automate validation gate reads Running-system evidence (docs/evidence/*.md). -->

# Evidence: Validation 2 of "Selvedge read_only mode and a ready check"

Requirement: `2026-11-23-100810-selvedge-read-only-mode-and-ready-check`, Validation 2: with the
sample app (`selvedge sample-app --port <N>`) stopped, `selvedge run` on a frozen plan whose
`selvedge.json` has `"ready": {"url": "http://localhost:<N>/api/price", "timeout_s": 5}` prints
`BLOCKED target_not_ready`; started, the same plan (a fresh frozen copy) runs past the check.

Verdict: PASS for 2026-11-23-100810-selvedge-read-only-mode-and-ready-check Validation 2

## The run

- Recorded 2026-12-16, macOS, Node v24.11.1, Playwright 1.65.1 (`SELVEDGE_PLAYWRIGHT_MODULE`
  pointed at the selvedge test cache, `${TMPDIR}selvedge-test-pw`), from the working tree on top of
  base `7c6d3317` (the change under review, uncommitted at the time), port `N = 4391`.
- A fresh git repo in a temp folder with this `selvedge.json`:

  ```json
  {
    "schema_version": 1,
    "origins": ["http://localhost:4391"],
    "ready": {"url": "http://localhost:4391/api/price", "timeout_s": 5}
  }
  ```

- One criterion (`- The cart page shows the heading "Shop"` through `selvedge criteria from-text`),
  two run folders from `selvedge plan --init`, each given the same hand-written plan (goto `/cart`,
  read the text of the heading named "Shop", expect it equals "Shop") and frozen with
  `selvedge plan --freeze` — no planner. Each run used its own frozen folder (one run per folder).
- Both runs: `selvedge run --non-interactive <folder>`, stdout and stderr together, as printed;
  the last line of each block (`exit <N>`) is the shell's `echo "exit $?"` after the run, not
  Selvedge output.

## Sample app stopped

Nothing listened on port 4391. The one poll got no answer (the guard proxy could not reach the
app), so every criterion is BLOCKED `target_not_ready`, nothing launched, exit 2:

```
selvedge run: target_not_ready: http://localhost:4391/api/price did not answer 200 within 5s (1 poll(s); last: no answer; body: "selvedge proxy: cannot reach localhost:4391: connect ECONNREFUSED ::1:4391"); every criterion is BLOCKED and nothing was launched
BLOCKED target_not_ready c-ccd1e0e92e54
verdict BLOCKED /private/tmp/selv-ac15.AXwgWT/repo/.selvedge/runs/20261216T092311Z-2d4155/verdict.json
exit 2
```

## Sample app started

`selvedge sample-app --port 4391` running in the background, the fresh frozen copy: `/api/price`
answered 200 on the first poll, the run went past the check, launched Chromium and ran the
criterion, exit 0:

```
selvedge run: ready: http://localhost:4391/api/price answered 200
selvedge run: playwright 1.65.1 from SELVEDGE_PLAYWRIGHT_MODULE (/var/folders/jh/sbkxjbkj7y959rkxq2m61rbw0000gn/T/selvedge-test-pw/node_modules/playwright/index.mjs)
selvedge run: c-ccd1e0e92e54: running 3 step(s)
PASS c-ccd1e0e92e54
verdict PASS /private/tmp/selv-ac15.AXwgWT/repo/.selvedge/runs/20261216T092311Z-033a02/verdict.json
exit 0
```
