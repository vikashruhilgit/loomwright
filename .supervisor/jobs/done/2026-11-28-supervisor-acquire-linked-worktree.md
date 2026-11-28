# Supervisor Job: Supervisor ACQUIRE works in a linked worktree — branch from origin/<base>, never check the base out

## Environment
- **Project:** puffin (a linked worktree of the ai-agent-manager repo, under `~/orca/workspaces/ai-agent-manager/puffin`)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: vikashruhilgit/fix-loomwright-issues-997
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 2 (a prunable scratch worktree in `git worktree list`; the source requirement is gitignored under `.supervisor/` and travels on the metadata branch, so its provenance is not a commit on this branch)
- **Source requirement:** .supervisor/requirements/2026-11-28-105409-supervisor-acquire-works-in-a-linked-worktree.md
- **Base commit:** e9f4f77ee11841237486ac42a5eb2afc2312ebae

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + git + jq, the driver's existing stack |
| 2 | Dependency Availability | GO | no new dependency; `git fetch` with an explicit refspec and `git checkout -b <branch> <sha>` are core git |
| 3 | Architecture Fit | GO | the fix stays inside the driver's `acquire` arm (`sn_acquire`) and one FINALIZE point-4 read |
| 4 | Scope vs Supervisor Capability | GO | one function, one test suite, one prose paragraph — single subtask |
| 5 | Hard Blockers | CAUTION | the plan needs four paths outside the requirement's `## Touches`: the Validation 2 evidence file `docs/evidence/supervisor-acquire-linked-worktree.md`, the two collision goldens (`acquire-branch-collision/expected.out` and its sidecar `expected/session-logs/golden-collide.supervisor-next-step.json`) and the schema doc `loomwright/docs/result-schemas/supervisor-result.md` — asked once at Phase 6 (`LP-SCOPE`) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Make `supervisor-next-step.sh`'s ACQUIRE step create (or reuse) the feature branch from the fetched `origin/<base>` commit without ever checking the base branch out, so the next-step driver runs its own path in a linked git worktree.

**Problem Statement:**
The owner running Loomwright from a linked worktree needs Supervisor's ACQUIRE to work there, because today it fails and the run silently falls back to the legacy path.
Currently, `sn_acquire` (Phase 1 step 4 of `agents/supervisor.md`) runs `git fetch -q origin "$base"`, then `git checkout -q "$base"` and `git pull -q --ff-only origin "$base"`, and creates the feature branch from the local base tip. Git refuses to check out a branch that another worktree has checked out (`fatal: 'main' is already used by worktree at '…/primary'`, exit 128 — reproduced 2026-11-28), so in any linked worktree whose primary sits on the base, ACQUIRE exits through `sn_fail` and Phases 1–4 run on the legacy path. This was observed in the 2026-11-28 `/automate` run's Supervisor result block (GitHub issue #997).
Success looks like: from a linked worktree, ACQUIRE fetches `origin/<base>`, creates the feature branch at that commit, checks the feature branch out and exits 0, with no `git checkout <base>` anywhere on its path; from a primary checkout the branch, its start commit and the sidecar state fields are the same as today.

## Acceptance Criteria

