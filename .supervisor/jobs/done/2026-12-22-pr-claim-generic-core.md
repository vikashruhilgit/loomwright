# Supervisor Job: The PR claim is Loomwright's own — core code, owner-set scope and trusted bots, an on-park hook

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L11
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/generic-claim-budget/2026-12-04-082908-the-pr-claim-is-loomwrights-own.md
- **Base commit:** 4667715979069921afbce34e264f2aa611655dcc

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq + gh, the helper's existing stack; no new tool |
| 2 | Dependency Availability | GO | nothing new; the hook is any executable the owner names |
| 3 | Architecture Fit | CAUTION | Part D's grep test bans `LOOMWRIGHT_ORCA_CHECKOUT` and the claim-guard settings entry everywhere in `loomwright/`, but the usage-budget adapter (`adapters/orca/usage-budget.sh`, `orca-lib.sh`, `test-usage-budget.sh`) still reads them through `pr-claim.sh seams`, and the budget is a non-goal here (the backlog's item 2 removes it). The `guard` subcommand also reads that settings entry, so it must leave core |
| 4 | Scope vs Supervisor Capability | CAUTION | about 39 files (30 modify, 9 create) — past one worker's context; split `context-bound` into 3 subtasks |
| 5 | Hard Blockers | GO | none; `## Validation` step 2 needs a Loomwright Studio run the owner holds the credentials for (Risk Assessment) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Move the PR claim helper into core at `loomwright/scripts/pr-claim.sh` with Loomwright's own spec, make its scope opt-in (`LOOMWRIGHT_CLAIM_OWNERS`), let the owner trust exact bot logins (`LOOMWRIGHT_CLAIM_TRUSTED_BOTS`), and replace the built-in vendor park handover with an off-by-default on-park hook (`LOOMWRIGHT_CLAIM_ON_PARK`).

