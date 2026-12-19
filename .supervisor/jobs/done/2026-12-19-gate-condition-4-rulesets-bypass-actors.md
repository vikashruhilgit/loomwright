# Supervisor Job: Gate condition 4 reads each ruleset's detail (enforcement + bypass_actors), parks on non-human bypass, flags human bypass

## Environment
- **Project:** loomwright lane checkout (`automate-2026-12-17-202218/L6`)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-approved/04-gate-condition-4-reads-rulesets-and-flags-bypass-actors.md
- **Base commit:** a0e5a71d2a812215e2a695a812a429d4bc8127fb

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-safe shell + jq + `gh api`, the gate's existing stack |
| 2 | Dependency Availability | GO | no new dependency; `gh api --method GET repos/<o>/<r>/rulesets/<id>` is a REST read the gate's `gh` already makes |
| 3 | Architecture Fit | CAUTION | Part A of the requirement already shipped in #874 (`loomwright/scripts/required-checks-rulesets.sh`, v17.36.1): the gate already reads `rules/branches/<base>`, counts a ruleset `pull_request`/`required_status_checks` rule as enforceable and unions its contexts into condition 5. The requirement was refreshed at v17.35.1, before that. What remains: the per-ruleset detail read (enforcement + `bypass_actors`), `ruleset_id` validation, the three new park reasons, the bypass judge and flags, and the driver's flags line |
| 4 | Scope vs Supervisor Capability | CAUTION | ~22 files; > 12 files ⇒ `context-bound` split into 3 subtasks |
| 5 | Hard Blockers | GO | none; the per-rule `ruleset_id` assumption was checked live (see Risk Assessment) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Make `/automate --auto-merge`'s trusted-merge gate (condition 4) judge every active ruleset it relies on by that ruleset's own detail — counting a rule only when its ruleset reads `enforcement: active`, parking when a non-human actor can bypass relied-on protection, flagging a human bypass actor — with every new read failing closed, and carry the flags into the run's `## Progress`.

