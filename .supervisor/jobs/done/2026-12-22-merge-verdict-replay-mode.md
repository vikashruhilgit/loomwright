# Supervisor Job: merge-verdict replay mode judges a merged PR head

## Environment
- **Project:** loomwright (lane L13 clone of the `loomwright` marketplace repo)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-approved/12-merge-verdict-replay-mode-judges-a-merged-pr-head.md
- **Base commit:** 5a833cb62b3a581cbf0e5831379f53e379c65c32

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash + jq + git + gh, all already used by `automate-helpers.sh` and its suite |
| 2 | Dependency Availability | GO | No new dependency. Story 05 (`merge-verdict`, `_ge_run`, `_GE_CONDITION_IDS`, `trusted-merge-verdict.md`) is on `main` (PR #1268, in `ec988cd3`) |
| 3 | Architecture Fit | GO | The shared runner `_ge_run` already has a `gate` and a `verdict` mode; replay is a third mode of the same runner, so no condition is copied |
| 4 | Scope vs Supervisor Capability | GO | 12 files, one coherent change: single subtask |
| 5 | Hard Blockers | CAUTION | Needs two files outside the requirement's `## Touches`: `loomwright/scripts/automate-helpers.d/merge-verdict.sh` (the `TRUSTED_MERGE_VERDICT` assembler, the module layout home for the replay output) and the Validation 4 evidence file `docs/evidence/merge-verdict-replay-mode.md` — see `## Scope widening` |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add `merge-verdict <merged_pr_url> --replay [--root <checkout>]`, which runs the trusted-merge gate's own condition functions on a merged PR's final head, scores only the conditions fixed by that head and the merge commit's first parent, and reports every other condition as `not_replayable` with today's read shown apart.

**Problem Statement:**
The owner needs to know how often the trusted-merge gate is right, which means asking it about PRs that already merged.
Currently `merge-verdict` reads today's state for most conditions (post-merge `APPROVED`, today's protection, the machine-local rules stamp), and condition 6 diffs three-dot against `origin/<base>`, which reads empty (low risk) for a merge-commit-merged PR. A separate replay script would be a second gate implementation, which the owner rejected.
Success looks like one `TRUSTED_MERGE_VERDICT` object per merged PR, produced by the same condition code, whose `replay_conclusion` depends only on `sha_fixed` conditions, judged against `<mergeCommit.oid>^1`, with no write, no fetch, no merge and no CI run.

## Acceptance Criteria

