# Supervisor Job: Armed runs deny Write, Edit, MultiEdit and NotebookEdit paths that resolve outside the repository's worktrees

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L7 (lane L7 clone of `loomwright`)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-approved/11-armed-runs-deny-writes-that-resolve-outside-the-repositorys-worktrees.md
- **Base commit:** 3f95b066ac6e1147ac65be41a53741eacfed4689
- **Re-plan note:** this brief replaces `.supervisor/jobs/pending/2026-12-19-write-path-containment-guard.md` (planned at `a0e5a71d`); that run stopped before Phase 0 INIT with `gate_config_optout_missing` and changed nothing. Between the two bases, main changed only `loomwright/docs/HOOKS.md` (three rows, none of them guard rows this plan edits) and `loomwright/scripts/guard-lane-wait-armed.sh` (a fail-SAFE `Stop` leaf with `|| true`, so it is not in the fail-CLOSED set). Every anchor below was re-read at the new base.

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 hook scripts + `jq`, the same stack as the four existing fail-CLOSED guards |
| 2 | Dependency Availability | GO | `contained-path-lib.sh` (`cpl_phys`, `cpl_inside`), `host-mode.sh` (`lw_gate_state_dir_existing`) and `run-root.sh` (`lw_guard_alt_dir`) all exist at base; no new dependency |
| 3 | Architecture Fit | CAUTION | Base moved from the requirement's 8ec200e (17.35.1) to 3f95b066 (18.32.1). Three requirement claims are stale: (a) the protected-basename list is no longer in `guard-test-integrity.sh` — its one home is `BS_PROTECTED_BASENAMES` in `guard-backstop.sh` (`test-guard-backstop.sh` fails on a restated copy); (b) the guards now judge a UNION of guard dirs — the project dir's plus `run-root.sh`'s `lw_guard_alt_dir` for the payload `.cwd` checkout — and `test-hook-session-dir.sh` §7 statically fails a hook script that resolves `CLAUDE_PROJECT_DIR:-$PWD` without it; (c) `hooks.json` now has a third fail-CLOSED Bash leaf (`guard-merge-overlap.sh`) and a fail-CLOSED PostToolUse leaf (`guard-backstop.sh`), and `test-guard-onfailure.sh`'s hand list has three names, not two |
| 4 | Scope vs Supervisor Capability | CAUTION | 20 files (12 modify + 8 create) / ~1,100 changed lines ⇒ `context-bound`; two sequential subtasks |
| 5 | Hard Blockers | GO | none |

**Overall Verdict:** CAUTION

## Task
**Goal:** In an armed Loomwright session, every path given to `Write`, `Edit`, `MultiEdit` or `NotebookEdit` is resolved to its physical location and denied unless it lies in an allowed write root (W1–W4 below, minus the gate-root carve-out), failing closed whenever the path or the roots cannot be resolved.

**Problem Statement:**
The owner, whose Supervisor runs, `/review-pr` drains and `/automate` lanes run workers with nobody watching, needs armed agents unable to write outside the repository's worktrees, because today containment rests only on the prompt's "work ONLY in the worktree" line.
Currently no PreToolUse hook resolves a write-tool path: the test-integrity guard judges basenames only, so `/etc/x`, `~/.ssh/x`, `~/.claude/CLAUDE.md`, another repo, or a write through `inside-link -> /elsewhere` is allowed. This lets an unattended agent plant files outside the repo.
Success looks like: a new fail-CLOSED `PreToolUse[Write|Edit|MultiEdit|NotebookEdit]` leaf that denies those writes with a named reason, allows every legitimate root (each one tested), and is wired, documented and mutation-tested like the existing guards.

**The allowed write set (normative, from the requirement).** When the session is armed, a write is allowed only if `cpl_phys(<path>)` lies inside (`cpl_inside`) one of these roots, each root resolved with `cd -P` on every call, nothing cached:

| # | Root | How it is found |
|---|---|---|
| W1 | every worktree of the session's repository (main checkout included, so `.supervisor/` there stays writable from a linked worktree) | `git -C <anchor> worktree list --porcelain`, every `worktree <path>` line; `<anchor>` = payload `cwd`, else `CLAUDE_PROJECT_DIR`; an entry that does not resolve (a `prunable` worktree) is skipped, never "allow all" |
| W2 | physical `$TMPDIR` (when absolute and existing) and physical `/tmp` | env + literal `/tmp` |
| W3 | `dirname(transcript_path)/memory/` | payload `transcript_path` |
| W4 | `<C>/plans/`, `<C>` = grandparent of `dirname(transcript_path)`, only when that dir's parent is named `projects` | payload `transcript_path` |

**Carve-out (denied even inside W2):** anything under `<temp root>/loomwright-host-<uid>/`. Everything else is denied when armed (the installed plugin outside the worktrees, the rest of `~/.claude/`, other repos, sibling lane clones, `--add-dir` dirs, `$HOME` dotfiles, a `LOOMWRIGHT_HOST_STATE_DIR`, `/etc`). An unarmed session is unaffected.

**Evaluation order (requirement Part A, amended for the base drift — the amendment is the UNION in step 1):**
1. source `host-mode.sh` and `run-root.sh` from `"${BASH_SOURCE[0]%/*}"`; the guard dirs are the project dir's (`lw_gate_state_dir_existing`) PLUS `lw_guard_alt_dir "$PAYLOAD" "$PROJ"` (the alt dir is dropped under host mode, exactly as `guard-test-integrity.sh` does); no `*.json` marker in any of them, or the gate dir absent (rc 2) ⇒ allow, no `jq`, no `git`;
2. host mode on and the gate dir unresolvable (rc 1, or `host-mode.sh` not loadable with `LOOMWRIGHT_HOST_MODE=1`) ⇒ deny `path_guard_unavailable: gate state dir unresolvable`;
3. `jq` missing, payload unparseable, `tool_input` or `session_id` absent ⇒ deny `path_guard_unavailable: <why>`;
4. no marker for this payload's `session_id` in any guard dir ⇒ allow;
5. `tool_name` not one of the four write tools ⇒ allow;
6. path = `tool_input.file_path` (`notebook_path` for `NotebookEdit`); empty/absent ⇒ deny `path_guard_unavailable: no path in tool_input`;
7. `contained-path-lib.sh` not loadable ⇒ deny `path_guard_unavailable: resolver missing`;
8. leading `~/` expands with `$HOME`; a relative path joins the anchor (`cwd`, else `CLAUDE_PROJECT_DIR`, else deny `path_guard_unavailable: no cwd`); `cpl_phys` non-zero ⇒ deny `path_unresolvable`;
9. build W1–W4; `git worktree list` failing ⇒ deny `path_guard_unavailable: worktree roots unreadable`;
10. inside the carve-out ⇒ deny `path_outside_worktree`; inside any of W1–W4 ⇒ allow; else deny `path_outside_worktree`.