**Happy path**
- [ ] AC1 — Given a linked worktree whose primary has `main` checked out (and `origin/main` one commit ahead of the primary's local `main`, so the two start points differ), when `supervisor-next-step.sh` runs ACQUIRE, then it fetches `origin/main` with the explicit refspec `+refs/heads/$base:refs/remotes/origin/$base`, creates the feature branch at the `refs/remotes/origin/main` commit (`branch_action CREATED`) and checks the feature branch out; `sn_acquire` contains no `git checkout -q "$base"` and no `git pull` line.
- [ ] AC2 — Given a primary checkout whose local base equals `origin/<base>` (the shape every golden builds; other shapes: Risk rows 3 and 4), when ACQUIRE runs, then the resulting branch, its start commit and the sidecar state fields written are the same as today: every existing golden case under `loomwright/scripts/fixtures/supervisor-golden/` still matches its `expected/` tree and `expected.out` byte for byte (normalised), with no new sidecar key, except the `acquire-branch-collision` case, whose `expected.out` and sidecar `pending_text` change only in the AC4 inspect hint; `base_sync` keeps the values `ok` / `fetch_failed` (the `pull_failed` value goes away with the pull).

**Edge cases**
- [ ] AC3 — Given the feature branch already exists and equals `origin/<base>`'s tip, when ACQUIRE runs, then it is reused (`branch_action REUSED`) and checked out, as today.
- [ ] AC4 — Given the feature branch exists and diverges from `origin/<base>` (including a branch equal to a stale local `<base>` while `origin/<base>` moved on), when ACQUIRE runs, then it parks with the `error` value `acquire_branch_collision: <branch> diverges from <base> tip` byte-identical to today, comparing against `origin/<base>`; nothing is checked out or deleted, and the message's inspect hint names `git diff origin/<base>...<branch> --stat`.

**Error scenarios**
- [ ] AC5 — Given the fetch fails (origin unreachable after an earlier fetch), when ACQUIRE runs, then it compares against the last fetched `origin/<base>`, writes exactly one stderr line containing `base sync: fetch_failed` (printed through `sn_err`, so it reads `supervisor-next-step: base sync: fetch_failed — …`) that names `origin/<base>` (no longer "the local <base> tip"), records `base_sync: fetch_failed`, and never checks out the base; when `refs/remotes/origin/<base>` does not resolve at all (origin unreachable and never fetched), it stops through `sn_fail` with the message `the base origin/<base> does not resolve` (exit 1, nothing printed on stdout, and no `git checkout -b` failure line on stderr), never falling back to a local checkout.

**Consumers of the local base (requirement Risk)**
- [ ] AC6 — Given ACQUIRE no longer creates or fast-forwards the local `<base>` branch, when FINALIZE pre-merge point 4 checks that the feature branch holds the base tip, then it reads `refs/heads/<base>` when that ref exists and `refs/remotes/origin/<base>` otherwise, so a run whose base exists only as `origin/<base>` (B20's `development` leg) still passes point 4 and B12's leg (local `main` drifts one commit ahead ⇒ point 4 fails) stays green unchanged; the B20 `origin/HEAD → development` leg asserts the feature branch started at `origin/development` instead of asserting a local `development` branch.

**Docs**
- [ ] AC7 — Given the change, when `agents/supervisor.md` Phase 1 step 4 and the driver's header comments (the `acquire` STEPS entry and the base-sync paragraph) are read, then Phase 1 step 4 says ACQUIRE fetches `origin/$BASE_BRANCH` and creates the feature branch at that commit "without checking the base out" (that exact phrase), the header comments say the same, and no longer say it "checks out and pulls" the base or compares "against the local base tip".

**Validation evidence**
- [ ] AC8 — Given Validation 2 (running system), when a scratch repo with a local bare `origin`, a primary on `main` and a linked worktree runs `supervisor-next-step.sh` ACQUIRE from the linked worktree, then a committed evidence file `docs/evidence/supervisor-acquire-linked-worktree.md` contains the commands run, the driver's printed instruction and exit code, `git rev-parse` of the feature branch and of `origin/main` (equal), and the column-0 line `Verdict: PASS for Validation 2` outside any fence; the PR body links to it.

## Scope widening
- docs/evidence/supervisor-acquire-linked-worktree.md
- loomwright/docs/result-schemas/supervisor-result.md
- loomwright/scripts/fixtures/supervisor-golden/acquire-branch-collision/expected.out
- loomwright/scripts/fixtures/supervisor-golden/acquire-branch-collision/expected/session-logs/golden-collide.supervisor-next-step.json
- accepted: LP-SCOPE 2026-11-28

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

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

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| driver | `loomwright/scripts/supervisor-next-step.sh` (1370 — `sn_acquire` and FINALIZE point 4 are rewritten in place; no new responsibility is added) | — | HIGH |
| tests | `loomwright/scripts/test-supervisor-next-step.sh` (1284 — the new B21 legs reuse this file's `new_scratch` / `in_case` / `sn_call` harness; the suite has no `.d/` split yet and a first split is its own refactor) | — | HIGH |
| golden | `loomwright/scripts/fixtures/supervisor-golden/acquire-branch-collision/expected.out` (6) and `loomwright/scripts/fixtures/supervisor-golden/acquire-branch-collision/expected/session-logs/golden-collide.supervisor-next-step.json` (21) — both regenerated for the inspect hint only (the sidecar's `pending_text` holds the park instruction) | — | HIGH |
| docs | `loomwright/agents/supervisor.md` (662 — Phase 1 step 4 is the single authority for this behaviour); `loomwright/docs/result-schemas/supervisor-result.md` (drop `pull_failed` from the `base_sync` values) | — | HIGH |
| release | — | `changelog.d/supervisor-acquire-linked-worktree.md` | HIGH |
| evidence | — | `docs/evidence/supervisor-acquire-linked-worktree.md` | HIGH |

> `loomwright/docs/prompt-token-budgets.json` (in the requirement's Touches) changes only if `check-token-budget.sh` reports the edited `agents/supervisor.md` past its declared budget; the edit is a reword of one paragraph and is expected to fit.

> **Validator-owned surfaces:** `scripts/check-doc-currency.sh` scans `loomwright/agents/`; `check-token-budget.sh` measures `agents/supervisor.md`; `scripts/test-citation-drift.sh` fails a new bare `file:N` citation in committed prose. No version/count claim is added.

## Touched-file invariants

> Grounded at base `e9f4f77ee11841237486ac42a5eb2afc2312ebae`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/supervisor-next-step.sh`** — keep: the fail-CLOSED base read `if [ -z "$base" ]; then sn_resolve_base "$(st job)" || return 1;` (never a `main` guess); the branch-name guard `git check-ref-format --branch "$br"`; the collision park's error token `acquire_branch_collision: $br diverges from $base tip` byte-identical, and its "never check out, never delete — STOP" contract (`return 0` after `sn_park acquire failed`); the state writes `st_set base_sync "$sync"`, `st_set branch_action REUSED` / `st_set branch_action CREATED`, `st_set branch "$br"; SN_ACQUIRED=1`, `sn_state_json "$br"` and `NEXT=preflight` in that order, and no new `st_set` key (the goldens compare the sidecar byte for byte). reuse: `sn_fail` for a stop and `sn_err` for the one stderr sync line; `st`/`fl`/`st_set`. mirror: the instruction printer's acquire fragment `'{branch_action: $a} + (if $s != "ok" then {base_sync: $s} else {} end)'` (a `fetch_failed` sync still surfaces on the printed instruction); FINALIZE point 4's detail strings `feature branch exists and is ahead of base` and `does not contain the $base tip` stay as they are. fired by: `sn_dispatch`'s `acquire) sn_acquire ;;` arm. pinned by: `loomwright/scripts/test-supervisor-next-step.sh` (B12's point-4 drift leg `git commit -q --allow-empty -m drift`; `REQUIRED_CASES` names `acquire-job-move acquire-branch-reuse-tip-equal` and `acquire-branch-collision`; B20's `b20_dev` and `b20_acquire` legs) and the golden trees under `loomwright/scripts/fixtures/supervisor-golden/acquire-*`. Shell: `set -uo pipefail`, bash 3.2 + BSD userland (no `timeout`, no GNU-only flags).
- **`loomwright/scripts/test-supervisor-next-step.sh`** — keep: every leg reports through `ok "…"` / `no "…"` and a leg helper sets `LEG_MSG` on failure; scratch repos come from `new_scratch` (bare `origin.git` + a `main` push) and run under `in_case`, which `cd "$CASE_ROOT"` and exports `GIT_ENV`/`HOME`; driver calls go through `sn_call` (sets `NC_OUT`/`NC_RC`, stderr to `$CASE_DIR/nc.err`); `jqo` asserts on the last instruction. reuse: those helpers for the new B21 legs — never a second scratch builder. pinned by: CI runs `loomwright/scripts/test-*.sh`; `bash scripts/ci-local.sh --affected` maps this file.
- **`loomwright/scripts/fixtures/supervisor-golden/acquire-branch-collision/expected.out`** and **`loomwright/scripts/fixtures/supervisor-golden/acquire-branch-collision/expected/session-logs/golden-collide.supervisor-next-step.json`** — keep: they are written only by the suite's authoring mode (`SN_WRITE_EXPECTED=1 (authoring only, honoured only together with SN_CASES)`), never by hand; the only change is the inspect hint `git diff main...feature/golden-collide --stat` → `git diff origin/main...feature/golden-collide --stat` (in `expected.out` and in the sidecar's `pending_text`); the `error` value `acquire_branch_collision: feature/golden-collide diverges from main tip` stays byte-identical. pinned by: the suite's G leg (`must equal expected/ and expected.out byte for byte (normalised)`).
- **`loomwright/docs/result-schemas/supervisor-result.md`** — keep: the `**Common fields:**` line's list of the driver's `case` arms and `what` values unchanged (the suite's D leg: `names exactly the driver's `case` arms and its `what` values`); only `| `pull_failed`` leaves the `base_sync` value list (`base_sync` (`fetch_failed` | `pull_failed`) → `base_sync` (`fetch_failed`), with "fetch / pull failed" reworded to "fetch failed").
- **`loomwright/agents/supervisor.md`** — keep: Phase 1 step 4's `branch_action: CREATED` / `REUSED` / `acquire_branch_collision: {FEATURE_BRANCH} diverges from {BASE_BRANCH} tip` wording and its "MUST NOT proceed to Phase 1.5/2" clause; the mirrored one-liner in `loomwright/commands/supervisor.md` (`an existing same-named branch is reused only when its tip equals the fetched `$BASE_BRANCH` tip`) already matches the new behaviour and stays unchanged. pinned by: `check-token-budget.sh` (`.agents.supervisor` in `loomwright/docs/prompt-token-budgets.json`), `check-doc-currency.sh`, `check-prompt-history-refs.sh` (no history reference may be added — the incident story goes to the changelog fragment, not the prompt).

## Closed enumerations touched

> Sibling grep at base `e9f4f77`: `grep -rnF 'pull_failed' loomwright --exclude=CHANGELOG.md` → 10 hits in 6 files.

- **`pull_failed`** (a `base_sync` value this change REMOVES; sibling `fetch_failed`) — must be dropped from:
  - `loomwright/scripts/supervisor-next-step.sh` — the only producer, `|| sync=pull_failed` in `sn_acquire` — remove with the pull.
  - `loomwright/scripts/migrate-branch-mode.sh` — `evt pull_failed` — no change: a different script's own event name.
  - `loomwright/scripts/automate-lanes.d/wave.sh`, `loomwright/scripts/test-script-event-telemetry.sh`, `loomwright/docs/TELEMETRY.md` — the `fleet-closeout` telemetry reason — no change: not the `base_sync` field.
  - `loomwright/docs/result-schemas/supervisor-result.md` — the `**Common fields:**` line's `pull_failed` is the instruction's `base_sync` value list — extend (remove `pull_failed`). Not in Touches; listed at `LP-SCOPE`.
  - No golden fixture carries it: every `"base_sync"` in `loomwright/scripts/fixtures` is `"ok"` (25 hits).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-supervisor-next-step.sh` — B21 linked worktree: branch created at `origin/main` | flip `refs/remotes/origin/$base^{commit}` → `refs/heads/$base^{commit}` in `loomwright/scripts/supervisor-next-step.sh` (the start point becomes the stale local `main`, one commit behind) |
| `loomwright/scripts/test-supervisor-next-step.sh` — B21 linked worktree: ACQUIRE exits 0 with no base checkout | re-insert `git checkout -q "$base"` before the tip read in `sn_acquire` (fails with "already used by worktree") |
| `loomwright/scripts/test-supervisor-next-step.sh` — B21 stale-local collision (branch equals local `main`, origin moved) parks `acquire_branch_collision` | flip `refs/remotes/origin/$base^{commit}` → `refs/heads/$base^{commit}` in `loomwright/scripts/supervisor-next-step.sh` (the branch is then REUSED) |
| `loomwright/scripts/test-supervisor-next-step.sh` — B21 reuse at `origin/<base>` tip ⇒ `REUSED` | flip `st_set branch_action REUSED` → `st_set branch_action CREATED` in `loomwright/scripts/supervisor-next-step.sh` |
| `loomwright/scripts/test-supervisor-next-step.sh` — B21 fetch failed ⇒ one `base sync: fetch_failed` stderr line, branch at the last fetched `origin/main` | delete `|| sync=fetch_failed` in `loomwright/scripts/supervisor-next-step.sh` |
| `loomwright/scripts/test-supervisor-next-step.sh` — B21 origin never fetched and unreachable ⇒ exit 1, nothing printed, stderr contains `the base origin/main does not resolve` and no `git checkout -b` line | delete the `sn_fail` call on the unresolved `refs/remotes/origin/$base^{commit}` read in `sn_acquire` (the step then continues with an empty tip) |
| `loomwright/scripts/test-supervisor-next-step.sh` — B20 `origin/HEAD → development`: feature branch started at `origin/development`, point 4 passes | delete the `refs/remotes/origin/$base` fallback line of FINALIZE point 4 in `loomwright/scripts/supervisor-next-step.sh` (point 4 then fails: no local `development`) |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | ACQUIRE from origin/<base> without a base checkout, + point 4, tests, docs, evidence | all | 7 modify, 2 create | `skills/quality-checklist/SKILL.md` | LAUNCHABLE |

**Implementation notes for the worker (the AC stays the authority):**
1. `sn_acquire`: replace the fetch/checkout/pull block with `git fetch -q origin "+refs/heads/$base:refs/remotes/origin/$base"` (`|| sync=fetch_failed`), then `tip="$(git rev-parse --verify --quiet "refs/remotes/origin/$base^{commit}")"` (unresolved ⇒ `sn_fail "the base origin/$base does not resolve"`). Create with `git checkout -q -b "$br" "$tip"` (a sha start point sets no upstream, as the local-branch start did); reuse with `git checkout -q "$br"` as today. The `sn_err` line reads `base sync: fetch_failed — the branch guard compares against the last fetched origin/$base`.
2. FINALIZE point 4: `git merge-base --is-ancestor <ref> "$br"` where `<ref>` is `refs/heads/$base` when `git rev-parse --verify --quiet "refs/heads/$base"` succeeds, else `refs/remotes/origin/$base`. Why not `origin/<base>` always: remote-tracking refs are shared by every worktree, so another session's fetch moves `origin/main` past the run's start commit during a long run and point 4 would fail finished work; the local base only moves when the primary pulls, and a local base that is behind the start commit is still its ancestor.
3. Golden: `SN_CASES=acquire-branch-collision SN_WRITE_EXPECTED=1 bash loomwright/scripts/test-supervisor-next-step.sh` rewrites `expected.out` and the sidecar `expected/session-logs/golden-collide.supervisor-next-step.json`; `git diff` must show only the inspect hint changing in both. Every other golden must stay byte-identical — that is AC2's proof.
4. New legs B21 in `test-supervisor-next-step.sh`, each a `new_scratch` case: add a linked worktree with `git worktree add` on a throwaway branch (the primary stays on `main`), stage the case's `.supervisor/` into it, push one extra commit to `origin` from a second clone so `origin/main` ≠ the primary's local `main`, then drive init + acquire with `--root <linked>`. Legs: created at `origin/main` (AC1); reuse at `origin/main` tip (AC3); stale-local collision (AC4); fetch failed after a first fetch, by pointing `origin` at a missing path (AC5); origin pointed at a missing path with no prior fetch and `refs/remotes/origin/main` deleted ⇒ exit 1, nothing printed, stderr contains `the base origin/main does not resolve` and no `git checkout -b` line (AC5 second half). Report each with `ok` / `no` as B20 does, and add a B21 line to the header's leg inventory comment beside B20's. The suite's M mutants anchor on driver text: re-check that every mutant's anchor still occurs exactly once after the rewrite (the suite gates this itself).
5. Rewrite B20 `b20_dev`'s `refs/heads/development` assertion to assert the feature branch's start commit equals `origin/development` and that point 4 passed (AC6).
6. Evidence (AC8): run Validation 2 by hand in a scratch dir outside the repo and paste the fenced output into `docs/evidence/supervisor-acquire-linked-worktree.md`, with any home path written as `/Users/<name>/`.
7. Release: write `changelog.d/supervisor-acquire-linked-worktree.md` (patch; headline `Supervisor ACQUIRE works in a linked worktree`). Do NOT run `bash scripts/bump-version.sh` — the fragment rides unfolded (legal, `changelog.d/README.md` §"Who runs the bump") and `bash scripts/check-version-bump.sh` passes in the not-bumped state.
8. Pre-push: `bash scripts/ci-local.sh --affected` (never the full suite locally).

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/supervisor-next-step.sh", name: "refs/remotes/origin/$base^{commit}"}
  - {kind: "symbol", path: "loomwright/scripts/test-supervisor-next-step.sh", name: "B21"}
  - {kind: "symbol", path: "loomwright/agents/supervisor.md", name: "without checking the base out"}
  - {kind: "file", path: "changelog.d/supervisor-acquire-linked-worktree.md"}
  - {kind: "file", path: "docs/evidence/supervisor-acquire-linked-worktree.md"}
  - {kind: "symbol", path: "docs/evidence/supervisor-acquire-linked-worktree.md", name: "Verdict: PASS for Validation 2"}
requires: []
lanes:
  - "loomwright/scripts/supervisor-next-step.sh"
  - "loomwright/scripts/test-supervisor-next-step.sh"
  - "loomwright/scripts/fixtures/supervisor-golden/acquire-branch-collision/expected.out"
  - "loomwright/scripts/fixtures/supervisor-golden/acquire-branch-collision/expected/session-logs/golden-collide.supervisor-next-step.json"
  - "loomwright/agents/supervisor.md"
  - "loomwright/docs/result-schemas/supervisor-result.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "changelog.d/supervisor-acquire-linked-worktree.md"
  - "docs/evidence/supervisor-acquire-linked-worktree.md"
external_requires:
  - "git >= 2.5 (linked worktrees; refuses to check out a branch another worktree holds)"
```

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): the plan needs four paths outside the requirement's Touches (the Validation 2 evidence file, the two collision goldens, the schema doc's `base_sync` values) | MEDIUM | asked once at Launch Pad Phase 6 (`LP-SCOPE`); all four are mechanical consequences of AC4, AC7 and Validation 2 |
| The local base is no longer fast-forwarded by ACQUIRE; a reader of `refs/heads/<base>` after ACQUIRE sees a possibly stale tip | MEDIUM | AC6 handles the one in-driver reader (FINALIZE point 4); the preflight skill and FINALIZE publish already read `origin/$BASE_BRANCH` or pass the branch name to `gh` |
| FINALIZE point 4 against a local base that carries unpushed commits fails a run whose feature branch started at `origin/<base>` | LOW | rare (an owner committing directly on the local base); the failure names the point and the job goes to `failed/` with nothing merged — the existing fail-CLOSED behaviour |
| Primary runs change behaviour when the local base had diverged from origin (today `pull_failed` + branch from the local tip; now branch from `origin/<base>`) | LOW | intended: the feature branch now always starts at the published base; AC2's byte-identical goldens cover the normal primary shape |
| `agents/supervisor.md` Phase 5 step 3 (`git checkout "$BASE_BRANCH"`) and the cancel path still check the base out, which fails in a linked worktree | LOW | out of this requirement's scope (it covers ACQUIRE); after this change the next ACQUIRE no longer needs to be on the base — record as a follow-up if it bites |
| A concurrent session sweeps uncommitted edits in a shared checkout (project memory) | LOW | commit work in small steps; run the scratch-repo validation outside the repo |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Plan Review: PASS (attempt 3/3)
- requirement_fit: fulfils
- deferred (MEDIUM, pin_mutations — the owner directs the worker to apply it): the B21 linked-worktree leg "ACQUIRE exits 0 with no base checkout" must also assert that `$CASE_DIR/nc.err` has no `already used by worktree` line and that HEAD is the feature branch — the driver runs `set -uo pipefail` without `-e`, so a re-inserted bare `git checkout -q "$base"` would otherwise leave the leg green.

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-28-supervisor-acquire-linked-worktree.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-11-28T18:11:12Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1011
- **Branch:** feature/supervisor-acquire-linked-worktree
- **Files changed:** 8
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 2
- **Heal reason:** needs_human
- **Heal remaining issues:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** unknown (no_driver_handover)
- **Summary:** ACQUIRE branches from origin/<base> without checking the base out; AC1–AC8 met, suite and ground truth green. Escalated: the change drops the /automate --parallel Serialize merge from the lane's local base (owner picks option a or b), and FINALIZE point 4 fails closed if the base is pulled in another worktree mid-run (needs AC2 relaxed for a start-tip sidecar key). Driver ACQUIRE failed in this linked worktree (the bug itself), so the branch was created by hand and Phases 1–4 ran on the legacy prose.

## Not verified
- **agents/supervisor.md Phase 5 step 3 and the cancel path (git checkout BASE_BRANCH)** — out of this brief's scope (Risk row 5); still fails in a linked worktree (subtask 1)
- **a full /supervisor or /automate run from a linked worktree** — only the driver's init and acquire were run in a scratch repo (subtask 1)
