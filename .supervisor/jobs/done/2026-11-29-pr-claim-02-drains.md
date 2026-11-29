# Supervisor Job: PR claim 02 — `/review-pr` drains take, renew and release the claim (plus strict `lease_until`)

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/tope
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: feature/orca-claim-02-drain-claim
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (orphaned/prunable worktrees elsewhere on this machine — not this checkout)
- **Source requirement:** .supervisor/requirements/orca-claim/2026-11-28-065541-pr-claim-02-drains.md
- **Base commit:** d834b5b55b51d0874ba92d763bf04b5718094586

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq + gh, the stack every touched script already uses |
| 2 | Dependency Availability | GO | `loomwright/scripts/adapters/orca/pr-claim.sh` (story 01, #1034, on `main` at the base commit) already implements `holder`, `session-check`, `take`, `renew`, `renew-if-due`, `assert`, `release` |
| 3 | Architecture Fit | GO | the claim stays in the Orca adapter dir; core scripts only call it (`docs/ARCHITECTURE_CONTRACTS.md` §"Portability") |
| 4 | Scope vs Supervisor Capability | CAUTION | ~22 files incl. four 1000+-line scripts/tests; split into 2 dependency-ordered subtasks (`context-bound`) |
| 5 | Hard Blockers | CAUTION | Validation 2 needs a live `studio-sandbox` PR, a live `orca-bot` marker and the installed `claim-guard` hook; the plan also edits supporting files outside the requirement's `## Touches` (asked once at save, `LP-SCOPE`) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Make every `/review-pr` run (the `--until-mergeable` driver in all its entry paths, the detached dispatch, and the default loop) hold the CLAIM.md v1 PR claim while it works a PR and stand down when someone else holds it; and make `pr-claim.sh` count a marker's `lease_until` only in the strict second-precision UTC `Z` form.

**Problem Statement:**
The repo owner, running Orca bots and Loomwright on the same `vikashruhilgit` repos, needs Loomwright's drains to take, renew and release the PR claim because the installed `claim-guard` hook already refuses PR writes from anyone who is not the live holder.
Currently, story 01 shipped `pr-claim.sh`, but no drain calls it. This causes a drain to push to or review a PR an Orca bot is working, and to have its push refused mid-round by `claim-guard`.
Success looks like: a drain on a PR another holder claims ends `ESCALATED` `claimed` with nothing pushed; a drain on a free in-scope PR takes the claim, pushes without a guard refusal and releases at the end; out-of-scope repos behave exactly as today apart from one `claim:` result line.

## Acceptance Criteria

Carried forward verbatim in substance from the source requirement (Parts B, C, D and Validation); split per subtask in `## Subtask Structure`.

**Part B — the drain driver (`review-heal-next-step.sh`; standalone, detached and `/automate`'s owned drain)**

- [ ] **B1 claimed.** Given another holder's live claim, when the driver's `start` step runs, then no round runs, no fix worker is spawned, nothing is pushed, no PR comment is posted, and the run ends `decision: ESCALATED`, `termination_reason: claimed`, `escalation_cause: other`, a summary/message starting `claimed by <holder>`, and the new optional result field `claim: held_by_other`.
- [ ] **B2 unreadable + enum.** Given an `unreadable` claim answer (exit 12) in scope, then the run ends `ESCALATED`, `termination_reason: claim_unreadable` (never READY, nothing pushed). `claimed`, `claim_unreadable`, `claim_lost` and `claim_holder_not_in_session` are added to the `termination_reason` enum in `docs/result-schemas/review-heal-result.md` and to every surface that restates it, in the same change (see `## Closed enumerations touched`). The new `claim` field's closed value set is documented once, in `review-heal-result.md`, and is allowed in both `schema_version: 1` (default loop) and `2` (drain) blocks.
- [ ] **B3 renew.** Given a held claim, when every later driver call runs, then it calls `pr-claim.sh renew-if-due`; immediately before printing a `fix worker` spawn it runs `pr-claim.sh renew` (a full lease); a renew answering `held` (exit 10), or `expired`/`not_held` (exit 11) whose retake (`take`) is refused, ends the run `ESCALATED` `termination_reason: claim_lost` before the spawn is printed.
- [ ] **B4 pre-push assert.** The `fix worker` spawn (its `push` list and the fix-worker prompt in `skills/review-heal/SKILL.md` §"Step U4") tells the worker to run `bash <plugin>/scripts/adapters/pr-claim.sh assert <pr_url>` immediately before `git push origin HEAD:<head_ref>` and not to push on a non-zero exit, answering `{"pushed": false, "push_failed": "claim_lost — <assert line>"}`; the driver maps that answer to `ESCALATED` `claim_lost`. A prompt-lint leg in `test-review-heal-next-step.sh` pins the sentence. _(Owner 2026-11-29: the entry point is the vendor-neutral exec shim `scripts/adapters/pr-claim.sh` (fix 1f47ae1, keeps ci leg L green); `adapters/orca/pr-claim.sh` stays the implementation.)_
- [ ] **B5 release.** Given the run took the claim itself (no `--claim-outer`), when the run reaches `finish` on ANY terminal path (READY, every ESCALATED site, the helper-error escalations), then it runs `pr-claim.sh release` exactly once (guarded with the driver's own `rh_once`). Given `--claim-outer`, it never releases. The `claimed`, `claim_unreadable` and `claim_holder_not_in_session` exits release nothing (the run holds nothing).
- [ ] **B6 out of scope.** Given an out-of-scope repo (owner not in `LOOMWRIGHT_CLAIM_OWNERS`) or no `gh`, then the driver's output is byte-for-byte today's except the result block's `claim: skipped_out_of_scope|skipped_gh_unavailable` line — proven by the existing golden cases (`fixtures/review-heal-golden/`, all on out-of-scope `acme/widgets`) whose expected files differ from base by that one line only.
- [ ] **B7 holder per run.** `--start drain` resolves the holder once (`pr-claim.sh holder`, from `--claim-holder <id>`, else `$LOOMWRIGHT_CLAIM_HOLDER`) and stores it in the driver sidecar; every later call of the run reuses it. Scope is decided by `pr-claim.sh scope <pr_url>` (D4 — the driver never re-implements the `LOOMWRIGHT_CLAIM_OWNERS` rule); its `skipped reason=…` answer is recorded as `claim: skipped_<reason>` and every later claim call is skipped. The driver never generates a holder: in scope it runs `pr-claim.sh session-check <holder>` first, and an unset env or a mismatch (exit 13, or `holder` exit 2 with no value) ends the run `ESCALATED` `termination_reason: claim_holder_not_in_session`, before any claim read or write, with a message naming the fix (start the session with `LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/<label>`, or use the detached dispatch, which sets it). Out of scope the check is skipped. `--claim-holder` and `--claim-outer` are `--start drain` flags (persisted in the sidecar like the other run flags) and are documented in `commands/review-pr.md`.
- [ ] **B8 no prefix, env-carried holder.** No instruction the driver prints carries a `LOOMWRIGHT_CLAIM_HOLDER=` prefix: the fix worker's push stays plain `git push origin HEAD:<head_ref>`. Every `gh`/script child the driver runs itself gets `LOOMWRIGHT_CLAIM_HOLDER=<holder>` in its env. Test: with the env equal to the holder, no emitted command carries a prefix, and a test-local copy of the guard's admit rule (session env == live holder) admits every emitted write and refuses the same writes from a session with a different holder; with the env unset in scope, the run ends `claim_holder_not_in_session` and emits no write command (no `gh pr comment`, no marker POST in the gh stub log).
- [ ] **B9 detached path.** `dispatch-pr-review.sh` (also reached from the `gh pr create` PostToolUse backstop) generates the holder with `pr-claim.sh holder --run-id review-<pr#>-<6 hex>`, puts `LOOMWRIGHT_CLAIM_HOLDER=<holder>` in the detached `claude -p` process env, and the runner (`agents/review-pr.md` env table — `LOOMWRIGHT_CLAIM_HOLDER` is the one variable) forwards it as `--claim-holder <holder>`. The pinned exact push allowlist entry stays unchanged and unprefixed; the only allowlist addition is exactly `Bash(bash <scripts>/adapters/orca/pr-claim.sh assert *)` (no raw `gh api`). Test: the `DRY_RUN_DISPATCH` line shows the env assignment, the forwarded `--claim-holder` equal to it, and the unchanged push entry; two dispatches on the same PR get different holders. _(Owner 2026-11-29: the entry point is the vendor-neutral exec shim `scripts/adapters/pr-claim.sh` (fix 1f47ae1, keeps ci leg L green); `adapters/orca/pr-claim.sh` stays the implementation.)_ _(Owner Tony 2026-11-29, A1: the allowlist is exactly `assert` + `scope`, `holder`, `session-check`, `take`, `renew-if-due`, `release`, each anchored to the plugin's own `adapters/pr-claim.sh` path; tests prove an 8th subcommand, another script named `pr-claim.sh` and raw `gh api` stay denied under `dontAsk`; the PR body notes the widening.)_

**Part C — the default `/review-pr` loop (no `--until-mergeable`)**

- [ ] **C1.** Step 1 of `skills/review-heal/SKILL.md` decides scope with `pr-claim.sh scope <pr_url>` (out of scope ⇒ every claim call below is skipped and the result carries `claim: skipped_<reason>`), resolves the holder (`pr-claim.sh holder`, same rule as B7), runs `pr-claim.sh session-check <holder>` in scope (unset or mismatch ⇒ `ESCALATED` `claim_holder_not_in_session`, nothing read or written), and takes the claim (`pr-claim.sh take`) before any review. `held` ⇒ `ESCALATED` with a summary `claimed by <holder>` and no new PR comment; `unreadable` ⇒ `ESCALATED` `claim_unreadable`. Each iteration runs `renew-if-due`; the fix worker asserts before its push (same sentence as B4); every exit releases. No write the loop or its fix worker makes carries a `LOOMWRIGHT_CLAIM_HOLDER=` prefix. A lint leg in `test-review-heal-next-step.sh` pins the five calls (holder, session-check, take, renew-if-due, release) and the pre-push assert in that prose, and fails on any `LOOMWRIGHT_CLAIM_HOLDER=` prefix in `skills/review-heal/*.md`, `agents/review-pr.md` or `commands/review-pr.md`.

**Part D — strict `lease_until` (owner fold-in 2026-11-29; matches loomwright-orca#14 `4fc7093`)**

- [ ] **D1.** `pr-claim.sh` counts a marker's `lease_until` only when it matches `^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$` AND round-trips (epoch → `todate` gives back the same string), via one jq def named `lease_epoch_strict` used only for `lease_until`; so `2026-02-30`, `2027-02-29`, `24:00:00` and `:60` are rejected, as are no `Z`, fractional seconds (`.000Z`, `.5Z`), `+00:00`/any offset, lowercase `z`, date only, no seconds, a leading space and RFC 1123. The `.<digits>Z` truncation is removed for `lease_until`. GitHub's `created_at` keeps its lenient parse (`ts_epoch`, unchanged).
- [ ] **D2.** `pr-claim.sh` writes only that form (UTC, no milliseconds) — every lease it writes (take, renew, renew-if-due) matches the accept regex.
- [ ] **D3.** A test-vector fixture `loomwright/scripts/adapters/orca/fixtures/lease-until-vectors.json` lists the accept and reject cases; `test-pr-claim.sh` drives every vector through the marker reader (accept ⇒ counted/live, reject ⇒ the PR reads free) and checks every written lease matches the accept regex. The parity fixture `fixtures/pr-claim-contract-v1.json`'s `.123Z` lease case flips to `counts: false` (it pinned the removed truncation). The vector list is proposed to `orca-plugin-dev` for CLAIM.md: Subtask 2 records that proposal as one line in V2's `## Story 02 — drains` section of `docs/evidence/pr-claim-live.md` (in its lanes); no outbound message is sent by either worker.
- [ ] **D4 scope probe (supports B7/C1).** Given `pr-claim.sh scope <pr_url>`, when the repo owner is in `LOOMWRIGHT_CLAIM_OWNERS` and `gh` is present, then it prints `in_scope` and exits 0; out of scope / no gh it prints `skipped reason=out_of_scope|gh_unavailable` and exits 0; a bad `<pr_url>` exits 2. It makes no GitHub call and validates no holder or lease (the same scope code the claim subcommands run, not a copy). The USAGE header documents it; `test-pr-claim.sh` pins all three answers and a zero-call gh log.

**Validation (evidence-file form)**

- [ ] **V1 static.** `bash loomwright/scripts/test-review-heal-next-step.sh`, `bash loomwright/scripts/test-dispatch-pr-review.sh` and `bash loomwright/scripts/adapters/orca/test-pr-claim.sh` pass with the legs named above (claimed, claim_unreadable, claim_lost, renew-before-fix, release-on-every-terminal-path, `--claim-outer` never releasing, two detached holders differ, claim_holder_not_in_session env-unset and env-mismatch, the no-prefix/admit-rule legs, the out-of-scope golden parity, the prompt-lint legs, the D vectors); `bash scripts/ci-local.sh --affected` green; `bash scripts/check-version-bump.sh` passes.
- [ ] **V2 running system.** Then a committed evidence file `docs/evidence/pr-claim-live.md` gains a new `## Story 02 — drains` section (appended below story 01's; story 01's `Verdict: PASS for Validation 2` line is NOT this story's evidence) containing the fenced output of: with an `orca-bot` marker live on a `studio-sandbox` PR, `/review-pr <pr> --until-mergeable` ending `ESCALATED` `claimed by <holder>` without pushing; after release, with the installed `claim-guard` active, (a) an inline `/review-pr` in a session started with `LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/<label>` and (b) a Supervisor-dispatched detached drain (the `dispatch-pr-review.sh` launch the `gh pr create` backstop makes) each taking the claim, pushing a fix without a guard refusal and releasing at the end (marker gone, label removed); (c) an inline `/review-pr` in a session started without the env ending `claim_holder_not_in_session` with no marker written; and a hand-run `gh pr comment` from a session without the holder refused while the claim is live — followed by the section's own column-0 line `Verdict: PASS for Validation 2` added in this PR's diff. The PR body links to it.

## Scope widening
- loomwright/docs/loop-inventory/review-heal.md
- loomwright/scripts/adapters/orca/fixtures/**
- loomwright/scripts/automate-helpers.sh
- loomwright/scripts/automate-trail.d/sidecar.sh
- loomwright/scripts/fixtures/review-heal-golden/**
- loomwright/scripts/test-automate-trail.d/01-sidecar-trail-pr.sh
- loomwright/skills/review-heal/escalation.md
- accepted: LP-SCOPE 2026-11-29
- owner note (verbatim): Extend Touches including sidecar.sh. Keep the sidecar.sh change to only adding the claim key to the closed tables; the test must cover a sidecar carrying claim passing sidecar-check AND an unknown key still failing.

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
| claim-lease + scope probe (Part D, D4) | `loomwright/scripts/adapters/orca/pr-claim.sh` (780), `loomwright/scripts/adapters/orca/test-pr-claim.sh` (959), `loomwright/scripts/adapters/orca/fixtures/pr-claim-contract-v1.json` (33) | `loomwright/scripts/adapters/orca/fixtures/lease-until-vectors.json`, `changelog.d/pr-claim-strict-lease.md` | HIGH |
| drain-driver (Part B) | `loomwright/scripts/review-heal-next-step.sh` (1281), `loomwright/scripts/test-review-heal-next-step.sh` (1674), `loomwright/scripts/fixtures/review-heal-golden/*/expected.out` + `expected.result.md` (13 cases, the one `claim:` line) | — | HIGH |
| detached (Part B) | `loomwright/scripts/dispatch-pr-review.sh` (1048), `loomwright/scripts/test-dispatch-pr-review.sh` (1776), `loomwright/agents/review-pr.md` (151) | — | HIGH |
| prose + schema (Parts B/C) | `loomwright/skills/review-heal/SKILL.md` (584), `loomwright/skills/review-heal/escalation.md` (15), `loomwright/commands/review-pr.md` (72), `loomwright/docs/result-schemas/review-heal-result.md` (130), `loomwright/docs/result-schemas/review-heal-next-step.md` (114), `loomwright/docs/RESULT_SCHEMAS.md` (124, only if its REVIEW_HEAL_RESULT pointer line restates fields — else untouched), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1048), `loomwright/docs/prompt-token-budgets.json` (82), `loomwright/docs/loop-inventory/review-heal.md` (423), `loomwright/scripts/automate-helpers.sh` (1291, one header-comment line only, outside `gate_eval()`) | `changelog.d/pr-claim-drains.md` | HIGH (inventory/budget rows MEDIUM — exact rows depend on the prose written) |
| sidecar key check (Part B) | `loomwright/scripts/automate-trail.d/sidecar.sh` (132), `loomwright/scripts/test-automate-trail.d/01-sidecar-trail-pr.sh` (530) | — | HIGH |
| evidence | `docs/evidence/pr-claim-live.md` (257) | — | HIGH |

> **Validator-owned surfaces:** `test-loop-inventory.sh` (every new `###`/`####` heading and `q:` anchor in `skills/review-heal/*.md`, `commands/review-pr.md`, `agents/review-pr.md` needs a row in `docs/loop-inventory/review-heal.md`), `scripts/check-token-budget.sh` (budgets for `skills/review-heal` (173 tokens headroom at base), `commands/review-pr` (87) and `agents/review-pr` (703) — bump `.skills`/`.commands`/`.agents` entries in `prompt-token-budgets.json` plus the mirror rows in `ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets"), `test-dispatch-pr-review.sh` drift guard (§28: every `scripts/<x>.sh` the drain prose names must be admitted — note its regex `scripts/[a-z0-9_-]+\.(sh|py)` does not see `scripts/adapters/orca/pr-claim.sh`, so the new assert entry gets its own explicit leg), `scripts/check-doc-currency.sh`, `scripts/check-prompt-history-refs.sh` (no story/history references in the prompt prose), `loomwright/scripts/test-citation-drift.sh` (no bare `file:N` in committed prose).

### Module layout
- **Claim calls in the driver** (take/renew/assert-mapping/release, holder resolution, session-check): append to `review-heal-next-step.sh` (1281 — the single authority for the drain's step sequence; each claim action is one small `rh_claim_*` helper beside `rh_escalate_to`, the `start`/`decide`/`finish` arms call them; no new step arm is added to the closed STEPS list unless needed, and if one is, it is documented in `review-heal-next-step.md`'s step table in the same change). The claim protocol itself is NOT reimplemented — every claim read/write is a `pr-claim.sh` call (the shared module reused).
- **Holder generation for the detached path:** append to `dispatch-pr-review.sh` (1048 — the single launcher whose env the runner inherits); it calls `pr-claim.sh holder --run-id`, never builds the id itself.
- **Scope probe:** a `scope` arm in `pr-claim.sh` (780 — the one owner of the `LOOMWRIGHT_CLAIM_OWNERS` rule, which `claim-guard` mirrors; a copy in the driver would drift), reusing its existing scope section.
- **Sidecar key check:** extend `automate-trail.d/sidecar.sh` (132) — the existing closed key tables; no new checker.
- **Strict lease parse:** a new jq def `lease_epoch_strict` inside `pr-claim.sh`'s existing `CLAIMS_JQ` (780 — the one marker reader; a second reader is what the parity design forbids).
- **Test legs:** appended to the existing suites (`test-review-heal-next-step.sh` 1674, `test-dispatch-pr-review.sh` 1776, `test-pr-claim.sh` 959 — each is the one suite for its script; a new `test-*.sh` would split one script's contract across two suites). The guard's admit rule is ONE test-local shell function in `test-review-heal-next-step.sh`, reused by every no-prefix leg there; `test-dispatch-pr-review.sh` checks only the env/flag/allowlist shape and does not copy it.
- **Vectors:** a CREATE fixture `lease-until-vectors.json` (data, separate concern from the CLAIM.md parity fixture).

## Skill References

| Group | Skills |
|-------|--------|
| all | `loomwright/skills/review-heal/SKILL.md` (the authority being edited), `loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md` (design note — §"Where take / renew / release hook in", §"The holder must be in the session env") |
| claim-lease | `pr-claim.sh` USAGE header (subcommands, exit codes 0/2/10/11/12/13) |

## Touched-file invariants

> Grounded at base `d834b5b55b51d0874ba92d763bf04b5718094586`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/adapters/orca/pr-claim.sh`** — keep: scope check before any holder/lease validation (`The scope check runs BEFORE holder and lease validation, so an out-of-scope call is a total no-op.`); exit codes `13  session_mismatch session=<value|unset> holder=<holder>` and `12  unreadable reason=<first error line>`; release is fail-SAFE (`` `release` exits 0 on every path``); no `date` flags (`Lease arithmetic is epoch seconds` / `in jq (now / todate / fromdateiso8601), never `date` flags (BSD and GNU differ).`); the one-place grep (`This is the ONLY code in loomwright/ that runs the Orca send or claim-step.js`). reuse: `iso_of() { jq -nr --argjson t "$1" '$t | todate'; }` for every written lease. change: the `sub("\\.[0-9]+Z\\z"; "Z")` truncation leaves the `lease_until` path (created_at keeps `ts_epoch`); rewrite the reader's header comment (`` `.<digits>Z` fraction is truncated first because the reference reader (Date.parse) counts it``) to the strict rule. pinned by: `test-pr-claim.sh` (`"fixture pins the +00:00, minute-precision and no-Z lease forms as not counting (claim.ts divergence)"`, and the `lease_cases` loop over `pr-claim-contract-v1.json`). The new `scope` arm sits in the existing `case "$SUB" in` dispatch beside `holder)` and reuses the section headed `scope (before ANY GitHub call)`.
- **`loomwright/scripts/adapters/orca/test-pr-claim.sh`** and **`fixtures/pr-claim-contract-v1.json`** — keep: the stub-gh call log seam (`STUB_FAIL`, `ghlog`, `ghcount`) for zero-call assertions; the fixture's `lease_cases` loop stays the parity pin (`while [ "$i" -lt "$n" ]; do` over `.lease_cases`) — only the `.123Z` case's `counts`/`note` changes; the divergence pin's three values are unchanged.
- **`loomwright/scripts/test-review-heal-next-step.sh`** — keep: golden leg G's contract (`every case under fixtures/review-heal-golden/ (MAP.tsv names each` …, every `REQUIRED_BRANCHES` id has a MAP row); the `RH_GOLDEN_ACTUAL=<dir>` seam for inspecting regenerated outputs.
- **`loomwright/scripts/test-dispatch-pr-review.sh`** — keep: §28 drift guard (`grep -ohE 'scripts/[a-z0-9_-]+\.(sh|py)'`) and the exact-allowlist expectations; §29 real-path binding (`real stubbed launch args= carries the SAME pinned flags`).
- **`loomwright/scripts/automate-trail.d/sidecar.sh`** — keep: closed key tables `RH_V2_ALLOWED = set(RH_V2_REQUIRED + [` and `RH_V1_ALLOWED = set(RH_V1_REQUIRED)`; required lists unchanged (the new keys are optional). mirror: `docs/result-schemas/review-heal-result.md` (`sidecar-check` … `update both together`). pinned by: `test-automate-trail.d/01-sidecar-trail-pr.sh`.
- **`loomwright/scripts/test-automate-trail.d/01-sidecar-trail-pr.sh`** — keep: the existing sidecar-check legs unchanged, notably the positive control (`ok "item-10 REVIEW_HEAL_RESULT passes"`) and the closed-set refusal (`"non-schema key ready_sha") ok "ready_sha fails"`) — the new `claim` leg adds a passing v1 and v2 fixture beside them and never relaxes the refusal of an unknown key.
- **`loomwright/scripts/review-heal-next-step.sh`** — keep: `Never merges, never approves, never force-pushes: the only PR write is `gh pr comment``; the closed STEPS list (`STEPS — each is ONE `case` arm of rh_dispatch`) and the closed `do`/`what` enums documented ONCE in `docs/result-schemas/review-heal-next-step.md`; exit-code contract (`Exit codes: 0 an instruction printed`); a no-result call re-prints the pending instruction byte for byte and writes nothing (`re-prints the` / `pending instruction byte for byte and writes nothing`) — so renew-if-due runs only on calls that advance a step, never on a pure re-print; run flags are taken by `--start drain` only (`drain flags are taken by --start drain only (they persist for the run)`). reuse: `rh_escalate_to() { # <reason slug> <cause mode: check|findings|other> <remaining> <comment detail> [sha]`, `rh_once`, `st_set`/`st`, `rh_gh` for reads; the `{"pushed": false, "push_failed": …}` branch (`pushed false needs refold_refused or push_failed`) for the worker's assert refusal. mirror: the result block builder (`"## REVIEW_HEAL_RESULT", "", "```yaml", "REVIEW_HEAL_RESULT:",`) ↔ `docs/result-schemas/review-heal-result.md`; the `fix worker` instruction (`push: ["bash " + $refold, "git push origin HEAD:" + $ref]`) ↔ `review-heal-next-step.md` and `skills/review-heal/SKILL.md` §"Step U4". fired by: the runner model (`agents/review-pr.md`), `/automate`'s owned drain (story 03 passes `--claim-outer --claim-holder`). pinned by: `test-review-heal-next-step.sh` (`REQUIRED_BRANCHES="converged bound_hit sub_floor_converged ci_untrusted fix_round no_review_lens_posted`, golden leg G over `fixtures/review-heal-golden/MAP.tsv`), `test-automate-dismissed.sh`, `test-pr-postmortem-gather.sh`.
- **`loomwright/scripts/dispatch-pr-review.sh`** — keep: `The push entry is EXACT: `git push origin HEAD:<head_ref>` is the one shape`; `NO raw `gh api` entry of any kind.`; both `claude` invocation sites (the `DRY_RUN_DISPATCH: %snohup %s -p` printf and the real launch) carry the same flags (`Both `claude` invocation sites`); env exported only via `export` in the wrapper and mirrored in the dry-run `ENV_PREFIX` (`ENV_PREFIX="LOOMWRIGHT_FIX_FLOOR=${FIX_FLOOR} "`). reuse: `build_allowed_tools()` for the one new entry; `DRAIN_SCRIPT_DIR` for the path. fired by: the `PostToolUse[Bash]` `gh pr create` backstop leaf `scripts/hook-dispatch-on-pr-create.sh` (`DISPATCHER="$SCRIPT_DIR/dispatch-pr-review.sh"`) and Supervisor step 5.5 — both reach the same holder generation. pinned by: `test-dispatch-pr-review.sh` §28 (`drain allowlist shape: no gh api / gh pr merge, gate-eval unreachable, exact push`) and §29 (`real stubbed launch args= carries the SAME pinned flags`), plus `test-hook-dispatch-on-pr-create.sh`, `test-hermetic-egress.sh`, `test-run-root.sh`, `test-guard-finalize-publish.sh`.
- **`loomwright/scripts/automate-helpers.sh`** — keep: `gate_eval()` body untouched (the sanctioned merge executor; CLAUDE.md single-executor invariant); only the ctx header comment `"termination_reason": "converged|bound_hit|sub_floor_converged|ci_untrusted",  # cond 1b` gains the four values (they always pair with `drain_result: ESCALATED`, so cond 1 parks them — no code change).
- **`loomwright/skills/review-heal/SKILL.md`, `escalation.md`, `agents/review-pr.md`, `commands/review-pr.md`** — keep: `Follow the skill as the authority; do not re-coin, rename, or redefine anything here.` (runner) — names coined once in the skill's `## Pinned Canonical Names`; env-var threading table (`| Env var (set by the dispatcher) | Runner forwards to inline `/review-pr` |`). pinned by: `test-loop-inventory.sh` (heading coverage + live `q:` anchors), `check-token-budget.sh`, `test-dispatch-pr-review.sh` drift guard.

## Closed enumerations touched

> Sibling grep at base `d834b5b`: `grep -rnF 'ci_untrusted' --exclude=CHANGELOG.md .` (tests excluded from the list below) → hits in 20+ files; the closed `termination_reason` lists among them (located with `grep -rnoE 'converged[^a-z_]{1,6}bound_hit'`) are:

- **`claimed`, `claim_unreadable`, `claim_lost`, `claim_holder_not_in_session`** (sibling: `ci_untrusted`) — must be named in:
  - `loomwright/docs/result-schemas/review-heal-result.md` — the YAML enum (`termination_reason: enum [converged, bound_hit, sub_floor_converged, ci_untrusted] | null`) and the field table (`enum `converged \| bound_hit \| sub_floor_converged \| ci_untrusted``) — extend (the authority).
  - `loomwright/agents/review-pr.md` — `(`converged | bound_hit | sub_floor_converged | ci_untrusted`)` — extend.
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md` — the review-heal loop row's `converged | bound_hit | sub_floor_converged` list — extend.
  - `loomwright/scripts/automate-helpers.sh` — ctx header comment `converged|bound_hit|sub_floor_converged|ci_untrusted` — extend (comment only).
  - `loomwright/skills/review-heal/SKILL.md` — `## Pinned Canonical Names` table (`| Untrusted-check terminal state | **`ci_untrusted`** (`termination_reason`)`) — add one row for the claim terminal states.
  - `loomwright/skills/review-heal/escalation.md` — the `other` row (`| rules gate, round ledger, `ci_untrusted` (keeps its `termination_reason`)`) — extend with the four claim sites.
  - `loomwright/scripts/test-review-heal-next-step.sh` — `REQUIRED_BRANCHES` — extend with `claimed claim_unreadable claim_lost claim_holder_not_in_session` (each then needs a golden case or a named leg; a golden case adds a `MAP.tsv` row).
  - `loomwright/docs/loop-inventory/review-heal.md`, `docs/rationale/*`, `docs/evidence/as*` — row/narrative mentions of single values — no change: not closed lists.
  - `loomwright/scripts/fixtures/review-heal-golden/MAP.tsv` — closed only against `REQUIRED_BRANCHES`; extend only if a golden case is added.
- **`claim` result field** (new closed set; at least `held_by_other`, `skipped_out_of_scope`, `skipped_gh_unavailable`, plus the in-scope values the implementer needs, e.g. `held`/`outer`/`lost`/`unreadable`/`holder_not_in_session`) — defined once in `review-heal-result.md`; `commands/review-pr.md`'s `## REVIEW_HEAL_RESULT` example and `skills/review-heal/SKILL.md`'s `### REVIEW_HEAL_RESULT block` list it only if they already list optional v2 fields field-by-field (pointer otherwise).
- **`claim` and `termination_reason` as sidecar keys** (sibling: `findings_clean`) — `loomwright/scripts/automate-trail.d/sidecar.sh` `RH_V2_ALLOWED` (add `claim`) and `RH_V1_ALLOWED` (add `claim`, `termination_reason` — the default loop's claim exits carry them) — extend, with a leg in `test-automate-trail.d/01-sidecar-trail-pr.sh`.
- **`pr-claim.sh scope` subcommand** — the USAGE block and the `case "$SUB" in` arm set of `pr-claim.sh` — extend.
- **Driver flags `--claim-holder`, `--claim-outer`** — the USAGE block of `review-heal-next-step.sh`, `review-heal-next-step.md`, `commands/review-pr.md` `## Parameters` — extend.
- **Detached allowlist** — `build_allowed_tools()` gains exactly one entry; `test-dispatch-pr-review.sh`'s exact-allowlist expectations — extend.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-review-heal-next-step.sh` — claimed leg | make the `start` step treat `pr-claim.sh take` exit 10 like exit 0 (proceed to `round`) in `review-heal-next-step.sh` |
| `test-review-heal-next-step.sh` — claim_unreadable leg | map `take` exit 12 to proceed instead of `claim_unreadable` in `review-heal-next-step.sh` |
| `test-review-heal-next-step.sh` — renew-before-fix / claim_lost leg | delete the `pr-claim.sh renew` call before the `fix worker` `rh_emit` in `rh_decide` |
| `test-review-heal-next-step.sh` — release-on-every-terminal-path leg | move the `release` call so it runs only when `decision` is READY |
| `test-review-heal-next-step.sh` — `--claim-outer` leg | drop the `--claim-outer` guard around the `release` call |
| `test-review-heal-next-step.sh` — session-check legs (unset, mismatch) | delete the `pr-claim.sh session-check` call in the `start` path |
| `test-review-heal-next-step.sh` — no-prefix/admit-rule leg | prepend `LOOMWRIGHT_CLAIM_HOLDER=<holder> ` to the `git push origin HEAD:` string in the `fix worker` push list |
| `test-review-heal-next-step.sh` — pre-push assert prompt-lint | delete the assert sentence from the fix-worker prompt in `skills/review-heal/SKILL.md` §"Step U4" |
| `test-review-heal-next-step.sh` — Part C five-call lint | delete the `renew-if-due` line from Step 2 of `skills/review-heal/SKILL.md` |
| `test-review-heal-next-step.sh` — golden leg G (out of scope) | make the driver call `pr-claim.sh take` without first checking its `skipped` answer, so an out-of-scope run emits an extra line |
| `test-dispatch-pr-review.sh` — holder env + `--claim-holder` leg | delete the `export LOOMWRIGHT_CLAIM_HOLDER` line in `dispatch-pr-review.sh`'s wrapper |
| `test-dispatch-pr-review.sh` — two-holders leg | replace the `<6 hex>` random part with a fixed string |
| `test-dispatch-pr-review.sh` — allowlist leg | widen the new entry to `Bash(bash <scripts>/adapters/orca/pr-claim.sh *)` |
| `test-pr-claim.sh` — reject vectors | re-add the `.<digits>Z` truncation (`sub("\\.[0-9]+Z\\z"; "Z")`) on the `lease_until` path |
| `test-pr-claim.sh` — calendar vectors (`2026-02-30`, `24:00:00`) | delete the round-trip comparison in `lease_epoch_strict` |
| `test-pr-claim.sh` — written-lease regex leg | make `iso_of` emit milliseconds (`todate | sub("Z$"; ".000Z")`) |
| `test-pr-claim.sh` — parity fixture `.123Z` case | keep the `.<digits>Z` truncation in `pr-claim.sh` while the fixture says `counts: false` (the `lease_cases` loop must go red) |
| `test-pr-claim.sh` — scope probe legs | make the `scope` arm print `in_scope` before the owner check |
| `test-review-heal-next-step.sh` — Part C prefix lint | prepend `LOOMWRIGHT_CLAIM_HOLDER=x ` to the push sentence in `skills/review-heal/SKILL.md` §"Step U4" |
| `test-review-heal-next-step.sh` — no-release-on-unheld-exits leg | make the `claimed` escalation path call `pr-claim.sh release` |
| `test-automate-trail.d/01-sidecar-trail-pr.sh` — `claim` key leg | delete `claim` from `RH_V2_ALLOWED` in `automate-trail.d/sidecar.sh` |

## Subtask Structure

| # | Title | Criteria | Est. Files | Skills | Status |
|---|-------|----------|-----------|--------|--------|
| 1 | Strict `lease_until` + `scope` probe in `pr-claim.sh`, vectors | D1, D2, D3 (vectors fixture + test legs), D4, V1 (test-pr-claim.sh part) | 5 | — | LAUNCHABLE |
| 2 | Drains take/renew/release the claim (driver, detached dispatch, default loop, schemas, sidecar keys, docs, live evidence) | B1–B9, C1, D3 (the orca-plugin-dev CLAIM.md vectors proposal line in the V2 evidence section), V1 (driver/dispatcher/sidecar suites, `--affected`, version bump), V2 | ~20 | review-heal | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/adapters/orca/fixtures/lease-until-vectors.json"}
  - {kind: "symbol", path: "loomwright/scripts/adapters/orca/pr-claim.sh", name: "lease_epoch_strict"}
  - {kind: "symbol", path: "loomwright/scripts/adapters/orca/test-pr-claim.sh", name: "lease-until-vectors.json"}
  - {kind: "symbol", path: "loomwright/scripts/adapters/orca/pr-claim.sh", name: "pr-claim.sh scope"}
requires: []
lanes:
  - "loomwright/scripts/adapters/orca/pr-claim.sh"
  - "loomwright/scripts/adapters/orca/test-pr-claim.sh"
  - "loomwright/scripts/adapters/orca/fixtures/**"
  - "changelog.d/pr-claim-strict-lease.md"
external_requires: []

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "claim_holder_not_in_session"}
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "--claim-outer"}
  - {kind: "symbol", path: "loomwright/scripts/test-review-heal-next-step.sh", name: "claim_holder_not_in_session"}
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "pr-claim.sh assert"}
  - {kind: "symbol", path: "loomwright/scripts/test-dispatch-pr-review.sh", name: "pr-claim.sh assert"}
  - {kind: "symbol", path: "loomwright/skills/review-heal/SKILL.md", name: "session-check"}
  - {kind: "symbol", path: "loomwright/skills/review-heal/escalation.md", name: "claim_lost"}
  - {kind: "symbol", path: "loomwright/agents/review-pr.md", name: "LOOMWRIGHT_CLAIM_HOLDER"}
  - {kind: "symbol", path: "loomwright/commands/review-pr.md", name: "--claim-holder"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/review-heal-result.md", name: "claim_holder_not_in_session"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/review-heal-next-step.md", name: "--claim-outer"}
  - {kind: "symbol", path: "loomwright/scripts/automate-trail.d/sidecar.sh", name: "\"claim\""}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/adapters/orca/pr-claim.sh", name: "pr-claim.sh scope"}
lanes:
  - "loomwright/scripts/automate-trail.d/sidecar.sh"
  - "loomwright/scripts/test-automate-trail.d/01-sidecar-trail-pr.sh"
  - "loomwright/scripts/review-heal-next-step.sh"
  - "loomwright/scripts/test-review-heal-next-step.sh"
  - "loomwright/scripts/fixtures/review-heal-golden/**"
  - "loomwright/scripts/dispatch-pr-review.sh"
  - "loomwright/scripts/test-dispatch-pr-review.sh"
  - "loomwright/scripts/automate-helpers.sh"
  - "loomwright/skills/review-heal/SKILL.md"
  - "loomwright/skills/review-heal/escalation.md"
  - "loomwright/commands/review-pr.md"
  - "loomwright/agents/review-pr.md"
  - "loomwright/docs/result-schemas/review-heal-result.md"
  - "loomwright/docs/result-schemas/review-heal-next-step.md"
  - "loomwright/docs/RESULT_SCHEMAS.md"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/loop-inventory/review-heal.md"
  - "docs/evidence/pr-claim-live.md"
  - "changelog.d/pr-claim-drains.md"
external_requires:
  - "a live studio-sandbox PR (vikashruhilgit) and an orca-bot marker on it, for V2"
  - "the claim-guard PreToolUse hook installed in the owner's user settings, for V2"
  - "claude CLI able to start sessions with and without LOOMWRIGHT_CLAIM_HOLDER in the env, for V2"
```

### Dependency Graph

```
Subtask 2 ──→ Subtask 1   (Subtask 2 calls `pr-claim.sh scope`, which Subtask 1 adds)
```

### Parallelism Analysis
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1 — `requires` the `scope` subcommand)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Base Branch:** main
- **Split reason:** context-bound — Subtask 2 alone edits ~20 files, four of them 1000+-line scripts/suites (driver 1281, its suite 1674, dispatcher 1048, its suite 1776) plus 13 golden cases; folding the `pr-claim.sh` lease/scope work (959-line suite, vectors) into the same worker would exceed one worker's working context. Part D/D4 is a self-contained unit inside `scripts/adapters/orca/` with its own suite
- **Release:** each subtask writes its own `changelog.d/` fragment; `bash scripts/check-version-bump.sh` passes on the integrated branch

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## Risk Assessment

| Risk | Impact | Source | Mitigation |
|------|--------|--------|------------|
| ~22 files incl. four 1000+-line scripts/suites | MEDIUM | Feasibility (Phase 2.5) | Split into 2 non-overlapping, dependency-ordered subtasks; claim calls are small `rh_claim_*` helpers called from existing arms, not a rewrite |
| V2 needs a live sandbox PR, a live `orca-bot` marker and the real `claim-guard` hook; it makes real GitHub writes on `studio-sandbox` (owner-approved in the requirement) | HIGH | Feasibility (Phase 2.5) | Worker runs V2 last, only on `studio-sandbox`; if any prerequisite is missing it reports V2 `unrun` with the reason instead of faking evidence — the `/automate` validation gate then parks the item |
| `docs/evidence/pr-claim-live.md` already carries story 01's `Verdict: PASS for Validation 2` — a whole-file reader would count it for story 02 even if V2 never ran | HIGH | Phase 3 analysis (fail-safe reader feeding a gate) | V2 requires its own section and its own Verdict line added in this PR's diff; Phase 4.5 must confirm the diff adds it, not just that the file contains it |
| Detached `--no-until-mergeable` default loop: Part C's model-run `holder`/`session-check`/`take`/`renew-if-due`/`release` calls are not on the detached allowlist (B9 allows only `assert`), so under `dontAsk` they are denied | MEDIUM | Phase 3 analysis (requirement B9 vs C1) | Part C prose treats a denied/failed claim call as `unreadable` ⇒ `ESCALATED` `claim_unreadable` (fail CLOSED, never an unclaimed drain); the detached default (until-mergeable ON) is unaffected because the driver runs those calls as subprocesses. Flag to the owner in the PR body; widening the allowlist is a later owner decision |
| A `claim-guard`-invisible script comment on a PR another holder claims | MEDIUM | Phase 3 analysis | B1/C1: the `claimed`, `claim_unreadable`, `claim_holder_not_in_session` and `claim_lost` exits post no PR comment (desktop/webhook notification only) |
| Golden fixtures (13 cases) change by one line each — a careless regen could hide a real diff | MEDIUM | Phase 3 analysis | B6: the worker diffs every regenerated expected file against base and the only allowed difference is the `claim: skipped_out_of_scope` line (and its occurrence inside `expected.out`'s embedded block) |
| Prompt token budgets nearly full (`review-heal` 173, `commands/review-pr` 87 tokens headroom) | LOW | Phase 3 analysis | Raise the budget entries to measured + ~10% with the ARCHITECTURE_CONTRACTS mirror rows; keep the prose to the five calls + one assert sentence |
| Lease shorter than a fix worker (30–44 min observed vs 60 min lease) | LOW | Source requirement | B3 full renew right before the spawn; B4 pre-push assert turns an overrun into `claim_lost`, never an unclaimed push |
| Stricter `lease_until` diverges further from `claim.ts`'s `Date.parse` until loomwright-orca#14 ships everywhere | LOW | Source requirement (Part D) | Matches loomwright-orca#14 `4fc7093`; the vector list is proposed to `orca-plugin-dev` |

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-29-pr-claim-02-drains.md
```

## Plan Review: PASS (attempt 3/3)
- requirement_fit: fulfils
- deferred (LOW, Subtask Structure): D3's proposal line is Subtask 2's work — resolved at save by the owner's LP-SAVE-NOTE note: D3's proposal line now sits in Subtask 2's Criteria cell, Subtask 1's narrowed to the vectors fixture + test legs (criteria-column wording only; lanes, contracts and plan unchanged).

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-11-29T14:20:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1036
- **Branch:** feature/pr-claim-02-drains
- **Files changed:** 81
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal reason:** needs_human
- **Heal iterations:** 1
- **Heal remaining issues:** 4
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Both subtasks landed: the strict lease_until reader, the pr-claim.sh scope probe and its vectors (fd9f33f), and drains that take, renew, assert and release the PR claim in the driver, the detached dispatch and the default loop (3f60105..14f50f5). Heal round 1 returned NEEDS_HUMAN. Fix 1f47ae1 corrected the stale-holder leak into a new --start drain run and the required ci leg L (the vendor CLI was named outside adapters/; a new vendor-neutral adapters/pr-claim.sh shim now fronts it). Round 2 confirmed both fixes hold. The run escalated on 3 owner decisions: the detached default loop's claim calls are denied under dontAsk; V2 is unrun because there is no studio-sandbox PR or orca-bot marker; the shim path differs from B4/B9's literal path. Required ci on 1f47ae1 is still red: test-no-pipefail-grep-q.sh is real (the claim-child-env leg pipes awk into grep -q), and test-session-resume.sh (z9) looks like a runner flake because pid 999999 was alive. That CI fix is left for the owned drain. auto_review false under /automate, so no detached drain was dispatched.

## Not verified
- **Running loomwright-orca claim.ts / claim-guard against the strict lease form on a live PR** — no live Orca run in this subtask; Subtask 2's V2 would cover it (subtask 1)
- **V2 live drains on studio-sandbox** — no open studio-sandbox PR and no live orca-bot marker on 2026-11-29; the evidence section records V2 unrun with no verdict (subtask 2)
- **Model-run claim calls in the detached --no-until-mergeable default loop under dontAsk** — only pr-claim.sh assert is allowlisted, so the others are denied and read as claim_unreadable; never run live (subtask 2)
- **/automate's owned drain passing --claim-outer --claim-holder** — the caller wiring is story 03; only the driver flag is tested (subtask 2)