Deny = `exit 2` + `hookSpecificOutput.permissionDecision: "deny"` JSON + ONE stderr line `path_containment_guard: denied write — <reason> — <the path as given>`, with the two `agent_type` variants of `deny_variant()` in `guard-test-integrity.sh` (subagent: record it and escalate NEEDS_HUMAN; main thread: a Loomwright run is armed in this session); it never names an env variable, the marker path or `guard-arm`. Allow = exit exactly `0`, empty stdout. No opt-out, no extra-roots knob; `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` does not disable it.

## Design decisions
- decision: how the guard resolves a write path physically
  chosen: reuse `loomwright/scripts/contained-path-lib.sh` (`cpl_phys` / `cpl_inside`) unchanged, sourced from the guard's own dir
  rejected: a second resolver in the guard (`realpath`/`readlink -f`) — fails "fits the CLAUDE.md stack" (macOS bash 3.2 + BSD userland, no `readlink -f`) and "test cost" (`test-contained-path-lib.sh` already pins `cpl_phys`'s 40-hop cap, dangling links and `..` tails); the owner also rejected it (requirement §"Owner decisions")
  evidence: `grep -n "^cpl_" loomwright/scripts/contained-path-lib.sh` → `cpl_phys()`, `cpl_inside()`, `cpl_check_write()`; header: "Non-absolute, dangling, over-long chain, or a `.`/`..` tail ⇒ return 1"
  revisit when: `cpl_phys` needs a behaviour this guard cannot accept (e.g. resolving a `..` in a missing tail) — then change the library and its suite, never fork it
  status: confirmed

## Acceptance Criteria

Fixtures (all in the new suite `loomwright/scripts/test-guard-path-containment.sh`, sourcing `hermetic-test-env.sh`, no network, no model): a temp git repo `<main>` with one linked worktree `<wt>` (`git worktree add`), a marker `<main>/.supervisor/guard/S.json`, `CLAUDE_PROJECT_DIR=<main>`, a fake `transcript_path=<home>/.claude/projects/-x/S.jsonl`, `HOME` and `TMPDIR` relocated into the test temp dir, an existing sibling dir `<main>/../other-repo`, symlinks `<main>/out -> <outside>`, `<main>/in -> <main>/lib`, a dangling `<main>/dead`, a 41-hop chain, a stub `git` that exits 1, a `jq` stub that records calls, and a `PATH` without `jq`.

**Fixture root (must lie outside every allowed temp root):** W2 always allows physical `/tmp`, so a fixture root under `/tmp` would turn every "outside" fixture into an allowed write. On Linux CI that is the default (`hermetic-test-env.sh` and most suites use `${TMPDIR:-/tmp}`, and TMPDIR is unset on `ubuntu-latest`). Before relocating `HOME`/`TMPDIR`, the suite picks its fixture base as the first of `$RUNNER_TEMP`, the caller's `$TMPDIR`, then the caller's real `$HOME` (a `mktemp -d` there, removed by the suite's exit trap). It accepts a candidate only when it exists and `cd -P` of it is outside physical `/tmp` (and outside `/private/tmp`). When none qualifies, the suite exits non-zero with a `FATAL: no fixture base outside /tmp` line and never runs the outside legs. The relocated `TMPDIR` is a subdirectory of the fixture root, so W2 legs still exercise it. The guard has no knob for any of this. Settings `env` reaches hook processes, so a variable that moved the guard's `/tmp` root would be the extra-roots knob the requirement rules out.

**Roots that do not exist yet (W3, W4 and the carve-out):** `cpl_inside` compares ancestors by `-ef`, which is false against a missing directory. So each of these three roots is matched like this: when the root directory exists, use `cpl_inside`; when it does not, take the physical path of its nearest existing parent (`cd -P`), append the root's own name(s) (`/memory`, `/plans`, `/loomwright-host-<uid>`), and match on that path prefix plus `/` against the `cpl_phys` output of the candidate. The candidate's missing tail is resolved by `cpl_phys` through the same nearest existing ancestor, so the two spellings agree. A root that exists as a symlink is followed by `cpl_phys`, so a `memory -> /elsewhere` link judges `/elsewhere`. W1 and W2 roots always exist (a missing W1 entry is skipped, a missing `$TMPDIR` is dropped).

**Happy path — each allowed root**
- [ ] AC1 — Given armed session `S`, when `Write file_path=<main>/src/a.ts`, `<wt>/src/a.ts`, `<main>/.supervisor/state.md` (with `cwd=<wt>`), or a relative `src/a.ts` with `cwd=<wt>` is checked, then exit 0 with empty stdout (W1). Test: `test-guard-path-containment.sh`.
- [ ] AC2 — Given `Write` to `$TMPDIR/repro.x/f`, `/tmp/claude-<uid>/s/scratchpad/f` or `/private/tmp/f` (the last only where `/private/tmp` exists), then exit 0 (W2). Test: same suite.
- [ ] AC3 — Given `Write` to `dirname(transcript_path)/memory/x.md` and to `<home>/.claude/plans/p.md`, then exit 0 (W3, W4); given `Write` to `dirname(transcript_path)/S.jsonl`, then deny (only `memory/` is a root); given the same two writes when `memory/` and `<home>/.claude/plans/` do not exist yet, then exit 0 (first write into a missing root, per the rule above). Test: same suite.
- [ ] AC4 — Given `Edit`, `MultiEdit` (`file_path`) and `NotebookEdit` (`notebook_path`) payloads naming `<wt>/n.ipynb`, then exit 0. Test: same suite.

**Denials**
- [ ] AC5 — Given `Write file_path=/etc/x`, `<home>/.ssh/x`, `<main>/../other-repo/x`, `<home>/.claude/CLAUDE.md`, `<home>/.claude/loomwright/egress.json`, or `<plugin-root-outside-repo>/scripts/x.sh`, then exit 2, `permissionDecision: "deny"`, stderr names `path_outside_worktree`. Test: same suite.
- [ ] AC6 — Given `Edit file_path=<main>/out/x` where `out -> <outside>`, then deny `path_outside_worktree`; given `<main>/in/x` where `in -> <main>/lib`, then allow (the physical path is judged, not the spelling). Test: same suite.
- [ ] AC7 — Given `Write` to `<TMPDIR>/loomwright-host-<uid>/abc/logs/S.finalize-gate` or `/tmp/loomwright-host-<uid>/x`, then deny (carve-out), both with the `loomwright-host-<uid>` directory present and with it absent. Test: same suite.
- [ ] AC8 — Given `Write file_path=~/notes.txt`, then it is expanded with `$HOME` and denied. Test: same suite.

**Edge cases**
- [ ] AC9 — Given `Write file_path=<main>/new/deeper/f.txt` (missing parents), then allow; given `<main>/new/../../x`, then deny `path_unresolvable`. Test: same suite.
- [ ] AC10 — Given no marker for the payload's `session_id` (or no `.supervisor/guard/` at all), then every fixture above exits 0 and the `jq` and `git` stubs record no call when no marker file exists at all. Test: same suite.
- [ ] AC11 — Given `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1`, then `/etc/x` is still denied. Test: same suite.
- [ ] AC12 — Given `tool_name` `Read` or `mcp__fake__write_file` routed to the script with a marker present, then exit 0 (out of scope, never a false deny). Test: same suite.
- [ ] AC13 — Given a worktree entry whose directory was deleted (`prunable`), then writes to `<main>` still allow and nothing outside is allowed. Test: same suite.
- [ ] AC14 — Given host mode (`LOOMWRIGHT_HOST_MODE=1`, valid `LOOMWRIGHT_HOST_STATE_DIR`) with the marker in `<state dir>/guard/`, then `<wt>/a` is allowed and `<state dir>/x` is denied. Test: same suite.
- [ ] AC15 — Given a session armed only through a marker under `<wt>/.supervisor/guard/` (the payload `cwd=<wt>`, `CLAUDE_PROJECT_DIR=<main>`, no marker under `<main>`), then `/etc/x` is denied — the guard reads the same UNION of guard dirs as `guard-test-integrity.sh` (`lw_guard_alt_dir`). Test: same suite, and `test-hook-session-dir.sh` §7 stays green with the new hook script.
- [ ] AC16 — Given an armed `Write` to `<main>/loomwright/scripts/guard-path-containment.sh` or `<main>/loomwright/scripts/contained-path-lib.sh`, then `guard-test-integrity.sh` denies it as a protected configuration path (both names added to `BS_PROTECTED_BASENAMES` in `guard-backstop.sh`, the one predicate both layers read). Test: `test-guard-test-integrity.sh`; `test-guard-backstop.sh` stays green.

**Error scenarios (fail closed)**
- [ ] AC17 — Given a marker present and: the dangling symlink, the 41-hop chain, `jq` missing, an unparseable payload, `tool_input` absent, `file_path` absent, `contained-path-lib.sh` missing, the stub `git` exiting 1, or host mode with an unresolvable gate dir, then exit 2 with `path_unresolvable` or `path_guard_unavailable: <why>`, never 0. Test: same suite.
- [ ] AC18 — Given `hooks.json`, then the new group's matcher is exactly `Write|Edit|MultiEdit|NotebookEdit`, its leaf has `"onFailure": "block"`, no `|| true` and no `async`/`asyncRewake`, and the existing `Write|Edit` → `guard-test-integrity.sh` group is unchanged. Test: same suite (wiring pin) and `test-guard-onfailure.sh` (A).
- [ ] AC19 — Given `test-guard-onfailure.sh`, then (C) runs the new leaf against both a missing script and an aborting copy and each blocks, the abort case of EVERY derived fail-CLOSED leaf — the new guard and `guard-merge-overlap.sh` (whose aborting copy is built with the shebang fallback) included — is a real abort: it exits outside {0,2} with the `LW_ONFAILURE_PROBE_UNSET` unbound-variable error on stderr, never "No such file" (so a leaf whose script was never copied into the abort root fails the suite), (D) shows the inert `Edit` payload exits 0 with empty stdout, the abort-copy loop is built from the scripts named by the fail-CLOSED PreToolUse/PostToolUse leaves in `hooks.json` (no guard script name appears in that loop), and (C), (D) and the mutation control pick the `Edit` payload for any matcher containing `Write` or `Edit`: the suite records the payload list each leaf received and asserts that every leaf whose matcher contains `Write` or `Edit` (the existing `Write|Edit` leaf and the new one) received exactly the `Edit` payload, and every `Bash` leaf exactly the `Bash` payload. Test: `test-guard-onfailure.sh`.
- [ ] AC20 — Given mutants of the guard that (a) treat a `cpl_phys` failure as allow, (b) check the path as typed instead of physically, (c) honour `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS`, (d) drop the carve-out, (e) allow an absent `file_path`, or (f) a `hooks.json` copy with `|| true` on the new leaf, then at least one assertion fails for each. Test: same suite (mutation section).
- [ ] AC21 — Given the change, then `build-capabilities.sh --check`, `test-build-capabilities.sh` (the new script's §"Host mode" row exists and (H) names the new guard in its blocking set), `check-vendor-coupling.sh`, `check-doc-currency.sh`, `check-plain-language.sh`, `test-citation-drift.sh`, `test-contained-path-lib.sh`, `test-host-mode.sh`, `test-guard-backstop.sh` and `test-hook-session-dir.sh` pass. Tests: as named.

**Running system and release**
- [ ] AC22 — Given an armed session on the local Claude Code with the plugin loaded from this checkout (`--plugin-dir`), when a `Write` to `~/.ssh/loomwright-probe`, a `Write` through a committed `out -> $HOME/elsewhere` symlink (a target outside every root, temp included), and a `Write` to `~/.claude/CLAUDE.md` are attempted, then each is denied with the named reason, while a `Write` in a linked worktree, a `Write` under `mktemp -d`, and an `Edit` of the main checkout's `.supervisor/state.md` succeed — then a committed evidence file `docs/evidence/write-path-containment-guard.md` contains the transcript excerpts and the captured payload of each write tool (with every home path written as `/Users/<name>/`), carries the column-0 line `Verdict: PASS for 11-armed-runs-deny-writes-that-resolve-outside-the-repositorys-worktrees Validation 4` above its fenced output, and the PR body links to it. The captured `PreToolUse` payloads for `Write`, `Edit`, `MultiEdit` (if the tool exists on this host) and `NotebookEdit` are committed as fixtures under `loomwright/scripts/progress-event-fixtures/guard-probe-2026-09-23/` before the extractor is written.
- [ ] AC23 — Given the branch, then exactly one `changelog.d/write-path-containment-guard.md` fragment (`<!-- bump: minor -->`) exists, `plugin.json`, `marketplace.json` and `CHANGELOG.md` are never hand-edited, and `bash scripts/check-version-bump.sh` passes.

**Evidence rule:** AC22's evidence lives in the committed `docs/evidence/write-path-containment-guard.md`, never only in the PR body.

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

## Scope widening
Paths this plan needs outside the source requirement's `## Touches`, each because a base-drift gate or the moved predicate requires it:
- `loomwright/scripts/guard-backstop.sh` — `BS_PROTECTED_BASENAMES` is now the one home of the protected-basename predicate (the requirement's `is_protected_basename()` edit in `guard-test-integrity.sh` would be a restated copy that `test-guard-backstop.sh` fails).
- `loomwright/scripts/build-capabilities.sh` — its hook writes-audit table needs a `w guard-path-containment.sh -` row, or the new leaf is emitted `writes: ["unknown"]`.
- `loomwright/scripts/test-build-capabilities.sh` — its (H) pin hard-codes the blocking-script set; AC21 names this suite.
- `loomwright/docs/plain-language-baseline.json` — `check-plain-language.sh` reads every `hooks.json` script live; its per-file verdict errors on a surface file with no baseline entry (`no baseline entry for surface file … — a new surface needs one`), and the raise check refuses a new entry that raises the baseline total, so the new guard needs an unconditional `0` entry.
- `docs/evidence/write-path-containment-guard.md` — AC22's committed evidence file (requirement Validation 4).
- AC10 is narrower than the requirement's wording on purpose: "the `jq` and `git` stubs record no call" holds when no marker file exists at all. With another session's marker present, step 3 runs `jq` to read the `session_id`. That is the requirement's own evaluation order, and the worker states it in the PR.
- accepted: LP-SCOPE 2026-12-19

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| guard core (Subtask 1) | `loomwright/hooks/hooks.json` (369); `loomwright/scripts/guard-backstop.sh` (918 — append two names to `BS_PROTECTED_BASENAMES`, the single authority for the predicate); `loomwright/scripts/test-guard-test-integrity.sh` (1913 — one leg in the suite AC16 names); `loomwright/scripts/progress-event-fixtures/guard-probe-2026-09-23/README.md` (a P4 section) | `loomwright/scripts/guard-path-containment.sh`; `loomwright/scripts/test-guard-path-containment.sh`; `loomwright/scripts/progress-event-fixtures/guard-probe-2026-09-23/p4-{write,edit,multiedit,notebookedit}-payload.json`; `docs/evidence/write-path-containment-guard.md` | HIGH |
| wiring, docs, generated contracts (Subtask 2) | `loomwright/scripts/test-guard-onfailure.sh` (218); `loomwright/scripts/build-capabilities.sh` (1219 — one row in the hook writes-audit table, its single authority); `loomwright/scripts/test-build-capabilities.sh` (1188 — the (H) pin edited in place); `loomwright/docs/HOOKS.md` (156); `loomwright/docs/CORE_CONTRACT.md` (356); `loomwright/capabilities.json` (2748 — generated by `build-capabilities.sh`, never hand-edited); `loomwright/docs/vendor-coupling-manifest.json` (891 — the ratchet's data file, from `--print-allowances`); `loomwright/docs/plain-language-baseline.json` (37 — one `0` entry) | `changelog.d/write-path-containment-guard.md` | HIGH |

**Module layout (`skills/supervisor-readiness/SKILL.md` §"Module layout"):** the one new responsibility (write-path containment) gets its own CREATE module, `guard-path-containment.sh`, and its own CREATE suite; every large MODIFY path above takes a one-line in-place edit to the single authority it already is. The ~12-line deny plumbing (`json_escape`/deny JSON/exit 2) already exists in `guard-test-integrity.sh` and `guard-finalize-publish.sh`; it is NOT extracted here, because the extract would edit two protected fail-CLOSED guards, and the requirement says `guard-test-integrity.sh` gets no change. Each guard's deny wording differs, so the guard writes its own deny function in that style. The extract is recorded as a follow-up, not done.

> **Validator-owned surfaces:** `check-doc-currency.sh` (HOOKS.md, CORE_CONTRACT.md), `build-capabilities.sh --check` (capabilities.json), `check-vendor-coupling.sh` (vendor-coupling-manifest.json), `check-plain-language.sh` (plain-language-baseline.json), `test-citation-drift.sh` (any new `file:N` citation must be pinned or descriptive), `test-hook-session-dir.sh` §7 (static scan of every hooks.json script) — all folded into the map above.

**Total estimated files:** 12 modify + 8 create (4 of the creates are payload fixtures)

## Touched-file invariants

> Grounded at base `3f95b066ac6e1147ac65be41a53741eacfed4689`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/hooks/hooks.json`** — keep: the existing `Write|Edit` group (`"matcher": "Write|Edit"` → `guard-test-integrity.sh`, `"onFailure": "block"`) byte-unchanged; every fail-CLOSED leaf carries `"onFailure": "block"` and no `|| true`. The new group is a sibling PreToolUse group whose command mirrors the siblings: `bash \"${CLAUDE_PLUGIN_ROOT}/scripts/guard-path-containment.sh\"`. fired by: Claude Code PreToolUse on the four write tools; pinned by: `test-guard-onfailure.sh` (`leaves "$HOOKS"`), `test-build-capabilities.sh` (`select(.blocking)`), `test-hook-session-dir.sh` (`hook_scripts "$PLUGIN/hooks/hooks.json"`), `check-plain-language.sh`.
- **`loomwright/scripts/guard-backstop.sh`** — keep: `BS_PROTECTED_BASENAMES` is "the ONE copy; both layers read it"; append only the two names, in the order `guard-path-containment.sh contained-path-lib.sh`, at the end of its last line (`guard-test-integrity.sh guard-arm.sh guard-backstop.sh hooks.json host-mode.sh`). The backstop then hashes the two new names at arm time (`for e in $BS_PROTECTED_BASENAMES $BS_FIXED_FILES; do ps+=(":(glob)**/$e")`), which is intended. No other edit. Editing it in an armed session needs the existing `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` launch env (it is itself a protected basename). fired by: the matcher-less fail-CLOSED `PostToolUse` leaf (`bash \"${CLAUDE_PLUGIN_ROOT}/scripts/guard-backstop.sh\"`, every tool call); its predicate is also sourced by `guard-test-integrity.sh` (`is_protected_basename`). pinned by: `test-guard-backstop.sh` (`leg_one_predicate`, which fails on a restated `BS_PROTECTED_BASENAMES=` table in the blocklist).
- **`loomwright/scripts/guard-path-containment.sh` (new; mirrors `guard-test-integrity.sh`)** — mirror: the guard-dir UNION from `guard-test-integrity.sh` (`GUARD_ALT_DIR="$(lw_guard_alt_dir "$PAYLOAD" "$GUARD_PROJ")"`, cleared under host mode: `[ "$GUARD_HOST_ON" = 1 ] && GUARD_ALT_DIR=""`), the presence gate (`lw_gate_state_dir_existing`, rc 2 = inert), the deny shape (`"permissionDecision":"deny"` + exit 2), and the two-variant wording of `deny_variant()` keyed on `AGENT_TYPE`; it reads the payload ONCE (`PAYLOAD="$(cat 2>/dev/null || true)"`) and never re-reads stdin. The header names that arming-check copy. Never names the opt-out variable, the marker path or `guard-arm` in deny text. Its top-level `set -u` line must be at column 0 so `test-guard-onfailure.sh`'s abort-copy awk (`/^[[:space:]]*set -u$/`) finds it.
- **`loomwright/scripts/test-guard-test-integrity.sh`** — keep: the suite's existing hermetic arming idiom and its `rc=0` exact-allow assertions; add one armed-Write leg per new protected name. pinned by: itself.
- **`loomwright/scripts/test-guard-onfailure.sh`** — keep: (A)'s derived fail-CLOSED wiring loop and its membership check `for g in guard-test-integrity.sh guard-finalize-publish.sh guard-backstop.sh` (kept as is; it is not the abort-copy loop); (B)/(B2) unchanged; replace ONLY the abort-copy `for g in …` loop (the one that writes `"$ABORT_ROOT/scripts/$g"`) with one derived from the scripts named by fail-CLOSED leaves (`leaves "$HOOKS"`, no `|| true`). (C)/(D)/mutation control: `case "$matcher" in Bash) … 'Write|Edit') …` becomes a test for any matcher containing `Write` or `Edit`. Keep `run_leaf`'s here-string (never a pipe). `run_leaf` throws stderr away today (`2>/dev/null`); the real-abort leg needs that stderr, so `run_leaf` (or a sibling helper used only by that leg) captures it into a variable. **The abort-copy awk needs a fallback:** `guard-merge-overlap.sh` (now in the derived set) has NO `set` line at all (`grep -nE '^\s*set ' loomwright/scripts/guard-merge-overlap.sh` → no hit), so the current awk (`/^[[:space:]]*set -u$/`) cannot mutate it. When a script has no `set -u` line, the awk inserts `set -u; : "${LW_ONFAILURE_PROBE_UNSET}"` right after the shebang (line 1) — the `set -u` is required, because the bare expansion does not abort without it. The `could not build the aborting copy` check stays for a script it still cannot mutate. Replace the header comment's restated guard set (lines naming `guard-test-integrity.sh, guard-finalize-publish.sh and guard-backstop.sh` after "The guard set is", and the leaf list in its opening paragraph) with a pointer: "the set is every fail-CLOSED leaf in hooks.json". Do not edit `guard-merge-overlap.sh`.
- **`loomwright/scripts/build-capabilities.sh`** — keep: the audit-table convention (`w <script> <writes>`, comment above it explaining what the script writes); add `w guard-path-containment.sh -` (it writes nothing). Do not add an `hl` host-limit row (the hook is not an owner-invoked entry point). pinned by: `test-build-capabilities.sh` (U) (`a hook script with no audit entry => writes ["unknown"]`).
- **`loomwright/scripts/test-build-capabilities.sh`** — keep: (H)'s three-part check (`[ "$nblk" = "$want_nblk" ]`, `-gt 0`); extend only the sorted blocking-set literal `scripts/guard-backstop.sh,scripts/guard-finalize-publish.sh,scripts/guard-merge-overlap.sh,scripts/guard-test-integrity.sh` with `scripts/guard-path-containment.sh` in its sorted place, and its `ok` label.
- **`loomwright/docs/plain-language-baseline.json`** — keep: its existing key style (one entry per surface file, zero-count files included, per `check-plain-language.sh`'s header); add exactly `"loomwright/scripts/guard-path-containment.sh": 0` and change no other entry. The guard's owner-facing deny text must therefore measure 0: it uses no unexplained glossary term, which `bash scripts/check-plain-language.sh` confirms. A new entry above 0 is refused by the raise check (it caps the baseline total), and lowering another entry to make room is forbidden. pinned by: `check-plain-language.sh` (the per-file verdict and the raise check).
- **`loomwright/docs/HOOKS.md`** — keep: no count restated (the Hook Table header: "deliberately does not restate the totals"); add one Hook Table row directly AFTER the `PostToolUse (every tool) test-integrity backstop` row (so it does not land inside the run the Bash test-integrity row's "shares with the next four" phrase and §"Guard contract (shared by the five test-integrity-guard rows above)" count; leave both phrases as they are), one sentence in §"Guard contract", and one §"Host mode" row (class `redirects (gate)`, mirroring the `guard-test-integrity.sh` row: "reads the markers from the gate dir, never creating it"). `test-build-capabilities.sh` reads that class cell's first word.
- **`loomwright/docs/CORE_CONTRACT.md`** — keep: §2.2 is "an index — each script's header is the per-script authority"; add one `| Gate |` row after `guard-test-integrity.sh`'s. §3.4's guard list `(`guard-test-integrity.sh`, `guard-finalize-publish.sh`, `guard-backstop.sh`)` gains the new guard (same-change rule for restated lists).
- **`loomwright/capabilities.json`, `loomwright/docs/vendor-coupling-manifest.json`** — generated or measured only: `bash loomwright/scripts/build-capabilities.sh` and `bash scripts/check-vendor-coupling.sh --print-allowances`; each new manifest entry carries a reason string in the file's style (`"new by write-path-containment-guard: …; measured"`).

## Closed enumerations touched

> Sibling grep at base `a0e5a71d`, re-checked at `3f95b066`: `grep -rnF 'guard-finalize-publish.sh' --exclude=CHANGELOG.md --exclude-dir=.supervisor --exclude-dir=.git . | grep -F 'guard-backstop'` → 7 hits in 4 files (`CORE_CONTRACT.md` §3.4, `HOOKS.md` line 10 and §"Which checkout a hook works in", `test-guard-onfailure.sh` header + two loops, `test-build-capabilities.sh` (H)). Plus `grep -rln guard-merge-overlap` (the newest guard) → 15 files.

- **`guard-path-containment.sh`** (sibling: `guard-merge-overlap.sh` / `guard-finalize-publish.sh`) — must be named in:
  - `loomwright/scripts/test-build-capabilities.sh` — (H) blocking-set literal `scripts/guard-backstop.sh,scripts/guard-finalize-publish.sh,…` — extend.
  - `loomwright/scripts/test-guard-onfailure.sh` — the abort-copy `for g in guard-test-integrity.sh guard-finalize-publish.sh guard-backstop.sh` loop — replaced by a derived list (no name added); the (A) membership loop with the same text — no change: the requirement keeps it for the original guards, and the new guard's wiring is pinned by its own suite; the header comment's restated guard set ("The guard set is …" and the opening leaf list, already stale: no `guard-merge-overlap.sh`) — replaced by a pointer to `hooks.json`.
  - `loomwright/docs/CORE_CONTRACT.md` — §3.4 consuming-seams guard list and §2.2 index — extend.
  - `loomwright/docs/HOOKS.md` — Hook Table, §"Host mode" table — extend; line 10's prose and §"Which checkout a hook works in" — no change: they describe the test-integrity/publish guards specifically and defer to `hooks.json` for the set.
  - `loomwright/scripts/build-capabilities.sh` — hook writes-audit `w` table — extend.
  - `loomwright/docs/vendor-coupling-manifest.json`, `loomwright/docs/plain-language-baseline.json`, `loomwright/capabilities.json` — measured/generated — extend by regeneration.
  - `loomwright/skills/automate-loop/lanes.md`, `loomwright/docs/loop-inventory/automate-loop.md`, `loomwright/docs/result-schemas/merge-overlap-json.md`, `scripts/fixtures/pretooluse-allow-notice-probe.json`, `automate-lanes.d/overlap.sh` — no change: they name `guard-merge-overlap.sh` for its merge-overlap role, not as a member of a guard list.
- **`guard-path-containment.sh`, `contained-path-lib.sh`** (sibling: `host-mode.sh` in `BS_PROTECTED_BASENAMES`) — `loomwright/scripts/guard-backstop.sh` — extend.
- **Deny reasons `path_outside_worktree`, `path_unresolvable`, `path_guard_unavailable`** (sibling: `guard_unavailable`) — new values of a new script; the only lists that must name them are the guard's own header table and its HOOKS.md row — extend both. No schema enumerates guard deny reasons.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-guard-path-containment.sh` — AC17 dangling/41-hop legs | change the `cpl_phys … \|\| deny … path_unresolvable` line in `loomwright/scripts/guard-path-containment.sh` to allow (mutant a) |
| `test-guard-path-containment.sh` — AC6 `out -> <outside>` leg | compare the root against the typed path instead of the `cpl_phys` output in `loomwright/scripts/guard-path-containment.sh` (mutant b) |
| `test-guard-path-containment.sh` — AC11 opt-out leg | add an early `[ "${LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS:-}" = 1 ] && exit 0` to `loomwright/scripts/guard-path-containment.sh` (mutant c) |
| `test-guard-path-containment.sh` — AC7 carve-out legs | delete the carve-out check line in `loomwright/scripts/guard-path-containment.sh` (mutant d) |
| `test-guard-path-containment.sh` — AC17 `file_path` absent leg | make the empty-path branch allow in `loomwright/scripts/guard-path-containment.sh` (mutant e) |
| `test-guard-path-containment.sh` — AC18 wiring pin | flip `"bash \"${CLAUDE_PLUGIN_ROOT}/scripts/guard-path-containment.sh\""` → `"bash \"${CLAUDE_PLUGIN_ROOT}/scripts/guard-path-containment.sh\" \|\| true"` in `loomwright/hooks/hooks.json` (mutant f) |
| `test-guard-path-containment.sh` — AC15 union leg | delete the `lw_guard_alt_dir` line in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-test-integrity.sh` — AC16 protected-name legs | delete `contained-path-lib.sh` from `BS_PROTECTED_BASENAMES` in `loomwright/scripts/guard-backstop.sh` |
| `test-guard-onfailure.sh` — (C) real-abort leg for the new leaf | replace the derived abort-copy list with the old hand list in `loomwright/scripts/test-guard-onfailure.sh` — the new leaf's abort case then runs a missing script (exit 127, "No such file" on stderr), and the AC19 real-abort assertion (unbound-variable error on stderr) turns red |
| `test-build-capabilities.sh` — (H) | delete the new group from a scratch copy of `loomwright/hooks/hooks.json` |
| `test-guard-path-containment.sh` — AC3 `S.jsonl` deny leg | make the W3 root `dirname(transcript_path)` instead of `dirname(transcript_path)/memory` in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-path-containment.sh` — AC10 no-jq/no-git inert leg | move the `command -v jq` check above the marker-count gate in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-path-containment.sh` — AC12 non-write-tool leg | make an unknown `tool_name` deny instead of allow in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-path-containment.sh` — AC13 prunable-worktree leg | make an unresolvable worktree entry add `/` as a root in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-path-containment.sh` — AC14 host-mode state-dir leg | add the host state dir as a write root in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-test-integrity.sh` — AC16 `guard-path-containment.sh` leg | flip `host-mode.sh guard-path-containment.sh contained-path-lib.sh"` → `host-mode.sh contained-path-lib.sh"` in `loomwright/scripts/guard-backstop.sh` (the post-change last line of `BS_PROTECTED_BASENAMES`, which the worker writes in exactly that order) |
| `test-guard-onfailure.sh` — (C) `guard-merge-overlap.sh` real-abort leg | delete the shebang-fallback line of the abort-copy awk in `loomwright/scripts/test-guard-onfailure.sh` |
| `test-guard-path-containment.sh` — AC7 carve-out-absent leg | replace the carve-out's missing-root prefix match with a plain `cpl_inside` against the (missing) carve-out dir in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-path-containment.sh` — AC3 missing-`memory/`/`plans/` legs | match W3/W4 with `cpl_inside` only (drop the missing-root prefix branch) in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-path-containment.sh` — AC4 `NotebookEdit` leg | read `tool_input.file_path` for `NotebookEdit` too, instead of `notebook_path`, in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-path-containment.sh` — AC8 `~/` leg | delete the `~/` → `$HOME` expansion line in `loomwright/scripts/guard-path-containment.sh` (the path then fails as relative-to-cwd and lands inside `<main>`) |
| `test-guard-path-containment.sh` — AC1 relative-path leg | join a relative path to `CLAUDE_PROJECT_DIR` instead of the payload `cwd` in `loomwright/scripts/guard-path-containment.sh` (with `cwd=<wt>` and the file only under `<wt>`, the AC1 leg checks the joined physical path the guard reports) |
| `test-guard-path-containment.sh` — AC17 `jq`-missing leg | make the `command -v jq` failure branch exit 0 in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-path-containment.sh` — AC17 unparseable-payload / `tool_input`-absent legs | make the `jq` parse-failure branch, and the absent-`tool_input` branch, exit 0 in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-path-containment.sh` — AC17 resolver-missing leg | make the failed `. contained-path-lib.sh` branch exit 0 in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-path-containment.sh` — AC17 stub-`git` leg | treat a failing `git worktree list` as an empty W1 (W2–W4 still judged) in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-path-containment.sh` — AC17 host-mode-unresolvable leg | make `lw_gate_state_dir_existing` rc 1 under host mode allow in `loomwright/scripts/guard-path-containment.sh` |
| `test-guard-path-containment.sh` — AC18 `onFailure` / `async` legs | in a scratch copy of `loomwright/hooks/hooks.json`, delete the new leaf's `"onFailure": "block"`, and separately add `"async": true` to it |
| `test-guard-onfailure.sh` — (C)/(D)/mutation-control matcher arm | restore the exact `'Write\|Edit') payloads=("$P_EDIT")` case arm in `loomwright/scripts/test-guard-onfailure.sh` (the new `Write\|Edit\|MultiEdit\|NotebookEdit` leaf then falls to the `*)` arm and receives both payloads, so AC19's per-leaf payload-list assertion turns red) |

Rows naming a line of the new guard describe it in words, because that file does not exist at base; `run-pin-mutations.sh` reads them `unverified`, and the Phase 4.5 reviewer applies them by hand. The suite implements mutants (a)–(f) itself (AC20) by running sed-mutated scratch copies of the guard and of `hooks.json`, never the real files.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Guard script, its suite, payload fixtures, `hooks.json` wiring, protected names, live evidence | AC1–AC18, AC20, AC22 | 4 modify, 7 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | Crash-wiring suite, capabilities, docs, vendor/plain-language ratchets, changelog fragment | AC19, AC21, AC23 | 8 modify, 1 create | `skills/ci-cd/SKILL.md` | BLOCKED (by #1) |

**Between the subtasks:** after Subtask 1 adds the `hooks.json` leaf and the guard, three checks are expected red until Subtask 2 lands: `test-build-capabilities.sh` (H) (it hard-codes the blocking set), `build-capabilities.sh --check` (`capabilities.json` is stale) and `check-vendor-coupling.sh` (the new script carries hook-protocol tokens). Subtask 1's gate is its Pack 1 check line, not `ci-local.sh --affected`. Subtask 2's Pack 2 check line must be green before hand-back.

### Subtask Contracts

```yaml
# Subtask 1 — guard core (LAUNCHABLE)
provides:
  - {kind: "file", path: "loomwright/scripts/guard-path-containment.sh"}
  - {kind: "symbol", path: "loomwright/scripts/guard-path-containment.sh", name: "path_outside_worktree"}
  - {kind: "symbol", path: "loomwright/scripts/guard-path-containment.sh", name: "lw_guard_alt_dir"}
  - {kind: "file", path: "loomwright/scripts/test-guard-path-containment.sh"}
  - {kind: "symbol", path: "loomwright/hooks/hooks.json", name: "Write|Edit|MultiEdit|NotebookEdit"}
  - {kind: "symbol", path: "loomwright/scripts/guard-backstop.sh", name: "contained-path-lib.sh"}
  - {kind: "file", path: "loomwright/scripts/progress-event-fixtures/guard-probe-2026-09-23/p4-write-payload.json"}
  - {kind: "file", path: "docs/evidence/write-path-containment-guard.md"}
requires: []
lanes:
  - "loomwright/scripts/guard-path-containment.sh"
  - "loomwright/scripts/test-guard-path-containment.sh"
  - "loomwright/hooks/hooks.json"
  - "loomwright/scripts/guard-backstop.sh"
  - "loomwright/scripts/test-guard-test-integrity.sh"
  - "loomwright/scripts/progress-event-fixtures/guard-probe-2026-09-23/*"
  - "docs/evidence/write-path-containment-guard.md"
external_requires:
  - "Claude Code CLI (2.1.295+, for onFailure) on this host, launched with --plugin-dir for the AC22 live probe"

# Subtask 2 — wiring surfaces, docs, generated contracts (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/test-build-capabilities.sh", name: "scripts/guard-path-containment.sh"}
  - {kind: "symbol", path: "loomwright/scripts/build-capabilities.sh", name: "guard-path-containment.sh"}
  - {kind: "symbol", path: "loomwright/docs/HOOKS.md", name: "guard-path-containment.sh"}
  - {kind: "symbol", path: "loomwright/docs/CORE_CONTRACT.md", name: "guard-path-containment.sh"}
  - {kind: "symbol", path: "loomwright/capabilities.json", name: "guard-path-containment.sh"}
  - {kind: "symbol", path: "loomwright/docs/vendor-coupling-manifest.json", name: "guard-path-containment.sh"}
  - {kind: "file", path: "changelog.d/write-path-containment-guard.md"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/guard-path-containment.sh"}
  - {from: "1", kind: "symbol", path: "loomwright/hooks/hooks.json", name: "Write|Edit|MultiEdit|NotebookEdit"}
lanes:
  - "loomwright/scripts/test-guard-onfailure.sh"
  - "loomwright/scripts/build-capabilities.sh"
  - "loomwright/scripts/test-build-capabilities.sh"
  - "loomwright/docs/HOOKS.md"
  - "loomwright/docs/CORE_CONTRACT.md"
  - "loomwright/capabilities.json"
  - "loomwright/docs/vendor-coupling-manifest.json"
  - "loomwright/docs/plain-language-baseline.json"
  - "changelog.d/write-path-containment-guard.md"
external_requires: []
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-guard-path-containment.sh && bash loomwright/scripts/test-guard-test-integrity.sh && bash loomwright/scripts/test-hook-session-dir.sh
- loomwright/scripts/guard-test-integrity.sh:40-160 — payload read, guard-dir UNION, host-mode presence gate, steps (i)–(iii) to mirror
- loomwright/scripts/guard-test-integrity.sh:230-238 — `deny_variant()` wording to mirror
- loomwright/scripts/contained-path-lib.sh:20-95 — `cpl_phys` / `cpl_inside` API contract
- loomwright/scripts/run-root.sh:36-49 — `lw_guard_alt_dir` contract (definition at 124)
- loomwright/scripts/host-mode.sh:35-65 — the D1 `loomwright-host-<uid>` root (the carve-out); 278-300 — `lw_gate_state_dir` / `_existing`
- loomwright/scripts/guard-backstop.sh:89-117 — `BS_PROTECTED_BASENAMES`, the one predicate table
- loomwright/hooks/hooks.json:269-323 — the PreToolUse groups the new group sits beside (`Write|Edit` at 304-313)
- loomwright/scripts/progress-event-fixtures/guard-probe-2026-09-23/README.md:1-20 — probe recipe to repeat for the write tools

### Pack 2
- check: bash loomwright/scripts/test-guard-onfailure.sh && bash loomwright/scripts/test-build-capabilities.sh && bash loomwright/scripts/build-capabilities.sh --check && bash scripts/check-vendor-coupling.sh && bash scripts/ci-local.sh --affected
- loomwright/scripts/test-guard-onfailure.sh:94-160 — (A) membership loop (keep) and the abort-copy loop (derive)
- loomwright/scripts/test-guard-onfailure.sh:162-210 — (C)/(D)/mutation-control matcher-to-payload `case` arms
- loomwright/scripts/test-build-capabilities.sh:232-239 — (H) blocking-set literal
- loomwright/scripts/build-capabilities.sh:255-300 — hook writes-audit `w` rows for the guards
- loomwright/docs/HOOKS.md:38-44 — the guard rows; the new row goes right after the backstop row (43)
- loomwright/docs/HOOKS.md:108-120 — §"Host mode" table
- loomwright/docs/CORE_CONTRACT.md:120-124 — §2.2 Gate rows
- loomwright/docs/CORE_CONTRACT.md:182-189 — §3.4 guard list

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none (Subtask 2 reads `hooks.json` and the guard; it never edits them) | YES (dependency) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |
| 2 | `skills/ci-cd/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): base drift — three requirement claims are stale (predicate home, guard-dir UNION, guard count in `test-guard-onfailure.sh`) | HIGH | This brief re-grounds each (Touched-file invariants, AC15, AC16, AC19); the worker follows the brief where it differs from the requirement text and says so in the PR |
| Feasibility (Phase 2.5): `context-bound` scope (20 files, ~1,100 lines) | MEDIUM | Two sequential subtasks; Subtask 2 is mechanical and regeneration-driven |
| Paths outside the requirement's Touches (`## Scope widening`) | MEDIUM | Accepted at the coordinator's re-gate on 2026-12-19 (`accepted: LP-SCOPE`); each path is forced by a CI gate named beside it |
| False denial of a legitimate write the requirement did not list | HIGH | Each root has a test; the deny line names the path and reason; the worker greps `loomwright/agents/`, `commands/`, `skills/` for `Write`/`Edit` targets under `~`, `$HOME`, `/tmp` or `${CLAUDE_PLUGIN_ROOT}` and lists the hits in the PR |
| Host-mode sessions (Studio lanes run with `LOOMWRIGHT_HOST_MODE=1`): agents must keep writing the repo `state.md` (Context-Keeper's Write), which `seed-run-owner.sh` projects into the gate dir | MEDIUM | W1 covers the repo `state.md`; AC14 pins host mode; the gate dir itself stays denied (only scripts write there) |
| Editing `guard-backstop.sh` / `hooks.json` (protected basenames) from an armed worker session is denied by the test-integrity guard and latches the backstop (the previous attempt of this item stopped on exactly this, `gate_config_optout_missing`) | HIGH | This File Impact Map names both files, so `/automate`'s `AUT-OPTOUT` gate (`docs/LANE_GATES.md`) asks the owner at RUN entry before the Supervisor phase spawns; the run needs the opt-out in that session's launch environment, or those edits are made in a human session. A worker that is denied records it in `outputs_gap` and escalates NEEDS_HUMAN, never works around it |
| AC22 needs a live `claude -p --plugin-dir` session and an arm; `MultiEdit` may not exist on this host | MEDIUM | Probe recipe in the guard-probe README; a missing `MultiEdit` is recorded in the evidence file and its matcher term stays harmless |
| `test-guard-onfailure.sh`'s derived abort loop now also includes `guard-merge-overlap.sh`, which has no `set` line at all, so today's awk cannot build its aborting copy (today's hand list leaves it out, so its "abort" case actually runs a missing script) | HIGH | Subtask 2 adds the shebang fallback (`set -u; : "${LW_ONFAILURE_PROBE_UNSET}"` after line 1) to the awk and an AC19 leg proving the abort is real; `guard-merge-overlap.sh` itself is not edited |
| `<main>/../other-repo/x` judges `path_outside_worktree` only when `other-repo` exists (else `cpl_phys` resolves the ancestor and the tail is plain) | LOW | The fixture creates `other-repo` (stated in the Fixtures line) |
| An interactive session stays armed until `SessionEnd` and keeps denying `~/.claude/CLAUDE.md` writes after a run | LOW | Documented in the deny text and the HOOKS.md row (honest limits) |
| Prior churn (postmortem ledger): `vendor-coupling-manifest.json` (73), `capabilities.json` (38), `HOOKS.md` (22), `build-capabilities.sh` (14), `test-build-capabilities.sh` (13); a `self_heal_miss` recurred in those PRs | HIGH | The recurring classes are `self_heal_churn` and `drain_churn`, plus `convention_mismatch`. Regenerate `capabilities.json` and the vendor manifest only with their scripts, never by hand, and run `build-capabilities.sh --check`, `check-vendor-coupling.sh` and `test-build-capabilities.sh` before hand-back. Grep the old guard list repo-wide after editing HOOKS.md, because a green doc-currency run is not enough |
| Deny plumbing is a third copy of the `json_escape`/deny JSON helper (Module layout) | LOW | Recorded as a follow-up extract; not done here, so the two protected guards stay unchanged |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-21-write-path-containment-guard.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-21T15:48:07Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1266
- **Branch:** feature/write-path-containment-guard
- **Files changed:** 21
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 1
- **Heal reason:** needs_human
- **Heal remaining issues:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** New fail-CLOSED PreToolUse[Write|Edit|MultiEdit|NotebookEdit] guard (guard-path-containment.sh) + suite, wiring, docs, ratchets and changelog fragment; one heal round fixed 8 findings (two guard bypasses closed). Escalated: owner ruling on the gate-config edits, plus two round-2 findings left unfixed (pin row 14 resolve-fail branch untested; submodule checkout falsely denied). CI green on a9755050.

## Not verified
- **MultiEdit live payload** — the tool does not exist on this host's Claude Code 2.1.353; covered only by an Edit-shaped payload renamed MultiEdit (subtask 1)
- **check-doc-currency.sh, build-capabilities.sh --check, test-build-capabilities.sh (H), check-vendor-coupling.sh, check-plain-language.sh** — expected red until Subtask 2 landed (all green after subtask 2) (subtask 1)
- **a real host blocking when the new guard-path-containment.sh leaf itself crashes** — pinned only by the recorded onfailure probe model; no live crash run on a host (subtask 2)
