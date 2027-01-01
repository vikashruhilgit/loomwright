# CLAUDE.md

Guidance for Claude Code when working in this repository.

- User-facing docs (install, quick start, commands, troubleshooting): `README.md`
- Development standards & shared agent contract: `AGENT_GUIDELINES.md`
- This file captures what's *not* obvious from those — invariants, schemas, hooks, and incident-derived gotchas

---

## Project Overview

**Loomwright** is a Claude Code plugin with agent roles (user-facing + internal) for plan-first readiness, parallel execution, requirements, planning, code review, commits, adversarial audits, and standalone PR review-and-heal. Supervisor and Launch Pad use `.supervisor/` exclusively for state; Orchestrator and Product Owner can optionally use Beads.

**Version + counts:** authoritative in `plugin.json` (see `Plugin Layout` below for the per-directory breakdown) — **never restated here.** Deliberately version-free: a number written here is a second copy that has to be bumped by hand every release, which is exactly the drift this file warns about elsewhere. Say "the previous release", not a version string; the changelog's top entry is always the current one.

> 📜 **Release history** (every version, including the current one) lives in [`CHANGELOG.md`](CHANGELOG.md). Per-release narrative belongs there, not here — this file carries only the standing invariants, schemas, and gotchas below. **Do not restate version numbers or counts in this file:** both already live in `plugin.json` and `CHANGELOG.md`, and a hand-maintained copy here goes stale silently (`check-doc-currency.sh` verifies numbers that ARE claimed; it cannot tell you a claim should not have been made). Historical anchors elsewhere in this file that name the release an incident or a refactor happened in are fine — those are fixed points that never need bumping.

---

## Plugin Layout