**Problem Statement:**
The owner who lets `/automate --auto-merge` merge a PR needs condition 4 to know who can get around the base branch's protection, because today a ruleset whose `bypass_actors` lets a GitHub App (Copilot included) or a deploy key push past it is still counted as enforceable protection.
Currently (main `a0e5a71d`), `gate_eval()` reads classic protection plus `rules/branches/<base>` through `rulesets_required_read` (#874), but never reads `rulesets/<id>`, so `bypass_actors` and per-ruleset `enforcement` are invisible, a rule with no `ruleset_id` is accepted, classic `enforce_admins` / `bypass_pull_request_allowances` are ignored, and an unreadable rules read parks under the classic read's reason `protection_unreadable`. The driver (`ns_gate_eval`) deletes the gate's stderr right after the call, so nothing the gate says beside its verdict reaches the run file.
Success looks like: a relied-on ruleset (or classic protection) that a non-human actor can bypass parks `protection_bypassable (<actors>)`, `--trust-unprotected` never overrides it, human actors appear as `FLAG: bypass_actor …` on the gate's stderr and as one `gate-eval: flags — …` line in `## Progress`, and every unreadable new read parks with its own named reason.

## Design decisions
- decision: where the per-ruleset detail read, the actor naming and the bypass judgement live (T2 — a new script module)
  chosen: a new sourced library `loomwright/scripts/gate-ruleset-bypass.sh` (sourced by `gate_eval()` with the sibling idiom it already uses for `required-checks-rulesets.sh`), fed the raw rule array through one additive `RSR_RULES` output of `rulesets_required_read` (no second `rules/branches` read)
  rejected: extend `required-checks-rulesets.sh` itself — reversibility/lock-in partial: that library is shared by `drain-gh-read.sh` and `wait-for-checks.sh`, which never need ruleset details, bypass judgement or the `ruleset_id` refusal, so gate-only logic there widens every reader's blast radius
  rejected: inline in `automate-helpers.sh` `gate_eval()` — the file is 1630 lines at base, past `skills/supervisor-readiness/SKILL.md` §"Module layout"'s threshold, so a new responsibility needs its own module
  evidence: `grep -rln required-checks-rulesets loomwright/scripts` → `drain-gh-read.sh`, `wait-for-checks.sh`, `automate-helpers.sh` + tests; `wc -l loomwright/scripts/automate-helpers.sh` → 1630; the sourcing idiom `. "$(dirname "$0")/required-checks-rulesets.sh" 2>/dev/null` already in `gate_eval()`
  revisit when: a second reader (the item-05 verdict mode, or the drain) needs the bypass judgement — then the module is already the shared home
  status: confirmed

## Acceptance Criteria

All gate cases run in the stubbed-`gh` harness of `loomwright/scripts/test-automate-helpers.sh` (its `gh` stub learns to route `api --method GET repos/<o>/<r>/rulesets/<id>` separately from `rules/branches/*` and `branches/main/protection`). No network; `check-test-hermetic.sh` stays green. New gate cases live in the new leg `loomwright/scripts/test-automate-helpers.d/05d-gate-eval-bypass.sh` (the requirement names `05-gate-eval.sh`, which is 594 lines at base — past the §"Module layout" threshold — so its new cases get their own leg, registered in `TAH_PARTS`, in `TAH_PREREQ` as `05d-gate-eval-bypass:05-gate-eval-harness`, in `TAH_GROUPS` group 1, and with its own `tah_run 05d-gate-eval-bypass && . "$TAH_D/05d-gate-eval-bypass.sh"` line in `TAH_PARTS` order). Every test that copies `automate-helpers.sh` into a scratch directory to run `gate-eval` also copies `gate-ruleset-bypass.sh` beside it (AC11).

**Happy path**
- [ ] AC1 — Given classic protection 404 and one active ruleset (detail `enforcement: active`, `bypass_actors: []`) whose `pull_request` rule has `required_approving_review_count: 1`, every other condition holding and `trust_unprotected: false`, when `gate-eval` runs, then stdout is exactly `MERGE`, the stub records exactly one merge call, and the `rulesets/<id>` detail read is logged. (On main this fixture already merges — #874 fixed the `unprotected_branch` park the requirement recorded; the regression case is now mutant (a) in AC17, which parks `unprotected_branch` on this fixture.) Test: `05d-gate-eval-bypass.sh`.
- [ ] AC2 — Given classic 404 and an active ruleset requiring context `ci`, when the rollup's `ci` is failure ⇒ `PARK: checks_not_green — ci`; success ⇒ `MERGE`; absent from the rollup ⇒ `PARK: checks_not_green — ci`. Test: `05d-gate-eval-bypass.sh`.
- [ ] AC3 — Given classic requiring `a` and a ruleset requiring `b`, with rollup `a` green and `b` missing, then `PARK: checks_not_green — b`. Test: `05d-gate-eval-bypass.sh`.
- [ ] AC4 — Given a relied-on ruleset with bypass actor `{actor_type: RepositoryRole, actor_id: 5, bypass_mode: always}` and everything else holding, then stdout is exactly `MERGE` (one line), stderr carries `FLAG: bypass_actor RepositoryRole:5:always`, and one merge is called. Test: `05d-gate-eval-bypass.sh`.
- [ ] AC5 — Given `automate-next-step.sh` driving a `gate-eval-merge`-shaped case whose inline `gh` stub lines add that actor, then `## Progress` reads the `gate-eval: MERGE` line byte-identical to the unflagged case, followed by `<ts> gate-eval: flags — RepositoryRole:5:always`; with no `FLAG:` line on the gate's stderr no extra line is written; with more than 3 flags the line names the first 3 joined by `; ` and ends ` (+<n> more)`; on a PARK the flags line follows the park's own `## Progress` line. Test: `loomwright/scripts/test-automate-next-step.d/02-branches.sh`.

**Edge cases**
- [ ] AC6 — Given the Copilot app id (`Integration`, `1143301`, `always`) on the only enforcing ruleset, then `PARK: protection_bypassable (copilot:always)` and no merge; with `trust_unprotected: true` (ctx) the same park. Test: `05d-gate-eval-bypass.sh`.
- [ ] AC7 — Given an `Integration` id not on the Copilot list with `always` ⇒ `PARK: protection_bypassable (Integration:<id>:always)`; a `DeployKey` with `always` ⇒ parks; an `Integration` with `exempt` ⇒ parks; an unknown `actor_type` with `always` ⇒ parks; an `Integration` with an unknown `bypass_mode` ⇒ parks; an `Integration` with `pull_request` ⇒ `MERGE` plus `FLAG: bypass_actor Integration:<id>:pull_request`; more than 3 parking actors ⇒ the park names the first 3 joined by `; `. Test: `05d-gate-eval-bypass.sh`.
- [ ] AC8 — Given classic enforceable with `enforce_admins.enabled: false` and rules `[]`, then `MERGE` plus `FLAG: bypass_actor RepositoryAdmin:admins:always`; given classic enforceable whose `required_pull_request_reviews.bypass_pull_request_allowances.apps` names an app, then `PARK: protection_bypassable (…)` naming it; classic allowance `users`/`teams` ⇒ `MERGE` plus a flag each. Test: `05d-gate-eval-bypass.sh`.
- [ ] AC9 — Given classic 404 and only a rule whose ruleset detail reads `enforcement: evaluate` (or `disabled`), then the rule is not counted: `PARK: unprotected_branch`. Test: `05d-gate-eval-bypass.sh`.
- [ ] AC10 — Given a relied-on ruleset whose detail has no `bypass_actors` key (or whose detail read fails), then `PARK: ruleset_bypass_unreadable`; the same for a ruleset that is not relied on ⇒ the decision is unchanged and stderr carries `FLAG: bypass_actor unreadable:<id>`. Test: `05d-gate-eval-bypass.sh`.
- [ ] AC11 — Given rules `[]` and an enforceable classic fixture, then the decision is byte-identical to main for that fixture; every pre-existing case in `05-gate-eval.sh`, `06-gate-eval-tail.sh`, `07-rules-gate.sh`, `22-required-reviews.sh` and the `loomwright/scripts/fixtures/automate-golden/gate-eval-*` goldens stays green. The goldens already answer `rules/branches/*` with `[]` (no change needed); the pre-existing ruleset fixtures in `05-gate-eval.sh` (`RS_CI`, `RS_E2E`, `RS_REVIEW`, `RS_TOOTHLESS`) gain a `ruleset_id` per rule (the stub's default detail answer is `enforcement: active`, `bypass_actors: []`), and its `rulesets-fail` case changes its expected park from `protection_unreadable` to `rulesets_unreadable` (the requirement's Part C reason). Test: those suites.
- [ ] AC12 — Given a ctx.json carrying `bypass_actors` or `ruleset_enforceable`, then `PARK: ctx_carries_gate_owned_key` before any `gh` read (the stub logs no call). Test: `05d-gate-eval-bypass.sh`.

**Error scenarios**
- [ ] AC13 — Given `rules/branches/main` failing with a non-paid-plan 403, a 500, a non-JSON body, an object instead of an array, or a rule without `ruleset_id`, then `PARK: rulesets_unreadable`, no merge, and `trust_unprotected: true` changes nothing. Test: `05d-gate-eval-bypass.sh`.
- [ ] AC14 — Given `rules/branches/main` answering 404, or the paid-plan 403 text ("Upgrade to GitHub Pro", the classifier `protection_paid_plan_refusal` already applies to this read), with classic 404, then `PARK: unprotected_branch`, and `MERGE` only with `trust_unprotected: true` (the shipped private-Free-repo path keeps working). Test: `05d-gate-eval-bypass.sh`.
- [ ] AC15 — Given the park-order fixtures, then inside condition 4 the order is `protection_unreadable` → `rulesets_unreadable` → `ruleset_bypass_unreadable` → `unprotected_branch` → `protection_bypassable` (one fixture per adjacent pair carrying both faults parks on the earlier reason). Test: `05d-gate-eval-bypass.sh`.
- [ ] AC16 — Given the three new park codes, then `loomwright/skills/plain-language/park-reasons.json` carries one plain sentence each and `bash loomwright/scripts/test-park-plain.sh` passes (it harvests every `PARK: <code>` literal under `loomwright/scripts/`). Test: `test-park-plain.sh`.
- [ ] AC17 — Given gated mutant copies of `gate_eval()` / the new module (the existing `06-gate-eval-tail.sh` mutant pattern: mutant non-empty, differs from the original, passes `bash -n`, plus a positive control), when each mutant runs its discriminating fixture, then the suite fails on each: (a) the ruleset read dropped (AC1's fixture parks `unprotected_branch`), (b) a missing `bypass_actors` read as `[]`, (c) `trust_unprotected` overriding `protection_bypassable`, (d) an `evaluate` ruleset counted, (e) the paid-plan 403 classifier skipped for the rules read (every 403 ⇒ no rulesets). Test: `06-gate-eval-tail.sh`.
- [ ] AC18 — Given the merge invariant, then `grep -rn "gh pr merge --squash" loomwright/ | grep -viE "no |never |not "` prints only the surfaces `loomwright/skills/automate-loop/invariants.md` §11 sanctions (the new module never merges). Test: `test-automate-next-step.sh` leg S.

**Docs and release**
- [ ] AC19 — Given the docs, then `skills/automate-loop/modes-and-merge-gate.md` §10 condition 4 (the detail read, the bypass judgement, the three park reasons and their order, what `--trust-unprotected` does NOT override) and condition 5's required-list sentence (contexts from active-detail rulesets only), the gate-owned-key lists in `modes-and-merge-gate.md` and `skills/automate-loop/helpers.md`, `gate_eval()`'s header comment (every new park reason, the GitHub REST doc URL for rules/rulesets and its read date), loop-inventory rows AL-420/AL-421, the `--trust-unprotected` rows in `commands/automate.md` and `commands/agent-help.md` (naming the three parks it does not override), and the Progress-line list in `docs/result-schemas/automate-run.md` (the `gate-eval: flags — …` line) all state the new behaviour; no condition count is restated. Test: `bash scripts/check-doc-currency.sh`, `bash loomwright/scripts/test-loop-inventory.sh`, `bash scripts/check-token-budget.sh` (a budget row raised to live measured + ~10% in `loomwright/docs/prompt-token-budgets.json` and its mirror row in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" when a doc outgrows it — `commands/automate.md` has ~108 tokens of headroom at base).
- [ ] AC20 — Given the release rule, then `changelog.d/gate-condition-4-rulesets.md` exists, no version file is hand-edited, and `bash scripts/check-version-bump.sh` passes.
- [ ] AC21 — Given the requirement's Validation step 4 (Running system, read-only), then a committed evidence file `docs/evidence/gate-condition-4-rulesets-bypass.md` contains the GET-only `gh api` commands and their recorded shapes — one of the owner's ruleset-protected repos (`rules/branches/main` with `ruleset_id` per rule, `rulesets/<id>` with `enforcement` and `bypass_actors` present) and one private GitHub Free repo (the `rules/branches/main` 403 text, or its 404) — plus the Copilot app-id source (`gh api /apps/copilot-swe-agent`), with the line `Verdict: PASS for 04-gate-condition-4-reads-rulesets-and-flags-bypass-actors Validation 4` (column 0, outside any fence) above that output, and the PR body links to it.

## Scope widening
- docs/evidence/gate-condition-4-rulesets-bypass.md
- loomwright/docs/ARCHITECTURE_CONTRACTS.md
- loomwright/docs/prompt-token-budgets.json
- loomwright/scripts/gate-ruleset-bypass.sh
- loomwright/scripts/required-checks-rulesets.sh
- loomwright/scripts/test-automate-helpers.d/05d-gate-eval-bypass.sh
- loomwright/scripts/test-automate-helpers.d/07-rules-gate.sh
- loomwright/skills/plain-language/park-reasons.json
- accepted: AUT-OVERLAP 2026-12-19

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

## Behaviour specification (binding detail for Subtask 1)

- **Reads.** Condition 4 keeps its classic read and its one `rules/branches/<live base>` read (through `rulesets_required_read`, which gains an additive `RSR_RULES` — the slurped rule array, `[]` unless the read succeeded). For each distinct `ruleset_id` in `RSR_RULES`, one `gh api --method GET repos/<o>/<r>/rulesets/<id>`. No second branch name is hardcoded: the base is condition 2's live base.
- **Rule validity.** Any rule without a numeric `ruleset_id` ⇒ `PARK: rulesets_unreadable` (the gate only — `drain-gh-read.sh` and `wait-for-checks.sh` keep today's reading). `RSR_STATE=unreadable`, or the library failing to load ⇒ `PARK: rulesets_unreadable` (was `protection_unreadable`).
- **Counting.** A rule counts only when its ruleset's detail reads `enforcement: active`. Enforceable = classic enforceable (unchanged) OR a counted `pull_request` rule with `required_approving_review_count >= 1` OR a counted `required_status_checks` rule with ≥1 `context`. Condition 5's required list = classic list ∪ the contexts of counted rules only (the gate stops using `RSR_CONTEXTS` / `RSR_REVIEWS`, which count every returned rule). A ruleset is **relied on** when one of its rules would count toward enforceability.
- **Detail failures.** For a ruleset that would be relied on: a failed detail read, non-JSON, no `enforcement` key, or no `bypass_actors` key (GitHub returns it only to callers with write access) ⇒ `PARK: ruleset_bypass_unreadable`; a missing list is never read as `[]`. For any other ruleset: `FLAG: bypass_actor unreadable:<id>` and no park.
- **Bypass list.** From each relied-on ruleset's `bypass_actors`; when classic is enforceable, also `enforce_admins.enabled: false` (as `RepositoryAdmin:admins:always`) and `required_pull_request_reviews.bypass_pull_request_allowances` `users` (`User:<login>:pull_request`), `teams` (`Team:<slug>:pull_request`), `apps` (`App:<slug>:always`). Names: `<actor_type>:<actor_id or name>:<bypass_mode>`; an `Integration` whose id is on the pinned Copilot list ⇒ `copilot:<bypass_mode>` (the list is pinned in the new module with its source URL and read date; base value `1143301`, `gh api /apps/copilot-swe-agent`, read 2026-12-19; the label is cosmetic — every `Integration` is judged the same).
- **Judgement.** Park when a non-human actor (`Integration` incl. Copilot, `DeployKey`, a classic app allowance, or any `actor_type` outside `Integration`/`OrganizationAdmin`/`RepositoryRole`/`Team`/`User`/`DeployKey`) has a `bypass_mode` other than `pull_request` (`always`, `exempt`, or unrecognised) ⇒ `PARK: protection_bypassable (<first 3 names; "; ">)`. Flag only: human actors (`OrganizationAdmin`, `RepositoryRole`, `Team`, `User`, classic admin non-enforcement, classic user/team allowances) in any mode, and any actor in `pull_request` mode.
- **Order inside condition 4:** `protection_unreadable` → `rulesets_unreadable` → `ruleset_bypass_unreadable` → `unprotected_branch` → `protection_bypassable`. `--trust-unprotected` (ctx or profile) keeps its scope — only the `unprotected_branch` park. Every other condition's park keeps its place.
- **Output.** stdout stays exactly one verdict line (`MERGE` or `PARK: <reason>`, after the existing `ignored:` / `merge-overlap:` lines). Flags go to stderr, one per line, `FLAG: bypass_actor <name>`, only in condition 4 (emitted whatever the final verdict).
- **Gate-owned keys.** The refusal loop gains `bypass_actors` and `ruleset_enforceable`, appended on its last line as `required_reviews bypass_actors ruleset_enforceable; do` (the Pin mutations row flips that literal).
- **Module load.** `gate_eval()` sources `gate-ruleset-bypass.sh` with the same sibling idiom it uses for `required-checks-rulesets.sh`; a module that fails to load parks `rulesets_unreadable` (fail closed), never skips the detail reads.
- **PARK literals stay in `automate-helpers.sh`:** the new module returns state (as `rulesets_required_read` does, e.g. `RSB_*` variables) and prints only `FLAG:` lines; `gate_eval()` prints every `PARK:`.

## Touched-file invariants

> Grounded at base `a0e5a71d2a812215e2a695a812a429d4bc8127fb`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-helpers.sh`** — keep: condition 4's classic classifier unchanged (`_ge_protection_class() {`, `*"Upgrade to GitHub Pro"*) echo "not_enforceable" ;;`) and its park `echo "PARK: protection_unreadable"; return 0` for the classic read only; the gate-owned refusal runs before any read (`for _ge_k in high_risk risk_reasons head_sha base review_decision`, `echo "PARK: ctx_carries_gate_owned_key"; return 0`); the profile ORs trust in only when nothing is enforceable (`[ "$(_ge_profile "$root" trust_unprotected)" = "true" ]`); a PARK is `return 0`, never a crash. reuse: the sibling-loading idiom `. "$(dirname "$0")/required-checks-rulesets.sh" 2>/dev/null` for the new module, and `"$JQ"` / `"$GH"` variables (never a bare `jq`/`gh`). mirror: condition 5 consumes `required_contexts_json` exactly as today (`--argjson req "$required_contexts_json"`), so the new list must stay a unique JSON string array. pinned by: `test-automate-helpers.d/05-gate-eval.sh` (`PARK: protection_unreadable`, `rules/branches/main?per_page=100`), `22-required-reviews.sh` (`PARK: protection_unreadable`), `test-park-plain.sh` (harvests every `PARK:` literal).
- **`loomwright/scripts/required-checks-rulesets.sh`** — keep: `rulesets_required_read` "Always returns 0" and its existing outputs byte-for-byte (`RSR_STATE=unreadable; RSR_CONTEXTS='[]'; RSR_REVIEWS=0; RSR_ERR=''`), its one paginated read (`"repos/$owner/$repo/rules/branches/$branch?per_page=100" --paginate`) and its paid-plan reading (`protection_paid_plan_refusal "$out $err"`); the change is additive only (`RSR_RULES`). mirror: consumers `drain-gh-read.sh` and `wait-for-checks.sh` read only `RSR_STATE`/`RSR_CONTEXTS`/`RSR_REVIEWS`/`RSR_ERR`. pinned by: `test-wait-for-checks.sh`, `test-automation-profile.sh`, `test-setup-base-branch.sh` (each sources it).
- **`loomwright/scripts/test-automate-helpers.sh`** — keep: the stub's route order — every specific `api` route sits before the catch-all `if [ "${1:-}" = "api" ]; then` that answers `protection.json`; the rules route `*/rules/branches/*` and its `rulesets.log`; the runner's four fail-closed leg guards — `TAH_PARTS` (`FAIL: test part not in TAH_PARTS`), `TAH_PREREQ`, `TAH_GROUPS` (every part in exactly one group; anchor `TAH_GROUPS="1=01-config,`) and one `tah_run <part> && . "$TAH_D/<part>.sh"` source line per part in `TAH_PARTS` order (anchor `part-source lines differ from TAH_PARTS`). pinned by: those guards themselves.
- **Every scratch copy of the gate (`05-gate-eval-harness.sh`, `05-gate-eval.sh`, `06-gate-eval-tail.sh`, `07-rules-gate.sh`)** — keep: a copy of `automate-helpers.sh` that runs `gate-eval` carries its sourced siblings, listed by hand with no wildcard (anchor `"$GWD/required-checks-rulesets.sh" "$GWD/protection-paid-plan.sh"` in `07-rules-gate.sh`, and `cp "$HERE/required-checks-rulesets.sh" "$HERE/protection-paid-plan.sh" "$GWD/"` in the harness); each such list gains `gate-ruleset-bypass.sh` (at base: harness line 54, `05-gate-eval.sh` NORBB, `06-gate-eval-tail.sh` MUT/CTRL, `07-rules-gate.sh` eight sites), otherwise the fail-closed module load parks `rulesets_unreadable` before the condition each case tests. Copies that never run `gate-eval` (`12-meta.sh`, `19-followup.sh`, …) and copies of the shared library alone (`test-wait-for-checks.sh`, `test-setup-base-branch.sh`) need no change.
- **`loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh`** — keep: `reset_live()` clears every stub marker it knows (`rm -f "$GH_STUB_DIR/rulesets.json" "$GH_STUB_DIR/rulesets-fail" "$GH_STUB_DIR/rulesets.log"`); the new ruleset-detail stub files and their log join that reset.
- **`loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh`** — keep: every pre-existing case and its message; only the ruleset fixtures (`RS_CI=`, `RS_E2E=`, `RS_REVIEW=`, `RS_TOOTHLESS=`) gain `ruleset_id`, and the `rulesets-fail` case's expected park becomes `rulesets_unreadable`.
- **`loomwright/scripts/test-automate-helpers.d/06-gate-eval-tail.sh`** — reuse: the gated-mutant pattern (`cp "$GWD/automate-helpers.sh" "$CTRL/automate-helpers.sh"`, a positive control, and `mutation control not gated (mutant empty, identical to original, bash -n failed` as the fail-closed guard).
- **`loomwright/scripts/automate-next-step.sh`** — keep: `ns_gate_eval`'s one call line unchanged (`gl="$(bash "$H" gate-eval "$PR" "$CTXF" --root "$ROOT" 2>"$errf")"; rc=$?`), the MERGE line byte-identical (`ns_progress "$(ns_ts) gate-eval: MERGE`), and the stderr file still removed (`rm -f "$errf"`) — the flags are read from it before the removal; a lane's park order (`st_set order decide-first`) is untouched. reuse: `ns_progress`, `ns_ts`, `st_set`/`st` for carrying the flags line to `ns_park`, whose park line is written in `ns_park()` (`line="$(ns_ts) $note"`). pinned by: `test-automate-next-step.d/02-branches.sh` (`gate-eval: MERGE`).
- **`loomwright/skills/plain-language/park-reasons.json`** — keep: one sentence per code, worded per `skills/plain-language/SKILL.md`; `test-park-plain.sh` fails a code with no sentence and a sentence no script prints.

## Closed enumerations touched

> Sibling grep at base `a0e5a71d`: `git grep -n "protection_unreadable" -- . ':!*.jsonl'` → 18 hits in 8 files (CHANGELOG.md, `docs/evidence/trust-unprotected-private-free.md`, `loomwright/docs/loop-inventory/automate-loop.md`, `loomwright/scripts/automate-helpers.sh`, `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh`, `loomwright/scripts/test-automate-helpers.d/22-required-reviews.sh`, `loomwright/skills/automate-loop/modes-and-merge-gate.md`, `loomwright/skills/plain-language/park-reasons.json`).

- **`rulesets_unreadable`, `ruleset_bypass_unreadable`, `protection_bypassable`** (sibling: `protection_unreadable`) — must be named in:
  - `loomwright/skills/plain-language/park-reasons.json` — the closed park-code → sentence map (`"protection_unreadable":`) — extend.
  - `loomwright/scripts/automate-helpers.sh` — `gate_eval()` header's park-reason inventory (`drain_result_mismatch, protection_unreadable, supervisor_result_unreadable.`) and cond 4's header paragraph — extend.
  - `loomwright/skills/automate-loop/modes-and-merge-gate.md` — §10 condition 4 — extend.
  - `loomwright/docs/loop-inventory/automate-loop.md` — AL-420 row — extend.
  - `loomwright/scripts/test-automate-helpers.d/22-required-reviews.sh` — asserts the classic other-403 park — no change: that path stays `protection_unreadable`.
  - `docs/evidence/trust-unprotected-private-free.md`, `CHANGELOG.md` — historical records — no change.
- **`bypass_actors`, `ruleset_enforceable`** (sibling: `required_reviews` in the gate-owned list) — must be named in:
  - `loomwright/scripts/automate-helpers.sh` — the refusal loop (`rules_gate rules_ok rules_check merge_overlap required_reviews; do`) and the header list (`` `rules_check`, `merge_overlap`, `required_reviews`. A caller ``) — extend.
  - `loomwright/skills/automate-loop/modes-and-merge-gate.md` — `**GATE-OWNED KEYS — REFUSED, NEVER TRUSTED.**` list — extend.
  - `loomwright/skills/automate-loop/helpers.md` — the `gate-eval` row's list (`` `merge_overlap`, `required_reviews`) is refused ``) — extend.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-helpers.d/05d-gate-eval-bypass.sh` — AC6 copilot park | delete `echo "PARK: protection_bypassable` in `loomwright/scripts/automate-helpers.sh` |
| `loomwright/scripts/test-automate-helpers.d/05d-gate-eval-bypass.sh` — AC13 rulesets unreadable | flip `PARK: rulesets_unreadable` → `PARK: protection_unreadable` in `loomwright/scripts/automate-helpers.sh` |
| `loomwright/scripts/test-automate-helpers.d/05d-gate-eval-bypass.sh` — AC10 relied-on detail unreadable | delete `echo "PARK: ruleset_bypass_unreadable` in `loomwright/scripts/automate-helpers.sh` |
| `loomwright/scripts/test-automate-helpers.d/05d-gate-eval-bypass.sh` — AC12 gate-owned keys | flip `required_reviews bypass_actors ruleset_enforceable; do` → `required_reviews; do` in `loomwright/scripts/automate-helpers.sh` |
| `loomwright/scripts/test-automate-helpers.d/05d-gate-eval-bypass.sh` — AC4 human flag | delete `FLAG: bypass_actor` in `loomwright/scripts/gate-ruleset-bypass.sh` (its one flag `printf`) |
| `loomwright/scripts/test-automate-next-step.d/02-branches.sh` — AC5 flags line | delete `gate-eval: flags — ` in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-park-plain.sh` — AC16 sentence | delete `"protection_bypassable":` in `loomwright/skills/plain-language/park-reasons.json` |
| `loomwright/scripts/test-automate-helpers.d/06-gate-eval-tail.sh` — AC17 mutants (a)–(e) | each mutant is itself the mutation; its positive control must stay green on the un-mutated copy |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Gate core: ruleset detail read, bypass judge, park reasons, flags, tests | AC1–AC4, AC6–AC18 | 8 modify, 2 create | `skills/automate-loop/SKILL.md`, `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 2 | Driver: `gate-eval: flags — …` Progress line | AC5 | 2 modify, 0 create | `skills/automate-loop/SKILL.md` | BLOCKED (by #1) |
| 3 | Docs, budgets, changelog fragment, live-read evidence | AC19–AC21 | 8 modify, 2 create | `skills/automate-loop/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/gate-ruleset-bypass.sh"}
  - {kind: "symbol", path: "loomwright/scripts/required-checks-rulesets.sh", name: "RSR_RULES"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "protection_bypassable"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "rulesets_unreadable"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "ruleset_bypass_unreadable"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "ruleset_enforceable"}
  - {kind: "symbol", path: "loomwright/scripts/gate-ruleset-bypass.sh", name: "FLAG: bypass_actor"}
  - {kind: "file", path: "loomwright/scripts/test-automate-helpers.d/05d-gate-eval-bypass.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-helpers.sh", name: "05d-gate-eval-bypass"}
  - {kind: "symbol", path: "loomwright/skills/plain-language/park-reasons.json", name: "protection_bypassable"}
requires: []
lanes:
  - "loomwright/scripts/automate-helpers.sh"
  - "loomwright/scripts/required-checks-rulesets.sh"
  - "loomwright/scripts/gate-ruleset-bypass.sh"
  - "loomwright/scripts/test-automate-helpers.sh"
  - "loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh"
  - "loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh"
  - "loomwright/scripts/test-automate-helpers.d/05d-gate-eval-bypass.sh"
  - "loomwright/scripts/test-automate-helpers.d/06-gate-eval-tail.sh"
  - "loomwright/scripts/test-automate-helpers.d/07-rules-gate.sh"
  - "loomwright/skills/plain-language/park-reasons.json"
external_requires:
  - "GitHub REST: GET repos/{owner}/{repo}/rules/branches/{branch} returns per-rule ruleset_id (confirmed live 2026-12-19); GET repos/{owner}/{repo}/rulesets/{id} returns enforcement and bypass_actors to callers with write access"

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "gate-eval: flags"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/gate-ruleset-bypass.sh", name: "FLAG: bypass_actor"}
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/02-branches.sh"
external_requires: []

# Subtask 3
provides:
  - {kind: "file", path: "changelog.d/gate-condition-4-rulesets.md"}
  - {kind: "file", path: "docs/evidence/gate-condition-4-rulesets-bypass.md"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/modes-and-merge-gate.md", name: "protection_bypassable"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/automate-run.md", name: "gate-eval: flags"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "protection_bypassable"}
lanes:
  - "loomwright/skills/automate-loop/modes-and-merge-gate.md"
  - "loomwright/skills/automate-loop/helpers.md"
  - "loomwright/docs/loop-inventory/automate-loop.md"
  - "loomwright/docs/result-schemas/automate-run.md"
  - "loomwright/commands/automate.md"
  - "loomwright/commands/agent-help.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "changelog.d/gate-condition-4-rulesets.md"
  - "docs/evidence/gate-condition-4-rulesets-bypass.md"
external_requires:
  - "read-only gh access to one of the owner's ruleset-protected repos and one private GitHub Free repo (GET only)"
```

### File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| gate core (#1) | `loomwright/scripts/automate-helpers.sh` (1630 — wiring only: the new reads' parks, the gate-owned keys and the header; the logic's home is the new module); `loomwright/scripts/required-checks-rulesets.sh` (79 — the shared module it extends: one additive `RSR_RULES` output); `loomwright/skills/plain-language/park-reasons.json` (51) | `loomwright/scripts/gate-ruleset-bypass.sh` (home of the detail read, actor naming, Copilot list, judgement) | HIGH |
| gate tests (#1) | `loomwright/scripts/test-automate-helpers.sh` (553 — the single shared `gh` stub: one `rulesets/<id>` route, plus the new leg in `TAH_PARTS`/`TAH_PREREQ`); `loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh` (205); `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh` (594 — fixture edits only, no new case); `loomwright/scripts/test-automate-helpers.d/06-gate-eval-tail.sh` (223); `loomwright/scripts/test-automate-helpers.d/07-rules-gate.sh` (892 — its eight sibling copy lists gain the new module, no new case) | `loomwright/scripts/test-automate-helpers.d/05d-gate-eval-bypass.sh` (home of every new gate case) | HIGH |
| driver (#2) | `loomwright/scripts/automate-next-step.sh` (6536 — `ns_gate_eval` is the sole owner of the gate's stderr file, and `ns_park` writes the park line the flags follow: a few lines in each, no new responsibility); `loomwright/scripts/test-automate-next-step.d/02-branches.sh` (445) | — | HIGH |
| docs (#3) | `loomwright/skills/automate-loop/modes-and-merge-gate.md` (81); `loomwright/skills/automate-loop/helpers.md` (69); `loomwright/docs/loop-inventory/automate-loop.md` (843 — the single inventory: two rows edited in place); `loomwright/docs/result-schemas/automate-run.md` (219); `loomwright/commands/automate.md` (139); `loomwright/commands/agent-help.md` (403); `loomwright/docs/prompt-token-budgets.json` (83, conditional); `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1071 — the budget mirror table: a row edited in place, conditional) | `changelog.d/gate-condition-4-rulesets.md`; `docs/evidence/gate-condition-4-rulesets-bypass.md` | HIGH (budget files MEDIUM — only if a doc outgrows its ceiling) |

> **Validator-owned surfaces:** `scripts/check-doc-currency.sh`, `loomwright/scripts/test-loop-inventory.sh`, `scripts/check-token-budget.sh`, `scripts/check-prompt-history-refs.sh` and `loomwright/scripts/test-park-plain.sh` scan files in this map; the budget files above are their owned surfaces.

> **Verify-only, no change expected (in the requirement's Touches):** the eight `loomwright/scripts/fixtures/automate-golden/gate-eval-*/gh.stub` tables already answer `api --method GET repos/*/rules/branches/*` with `[]`, so no ruleset detail is read for them; `loomwright/scripts/test-automate-next-step.sh` (leg S, AC18) needs no edit. Edit any of them only if its suite goes red.

> **Outside the requirement's Touches** (recorded by Phase 6 in `## Scope widening` for the coordinator's re-gate): `loomwright/scripts/gate-ruleset-bypass.sh` (create — module-layout home), `loomwright/scripts/required-checks-rulesets.sh` (additive `RSR_RULES`, no second rules read), `loomwright/scripts/test-automate-helpers.d/05d-gate-eval-bypass.sh` (create — `05-gate-eval.sh` is past the threshold), `loomwright/scripts/test-automate-helpers.d/07-rules-gate.sh` (its gate copy lists gain the new module), `loomwright/skills/plain-language/park-reasons.json` (closed park-code map), `loomwright/docs/prompt-token-budgets.json` + `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (conditional budget rows), `docs/evidence/gate-condition-4-rulesets-bypass.md` (Validation 4 evidence).

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-automate-helpers.sh
- loomwright/scripts/automate-helpers.sh:1076-1124 — condition 4 today: classic read, `rulesets_required_read`, the trust OR, `unprotected_branch`
- loomwright/scripts/automate-helpers.sh:848-858 — the gate-owned key refusal loop
- loomwright/scripts/automate-helpers.sh:452-460 — header list of gate-owned keys
- loomwright/scripts/automate-helpers.sh:503-515 — header paragraph for cond 4 (park reasons, doc URL/date go here)
- loomwright/scripts/automate-helpers.sh:594-603 — header's park-reason inventory
- loomwright/scripts/required-checks-rulesets.sh:44-79 — `rulesets_required_read`: where `RSR_RULES` is set
- loomwright/scripts/test-automate-helpers.sh:286-385 — the `gh` stub (route order; the catch-all `api` arm last)
- loomwright/scripts/test-automate-helpers.sh:400-404 — `TAH_PARTS` / `TAH_PREREQ`
- loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh:132-144 — `reset_live`
- loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh:284-340 — existing ruleset fixtures and the `rulesets-fail` case
- loomwright/scripts/test-automate-helpers.d/06-gate-eval-tail.sh:175-223 — the gated mutant + positive-control pattern
- loomwright/scripts/test-automate-helpers.d/07-rules-gate.sh:205-260 — hand-listed sibling copies of the gate (more at 547, 715, 774, 819, 841)
- loomwright/scripts/test-automate-helpers.sh:425-445 — the part-source-line and TAH_GROUPS guards

### Pack 2
- check: bash loomwright/scripts/test-automate-next-step.sh
- loomwright/scripts/automate-next-step.sh:5146-5181 — `ns_gate_eval`: the stderr file, the MERGE line, the park hand-off
- loomwright/scripts/automate-next-step.sh:5710-5745 — `ns_park`: where the park's Progress line is written
- loomwright/scripts/test-automate-next-step.d/02-branches.sh:185-200 — the inline `gh:` stub lines for a gate-eval case

### Pack 3
- check: bash scripts/ci-local.sh --affected
- loomwright/skills/automate-loop/modes-and-merge-gate.md:34-53 — gate-owned keys, condition 4, condition 5's required list
- loomwright/skills/automate-loop/helpers.md:31 — the `gate-eval` row
- loomwright/docs/loop-inventory/automate-loop.md:467-468 — AL-420 / AL-421
- loomwright/commands/automate.md:33-60 — the `--trust-unprotected` usage line and flag row
- loomwright/commands/agent-help.md:206-218 — the `--trust-unprotected` lines

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2
Subtask 1 ──→ Subtask 3
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none | YES (requires) |
| Subtask 1 | Subtask 3 | none | YES (requires) |
| Subtask 2 | Subtask 3 | none | NO |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2, Subtask 3 (parallel, after Subtask 1)
- **Recommended workers:** 2
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/automate-loop/SKILL.md` (§10 via `modes-and-merge-gate.md`), `skills/unit-testing/SKILL.md` |
| 2 | `skills/automate-loop/SKILL.md` |
| 3 | `skills/automate-loop/SKILL.md`, `skills/plain-language/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): Part A already shipped in #874; a worker following the requirement literally would re-implement the rules read or keep the stale "on main parks `unprotected_branch`" claim | HIGH | The brief's AC1/AC11 and Behaviour specification name what exists; extend `rulesets_required_read` additively, never add a second `rules/branches` read |
| Feasibility (Phase 2.5): ~22 files, `context-bound` | MEDIUM | 3 subtasks; #2 and #3 start only after #1's park names and flag format exist |
| Feasibility (Phase 2.5): plan needs 6–8 paths outside the requirement's Touches | MEDIUM | Phase 6 records them in `## Scope widening` (`decision: pending-coordinator`) for the coordinator's re-gate |
| The `ruleset_id` refusal and the per-ruleset `enforcement` count change behaviour for existing ruleset fixtures | MEDIUM | AC11 lists exactly which fixtures gain `ruleset_id` and which expectation moves to `rulesets_unreadable`; the stub's default detail is active / `[]` so unrelated cases stay unchanged |
| Shared library change leaks into the drain / scoped wait | HIGH | `RSR_RULES` is additive; the `ruleset_id` refusal and detail reads live only in the gate path; `test-wait-for-checks.sh`, `test-automation-profile.sh`, `test-setup-base-branch.sh` must stay green |
| More parks on the owner's repos (a ruleset lists an app with `always` bypass) | MEDIUM | Intended; the park names up to 3 actors. Live read 2026-12-19: `vikashruhilgit/loomwright` ruleset 12578391 lists only `RepositoryRole:5:always` (a flag, not a park) |
| `bypass_actors` needs write access to the ruleset; an org-level ruleset the token cannot write parks `ruleset_bypass_unreadable` when relied on | MEDIUM | Fail-closed by design (requirement Part C); the park's sentence in `park-reasons.json` says to merge by hand or grant access |
| The paid-plan 403 text of the rules endpoint may differ from the classic one | LOW | The shipped `protection_paid_plan_refusal` already reads the rules endpoint (#874); a differing text parks `rulesets_unreadable` (safe); AC21's live read records the text |
| Copilot app id list incomplete (only `copilot-swe-agent` 1143301 found by `gh api /apps/<slug>`) | LOW | The label is cosmetic: every `Integration` is judged the same (requirement OQ-R3) |
| High-risk diff — `classify-risk.sh` marks the gate high-risk, so the PR cannot auto-merge | LOW | Expected: the owner merges (safe mode) |
| `commands/automate.md` has ~108 tokens of budget headroom | MEDIUM | AC19: raise its row to live measured + ~10% in `prompt-token-budgets.json` and the `ARCHITECTURE_CONTRACTS.md` mirror in the same change |
| `05-gate-eval.sh` / `automate-helpers.sh` / `automate-next-step.sh` are past the module-layout threshold | LOW | New gate cases in a new leg; new logic in a new module; the driver edit is a few lines in the two functions that own the stderr file and the park line |

## Configuration
- **Workers:** 2
- **Mode:** parallel
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-19-gate-condition-4-rulesets-bypass-actors.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-19T08:32:48Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1253
- **Branch:** feature/gate-condition-4-rulesets-bypass-actors
- **Files changed:** 20
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Gate condition 4 reads each relied-on ruleset's detail (enforcement + bypass_actors) through the new gate-ruleset-bypass.sh module. A non-human bypass parks protection_bypassable, and --trust-unprotected never overrides it. Human bypass is flagged (FLAG: bypass_actor) and carried into ## Progress as one gate-eval: flags line. The new reads fail closed (rulesets_unreadable, ruleset_bypass_unreadable; a malformed classic allowance parks protection_unreadable). 3 subtasks merged; 3 heal rounds fixed 1 HIGH + 4 MEDIUM; the final-fix verification passed. Ground truth 2/2.

## Not verified
- **`bash scripts/ci-local.sh --affected` full mapped pool** — still running when the worker reported; later heal fixers ran --affected green (subtask 2)
- **A live `/automate --auto-merge` run file** — stubbed harness only, no live runtime (subtask 2)
- **A live `protection_bypassable` / `ruleset_bypass_unreadable` park** — no live repo with a non-human bypass actor; stubbed only (subtask 3)