**Problem Statement:**
The owner running Loomwright alone, under Loomwright Studio or beside other agents needs the PR claim to be a Loomwright feature with settings they control, because today it is a copy of one tool's protocol.
Currently, `scripts/adapters/pr-claim.sh` `exec`s `adapters/orca/pr-claim.sh`, whose rules live in another repo's `docs/CLAIM.md`; only OWNER/MEMBER/COLLABORATOR markers count, so a GitHub App (always `CONTRIBUTOR`) can never hold the claim; scope defaults to `vikashruhilgit`; and `release --parked` runs another tool's `claim-step.js` and CLI. This causes every Loomwright Studio run to park `claim_unreadable` at the take (studio-sandbox PR #59, run `2026-12-03-230008-studio-tickets`).
Success looks like: a Studio run with `LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit` and `LOOMWRIGHT_CLAIM_TRUSTED_BOTS=loomwright-studio-b92b3c[bot]` takes the claim (`taken …`) and its drain starts; a repo with no owners set skips the claim with no GitHub call; no file in `loomwright/` outside the budget adapter names the other tool's park settings.

**Interpretations fixed by this brief (each grounded in the requirement or its backlog):**
- **Shim kept.** `scripts/adapters/pr-claim.sh` stays as a one-line `exec` of `../pr-claim.sh` (Part A's first option); the callers Part E names move to the core path. The PR body states this.
- **`guard` and the park `seams` leave core.** `guard` reads the `# loomwright-claim-guard` settings entry and the vendor's pane variables, which Part D bans; with it gone the `/review-pr` driver's no-holder path always generates a per-run holder (today's `guard=absent` branch). `seams` printed the park's vendor setting names; the park no longer has any. `probe-url`, `holder`, `session-check` and `scope` stay, unchanged.
- **The budget adapter keeps its names until item 2.** `adapters/orca/pr-claim.sh` shrinks to a `seams`-only script that prints the same six lines byte for byte, so `adapters/orca/usage-budget.sh` runs unchanged (the backlog: "item 2 drops the shared seams item 1 changes"). Its suite `adapters/orca/test-usage-budget.sh` changes only where it exercised the claim itself (legs L and P, the one-copy check, the LONE2 layout — see its Touched-file invariants entry); every budget leg stays byte-identical, so the budget non-goal holds. Part D's grep leg scans `loomwright/` only and allows exactly the budget adapter's files — `loomwright/scripts/adapters/orca/pr-claim.sh`, `…/orca-lib.sh`, `…/usage-budget.sh`, `…/test-usage-budget.sh` — by name, each with the reason "the usage budget adapter, removed by `2026-12-04-082908-the-usage-budget-answers-from-an-owner-set-command.md`", plus `loomwright/docs/SPIKES/` (docs history). Root `CHANGELOG.md`, `changelog.d/` and `docs/evidence/` are outside the scanned root.
- **"Every subcommand" in Part B** means every subcommand that takes a `<pr_url>` (`scope`, `take`, `renew`, `renew-if-due`, `assert`, `release`); `holder`, `session-check` and `probe-url` take no repo and are unchanged (Part A lists their outputs as unchanged).
- **Hook took over ⇒ Loomwright deletes nothing.** On a hook `ok: true`, Loomwright makes no release call (the hook owns every marker on the PR, Loomwright's included) and only adds `loomwright:parked`.

## Design decisions
- decision: where the watchdog helpers (`run_watched`, `kill_tree`, `descendants`, `one_line`, `first_line`) live once the claim is core
  chosen: a new core sourced library `loomwright/scripts/run-watched-lib.sh`, moved verbatim out of `adapters/orca/orca-lib.sh`, which then sources it (one copy)
  rejected: core `pr-claim.sh` sourcing `adapters/orca/orca-lib.sh` — names the vendor directory from core (fails `test-adapter-core-cleanliness.sh` leg L; blast radius no)
  rejected: a third private copy inside `pr-claim.sh` — `prove-rule-check.sh` and `run-pin-mutations.sh` already each define `kill_tree`/`descendants`; §"Module layout" forbids a third copy (reversibility no)
  evidence: `grep -n -E '^(descendants|kill_tree)\(\)' loomwright/scripts/*.sh` → `prove-rule-check.sh` (both), `run-pin-mutations.sh` (both), `run-self-tests.sh` (`descendants`); `orca-lib.sh` header: "the one copy of … the CLI watchdog"; sibling libs `wait-lib.sh`, `push-log-lib.sh` show the `*-lib.sh` sourced-library convention
  revisit when: `prove-rule-check.sh` / `run-pin-mutations.sh` / `run-self-tests.sh` are next touched — they can source the same lib (not swept here: out of scope)
  status: confirmed
- decision: how the park hands the PR to another tool
  chosen: an owner-named executable in `LOOMWRIGHT_CLAIM_ON_PARK`, run once under the existing watchdog with `repo`/`pr`/`holder`/`head`/`reason` as `KEY=VALUE` env words, nothing on stdin or argv; only exit 0 with one JSON object whose top-level `ok` is boolean `true` is a takeover (the exact `claim_step_ok` test the park already uses)
  rejected: keep the built-in `claim-step.js` handover + CLI send as the default — runs another tool's script from its checkout, the coupling this set removes (backlog "Considered and not queued"; fits stack no)
  rejected: a repo-file setting naming the hook — a requirement non-goal ("The settings stay env")
  evidence: requirement Part D; `adapters/orca/pr-claim.sh` `claim_step_ok()` ("0 only for exit 0 and exactly one JSON object whose top-level ok is the boolean true")
  revisit when: a second park consumer needs more fields than the five env words
  status: confirmed
- decision: keep or remove the old entry `scripts/adapters/pr-claim.sh`
  chosen: keep it as a one-line `exec` of `../pr-claim.sh`; move the Part E callers to the core path
  rejected: remove it — every caller, including tests and docs outside Touches (`test-automate-lanes.d/06-phase-sessions.sh`, `docs/evidence/*`, `docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md`), would have to move in the same change (blast radius partial)
  evidence: `git grep -c 'adapters/pr-claim\.sh'` → 18 files incl. 3 evidence/spike docs that are history
  revisit when: nothing names the old path but the shim's own test
  status: confirmed

## Acceptance Criteria

**Part A — the claim lives in core, and Loomwright owns its spec**
- [ ] A1. Given the change, when `loomwright/scripts/pr-claim.sh` is run, then it is the claim helper (moved with `git mv` from `adapters/orca/pr-claim.sh`); its subcommands `scope`, `holder`, `session-check`, `take`, `renew`, `renew-if-due`, `assert`, `release`, their output lines and exit codes 0, 2, 10, 11, 12, 13 are unchanged, and `probe-url` is unchanged; `guard` and `seams` are gone from it (a call answers the existing `unknown subcommand` usage error, exit 2).
- [ ] A2. Given `scripts/adapters/pr-claim.sh`, when it is read, then it is a one-line `exec bash "<its dir>/../pr-claim.sh" "$@"` (header names the core path, no vendor), and the PR body's `## Evidence` links `docs/evidence/pr-claim-trusted-bot-live.md`, which states "the old path is kept as a one-line exec".
- [ ] A3. Given a marker `<!-- loomwright-claim v1 holder=<id> kind=<kind> lease_until=<YYYY-MM-DDTHH:MM:SSZ> -->` with kind `loomwright` or `orca-bot`, when the moved suite runs, then the reader counts it exactly as before: the moved fixtures `loomwright/scripts/fixtures/pr-claim/pr-claim-contract-v1.json` and `…/lease-until-vectors.json` keep every vector's holder, kind, `lease_until`, expected-count and `divergence` fields byte-identical, and `marker_template` too; only `note`/`contract`/`reference`/`comment_line2_template` prose may change — the `contract`/`reference` provenance strings re-pointed at `loomwright/docs/PR_CLAIM.md`, `comment_line2_template`'s `Contract:` link re-pointed to match A4, and any `note` text naming another repo (e.g. `loomwright-orca#14`) reworded — and legs A17, D1–D3 pass.
- [ ] A4. Given `loomwright/docs/PR_CLAIM.md` (new), when read, then it is the claim's spec: marker format, who counts (association + trusted bots), liveness, the holder rule, the operations, every setting (`LOOMWRIGHT_CLAIM_OWNERS`, `LOOMWRIGHT_CLAIM_TRUSTED_BOTS`, `LOOMWRIGHT_CLAIM_ON_PARK`, `LOOMWRIGHT_CLAIM_HOLDER`, `LOOMWRIGHT_CLAIM_LEASE_MIN`, `LOOMWRIGHT_CLAIM_WATCHDOG_S`) and the park with its closed reason list; `pr-claim.sh`'s header, the claim comment's `Contract:` link and `docs/result-schemas/automate-run.md` "The PR claim" point at it, and `grep -rn 'loomwright-orca' loomwright/ --exclude-dir=SPIKES` finds no line calling another repo's document the authority outside the budget adapter's four files.

**Part B — scope is opt-in, set by the owner**
- [ ] B1. Given `LOOMWRIGHT_CLAIM_OWNERS` unset, or set to the empty string, when any `<pr_url>` subcommand runs on `https://github.com/vikashruhilgit/<r>/pull/<n>`, then it prints `skipped reason=out_of_scope`, the stub-gh log is empty, and it exits 0; `DEFAULT_OWNERS` no longer exists in the file.
- [ ] B2. Given `LOOMWRIGHT_CLAIM_OWNERS=a,b`, when the PR's owner is `a` or `b` (any case), then it is in scope and behaves as today; when the owner is `c`, then `skipped reason=out_of_scope`, no call. Test legs: unset, empty, a match, no match.

**Part C — the owner can trust exact bot logins**
- [ ] C1. Given `LOOMWRIGHT_CLAIM_TRUSTED_BOTS` (comma-separated exact logins, each ending `[bot]`), when the reader reads a marker, then it counts when `author_association` is OWNER/MEMBER/COLLABORATOR, or when `user.login` equals one listed login exactly (case-sensitive) AND `user.type` is `Bot`; unset or empty ⇒ only the three associations count, as today.
- [ ] C2. Given a listed login whose comment has `user.type` `User`, or a login that only contains a listed one as a prefix or suffix, when read, then it never counts; given an entry not ending `[bot]`, then it is ignored with exactly one stderr line `pr-claim: trusted_bot_invalid value=<v>`.
- [ ] C3. Test legs: a `CONTRIBUTOR` bot marker counts when listed and not when unlisted; the same marker from a `User`-typed account does not count; a lookalike login does not count; a `take` whose created comment is authored by a listed bot (stub gh writes `user: {login, type: "Bot"}`, association `CONTRIBUTOR`) reads back as the holder and prints `taken …`, exit 0.

**Part D — the park handover is a hook, off by default**
- [ ] D1. Given `LOOMWRIGHT_CLAIM_ON_PARK` unset or empty, when `release --parked` runs, then it does the plain release (every marker of this holder deleted), then adds `loomwright:parked`, then prints `released parked=added|failed handover=skipped reason=no_hook` and exits 0, with no `node` call, no other tool's CLI, no settings-file read and no head read.
- [ ] D2. Given `LOOMWRIGHT_CLAIM_ON_PARK` naming an executable, when the park runs, then it reads the head once (`gh pr view … --json headRefOid`, 40 lowercase hex), runs the hook once under the watchdog (`run_watched`, `LOOMWRIGHT_CLAIM_WATCHDOG_S`, default 20) as `env repo=<o/r> pr=<n> holder=<h> head=<sha> reason=<one line ≤200> <hook>` with stdin `/dev/null` and no argv; only exit 0 with one JSON object whose top-level `ok` is boolean `true` is a takeover ⇒ the label is added, no marker is deleted, line `released parked=added|failed handover=done`. Anything else falls back to release then label with `handover=refused reason=<hook_failed|hook_not_ok|hook_no_answer|timeout>` (the hook ran) or `handover=skipped reason=<hook_not_executable|head_unreadable>` (it did not); every path exits 0, and every non-`done` park writes one `pr-claim: park handover=<h> reason=<r> pr=<o/r>#<n>` stderr line.
- [ ] D3. Given the change, when the Part D grep leg in `loomwright/scripts/test-pr-claim.sh` scans every tracked file under `loomwright/`, then no file reads `LOOMWRIGHT_ORCA_CHECKOUT`, `LOOMWRIGHT_ORCA_MERGE_BOT`, `LOOMWRIGHT_ORCA_DEV_BOT`, `LOOMWRIGHT_ORCA_PARK_HANDOFF`, `ORCA_CLI_COMMAND` or `loomwright-claim-guard`, or runs `claim-step.js` / `orchestration send`, except the named allow-list in `## Task` (budget adapter files, `docs/SPIKES/`); the leg fails on any other hit and carries a control that a planted hit turns it red.
- [ ] D4. Test legs, each asserting the label/marker order from one shared stub log: no hook; hook `{"ok": true}`; hook `{"ok":false}` exit 1; hook `{"ok":"true"}`; hook with no output; hook past the watchdog (no child left behind, proven by a marker file the hook's sleeping child would write after the kill); head read fails.

**Part E — callers and gates**
- [ ] E1. Given the callers `review-heal-next-step.sh`, `dispatch-pr-review.sh` (its drain allowlist), `automate-next-step.sh`, `automate-lanes.d/launch.sh`, `skills/review-heal/SKILL.md` and `skills/automate-loop/per-item-loop.md`, when read, then each names `scripts/pr-claim.sh` (never `adapters/pr-claim.sh`), and the new settings reach children by plain env inheritance only — no `LOOMWRIGHT_CLAIM_*=` command prefix in any prompt or printed instruction (the moved A15 prompt-lint leg passes).
- [ ] E2. Given no holder at all in a `/review-pr` drain (no `--claim-holder`, no `LOOMWRIGHT_CLAIM_HOLDER`), when the driver's claim prelude runs, then it generates a per-run holder (`holder --run-id review-<pr#>-<6 hex>`, `claim_holder_source: generated`) with no `guard` call; an invalid flag or env holder still stops `claim_holder_not_in_session`.
- [ ] E3. Given a `/automate` gate-eval PARK, when the driver reads the new park line, then `## Progress` reads `claim handed over by the on-park hook (handover: done, parked label: <p>)` on `handover=done`, else `claim released (handover: <h>, parked label: <p>, <reason>)`, and the advisory `pr_claim_handoff` log record keeps its key set with `handoff: "none"`.
- [ ] E4. Given the change, when `bash scripts/check-vendor-coupling.sh` runs, then it passes with `scripts/pr-claim.sh` counted as core (the `loomwright/scripts/*` glob); every allowance removed for a moved/deleted path, and every allowance lowered because a token left a file, carries its reason in `allowance_reasons` / `policy_reasons`.
- [ ] E5. Given the change, when `bash loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` runs, then leg L passes with `scripts/pr-claim.sh`, `scripts/test-pr-claim.sh` and both `scripts/fixtures/pr-claim/*.json` in core, the v1 marker kind `orca-bot` accepted beside `orca-derived|orca-03` as a known non-CLI token, and L3's mutation control still goes red.
- [ ] E6. Given the change, when `bash scripts/check-version-bump.sh` runs, then it passes; the change carries `changelog.d/pr-claim-generic-core.md` with `<!-- bump: major -->` naming both breaking changes (default scope gone; built-in handover gone) and never hand-edits the version files.

**Validation (requirement `## Validation`)**
- [ ] V1. Given the change, when `bash loomwright/scripts/test-pr-claim.sh`, `bash loomwright/scripts/test-run-watched-lib.sh`, `bash loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh`, `bash loomwright/scripts/adapters/orca/test-usage-budget.sh`, `bash scripts/check-vendor-coupling.sh` and `bash scripts/ci-local.sh --affected` run, then all are green.
- [ ] V2. Given a Loomwright Studio run with `LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit` and `LOOMWRIGHT_CLAIM_TRUSTED_BOTS=loomwright-studio-b92b3c[bot]` on a studio-sandbox PR, then a committed evidence file `docs/evidence/pr-claim-trusted-bot-live.md` contains the exact commands, the run's `taken …` line AND proof the drain started after it (the run file's `## Current` `owned_drain_started` line, or the drain's first `## Progress` line), and — only when both are present in the fenced output — the column-0 line `Verdict: PASS for 2026-12-04-082908-the-pr-claim-is-loomwrights-own Validation 2` above the fenced output; when the worker cannot act as the Studio App, the file says so with the commands to run and carries no `Verdict:` line, and the PR body links it.

## Scope widening
- docs/evidence/pr-claim-trusted-bot-live.md
- loomwright/commands/review-pr.md
- loomwright/docs/HOOKS.md
- loomwright/docs/PR_CLAIM.md
- loomwright/docs/prompt-token-budgets.json
- loomwright/docs/result-schemas/review-heal-next-step.md
- loomwright/docs/result-schemas/review-heal-result.md
- loomwright/scripts/adapters/orca/test-usage-budget.sh
- loomwright/scripts/fixtures/pr-claim/**
- loomwright/scripts/fixtures/pr-claim/lease-until-vectors.json
- loomwright/scripts/fixtures/pr-claim/pr-claim-contract-v1.json
- loomwright/scripts/net-transient.sh
- loomwright/scripts/run-watched-lib.sh
- loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh
- loomwright/scripts/test-automate-lanes.sh
- loomwright/scripts/test-dispatch-pr-review.sh
- loomwright/scripts/test-net-transient.sh
- loomwright/scripts/test-pr-claim.sh
- loomwright/scripts/test-review-heal-next-step.d/11-claim.sh
- loomwright/scripts/test-run-watched-lib.sh
- loomwright/skills/automate-loop/lanes.md
- loomwright/skills/automate-loop/modes-and-merge-gate.md
- accepted: LP-SCOPE 2026-12-22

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
| core claim (#1) | `loomwright/scripts/adapters/pr-claim.sh` (7); `loomwright/scripts/adapters/orca/pr-claim.sh` (971 — rewritten to a `seams`-only stub for the budget adapter after the `git mv`); `loomwright/scripts/adapters/orca/orca-lib.sh` (110 — sources the new lib, keeps `resolve_checkout`); `loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` (125); `loomwright/scripts/adapters/orca/test-usage-budget.sh` (414 — only its claim-facing legs, in place: the budget adapter's one suite); `loomwright/scripts/test-net-transient.sh` (126 — its claim-adapter glob → the core file); `loomwright/scripts/net-transient.sh` (65 — header "Callers:" line only); `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1072 — only the usage-budget paragraph's `LOOMWRIGHT_ORCA_CHECKOUT` spelling and its "shares … with `pr-claim.sh`" sentence, in place); `loomwright/docs/vendor-coupling-manifest.json` (901 — the single authority for allowances) | `loomwright/scripts/pr-claim.sh` (git mv; 971 at base — new scope, trusted-bot and hook code appended here: the single implementation of the claim, and the park shrinks by the removed vendor handover); `loomwright/scripts/test-pr-claim.sh` (git mv of `adapters/orca/test-pr-claim.sh`, 1288 — B legs replaced by the hook legs: the claim's one suite); `loomwright/scripts/fixtures/pr-claim/pr-claim-contract-v1.json`, `loomwright/scripts/fixtures/pr-claim/lease-until-vectors.json` (git mv); `loomwright/scripts/run-watched-lib.sh` (extract `run_watched`/`kill_tree`/`descendants`/`one_line`/`first_line` from `orca-lib.sh`); `loomwright/scripts/test-run-watched-lib.sh`; `loomwright/docs/PR_CLAIM.md`; `changelog.d/pr-claim-generic-core.md`; `docs/evidence/pr-claim-trusted-bot-live.md` | HIGH |
| review-heal callers (#2) | `loomwright/scripts/review-heal-next-step.sh` (1737 — path + guard branch removal in place: the driver's one claim prelude); `loomwright/scripts/dispatch-pr-review.sh` (1171 — allowlist path in place); `loomwright/scripts/test-review-heal-next-step.sh` (399); `loomwright/scripts/test-review-heal-next-step.d/11-claim.sh` (380); `loomwright/scripts/test-dispatch-pr-review.sh` (2308 — test 49 path pins in place); `loomwright/skills/review-heal/SKILL.md` (612 — path/guard prose in place); `loomwright/docs/HOOKS.md` (160 — the allowlist sentence, in place); `loomwright/docs/result-schemas/review-heal-next-step.md` (115); `loomwright/docs/result-schemas/review-heal-result.md` (141); `loomwright/commands/review-pr.md` (91 — the `--claim-holder` row's `pr-claim.sh guard` clause); `loomwright/docs/vendor-coupling-manifest.json` (901 — only if a count drops, with its reason); `loomwright/docs/prompt-token-budgets.json` (only if a skill or command budget must move, with its `ARCHITECTURE_CONTRACTS.md` mirror row; the edits are expected to shrink both) | — | HIGH |
| automate callers (#3) | `loomwright/scripts/automate-next-step.sh` (6736 — path + park-line parse in place: the driver's one claim block); `loomwright/scripts/automate-lanes.d/launch.sh` (608 — path + comment in place); `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` (589 — G2–G6 legs rewritten in place: the driver's claim suite); `loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh` (547 — the AN24 seams fixture and AN30/AN31 park legs → the hook settings, named directly since they are core, in place: the lanes' claim legs); `loomwright/scripts/test-automate-lanes.sh` (394 — the stub's `STUB_ENV_NAMES` comment that says the names come from `pr-claim.sh seams`); `loomwright/skills/automate-loop/per-item-loop.md` (148); `loomwright/skills/automate-loop/lanes.md` (160 — "hands its PR to the merge bot" → the hook); `loomwright/skills/automate-loop/modes-and-merge-gate.md` (84 — same); `loomwright/docs/prompt-token-budgets.json` (only if the automate-loop skill budget must move, with its `ARCHITECTURE_CONTRACTS.md` mirror row); `loomwright/docs/result-schemas/automate-run.md` (223); `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1072 — the adapters paragraph in place) | — | HIGH |

Deletes (by the `git mv`s of #1): `loomwright/scripts/adapters/orca/test-pr-claim.sh`, `loomwright/scripts/adapters/orca/fixtures/`.

> **Validator-owned surfaces:** `scripts/check-vendor-coupling.sh` (manifest allowances; a stale path is an ERROR — "allowance declared for a path that does not exist"), `loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` (leg L scans every non-doc file outside `adapters/` for `orca`), `scripts/check-doc-currency.sh`, `scripts/check-token-budget.sh` (the two skill files), `scripts/check-prompt-history-refs.sh` (skill edits must not add history references), `loomwright/scripts/test-citation-drift.sh` (no bare `file:N` in committed prose), `scripts/check-test-hermetic.sh` (the moved and new `test-*.sh` source `hermetic-test-env.sh`).

**Total estimated files:** 30 modify + 9 create

## Touched-file invariants

> Grounded at base `4667715979069921afbce34e264f2aa611655dcc`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/pr-claim.sh`** (moved from `adapters/orca/pr-claim.sh`) — keep: scope before any call, `if ! in_scope; then printf 'skipped reason=out_of_scope\n'; exit 0; fi`; the strict lease reader `def lease_epoch_strict:`; `release` fail-SAFE (`usage_fail` / `unreadable` exit 0 under `release`); POST never retried (`[ "$m" != POST ]`); the holder rule `case "$v" in` / `loomwright@*) ;;`; reuse: the park's takeover test `jq -se 'length == 1 and (.[0] | type == "object") and .[0].ok == true'` for the hook answer, `run_watched` for the hook, `one_line` for `reason`; fix the relative lib paths after the move — `NET_LIB="${BASH_SOURCE[0]%/*}/../../net-transient.sh"` becomes the sibling `net-transient.sh`, and `ORCA_LIB=` is replaced by sourcing `run-watched-lib.sh`; mirror: the driver's park-line parser in `automate-next-step.sh` (`ho="$(printf '%s' "$l" | sed -n 's/.* handover=\([^ ]*\).*/\1/p')"`); pinned by: `test-pr-claim.sh` (`SUT="$HERE/pr-claim.sh"`).
- **`loomwright/scripts/adapters/pr-claim.sh`** — keep: `exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/` form (args, stdout, stderr, exit untouched); only the target changes to `../pr-claim.sh`.
- **`loomwright/scripts/adapters/orca/pr-claim.sh`** (seams-only after the move) — keep byte-identical `seams` output: `printf 'env_cli=%s\nenv_checkout=%s\nenv_dev_bot=%s\nenv_merge_bot=%s\nclaim_step_rel=%s\nguard_marker=%s\n'`; fired by: `adapters/orca/usage-budget.sh` `load_pr_seams() { PR_SEAMS="$(bash "$PR_CLAIM" seams 2>/dev/null)"` and `test-usage-budget.sh` (`PSEAMS="$(bash "$PRC" seams)"`), both unchanged.
- **`loomwright/scripts/adapters/orca/orca-lib.sh`** — keep: `resolve_checkout() {` and its outputs `CHECKOUT=""; CHECKOUT_SRC=none`; "Sourcing defines functions … runs nothing"; reuse: source `run-watched-lib.sh` (located relative to itself, `${BASH_SOURCE[0]%/*}`, the way `pr-claim.sh` located it) instead of its own `run_watched() {` copy, and fail like a missing lib when it cannot (so `usage-budget.sh`'s `no_cli: orca-lib.sh did not load` path still holds); pinned by: `test-usage-budget.sh`.
- **`loomwright/scripts/adapters/orca/test-usage-budget.sh`** — keep: every budget leg (S, E, fit/estimate/plan/record) byte-identical; `PSEAMS="$(bash "$PRC" seams)"` still reads the stub's six lines; change only: leg L (`echo "== L: pr-claim.sh finds its orca-lib.sh =="`) becomes "the seams stub runs by a bare name from its own directory" (its `release`/`take` lone-copy checks leave with the claim); leg P (`echo "== P: pr-claim.sh and the adapter resolve the same checkout =="`) is removed (the park no longer resolves a checkout — the adapter's own checkout legs stay); the one-copy check (`for fn in resolve_checkout run_watched kill_tree descendants one_line first_line; do`) becomes exactly: under `loomwright/scripts/adapters`, only `orca-lib.sh` defines any of the six, and it defines only `resolve_checkout`; across `loomwright/scripts`, `run_watched` is defined only in `loomwright/scripts/run-watched-lib.sh` (other core files keep their own `kill_tree`/`descendants`/`one_line`/`first_line`, out of scope); `orca-lib.sh` sources `run-watched-lib.sh`; `usage-budget.sh` sources `orca-lib.sh`; LONE2 (`LONE2="$T/lone2"; mkdir -p "$LONE2"; cp "$SUT" "$HERE/orca-lib.sh" "$LONE2/"`) copies into the same relative layout so the lib resolves, keeping its expected `no_cli: pr-claim.sh seams unreadable` line.
- **`loomwright/scripts/test-net-transient.sh`** — keep: "no script outside net-transient.sh names the pattern" scan over `"$HERE"/*.sh "$HERE"/adapters/*/*.sh …`; the retry-decision check; change only the claim glob `set -- "$HERE"/adapters/*/pr-claim.sh` (and the `"$HERE/adapters/"*/pr-claim.sh` in the `net_gh_method` check) to the core `"$HERE/pr-claim.sh"` — the seams stub makes no gh call and must not be required to source the lib; pinned by: itself.
- **`loomwright/scripts/net-transient.sh`** — keep its functions byte-identical; only the header's `Callers: the claim adapter pr-claim.sh` names the core helper.
- **`loomwright/docs/ARCHITECTURE_CONTRACTS.md`** (#1's edit) — keep the usage-budget paragraph's meaning; name the checkout setting only as `pr-claim.sh seams`' `env_checkout` (never spelled out, so Part D's grep leg stays green) and drop "shares the checkout resolver and the CLI watchdog with `pr-claim.sh`" (the claim now shares only `run-watched-lib.sh`, through `orca-lib.sh`). #2 may add a `Prompt Token Budgets` mirror row; #3 rewrites the adapters paragraph (`The same directory also holds \`pr-claim.sh\``).
- **`loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh`** — keep: enumeration by `git … ls-files -z --cached --others --exclude-standard`; L3 mutation control `assert_eq "L3: planting`; extend only the known-collision regex `known="$(grep -oE 'orca-derived|orca-03' "$f"` with `orca-bot`.
- **`loomwright/docs/vendor-coupling-manifest.json`** — keep: allowances are measured (`--print-allowances`), never hand-typed; a raise needs a new `allowance_reasons` entry; remove the stale `"loomwright/scripts/adapters/orca/pr-claim.sh": 3` / `"loomwright/scripts/adapters/orca/test-pr-claim.sh": 6` rows and their reasons with the move (the gate errors on a path that does not exist).
- **`loomwright/scripts/review-heal-next-step.sh`** — keep: fail-CLOSED claim prelude (`never an unclaimed drain`); `st_set claim_holder_source generated`; the closed `claim` values; change `RH_CLAIM_SCRIPT="$HERE/adapters/pr-claim.sh"` to the core path and delete only the `rh_claim_call guard --root "$ROOT"` branch; test seam `RH_CLAIM_CMD` unchanged; pinned by: `test-review-heal-next-step.d/11-claim.sh` (`K_GUARD_MARKER=`, the push-list `assert` pin).
- **`loomwright/scripts/dispatch-pr-review.sh`** — keep: exactly seven subcommands `for s in assert scope holder session-check take renew-if-due release; do`, each anchored to the plugin's absolute path; change `Bash(bash ${DRAIN_SCRIPT_DIR}/adapters/pr-claim.sh ${s} *)` and the `holder --run-id` call to the core path; pinned by: `test-dispatch-pr-review.sh` test 49 (`grep -qxF "Bash(bash $HERE/adapters/pr-claim.sh $c49 *)"`).
- **`loomwright/scripts/automate-next-step.sh`** — keep: every claim call runs as a CHILD with `LOOMWRIGHT_CLAIM_HOLDER` in its env, never a prefix; `NS_CLAIM_FIX` held in a variable (prompt-lint); change `NS_CLAIM_SH="$HERE/adapters/pr-claim.sh"`, the `pre="claim handed to pr-merge"` line and the `ns_claim_log` call for the new line shape; pinned by: `test-automate-next-step.d/16-pr-claim.sh` (`P16_SUT="$HERE/adapters/pr-claim.sh"`, `claim handed to pr-merge (handover: done, parked label: added, handoff: sent)`).
- **`loomwright/scripts/automate-lanes.d/launch.sh`** — keep: `LN_CLAIM_SH` used only for scope/probe; settings `travel by plain inheritance`; pinned by: `test-automate-lanes.d/06-phase-sessions.sh` (`CLM_SH="$HERE/adapters/pr-claim.sh"`, AN30 `PARKOUT released parked=added handover=done handoff=sent checkout=env`).
- **`loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh`** additionally reads its stub names from `P16_SEAMS="$(bash "$P16_SUT" seams)"`, and **`test-review-heal-next-step.d/11-claim.sh`** its guard marker from `K_GUARD_MARKER="$(bash "$HERE/adapters/pr-claim.sh" seams`; both drop those reads (core has no `seams`), naming the core settings directly.
- **`loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh`**, **`loomwright/scripts/test-review-heal-next-step.d/11-claim.sh`**, **`loomwright/scripts/test-review-heal-next-step.sh`**, **`loomwright/scripts/test-dispatch-pr-review.sh`**, **`loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh`** — keep: each in-scope claim leg sets its owner explicitly (`LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit` / `DRV_CLAIM_OWNERS`), because the default scope is gone; hermetic env; no leg weakened to pass.

## Closed enumerations touched

> Sibling grep at base `4667715979069921afbce34e264f2aa611655dcc`: `git grep -nF 'claim_step_unavailable' -- . ':!CHANGELOG.md'` → 19 hits in 4 files; `git grep -nF 'handed to pr-merge'` → 9 hits in 6 files.

- **`no_hook`, `hook_not_executable`, `head_unreadable`, `hook_failed`, `hook_not_ok`, `hook_no_answer`, `timeout`** (park reasons; sibling: `claim_step_unavailable`) — must be named in:
  - `loomwright/scripts/pr-claim.sh` — the header's PARK reason list (`(claim_step_unavailable; with no jq …`) — replace with the new closed list.
  - `loomwright/docs/PR_CLAIM.md` — the park section — the authority (new).
  - `loomwright/scripts/test-pr-claim.sh` — the precheck legs (`precheck "no checkout resolved`) — replace with the D4 legs.
  - `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` — G5 (`claim released (handover: skipped, parked label: ad`) — extend to the hook reasons.
  - `docs/evidence/pr-claim-live.md` — historical evidence of the old park — no change: dated evidence, not a list.
- **`claim handed over by the on-park hook`** (driver Progress prefix; sibling: `claim handed to pr-merge`) — must be named in:
  - `loomwright/scripts/automate-next-step.sh` — `pre=` — replace.
  - `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` — G2 and line-556 pins — replace.
  - `loomwright/docs/result-schemas/automate-run.md` — "The PR claim" — replace.
  - `loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md`, `docs/evidence/pr-claim-live.md`, `loomwright/docs/result-schemas/schema-versioning.md` (dated entry) — no change: history.
- **`trusted_bot_invalid`** (stderr value; sibling: `dev_bot_invalid`, removed with the vendor park) — named in `loomwright/scripts/pr-claim.sh`, `loomwright/docs/PR_CLAIM.md`, `loomwright/scripts/test-pr-claim.sh`.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-pr-claim.sh` — hook `{"ok":"true"}` refused | flip `.[0].ok == true` → `.[0].ok != null` in `loomwright/scripts/pr-claim.sh` |
| `loomwright/scripts/test-pr-claim.sh` — no hook ⇒ `reason=no_hook` | delete `park_fallback skipped no_hook` in `loomwright/scripts/pr-claim.sh` |
| `loomwright/scripts/test-pr-claim.sh` — a `User`-typed listed login does not count | flip `== "Bot"` → `!= "Bot"` in `loomwright/scripts/pr-claim.sh` |
| `loomwright/scripts/test-pr-claim.sh` — invalid trusted entry warns once | delete `trusted_bot_invalid value=` in `loomwright/scripts/pr-claim.sh` |
| `loomwright/scripts/test-pr-claim.sh` — owners unset ⇒ out_of_scope, empty gh log | in `in_scope` of `loomwright/scripts/pr-claim.sh`, replace the empty-list `return 1` with `return 0` (reviewer-applied) |
| `loomwright/scripts/test-pr-claim.sh` — the Part D grep leg | add a comment line naming `LOOMWRIGHT_ORCA_CHECKOUT` to `loomwright/scripts/pr-claim.sh` (reviewer-applied) |
| `loomwright/scripts/test-pr-claim.sh` — hook past the watchdog | flip `RUN_RC=124` → `RUN_RC=0` in `loomwright/scripts/run-watched-lib.sh` |
| `loomwright/scripts/test-run-watched-lib.sh` — timed-out child leaves no process | delete `kill_tree "$pid"   # the watchdog kill` in `loomwright/scripts/run-watched-lib.sh` |
| `loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` — leg L accepts `orca-bot` | flip `orca-derived|orca-03|orca-bot` → `orca-derived|orca-03` in `loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` (control: leg L must then report `scripts/pr-claim.sh`) |
| `loomwright/scripts/test-review-heal-next-step.d/11-claim.sh` — no holder ⇒ generated, no guard call | delete `st_set claim_holder_source generated` in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-dispatch-pr-review.sh` — test 49 core-path allowlist | flip `${DRAIN_SCRIPT_DIR}/pr-claim.sh ${s}` → `${DRAIN_SCRIPT_DIR}/adapters/pr-claim.sh ${s}` in `loomwright/scripts/dispatch-pr-review.sh` |
| `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` — hook takeover Progress line | flip `pre="claim handed over by the on-park hook"` → `pre="claim released"` in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` — non-done park logs `pr_claim_handoff` with `handoff: "none"` | flip `--arg hf none` → `--arg hf sent` in `loomwright/scripts/automate-next-step.sh` (the worker writes the literal `--arg hf none` at the `ns_claim_log` call) |
| `loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh` — AN30 a lane's gate PARK runs the inherited `LOOMWRIGHT_CLAIM_ON_PARK` hook as the lane's holder | flip `holder="$HOLDER"` → `holder=nobody` in `loomwright/scripts/pr-claim.sh` (the hook's env word; the worker writes the literal `holder="$HOLDER"`) |
| `loomwright/scripts/test-pr-claim.sh` — hook with no output ⇒ `hook_no_answer` | flip `hook_no_answer` → `hook_not_ok` in `loomwright/scripts/pr-claim.sh` (reviewer-applied: the one code line that assigns it) |
| `loomwright/scripts/test-pr-claim.sh` — hook `{"ok":false}` exit 1 ⇒ `hook_failed` | flip `hook_failed` → `hook_not_ok` in `loomwright/scripts/pr-claim.sh` (reviewer-applied: the one code line that assigns it) |
| `loomwright/scripts/test-pr-claim.sh` — head read fails ⇒ `handover=skipped reason=head_unreadable`, hook never run | delete `park_fallback skipped head_unreadable` in `loomwright/scripts/pr-claim.sh` |
| `loomwright/scripts/test-pr-claim.sh` — C2 a lookalike login (a listed login as prefix/suffix) does not count | replace the exact-login equality in the reader of `loomwright/scripts/pr-claim.sh` with a `startswith` match (reviewer-applied) |
| `loomwright/scripts/test-pr-claim.sh` — D4 hook `{"ok": true}`: label added, no marker deleted, `handover=done` | call `release_for_park` before `add_parked_label` on the `handover=done` path of `loomwright/scripts/pr-claim.sh` (reviewer-applied) |
| `loomwright/scripts/test-pr-claim.sh` — A1 `guard` / `seams` answer `unknown subcommand`, exit 2 | restore a `seams)` case arm in `loomwright/scripts/pr-claim.sh` (reviewer-applied) |
| `loomwright/scripts/adapters/orca/test-usage-budget.sh` — one copy: `run_watched` defined only in `run-watched-lib.sh` | add a `run_watched() { :; }` definition back to `loomwright/scripts/adapters/orca/orca-lib.sh` (reviewer-applied) |
| `loomwright/scripts/adapters/orca/test-usage-budget.sh` — leg L: the seams stub runs by a bare name from its own directory | flip `env_checkout=%s` → `env_chekout=%s` in `loomwright/scripts/adapters/orca/pr-claim.sh` |
| `loomwright/scripts/test-net-transient.sh` — the core claim sources net-transient.sh and decides retry with `net_gh_method` | delete `m="$(net_gh_method "$@")"` in `loomwright/scripts/pr-claim.sh` |
| `loomwright/scripts/test-pr-claim.sh` — B2 owner match is case-insensitive and `c` does not match | flip `if [ "$(lower "$o")" = "$want" ]` → `if [ "$o" != "$want" ]` in `loomwright/scripts/pr-claim.sh` |
| `loomwright/scripts/test-pr-claim.sh` — C3 a listed bot's `take` reads back as holder (`taken …`, exit 0) | remove the trusted-bot disjunct from the reader's `select(…)` in `loomwright/scripts/pr-claim.sh` (reviewer-applied); the take must then answer exit 12 `did not read back` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Core claim: move, spec, opt-in scope, trusted bots, on-park hook, watchdog lib, suite, manifest, fragment | A1–A4, B1–B2, C1–C3, D1–D4, E4 (claim files), E5, E6, V1, V2 | 9 modify, 9 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | Review-heal callers: core path, no-guard holder generation, allowlist, tests, docs | E1 (review-heal half), E2, E4 (if a count drops) | 13 modify, 0 create | `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |
| 3 | Automate callers: core path, new park line in the driver and lanes, tests, docs | E1 (automate half), E3 | 11 modify, 0 create | `skills/unit-testing/SKILL.md` | BLOCKED (by #1, #2) |

### Subtask Contracts

```yaml
# Subtask 1 — core claim (LAUNCHABLE)
provides:
  - {kind: "file", path: "loomwright/scripts/pr-claim.sh"}
  - {kind: "symbol", path: "loomwright/scripts/pr-claim.sh", name: "LOOMWRIGHT_CLAIM_TRUSTED_BOTS"}
  - {kind: "symbol", path: "loomwright/scripts/pr-claim.sh", name: "LOOMWRIGHT_CLAIM_ON_PARK"}
  - {kind: "symbol", path: "loomwright/scripts/pr-claim.sh", name: "park_fallback skipped no_hook"}
  - {kind: "file", path: "loomwright/scripts/test-pr-claim.sh"}
  - {kind: "file", path: "loomwright/scripts/run-watched-lib.sh"}
  - {kind: "symbol", path: "loomwright/scripts/run-watched-lib.sh", name: "run_watched"}
  - {kind: "file", path: "loomwright/scripts/test-run-watched-lib.sh"}
  - {kind: "file", path: "loomwright/scripts/fixtures/pr-claim/pr-claim-contract-v1.json"}
  - {kind: "file", path: "loomwright/scripts/fixtures/pr-claim/lease-until-vectors.json"}
  - {kind: "file", path: "loomwright/docs/PR_CLAIM.md"}
  - {kind: "file", path: "changelog.d/pr-claim-generic-core.md"}
  - {kind: "file", path: "docs/evidence/pr-claim-trusted-bot-live.md"}
requires: []
lanes:
  - "loomwright/scripts/pr-claim.sh"
  - "loomwright/scripts/test-pr-claim.sh"
  - "loomwright/scripts/run-watched-lib.sh"
  - "loomwright/scripts/test-run-watched-lib.sh"
  - "loomwright/scripts/fixtures/pr-claim/**"
  - "loomwright/scripts/adapters/pr-claim.sh"
  - "loomwright/scripts/adapters/orca/pr-claim.sh"
  - "loomwright/scripts/adapters/orca/test-pr-claim.sh"
  - "loomwright/scripts/adapters/orca/fixtures/**"
  - "loomwright/scripts/adapters/orca/orca-lib.sh"
  - "loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh"
  - "loomwright/scripts/adapters/orca/test-usage-budget.sh"
  - "loomwright/scripts/test-net-transient.sh"
  - "loomwright/scripts/net-transient.sh"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/PR_CLAIM.md"
  - "loomwright/docs/vendor-coupling-manifest.json"
  - "changelog.d/pr-claim-generic-core.md"
  - "docs/evidence/pr-claim-trusted-bot-live.md"
external_requires:
  - "gh CLI + jq (stubbed in tests)"
  - "a Loomwright Studio run with the App's credentials for V2 (owner-held)"

# Subtask 2 — review-heal callers (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "RH_CLAIM_SCRIPT=\"$HERE/pr-claim.sh\""}
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "${DRAIN_SCRIPT_DIR}/pr-claim.sh ${s}"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/pr-claim.sh"}
lanes:
  - "loomwright/scripts/review-heal-next-step.sh"
  - "loomwright/scripts/dispatch-pr-review.sh"
  - "loomwright/scripts/test-review-heal-next-step.sh"
  - "loomwright/scripts/test-review-heal-next-step.d/11-claim.sh"
  - "loomwright/scripts/test-dispatch-pr-review.sh"
  - "loomwright/skills/review-heal/SKILL.md"
  - "loomwright/docs/HOOKS.md"
  - "loomwright/docs/result-schemas/review-heal-next-step.md"
  - "loomwright/docs/result-schemas/review-heal-result.md"
  - "loomwright/commands/review-pr.md"
  - "loomwright/docs/vendor-coupling-manifest.json"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
external_requires: []

# Subtask 3 — automate callers (BLOCKED by #1, #2)
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "NS_CLAIM_SH=\"$HERE/pr-claim.sh\""}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "claim handed over by the on-park hook"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/launch.sh", name: "LN_CLAIM_SH=\"$HERE/pr-claim.sh\""}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/pr-claim.sh"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/pr-claim.sh", name: "LOOMWRIGHT_CLAIM_ON_PARK"}
  - {from: "2", kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "RH_CLAIM_SCRIPT=\"$HERE/pr-claim.sh\""}
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/automate-lanes.d/launch.sh"
  - "loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh"
  - "loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh"
  - "loomwright/scripts/test-automate-lanes.sh"
  - "loomwright/skills/automate-loop/per-item-loop.md"
  - "loomwright/docs/result-schemas/automate-run.md"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/skills/automate-loop/lanes.md"
  - "loomwright/skills/automate-loop/modes-and-merge-gate.md"
  - "loomwright/docs/prompt-token-budgets.json"
external_requires: []
```

Note on lanes: the chain is 1 → 2 → 3 (#3 requires #2), so the shared files — `vendor-coupling-manifest.json` (#1, #2), `prompt-token-budgets.json` (#2, #3) and `ARCHITECTURE_CONTRACTS.md` (#1 the usage-budget paragraph, #2 a budget mirror row if needed, #3 the adapters paragraph) — are sequential sharing, never a same-wave collision. Each subtask re-runs `check-vendor-coupling.sh` and `check-token-budget.sh` after its own edit. Subtask 3 is serialized after 2 for exactly this reason (a budget raise in either would otherwise touch the same pair of files). `launch.sh` is inlined into `automate-lanes.sh` (`# >>> automate-lanes.d/launch.sh`), where `HERE="$(dirname "$SELF")"` is `loomwright/scripts`, so the core path is `$HERE/pr-claim.sh`.

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-pr-claim.sh && bash loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh && bash loomwright/scripts/adapters/orca/test-usage-budget.sh && bash scripts/check-vendor-coupling.sh
- loomwright/scripts/adapters/orca/pr-claim.sh:1-153 — the header to rewrite (contract, SCOPE, PARK, SEAMS, GUARD, PROBE)
- loomwright/scripts/adapters/orca/pr-claim.sh:393-410 — `in_scope` with `DEFAULT_OWNERS`
- loomwright/scripts/adapters/orca/pr-claim.sh:498-530 — `CLAIMS_JQ`, the association rule to extend with trusted bots
- loomwright/scripts/adapters/orca/pr-claim.sh:719-963 — the vendor park to replace with the hook
- loomwright/scripts/adapters/orca/orca-lib.sh:30-80 — the watchdog helpers to extract
- loomwright/scripts/adapters/orca/test-pr-claim.sh:768-1220 — Part B legs to replace; B10 and B12 legs to drop
- loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh:53-75 — `core_orca_hits` known-collision count
- loomwright/docs/vendor-coupling-manifest.json:110-116 — the claim rows' allowances
- loomwright/scripts/adapters/orca/test-usage-budget.sh:296-372 — LONE2, leg L, leg P and the one-copy check
- loomwright/scripts/test-net-transient.sh:60-70 — the claim-adapter glob to point at the core file
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:1064 — the usage-budget paragraph spelling the checkout setting

### Pack 2
- check: bash loomwright/scripts/test-review-heal-next-step.sh && bash loomwright/scripts/test-dispatch-pr-review.sh && bash scripts/check-vendor-coupling.sh
- loomwright/scripts/review-heal-next-step.sh:141-160 — the CLAIM header paragraph (guard sentence)
- loomwright/scripts/review-heal-next-step.sh:532-600 — `RH_CLAIM_SCRIPT` and the no-holder guard branch
- loomwright/scripts/dispatch-pr-review.sh:378-390 — the seven-entry claim allowlist
- loomwright/scripts/dispatch-pr-review.sh:651 — the dispatcher's `holder --run-id` call
- loomwright/scripts/test-review-heal-next-step.d/11-claim.sh:185-240 — leg K (guard) and the push-list assert pin
- loomwright/scripts/test-dispatch-pr-review.sh:1870-1915 — test 49
- loomwright/skills/review-heal/SKILL.md:105 — the claim prelude sentence naming the path
- loomwright/skills/review-heal/SKILL.md:411 — the `pr-claim.sh guard` sentence
- loomwright/commands/review-pr.md:33 — the `--claim-holder` row's guard clause

### Pack 3
- check: bash loomwright/scripts/test-automate-next-step.sh && bash loomwright/scripts/test-automate-lanes.sh && bash scripts/check-token-budget.sh
- loomwright/scripts/automate-next-step.sh:1630-1645 — the claim block header and `NS_CLAIM_SH`
- loomwright/scripts/automate-next-step.sh:1820-1852 — the park-line parser, Progress text, `ns_claim_log`
- loomwright/scripts/automate-lanes.d/launch.sh:221-226 — `LN_CLAIM_SH` and the inheritance comment
- loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh:340-395 — G2–G6 park legs
- loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh:380-416 — AN30/AN31 lane park legs
- loomwright/docs/result-schemas/automate-run.md:129 — "The PR claim"
- loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh:286-296 — the AN24 seams fixture
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:1062 — the adapters paragraph naming `pr-claim.sh`
- loomwright/skills/automate-loop/lanes.md:30 — the lane park "hands its PR to the merge bot"
- loomwright/skills/automate-loop/modes-and-merge-gate.md:28 — the gate park sentence

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2 ──→ Subtask 3
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | `loomwright/docs/vendor-coupling-manifest.json`, `loomwright/docs/ARCHITECTURE_CONTRACTS.md` | YES (2 after 1) |
| Subtask 1 | Subtask 3 | `loomwright/docs/ARCHITECTURE_CONTRACTS.md` | YES (3 after 2 after 1) |
| Subtask 2 | Subtask 3 | `loomwright/docs/prompt-token-budgets.json`, `loomwright/docs/ARCHITECTURE_CONTRACTS.md` | YES (3 after 2) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2
- **Batch 3:** Subtask 3
- **Recommended workers:** 1
- **Estimated batches:** 3

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md` |
| 3 | `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): Part D's grep test cannot be literally absolute while the usage-budget adapter still reads the checkout setting and the claim-guard entry | MEDIUM | the named four-file allow-list in `## Task`, each with its "removed by the usage-budget item" reason; that item's own grep test then drops the allowance |
| Feasibility (Phase 2.5): ~30 files, past one worker | MEDIUM | `context-bound` split into 3 subtasks with explicit lanes |
| Feasibility (Phase 2.5): plan needs files outside the requirement's Touches (new core files, the spec doc, 4 tests and 3 docs that pin the old path or the guard) | MEDIUM | recorded in `## Scope widening` for the coordinator's re-gate |
| Breaking: a repo that relied on the `vikashruhilgit` default scope silently loses the claim | HIGH | major bump; the fragment and `PR_CLAIM.md` say "set `LOOMWRIGHT_CLAIM_OWNERS`"; every in-scope test leg sets it explicitly so none passes by accident out of scope |
| Breaking: a park that relied on the built-in handover only labels the PR until the other tool ships its hook | MEDIUM | documented; the fallback releases first, so the PR never has two holders |
| Removing `guard`: an Orca-claim-guarded interactive session with no holder now generates one, and the vendor guard may refuse its pushes at push time instead of an upfront stop | MEDIUM | the vendor sets `LOOMWRIGHT_CLAIM_HOLDER` in its own sessions (its repo's integration); the fix worker's pre-push `assert` still fails closed |
| `orca-bot` must stay a counted marker kind in core while leg L bans `orca` in core files | MEDIUM | leg L's known-collision regex gains `orca-bot` (a v1 format constant, not CLI use), with its L3 control |
| The usage-budget item (a sibling lane) also touches `orca-lib.sh`, `test-usage-budget.sh` and the manifest | MEDIUM | backlog orders it after this item; it rebases onto this change; the seams stub keeps its contract byte-identical and no budget leg changes |
| Trusted-bot rule widens who counts | MEDIUM | exact login + `user.type == "Bot"` + the `[bot]` suffix (reserved for Apps); prefix/suffix/User legs prove the narrowing |
| V2 (a live Studio take) needs the Studio App's credentials the worker does not hold | MEDIUM | the evidence file records the commands; no `Verdict:` line without live output, so the validation gate parks for the owner rather than passing unproven |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 3
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-22-pr-claim-generic-core.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-22T06:45:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1275
- **Branch:** feature/pr-claim-generic-core
- **Files changed:** 38
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 0
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** The PR claim moved into core (loomwright/scripts/pr-claim.sh, spec loomwright/docs/PR_CLAIM.md) with opt-in LOOMWRIGHT_CLAIM_OWNERS scope, exact LOOMWRIGHT_CLAIM_TRUSTED_BOTS logins, and an off-by-default LOOMWRIGHT_CLAIM_ON_PARK hook replacing the vendor park handover; the review-heal and automate callers moved to the core path. Three sequential subtasks; the Phase 4.5 consistency_audit review passed first time with 4 LOW findings and 1 nit, recorded as dismissed below the MEDIUM fix floor. Required CI was green, ground truth passed 2/2, and the rules gate read none.

## Not verified
- **Live Studio bot take through LOOMWRIGHT_CLAIM_TRUSTED_BOTS (V2)**: an owner-run step; docs/evidence/pr-claim-trusted-bot-live.md holds the commands and has no Verdict line (subtask 1)
- **Caller suites through the shim between subtasks**: superseded by subtasks 2 and 3, whose suites are green (subtask 1)
- **A live /review-pr --until-mergeable drain on a real PR**: covered only by the DRY_RUN and stubbed legs (subtask 2)
- **test-dispatch-pr-review.sh test 52's fits leg and the drain-reap leg**: each flaked once under concurrent load, and both were green 94/94 when the suite ran alone (subtask 2)
- **A live /automate gate PARK running a real on-park hook**: covered only by the stubbed hook in part 16 and lanes AN30/AN31 (subtask 3)