All cases live in a new leg `loomwright/scripts/test-automate-helpers.d/21-merge-verdict-replay.sh`, registered in `loomwright/scripts/test-automate-helpers.sh` (`TAH_PARTS` placed after `20-merge-verdict`, `TAH_PREREQ` on `05-gate-eval-harness`, `05-gate-eval`, `05d-gate-eval-bypass`, `06-gate-eval-tail` AND `20-merge-verdict` (the prerequisite map is not transitive, and 20's MV2 needs the twin log those three parts fill), `TAH_GROUPS` group 1, and its `tah_run … && . "$TAH_D/…"` line), using the stubbed-`gh` gate harness (`05-gate-eval-harness.sh`). The `gh` stub (`make_stub_bin` in `test-automate-helpers.sh`) learns the `state,mergedAt,mergeCommit,headRefOid,baseRefName` view. The call log is story 05's existing argv wrapper `MV_BIN/gh` (writing `$GH_STUB_DIR/gh-argv.log`) and its classifier `mv_mutating` from `20-merge-verdict.sh`, reused through the `TAH_PREREQ` edge — never a second argv log. Every merged-PR fixture (a squash fixture and a merge-commit fixture) is built inside the harness's temp dir from real commits made from `E_ROOT` (see Touched-file invariants: the fixture checkout is a local clone of `E_ROOT` under `$WD`, because later group-1 parts need `E_ROOT`'s HEAD and `origin/main` unmoved). No network. Every case except the CI-refusal one runs under `env -u CI -u GITHUB_ACTIONS`, so the leg passes on GitHub Actions. The leg runs the real `classify-risk.sh` (plus the siblings it reads: `guard-backstop.sh`, `automation-profile.sh`) in its own gate copy, never the harness's classify-risk stub, because the merge-commit case depends on the real three-dot diff.

**Happy path**
- [ ] AC1 — Given a squash-merged fixture with a low-risk diff and `--root` at its head, when `merge-verdict <url> --replay --root <root>` runs, then it prints one object with `mode: "replay"`, the fixture's `merged_at` and `merge_commit_sha`, `replay_base` = the merge commit's first parent (full SHA), `replay_conclusion: "would_pass"`, every `sha_fixed` condition `pass`, every `live_state` condition `not_replayable` with a non-empty `reason`, `would_merge: false`, `park_reason: null`; and `gh-argv.log` shows zero `pr merge` calls and no call that writes per `trusted-merge-verdict.md` §"Read-only contract" (REST reads use GET; the one GraphQL call, condition 3's thread read, carries `query`, never `mutation`), i.e. `mv_mutating` prints nothing. Test: `21-merge-verdict-replay.sh`.
- [ ] AC2 — Given the same fixture with a high-risk diff (a `.claude/` path), when replayed, then `cond6_risk` is `fail`, `park_reason` equals byte for byte the text `gate-eval` prints after `PARK: ` for that head and base (gate-eval run on a passing ctx with `origin/main` at the first parent), and `replay_conclusion: "would_block"`. Test: `21-merge-verdict-replay.sh`.
- [ ] AC3 — Given a merge-commit fixture with a high-risk diff, where the leg first asserts `git diff --name-only origin/main...<head>` is empty (origin/main at the merge commit), when replayed, then `cond6_risk` is `fail` and `replay_conclusion` is `would_block`, because it judged against the merge commit's first parent. Test: `21-merge-verdict-replay.sh`.
- [ ] AC4 — Given the would-pass fixture, when the leg varies each live read in turn (today's `reviewDecision` `APPROVED` vs `CHANGES_REQUESTED`, an unresolved human thread, protection 404, a red required check, a failing rules verdict), then each shows in that condition's `observed_now` (`status` and `reason` as the function returned them), and `replay_conclusion`, `would_merge` and `park_reason` are identical across every variant. Test: `21-merge-verdict-replay.sh`.
- [ ] AC5 — Given `merge-verdict`'s own replay output and the class table in `automate-helpers.sh`, when the leg reads the condition ids from the output and the classes from the table, then every id has exactly one class from {`sha_fixed`, `live_state`}, `cond2_base` and `cond6_risk` are `sha_fixed`, every other id is `live_state`, and `trusted-merge-verdict.md` points at the table and carries no `sha_fixed` / `live_state` token in its `condition-ids` block (the existing `Reads` column, `live` / `drain-backed`, is a different axis and the replay prose says so). Test: `21-merge-verdict-replay.sh`.
- [ ] AC6 — Given a replay object, when its keys are compared with `trusted-merge-verdict.md`, then every key, top level and per condition, is listed there (story 05's field-list read, extended to the replay field blocks). Test: `21-merge-verdict-replay.sh`.

**Edge cases**
- [ ] AC7 — Given an open PR, and separately a PR closed without merging, when replayed, then one object is printed with `replay_conclusion: "unscorable"`, `replay_reason: "pr_not_merged"`, `conditions: []` (no condition evaluated; the stub logs only the merge-facts view), exit 0. Test: `21-merge-verdict-replay.sh`.
- [ ] AC8 — Given a merge commit absent from `--root`'s object store, when replayed, then `cond6_risk` is `unreadable` with reason `replay_base_unavailable`, `replay_conclusion: "unscorable"`, and `--root`'s refs (`git for-each-ref`), object count (`git count-objects -v`), HEAD and `git status --porcelain -uall` are identical before and after (no fetch). Test: `21-merge-verdict-replay.sh`.
- [ ] AC9 — Given every case in the leg, when each runs, then the HEAD, refs and `git status --porcelain -uall` of the directory the leg runs from, of `E_ROOT` and of `--root` are identical before and after. Test: `21-merge-verdict-replay.sh`.
- [ ] AC10 — Given `--replay --ctx <file>` and `--replay --verify-run <dir>` (either argument order), when run, then one stderr line, empty stdout, non-zero exit, and no `gh` call. Test: `21-merge-verdict-replay.sh`.
- [ ] AC11 — Given the squash fixture's head, in BOTH its low-risk and its high-risk (`.claude/` path, AC2's) variant, when a non-replay `merge-verdict` runs on an open-PR variant whose `origin/main` is the merge commit's first parent, then `cond6_risk` has the same `status` and `reason` as in the replay (`pass` in the low-risk variant, `fail` with the identical reason in the high-risk one). Test: `21-merge-verdict-replay.sh`.

**Error scenarios**
- [ ] AC12 — Given every `gh` read failing, when replayed, then one object with `replay_conclusion: "unscorable"`, `replay_reason: "pr_state_unreadable"`, `conditions: []`, exit 0. Test: `21-merge-verdict-replay.sh`.
- [ ] AC13 — Given `CI=true`, and separately `GITHUB_ACTIONS=true`, when `--replay` runs, then it is refused with one stderr line, empty stdout, non-zero exit and zero `gh` calls; and no file under `.github/workflows/` contains `merge-verdict`. Test: `21-merge-verdict-replay.sh`.
- [ ] AC14 — Given gated mutants of a gate copy, each one applied (the leg asserts the sed changed the file) and each turning the leg's own check red: (a) a `live_state` condition's today's read counted in `replay_conclusion` (the conclusion reads `observed_now.status // status` over every condition), which AC4's `CHANGES_REQUESTED` variant turns red; (b) condition 6 handed `origin/<base>` in a replay; (c) a condition id missing from the class table; (d) the replay path reaching the merge call; (e) `unreadable` on a `sha_fixed` condition mapped to `would_pass`. Test: `21-merge-verdict-replay.sh`.
- [ ] AC15 — Given the change, when the pre-existing gate suites run, then every pre-existing gate case passes unchanged: `05-gate-eval*`, `06-gate-eval-tail`, story 05's `20-merge-verdict` (MV1–MV17 untouched), and the `gate-eval-*` next-step goldens. Test: `test-automate-helpers.sh`, `test-automate-next-step.sh`.
- [ ] AC16 — Given the change, when `grep -rn "gh pr merge --squash" loomwright/ | grep -viE "no |never |not "` runs, then it prints only the surfaces `skills/automate-loop/invariants.md` §11 sanctions. Test: `test-automate-next-step.sh` leg S.
- [ ] AC17 — Given the real dispatcher, when `--help` runs, then it equals the per-segment goldens with the `--replay` flag in the `merge-verdict` line (`fixtures/automate-helpers-help/hdr-gate.golden` updated). Test: `test-automate-helpers-dispatch.sh`.

**Running system (requirement Validation 4)**
- [ ] AC18 — Given one real merged loomwright PR and a throwaway local clone at its head, when `automate-helpers.sh merge-verdict <url> --replay --root <clone>` runs locally with `CI` unset and once under a `gh` wrapper that logs argv, then a committed evidence file `docs/evidence/merge-verdict-replay-mode.md` contains the command, the read date, one capture of the `gh pr view --json state,mergedAt,mergeCommit,headRefOid,baseRefName` reply (the Assumptions capture), the object (one valid object with `mode: "replay"`, condition 3's `observed_now` showing the post-merge approval and its `not_replayable` status, and a `replay_conclusion`), the wrapper log (no call that writes, per §"Read-only contract": REST GETs plus the one GraphQL `query`) and the clone's `git status` / `git for-each-ref` before and after (unchanged), under the column-0 line `Verdict: PASS for 12-merge-verdict-replay-mode-judges-a-merged-pr-head Validation 4`; and the PR body links to it.

**Docs and release**
- [ ] AC19 — Given the finished change, when the docs and repo gates are read, then `trusted-merge-verdict.md` documents the replay fields (`mode`, `merged_at`, `merge_commit_sha`, `replay_base`, `replay_conclusion`, `replay_reason`, per condition `replay_class`, `observed_now`) and the `not_replayable` status in NEW marker blocks of their own (so story 05's `fields:top`, `fields:condition` and `condition-statuses` blocks, which MV6 compares exactly, stay unchanged); `modes-and-merge-gate.md` §10's verdict-mode paragraph gains one sentence on the flag pointing at the schema doc; the `merge-verdict` row of `skills/automate-loop/helpers.md` and loop-inventory row AL-665 name the flag; and `changelog.d/merge-verdict-replay-mode.md` exists; `trusted-merge-verdict.md`'s §"Read-only contract" names the merge-facts `gh pr view` read and its line-3 usage carries `--replay`; `bash scripts/ci-local.sh --affected` passes (incl. `test-result-schemas-split.sh`, `check-doc-currency.sh`, `test-loop-inventory.sh`, `check-prompt-history-refs.sh`, `check-token-budget.sh`, `check-test-hermetic.sh`); `bash scripts/check-version-bump.sh` passes with no version file hand-edited.

## Scope widening
- `loomwright/scripts/automate-helpers.d/merge-verdict.sh` — the `TRUSTED_MERGE_VERDICT` assembler (`_mv_row_add`, `_mv_emit`); the replay object's extra fields, the merge-facts read and the conclusion live here, not in the 1912-line dispatcher (module layout).
- `docs/evidence/merge-verdict-replay-mode.md` — the Validation 4 running-system evidence (evidence rule: never only in the PR body).
- accepted: LP-SCOPE 2026-12-22

## House Rules
> Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- A count or version claim lives in exactly ONE authoritative machine-readable place (plugin.json, hooks.json, or the agents/commands/skills directories themselves). Every other surface either derives it at read time or omits the number entirely — prose says 'see hooks.json', never restating a literal count (a literal here would itself become a live claim needing maintenance, which is the trap this rule names). A sync-checking CI gate is the LAST resort, kept only where a consumer genuinely needs a second static copy.
  - id: process-a-count-or-version-claim-lives-in-exactly-one-authoritative-machine-readable-place-plugin-json-hooks-json-or-the-agents-commands-skills-directories-themselves-every-other-surface-either-derives-it-at-read-time-or-omits-the-number-entirely-prose-says-see-hooks-json-never-restating-a-literal-count-a-literal-here-would-itself-become-a-live-claim-needing-maintenance-which-is-the-trap-this-rule-names-a-sync-checking-ci-gate-is-the-last-resort-kept-only-where-a-consumer-genuinely-needs-a-second-static-copy
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)
- When one surface restates a list, table or enumeration owned by another, the restating copy is updated in the SAME change as its authority, or it is replaced by a pointer to that authority — a second copy that drifts silently is the defect, not the drift.
  - id: process-when-one-surface-restates-a-list-table-or-enumeration-owned-by-another-the-restating-copy-is-updated-in-the-same-change-as-its-authority-or-it-is-replaced-by-a-pointer-to-that-authority-a-second-copy-that-drifts-silently-is-the-defect-not-the-drift
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## Implementation notes (the shape the ACs imply)

- **Class table — one place.** Directly after `_GE_DRAIN_IDS=` in `automate-helpers.sh`, one table `_GE_REPLAY_CLASS` with one line per id: `<id> <sha_fixed|live_state> <not_replayable reason or ->`, plus one reader `_ge_replay_class <id>` (and its reason). Reasons: `ctx_refusal` `no_ctx_in_replay`; `profile_merge` `profile_read_today`; the six `_GE_DRAIN_IDS` `owned_drain_state`; `cond3_review_decision`, `cond3_threads`, `cond3b_required_reviews` `post_merge_review_state`; `cond4_protection` `protection_read_today`; `cond5_checks` `required_checks_read_today`; `cond7_rules` `machine_local_rules_stamp`; `cond8_merge_overlap` `live_wave_state`; `cond9_base_current` `base_read_today`. `cond2_base` and `cond6_risk` are `sha_fixed`. The schema doc points at the table; nothing restates it or its count.
- **One runner, a third mode.** `_ge_run replay` walks `_GE_CONDITION_IDS` in gate order like `verdict`: a `sha_fixed` id runs its own function and is scored; a `live_state` id in the observed set (`cond3_review_decision cond3_threads cond3b_required_reviews cond4_protection cond5_checks cond7_rules`) runs its own function read-only and its `status`/`reason` go to `observed_now`, while the row's `status` is `not_replayable` with the table's reason; every other `live_state` id (drain-backed, `ctx_refusal`, `profile_merge`, `cond8_merge_overlap`, `cond9_base_current`) is not called, `observed_now: null`. The `gate` and `verdict` branches are byte-for-byte unchanged.
- **Condition 6 takes its base as an argument.** `_gec_cond6_risk [<base_ref>]`: with no argument it diffs `origin/$base_b` exactly as now (gate-eval and non-replay verdict unchanged); `_ge_run replay` passes the replay base. The existing line `risk_json="$(bash "$risk_bin" "origin/$base_b" "$live_head" --root "$root" --owner-policy 2>/dev/null)"` stays, verbatim and exactly once, as the no-argument branch; the argument gets its own branch (e.g. `if [ -n "${1:-}" ]; then risk_json="$(bash "$risk_bin" "$1" "$live_head" …)"; else <the existing line>; fi`) inside the unchanged `  if [ -r "$risk_bin" ]; then`. No condition function reads a replay-mode variable (MV15).
- **Replay base, no fetch.** `merge_verdict` (or a `_mv_` helper) reads the merge facts once (`gh pr view <url> --json state,mergedAt,mergeCommit,headRefOid,baseRefName`): read failure or bad shape ⇒ `pr_state_unreadable`; `state` not `MERGED` or no `mergeCommit.oid` ⇒ `pr_not_merged`; both stop before any condition. The base is `git -C <root> rev-parse --verify -q "<oid>^1^{commit}"` run with `GIT_NO_LAZY_FETCH=1` (so a partial clone cannot fetch a missing object); failure ⇒ `cond6_risk` `unreadable` `replay_base_unavailable`, never fetched.
- **Emit call.** `merge_verdict` keeps `  _mv_emit "$_mv_vrun"` as its own line, at its indentation, as the non-replay path (MV13-MUT-A seds it); the replay path calls its own emit on a separate line.
- **Conclusion.** `would_block` if any `sha_fixed` is `fail`; else `unscorable` if any `sha_fixed` is `unreadable`/`not_run` or none ran; else `would_pass`. `would_merge` always `false`; `park_reason` = the reason (the text gate-eval prints after `PARK: `) of the first `sha_fixed` `fail` in gate order, else `null`. No `observed_now` value is read by any of the three.
- **Missing replay base.** When the replay base does not resolve, `_ge_run replay` writes `cond6_risk`'s row itself (`unreadable`, `replay_base_unavailable`) and does NOT call `_gec_cond6_risk` (an empty argument would fall back to `origin/$base_b`, which is mutant (b)).
- **Refusals before any read.** `--replay` with `CI` or `GITHUB_ACTIONS` non-empty ⇒ `die` (one stderr line, exit 1, no `gh`). `--replay` with `--ctx` or `--verify-run` ⇒ `die` usage error, whichever order the flags come in.

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| gate code | `loomwright/scripts/automate-helpers.sh` (1912 — the single authority for the condition-id list and the shared runner `_ge_run`; the class table must sit beside `_GE_CONDITION_IDS` per the requirement, and the replay mode extends `_ge_run` rather than copying it) | — | HIGH |
| verdict output | `loomwright/scripts/automate-helpers.d/merge-verdict.sh` (94 — the `TRUSTED_MERGE_VERDICT` assembler: home of the merge-facts read, the replay fields and `replay_conclusion`) | — | HIGH |
| suite | `loomwright/scripts/test-automate-helpers.sh` (604 — appends one stub arm to the `gh` stub it already owns and the registration lines of its own part lists; no new responsibility), `loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh` (236), `loomwright/scripts/fixtures/automate-helpers-help/hdr-gate.golden` (2) | `loomwright/scripts/test-automate-helpers.d/21-merge-verdict-replay.sh` (the leg — its own file, kept under 500 lines; split into a `21b-` part if it grows past) | HIGH |
| docs | `loomwright/docs/result-schemas/trusted-merge-verdict.md` (122), `loomwright/skills/automate-loop/modes-and-merge-gate.md` (86), `loomwright/skills/automate-loop/helpers.md` (70), `loomwright/docs/loop-inventory/automate-loop.md` (846 — one existing row edited in place, AL-665; no new content) | `changelog.d/merge-verdict-replay-mode.md`, `docs/evidence/merge-verdict-replay-mode.md` | HIGH |

> **Validator-owned surfaces:** `check-doc-currency.sh`, `test-loop-inventory.sh`, `test-result-schemas-split.sh`, `check-token-budget.sh` (`skills/automate-loop` budget: 8558 tokens headroom at base) scan the docs rows above; no count or version claim changes.

**Total estimated files:** 9 modify + 3 create

## Touched-file invariants

> Grounded at base `5a833cb62b3a581cbf0e5831379f53e379c65c32`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-helpers.sh`** — keep: the one merge executor stays reachable only from `gate_eval` (`_ge_locked_merge "$url" "$owner" "$repo" "$live_base" "$live_head"`) and the one `"$GH" pr merge --squash --match-head-commit "$head" "$url"` line; `_ge_run`'s contract comment `Always returns 0 and is called as a plain` (statement, never in an `if` / `||`: no `set -e` masking); the `gate` and `verdict` branches of `_ge_run` and every `_gec_<id>` body other than condition 6's base argument, so `gate-eval`'s decision, stdout, order and park text do not change; condition 6's own guard `high_risk_diff (not classified: the base check did not hold)`; `die()   { echo "automate-helpers: $*" >&2; exit 1; }` for every new refusal. reuse: `_ge_run` (a third mode, never a copied loop), `_ge_drain_id`, `_ge_pr_reads`, `_mv_row_add`. mirror: every copy of the usage gains `--replay` in the same commit — the `#:  merge-verdict` usage line in the `hdr-gate` help segment and `fixtures/automate-helpers-help/hdr-gate.golden` byte for byte, `merge_verdict`'s own `die "usage: merge-verdict <pr_url> [--ctx <ctx.json>] [--verify-run <dir>] [--root <checkout>]"` text, the header comment `# merge-verdict <pr_url> [--ctx <ctx.json>] [--verify-run <dir>] [--root <checkout>] — the gate's verdict on any PR` above `merge_verdict()`, line 3 of `trusted-merge-verdict.md` (`The machine-readable output of`), and the restated usage in the `merge-verdict` row of `skills/automate-loop/helpers.md` and in `modes-and-merge-gate.md`'s `**Verdict mode — ask the gate without merging.**` paragraph (each gains `--replay`); and that doc's §"Read-only contract" list of `gh` reads gains the merge-facts read. pinned by: `test-automate-helpers.sh` `GE_BODY_CKSUM="1368018663 52776"` over `tah_gate_code` (`_GE_CONDITION_IDS=` through `gate_eval()`'s closing brace) — this change edits that region (the class table, `_ge_run replay`, condition 6's argument), so it RE-PINS the hash with a one-line `# Re-pinned for merge-verdict-replay-mode: …` reason saying no gate-eval decision, stdout line, order or park text changed; `05-gate-eval.sh` `GE_RISK_BASE` counts exactly ONE line matching `bash "$risk_bin" "origin/$base_b" "$live_head"` in `tah_gate_code` (keep that line once, verbatim); `06-gate-eval-tail.sh` seds the exact line `  if [ -r "$risk_bin" ]; then` (keep it, 2-space indent); `20-merge-verdict.sh` MV13-MUT-C seds `    [ -z "$rr" ] && rr="no risk_reasons recorded"` (keep it, 4-space indent) and MV13-MUT-A seds `  _mv_emit "$_mv_vrun"` in `merge_verdict` (keep it as its own line) — none of those three test files is in the lanes, so their anchors must keep matching; `20-merge-verdict.sh` MV15 (`mv_static`: `_ge_mode` read only inside `_ge_run`; outside `_ge_run`/`merge_verdict` nothing reads `_mv_`/`_MV_`/`FUNCNAME`; `mv_locals`: every `merge_verdict` local not shared with `gate_eval` is `_mv_`-prefixed) and MV17 (`_GE_STATE_VARS` lists every name `_ge_run` resets — a new reset name joins it).
  Also pinned by `test-base-branch-single-resolver.sh` (scans every non-test `*.sh` under `loomwright/scripts/`): the replay path and condition 6's new argument branch write no literal `origin/main` and pass no positional `main`; the base comes only from `<mergeCommit.oid>^1` or `origin/$base_b`.
- **`loomwright/scripts/automate-helpers.d/merge-verdict.sh`** — keep: `It writes nothing and calls no \`gh\`` holds for the assembler's existing functions; if the merge-facts read lives here, its header line is updated to say so and the read is the only `gh` call (GET); every value built with `jq --arg` / `--argjson`, never string-templated; every function it defines is `_mv_`-prefixed (MV15 (4) `assembler function:`); the non-replay object is byte-identical (`_mv_emit`'s existing `would_merge` / `park_reason` / `conditions` logic unchanged; replay fields are emitted only in replay). mirror: `# mv-caller-scope: url root live_head live_base RSB_FLAGS` — every new name the assembler reads from `merge_verdict`'s scope is added there and declared by `merge_verdict` (MV17 (2)). pinned by: `20-merge-verdict.sh` MV6 (top-level keys of a NON-replay object equal the `fields:top` block exactly).
- **`loomwright/scripts/test-automate-helpers.sh`** — keep: `make_stub_bin`'s `gh` stub's existing `*reviewDecision*` and catch-all `pr-view.json` arms answer exactly as now; the new `*mergedAt*` arm sits before the catch-all and reads its own fixture file (e.g. `pr-view-merge.json`, `pr-view-merge-fail`); the stub gains NO argv log (story 05's `MV_BIN/gh` wrapper in `20-merge-verdict.sh` writes `gh-argv.log`, and MV1 / `mv_mutating` read it — a second writer would double-log). Registration follows the existing pattern: `TAH_PARTS`, `TAH_PREREQ` (`21-merge-verdict-replay:` each of `05-gate-eval-harness`, `05-gate-eval`, `05d-gate-eval-bypass`, `06-gate-eval-tail`, `20-merge-verdict` — mirroring 20-merge-verdict's own entries; `tah_prereq` follows only direct entries, so running `test-automate-helpers.sh 21-merge-verdict-replay` alone must source everything 20's MV2 twin log needs), `TAH_GROUPS` and `tah_run 21-merge-verdict-replay && . "$TAH_D/21-merge-verdict-replay.sh"`. pinned by: its own `tah_known` / `missing test part` / `bash -n` checks (`test part not in TAH_PARTS`).
- **`loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh`** — keep: `reset_live` re-baselines every fixture to fully passing; the new merge-facts fixture files are removed there so no case leaks into the next. Note its classify-risk is a STUB (`cat > "$GWD/classify-risk.sh" <<'RISK'`): the replay leg builds its own gate copy with the REAL `classify-risk.sh`, never edits the stub (every pre-existing case relies on it). `E_ROOT`'s HEAD, worktree and `refs/remotes/origin/main` are read by later group-1 parts, so the replay fixtures live in a local clone of `E_ROOT` under `$WD`.
- **`loomwright/scripts/fixtures/automate-helpers-help/hdr-gate.golden`** — mirror: the `#:  merge-verdict` line in `automate-helpers.sh`, byte for byte. pinned by: `test-automate-helpers-dispatch.sh`.
- **`loomwright/docs/result-schemas/trusted-merge-verdict.md`** — keep: the blocks `<!-- fields:top:start -->`, `<!-- fields:condition:start -->`, `<!-- condition-statuses:start -->` and `<!-- condition-ids:start -->` unchanged (MV6 compares the first three exactly against a non-replay object and `"pass fail unreadable not_run not_applicable"`; `MV_DOC_IDS` reads the fourth). Replay fields and the `not_replayable` status go in new marker blocks that 21 reads.
- **`loomwright/docs/loop-inventory/automate-loop.md`** — keep: row id `AL-665` and the row count (no new row: the existing row names the flag). pinned by: `test-loop-inventory.sh`.

## Closed enumerations touched

> Sibling grep at base `5a833cb6`: `grep -rnF '"not_run"' --exclude=CHANGELOG.md --exclude-dir=.supervisor .` → 15 lines in 8 files (every file has a row below); `grep -rnF 'not_run not_applicable' --exclude=CHANGELOG.md --exclude-dir=.supervisor .` → 1 hit.

- **`not_replayable`** (sibling: `not_run`) — must be named in:
  - `loomwright/docs/result-schemas/trusted-merge-verdict.md` — a NEW replay-statuses marker block — extend (the existing `condition-statuses` block: no change, MV6 pins it to the five non-replay statuses and a non-replay object never carries `not_replayable`).
  - `loomwright/scripts/automate-helpers.d/merge-verdict.sh` — `_mv_emit`'s `$open` select (`.status != "pass" and .status != "not_applicable"`) — no change: replay computes its own conclusion and never uses `$open`.
  - `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` (`MB` mutant, MV6 pin) — no change: non-replay only.
  - `loomwright/scripts/pr-scorecard.sh`, `test-pr-scorecard.sh`, `automate-next-step.sh`, `docs/result-schemas/automate-run.md`, `docs/evidence/gate-merge-verdict-live-read.md` — other schemas' own `not_run`, not this status set — no change.
- **`would_pass` / `would_block` / `unscorable`**, **`pr_not_merged` / `pr_state_unreadable`**, **`replay_base_unavailable`**, **`sha_fixed` / `live_state`** — new value sets with no sibling elsewhere; each is listed once, in the replay blocks of `trusted-merge-verdict.md` (the class values only by pointing at `_GE_REPLAY_CLASS`).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `21-merge-verdict-replay.sh` — AC14(a) today's read scored | in the replay conclusion, read `observed_now.status // status` over every condition instead of `status` over `replay_class == "sha_fixed"` ones (the leg's sed); AC4's `CHANGES_REQUESTED` variant turns `would_block`, so the identical-conclusion check turns red |
| `21-merge-verdict-replay.sh` — AC14(b) wrong base | `_ge_run replay` calls `_gec_cond6_risk` with no argument (falls back to `origin/$base_b`); AC3 turns red |
| `21-merge-verdict-replay.sh` — AC14(c) id missing from the table | delete the `cond7_rules` line of `_GE_REPLAY_CLASS`; AC5 turns red |
| `21-merge-verdict-replay.sh` — AC14(d) merge reached | append a `_ge_locked_merge` call to the replay path; AC1's zero-`pr merge` check turns red |
| `21-merge-verdict-replay.sh` — AC14(e) unreadable passes | map a `sha_fixed` `unreadable` to `would_pass` in the conclusion; AC8 turns red |
| `test-automate-helpers-dispatch.sh` — `hdr-gate.golden` (changed pin) | delete ` [--replay]` from the `#:  merge-verdict` line in `loomwright/scripts/automate-helpers.sh`; the dispatch golden compare turns red |
| `21-merge-verdict-replay.sh` — AC6 doc keys | delete the `replay_base` row from the replay top-level marker block in `loomwright/docs/result-schemas/trusted-merge-verdict.md`; AC6 turns red |
| `21-merge-verdict-replay.sh` — AC10 usage refusal | delete the `--replay` + `--ctx` refusal line in `merge_verdict`; AC10's `--ctx` case prints an object and turns red |
| `21-merge-verdict-replay.sh` — AC13 CI refusal | flip the refusal test `"${GITHUB_ACTIONS:-}"` → `""` in `loomwright/scripts/automate-helpers.sh`; AC13's `GITHUB_ACTIONS=true` case turns red |
| `21-merge-verdict-replay.sh` — AC7 not merged | flip the `MERGED` state test so an `OPEN` PR passes; AC7 evaluates conditions and turns red |
| `21-merge-verdict-replay.sh` — AC2 park text byte-equal | in the replay path, append ` [replay]` to `cond6_risk`'s reason before it is recorded; AC2's byte-for-byte compare with gate-eval's `PARK: ` text turns red |
| `21-merge-verdict-replay.sh` — AC9 checkouts untouched | add `git -C "$root" update-ref refs/replay/probe HEAD` to the replay path; AC9's before/after `git for-each-ref` compare of `--root` turns red |
| `21-merge-verdict-replay.sh` — AC11 same code, same answer (checked against the HIGH-risk squash variant) | have the non-replay `merge-verdict` path call `_gec_cond6_risk "$live_head"` (the head itself as the base, an empty three-dot diff) instead of no argument; on the high-risk variant the non-replay `cond6_risk` turns `pass` while the replay's is `fail`, so AC11 turns red (on the low-risk variant this mutation would be equivalent, which is why the high-risk variant is required) |
| `21-merge-verdict-replay.sh` — AC12 unreadable merge facts | map a failed merge-facts `gh pr view` read to `pr_not_merged` instead of `pr_state_unreadable`; AC12 turns red |
| `21-merge-verdict-replay.sh` — AC5 doc half (no class per id) | add a `sha_fixed` cell to the `cond6_risk` row of `trusted-merge-verdict.md`'s `condition-ids` block; AC5's no-class-token check turns red |
| `test-automate-helpers.sh` — `GE_BODY_CKSUM` | any one-byte change in `_ge_run`'s `gate` branch turns the re-pinned hash red |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | merge-verdict --replay: class table, replay runner mode, condition 6 base argument, replay output, leg 21, docs, evidence | all | 9 modify, 3 create | `skills/automate-loop/SKILL.md`, `skills/unit-testing/SKILL.md` | LAUNCHABLE |

```yaml
# Subtask 1 — merge-verdict --replay (LAUNCHABLE)
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "_GE_REPLAY_CLASS"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "--replay"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/merge-verdict.sh", name: "replay_conclusion"}
  - {kind: "file", path: "loomwright/scripts/test-automate-helpers.d/21-merge-verdict-replay.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-helpers.sh", name: "21-merge-verdict-replay"}
  - {kind: "symbol", path: "loomwright/scripts/fixtures/automate-helpers-help/hdr-gate.golden", name: "--replay"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/trusted-merge-verdict.md", name: "not_replayable"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/modes-and-merge-gate.md", name: "--replay"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/helpers.md", name: "--replay"}
  - {kind: "symbol", path: "loomwright/docs/loop-inventory/automate-loop.md", name: "--replay"}
  - {kind: "file", path: "changelog.d/merge-verdict-replay-mode.md"}
  - {kind: "file", path: "docs/evidence/merge-verdict-replay-mode.md"}
requires: []
lanes:
  - "loomwright/scripts/automate-helpers.sh"
  - "loomwright/scripts/automate-helpers.d/merge-verdict.sh"
  - "loomwright/scripts/test-automate-helpers.sh"
  - "loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh"
  - "loomwright/scripts/test-automate-helpers.d/21-merge-verdict-replay.sh"
  - "loomwright/scripts/fixtures/automate-helpers-help/hdr-gate.golden"
  - "loomwright/docs/result-schemas/trusted-merge-verdict.md"
  - "loomwright/skills/automate-loop/modes-and-merge-gate.md"
  - "loomwright/skills/automate-loop/helpers.md"
  - "loomwright/docs/loop-inventory/automate-loop.md"
  - "changelog.d/merge-verdict-replay-mode.md"
  - "docs/evidence/merge-verdict-replay-mode.md"
external_requires:
  - "gh CLI (pr view --json mergeCommit,mergedAt) for the Validation 4 live read only; the suite stubs gh"
  - "git >= 2.44 for GIT_NO_LAZY_FETCH (older git ignores it; a non-partial clone never lazy-fetches)"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-automate-helpers.sh 21-merge-verdict-replay
- loomwright/scripts/automate-helpers.sh:863-883 — the shared condition-id list, `_GE_DRAIN_IDS`, `_GE_STATE_VARS`: the class table goes right after `_GE_DRAIN_IDS`
- loomwright/scripts/automate-helpers.sh:1335-1358 — `_gec_cond6_risk`: the `origin/$base_b` diff base that becomes an optional argument
- loomwright/scripts/automate-helpers.sh:1696-1740 — `_ge_run`: the `gate` and `verdict` branches; replay is a third branch
- loomwright/scripts/automate-helpers.sh:1763-1797 — `merge_verdict`: argument parsing, the new flag, refusals
- loomwright/scripts/automate-helpers.d/merge-verdict.sh:15-94 — `_mv_row_add`, `# mv-caller-scope:`, `_mv_emit`: the replay output
- loomwright/scripts/test-automate-helpers.sh:290-340 — the `gh` stub's `pr view` arms
- loomwright/scripts/test-automate-helpers.sh:551-590 — `GE_BODY_CKSUM` pin and its re-pin history comment
- loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh:24-77 — `E_ROOT`, the gate copy `$GWD` and its classify-risk stub
- loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh:132-162 — `reset_live`, `pass_ctx`
- loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh:341-420 — MV15 (what condition code may not read)
- loomwright/docs/result-schemas/trusted-merge-verdict.md:19-101 — the field and status marker blocks the replay blocks sit beside

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1
- **Estimated batches:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/automate-loop/SKILL.md` (§10 trusted-merge gate, §11 invariants), `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Touches the sole merge executor's file (Feasibility (Phase 2.5)) | HIGH | The flag lives on the non-merging subcommand only; `_ge_run replay` never calls `_ge_locked_merge`; mutant AC14(d), the §11 grep (AC16) and the stub's zero-`pr merge` log guard it; `classify-risk.sh` marks the diff high-risk, so the owner merges it |
| Needs two files outside Touches (Feasibility (Phase 2.5)) | MEDIUM | Recorded in `## Scope widening` for the coordinator's re-gate (`pending-coordinator`) |
| The re-pinned `GE_BODY_CKSUM` hides a real gate-eval change | HIGH | Re-pin only after every pre-existing gate part (`05-gate-eval*`, `05d`, `06*`, `20-merge-verdict`, `22-required-reviews`, `07-rules-gate`) and the `gate-eval-*` next-step goldens pass unedited; the re-pin comment says what changed |
| MV15 / MV17 red: condition code reading a replay variable, or a new un-prefixed `merge_verdict` local | MEDIUM | Condition 6 gets the base as an argument, not a global; new `merge_verdict` locals are `_mv_`-prefixed; new reset names join `_GE_STATE_VARS`; new assembler reads join `# mv-caller-scope:` |
| MV6 red: replay fields added to story 05's `fields:top` / `fields:condition` / `condition-statuses` blocks | MEDIUM | New marker blocks for the replay fields and status (Touched-file invariants) |
| Leg fixtures moving `E_ROOT`'s HEAD or `origin/main` break later group-1 parts | MEDIUM | Fixtures in a local clone of `E_ROOT` under `$WD`; AC9 checks `E_ROOT` and the cwd are unchanged |
| Real `classify-risk.sh` in the leg reads the developer's user-scope profile | LOW | The leg runs with `HOME="$WD/nohome"` as `gate()` does, and `e_git_env` |
| Partial clone lazy-fetching the merge commit | LOW | `GIT_NO_LAZY_FETCH=1` on the rev-parse; AC8 checks object count and refs unchanged |
| Thin replayable set: `would_pass` means "today's sha-fixed conditions pass" | LOW | Documented in `trusted-merge-verdict.md`; R2 reports coverage beside every score (non-goal here) |
| Validation 4 reads the real GitHub repo | LOW | GET reads only (wrapper log in the evidence file); a throwaway clone, never the lane checkout |
| `cond2_base` is `sha_fixed` but resolves the base through `resolve-base-branch.sh --repo <root>` (the root's `.supervisor/config.json` / `origin/HEAD`) | LOW | The PO default class; with `--root` a throwaway clone at the head those inputs are the head's own. The leg pins the class (AC5); the owner can re-class it later in the one table |
| Token budget of `skills/automate-loop` | LOW | 8558 tokens headroom at base; two one-sentence edits |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-22-merge-verdict-replay-mode.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-22T16:40:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1283
- **Branch:** feature/merge-verdict-replay-mode
- **Files changed:** 13
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 2
- **Heal reason:** needs_human
- **Heal remaining issues:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** merge-verdict --replay shipped as a third `_ge_run` mode with the `_GE_REPLAY_CLASS` table, condition 6 judged against the merge commit's first parent, leg 21, the docs and live evidence. Two heal rounds fixed 4 findings: a red `ci` check (pipefail pipes, a park-plain sentence), the partial-clone lazy fetch, and an unasserted MR4 variant. Escalated on 2 items: AC18 can't show a live post-merge APPROVED on loomwright (0 required approvals; owner ruling needed), and a MEDIUM where a replay with `origin/HEAD` unset in `--root` runs `git remote set-head origin -a` through condition 2 (suggested fix: `GIT_ALLOW_PROTOCOL=none`). Ground truth 2/2 pass; rules audit clean; risk high (owner merges).

## Not verified
- **PR body link to docs/evidence/merge-verdict-replay-mode.md (AC18)** — the PR is opened at FINALIZE; this worker does not commit, push or open PRs (subtask 1)
- **GIT_NO_LAZY_FETCH on a real partial clone** — the leg and the live run used full clones; AC8 only covers an object absent from a full clone (subtask 1)
