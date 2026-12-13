# Supervisor Job: A per-repo automation profile (merge, continue, cleanup), set through `/setup automate`

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-09-005520/L10
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (the source requirement file is untracked in this lane clone, so its provenance is unverified)
- **Source requirement:** .supervisor/requirements/2026-12-05-093304-per-repo-automation-profile-set-via-setup.md
- **Base commit:** 529373f7c3538fdf1f4b2582e1cc1ca6840e8664 (re-planned from base `7aa079e5`: 67 commits landed since, among them the merge gate's condition 8 merge-overlap (PR #1172), which moved `automate-helpers.sh` line numbers, extended the gate-owned key loop and re-pinned `GE_BODY_CKSUM`; requirement version unchanged, `f5a44310fa20`)

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + BSD userland + jq scripts and markdown prompts, the same stack as every sibling helper (`setup-routing.sh`, `setup-base-branch.sh`, `resolve-egress-config.sh`). |
| 2 | Dependency Availability | GO | No new dependency: `jq`, `gh` and `git` are already required (`commands/automate.md` frontmatter `needs: [gh, git, jq]`). |
| 3 | Architecture Fit | GO | A user-scope file keyed by repo slug is the established pattern (`~/.claude/loomwright/egress.json`, resolved by `resolve-egress-config.sh`); `gate-eval` already self-resolves its conditions, so two more self-resolved reads fit. |
| 4 | Scope vs Supervisor Capability | CAUTION | About 30 files across the profile script, the merge gate, the driver, `/setup` and the docs, which is past one worker's context, so the brief splits `context-bound` into 5 subtasks. |
| 5 | Hard Blockers | CAUTION | Not a blocker: the plan needs files outside the requirement's `## Touches` (the `/setup` part file, the restating surfaces `test-setup-module-registry.sh` / `test-setup-status.sh` check, generated `capabilities.json`, the test part files the runners source, the run-file doc mirror, the evidence file). They are recorded in `## Scope widening` for the coordinator. |

**Overall Verdict:** CAUTION

### CAUTION Findings (carried to Risk Assessment)
- The scope is large (about 30 files) — Impact: HIGH, Mitigation: a `context-bound` split into 5 subtasks with disjoint lanes.
- Files outside Touches are needed — Impact: MEDIUM, Mitigation: recorded under `## Scope widening` with `decision: pending-coordinator` (lane rule; no question asked in a lane).

## Task
**Goal:** Add a per-repo automation profile in user scope (`~/.claude/loomwright/automation.json`, keyed by `owner/repo`), with one reader/writer script (`loomwright/scripts/automation-profile.sh get|set`). `/automate` takes its merge mode, review count, unprotected-branch trust, continue-after-merge and close-out cleanup from the profile. A new `/setup automate` module shows and sets the profile.

**Problem Statement:**
An owner who runs `/automate` on several repos (by hand and from Studio) needs one per-repo setting for "merge by itself?", "continue to the next item after a merge?" and "clean up safe leftovers without asking?", because today they answer the same question the same way on every run.
Currently, merge mode is a per-run flag (`--auto-merge`, default `safe`), a READY item parks `awaiting_merge` and waits for the owner, the next PICK in the same coordinator session stops `same_session` unless `--same-session` is passed (never persisted), and `/setup` configures none of this.
This causes repeated owner prompts, and a repo behaves differently depending on who starts the run.
Success looks like: a repo whose profile says `merge: auto`, `after_merge: continue`, `cleanup: auto` auto-merges a READY item through the unchanged `gate-eval`, closes it out with no question, and picks the next item in the same session. An unset repo behaves exactly as today.

## Design decisions
- decision: where the profile is read and written (Phase 2.7 T2 — a new script)
  chosen: a new `loomwright/scripts/automation-profile.sh get|set|warn` that derives the slug by running `resolve-egress-config.sh` and reading its `REPO_SLUG=` line (the way `setup-routing.sh`'s `egress_key REPO_SLUG` already does), and writes jq + temp file + `mv`
  rejected: extend `resolve-egress-config.sh` / `egress.json` with the automation keys — blast radius: no (egress consent and destination resolution would change for every telemetry/webhook/provider caller); reversibility: partial
  rejected: a second hand-written slug parser in the new script — fits the stack: yes, but it adds a third copy of the origin-URL normalisation that `resolve-egress-config.sh` owns (reversibility: no, two parsers drift)
  evidence: `grep -n "egress_key()" scripts/setup-routing.sh` → `( cd "$REPO" 2>/dev/null && bash "$EGRESS_RESOLVER" 2>/dev/null ) | sed -n "s/^$1=//p"`; `resolve-egress-config.sh` §"Repo slug" normalises `git@host:o/r`, `https://host/o/r(.git)` to `owner/repo`, else `local:<basename>`
  revisit when: a third user-scope store keyed by slug appears. Note: since the first plan, the merge-overlap policy store (`~/.claude/loomwright/merge-overlap/policy/<owner__repo>.json`, `automate-lanes.d/overlap.sh` `_lanes_ov_dir` / `_lanes_ov_slug`) landed as a second one with its own GitHub-only slug parser; it is NOT folded into this profile (its key is not in the requirement's list and `merge-overlap-policy set` owns it). A shared slug library is a follow-up, named in the changelog fragment.
  status: confirmed
- decision: where the policy keys live (Phase 2.7 T4 — a cross-cutting config layer)
  chosen: user scope only, `~/.claude/loomwright/automation.json` `{"schema_version":1,"repos":{"<owner/repo>":{…}}}`. A repo-relative file is never read for `merge`, `after_merge`, `cleanup`, `required_reviews` or `trust_unprotected`. Missing / unreadable / malformed / unknown value / `local:` or empty slug ⇒ every key's default (fail toward safe). The store directory resolves per call in the order the merge-overlap store already uses (`automate-lanes.d/overlap.sh` `_lanes_ov_dir`): (1) `$LOOMWRIGHT_AUTOMATION_PROFILE_DIR` when non-empty (the test seam); (2) under `HERMETIC_TEST_ENV=1`, `$HERMETIC_SHIM_DIR/automation` (not a directory ⇒ unavailable: `get` prints defaults, `set` refuses — never `$HOME`); (3) `$HOME/.claude/loomwright` (empty `HOME` ⇒ unavailable). So no test can read or write the developer's real profile.
  rejected: `.supervisor/config.json` keys — fits the stack: yes; but a repo-relative file lets a cloned repo grant itself auto-merge (red-team-hardening item 02's reason for moving consent to user scope), which contradicts the owner decision "one source of truth, per repo, in user scope"
  evidence: requirement §Design (owner decisions 2026-12-05); CLAUDE.md §"Telemetry System" "a repo-relative file can at most *request*, never grant"
  revisit when: never without an owner decision (this is the trust boundary)
  status: confirmed
- decision: what this PR does with `ignore_checks`, `required_checks` and `auto_gates`, whose readers (`checks-rollup.sh`, `review-heal-next-step.sh`, `gate-auto.sh`) read `.supervisor/config.json` and are outside Touches
  chosen: store now, wire later. The profile accepts, validates and reports these three keys. `get` prints them with a `(not yet read: …)` note, and the `/setup automate` part says plainly that the drain, the gate's condition 5 and `gate-auto.sh` still read `.supervisor/config.json` for them. A follow-up item wires the readers. `checks-rollup.sh`, `review-heal-next-step.sh` and `gate-auto.sh` are NOT modified.
  rejected: wire now with the profile as the only source — blast radius: no (3 more scripts + their tests, and it changes item 093301's shipped `config.json` `ignore_checks`)
  rejected: wire now with "safer source wins" per key — blast radius: no (same widening, per-key precedence rules)
  evidence: owner answer at LP-CLARIFY (2026-12-13): "Store now, wire later (Recommended)"
  revisit when: the follow-up item that wires the three readers is planned
  status: confirmed
- decision: how the two new gate checks are numbered (the gate is documented as "ALL EIGHT conditions" in CLAUDE.md, `SKILL.md` §10's heading, `modes-and-merge-gate.md` and `automate-helpers.sh`'s header)
  chosen: no new numbered condition. `required_reviews` is a second half of condition 3 (reviews) — "3b", evaluated right after condition 3's `reviewDecision` + threads check; the profile's `merge: never` is a pre-check evaluated right after the gate-owned key refusal and before condition 1, the way `ctx_carries_gate_owned_key` is not a numbered condition. The count stays eight everywhere.
  rejected: conditions 9 and 10 — blast radius: no (every "eight" claim in CLAUDE.md, `SKILL.md`, `modes-and-merge-gate.md`, `helpers.md` and the helper header changes, for checks that belong to condition 3's subject and to the pre-check slot); reversibility: partial
  evidence: `grep -n "8 conditions\|ALL EIGHT" loomwright/skills/automate-loop/SKILL.md loomwright/skills/automate-loop/modes-and-merge-gate.md CLAUDE.md` at base `529373f7`
  revisit when: a reviews check grows beyond condition 3's live review read
  status: confirmed

## Acceptance Criteria

**The profile (`automation-profile.sh`)**
- [ ] AC1 — Given a repo with origin `owner/repo`, when the owner runs `automation-profile.sh set <repo_root> merge=auto after_merge=continue cleanup=auto required_reviews=2 trust_unprotected=true auto_gates=false 'ignore_checks=["deploy-preview"]' 'required_checks=["ci"]' --by setup`, then `~/.claude/loomwright/automation.json` holds `.schema_version == 1` and `.repos["owner/repo"]` with exactly those values (arrays as JSON arrays, the integer as a number, booleans as booleans). Each key is optional: `merge` ∈ `never|ask|auto` (absent ⇒ `ask`), `after_merge` ∈ `stop|continue` (absent ⇒ `stop`), `cleanup` ∈ `ask|auto` (absent ⇒ `ask`), `ignore_checks` and `required_checks` are arrays of non-empty check names, `required_reviews` is an integer ≥ 0 (absent ⇒ 0), `trust_unprotected` is a bool (absent ⇒ false), `auto_gates` is a bool. `coordinator_model` and `cheap` are NOT keys: `set` refuses them.
- [ ] AC2 — Given that file, when `automation-profile.sh get <repo_root>` runs, then it prints one `<key>: <value> (source: profile|default)` line per key in a fixed order and exits 0. `get <repo_root> <key>` prints only that key's value line. `get <repo_root> <key> --value` prints the bare value (the form scripts read). `ignore_checks`, `required_checks` and `auto_gates` lines carry the note `(not yet read: the drain, gate and gate-auto read .supervisor/config.json for this key)`.
- [ ] AC3 — Given a malformed `automation.json` (not JSON, wrong `schema_version`, `.repos` not an object), OR an unknown value for a key (e.g. `merge: "yes"`), OR a repo whose slug does not resolve to `owner/repo` (no origin, a `local:` slug), when `get` runs, then it prints the default for EVERY key (source `default`) plus exactly one named advisory line (`automation_profile_malformed — …` / `automation_profile_invalid_value <key> — …` / `automation_profile_no_slug — …`), and exits 0.
- [ ] AC4 — Given any `set` call with an unknown key, an invalid value, `--by` other than `setup|studio|owner`, or an unresolvable slug, when it runs, then it exits 1, prints one stderr line `automation_profile_refused <key|--by|slug> — <why>`, and leaves `automation.json` and `automation.log` byte-identical (a test compares checksums before and after).
- [ ] AC5 — Given a valid `set`, when it writes, then it writes a temp file in the same directory and `mv`s it over the target (a test asserts no partial file is left and that a pre-existing malformed file is refused, not overwritten). It keeps every other repo's entry and every other key of this repo, and appends exactly one line per CHANGED key to `~/.claude/loomwright/automation.log` in the form `<utc ISO-8601 Z> <owner/repo> <key>: <old|unset> → <new> by <by>`. A `set` that changes nothing writes no log line.

**What `/automate` does with it**
- [ ] AC6a — Given a NEW run, when the coordinator writes its `## Run Config` at INIT, then the mode line reads `- mode: safe (source: default) | …` when the owner gave no mode flag, and `- mode: <mode> (source: flag) | …` when `/automate` received `--auto-merge` or `--mode`. Likewise, `trust_unprotected: true (source: flag)` appears only with `--trust-unprotected`; otherwise it reads `trust_unprotected: false (source: default)`. The coordinator passes `--mode` / `--trust-unprotected` to `automate-next-step.sh` ONLY when the owner gave them, never a default `--mode safe` (owners: the `run-file.md` template line and `skills/automate-loop/SKILL.md` §"Coordinator loop — run next-step; do the one instruction; report the result" step 3 "Flags", both in Subtask 3).
- [ ] AC6 — Given profile `merge: auto` and a run whose `## Run Config` names no explicit mode (no `--mode` / `--auto-merge` on the command and a mode line `- mode: safe (source: default)`), when PICK runs under the run lock, then the run's mode becomes `auto-merge` and the line is rewritten in place to `- mode: auto-merge (source: profile)`. With `--mode safe` (or a mode line `(source: flag)`, or a legacy mode line with no `(source: …)` marker) the mode is never raised, and the line reads `(source: flag)` or stays unchanged (legacy). `ns_mode` / `ns_trust` strip the ` (source: …)` suffix before comparing.
- [ ] AC7 — Given `merge: auto` or `merge: ask` and a run started with `--mode safe`, when the item reaches READY, then it parks `awaiting_merge` (no merge), and a later `--merge-parked <run_id>` merges it through `gate-eval` (one test case each for `ask` and `auto`).
- [ ] AC8 — Given `merge: never`, when an item reaches READY, then it parks `awaiting_merge`. `--merge-parked <run_id>` refuses with `merge_disabled_by_profile` (exit 2, nothing written), and a run with `--auto-merge` / `--mode auto-merge` (or a Run Config mode `auto-merge`) on that repo is refused at PICK with `merge_disabled_by_profile` (exit 2, nothing written). One test case each. Also, defence in depth: `gate-eval` itself parks `PARK: merge_disabled_by_profile` when the profile reads `merge: never` (a pre-check right after the gate-owned key refusal, before condition 1; not a numbered condition — the gate stays eight conditions).
- [ ] AC9 — Given `merge: auto` (and on `--merge-parked`), when the gate runs, then the merge still happens only through `gate-eval` with every condition re-read live at merge time (item 093301's all-checks condition included). A gate PARK under the profile writes the same park lines as a PARK under the flag today (an existing gate-PARK test re-run with the profile set shows the same `parked awaiting_merge … — gate-eval PARK: <reason>` line).
- [ ] AC10 — Given profile `required_reviews: N` (N ≥ 1), when `gate-eval` runs, then as condition 3's second half (3b, right after the `reviewDecision` + threads check; no new numbered condition, the gate stays eight) it reads the PR's reviews and author fresh (`gh pr view <url> --json author,reviews`, or `gh api repos/<o>/<r>/pulls/<n>/reviews --paginate` plus the author). For each distinct non-author account it takes that account's latest review among `APPROVED|CHANGES_REQUESTED|DISMISSED`, and counts the account when that state is `APPROVED` and the review's commit is the live head. Fewer than N ⇒ `PARK: required_reviews_unmet <have>/<N>`; an unreadable or malformed read ⇒ `PARK: reviews_unreadable`. N absent or 0 ⇒ no read at all (existing gate tests stay byte-identical). The condition only adds: condition 3 (`reviewDecision`) and branch protection still apply. The gate reads N from the profile itself, and a `ctx.json` carrying `required_reviews` parks `ctx_carries_gate_owned_key`.
- [ ] AC11 — Given profile `trust_unprotected: true`, when condition 4 finds no enforceable protection (a 404, or GitHub Free's paid-plan 403), then it holds as with `--trust-unprotected`. Condition 6 (`high_risk_diff`) still parks. The gate reads the key from the profile itself, `--trust-unprotected` keeps working, and the Run Config's `trust_unprotected:` field records `(source: flag|profile|default)`.
- [ ] AC12 — Given profile `after_merge: continue` and a previous item whose `## Queue` row is checked off as merged (`- [x] <item>` with no `# skipped:` / `# abandoned:` comment) in this coordinator session, when the next `--start pick` runs without `--same-session`, then it picks the next item and writes ONE line `same-session: continuing <N> in session <sid> (profile after_merge: continue)`, still bounded by `--limit`. With `after_merge: stop` (or absent), or a previous item that was skipped / abandoned, the `same_session` stop is unchanged. The run lock is released at the same points as today, and `--merge-parked` still never picks.
- [ ] AC13 — Given profile `cleanup: auto`, when the driver settles a close-out (every driver `closeout-settle` call of the plain form, five in all: RECONCILE's merged close-out, RECONCILE's `--record-marker` re-settle, `superseded`, `sync`, `merge-closeout`), then it calls `closeout-settle … --cleanup auto`. With `cleanup: ask` or absent it passes `--cleanup ask` (today's default). The leftover gate's own `--cleanup auto --only-step` call is unchanged. The detached merge watcher (the close-out after an owner's hand merge on a `merge: ask|never` repo) gets the same value: `ns_watch_launch` appends `--cleanup auto` to its `automate-merge-watch.sh` launch line and to the `NEXT_STEP_WATCH_CMD` seam call ONLY when the profile reads `cleanup: auto` (`automate-merge-watch.sh` already parses `--cleanup auto|ask` and passes it to `closeout-settle`, so it needs no edit; under the default the launch line and the seam arguments are byte-identical to today).
- [ ] AC14 — Given profile `merge: auto`, when `automate-helpers.sh init-check --parallel N` runs (any N, without `--auto-merge`), then it prints `ok` on stdout unchanged and ONE stderr line `profile merge: auto does not apply to lanes — this --parallel run is safe`. `--auto-merge` with `--parallel` is still refused `auto_merge_with_parallel`. A lane's driver never reads the profile's `merge`, `after_merge` or `trust_unprotected`.

**`/setup automate`**
- [ ] AC15 — Given the plugin, when the owner runs `/setup automate`, then the module shows the effective profile for this repo with sources (`automation-profile.sh get`) and walks through each key, writing only via `automation-profile.sh set <root> <key>=<value> --by setup` after an explicit confirm. A bare `/setup` dashboard shows an `automate` row derived by `setup-status.sh`.
- [ ] AC16 — Given `merge: auto`, no required checks that actually take effect (neither `.supervisor/config.json` `required_checks` — the key the drain and the gate still read, Design decision 3 — nor the base branch's protected required checks from `drain-gh-read.sh required-checks`), and a base branch with no enforceable protection, when `/setup` status (`setup-status.sh`) runs with `--network`, then the `automate` row reads `partial` with the fix line `/setup automate` and a detail naming the condition (from `automation-profile.sh warn <root>`, which reuses `drain-gh-read.sh required-checks`). Offline, the row reads `unknown` with the `--network` fix. The profile's own `required_checks` (stored, not yet read) NEVER clears the flag: a `test-setup-status.sh` case sets profile `required_checks: ["ci"]`, `merge: auto` and an unprotected base, and asserts the row is still `partial`.
- [ ] AC17 — Given the new module, when `bash loomwright/scripts/test-setup-module-registry.sh` and `bash loomwright/scripts/test-setup-status.sh` run, then both pass. `automate` is a Pattern 2 registry row in `skills/setup/SKILL.md`, in `commands/setup.md`'s Parameters list, Usage block, parts list and Constraints write-class list, in `docs/command-parts/setup/dashboard.md`'s table, in `docs/command-parts/agent-help/more.md` and in README's Optional integrations sentence. The `commands/setup.md` frontmatter `subcommands:` / `effect_by:` name it, and `loomwright/capabilities.json` is regenerated by `build-capabilities.sh` (Subtask 4, and again in Subtask 5 after its `commands/automate.md` edit, since the generator derives each command's `scripts` array from the `*.sh` names its text mentions). Only that generator-derived `scripts` listing names `automation-profile.sh`: the host-surface declaration stays with item 2026-12-05-093306 (a non-goal here), and the changelog fragment says so.
- [ ] AC18 — Given the grown `/setup` and `/automate` prompts, when `bash scripts/check-token-budget.sh` runs, then it passes: `.commands.setup`, `.skills.setup` and `.skills["automate-loop"]` (and `.commands.automate` if it grew) in `loomwright/docs/prompt-token-budgets.json` are raised to measured + ~10%, with the mirror rows in `ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets".

**Must not change**
- [ ] AC19 — Given the finished diff, when `grep -rn "gh pr merge --squash" loomwright/ | grep -viE "no |never |not "` runs, then every printed path is one of the sanctioned surfaces in `skills/automate-loop/invariants.md` (no new executor: `automation-profile.sh` never merges).
- [ ] AC20 — Given a repo whose `.supervisor/config.json` (or any repo-relative file) sets `merge`, `after_merge`, `cleanup`, `required_reviews` or `trust_unprotected`, when `get` and the driver run with no user-scope entry, then every key reads `default` and nothing turns on auto-merge, continue or auto-cleanup (a test plants those keys in `.supervisor/config.json`).
- [ ] AC21 — Given an unset repo (no `automation.json`, or no entry for the slug; the profile store resolves through `$LOOMWRIGHT_AUTOMATION_PROFILE_DIR` / the `HERMETIC_TEST_ENV=1` redirect to `$HERMETIC_SHIM_DIR/automation` before `$HOME`, so every existing driver, gate, lanes and setup-status case reads an empty store, and the new parts plant their profile through `LOOMWRIGHT_AUTOMATION_PROFILE_DIR` or a temp `HOME`, never the developer's real `~/.claude/loomwright/automation.json`; a `test-automation-profile.sh` case asserts that under `HERMETIC_TEST_ENV=1` with no shim dir a real `HOME` profile is NOT read), when the existing suites run (`test-automate-next-step.sh --all`, `test-automate-helpers.sh --all`, `test-automate-lanes.sh`), then they pass with no fixture change to their existing Run Config lines (`- mode: safe | limit: 5 | trust_unprotected: false` stays a legal legacy line, never rewritten).

- [ ] AC23 — Given the finished diff (after Subtask 5), when `bash scripts/ci-local.sh --affected` runs, then it exits 0, and every suite it lists as not covered is run directly and passes (requirement Validation 5).

**Validation evidence**
- [ ] AC22 — Given Validation step 6 (running system: a real repo with `merge: auto`, `after_merge: continue`, `cleanup: auto` and a two-item Queue), when it is run, then a committed evidence file `docs/evidence/per-repo-automation-profile.md` contains the commands, the run-file excerpts (first item merged through `gate-eval`, closed out with no question, the second item's `picked` line in the same session) and the declared line `Verdict: PASS for 2026-12-05-093304-per-repo-automation-profile-set-via-setup Validation 6` above its fenced output, and the PR body links to it. If the worker cannot run it (it needs a real repo and a real merge), the file says so plainly and carries no `Verdict:` line, so the `/automate` validation gate asks the owner to run or waive it. A PASS is never written without the run.

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## House Rules
> Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- Wording that carries a contract — a heading a gate greps for, a sentence that states a guarantee — is treated as an interface: renaming it is a change to that interface and its consumers move with it.
  - id: documentation-wording-that-carries-a-contract-a-heading-a-gate-greps-for-a-sentence-that-states-a-guarantee-is-treated-as-an-interface-renaming-it-is-a-change-to-that-interface-and-its-consumers-move-with-it
  - enforcement: advisory
  - category: documentation
  - check (data only, NOT executed by this reader): (none)
  - applies here: the §10 heading `## §10 — Trusted auto-merge gate (8 conditions, …)` (mirrored in `SKILL.md` and quoted by the loop inventory) is kept verbatim — the design decision keeps the count at eight so no heading is renamed.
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

## Scope widening
- loomwright/docs/command-parts/setup/automate.md
- loomwright/docs/command-parts/setup/dashboard.md
- loomwright/docs/command-parts/agent-help/more.md
- README.md
- loomwright/scripts/setup-status.sh
- loomwright/scripts/test-setup-status.sh
- loomwright/capabilities.json
- loomwright/scripts/test-automate-next-step.d/23-automation-profile.sh
- loomwright/scripts/test-automate-helpers.d/22-required-reviews.sh
- loomwright/scripts/test-automate-lanes.d/01-create-to-wait.sh
- loomwright/docs/result-schemas/automate-run.md
- loomwright/docs/loop-inventory/automate-loop.md
- docs/evidence/per-repo-automation-profile.md
- loomwright/skills/automate-loop/resume.md
- loomwright/skills/automate-loop/SKILL.md
- loomwright/skills/automate-loop/helpers.md
- decision: pending-coordinator (re-plan at base 529373f7: `helpers.md` is new since the 2026-12-13 re-gate; every other path above was released then)
- accepted: AUT-OVERLAP 2026-12-13

> Why each path: the `/setup automate` part file (CREATE; `commands/setup.md` keeps only a `See` line per module); the dashboard table, `more.md` and README are restating surfaces `test-setup-module-registry.sh` check S requires to name every module; `setup-status.sh` / `test-setup-status.sh` because `case_ac1_registry` requires one row per registry module (the AC16 flag comes from there); `capabilities.json` is generated from `commands/setup.md` frontmatter by `build-capabilities.sh`; the three test part files are where the Touches runners source their cases; `automate-run.md` is the Run Config template mirror of `run-file.md`; the loop inventory only if a new heading is added under `skills/automate-loop/` or `commands/automate.md`; the evidence file is Validation 6's (AC22); `resume.md` step 1 restates the `--merge-parked` refusal list that gains `merge_disabled_by_profile`; `SKILL.md` §"Coordinator loop" step 3 dictates which flags the coordinator passes (AC6a); `helpers.md`'s `gate-eval` row restates the gate-owned key list that gains `required_reviews`. Recorded in a `--parallel` lane (parallel: 3) for the coordinator's scope re-gate; no question was asked in the lane.

## Touched-file invariants

> Grounded at base `529373f7c3538fdf1f4b2582e1cc1ca6840e8664` (re-checked after the re-plan; every quoted anchor is present there). Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-helpers.sh`** (gate-eval) — keep: the gate-owned key refusal is checked FIRST, before any read: `for _ge_k in high_risk risk_reasons head_sha base review_decision` … `rules_gate rules_ok rules_check merge_overlap; do` → `echo "PARK: ctx_carries_gate_owned_key"; return 0` — extend this list with `required_reviews` (and `merge` if the gate reads it), never a second loop; condition 8 (`_ge_merge_overlap`, `_ge_ov_stored_mode`) and its `merge-overlap: …` notice line are untouched; the `gate_eval()` body is pinned by `GE_BODY_CKSUM="239070880 38954"` in `test-automate-helpers.sh` — any body change re-pins it in the same change with a one-line `# Re-pinned for per-repo-automation-profile: …` comment beside the previous re-pin comments (a gate change), never by deleting the pin; every PARK is `echo "PARK: <reason>"; return 0` (fail CLOSED, never crash, never non-zero); the `gh` reads use the `cmd || rc=$?` form (`pv="$("$GH" pr view "$url" --json headRefOid,baseRefName,statusCheckRollup 2>/dev/null)" || pv_rc=$?`) because `set -e` aborts on a failing plain assignment; condition 4 keeps `local trust; trust="$(J '.trust_unprotected')"` and `if [ "$protection_enforceable" != "true" ] && [ "$trust" != "true" ]; then` (the profile only ORs into `trust`); the header comment's PARK-reason list (`Every PARK reason from the pre-self-resolving gate is preserved verbatim:`) gains the new reasons; `gh pr merge --squash` stays executed only here. reuse: `"$GH"` / `"$JQ"` (never bare `gh`/`jq`), `_ge_pr_parts "$url"` for owner/repo/number, and the sibling lookup `"$(dirname "$0")/<script>"` (as `rbb_bin="$(dirname "$0")/resolve-base-branch.sh"`) to call `automation-profile.sh` — never PATH. mirror: the `ctx.json` shape stays the six loop-owned keys the driver writes (`'{drain_result: $dr, termination_reason: $tr, ready_sha: $rs, trust_unprotected: $tu, review_heal_result_path: $rp, supervisor_result_path: $sp}'` in `automate-next-step.sh`). pinned by: `test-automate-helpers.d/05-gate-eval.sh` (`PARK: unprotected_branch`), `test-automate-helpers.d/07-rules-gate.sh` (`for K in rules_gate rules_ok rules_check; do`), `test-automate-helpers.d/06b-overlap-gate.sh` (condition 8), and `test-automate-helpers.sh`'s `GE_BODY_CKSUM` (`gate_eval() body unchanged`).
- **`loomwright/scripts/automate-next-step.sh`** — keep: `ns_mode() { if [ -n "$MODE" ]; then echo "$MODE"; else local m; m="$(ns_kv "$CFG" mode)"; echo "${m:-safe}"; fi; }` semantics (the flag wins, else the Run Config, else `safe`) with the ` (source: …)` suffix stripped; `ns_trust`'s `case "$(ns_kv "$CFG" trust_unprotected)" in true) echo true ;; *) echo false ;; esac` (strip first; anything but `true` is false); the one-item-per-session rule (`if [ "$SAMESESS" != 1 ]; then NS_SS_P="$p_item"`, `ns_lane && return 1`) with `after_merge: continue` as one more "go on" branch beside `--same-session`; exit-2 refusals write nothing (pattern: `cheap_flags_conflict — --cheap and --no-cheap on one command`, `ns_mp_refuse "merge_parked_in_lane`); "The run file is written ONLY through automate-helpers.sh `runfile-write`" — a Run Config rewrite follows `ns_cheap_cfg`'s awk + `runfile-write` form under the held PICK lock, and `--merge-parked` "never writes `## Run Config` (the run stays `mode: safe`)". reuse: `ns_kv`, `ns_section`, `ns_lane`, `ns_progress`/`ns_once`, and `automation-profile.sh get <root> <key> --value` (sibling lookup beside `$H`). mirror: `closeout-settle` takes `[--cleanup auto|ask]` (`automate-trail.d/closeout-settle.sh` header) — every driver call `bash "$H" closeout-settle "$RF" "$ITEM" --pr "$PR" ${SID:+--session-id "$SID"}` gains `--cleanup <value>`. pinned by: `test-automate-next-step.d/18-same-session.sh` (`same-session: continuing $P18_B in session $P_SID (owner passed --same-session)`), `test-automate-next-step.d/13-merge-parked-lib.sh` (`grep -qx -- '- mode: safe | limit: 5 | trust_unprotected: false'`), `test-automate-next-step.d/13b-merge-parked-pins.sh` (`ns_lane && { ns_mp_refuse "merge_parked_in_lane`).
- **`loomwright/scripts/automate-lanes.d/notify-guards.sh`** (`lanes_init_check`) — keep: stdout is exactly one `ok` or `refuse: <reason>` line (`if [ "$am" = 1 ]; then echo "refuse: auto_merge_with_parallel"; return 1; fi`, then `echo ok`); the profile line goes to stderr only. pinned by: `test-automate-lanes.d/01-create-to-wait.sh` (`"ok|ok|refuse: auto_merge_with_parallel|refuse: parallel_out_of_range|:0"`).
- **`loomwright/scripts/test-automate-next-step.sh`** / **`loomwright/scripts/test-automate-helpers.sh`** — keep: the part maps are the one registry — `TNS_PARTS="01-golden-idem-gates` / `TNS_GROUPS="1=01-golden-idem-gates` and `TAH_PARTS` / `TAH_PREREQ` / `TAH_GROUPS="1=01-config` (a gate part that uses the stub-gh harness declares `22-required-reviews:05-gate-eval-harness` in `TAH_PREREQ`, as `06b-overlap-gate:05-gate-eval-harness` does, and is sourced by a `tah_run 22-required-reviews && . "$TAH_D/22-required-reviews.sh"` line). A new part joins an EXISTING group (a new group needs a new pool entry file); `part-groups-lib.sh` fails a part in no group.
- **`loomwright/scripts/setup-status.sh`** — keep: one row per Pattern 2 registry module, emitted with `row <module> <state> "<detail>" "<fix>" <fix_kind>` (as `row base-branch unknown "setup-base-branch.sh status gave no headline" "/setup base-branch status" runnable`); network reads only under `--network`. pinned by: `test-setup-status.sh` (`case_ac1_registry`).
- **`loomwright/scripts/test-automate-lanes.d/01-create-to-wait.sh`** — keep: the init-check case table compares STDOUT only (`"ok|ok|refuse: auto_merge_with_parallel|refuse: parallel_out_of_range|:0"`); the new `merge: auto` case plants the profile under the test's own `HOME` and asserts the stderr line separately, never folding it into that string. pinned by: itself (`check "E1 --parallel 2 --auto-merge refused"`).
- **`loomwright/scripts/test-setup-status.sh`** — keep: `case_ac1_registry` (rows = the registry's modules, in order, once each) and the one-row registry seam `LOOMWRIGHT_SETUP_REGISTRY`; the new `automate` cases run against a one-row copy of the registry, as the other per-module cases do (`registry_modules() { # <registry file> — the Pattern 2 module ids, in order`).
- **`loomwright/scripts/test-setup-module-registry.sh`** — keep: check D (`the dashboard's top-level question keeps exactly four options`) and the M mutation controls stay `gated on non-empty + differs`; the module list is read from the registry (`registry_modules() { registry_rows "$1"`), never hard-coded — so no edit is expected; touch it only if a mutation control must name the new row.
- **`loomwright/capabilities.json`** — generated by `bash loomwright/scripts/build-capabilities.sh` from command frontmatter; regenerate, never hand-edit (`build-capabilities.sh` fails CLOSED without `effect`, `needs`, `exclusive`, `subcommands`, `flags`).
- **`loomwright/commands/setup.md`** — keep: frontmatter `subcommands: [observability, memory, rules, statusline, base-branch, providers, telemetry, notifications, webhook, beads, mysql-mcp, help]` and `effect_by:` (extend both with `automate`, `automate: local-write`); the `<!-- index-only:begin -->` parts list and the `<!-- split:begin ../docs/command-parts/setup/<part>.md -->` / `See` form. pinned by: `test-setup-module-registry.sh` (P/U/H/N/S/C/D checks), `build-capabilities.sh` (fails CLOSED without the frontmatter keys).

## Closed enumerations touched

> Sibling grep at base `529373f7`: `grep -rnF '<value>' --exclude=CHANGELOG.md --exclude-dir=.supervisor --exclude-dir=.git .` → `unprotected_branch` 61 hits in 15 files; `protection_unreadable` 78 hits in 11 files; `rules_ok rules_check` 45 hits in 4 files; `auto_merge_with_parallel` 75 hits in 12 files (most hits are tests, fixtures, evidence and the changelog-adjacent docs that assert one case each; the closed lists among them are the ones named below).

- **`required_reviews_unmet`, `reviews_unreadable`, `merge_disabled_by_profile`** (gate PARK reasons; sibling: `unprotected_branch` / `protection_unreadable`) — must be named in:
  - `loomwright/scripts/automate-helpers.sh` — the header's PARK-reason inventory (`Every PARK reason from the pre-self-resolving gate is preserved verbatim:` … `New reasons added by …`) — extend.
  - `loomwright/skills/automate-loop/modes-and-merge-gate.md` — §10's condition list (condition 3 / 4 paragraphs name their PARK reasons) — extend.
  - `loomwright/docs/loop-inventory/automate-loop.md` — rows quote prose anchors; extend only if a new heading or a new quoted anchor is added.
  - `docs/evidence/trust-unprotected-private-free.md` — a historical evidence file — no change: it records a past run, not a list.
  - `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh`, `loomwright/scripts/test-automate-next-step.d/02-branches.sh` — tests asserting specific reasons — no change: they assert one case each, not a closed list (new cases go in the new part files).
- **`required_reviews`** (gate-owned ctx key; sibling: `rules_check`) — must be named in:
  - `loomwright/scripts/automate-helpers.sh` — `rules_gate rules_ok rules_check merge_overlap; do` (the refusal loop) and the header's `GATE-OWNED KEYS — REFUSED, NEVER TRUSTED` list (which at base still ends `` `rules_ok`, `rules_check`. `` without `merge_overlap` — add both) — extend.
  - `loomwright/skills/automate-loop/modes-and-merge-gate.md` — the `**GATE-OWNED KEYS — REFUSED, NEVER TRUSTED.**` sentence (at base it also lacks `merge_overlap`, which condition 8's own paragraph names — add both) — extend (Subtask 5).
  - `loomwright/skills/automate-loop/helpers.md` — the `gate-eval` row's gate-owned key list restates the same list — extend with `required_reviews` (and `merge_overlap`) (Subtask 5; Scope widening).
  - `loomwright/scripts/test-automate-helpers.d/07-rules-gate.sh` — `for K in rules_gate rules_ok rules_check; do` — no change: it covers the rules keys; the new key's refusal test goes in `22-required-reviews.sh`.
- **`merge_disabled_by_profile`** (driver exit-2 refusal; sibling grep `grep -rnF 'merge_parked_parallel_parent' --exclude=CHANGELOG.md --exclude-dir=.git loomwright`) — must be named in:
  - `loomwright/scripts/automate-next-step.sh` — the header's `merge-parked` STEPS row listing its refusals and the `--merge-parked` USAGE paragraph — extend (Subtask 3).
  - `loomwright/docs/result-schemas/automate-run.md` — §"Entry points": the `--merge-parked` bullet's refusal list and the `--start pick` bullet's exit-2 refusals (the new PICK-time refusal) — extend (Subtask 3).
  - `loomwright/skills/automate-loop/resume.md` — step 1 `**Refusals, exit 2, nothing written:** `merge_parked_in_lane` …` — extend (Subtask 5; Scope widening).
  - `loomwright/commands/automate.md` — the `--merge-parked` / `--auto-merge` flag rows — extend (Subtask 5).
  - `loomwright/docs/loop-inventory/automate-loop.md` — row AL-613's outcome column restates the `--merge-parked` refusal list verbatim (`merge_parked_in_lane` / `merge_parked_parallel_parent` / `merge_parked_not_awaiting_merge` … / `merge_parked_state_changed`) — extend (Subtask 5).
  - `loomwright/scripts/test-automate-next-step.d/13-merge-parked-lib.sh` — asserts individual refusals — no change: not a closed list (the new refusal's case is in `23-automation-profile.sh`).
- **`(source: flag|profile|default)`** (new Run Config field form; sibling: `trust_unprotected: false`) — must be named in `loomwright/skills/automate-loop/run-file.md` (`- mode: safe|auto-merge | limit: 5 | trust_unprotected: false`) and `loomwright/docs/result-schemas/automate-run.md` (the same template line) — extend both in the same change.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-automation-profile.sh` — invalid value refused, nothing written | delete `automation_profile_refused` in `loomwright/scripts/automation-profile.sh` (the refusal line of `set`'s value validation, which exits 1 before any write) |
| `test-automation-profile.sh` — malformed file ⇒ defaults + advisory | flip `automation_profile_malformed` → `automation_profile_ok` in `loomwright/scripts/automation-profile.sh` |
| `test-automate-helpers.d/22-required-reviews.sh` — 1 of 2 approvals ⇒ `PARK: required_reviews_unmet 1/2` | delete `echo "PARK: required_reviews_unmet` in `loomwright/scripts/automate-helpers.sh` |
| `test-automate-helpers.d/22-required-reviews.sh` — ctx carrying `required_reviews` refused | flip `rules_check merge_overlap required_reviews` → `rules_check merge_overlap` in `loomwright/scripts/automate-helpers.sh` |
| `test-automate-helpers.d/22-required-reviews.sh` — profile `trust_unprotected: true` on a paid-plan 403 holds condition 4, high-risk still parks | delete the profile-trust OR line in `loomwright/scripts/automate-helpers.sh` condition 4 |
| `test-automate-next-step.d/23-automation-profile.sh` — `merge: auto` + no mode ⇒ `- mode: auto-merge (source: profile)` | flip `auto-merge (source: profile)` → `safe (source: default)` in `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/23-automation-profile.sh` — `merge: auto` + `--mode safe` ⇒ `- mode: safe (source: flag)`, never raised, and the item parks `awaiting_merge` | delete the `(source: default)` guard in the PICK-time mode raise of `loomwright/scripts/automate-next-step.sh` (so any mode line is raised) |
| `test-automate-next-step.d/23-automation-profile.sh` — `merge: auto` + a legacy mode line with no `(source: …)` marker ⇒ line unchanged, mode not raised | treat a marker-less mode line as `(source: default)` in the PICK-time mode raise of `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/23-automation-profile.sh` — the INIT template (the coordinator writes the INIT `## Run Config` from it; no script writes that line) names `- mode: <mode> (source: flag\|default)` and `SKILL.md` step 3 says pass `--mode` only when the owner gave one (a doc-mirror grep case, as `07-doc-mirror` does) | delete ` (source: default)` from the template line in `loomwright/skills/automate-loop/run-file.md` |
| `test-setup-status.sh` — profile `required_checks` set, `merge: auto`, unprotected base ⇒ `automate` row still `partial` | let a profile `required_checks` count as effective in `automation-profile.sh warn` (`loomwright/scripts/automation-profile.sh`) |
| `test-automate-next-step.d/23-automation-profile.sh` — `merge: never` + `--merge-parked` refused | delete `merge_disabled_by_profile` refusal line in `ns_merge_parked` of `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/23-automation-profile.sh` — `after_merge: continue` ⇒ next PICK proceeds | delete `(profile after_merge: continue)` note assignment in `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/23-automation-profile.sh` — `cleanup: auto` ⇒ sync's `closeout-settle` gets `--cleanup auto` | delete `--cleanup` argument on the sync `closeout-settle` call in `loomwright/scripts/automate-next-step.sh` (the call in the `sync` step) |
| `test-automate-next-step.d/23-automation-profile.sh` — `cleanup: auto` ⇒ the merge-watch launch (seam) carries `--cleanup auto` | delete the `--cleanup auto` append in `ns_watch_launch` of `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/23-automation-profile.sh` — `merge: never` + `--auto-merge` refused at PICK | delete the PICK-time `merge_disabled_by_profile` refusal line in `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/23-automation-profile.sh` — skipped previous item keeps the `same_session` stop under `after_merge: continue` | delete the `# skipped:` / `# abandoned:` exclusion in the `after_merge: continue` branch of `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/23-automation-profile.sh` — planted `.supervisor/config.json` `merge: auto` ignored | make the store-file resolver (the `$LOOMWRIGHT_AUTOMATION_PROFILE_DIR` → hermetic → `$HOME/.claude/loomwright` resolution) return `$root/.supervisor/config.json` in `loomwright/scripts/automation-profile.sh` |
| `test-automate-helpers.d/22-required-reviews.sh` — unreadable reviews ⇒ `PARK: reviews_unreadable` | delete `echo "PARK: reviews_unreadable` in `loomwright/scripts/automate-helpers.sh` |
| `test-automate-helpers.d/22-required-reviews.sh` — profile `merge: never` ⇒ `PARK: merge_disabled_by_profile` | delete `echo "PARK: merge_disabled_by_profile` in `loomwright/scripts/automate-helpers.sh` |
| `test-automation-profile.sh` — one log line per changed key, none on a no-op `set` | delete the `automation.log` append line in `loomwright/scripts/automation-profile.sh` |
| `test-automate-helpers.d/22-required-reviews.sh` — an approver whose latest review is CHANGES_REQUESTED is not counted | flip the latest-state-per-reviewer selection to the first state (`last` → `first`) in the reviews count of `loomwright/scripts/automate-helpers.sh` |
| `test-automate-helpers.d/22-required-reviews.sh` — the PR author's own approval is not counted | delete the author filter (`select(.author.login != $author)` or its equivalent) in the reviews count of `loomwright/scripts/automate-helpers.sh` |
| `test-automate-helpers.d/22-required-reviews.sh` — an approval on a commit other than the live head is not counted | delete the commit == live-head comparison in the reviews count of `loomwright/scripts/automate-helpers.sh` |
| `test-automate-helpers.d/22-required-reviews.sh` — 2 distinct non-author approvals hold (no park) | flip `-lt "$need"` → `-le "$need"` in the reviews-count comparison of `loomwright/scripts/automate-helpers.sh` |
| `test-automation-profile.sh` — `HERMETIC_TEST_ENV=1` with no shim dir never reads a planted `$HOME` profile | flip the `HERMETIC_TEST_ENV` branch's unavailable return to fall through to `$HOME/.claude/loomwright` in `loomwright/scripts/automation-profile.sh` |
| `test-automation-profile.sh` — no origin / `local:` slug ⇒ defaults + `automation_profile_no_slug` | delete `automation_profile_no_slug` in `loomwright/scripts/automation-profile.sh` |
| `test-automation-profile.sh` — `merge: "yes"` ⇒ defaults + `automation_profile_invalid_value` | delete `automation_profile_invalid_value` in `loomwright/scripts/automation-profile.sh` |
| `test-automate-next-step.d/23-automation-profile.sh` — `cleanup: auto` ⇒ RECONCILE-merged, `--record-marker`, `superseded` and `merge-closeout` settles also get `--cleanup auto` (one case drives all four) | delete the `--cleanup` argument on any one of those four `closeout-settle` calls in `loomwright/scripts/automate-next-step.sh` |
| `test-setup-status.sh` — `merge: auto` + unprotected base ⇒ `automate` row `partial` | delete `row automate partial` in `loomwright/scripts/setup-status.sh` |
| `test-automate-lanes.d/01-create-to-wait.sh` — `merge: auto` + `--parallel 2` ⇒ `ok` + the stderr line | delete `profile merge: auto does not apply to lanes` in `loomwright/scripts/automate-lanes.d/notify-guards.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Profile reader/writer script + its test | AC1–AC5, AC20 (reader half) | 0 modify, 2 create | `skills/quality-checklist/SKILL.md` | LAUNCHABLE |
| 2 | Merge gate: `required_reviews`, profile trust, `merge: never` park | AC8 (gate half), AC9, AC10, AC11 (gate half), AC19 | 2 modify, 1 create | `skills/automate-loop/SKILL.md`, `skills/review-heal/SKILL.md` | BLOCKED (by #1) |
| 3 | Driver + lanes: mode/trust source, `merge: never` refusals, `after_merge`, `cleanup`, parallel line, Run Config docs | AC6a, AC6, AC7, AC8 (driver half), AC11 (Run Config half), AC12, AC13, AC14, AC20 (driver half), AC21 | 7 modify, 1 create | `skills/automate-loop/SKILL.md` | BLOCKED (by #1) |
| 4 | `/setup automate` module + status row + registry surfaces | AC15, AC16, AC17 | 9 modify, 1 create | `skills/setup/SKILL.md` | BLOCKED (by #1) |
| 5 | Engine docs, token budgets, changelog fragment, evidence file | AC18, AC22, AC23 (+ the doc halves of AC6–AC14) | 9 modify, 2 create | `skills/automate-loop/SKILL.md`, `skills/supervisor-readiness/SKILL.md` | BLOCKED (by #2, #3, #4) |

### Subtask Contracts

```yaml
# Subtask 1 — automation-profile.sh get|set|warn + test-automation-profile.sh (LAUNCHABLE)
provides:
  - {kind: "file", path: "loomwright/scripts/automation-profile.sh"}
  - {kind: "symbol", path: "loomwright/scripts/automation-profile.sh", name: "automation_profile_malformed"}
  - {kind: "symbol", path: "loomwright/scripts/automation-profile.sh", name: "automation.log"}
  - {kind: "file", path: "loomwright/scripts/test-automation-profile.sh"}
requires: []
lanes:
  - "loomwright/scripts/automation-profile.sh"
  - "loomwright/scripts/test-automation-profile.sh"
external_requires:
  - "jq, git and gh on PATH (already required by /automate)"

# Subtask 2 — gate-eval reads required_reviews / trust_unprotected / merge from the profile (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "required_reviews_unmet"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "reviews_unreadable"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "merge_disabled_by_profile"}
  - {kind: "file", path: "loomwright/scripts/test-automate-helpers.d/22-required-reviews.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-helpers.sh", name: "22-required-reviews"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/automation-profile.sh"}
lanes:
  - "loomwright/scripts/automate-helpers.sh"
  - "loomwright/scripts/test-automate-helpers.sh"
  - "loomwright/scripts/test-automate-helpers.d/22-required-reviews.sh"
external_requires: []

# Subtask 3 — driver + lanes + Run Config template mirror (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "merge_disabled_by_profile"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "profile after_merge: continue"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/notify-guards.sh", name: "profile merge: auto does not apply to lanes"}
  - {kind: "file", path: "loomwright/scripts/test-automate-next-step.d/23-automation-profile.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.sh", name: "23-automation-profile"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/run-file.md", name: "(source: flag|profile|default)"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/automate-run.md", name: "(source: flag|profile|default)"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/automate-run.md", name: "merge_disabled_by_profile"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/SKILL.md", name: "(source: flag)"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/automation-profile.sh"}
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/23-automation-profile.sh"
  - "loomwright/scripts/automate-lanes.d/notify-guards.sh"
  - "loomwright/scripts/test-automate-lanes.d/01-create-to-wait.sh"
  - "loomwright/skills/automate-loop/run-file.md"
  - "loomwright/docs/result-schemas/automate-run.md"
  - "loomwright/skills/automate-loop/SKILL.md"
external_requires: []

# Subtask 4 — /setup automate (BLOCKED by #1)
provides:
  - {kind: "file", path: "loomwright/docs/command-parts/setup/automate.md"}
  - {kind: "symbol", path: "loomwright/skills/setup/SKILL.md", name: "`automate`"}
  - {kind: "symbol", path: "loomwright/commands/setup.md", name: "## Module: automate"}
  - {kind: "symbol", path: "loomwright/scripts/setup-status.sh", name: "row automate"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/automation-profile.sh"}
lanes:
  - "loomwright/docs/command-parts/setup/automate.md"
  - "loomwright/commands/setup.md"
  - "loomwright/skills/setup/SKILL.md"
  - "loomwright/docs/command-parts/setup/dashboard.md"
  - "loomwright/docs/command-parts/agent-help/more.md"
  - "README.md"
  - "loomwright/capabilities.json"
  - "loomwright/scripts/setup-status.sh"
  - "loomwright/scripts/test-setup-status.sh"
  - "loomwright/scripts/test-setup-module-registry.sh"
external_requires: []

# Subtask 5 — engine docs, budgets, changelog fragment, evidence (BLOCKED by #2, #3, #4)
provides:
  - {kind: "file", path: "changelog.d/per-repo-automation-profile.md"}
  - {kind: "file", path: "docs/evidence/per-repo-automation-profile.md"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/modes-and-merge-gate.md", name: "required_reviews_unmet"}
  - {kind: "symbol", path: "loomwright/commands/automate.md", name: "automation-profile.sh"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/resume.md", name: "merge_disabled_by_profile"}
requires:
  - {from: "2", kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "required_reviews_unmet"}
  - {from: "3", kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "merge_disabled_by_profile"}
  - {from: "4", kind: "file", path: "loomwright/docs/command-parts/setup/automate.md"}
lanes:
  - "loomwright/commands/automate.md"
  - "loomwright/skills/automate-loop/modes-and-merge-gate.md"
  - "loomwright/skills/automate-loop/per-item-loop.md"
  - "loomwright/skills/automate-loop/resume.md"
  - "loomwright/skills/automate-loop/helpers.md"
  - "loomwright/docs/loop-inventory/automate-loop.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "changelog.d/per-repo-automation-profile.md"
  - "docs/evidence/per-repo-automation-profile.md"
  - "loomwright/capabilities.json"
external_requires:
  - "Validation 6 needs a real GitHub repo with a two-item Queue and a real merge (AC22); it may be left to the owner"
```

### File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| profile (1) | — | `loomwright/scripts/automation-profile.sh` (the one home for profile read/write/log and the AC16 warning), `loomwright/scripts/test-automation-profile.sh` | HIGH |
| gate (2) | `loomwright/scripts/automate-helpers.sh` (1326 — append to `gate_eval`: the single sanctioned merge executor owns every merge condition; the profile read itself lives in `automation-profile.sh`), `loomwright/scripts/test-automate-helpers.sh` (500 — registry line only) | `loomwright/scripts/test-automate-helpers.d/22-required-reviews.sh` | HIGH |
| driver (3) | `loomwright/scripts/automate-next-step.sh` (5514 — in-place edits to `ns_mode`, `ns_trust`, `ns_same_session_check`, `ns_merge_parked`, `ns_watch_launch`, the PICK Run Config write and the five plain `closeout-settle` calls; no new responsibility lands here: the profile logic is `automation-profile.sh`), `loomwright/scripts/test-automate-next-step.sh` (3238 — `TNS_PARTS`/`TNS_GROUPS` only), `loomwright/scripts/automate-lanes.d/notify-guards.sh` (191), `loomwright/scripts/test-automate-lanes.d/01-create-to-wait.sh` (812 — one case beside the E1/E3 init-check cases, the single home of init-check cases), `loomwright/skills/automate-loop/run-file.md` (91), `loomwright/docs/result-schemas/automate-run.md` (197), `loomwright/skills/automate-loop/SKILL.md` (351 — one sentence in step 3 "Flags"; the single home of the coordinator's flag-passing rule) | `loomwright/scripts/test-automate-next-step.d/23-automation-profile.sh` | HIGH |
| setup (4) | `loomwright/commands/setup.md` (323), `loomwright/skills/setup/SKILL.md` (296), `loomwright/docs/command-parts/setup/dashboard.md` (69), `loomwright/docs/command-parts/agent-help/more.md` (35), `README.md` (655 — one module name in the Optional integrations sentence and the Setup row), `loomwright/capabilities.json` (2432 — generated, never hand-edited), `loomwright/scripts/setup-status.sh` (604 — the single source of every dashboard row), `loomwright/scripts/test-setup-status.sh` (692 — the single home of setup-status cases), `loomwright/scripts/test-setup-module-registry.sh` (221 — only if a mutation control needs the new row) | `loomwright/docs/command-parts/setup/automate.md` | HIGH (test-setup-module-registry.sh MEDIUM) |
| docs (5) | `loomwright/capabilities.json` (re-generated after the `commands/automate.md` edit), `loomwright/commands/automate.md` (138), `loomwright/skills/automate-loop/modes-and-merge-gate.md` (65), `loomwright/skills/automate-loop/per-item-loop.md` (132), `loomwright/skills/automate-loop/resume.md` (72), `loomwright/skills/automate-loop/helpers.md` (one row: the gate-owned key list; 65 lines), `loomwright/docs/prompt-token-budgets.json` (83), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1065 — the budget mirror rows and the `/setup` question-gate inventory row live there), `loomwright/docs/loop-inventory/automate-loop.md` (813 — only on a new heading) | `changelog.d/per-repo-automation-profile.md`, `docs/evidence/per-repo-automation-profile.md` | HIGH (loop-inventory LOW) |

> **Validator-owned surfaces:** `check-doc-currency.sh`, `check-token-budget.sh`, `build-capabilities.sh` (`capabilities.json`), `test-setup-module-registry.sh` (dashboard / more.md / README), `test-setup-status.sh` (setup-status rows), `test-loop-inventory.sh` (loop inventory), `test-citation-drift.sh` (no new bare `file:N` citations), `check-prompt-history-refs.sh` (no history references added to `commands/`, `skills/`, `docs/command-parts/`). These are all folded into the map above; files scanned by `check-doc-currency.sh` may need updates if a count claim is touched (none is planned).

**Total estimated files:** 26 modify + 7 create

### File Overlap Detection

| Group A | Group B | Overlapping Files | Serialization Required |
|---------|---------|-------------------|----------------------|
| gate (2) | driver (3) | none | NO |
| gate (2) | setup (4) | none | NO |
| driver (3) | setup (4) | none | NO |
| docs (5) | any | none (5 reads the others' outputs to measure budgets) | YES (5 after 2, 3, 4) |

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-automation-profile.sh
- loomwright/scripts/resolve-egress-config.sh:124-150 — the slug derivation to reuse (run it, read `REPO_SLUG=`); `local:<basename>` counts as unresolvable here
- loomwright/scripts/setup-routing.sh:277-285 — `repo_slug` / `egress_key`: how a sibling already reuses the resolver
- loomwright/scripts/setup-base-branch.sh:1-40 — header: backup/parse-gate/atomic write conventions for a setup writer
- loomwright/scripts/drain-gh-read.sh:80-100 — `required_checks <owner> <repo> <base>`: reuse for `warn` (classic protection ∪ rulesets), never a new protection parser

### Pack 2
- check: bash loomwright/scripts/test-automate-helpers.sh --all
- loomwright/scripts/automate-helpers.sh:690-700 — the gate-owned key refusal loop (`rules_check merge_overlap; do`) to extend with `required_reviews`; the `merge: never` pre-check goes right after it
- loomwright/scripts/automate-helpers.sh:818-878 — condition 3 (reviewDecision + threads): the 3b reviews check goes at its end
- loomwright/scripts/automate-helpers.sh:880-930 — condition 4: OR the profile's `trust_unprotected` into `trust` (`local trust; trust="$(J '.trust_unprotected')"`)
- loomwright/scripts/automate-helpers.sh:440-447 and 556-597 — the GATE-OWNED KEYS header list and the PARK-reason inventory comment (now ending with condition 8's `New reason: merge_overlap.`) to extend
- loomwright/scripts/test-automate-helpers.sh:372-373, 411, 489-500 — `TAH_PARTS` / `TAH_PREREQ`, `TAH_GROUPS`, and the `GE_BODY_CKSUM` re-pin
- loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh:1-60 — the stub-gh harness the new part reuses

### Pack 3
- check: bash loomwright/scripts/test-automate-next-step.sh --part 23-automation-profile
- loomwright/scripts/automate-next-step.sh:745-760 — `ns_refresh` / `ns_mode` / `ns_trust` (strip the source suffix; profile when no flag)
- loomwright/scripts/automate-next-step.sh:1944-1990 — `ns_same_session_check` / `ns_same_session_stop`: add the `after_merge: continue` go-on branch
- loomwright/scripts/automate-next-step.sh:3292-3330 — `ns_cheap_write` / `ns_cheap_cfg`: the in-place Run Config line rewrite pattern to copy for the mode/trust source
- loomwright/scripts/automate-next-step.sh:4974-4990 — `ns_merge_parked` refusals: add `merge_disabled_by_profile`
- loomwright/scripts/automate-next-step.sh:4793 — sync's `closeout-settle` call; the other four plain calls are at 2357 (RECONCILE merged), 2381 (`--record-marker`), 3857 (`superseded`) and 5063 (`merge-closeout`): add `--cleanup <value>` to all five
- loomwright/scripts/automate-next-step.sh:981-990 — `ns_watch_launch`: append `--cleanup auto` under the profile
- loomwright/skills/automate-loop/SKILL.md:42 — step 3 "Flags": pass `--mode` / `--trust-unprotected` only when the owner gave them
- loomwright/scripts/automate-lanes.d/notify-guards.sh:134-152 — `lanes_init_check`
- loomwright/scripts/test-automate-next-step.sh:290-292 — `TNS_PARTS` / `TNS_GROUPS`: register the new part in an existing group

### Pack 4
- check: bash loomwright/scripts/test-setup-module-registry.sh && bash loomwright/scripts/test-setup-status.sh
- loomwright/skills/setup/SKILL.md:40-58 — Pattern 2 registry: add the `automate` row
- loomwright/commands/setup.md:1-10 — frontmatter `subcommands` / `effect_by`
- loomwright/commands/setup.md:71-83 — the per-module parts list
- loomwright/docs/command-parts/setup/dashboard.md:20-45 — the status table and the fixed four-option question (fold `automate` into an existing bucket)
- loomwright/docs/command-parts/setup/base-branch.md:1-34 — the closest module part to copy the shape from
- loomwright/scripts/setup-status.sh:490-512 — the base-branch row: the shape of the new `automate` row

### Pack 5
- check: bash scripts/ci-local.sh --affected
- loomwright/skills/automate-loop/resume.md:42 — step 1 `--merge-parked` refusal list: add `merge_disabled_by_profile`
- loomwright/skills/automate-loop/modes-and-merge-gate.md:22-72 — §10 (8 conditions): add 3b (reviews), the profile trust in condition 4, the `merge: never` pre-check, and `required_reviews` + `merge_overlap` in the GATE-OWNED KEYS sentence
- loomwright/skills/automate-loop/helpers.md:28 — the `gate-eval` row's gate-owned key list
- loomwright/commands/automate.md:60-75 — the flags table (`--auto-merge`, `--trust-unprotected`, `--same-session`, `--merge-parked`): name the profile as the default source
- loomwright/docs/prompt-token-budgets.json:1-83 — `.commands.setup`, `.skills.setup`, `.skills["automate-loop"]`
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:585-600 — §"Prompt Token Budgets" mirror rows
- changelog.d/README.md:14-30 — fragment format (a lane PR adds a fragment and never bumps)

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2 ──┐
Subtask 1 ──→ Subtask 3 ──┼──→ Subtask 5
Subtask 1 ──→ Subtask 4 ──┘
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 2 | Subtask 3 | none | NO |
| Subtask 2 | Subtask 4 | none | NO |
| Subtask 3 | Subtask 4 | none | NO |
| Subtask 5 | Subtask 2/3/4 | none (ordered by `requires`) | YES |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2, Subtask 3, Subtask 4 (parallel)
- **Batch 3:** Subtask 5 (after 2, 3, 4)
- **Recommended workers:** 3
- **Estimated batches:** 3

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/quality-checklist/SKILL.md` |
| 2 | `skills/automate-loop/SKILL.md` (§10 via `modes-and-merge-gate.md`), `skills/review-heal/SKILL.md` (§U1 reads) |
| 3 | `skills/automate-loop/SKILL.md` (`per-item-loop.md`, `run-file.md`, `lanes.md`) |
| 4 | `skills/setup/SKILL.md` |
| 5 | `skills/automate-loop/SKILL.md`, `skills/supervisor-readiness/SKILL.md` (evidence rule) |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Scope is about 30 files across 5 areas (source: Feasibility (Phase 2.5)) | HIGH | `context-bound` split with disjoint lanes; subtask 5 measures budgets only after 2–4 land. |
| Plan needs files outside the requirement's Touches (source: Feasibility (Phase 2.5)) | MEDIUM | Listed in `## Scope widening` with `decision: pending-coordinator`; each path is a validator-owned surface or a test part a Touches runner sources. |
| Changing the `- mode:` Run Config line breaks its readers (`ns_kv "$CFG" mode` returns `auto-merge (source: profile)`) | HIGH | `ns_mode` / `ns_trust` strip ` (source: …)` before comparing; a legacy line with no marker is treated as `flag` and never rewritten, so every existing fixture (`- mode: safe | limit: 5 | trust_unprotected: false`) and the `mp_safe` pin stay green (AC21). The worker greps `ns_kv "$CFG"` for every other reader. |
| The profile turns auto-merge on for a repo the owner did not mean to | HIGH | Only a user-scope entry written through `set` (logged) can raise the mode, never above an explicit `--mode safe`; `merge: never` is a ceiling enforced at PICK, at `--merge-parked` and in `gate-eval`; every `gate-eval` condition still applies (AC9). |
| `required_reviews` miscounts (stale approvals, the author's own review, a later CHANGES_REQUESTED) | MEDIUM | Latest-state-per-reviewer among APPROVED/CHANGES_REQUESTED/DISMISSED, author excluded, commit == live head; an unreadable read parks `reviews_unreadable` (fail CLOSED); four named test cases (AC10). |
| `ignore_checks` / `required_checks` / `auto_gates` set in the profile do nothing yet | MEDIUM | Owner decision (store now, wire later): `get` and the `/setup automate` part say so on every display; a follow-up item wires the readers. |
| `cleanup: auto` does not reach a lane's `lane-convert-ready` close-out (`automate-lanes.d/`), which still settles with `--cleanup ask` | LOW | Lanes are outside the profile's merge scope anyway (AC14); stated in `per-item-loop.md` and the changelog fragment as a follow-up. The driver's five close-outs and the merge watcher are covered (AC13). |
| The coordinator keeps passing `--mode safe` by default, so `merge: auto` never applies (AC6 silently dead) | HIGH | AC6a: `SKILL.md` step 3 says pass `--mode` only when the owner gave one; the `23-automation-profile.sh` case drives a run with no `--mode` and asserts `(source: profile)`. |
| Validation 6 needs a real repo and a real merge, which a worker may not be able to run | MEDIUM | AC22: the evidence file says so with no `Verdict:` line, so the validation gate asks the owner to run or waive it; a PASS is never written without the run. |
| `test-automate-next-step.sh` pool groups are near the per-test time cap | MEDIUM | The new part joins the lightest existing group (group 13 or 14) and stays small; no new pool file. `22-required-reviews` joins `TAH_GROUPS` group 1 beside `06b-overlap-gate` (both need `05-gate-eval-harness`). |
| A `gate_eval()` body edit turns `test-automate-helpers.sh`'s `GE_BODY_CKSUM` pin red | MEDIUM | Expected and deliberate (it is a gate change): Subtask 2 re-pins it with a reason comment, the way PR #1172 did for condition 8. |
| The new reviews check and `merge: never` change the documented "eight conditions" count | LOW | Design decision: 3b is part of condition 3 and `merge: never` is a pre-check, so every "eight" claim stays true. |
| The `/setup` dashboard's top-level question is fixed at four options (`test-setup-module-registry.sh` check D) | LOW | `automate` folds into an existing bucket, the way `base-branch` does. |

## Configuration
- **Workers:** 3
- **Mode:** parallel
- **Estimated batches:** 3
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-13-per-repo-automation-profile.md
```


## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-13T19:20:47Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1185
- **Branch:** feature/per-repo-automation-profile
- **Files changed:** 36
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 1
- **Heal reason:** needs_human
- **Heal remaining issues:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** unarmed (marker_missing)
- **Summary:** 5/5 subtasks merged into PR #1185 (per-repo automation profile in user scope, `automation-profile.sh get|set|warn`, gate condition 3b + `merge: never` pre-check + profile trust, driver mode/trust source + after_merge + cleanup, `/setup automate`). Phase 4.5 review 1 returned NEEDS_HUMAN with 3 HIGH + 1 MEDIUM fixable findings, which fix-1 (999d3a62) fixed: 3b counts only OWNER/MEMBER/COLLABORATOR approvals, `--mode`/`--trust-unprotected` persist as `(source: flag)`, `set` validates the merged entry, and the slug is case-insensitive. Review 2 confirmed the fixes hold. Escalated on: (HELD, owner ruling) an unreadable or invalid profile reads as defaults at the gate and driver, so `merge: never` and `required_reviews` drop silently (park `profile_unreadable` vs keep and document); (MEDIUM, unfixed) two unpinned `ns_profile_cfg` guards (the legacy line plus `--mode`, and `ns_lane && return 0`). ci-local --affected PASS 47/47 at both merge time and fix-1. Pre-flight OVERLAP with open PRs #1180/#1181: owner chose proceed-anyway. SUP-CHILDREN: owner chose proceed anyway (the first subtask-3 worker hit its turn limit; the retry committed its edits). The PR title drops the backticks around /setup automate because guard-finalize-publish.sh treats any backtick as an untrusted construct.

## Not verified
- **Real GitHub run of the profile end to end (Validation 6 / AC22)** — needs a real repo with a two-item Queue and a real merge; left to the owner, evidence file has no Verdict line (subtask 5)
- **gate-eval MERGE/PARK on real GitHub under a profile** — tests use a stubbed gh (subtask 2)
- **reviews pagination past 100** — not exercised (subtask 2)
- **automation-profile.sh warn / setup-status automate row against real branch protection** — gh stub only (subtasks 1, 4)
- **/setup automate interactive walk-through** — prompt prose, not executed (subtask 4)
- **Coordinator writing INIT's `- mode:` line with `(source: …)`** — prose instruction only (subtask 3)
- **A real automate-merge-watch.sh launch with --cleanup auto** — seam-tested only (subtask 3)
