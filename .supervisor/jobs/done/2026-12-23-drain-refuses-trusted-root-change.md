# Supervisor Job: The review-and-heal drain refuses to heal a PR that changes instruction or config files

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L22
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-approved/01-drain-refuses-to-heal-a-pr-that-changes-instruction-files.md
- **Base commit:** f7e5557a70717c2167cbd8e34856ab26a039e878

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash + jq + git, the stack every touched script already uses. |
| 2 | Dependency Availability | GO | `claude --help` on this machine (2.1.353) lists both `--setting-sources <sources>` and `--strict-mcp-config`. No new dependency. |
| 3 | Architecture Fit | GO | Builds on the trusted-root list and `trusted_root_hit` that already live in `classify-risk.sh`. The driver's `RH_*_CMD` seams, the dispatcher's refusal pattern (`refused: test_guard_unarmed`) and the phase launcher's flag array are all existing idioms. |
| 4 | Scope vs Supervisor Capability | CAUTION | About 29 files across two drain paths, the phase launcher, two readers and their docs. That is over the 12-file `context-bound` bound, so the brief splits into 5 subtasks. |
| 5 | Hard Blockers | CAUTION | Two assumptions are not verified on the current CLI: (a) `--agent loomwright:review-pr-runner` still resolves under `--setting-sources user`; (b) settings reload mid-session. The refusal is correct either way. (a) has a fail-safe branch (no launch, log, exit 0, no marker). Some paths fall outside the requirement's Touches (see `## Scope widening`). |

**Overall Verdict:** CAUTION

## Task
**Goal:** Make every `/review-pr --until-mergeable` drain (inline, detached and the `/automate` drain phase) refuse a PR whose diff changes a trusted-root file before any agent session, fix worker or checkout runs. Make the plugin-launched drain sessions start with `--setting-sources user --strict-mcp-config`, and read house-rule text from the PR's base, not the checkout.

**Problem Statement:**
The owner, who runs `/review-pr --until-mergeable` and `/automate`, needs the drain to hand back any PR that changes `CLAUDE.md`, `.claude/`, `.mcp.json`, `.agent/rules/` or another trusted-root file, with a named reason, so that no review or heal step runs under instructions, hooks, permissions or MCP servers that the PR under review supplied.
Today the trusted-root list (`classify-risk.sh` `TRUSTED_ROOT_ANYDEPTH` / `TRUSTED_ROOT_ROOTONLY`) is read only by the merge gate and the Phase 4.5 lens. Its capped `reasons` array can hide a trusted-root hit behind 20 `path:` reasons. The inline drain checks out the PR head before its driver starts. The detached runner and the `/automate` drain session load the head's `CLAUDE.md`, `.claude/settings*.json` and `.mcp.json`. The code reviewer and Phase 4.5 read house rules from the working tree.
Success looks like this: an `ESCALATED trusted_root_changed` (or `trusted_root_unreadable`) result with one PR comment and no spawn on the inline path; a `regime=trusted_root_refused` marker plus a notification, with no `claude` process, on the detached path; both isolation flags in every drain launch argv; and `read-rules.sh --ref origin/<base>` at both prompt seams.

**Approach (planning choices the requirement left open):**
- **Classifier output (`--trusted-root <base> <head>`)**: one jq-built JSON line. A clean diff is `{"trusted_root":[],"source":"classify-risk.sh"}`. Hits are the lowercased paths, uncapped and deduplicated, in diff order. A failure is `{"trusted_root":null,"reasons":["unclassifiable: <reason>"],"source":…}`, exit 0. "Clean" is therefore a positive answer: empty stdout, an unparseable line or `null` all read as unreadable for every consumer.
- **Inline order**: `commands/review-pr.md` step 1, `agents/review-pr.md` and the skill's Step 1 change their order to: fetch the base and `refs/pull/<n>/head`, call `classify-risk.sh --trusted-root origin/<base> <head-sha>`, and only on a clean answer `git checkout`. On a hit or an unreadable answer they skip the checkout and still start the driver. The driver refuses at its first `round` and owns the one comment, the notify and the `REVIEW_HEAL_RESULT`.
- **Driver**: the check runs inside `rh_round`, right after `head_sha` is read and before `NEXT=required`. So it runs on every head the drain is about to act on, including a moved-head re-open and a fork PR (the fork's `fork_no_push` is decided later, at `decide`). The call goes through a new `RH_TRUSTED_ROOT_CMD` seam (the file's own `RH_*_CMD` idiom). Its default fetches `origin <base>` plus `refs/pull/<n>/head` into `--root` and runs the classifier. No new `case` arm, so the `STEPS` header, the schema step table and leg D stay as they are.

## Acceptance Criteria