The repo is a **marketplace wrapper** containing sibling plugins — loomwright, stackpack, mysql-mcp, loomwright-lanes, selvedge and frame (the authoritative list is `.claude-plugin/marketplace.json`'s `plugins`):

- Marketplace manifest: `.claude-plugin/marketplace.json` (root)
- Plugin manifest: `loomwright/.claude-plugin/plugin.json`
- Agents: `loomwright/agents/` (one markdown prompt per role)
- Commands: `loomwright/commands/` (the slash-command entry points, one `.md` each)
- Skills: `loomwright/skills/` (see `SKILLS_INDEX.md`)
- Hooks: `loomwright/hooks/hooks.json`
- Docs: `loomwright/docs/`
- Sibling plugins: `stackpack/` (18 tech-stack reference skills), `mysql-mcp/` (read-only MySQL MCP server `vikashruhil-mysql-mcp`, pinned to an exact version) and `loomwright-lanes/` (optional `/lanes` pane over `/automate --parallel` lanes — a Claude Code mod that reaches Loomwright only through `lane-status` / `lane-feed` / `lane-answer`; nothing in `loomwright/` depends on it, `scripts/test-lanes-addon.sh`) and `selvedge/` (evidenced PASS/FAIL per acceptance criterion; **releases on its own** — it bumps its own `plugin.json`, marketplace entry and `selvedge/CHANGELOG.md`, never a `changelog.d/` fragment, imports nothing from `loomwright/`, and its own gate `selvedge/tests/run.sh` runs in CI's `selvedge` job) and `frame/` (pictures, clips and GIFs from a plain request; **releases on its own** the same way, imports nothing from `loomwright/`, and its own gate `frame/tests/run.sh` runs in CI's `frame` job) — versions in each plugin's own `plugin.json`

> **Repo path vs. runtime path:** `loomwright/...` is the developer-side path (this repo on disk). Anything invoked by hooks, skills, or agents at *runtime* must reference `${CLAUDE_PLUGIN_ROOT}/...` — that's the canonical Claude Code variable that resolves to the plugin install dir on both dev checkouts and marketplace installs. Never use `loomwright/...` paths from the user-project root; they only resolve for the plugin maintainer.

---

## The Agent Roles

Full per-agent invariants, the `/autonomous` orchestration shell, the Shared Agent Contract, and the Parallel Execution Model relocated to `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Agent Invariants" in the v15.21.0 diet (content moved, never deleted). Detailed per-agent purpose and workflow diagrams also live in `README.md` §"The Agents" and the agent prompts (`loomwright/agents/*.md`). Quick name/type/purpose map:

| Agent | Type | One-line purpose |
|---|---|---|
| Launch Pad | user-facing | Raw goal → reviewed Supervisor-ready brief |
| Supervisor | user-facing | Parallel orchestration, 7-phase workflow |
| Product Owner | user-facing | Requirements → Beads/requirement-file stories |
| Orchestrator | user-facing | Goal → EPIC/TASK decomposition |
| Code Reviewer | user-facing | Read-only diff/consistency review |
| Red Team Reviewer | user-facing | Adversarial audit, 6 attack vectors |
| Review-PR (`review-pr-runner`) | user-facing | Standalone PR review→fix→re-review loop |
| Execute Manager | internal | Phase 3 poll loop + worker lifecycle |
| Context-Keeper | internal | Sole state-file writer (parallel path) |
| Worker | internal | Implements one subtask (worktree or Single-Agent Path) |
| Plan Reviewer | internal | Gates brief save (PASS / NEEDS_HUMAN / FAIL) |
| Rubric Grader | internal | Advisory Phase 4.5 outcomes scorer |

---

## Adding or Modifying Agents

1. **New agent:** `.md` in `loomwright/agents/` with YAML frontmatter; output follows Context Read → Plan → Work → Results → Risks. **Also declare a token budget:** add an `.agents[<stem>]` entry to `loomwright/docs/prompt-token-budgets.json` (measured proxy weight + ~10% headroom) plus the mirror row in `ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" — `check-token-budget.sh` fails CI CLOSED on an agent with no declared budget
2. **New slash command:** `.md` in `loomwright/commands/` referencing the agent prompt. Declare its size ceiling in the same change: a `.commands[<stem>]` entry in `loomwright/docs/prompt-token-budgets.json` (measured + ~10%) plus the mirror row in `ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" — `check-token-budget.sh` fails CI CLOSED on a command doc with no entry; and its frontmatter declares `effect`, `needs`, `exclusive`, `subcommands`, `flags` (+ optional `effect_by`) per `loomwright/docs/CAPABILITIES_CONTRACT.md` §"`commands[]`" — `build-capabilities.sh` fails CLOSED without them
3. **New skill:** `SKILL.md` in `loomwright/skills/[name]/` with version frontmatter; update `SKILLS_INDEX.md`. Declare its size ceiling in the same change: a `.skills[<dir>]` entry in `loomwright/docs/prompt-token-budgets.json` (measured + ~10%, every `*.md` under the dir counted) plus the mirror row in `ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" — `check-token-budget.sh` fails CI CLOSED on a skill dir with no entry
4. **Test locally:**
   ```
   /plugin uninstall loomwright
   /plugin install loomwright@atelier
   ```
   Verify with `/agent-help`
5. **When referencing code from committed prose or comments, prefer a descriptive anchor** ("the `category` guard in §1 above") over a bare `file.ext:<N>` — an absolute line number is falsified by the next insertion above it, silently. If a number genuinely aids navigation in a long file, **pin it** so it can be re-derived: `` emit-token-ledger.sh:128 [pins: `running|checkpoint)`] ``. `loomwright/scripts/test-citation-drift.sh` verifies every pin against the cited file and **fails any new bare, unpinned citation**. (This applies to text that gets committed. Ephemeral review output — a `file:line` in a code-review finding — is consumed immediately and should stay exact.)
6. **Keep history out of runtime prompts:** `scripts/check-prompt-history-refs.sh` fails CI when an agent, command, skill or command-part file gains a history reference above its entry in `loomwright/docs/prompt-history-refs-baseline.json`, a baseline that may only go down — a story goes to `CHANGELOG.md` or `loomwright/docs/rationale/`, never into a prompt.

**Doc currency is CI-enforced:** `scripts/check-doc-currency.sh` mechanically verifies that version/count claims across the doc surfaces match the authoritative source (`plugin.json`, `hooks.json`, the `agents/`/`commands/`/`skills/` dirs) — update the doc claims in the same change or CI fails. Full scope (what's scanned vs. deliberately unscanned, the frozen-example-value convention for illustrative `session_end`/`POSTMORTEM_RESULT` records and `e.g. "X.Y.Z"` placeholders) lives in the script's own header comment — on any phase/version/budget/section change, grep the OLD value repo-wide; a green doc-currency run is necessary but not sufficient.

**Version bumps go through one script:** a PR carries a `changelog.d/<slug>.md` fragment and never hand-edits the three version files; `bash scripts/bump-version.sh` folds the fragments into `CHANGELOG.md` and bumps both manifests (format and who runs it: `changelog.d/README.md`). The release rule is about **content, not commit position**: CI's `scripts/check-version-bump.sh` verifies the version files are exactly the fold of the branch's fragments at any commit, and re-running the script after a late fragment re-folds it into the ONE bump. A brief states the release requirement as "`bash scripts/check-version-bump.sh` passes", never as "the bump is the last commit" — Phase 4.5 heal and drain commits always follow the bump (#367, #512).

**Plugin `description` is a summary, not a changelog (anti-rebloat):** the `description` field in `plugin.json` and `.claude-plugin/marketplace.json` is the crisp card shown in the plugin-manager UI. It deliberately carries **no `vX.Y.Z` string at all** (the `version` field already carries that) — on a count bump, update the four counts **in place** and keep it short; put the per-release narrative in `CHANGELOG.md` — **never append another version clause to the description.** Length is gated by `scripts/check-doc-currency.sh` (fails when either description exceeds 600 chars or carries more than one `vX.Y.Z`-shaped token — red-team-hardening item 08).

**Hook gotcha:** Claude Code silently ignores `hooks`, `mcpServers`, and `permissionMode` in plugin agent frontmatter — only `hooks.json` hooks fire for plugin-distributed agents. Per-agent frontmatter hooks are kept for `~/.claude/agents/` compatibility.

---

## Structured Contracts (v9.0.0)

- **Result Schemas** — `loomwright/docs/RESULT_SCHEMAS.md` (all current `schema_version`s + per-schema field contracts; single source of truth — this file no longer restates them)
- **Failure Escalation** — `…/FAILURE_ESCALATION.md` (retry limits, escalation paths)
- **Architecture Contracts** — `…/ARCHITECTURE_CONTRACTS.md` (capability matrix, context budgets, timeouts, worktree naming, per-agent invariants)
- **Job Lifecycle** — briefs flow `pending/` → `in-progress/` → `done/` / `failed/` in `.supervisor/jobs/`
- **Session Logging** — JSONL in `.supervisor/logs/{session_id}.jsonl`
- **Merge Safety Gate** — pre-merge checklist in FINALIZE prevents corrupted partial merges

---

## Plugin Hooks (Quality Gates)

Full hook table (trigger, location, validation, one row per hook) relocated to `loomwright/docs/HOOKS.md` §"Hook Table" in the v15.21.0 diet — now the authoritative, always-current source. Only one hook still uses prompt-based validation (`TaskCompleted`). No `SubagentStop` matcher does, because a SubagentStop payload carries only the subagent's recap, not the `SubagentHandback` report its result block lives in, so a prompt model there cannot see what it is judging. `Stop` does not either: it fires at every main-thread turn end, and its payload lists running background subagents in `background_tasks[]`, which a prompt model read as the finishing session, blocking the main thread while a background reviewer ran. Identity comes from the payload's top-level `agent_type` only (`validate-code-review-result.py --main-session`; `loomwright/docs/HOOKS.md` §"Stop payload identity"). Every other hook is `type: command` for zero latency. **Two decision dialects, do not mix them:** a `type: prompt` hook's model answers `{"ok": true|false, "reason": …}`; a `type: command` validator must print the documented Stop/SubagentStop shape — `{}` to allow, `{"decision": "block", "reason": "…"}` to block (`result_block_parser.emit`). A command hook that prints the `ok` shape is a silent no-op — the runtime records `hook_success` and the subagent stops (probed 2026-09-21; `loomwright/docs/HOOKS.md` §"Command-validator decision shape", fixture `scripts/fixtures/subagentstop-decision-shape-probe.json`). **`|| true` convention:** every `type: command` hook string carries `|| true` as belt-and-suspenders — valid ONLY because all of them are always-exit-0 fail-safe emitters/validators. A future blocking gate (non-zero-exit) added as a `type: command` hook must NOT carry `|| true` — that would silently neuter it (see §"Failure-Mode Invariants" below). **That future gate has now arrived:** the test-integrity guard's `PreToolUse[Bash]` and `PreToolUse[Write|Edit]` leaves (both invoking `scripts/guard-test-integrity.sh`, six-phase-loop-gaps/02) are the plugin's first fail-CLOSED blocking `type: command` hooks and carry NO `|| true`, by design — see `docs/HOOKS.md`'s guard row for the full arm/disarm/opt-out contract. A second fail-CLOSED leaf joined them: `PreToolUse[Bash]` → `scripts/guard-finalize-publish.sh` (automate-followups/33), which denies `git push` / `gh pr create` in a live Supervisor run until FINALIZE point 5's script-written finalize-gate marker matches HEAD — also NO `|| true`. Which leaves lack `|| true` is read from `hooks.json`, never from a count here. **Every such fail-CLOSED leaf also carries `"onFailure": "block"`** (Claude Code 2.1.295+): without it only the deliberate `exit 2` blocks, and a crashed guard (missing script, `set -u` abort, timeout) is a non-blocking error that lets the guarded action through. That is also why a guard's allow path must exit exactly `0` (`docs/HOOKS.md`; `scripts/test-guard-onfailure.sh`).

---

## Telemetry System (opt-in)

**Disabled by default.** Opt in via `/telemetry enable` (interactive) or `LOOMWRIGHT_TELEMETRY_REPO=owner/repo`; `/telemetry status|disable|test` manage it. Hooks **never** prompt — consent flows only through `/telemetry`.

Two invariants worth knowing here: it **fails CLOSED on privacy** (any whitelist match aborts the post, core exits `2`), and there is **no origin-remote fallback** — the plugin runs in arbitrary user projects whose origin is the wrong place for telemetry. **Consent — and the webhook destination — are user-scoped, keyed by repo** (`~/.claude/loomwright/egress.json`, v15.87.0): a repo-relative file can at most *request*, never grant, so a cloned/attacker-controlled repo can no longer choose its own consent or destination.

Full design (wrapper-vs-core architecture, scoring rubric, privacy whitelist, exit-code table 0..5): `loomwright/docs/TELEMETRY.md`.

---

## Persistent Memory & Skills Preloading

Agents opt in via frontmatter: `memory: project` gives an agent a persistent store at `.claude/agent-memory/loomwright-loomwright-<agent>/` (the runtime agent type `loomwright:loomwright:<agent>` with each `:` made `-`); `skills:` pre-injects those skill bodies at spawn time (no runtime file-read). Both lists are authoritative in `loomwright/agents/*.md` frontmatter — read there, not from a table here.

> Decision aid for *what* to write to those memory directories: `loomwright/skills/memory-tool/SKILL.md` (reference skill — not pre-loaded; consult on demand when tagging conventions or Memory-Tool-vs-file-based questions arise).

## Agent Teams (Recommended for 3 Use Cases, Experimental for the Rest)

Native Claude Code multi-agent coordination — requires `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1`. Best for research, competing hypotheses, cross-layer changes; not for sequential tasks or same-file edits (use Supervisor with worktrees). Patterns + decision matrix: `loomwright/skills/agent-teams/SKILL.md`. Complementary to Supervisor v4, not a replacement.

---

## Cost Profile

`/supervisor --cheap` — opt-in flag that overrides execution-shaped roles (orchestrator, execute-manager, worker, code-reviewer, Phase 4.5 fix tasks, and — when `--multi-voter-heal` is ON — the multi-voter verification voters/refute spawn) to Sonnet at spawn time. Default behavior (`inherit` for all) unchanged. Profile table, semantics, and Haiku-session caveat: `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Cost Profiles".

---

## Failure-Mode Invariants

**Bimodal failure philosophy (invariant — do not break):** correctness gates fail **CLOSED** under `--non-interactive` / CI / stdin-not-tty (`preflight_overlap_detected`, `non_interactive_without_fallback`, `rubric_gate_closed_non_interactive`); runtime side-effect emitters (telemetry wrapper, `send-webhook.sh`, the session-resume observability probe) fail **SAFE** and ALWAYS `exit 0`. Inverting either — a gate that silently proceeds without an explicit `--skip-*`, or an emitter that exits non-zero on a normal failure path — is a security regression, not a bug fix. Corollary for advisory signals: `contract_conformance_status: skipped` means UNVERIFIED, not clean (it only runs when a brief authored an `## Executable Acceptance` ground-truth surface), and a green `heal_decision: PASS` does NOT mean the PR is reviewer-clean. A fail-SAFE reader (exit 0, empty output) consumed by a correctness gate reads as "clean" — name the reader and test the empty case; and a fail-CLOSED enumeration must be scoped to what it manages, or legitimate runs are refused. **A human-stamped, gate-countable `must`-rule check is a correctness gate, not an advisory emitter** (automate-followups/07, owner decisions D1–D4, 2026-09-28 — deliberate, do not "fix" it back to advisory): a stamped FAILING countable check is a BLOCKING Phase 4.5 finding, blocks `READY`, and parks `gate-eval` (condition 7) — all three read one fail-CLOSED helper, `loomwright/scripts/rules-gate-verdict.sh`; `unstamped`, `cmd_disabled`, advisory rules and non-countable checks stay advisory, except an `unstamped` after a countable check FAILED earlier in the same Phase 4.5 loop or drain, which escalates `rules_fail_then_unstamped` (automate-followups/18); at the merge gate `unstamped` parks (D3's middle form — when it fires: `skills/automate-loop/SKILL.md` §10 condition 7). Countability is a human `binds` declaration checked by `rules-check.sh --list-gateable` (`skills/rules/SKILL.md` §8.1).

**Every question gate has a named can't-ask branch:** a gate that cannot ask — non-interactive run, or prose executing inside a subagent (the host strips the ask tool there) — fails closed with a named status, never improvises; per-gate contexts and statuses: `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Question-gate inventory".

**`gh pr merge --squash` has exactly ONE sanctioned executor (invariant — do not break):** the **only** place in the plugin that EXECUTES `gh pr merge --squash` is the `automate-loop` `--auto-merge` gate (`skills/automate-loop/SKILL.md` §10, implemented by `loomwright/scripts/automate-helpers.sh`'s `gate-eval`). It is **opt-in, default-OFF**, and fires only when ALL TEN trusted-merge conditions hold (the sixth — `scripts/classify-risk.sh` says the diff is not high-risk — has NO per-PR override of any kind: not `--trust-unprotected`, not a ctx or repo config key, not an exclude list; the one per-repo input is the OWNER's risk policy, the user-scope automation profile's `risk_paths` (owner decision R5 as amended 2026-12-22 — which paths count as high-risk; protected-file, gate-config and trusted-root surfaces park whatever it says; only the owner sets it, never a run, lane, Manager or hook); the seventh — `scripts/rules-gate-verdict.sh` says no stamped countable must-check fails — has NO override either; the eighth — `automate-lanes.sh merge-overlap` finds no `complex` conflict with a live parallel wave, or the repo's merge-overlap policy is not `refuse` (Studio D80) — fails CLOSED under `refuse` when the check cannot be read; the ninth — the PR head contains the current base (GitHub compare `behind_by` 0, the same reading as `base_moved_since_ready`) — is read and merged inside ONE per-base merge lock, a kernel `flock` the gate holds, so two lanes never merge on the same base and a `kill -9` leaves no lock behind; the tenth — no owner note for the PR's lane is waiting, or handed over and not reported back on — has NO override either and is read again inside that lock); any failed / null / unreadable condition fails **CLOSED** (park + notify). **The gate is SELF-RESOLVING (red-team-hardening item 03): it computes its own conditions 2–10 from live `gh`/GraphQL/`classify-risk.sh`/`rules-gate-verdict.sh`/`automate-lanes.sh merge-overlap`/compare/owner-note reads — a caller cannot hand it a verdict** (a `ctx.json` carrying a gate-owned key — e.g. `high_risk`, `head_sha`, `review_decision` — is refused outright, `PARK: ctx_carries_gate_owned_key`, before any condition is even evaluated). `review-heal` (`/review-pr`) and Supervisor Phase 4.5 **NEVER merge** — they review-and-heal only and leave the PR open for a human (`READY`/`PASS`/`ESCALATED` are all terminal-stop, merge-identical). The positive-form invariant check is `grep -rn "gh pr merge --squash" loomwright/ | grep -viE "no |never |not "` — every path it prints must be one of the sanctioned surfaces enumerated in `skills/automate-loop/SKILL.md` §11 (split file `invariants.md`): the executor `loomwright/scripts/automate-helpers.sh`, its self-test, and docs, inventory rows and fixtures that only describe or quote the gate. That enumeration is the one list — check a new hit against it, never against a count restated here. (`commands/automate.md`'s own two mentions are correctly EXCLUDED by the `no|never|not` filter; review-heal / review-pr / RESULT_SCHEMAS likewise keep only their negative-assertion "never merges" mentions.) Adding a second executor anywhere else is a regression.

**Two review lenses, not four passes (the review-lane contract — invariant):** the `--until-mergeable` drain is **heal-only by default**, with one **Earned Fallback Review** that runs only when no review-producing lens verifiably posted (`no_review_lens_posted`) and fails closed *toward* running it; and **no per-subtask LLM reviewer is spawned at any threshold** — the deterministic `outputs_verified` gate plus tests/lint is the per-subtask gate, and Phase 4.5's integrated review is the sole LLM gate. The CI lens (`claude-review`) is static-only — every comment ends `execution: none` — and Phase 4.5 is the executing lens (scratch-dir repros of load-bearing claims under the EXECUTION DIRECTIVE, `agents/code-reviewer.md` §5). Authority: `skills/review-heal/SKILL.md` §"Earned Fallback Review" and `agents/orchestrator.md` §"Review Gate Policy".

**`/automate` single-drain ownership (invariant — do not break):** when the `automate-loop` engine runs an item it sets `.supervisor/config.json {"auto_review": false}` **around** the inner `/autonomous` RUN phase (both of Supervisor's default detached until-mergeable dispatch paths — step 5.5 and the `PostToolUse[Bash]` `gh pr create` hook — fire *during* `/autonomous`, so the toggle must wrap RUN, not DRAIN), then owns **exactly ONE** inline `/review-pr --until-mergeable` drain per pass — at most one owner-requested fix-now re-drain per item, strictly sequential (never concurrent), from the dismissed-findings decision step (`skills/automate-loop/SKILL.md` §6 — after the park at a sequential interactive READY park, before it at an escalated park). The toggle is a byte-for-byte backup to a transient `<run_id>.config-backup.json` restored in a finally-style cleanup (overwrite, or **delete if originally absent**; **malformed pre-existing config ⇒ abort**; RECONCILE restores a crash-stranded backup). This prevents a double until-mergeable drain racing the PR branch. RECONCILE's push retry (an `escalated` `push_failed` park with its fix commit still unpushed, `skills/automate-loop/per-item-loop.md` §6 step 4) is the escalated drain's next round, not a second drain: sequential, after that drain ended, and it re-parks if the push is refused again. Verifiable via `## Current`'s `suppressed_default_dispatch: true` + `owned_drain_started`/`owned_drain_result` and the absence of any detached `dispatch-pr-review.sh` artifact for the PR. **Under `--parallel N` this holds per lane:** a lane is its own clone with its own run file that runs this per-item loop for ONE item, so the toggle, the owned drain and the fix-now re-drain cap above are each lane's own (each lane's `## Run Config` names its own `config_backup` and each lane's `## Current` its own `suppressed_default_dispatch: true` — `docs/evidence/pa07-parallel-pilot-report.md` §"Drain ownership per lane"). The `--auto-merge` executor above stays the ONLY merge path for lanes too: a lane that parks on its own PR (single-lane or per-PR mode) whose run has the one merge setting on (the profile's `merge: auto`, or the run's `--auto-merge`; `lane.json` `auto_merge: true`, recorded by `lane-create`) puts its READY park through that same `gate-eval`, and a gate `MERGE` parks the lane for its normal close-out. No lane or wave subcommand merges a PR, `init-check` refuses `--auto-merge` under wave mode (`auto_merge_with_wave`) and on a `merge: never` repo, and the owner merges the wave PR (`skills/automate-loop/lanes.md` §"INIT (coordinator and lane)"). In an N > 1 wave, lane PRs carry `changelog.d/` fragments only and never bump; `wave-build` merges each lane PR's exact head into the wave branch, makes the version-bump fold that branch's last commit when the project has `scripts/bump-version.sh` (otherwise the release step is skipped and says so) and opens the wave PR, so one wave PR carries the bump; in branch mode the plugin pushes a lane's run history to the metadata branch only through `lane-convert-ready` at wave end, or `lane-remove --abandon` for a lane whose PR closed unmerged — each pushes the lane's non-claim files by exact list, then runs `trail-pr`'s evidence gate — so a done claim travels only for merged work (`skills/automate-loop/lanes.md` §"Terminal park — `ready_for_release`", §"Wave close — `wave-build`, then `fleet-closeout`" and §"Dismissed findings, tokens, RESUME, removal").

## Common Pitfalls

Full pitfall list relocated to `loomwright/docs/PITFALLS.md` §"Common Pitfalls" in the v15.21.0 diet — only the ones that bite every session stay here.

### Pre-push test run?
`bash scripts/ci-local.sh --affected`, in every session, foreground or background. GitHub CI runs the full suite on every PR and `ci` is a required check, so a full local run before a push only queues on the shared CI slots (`AGENT_GUIDELINES.md` §"Pre-push: one command"). `--affected` runs the suites mapped from your changed files plus the early set (every static CI gate); run the suites for anything it lists as not covered directly. It is a file-name map, not a CI result, so a meta-gate it misses shows up red on the PR, and you fix it there. A hand-rolled serial `test-*.sh` loop is slower, skips the root gates, and cannot see untracked files. If you do start a full run (`bash scripts/ci-local.sh`), it outlasts one tool call and gets backgrounded; wait for it with `bash scripts/ci-local.sh --wait` (exit 3 = still running, call again), never a `pgrep -f scripts/ci-local.sh` loop, which matches its own shell and never exits.

### Claimed work is "already merged" / "on main" but isn't (stale-branch trap)?
- Never assert git merge/PR state from memory or in-context summary — verify with `git log origin/$BASE_BRANCH` and `git branch --contains <sha>` before claiming work landed.
- This is the **v13.1.0→v14.0.0 stale-branch incident** (work branched from a stale base and re-implemented something already merged) that motivated the Supervisor's Phase 1.5 PRE-FLIGHT SYNC gate (see `loomwright/agents/supervisor.md` §"Phase 1.5: PRE-FLIGHT SYNC"). The Supervisor row in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Agent Invariants" keeps the quick reference — the Agent Roles table above is now purpose-only and no longer carries it.

### Agents don't understand project structure?
Update the project's CLAUDE.md with concrete patterns and references — descriptive anchors, or pinned line numbers per the citation convention above. Agents re-read at session start.

### Beads tasks not appearing?
`bd list` to check; ensure `bd init` ran. Beads is only used by Orchestrator/Product Owner — Supervisor/Launch Pad don't need it.

---

## References

- User-facing: `README.md`, `.claude-plugin/README.md`
- Standards: `AGENT_GUIDELINES.md`
- Manifests: `.claude-plugin/marketplace.json`, `loomwright/.claude-plugin/plugin.json`
- Schemas / contracts / failure modes: `loomwright/docs/{RESULT_SCHEMAS,ARCHITECTURE_CONTRACTS,FAILURE_ESCALATION,ARCHITECTURE,TELEMETRY,OBSERVABILITY,POINTER_AUDIT,PITFALLS,HOOKS,CAPABILITIES_CONTRACT,CORE_CONTRACT}.md`
- Skills index: `loomwright/skills/SKILLS_INDEX.md`