**One list**
- [ ] AC1. Given `classify-risk.sh`, when the drain needs to know which trusted-root files a diff changes, then it gets them from a read-only mode `classify-risk.sh --trusted-root <base> <head>`. That mode emits only the trusted-root paths, uncapped, computed by the same `trusted_root_hit` over the same `--no-renames -z` diff. The driver, the dispatcher and the docs hold no second copy of the list. Test: `test-classify-risk.sh` cases (a diff with more than 20 `path:` reasons plus a `CLAUDE.md` change still lists `claude.md`; a clean diff lists nothing; `--kind-table` and the refs/`--paths` output are byte-identical to the base commit's).
- [ ] AC2. Given the new mode cannot read the diff (bad ref, `git diff` error, missing jq), when it runs, then it reports `unclassifiable` with a reason and exits 0, never an empty list. Test: `test-classify-risk.sh`.

**Inline drain (`review-heal-next-step.sh`)**
- [ ] AC3. Given a same-repo PR whose diff against its base changes root `CLAUDE.md`, when the drain runs, then it ends `ESCALATED` with `termination_reason: trusted_root_changed` and `escalation_cause: other`. The transcript shows no `validate findings`, `fallback review` or `fix worker` spawn, no push happens, and exactly one PR comment names `claude.md` (a capped path list) and says a human must review. The `notify` step fires as for any ESCALATED run, and a normal `REVIEW_HEAL_RESULT` is written. Test: a new golden case `scripts/fixtures/review-heal-golden/trusted-root-changed-escalated/` (row in `MAP.tsv`) run by `test-review-heal-next-step.sh`.
- [ ] AC4. Given a PR that changes only one entry of the classifier's trusted-root lists (an any-depth name, a file under a root-only directory, or a root-only file), when the drain runs, then it refuses the same way. Test: one table-driven case in `test-review-heal-next-step.d/17-trusted-root.sh` that iterates the classifier's own `TRUSTED_ROOT_ANYDEPTH` / `TRUSTED_ROOT_ROOTONLY` values (read from the script, never typed into the test) against the real classifier.
- [ ] AC5. Given a PR that deletes `.agent/rules/process.json` or renames `CLAUDE.md`, when the drain runs, then it refuses. Test: `17-trusted-root.sh`.
- [ ] AC6. Given a PR whose head moves during the drain to a commit that newly changes `CLAUDE.md`, when the next `round` reads the new head, then the drain refuses at that round before any spawn. Test: `17-trusted-root.sh` (head-move case).
- [ ] AC7. Given a fork PR that also changes `CLAUDE.md`, when the drain runs, then `trusted_root_changed` wins over `fork_no_push`, and no review session is spawned at all. Test: `17-trusted-root.sh`.
- [ ] AC8. Given the trusted-root read fails (base ref unreadable, fetch or `git diff` error, or the classifier answers `unclassifiable`), when the drain runs, then it refuses with `termination_reason: trusted_root_unreadable` and the cause in the comment. It never proceeds as if nothing changed (fail CLOSED). Test: `17-trusted-root.sh` (a stubbed failing classifier, and an empty-output classifier).
- [ ] AC9. Given a PR that changes no trusted-root file, when the drain runs, then every existing golden case passes unchanged. Test: `test-review-heal-next-step.sh` goldens (the `_common` stub answers clean).

**Inline checkout order (`/review-pr --until-mergeable`)**
- [ ] AC10. Given a PR that changes `.claude/settings.json`, when the inline `/review-pr --until-mergeable` runs, then the trusted-root check runs on the fetched refs before the `git checkout` of the PR head, and on a refusal the checkout never happens. `commands/review-pr.md`, `agents/review-pr.md` and the skill's Step 1 state this order. Test: a doc-order pin in `17-trusted-root.sh` (the `--trusted-root` line precedes the `git checkout "$HEAD_REF"` line in all three files), plus Validation 4.

**Detached drain (`dispatch-pr-review.sh`)**
- [ ] AC11. Given a PR that changes `CLAUDE.md`, when the dispatcher runs on its real path (stubbed `gh` and `claude` on PATH), then no `claude` process is launched and no worktree is left behind. The durable marker records `regime=trusted_root_refused` (next to `pinned` / `permissive_refused`), the existing desktop/webhook notification fires, no PR comment is posted, no `.died` marker is written, and the dispatcher exits 0. Test: `test-dispatch-pr-review.sh`.
- [ ] AC12. Given the trusted-root read fails in the dispatcher, when it runs, then it does not launch either (marker `regime=trusted_root_unreadable`, exit 0). The decision fails CLOSED and the process fails SAFE. Test: `test-dispatch-pr-review.sh`.
- [ ] AC13. Given any PR, when the dispatcher launches the runner (the real launch with a stubbed `claude`, and the `DRY_RUN_DISPATCH` line), then the argv contains `--setting-sources user` and `--strict-mcp-config` and no `--mcp-config`. Both sites read one shared flag constant. Test: `test-dispatch-pr-review.sh`.
- [ ] AC14. Given the header contract "marker present ⇔ a dispatch genuinely started", when this lands, then the header and `docs/HOOKS.md` say what a refusal marker means. `session-resume.sh` and `status-line.sh` show no "drain died" for a refused PR. Test: `test-dispatch-pr-review.sh` asserts that no `.died` file is written.

**`/automate` drain phase session**
- [ ] AC15. Given an `/automate` item whose `drain` phase runs as a fresh session, when `phase-launch … drain` spawns it (stubbed `claude`), then its argv contains `--setting-sources user` and `--strict-mcp-config`, and still carries `--plugin-dir` and the relay `--settings`. The `launch-pad` and `supervisor` phases and lane spawns are unchanged (`_lanes_claude_flags` in `automate-lanes.d/launch.sh` is not edited). Test: `test-automate-lanes.d/06-phase-sessions.sh`.
- [ ] AC16. Given an owned drain that ends `ESCALATED` / `trusted_root_changed`, when `/automate` reads the drain report, then the item parks through the existing escalated path and the run file shows the reason. No new `/automate` code: `automate-next-step.sh` already accepts any `termination_reason` matching `^[A-Za-z0-9_-]{1,64}$`. Test: an escalated case in `test-automate-next-step.d/03-run-drain.sh` fed this reason.

**House-rule text from the base**
- [ ] AC17. Given `read-rules.sh --ref <git-ref>`, when it runs, then it reads `.agent/rules/*.json` from that ref through git objects only, with the same validation, routing and fail-safe exit 0 as today. An absent `.agent/rules/` at the ref means no rules. A ref that cannot be read emits nothing and prints the reason on stderr, and never falls back to the working tree. Test: `test-read-rules.sh` (base rule A vs working-tree rule B ⇒ only A; unreadable ref ⇒ empty, not B).
- [ ] AC18. Given the code reviewer's step 4a when it reviews a PR with a known base, and Phase 4.5's §"House-rules advisory", when they build the house-rules input, then they call `read-rules.sh <paths…> --ref origin/<base> --with-ids` (`--ref` goes after the path placeholder, so `test-rules-seams.sh`'s `ARGS_SHAPE_RE` still holds). Test: a pin in `test-read-rules.sh` that both prompt lines carry `--ref`, and `test-rules-seams.sh` stays green.

**Mutation controls**
- [ ] AC19. Given any one of these mutations, when the suites run, then at least one case fails for each: removing the refusal from the driver, removing it from the dispatcher, dropping either flag from either launch site, or switching `read-rules.sh --ref` back to the working tree. Test: the mutation controls in `17-trusted-root.sh`, `test-dispatch-pr-review.sh`, `06-phase-sessions.sh` and `test-read-rules.sh` (rows in `## Pin mutations`).

**Running-system evidence (Validation 3–5)**
- [ ] AC20. Given Validation 3 (detached refusal on a sandbox PR that edits `CLAUDE.md`), when it is run, then a committed evidence file `docs/evidence/drain-refuses-trusted-root-change.md` contains its fenced output (the dispatcher log's `trusted_root_refused` line, the `proc-registry.sh` / `ps` read showing no `claude` for that PR, and the notification) under the column-0 line `Verdict: PASS for 01-drain-refuses-to-heal-a-pr-that-changes-instruction-files Validation 3`, and the PR body links to the file.
- [ ] AC21. Given Validation 4 (inline `/review-pr <that PR> --until-mergeable`), when it is run, then the same evidence file contains its output (`ESCALATED trusted_root_changed`, the one PR comment, `git branch --show-current` unchanged before and after) under `Verdict: PASS for 01-drain-refuses-to-heal-a-pr-that-changes-instruction-files Validation 4`.
- [ ] AC22. Given Validation 5 (a detached drain on a clean PR whose already-merged base carries a `.claude/settings.json` hook and an `.mcp.json` server), when it is run, then the same evidence file contains its output (no hook marker written, no MCP server process, a `REVIEW_HEAL_RESULT` reached) under `Verdict: PASS for 01-drain-refuses-to-heal-a-pr-that-changes-instruction-files Validation 5`. A step that cannot be run in the build environment is recorded in that file as not run, with why. It is never given a `Verdict: PASS` line, and the item then parks for the owner.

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

## Scope widening
Paths this plan needs that the source requirement's `## Touches` does not list (recorded for the coordinator's re-gate; this is a `--parallel` lane):
- `loomwright/scripts/test-review-heal-next-step.d/17-trusted-root.sh` (CREATE): the suite keeps its legs in `test-review-heal-next-step.d/` parts. Touches names only the 424-line runner, which gets only the source line and the `RH_PARTS` and `RH_GROUPS` entries.
- `loomwright/scripts/test-automate-next-step.d/03-run-drain.sh` (MODIFY): the escalated drain-report cases live in this part, not in the runner `test-automate-next-step.sh` that Touches names.
- `docs/evidence/drain-refuses-trusted-root-change.md` (CREATE): the Running system Validation 3–5 evidence (Evidence rule).
- `loomwright/scripts/test-rules-seams.sh` (MODIFY, only if a seam shape must change): it pins the read-rules call shape at both prompt seams (`ARGS_SHAPE_RE`). Expected to stay unchanged when `--ref` follows the path placeholder.
- `loomwright/scripts/fixtures/review-heal-golden/**`
- `loomwright/scripts/test-review-heal-next-step.d/*.sh`
- accepted: LP-SCOPE 2026-12-23

## Touched-file invariants

> Grounded at base `f7e5557a70717c2167cbd8e34856ab26a039e878`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/classify-risk.sh`**:
  - keep: the fail-SAFE emitter contract `it always exits 0`; the jq-less shell-templated object is the ONE literal-only object (`emit_templated()`); `--kind-table` exits before anything else (`--kind-table) print_kind_table; exit 0 ;;`); the refs/`--paths` result line stays byte-identical (`'{high_risk: $hr, reasons: ($raw | split("\n") | map(select(length > 0))), changed_files: $cf, changed_lines: $cl, source: $s}`).
  - reuse: the one matcher `trusted_root_hit()` and the one diff read `git -C "$root" diff --name-only --no-renames -z "$base...$head"`. Never a second list or a substring match.
  - mirror: the new mode's `unclassifiable: <reason>` tokens are the same closed set as `emit_unclassifiable` (`bad_args, jq_missing, not_a_git_repo, bad_ref, git_failed`).
  - pinned by: `loomwright/scripts/test-classify-risk.sh`, whose mutation controls anchor on the refs-mode lines' top-level indentation (`test-classify-risk.sh's mutation controls anchor on it`). Do not re-indent those lines.
- **`loomwright/scripts/review-heal-next-step.sh`**:
  - keep: every ESCALATED site goes through `rh_escalate_to()` (`<reason slug> <cause mode: check|findings|push|other> <remaining> <comment detail> [sha]`), and the cause resolves in `rh_escalate` (`*) if rh_net_step`). The only PR write is `gh pr comment`, through `rh_comment()`. The header `STEPS — each is ONE` list equals the `rh_dispatch()` arms, which leg D pins, so add no arm.
  - reuse: the seam idiom `rh_rules_call() { if [ -n "${RH_RULES_CMD:-}" ]` for the new `RH_TRUSTED_ROOT_CMD`. Use `rh_launcher_review_only` / `st fork` as they are; the refusal precedes `decide`'s `rh_escalate_to fork_no_push`.
  - mirror: the `done` instruction built in `rh_finish()` (`termination_reason: (if $t == "" then null else $t end)`) and the result block, both validated by `automate-helpers.sh sidecar-check` (leg G). Set `termination_reason` with `st_set termination_reason` before `rh_escalate_to`, as `st_set termination_reason bound_hit` does.
  - pinned by: `test-review-heal-next-step.d/04-enums.sh` (closed `do`/`what`/`step` enums), `14-prose-pins.sh`, `15-mutants.sh`.
- **`loomwright/scripts/dispatch-pr-review.sh`**:
  - keep: `INVARIANT: ALWAYS exits 0`; the `PINNED fail-safe order (do NOT reorder)`. The new refusal is a numbered step placed after the head SHA is resolved (`PR_META="$(gh pr view "$PR_URL" --json headRefOid,headRefName,isCrossRepository`, which gains `baseRefName`) and before the sibling worktree is added, and the header's order list names it. The marker line stays `printf 'ts=%s\turl=%s\tregime=%s\n'`.
  - reuse: the refusal shape of `log "refused: test_guard_unarmed` (log line, RUN_LOG `REFUSED` row, the notification and the webhook `--gate-type drain_refused`), minus the worktree teardown, since no worktree exists yet at that point. Keep the lock release (`rm -rf "$LOCK_DIR"`, as the sibling `gh pr view failed` / unresolved-head exits do), and write the `REFUSED` RUN_LOG row only if `$RUN_LOG_ABS` is already defined at that position; otherwise use the stderr `log` line alone. Use the `DIED_MARKER="$MARKER.died"` path only to assert that it is absent.
  - mirror: "Both `claude` invocation sites (the DRY_RUN_DISPATCH diagnostic printf below, and the real launch inside the WRAPPER heredoc) read the SAME shared constants". The new isolation-flag constant is passed into the wrapper positional list beside `"$PERMISSION_MODE" "$ALLOWED_TOOLS_REAL" "$DISALLOWED_TOOLS"`. The REGIME PROBE is unchanged (non-goal).
  - fired by: `loomwright/scripts/hook-dispatch-on-pr-create.sh` (the `PostToolUse[Bash]` `gh pr create` hook, pinned by `test-hook-dispatch-on-pr-create.sh`) and Supervisor step 5.5 / the Phase 4.5 completion tail. Both rely on exit 0.
  - pinned by: `loomwright/scripts/test-dispatch-pr-review.sh` (`regime=permissive_refused`, case 54 `refused: test_guard_unarmed`).
- **`loomwright/scripts/automate-lanes.d/phase.sh`**:
  - keep: `# >>> phase spawn (the only process start of this module)`. The flag array is built as `local -a flags=("${LN_FLAGS[@]}" --settings "$settings")`, and the drain-only addition is gated on `PH_PHASE="$ph"` = `drain`. `_lanes_claude_flags()` in `automate-lanes.d/launch.sh` (shared with lanes; it already adds `LN_FLAGS+=(--strict-mcp-config)`) is NOT edited.
  - pinned by: `test-automate-lanes.d/06-phase-sessions.sh`, `test-automate-lanes.d/10-mcp-connectors.sh` (`LN_FLAGS+=(--strict-mcp-config)`).
- **`loomwright/scripts/read-rules.sh`**:
  - keep: `FAIL-SAFE (hard requirement): ALWAYS exit 0`. It never reads stdin (`the absence of any read FROM fd 0 IS the contract`), and it never executes a check.
  - reuse: the one per-file jq loop over `"$files_list"`. `--ref` materializes the ref's blobs (`git ls-tree` + `git show <ref>:<path>`, regular blobs only) into a temp dir and feeds the same loop, so validation and routing stay single. The working-tree branch keeps `find "$RULES_DIR" -maxdepth 1 -type f -name '*.json'` unchanged.
  - pinned by: `loomwright/scripts/test-read-rules.sh`.
- **`loomwright/commands/review-pr.md` / `loomwright/agents/review-pr.md` / `loomwright/skills/review-heal/SKILL.md`**:
  - keep: the PR-URL → head resolution lines (`git checkout "$HEAD_REF"`); the trusted-root check is inserted before them. The detached path's description (`the dispatcher already created an isolated`) keeps its meaning and names the refusal step.
  - pinned by: `test-review-heal-next-step.d/14-prose-pins.sh`; `docs/loop-inventory/review-heal.md` rows (regenerate per its gate); the `prompt-token-budgets.json` entries `review-pr` (command and agent) and `review-heal`.
- **`loomwright/agents/code-reviewer.md` / `loomwright/skills/self-heal-advisory/on-entry.md`**:
  - keep: the no-hang ARGUMENTS shape (`as command-line **ARGUMENTS, not stdin**`) and `--with-ids`. Only `--ref origin/<base>` is added to `house_rules = bash "${CLAUDE_PLUGIN_ROOT}/scripts/read-rules.sh" <touched files...> --with-ids` and to the step 4a call, and it goes AFTER the path placeholder: `read-rules.sh" <touched files...> --ref origin/<base> --with-ids`.
  - pinned by: `loomwright/scripts/test-rules-seams.sh` (`ARGS_SHAPE_RE='read-rules\.sh[^<>]{0,12}<[^<>]{0,40}(path|file)'`, where the placeholder must follow the reader path within 12 characters; both files are in its `ARGS_BEARING=(` list); the token budgets `code-reviewer` / `self-heal-advisory`; `check-prompt-history-refs.sh` (no history references).
- **`loomwright/scripts/test-review-heal-next-step.sh`** (runner):
  - keep: the new part `17-trusted-root` is added to `RH_PARTS="01-golden …"`, to `RH_GROUPS=` (an existing group, or a new group with its `test-review-heal-next-step.N.sh` pool wrapper), and as a `pg_want 17-trusted-root && rh_part 17-trusted-root` source line. Otherwise the check `parts sourced ($RH_DONE) differ from the parts selected` fails.
- **`loomwright/scripts/fixtures/review-heal-golden/MAP.tsv`**:
  - keep: "every case directory (all but _common/) has exactly one row" (leg G). The new seam's default clean answer is a `_common/` stub file, so the existing cases stay byte-identical.
- **`loomwright/docs/prompt-token-budgets.json` / `loomwright/docs/vendor-coupling-manifest.json`**:
  - keep: their validators `check-token-budget.sh` (measured + ~10%, with the `ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" mirror row) and `check-vendor-coupling.sh` (an allowance raise with its reason for the new `--setting-sources` / `.claude/` text in core scripts).

## Closed enumerations touched

> Sibling grep at base `f7e5557a`: `grep -rlnF 'ci_untrusted' --exclude=CHANGELOG.md .` (excluding `.supervisor/`, fixtures, tests) → 19 files; `grep -rnF 'permissive_refused' --exclude=CHANGELOG.md .` → 3 non-test files.

- **`trusted_root_changed` / `trusted_root_unreadable`** (`termination_reason`; sibling: `ci_untrusted`). Must be named in:
  - `loomwright/docs/result-schemas/review-heal-result.md`: the `termination_reason: enum [converged, bound_hit, sub_floor_converged, ci_untrusted, …]` line and the `termination_reason` (drain values) table row. Extend.
  - `loomwright/skills/review-heal/SKILL.md`: the canonical-names table (`| Untrusted-check terminal state | **`ci_untrusted`** (`termination_reason`)`) and §"ESCALATED" (`termination_reason: bound_hit`). Extend.
  - `loomwright/skills/review-heal/escalation.md`: the `escalation_cause` table row `rules gate, round ledger, `ci_untrusted` (keeps its `termination_reason`), channel-unknown, fork`. Extend (cause `other`).
  - `loomwright/docs/result-schemas/review-heal-next-step.md`: the `round` / `decide` step rows that name their ESCALATED reasons. Extend `round`.
  - `loomwright/agents/review-pr.md`: the drain-terminal bullets (`**CI trust probe → `ci_untrusted`**`). Extend.
  - `loomwright/docs/loop-inventory/review-heal.md`: rows quoting the skill/command/agent lines. Extend (one row per new decision line).
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md`: the `--until-mergeable` paragraph's `termination_reason: converged | bound_hit | sub_floor_converged | ci_untrusted | claimed | claim_unreadable | claim_lost | claim_holder_not_in_session` list. Extend (Subtask 5).
  - `loomwright/scripts/automate-helpers.sh`: the gate-eval ctx comment `"termination_reason": "converged|bound_hit|…"  # cond 1b`. No change: it lists merge-relevant values, and an ESCALATED drain already parks at cond 1 (`drain_not_ready`).
  - `loomwright/skills/plain-language/park-reasons.json`: `PARK:` codes. No change: a `termination_reason` is never a `PARK:` code (the escalated drain parks under its existing code). The worker confirms with `test-park-plain.sh`.
  - `loomwright/docs/result-schemas/trusted-merge-verdict.md`, `docs/rationale/*`, `docs/TELEMETRY.md`, `skills/automate-loop/modes-and-merge-gate.md`, `docs/evidence/*`: no change (merge-gate-only or historical text, not a closed list of drain terminations).
- **`trusted_root_refused` / `trusted_root_unreadable`** (dispatcher marker `regime=`; sibling: `permissive_refused`). Must be named in:
  - `loomwright/scripts/dispatch-pr-review.sh`: the header's `records `regime=permissive_refused` in the durable` paragraph and the `REGIME_LABEL` values. Extend.
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md`: the `| Dispatch shape |` row (launch argv + regimes). Extend.
  - `loomwright/docs/HOOKS.md`: the marker-meaning text (AC14). Extend.
  - `docs/evidence/pr-claim-live.md`: no change (historical evidence).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-classify-risk.sh`: the >20-reasons + `CLAUDE.md` ⇒ `claude.md` listed case | apply the `REASON_CAP` cap to the `--trusted-root` mode's list in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh`: `--kind-table` and refs/`--paths` output byte-identical to base | print the `--trusted-root` mode's result after (not instead of) the refs-mode object in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh`: a clean diff lists nothing (AC1) | make the `--trusted-root` mode list every changed path, not only `trusted_root_hit` hits, in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh`: bad ref ⇒ `unclassifiable`, never `[]` | make the `--trusted-root` mode's failure branch print `{"trusted_root":[]}` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-review-heal-next-step.d/17-trusted-root.sh`: `CLAUDE.md` ⇒ ESCALATED `trusted_root_changed`, no spawn | delete the trusted-root call line in `rh_round` in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-review-heal-next-step.sh` leg G: golden `trusted-root-changed-escalated` (AC3, its `MAP.tsv` row) | drop the `claude.md` path list from the refusal comment detail passed to `rh_escalate_to` in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-review-heal-next-step.d/17-trusted-root.sh`: table-driven case over the classifier's own lists (AC4) | make the `--trusted-root` mode apply only the `TR_ANY_L` half of `trusted_root_hit` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-automate-next-step.d/03-run-drain.sh`: escalated report fed `trusted_root_changed` parks through the escalated path (AC16) | tighten the `termination_reason` acceptance regex `^[A-Za-z0-9_-]{1,64}$` to reject `_root_` in `loomwright/scripts/automate-next-step.sh` (a scratch-copy mutant only; this brief never edits that file) |
| `loomwright/scripts/test-review-heal-next-step.d/17-trusted-root.sh`: empty-output classifier ⇒ `trusted_root_unreadable` | make the driver read empty classifier output as clean in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-review-heal-next-step.d/17-trusted-root.sh`: head-move case | run the trusted-root check only when the round ledger is fresh (first round) in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-review-heal-next-step.d/17-trusted-root.sh`: delete / rename case (AC5) | drop `--no-renames` from the `--trusted-root` mode's diff read in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-review-heal-next-step.d/17-trusted-root.sh`: fork precedence (AC7) | skip the trusted-root check when `st fork` is `true` in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-review-heal-next-step.d/17-trusted-root.sh`: doc-order pin | move the `--trusted-root` line below `git checkout "$HEAD_REF"` in `loomwright/commands/review-pr.md` |
| `loomwright/scripts/test-dispatch-pr-review.sh`: `CLAUDE.md` ⇒ no `claude`, marker `regime=trusted_root_refused` | delete the trusted-root refusal branch's `exit 0` line in `loomwright/scripts/dispatch-pr-review.sh` |
| `loomwright/scripts/test-dispatch-pr-review.sh`: real launch and `DRY_RUN_DISPATCH` argv carry `--setting-sources user` | remove `--setting-sources user` from the shared isolation-flag constant's assignment line in `loomwright/scripts/dispatch-pr-review.sh` (the one line that defines it; never the header prose) |
| `loomwright/scripts/test-dispatch-pr-review.sh`: argv carries `--strict-mcp-config` | remove `--strict-mcp-config` from that same constant's assignment line in `loomwright/scripts/dispatch-pr-review.sh` |
| `loomwright/scripts/test-dispatch-pr-review.sh`: argv has no `--mcp-config` | append `--mcp-config {}` to that constant in `loomwright/scripts/dispatch-pr-review.sh` |
| `loomwright/scripts/test-dispatch-pr-review.sh`: the `DRY_RUN_DISPATCH` line carries both flags | drop the constant from the `DRY_RUN_DISPATCH: %snohup` printf's argument list in `loomwright/scripts/dispatch-pr-review.sh` |
| `loomwright/scripts/test-dispatch-pr-review.sh`: an unreadable / empty classifier answer ⇒ `regime=trusted_root_unreadable`, no launch | make the dispatcher read empty classifier output as clean in `loomwright/scripts/dispatch-pr-review.sh` |
| `loomwright/scripts/test-dispatch-pr-review.sh`: a refused PR writes no `.died` marker | write `"$DIED_MARKER"` in the refusal branch of `loomwright/scripts/dispatch-pr-review.sh` |
| `loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh`: drain argv carries `--setting-sources user` | remove the drain-only `flags+=(--setting-sources user` line (the one gated on `PH_PHASE` = `drain`) in `loomwright/scripts/automate-lanes.d/phase.sh` |
| `loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh`: launch-pad / supervisor argv unchanged | drop the `drain` gate so every phase gets the flag in `loomwright/scripts/automate-lanes.d/phase.sh` |
| `loomwright/scripts/test-read-rules.sh`: `--ref` base rule A vs working-tree rule B ⇒ only A | make `--ref` read `find "$RULES_DIR"` (the working tree) in `loomwright/scripts/read-rules.sh` |
| `loomwright/scripts/test-read-rules.sh`: unreadable ref ⇒ empty, never the working tree | on an unreadable ref, fall back to the working-tree `find "$RULES_DIR"` branch in `loomwright/scripts/read-rules.sh` |
| `loomwright/scripts/test-read-rules.sh`: both prompt lines carry `--ref` | delete `--ref origin/` in `loomwright/skills/self-heal-advisory/on-entry.md` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Classifier `--trusted-root` mode | AC1, AC2 | 2 modify, 0 create | `skills/review-heal/SKILL.md` | LAUNCHABLE |
| 2 | Inline drain refusal + checkout order | AC3–AC10, AC19 (driver/doc rows) | 11 modify, 2 create | `skills/review-heal/SKILL.md` | BLOCKED (by #1) |
| 3 | Detached dispatcher refusal + isolation flags (dispatcher and `/automate` drain phase) | AC11–AC16, AC19 (dispatcher/phase rows) | 6 modify, 0 create | `skills/review-heal/SKILL.md`, `skills/automate-loop/lanes.md` | BLOCKED (by #1) |
| 4 | House-rule text from the base (`read-rules.sh --ref`) | AC17, AC18, AC19 (read-rules rows) | 4 modify, 0 create | `skills/rules/SKILL.md` | LAUNCHABLE |
| 5 | Budgets, coupling manifest, contracts mirror, changelog, running-system evidence | AC20–AC22 | 3 modify, 2 create | `skills/review-heal/SKILL.md` | BLOCKED (by #2, #3, #4) |

### Subtask Contracts

```yaml
# Subtask 1 — classifier --trusted-root mode (LAUNCHABLE)
provides:
  - {kind: "symbol", path: "loomwright/scripts/classify-risk.sh", name: "--trusted-root"}
  - {kind: "symbol", path: "loomwright/scripts/test-classify-risk.sh", name: "--trusted-root"}
requires: []
lanes:
  - "loomwright/scripts/classify-risk.sh"
  - "loomwright/scripts/test-classify-risk.sh"
external_requires: []

# Subtask 2 — inline drain refusal + checkout order (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "trusted_root_changed"}
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "RH_TRUSTED_ROOT_CMD"}
  - {kind: "file", path: "loomwright/scripts/test-review-heal-next-step.d/17-trusted-root.sh"}
  - {kind: "file", path: "loomwright/scripts/fixtures/review-heal-golden/trusted-root-changed-escalated/drive"}
  - {kind: "symbol", path: "loomwright/scripts/fixtures/review-heal-golden/MAP.tsv", name: "trusted-root-changed-escalated"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/review-heal-result.md", name: "trusted_root_unreadable"}
  - {kind: "symbol", path: "loomwright/commands/review-pr.md", name: "--trusted-root"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/classify-risk.sh", name: "--trusted-root"}
lanes:
  - "loomwright/scripts/review-heal-next-step.sh"
  - "loomwright/scripts/test-review-heal-next-step.sh"
  - "loomwright/scripts/test-review-heal-next-step.d/17-trusted-root.sh"
  - "loomwright/scripts/test-review-heal-next-step.d/*.sh"
  - "loomwright/scripts/fixtures/review-heal-golden/**"
  - "loomwright/commands/review-pr.md"
  - "loomwright/agents/review-pr.md"
  - "loomwright/skills/review-heal/SKILL.md"
  - "loomwright/skills/review-heal/escalation.md"
  - "loomwright/docs/result-schemas/review-heal-next-step.md"
  - "loomwright/docs/result-schemas/review-heal-result.md"
  - "loomwright/docs/loop-inventory/review-heal.md"
external_requires: []

# Subtask 3 — detached dispatcher refusal + isolation flags (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "trusted_root_refused"}
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "--setting-sources"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/phase.sh", name: "--setting-sources"}
  - {kind: "symbol", path: "loomwright/scripts/test-dispatch-pr-review.sh", name: "trusted_root_refused"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh", name: "--setting-sources"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.d/03-run-drain.sh", name: "trusted_root_changed"}
  - {kind: "symbol", path: "loomwright/docs/HOOKS.md", name: "trusted_root_refused"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/classify-risk.sh", name: "--trusted-root"}
lanes:
  - "loomwright/scripts/dispatch-pr-review.sh"
  - "loomwright/scripts/test-dispatch-pr-review.sh"
  - "loomwright/scripts/automate-lanes.d/phase.sh"
  - "loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh"
  - "loomwright/scripts/test-automate-next-step.d/03-run-drain.sh"
  - "loomwright/docs/HOOKS.md"
external_requires:
  - "Claude Code CLI flags --setting-sources and --strict-mcp-config (present in 2.1.353)"

# Subtask 4 — house-rule text from the base (LAUNCHABLE)
provides:
  - {kind: "symbol", path: "loomwright/scripts/read-rules.sh", name: "--ref"}
  - {kind: "symbol", path: "loomwright/scripts/test-read-rules.sh", name: "--ref"}
  - {kind: "symbol", path: "loomwright/agents/code-reviewer.md", name: "--ref origin/"}
  - {kind: "symbol", path: "loomwright/skills/self-heal-advisory/on-entry.md", name: "--ref origin/"}
requires: []
lanes:
  - "loomwright/scripts/read-rules.sh"
  - "loomwright/scripts/test-read-rules.sh"
  - "loomwright/agents/code-reviewer.md"
  - "loomwright/skills/self-heal-advisory/on-entry.md"
  - "loomwright/scripts/test-rules-seams.sh"
external_requires: []

# Subtask 5 — budgets, coupling manifest, contracts mirror, changelog, evidence (BLOCKED by #2, #3, #4)
provides:
  - {kind: "file", path: "changelog.d/drain-refuses-trusted-root-change.md"}
  - {kind: "file", path: "docs/evidence/drain-refuses-trusted-root-change.md"}
  - {kind: "symbol", path: "loomwright/docs/ARCHITECTURE_CONTRACTS.md", name: "trusted_root_refused"}
requires:
  - {from: "2", kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "trusted_root_changed"}
  - {from: "3", kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "trusted_root_refused"}
  - {from: "4", kind: "symbol", path: "loomwright/scripts/read-rules.sh", name: "--ref"}
lanes:
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/vendor-coupling-manifest.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "changelog.d/drain-refuses-trusted-root-change.md"
  - "docs/evidence/drain-refuses-trusted-root-change.md"
external_requires:
  - "A sandbox GitHub repo for Validation 3–5 (owner-provided; otherwise recorded as not run)"
```

### File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| classifier (#1) | `loomwright/scripts/classify-risk.sh` (603: the single authority for the list and `trusted_root_hit`; the mode is a short early branch that reuses both, so it is appended here and not split out), `loomwright/scripts/test-classify-risk.sh` (1143: the classifier's one suite; its fixtures and mutation harness live here) | — | HIGH |
| inline drain (#2) | `loomwright/scripts/review-heal-next-step.sh` (1785: the check is one seam helper beside its `RH_*_CMD` siblings plus a call in `rh_round`; the list stays in the classifier), `loomwright/scripts/test-review-heal-next-step.sh` (424), `loomwright/scripts/fixtures/review-heal-golden/MAP.tsv` (29), `loomwright/commands/review-pr.md` (92), `loomwright/agents/review-pr.md` (160), `loomwright/skills/review-heal/SKILL.md` (617: the protocol authority for Step 1 and the terminal states), `loomwright/skills/review-heal/escalation.md` (16), `loomwright/docs/result-schemas/review-heal-next-step.md` (116), `loomwright/docs/result-schemas/review-heal-result.md` (141), `loomwright/docs/loop-inventory/review-heal.md` (424) | `loomwright/scripts/test-review-heal-next-step.d/17-trusted-root.sh` (the new legs' one home), `loomwright/scripts/fixtures/review-heal-golden/trusted-root-changed-escalated/` | HIGH |
| detached + phase (#3) | `loomwright/scripts/dispatch-pr-review.sh` (1216: the pinned-order lifecycle is one script; the refusal is one numbered step in it), `loomwright/scripts/test-dispatch-pr-review.sh` (2457: numbered real-path cases share its stub harness), `loomwright/scripts/automate-lanes.d/phase.sh` (446), `loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh` (541: the phase-session argv cases live here), `loomwright/scripts/test-automate-next-step.d/03-run-drain.sh` (116), `loomwright/docs/HOOKS.md` (160) | — | HIGH |
| house rules (#4) | `loomwright/scripts/read-rules.sh` (557: `--ref` only changes where the files come from and feeds the existing loop; a separate reader would be a second copy of the validation), `loomwright/scripts/test-read-rules.sh` (939), `loomwright/agents/code-reviewer.md` (474), `loomwright/skills/self-heal-advisory/on-entry.md` (139) | — | HIGH |
| tail (#5) | `loomwright/docs/prompt-token-budgets.json` (83), `loomwright/docs/vendor-coupling-manifest.json` (897), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1072: the budget mirror rows and the dispatch-shape row live here) | `changelog.d/drain-refuses-trusted-root-change.md`, `docs/evidence/drain-refuses-trusted-root-change.md` | HIGH |

> **Validator-owned surfaces:** `check-token-budget.sh` (budget JSON + the ARCHITECTURE_CONTRACTS mirror rows), `check-vendor-coupling.sh` (`vendor-coupling-manifest.json` allowances for the new `--setting-sources` / `.claude/` text in core scripts), `check-doc-currency.sh`, `check-prompt-history-refs.sh`, `test-citation-drift.sh`, and the loop-inventory gate over `docs/loop-inventory/review-heal.md`. All are folded into the map above.

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-classify-risk.sh
- loomwright/scripts/classify-risk.sh:154-165 — the data lists (`TRUSTED_ROOT_ANYDEPTH` / `TRUSTED_ROOT_ROOTONLY`)
- loomwright/scripts/classify-risk.sh:200-240 — arg parsing (add `--trusted-root`)
- loomwright/scripts/classify-risk.sh:245-275 — `emit_templated` / `emit_unclassifiable` (the failure shapes)
- loomwright/scripts/classify-risk.sh:436-473 — the trusted-root diff read and `trusted_root_hit`

### Pack 2
- check: bash loomwright/scripts/test-review-heal-next-step.sh
- loomwright/scripts/review-heal-next-step.sh:44-60 — STEPS header (`start` / `round` text to extend)
- loomwright/scripts/review-heal-next-step.sh:469-480 — the `RH_*_CMD` seam idiom
- loomwright/scripts/review-heal-next-step.sh:536-545 — `rh_escalate_to`
- loomwright/scripts/review-heal-next-step.sh:673-726 — `rh_start` / `rh_round` (the call site)
- loomwright/scripts/review-heal-next-step.sh:1585-1598 — `rh_finish` message
- loomwright/scripts/fixtures/review-heal-golden/MAP.tsv:1-12 — case layout
- loomwright/commands/review-pr.md:50 — the checkout line
- loomwright/skills/review-heal/SKILL.md:90-104 — Step 1
- loomwright/agents/review-pr.md:54-66 — Step 1 mirror

### Pack 3
- check: bash loomwright/scripts/test-dispatch-pr-review.sh
- loomwright/scripts/dispatch-pr-review.sh:46-66 — the pinned fail-safe order
- loomwright/scripts/dispatch-pr-review.sh:283-290 — `DISALLOWED_TOOLS` (shared-constant pattern)
- loomwright/scripts/dispatch-pr-review.sh:430-440 — `REGIME_LABEL`
- loomwright/scripts/dispatch-pr-review.sh:660-690 — the `DRY_RUN_DISPATCH` site
- loomwright/scripts/dispatch-pr-review.sh:805-845 — `gh pr view` + head fetch
- loomwright/scripts/dispatch-pr-review.sh:930-985 — the `test_guard_unarmed` refusal pattern
- loomwright/scripts/dispatch-pr-review.sh:1195-1215 — the real launch
- loomwright/scripts/automate-lanes.d/phase.sh:260-268 — `_lanes_phase_spawn` flags

### Pack 4
- check: bash loomwright/scripts/test-read-rules.sh
- loomwright/scripts/read-rules.sh:175-180 — `GITROOT` / `RULES_DIR`
- loomwright/scripts/read-rules.sh:280-330 — file collection and the per-file jq loop
- loomwright/agents/code-reviewer.md:200-206 — step 4a call
- loomwright/skills/self-heal-advisory/on-entry.md:78-92 — the house-rules call

### Pack 5
- check: bash scripts/ci-local.sh --affected
- loomwright/docs/prompt-token-budgets.json:1-83 — budget entries to re-measure
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:403 — the `Dispatch shape` row

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2 ──┐
Subtask 1 ──→ Subtask 3 ──┼──→ Subtask 5
Subtask 4 ────────────────┘
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 2 | Subtask 3 | none | NO |
| Subtask 2 | Subtask 4 | none | NO |
| Subtask 3 | Subtask 4 | none | NO |
| Subtask 1 | Subtask 4 | none | NO |
| Subtask 5 | 2, 3, 4 | none (budget/manifest/contract edits are all in #5) | ordered by `requires` |

### Batch Plan
- **Batch 1:** Subtask 1, Subtask 4 (parallel)
- **Batch 2:** Subtask 2, Subtask 3 (parallel, after Subtask 1)
- **Batch 3:** Subtask 5 (after 2, 3, 4)
- **Recommended workers:** 2
- **Estimated batches:** 3

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/review-heal/SKILL.md` |
| 2 | `skills/review-heal/SKILL.md` |
| 3 | `skills/review-heal/SKILL.md`, `skills/automate-loop/lanes.md` |
| 4 | `skills/rules/SKILL.md` |
| 5 | `skills/review-heal/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): about 29 files, over one worker's context | HIGH | Split into 5 subtasks (`context-bound`). If the PR must split, the requirement's seam is subtask 4 (house rules `--ref`) vs the rest. |
| Feasibility (Phase 2.5): `--agent loomwright:review-pr-runner` may not resolve under `--setting-sources user` when the plugin is enabled only at project scope | MEDIUM | The requirement's branch: the dispatcher does not launch (it logs, exits 0 and writes no marker). It never drops the flags. Validation 5 exercises the real resolve. |
| Feasibility (Phase 2.5): mid-session settings reload is unconfirmed on the current CLI | LOW | The refusal is the owner's policy either way. The inline check runs before the checkout, so reload timing does not matter. |
| The requirement's list example names `.agent/verify.json`, but the base list now has `selvedge.json` in its place (`TRUSTED_ROOT_ROOTONLY='.claude/ .mcp.json .agent/rules/ .agent/risk.json selvedge.json'`) | LOW | AC4 iterates the classifier's own lists and never types names into the test, so it covers whatever the list holds. |
| The `/automate` drain phase passes `--mcp-config` built from the checkout's `.mcp.json` for owner-listed `phase_mcp_servers` names (`_lanes_mcp_set`), so a PR-edited definition of a listed name would load in the drain session before the driver refuses | MEDIUM | Out of this requirement's ACs (AC15 asks for `--strict-mcp-config`, which is already present). Recorded as a follow-up for the owner: subtask 5 writes it into the evidence file's `## Follow-ups` and the PR body points at it. The driver still refuses that PR at its first round, and the merge gate parks it at condition 6. |
| Fail-safe readers feeding a gate (the classifier and `read-rules.sh --ref` exit 0) | HIGH | Clean is a positive JSON answer. Empty, unparseable or `null` output ⇒ `trusted_root_unreadable` in both drain paths. AC8 and AC12 test the empty case. |
| List drift (a hand-typed list in the driver, dispatcher, tests or docs) | MEDIUM | AC1's one-list rule; AC4 is table-driven from the script's own values; the house rule on restated lists. |
| Self-hosting friction: release PRs here touch `CLAUDE.md` / `.claude/`, so their drains always escalate | LOW | Intended (owner). |
| Fix workers lose project `CLAUDE.md` conventions under `--setting-sources user` | MEDIUM | Owner-accepted trade-off; watch heal outcomes. |
| Prompt and coupling gates (`check-token-budget.sh`, `check-vendor-coupling.sh`, `check-prompt-history-refs.sh`) | MEDIUM | Subtask 5 re-measures and raises the budgets (measured + ~10%) and the ARCHITECTURE_CONTRACTS mirror rows, and raises the coupling allowance. No history references in prompts. |
| Running-system Validation 3–5 needs a sandbox GitHub repo and a live `claude` | MEDIUM | Subtask 5 runs them when it can. Otherwise it records "not run" with no `Verdict: PASS` line and the item parks for the owner; a result is never faked. |
| Large-file edits (`review-heal-next-step.sh` 1785, `dispatch-pr-review.sh` 1216, `test-dispatch-pr-review.sh` 2457) | LOW | One small seam helper and one numbered step each, with a reason for each in the File Impact Map; new driver legs go in a new `.d` part. |

## Configuration
- **Workers:** 2
- **Mode:** parallel
- **Estimated batches:** 3
- **Base Branch:** main
- **Split reason:** context-bound

## Release
- A `changelog.d/drain-refuses-trusted-root-change.md` fragment is added, and `bash scripts/check-version-bump.sh` passes. No version file is hand-edited.
- Pre-push: `bash scripts/ci-local.sh --affected` passes, along with the six suites named in the requirement's Validation 1.

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-23-drain-refuses-trusted-root-change.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-23T08:45:11Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1295
- **Branch:** feature/drain-refuses-trusted-root-change
- **Files changed:** 45
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** unknown (no_driver_handover)
- **Summary:** The review-and-heal drain now refuses a PR that changes a trusted-root file on the inline, detached and /automate drain paths, before any spawn or checkout. Drain sessions launch with --setting-sources user --strict-mcp-config, and house rules are read from the base ref. Phase 4.5 ran 3 fix rounds: the dispatcher fail-open on an absent head, restored worktree-add test coverage, and build-insights refusal markers. The final-fix verification passed. 11 findings were dismissed (drift, below floor, pre-existing, nit) and listed on the PR. Validation 3–5 are recorded NOT-RUN in docs/evidence (owner sign-off needed). The driver parked at an Execute Manager budget checkpoint; this same session resumed it, and FINALIZE ran from the legacy-path prose. Drain dispatch was suppressed (auto_review=false: /automate owns the drain).

## Not verified
- **Real claude launch with --setting-sources user --strict-mcp-config --agent loomwright:review-pr-runner** — stub claude only; Validation 3-5 (subtask 3)
- **/automate drain phase under real claude** — stub only (subtask 3)
- **Inline /review-pr --until-mergeable on a live PR** — no sandbox PR; Validation 4 is subtask 5's (subtask 2)
- **Default fetch of refs/pull/<n>/head from GitHub** — tested against local bare origin only (subtask 2)
- **Live Phase 4.5 / code-reviewer run with --ref origin/<base>** — prompt text only; no agent run observed (subtask 4)
- **review-heal-next-step.sh / dispatch-pr-review.sh callers of --trusted-root** — verified by subtasks 2 and 3, not by subtask 1 (subtask 1)
- **Validation 3 detached refusal on real PR** — no authorised sandbox repo (subtask 5)
- **Validation 4 inline refusal** — would post a PR comment; not authorised (subtask 5)
- **Validation 5 live CLI honouring --setting-sources user / --strict-mcp-config** — needs a real detached drain (subtask 5)
