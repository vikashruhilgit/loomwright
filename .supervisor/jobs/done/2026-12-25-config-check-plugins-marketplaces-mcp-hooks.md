# Supervisor Job: Unattended runs refuse to start when plugins, marketplaces, MCP servers or settings hooks differ from the owner's approved config (run-start config check, part 2 of 3)

## Environment
- **Project:** L34 (the `loomwright-lanes` lane clone of the loomwright marketplace repo)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-approved/08b-config-check-plugins-marketplaces-mcp-hooks.md
- **Base commit:** 2a031d02a87e067b7cea2e47ff3e3a7f8db34679

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash 3.2 + jq + `shasum`/`sha256sum`, the same stack as `config-integrity.sh` (08a, merged in a4d9eab5) |
| 2 | Dependency Availability | GO | No new dependency. The legs read JSON files with jq; hashing reuses the `shasum -a 256 → sha256sum → openssl` chain already used in the repo |
| 3 | Architecture Fit | GO | The requirement adds legs to an existing check, file and `approve`; no new call site, status or `pause_reason` |
| 4 | Scope vs Supervisor Capability | CAUTION | About 30 files and well over 800 changed lines (four legs, about 15 test cases, a fixture tree). `context-bound` split into 3 subtasks that run in sequence |
| 5 | Hard Blockers | CAUTION | (a) The plan needs files outside the requirement's Touches (`config-integrity.d/`, `test-config-integrity.d/`, `vendor-coupling-manifest.json`); see `## Scope widening`. (b) Validation 3 needs a live session with a scratch `HOME`, and 08a's evidence shows this Mac could not authenticate such a session |

**Overall Verdict:** CAUTION

## Task
**Goal:** Extend the run-start config check (`loomwright/scripts/config-integrity.sh`, part 08a) with four legs: `plugin`, `marketplace`, `mcp_server` and settings `hook`. `approve` records all of them in the one approved-state file, and an unattended run refuses (`drift` / `unreadable`) when what a session will load differs from what the owner approved.

**Problem Statement:**
The owner (Vikash) needs every plugin, marketplace, MCP server and settings hook that a Claude Code session of a project will load to be compared with what they approved, because an app or plugin upgrade can add one (example: a vendor plugin plus a `SessionStart` hook) and today nothing names it.
Currently, no run-start check reads these sources. 08a's check judges only the CLI version and whether hooks loaded, so a run nobody is watching loads whatever was added. (The requirement's line "nothing in `loomwright/` reads `installed_plugins.json`" was true at its base `8ec200e` and is no longer exact at `2a031d02`. `janitor-report.sh`'s `_jr_plugv_installed` reads the v2 `installed_plugins.json` (`.plugins["<name>@<mkt>"]` → `.version`, `.installPath`) and fails closed when it is unreadable, and `test-janitor-report.sh` has fixtures for that shape. `automate-lanes.d/launch.sh`'s `_lanes_mcp_set` reads `.mcp.json` `mcpServers` as one object. These are reference idioms for the v2 shape and the one-object read, not a gate this item replaces.)
Success looks like this: after one owner-terminal `approve --confirm`, `check` reads `match`. Any added, changed or unreadable source then reads `drift` / `unreadable` (exit 1), which the existing Supervisor INIT and `/automate` PICK call sites already turn into parks. Output carries names, basenames and hashes only, never a full hook command or an `env` value.

**Plan decisions taken from the requirement's own lines (the worker keeps them; a better way goes in `plan:` as a deviation):**
- **Opt-in, like the 08a `cli` pin.** The four legs judge only when the approved file is `present`. When it is `absent`, `status` stays `absent` with 08a's one advisory line, and the legs read nothing. Every R1 / error case therefore runs with an approved file present.
- **A pre-08b approved file (no section for a kind) fails closed.** Every loaded item of that kind is `unlisted`, so the result is `drift` until one re-`approve`. The requirement defines `unlisted` as "loaded but not approved", and an absent section approves nothing.
- **`approve` refuses on an unreadable source.** It exits 1 and writes nothing, the same way it refuses on an unreadable CLI version, so it never records a partial picture.
- **Loomwright's own root** is `config-integrity.sh`'s `CI_HERE/..`, the effective `${CLAUDE_PLUGIN_ROOT}` however it was loaded. It is de-duplicated against an `installed_plugins.json` entry with the same `installPath`.
- **Item names are tokens.** A name read from user config passes a printable-token check (the `ci_repo_requested` placeholder idiom, `<unprintable-name>`) before it reaches an item, the log or a park message.
- **Each new leg gets a `legs.<kind>` entry, and the result gets a `hosts` key.** `legs.plugins`, `legs.marketplaces`, `legs.mcp_servers` and `legs.hooks` are each `{status: ok | drift | unreadable | not_checked}` (`not_checked` when the approved file is not `present`), added the same way as `legs.cli` / `legs.hooks_loaded`. A top-level `hosts` object carries `{codex: "not_covered"}` only when Codex is detected, and `{}` otherwise. All of this is additive under `schema_version: 1`. The fixed jq-less document (`ci_check_no_jq`) lists the four new legs as `not_checked` and `"hosts":{}`, and `ci_log_append`'s projection adds `hosts`.

## Design decisions
- decision: where the four new legs' code lives (`config-integrity.sh` is already 503 lines, past the 500-line module-layout threshold)
  chosen: a sourced parts directory `loomwright/scripts/config-integrity.d/` (`sources.sh`, `plugins.sh`, `mcp.sh`, `hooks.sh`). `config-integrity.sh` keeps the header tables (the single authority), the decision, the output and `approve`'s write
  rejected: appending the legs to `config-integrity.sh` — blast radius `no`: it pushes a file already past the threshold to roughly 1000 lines
  rejected: one executable per leg, each printing its own JSON — fits the CLAUDE.md stack `partial`, test cost `no`: four result shapes and a second decision/precedence copy to keep in sync
  evidence: `ls loomwright/scripts/*.d` → `automate-lanes.d/`, `automate-helpers.d/`, `automate-trail.d/`, `meta-sync.d/`, `setup-memory.d/` (the repo's sourced-parts idiom)
  revisit when: a leg is needed by a second script, which would move it into a shared library
  status: confirmed
- decision: how file and string SHA-256 hashes are computed (content hash, `manifest_sha256`, `command_sha256`, script hashes)
  chosen: one self-contained `ci_sha256_*` pair (stdin and file forms) in `config-integrity.d/sources.sh`, using the same `shasum -a 256 → sha256sum → openssl dgst -sha256` chain as `rules-check.sh`'s `_rc_sha256_file`. This copies the one gate-side precedent: `rules-check.sh` keeps its hasher self-contained because a correctness gate should not depend on a library built for another mechanism. No hasher available ⇒ the item reads `unreadable`
  rejected: sourcing `rules-check.sh` for `_rc_sha256_file` — test cost `no`: it is an executable with top-level argument parsing (not sourceable), and its own comment keeps its hasher private to its trust boundary
  rejected: sourcing `prove-rule-check.sh` for `_sha256_stdin` — test cost `no`: also an executable, not a library; sourcing it would run its main body
  rejected: `audit-rules.sh`'s `hash_one` — fits the CLAUDE.md stack `no`: it falls back to `cksum`, which is not SHA-256 and would silently change the pinned hash basis (D1)
  rejected: sourcing `exec-acceptance-lib.sh` for `sha256_hex` — reversibility `no`: it couples the run-start check to the brief-stamp library, and `sha256_hex` hashes a shell string only, so it cannot hash binary plugin files byte-exactly
  rejected: extracting one shared `sha256` library now and migrating every copy — blast radius `no`: it changes `rules-check.sh`, `prove-rule-check.sh`, `audit-rules.sh`, `send-webhook.sh`, `resolve-egress-config.sh` and `exec-acceptance-lib.sh` (the stamp hash) in a config-check item, all outside Touches
  evidence: `grep -rnE '[A-Za-z_]*sha256[A-Za-z_]*\(\)|hash_one\(\)' loomwright/scripts` also finds the private string-form copies `add-rule.sh` `_ar_sha256_str`, `lane-policy.sh` `_lp_sha256_str`, `meta-sync.d/learning-twin.sh` `twin_sha` and `read-system-contract.sh` `sha()`. Each is private to an executable or a part, so the "executable / private copy" rejections above cover them, and no non-test tree hasher exists. The named ones are `rules-check.sh` `_rc_sha256_file` (file, shasum→sha256sum→openssl; "gets its own small, self-contained hasher rather than a shared dependency on a library built for a different mechanism"), `prove-rule-check.sh` `_sha256_stdin` (stdin, same chain), `audit-rules.sh` `hash_one` (file, cksum fallback), and string-only `sha256_hex` in `exec-acceptance-lib.sh`, `resolve-egress-config.sh`, `send-webhook.sh`
  revisit when: the owner asks for one shared hasher. The extract is then its own item, migrating every copy above with each one's tests
  status: confirmed

## Acceptance Criteria

All tests run under `hermetic-test-env.sh` with no network. Fixtures live in `loomwright/scripts/fixtures/config-integrity/`: a temp `HOME` with `installed_plugins.json` (v2 shape: `{version: 2, plugins: {"<name>@<market>": [{scope, installPath, version, gitCommitSha, installedAt, lastUpdated}]}}`, field names only), `known_marketplaces.json` (`{<name>: {source: {source, repo}, installLocation, lastUpdated}}`), `settings.json` (with and without `hooks.SessionStart`, `enabledPlugins`, `extraKnownMarketplaces`) and `~/.claude.json` (with user and per-project `mcpServers`); a fixture plugin root (`.claude-plugin/plugin.json`, a nested file, a symlink, a `.git/` dir, `hooks/hooks.json` calling `${CLAUDE_PLUGIN_ROOT}/scripts/h.sh`, a `.mcp.json` shaped like `mysql-mcp/.mcp.json`); a fixture marketplace manifest; a fixture repo with a project `.mcp.json` and `.claude/settings.json`; stub `claude` and `codex` on `PATH` that log every argv. Legs are added to `loomwright/scripts/test-config-integrity.sh` (its sourced `test-config-integrity.d/` parts).

**Happy path**
- [ ] **H1** Given the fixtures and an owner-terminal `approve --confirm`, then the approved file holds one `plugin` item per loaded root with a `content_hash` equal to the schema doc's recomputation, the marketplaces, each MCP server (args containing `==1.0.1` verbatim, no `env` values) and each settings hook with its `command_sha256` and `script.sha256`. When `check` runs next, then `match`, exit 0, and the stub `claude` logged only `--version`. *(test-config-integrity.sh)*
- [ ] **H2 (App-upgrade case)** Given that approval, when a new plugin is added to `installed_plugins.json` and `enabledPlugins` **and** a `SessionStart` hook `{"type":"command","command":"/opt/vendor/bin/agent-hook --x"}` is added to `~/.claude/settings.json`, then `drift` naming the plugin `unlisted` and the hook `unlisted` (`source: claude_user_settings`), exit 1. The JSON and the log carry the basename `agent-hook` and the hash, never `--x`. *(test-config-integrity.sh)*
- [ ] **H3** Given one byte changed in a nested plugin file, then `drift` `changed` for that plugin with both hashes. Given the plugin's `.git/` changed, then `match`. Given a symlink retargeted, then `drift`. *(test-config-integrity.sh)*
- [ ] **H4** Given `==1.0.1` changed to `==1.0.2` in the plugin `.mcp.json`, then `drift` `changed` for that server. Given a new server `evil` in the project `.mcp.json` or in `~/.claude.json` `projects[<root>].mcpServers`, then `unlisted`. *(test-config-integrity.sh)*
- [ ] **H5** Given a new entry in `known_marketplaces.json` or `extraKnownMarketplaces`, then `drift` `unlisted` for that marketplace. *(test-config-integrity.sh)*
- [ ] **H6** Given one byte changed in `scripts/h.sh` with the hook command unchanged, then `drift` for that plugin (content hash) and, for a settings hook pointing at a changed absolute-path script, `drift` `changed` for that hook. *(test-config-integrity.sh)*
- [ ] **H7** Given Supervisor INIT `--non-interactive` on the app-upgrade fixture, then a park with `config_integrity_drift` before the step-6 move. Given `/automate`, then PICK parks `config_integrity_refused` with a Progress line naming the first item. *(test-supervisor-next-step.sh, test-automate-next-step.d/)*

**Edge cases**
- [ ] **E1** Given `approve` with a configured server `{"command":"npx","args":["-y","some-mcp"]}`, then it reports `mcp_entry_unpinned` and does not record it, and the next `check` reports it `unlisted`. Given `["-y","some-mcp@1.2.3"]`, then it is recorded. *(test-config-integrity.sh)*
- [ ] **E2** Given an approved non-Loomwright plugin removed, then `missing` and exit 0. Given Loomwright's own root absent from the loaded set, then `drift` exit 1. *(test-config-integrity.sh)*
- [ ] **E3** Given a `repos.<A>` MCP entry, then that server is `match` in repo A and `unlisted` in repo B. Given a repo file that "allows" a server or hook, then it shows only as `REPO_REQUESTED_*`. *(test-config-integrity.sh)*
- [ ] **E4** Given `~/.codex/` present, then `hosts.codex: not_covered`, one advisory line, no refusal, and the stub `codex` logged no call. *(test-config-integrity.sh)*
- [ ] **E5** Given a hook command or a plugin file path with spaces, quotes or a backtick, then the hashes are stable across two runs and the JSON stays valid. *(test-config-integrity.sh)*
- [ ] **E6** Given an `env` block holding a secret-looking value, then no stdout, stderr, JSON or log line contains it. *(test-config-integrity.sh)*

**Error scenarios**
- [ ] **R1** Given a malformed `installed_plugins.json`, `known_marketplaces.json`, `settings.json`, `.mcp.json` or `~/.claude.json`, an unreadable plugin file, or a marketplace `installLocation` that does not exist, then `unreadable`, exit 1. Never `match` or `absent`. *(test-config-integrity.sh)*
- [ ] **R2** Given each mutation, then at least one case fails: (a) the check calls `claude plugin`, `claude mcp` or `codex`; (b) symlinks are followed; (c) an unpinned runner is recorded by `approve`; (d) a repo file grants; (e) a full hook command or an `env` value is printed; (f) an unreadable source is treated as `absent`. *(test-config-integrity.sh)*

**Docs**
- [ ] **D1** `loomwright/docs/result-schemas/config-integrity.md` documents the four new item kinds, the approved-file sections (global plus `repos.<repo-key>`), the content-hash basis (SHA-256 over the `LC_ALL=C`-sorted `<sha256>  <relpath>` lines of every regular file under the root, `.git/` excluded, a symlink recorded as `<sha256 of its target string>  <relpath>` and never followed), a small fixture tree with its recomputed hash, the `drift` reasons `unlisted` / `changed` / `missing`, the `mcp_entry_unpinned` refusal and `hosts.codex`.
- [ ] **D2** `config-integrity.sh`'s header SURFACE TABLE has one row per source read (each settings scope, `installed_plugins.json`, `known_marketplaces.json`, `extraKnownMarketplaces`, each `.mcp.json`, `~/.claude.json` `mcpServers` and `projects[<root>].mcpServers`, and any managed settings / managed MCP file the docs name), each citing the Claude Code doc page and its read date. Its **out of reach** list names the desktop app's plugin store, other `--plugin-dir` arguments on a session's command line, MCP servers added at runtime outside any config file, and Codex. ITEM KINDS lists the four new kinds and their reason tokens.

**Validation (must pass before merge — the requirement's `## Validation`)**
- [ ] **V1** `bash scripts/ci-local.sh --affected` passes, including the new legs in `test-config-integrity.sh`, `test-supervisor-next-step.sh` and `test-automate-next-step.d/`, plus `test-session-resume.sh` (its hooks-live cases run the real check), `check-doc-currency.sh`, `test-citation-drift.sh`, `check-test-hermetic.sh` and `check-vendor-coupling.sh`.
- [ ] **V2** One `changelog.d/config-check-plugins-marketplaces-mcp-hooks.md` fragment, version files never hand-edited, and `bash scripts/check-version-bump.sh` passes.
- [ ] **V3** Given a scratch `HOME` holding an approved file, when a `SessionStart` hook is added to its `~/.claude/settings.json`, then a new live session shows the advisory line, and a live `/loomwright:automate --backlog <one-item fixture> --non-interactive-fallback` parks `config_integrity_refused` before anything is picked. The transcript holds the hook's basename and hash, never its full command. Then a committed evidence file `docs/evidence/config-integrity.md` (a new `## Validation 3 (08b)` section after the 08a sections) contains the commands and the transcript excerpts, under the declared line `Verdict: PASS for 08b-config-check-plugins-marketplaces-mcp-hooks Validation 3`, and the PR body links to it. Use the labelled form: the file already exists, so the requirement's unlabelled `Verdict: PASS for Validation 3 (08b)` would not count for the validation gate. If the live session cannot be started (08a hit an authentication limit with a scratch `HOME`), write no `Verdict:` line, record why and the exact commands for the owner, and say so in the PR body.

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
- `loomwright/scripts/config-integrity.d/` (`sources.sh`, `plugins.sh`, `mcp.sh`, `hooks.sh`) — the new legs' home (Design decisions entry 1). `config-integrity.sh` is 503 lines at base, past the module-layout threshold. Not in Touches.
  - decision: pending-coordinator
- `loomwright/scripts/test-config-integrity.d/` (`01-plugins-marketplaces.sh`, `02-mcp.sh`, `03-hooks-codex.sh`, `04-errors-mutations.sh`) — the new cases, sourced by `test-config-integrity.sh` (495 lines at base; about 15 cases would take it near 1000). Not in Touches.
  - decision: pending-coordinator
- `loomwright/docs/vendor-coupling-manifest.json` — `check-vendor-coupling.sh` fails CLOSED when a file's count of the manifest's declared host tokens rises without a reasoned allowance. Its `scan_roots` cover all of `loomwright/`, so the new parts, the grown `config-integrity.sh` and tests, and fixture files that spell a counted token (for example `plugin-root/hooks/hooks.json` calling `${CLAUDE_PLUGIN_ROOT}/scripts/h.sh`, or the `.claude/` host directory) need allowance rows, as 08a's did. The exact rows come from running the gate, not from this list. Not in Touches.
  - decision: pending-coordinator
- `loomwright/capabilities.json` — generated. Regenerated by `build-capabilities.sh` only if its `--check` goes red after the schema-doc change (08a had to regenerate it for its `RESULT_SCHEMAS.md` index entry). Not in Touches.
  - decision: pending-coordinator

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| check core | `loomwright/scripts/config-integrity.sh` (503 — keeps only the header tables, which are the single authority for the surface table, kinds and statuses, the `ci_check` / `ci_approve` wiring that sources the parts, the item / output builder and `approve`'s write; leg code goes to `config-integrity.d/`) | `loomwright/scripts/config-integrity.d/sources.sh` (settings-scope list, one-object JSON readers, `ci_sha256_*`, name-token check), `loomwright/scripts/config-integrity.d/plugins.sh` (plugin + marketplace legs, content hash), `loomwright/scripts/config-integrity.d/mcp.sh` (MCP leg + pinned-launcher rule), `loomwright/scripts/config-integrity.d/hooks.sh` (settings-hook leg + Codex `not_covered`) | HIGH |
| check tests | `loomwright/scripts/test-config-integrity.sh` (495 — adds only the loop that sources its parts and the header's coverage list) | `loomwright/scripts/test-config-integrity.d/01-plugins-marketplaces.sh`, `…/02-mcp.sh`, `…/03-hooks-codex.sh`, `…/04-errors-mutations.sh` | HIGH |
| fixtures | — | under `loomwright/scripts/fixtures/config-integrity/`: `home/dot-claude/plugins/installed_plugins.json`, `home/dot-claude/plugins/known_marketplaces.json`, `home/dot-claude/settings.json`, `home/dot-claude/settings-sessionstart-hook.json`, `home/dot-claude.json`, `plugin-root/.claude-plugin/plugin.json`, `plugin-root/nested/dir/data.txt`, `plugin-root/hooks/hooks.json`, `plugin-root/scripts/h.sh`, `plugin-root/.mcp.json`, `marketplace/.claude-plugin/marketplace.json`, `repo/.mcp.json`, `repo/dot-claude/settings.json`, `bin/codex` (the `dot-` names are copied to dotted paths in the temp HOME / repo; the symlink and the `.git/` dir are built at test time, because git cannot commit a nested `.git/`) | MEDIUM (exact fixture file names are the worker's call) |
| driver tests | `loomwright/scripts/test-supervisor-next-step.sh` (1932 — one INIT case appended to its existing config-integrity block, whose `ci_drive` / `ci_parked` helpers live only here), `loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh` (217 — one leg, C10) | — | HIGH |
| docs + release | `loomwright/docs/result-schemas/config-integrity.md` (75), `docs/evidence/config-integrity.md` (128 — a new 08b section), `loomwright/docs/vendor-coupling-manifest.json` (911 — allowance rows with reasons) | `changelog.d/config-check-plugins-marketplaces-mcp-hooks.md` | HIGH |

> **Validator-owned surfaces:** `scripts/check-vendor-coupling.sh` scans `loomwright/scripts/**` (its manifest's `scan_roots`) and fails on a rise without an allowance row, so `vendor-coupling-manifest.json` is in the map. `check-doc-currency.sh` and `build-capabilities.sh --check` may read the schema doc. Run both, and regenerate `loomwright/capabilities.json` only if `--check` asks for it.

### File Overlap Detection

| Group A | Group B | Overlapping Files | Serialization Required |
|---------|---------|-------------------|----------------------|
| Subtask 1 | Subtask 2 | `config-integrity.sh` (header + wiring), `config-integrity.d/sources.sh`, `test-config-integrity.sh`, the fixture dir | YES |
| Subtask 2 | Subtask 3 | none shared; `vendor-coupling-manifest.json` counts depend on 2's final code | YES |

### Relevant Skills

| Group | Skills |
|-------|--------|
| check core / tests | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |
| docs + release | `skills/ci-cd/SKILL.md` |

## Touched-file invariants

> Grounded at base `2a031d02a87e067b7cea2e47ff3e3a7f8db34679`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/config-integrity.sh`** — keep: Bash 3.2 / BSD-safe (`# Bash 3.2 / BSD-safe: no namerefs, mapfile, associative arrays or GNU-only flags.`) and `set -u`; exit codes (header: `exit 1 = a refusing status; exit 2 = a usage error`, after `Exit 0 = \`match\` | \`absent\``). The sourced `config-integrity.d/` parts only define functions and run nothing at source time, because `test-config-integrity.sh` pins `sourcing defines the functions and runs nothing`. `check --report` keeps the SessionStart 3 s budget with tree hashing in it (`test-session-resume.sh`: `relays \`config-integrity.sh check --report\`'s one line, once per session, in 3 s`). The leg-status line (`Leg statuses: \`legs.cli.status\` ok | below_min | drift | unreadable | not_checked;`) gains the four new legs. The CLI runs exactly once (`"$bin" --version > "$tmp" 2>/dev/null < /dev/null &`), and nothing else of `claude` or `codex` ever runs. Status precedence through `ci_sev` (`drift) echo 2 ;;`): the new legs only add `drift` / `unreadable` items, never a new status. Items stay tokens only (`# Items: one \`<sev>\t<status>\t<kind>\t<name>\t<why>\` line each (tokens only — never content).`); extra item fields such as both hashes are additive JSON keys and never content. `--report` writes nothing (`appends NOTHING and writes nothing anywhere`). The repo-request rule (`A repo-relative file can only REQUEST, never grant`) extends to MCP / hook "allows" as `REPO_REQUESTED_*` lines. `approve --confirm` only from the owner terminal (`config_write_needs_owner_terminal`), written `umask 077` + temp + `mv -f`. Unknown keys kept (`Keys this part does not know are kept verbatim by \`approve\``). The approved file is read as one object (`if length == 1 and (.[0] | type) == "object"`), and the new sections are validated there, so a malformed section reads `malformed`. reuse: `ci_item`, `ci_repo_requested`'s placeholder idiom (`<unprintable-path>`), `ci_repo_key` for `repos.<repo-key>`, `ci_project_root`. mirror: the two drivers read `items[0]` as `kind:name why` (`supervisor-next-step.sh`: `"\(.kind // "?"):\(.name // "?") \(.why // "?")"`; `automate-next-step.sh`: `.[0].items[0].kind // "check"`), so new kinds and names must be short printable tokens. fired by: `supervisor-next-step.sh` `sn_config_check`, `automate-next-step.sh` step `config-integrity`, `session-resume.sh` (`check --report`, 3 s budget). pinned by: `test-config-integrity.sh` (argv `--version` only; `sourcing defines the functions and runs nothing`), `test-session-resume.sh` (its `(hl1)-(hl8)` cases run the real `config-integrity.sh check`, so V1 must run it), `test-automate-next-step.d/16-config-integrity.sh` reads the bare-mode constant by the pattern `s/^CI_BARE_ENV=\([A-Za-z_][A-Za-z0-9_]*\).*/\1/p`, so the line `CI_BARE_ENV=CLAUDE_CODE_SIMPLE` must keep that form.
- **`loomwright/scripts/test-config-integrity.sh`** — keep: `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"` first. Every call scrubs the host variables (`env $SCRUB_ENV`). No version literal in any `.sh` (`version literal lives in any .sh file (R5).`); versions derive from `docs/cli-floor.json`. reuse: `new_case`, `ci`, `jf`, `ok`/`no`/`eq`/`has`/`hasnt`. The parts are sourced by this file and share its counters, not separate suites. mirror: the stub `claude` contract (`CI_STUB_ARGV_LOG`, `CI_STUB_MODE`) in `fixtures/config-integrity/bin/claude`. A stub `codex` follows the same argv-log shape. pinned by: CI's glob of `loomwright/scripts/test-*.sh`, which runs this file and therefore its parts.
- **`loomwright/scripts/test-supervisor-next-step.sh`** — keep: the config-integrity block's helpers `ci_drive`, `ci_parked`, `CI_REAL="SUPERVISOR_NEXT_STEP_CONFIG_CHECK_CMD=bash $HERE/config-integrity.sh"`. `ci_parked` asserts the brief still in `pending/` (`[ ! -e "$CASE_ROOT/.supervisor/jobs/in-progress/${TG_JOB##*/}" ]`). The new H7 case uses the real check with a scratch HOME that holds an approved file and the app-upgrade drift, and asserts `ci_parked config_integrity_drift`.
- **`loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh`** — keep: the re-entry guard (`exec "${BASH:-bash}" … --part 16-config-integrity`) and the no-version-literal rule (`no version literal here`). Add the new leg to the header's LEGS list (`C10`). mirror: the Progress line form `config-integrity: <status> (<kind>:<name>)` the C1 leg already pins.
- **`loomwright/docs/vendor-coupling-manifest.json`** — keep: every allowance raise carries a reason in `allowance_reasons` (the 08a form: `"new file, config-check 08a: …; measured"`). Measure with `check-vendor-coupling.sh`, never guess.

## Closed enumerations touched

> Sibling grep at base `2a031d02`: `grep -rnF 'bare_session' --exclude=CHANGELOG.md --exclude-dir=.supervisor .` → 4 hits in 3 files. `grep -rnF 'hooks_not_loaded' …` → the status lists below (unchanged: no new status is added).

- **item kinds `plugin` / `marketplace` / `mcp_server` / `hook`, reasons `unlisted` / `changed` / `missing` / `unreadable`, approve token `mcp_entry_unpinned`, key `hosts.codex`** (sibling: `bare_session`, kind `hooks_loaded`) — must be named in:
  - `loomwright/scripts/config-integrity.sh` — header `# ITEM KINDS` table (`hooks_loaded  name <the bare-mode variable, CI_BARE_ENV> (why \`bare_session\`)`) — extend.
  - `loomwright/docs/result-schemas/config-integrity.md` — the `items` row points at the header for kinds; add the new kinds' fields, the approved-file sections and `hosts` — extend.
  - `loomwright/scripts/test-config-integrity.sh` — `eq "E2 bare item" …` — no change: it pins one item, not a closed list.
  - `docs/evidence/config-integrity.md` — an 08a transcript line — no change: historical evidence.
  - `loomwright/scripts/supervisor-next-step.sh` (`0:match|0:absent|1:unreadable|1:cli_below_min|1:hooks_not_loaded|1:drift)`), `loomwright/scripts/automate-helpers.d/runfile.sh` (`CURRENT_CONFIG_INTEGRITY_ENUM=`), `loomwright/docs/result-schemas/automate-run.md` — no change: these list STATUSES, and 08b adds none.
- **legs `legs.plugins` / `legs.marketplaces` / `legs.mcp_servers` / `legs.hooks` and the top-level key `hosts`** (sibling: `legs.hooks_loaded`, `"hooks_loaded":{"status":"not_checked"}`) — must be named in:
  - `loomwright/scripts/config-integrity.sh` — header leg-status line (`Leg statuses: \`legs.cli.status\` ok | below_min | drift | unreadable | not_checked;`) — extend.
  - `loomwright/scripts/config-integrity.sh` — `ci_check`'s jq builder (`hooks_loaded: {status: $hooks_status}}`) — extend with the four legs and `hosts`.
  - `loomwright/scripts/config-integrity.sh` — `ci_check_no_jq`'s fixed printf document (`"hooks_loaded":{"status":"not_checked"}}`) — extend: four legs `not_checked`, `"hosts":{}`.
  - `loomwright/scripts/config-integrity.sh` — `ci_log_append`'s projection (`schema_version, status, legs, items,`) — extend with `hosts` (`legs` already carries the new legs).
  - `loomwright/scripts/config-integrity.sh` — `ci_check`'s text-mode per-leg lines (`printf 'hooks_loaded: status=%s\n'`) — extend: one line per new leg (the schema doc's Calls paragraph promises "one line per leg"), plus a `hosts:` line when `hosts` is non-empty.
  - `loomwright/docs/result-schemas/config-integrity.md` — the `config_integrity_check` session-log event example (`"hooks_loaded": {"status": "<leg status>"}`) — extend: the four legs plus `hosts`.
  - `loomwright/docs/result-schemas/config-integrity.md` — the `legs.cli` / `legs.hooks_loaded` rows and the jq-missing sentence (`both legs \`not_checked\``) — extend: one row per new leg, a `hosts` row, and "every leg `not_checked`".
  - `loomwright/scripts/test-automate-lanes.d/00-shared.sh`, `loomwright/scripts/test-automate-next-step.sh` — stub check documents with the 08a key set — no change: stubs answer `match`, and clients ignore keys they do not know (schema doc §Versioning).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-config-integrity.sh` — H1 / R2(a) argv only `--version` | add a `claude plugin list --json` call to the plugin leg in `loomwright/scripts/config-integrity.d/plugins.sh` (or `codex --version` to the hooks leg) |
| `test-config-integrity.sh` — H3 / R2(b) symlink retargeted ⇒ `drift` | in `loomwright/scripts/config-integrity.d/plugins.sh`, hash a symlink's followed content instead of its `readlink` target string |
| `test-config-integrity.sh` — H3 `.git/` change ⇒ `match` | delete the `.git/` prune from the plugin-tree `find` in `loomwright/scripts/config-integrity.d/plugins.sh` |
| `test-config-integrity.sh` — E1 / R2(c) unpinned runner refused | delete the `mcp_entry_unpinned` refusal branch in `loomwright/scripts/config-integrity.d/mcp.sh` |
| `test-config-integrity.sh` — E3 / R2(d) repo file never grants | treat a repo `.supervisor/` file's server list as approved in `loomwright/scripts/config-integrity.d/mcp.sh` |
| `test-config-integrity.sh` — H2 / R2(e) no `--x`, no `env` value | put the full hook `command` in the hook item's `name` in `loomwright/scripts/config-integrity.d/hooks.sh` |
| `test-config-integrity.sh` — R1 / R2(f) unreadable ≠ absent | map a malformed `installed_plugins.json` read to an empty plugin set in `loomwright/scripts/config-integrity.d/plugins.sh` |
| `test-config-integrity.sh` — E2 Loomwright root `missing` refuses | flip the own-root `missing` item's status `drift` → `match` (advisory) in `loomwright/scripts/config-integrity.d/plugins.sh` |
| `test-supervisor-next-step.sh` — H7 INIT app-upgrade park | skip the hooks leg when `--session-id` is given in `loomwright/scripts/config-integrity.sh` (the drift disappears and INIT moves the brief) |
| `test-automate-next-step.d/16-config-integrity.sh` — C10 PICK app-upgrade park, Progress line names the first item | drop the four new legs' items from the jq `items` builder in `loomwright/scripts/config-integrity.sh` (PICK no longer parks, or the Progress line names no plugin / hook) |
| `test-config-integrity.sh` — H4 `==1.0.2` ⇒ server `changed` | compare MCP identity by server name only, ignoring `args`, in `loomwright/scripts/config-integrity.d/mcp.sh` |
| `test-config-integrity.sh` — H5 new marketplace ⇒ `unlisted` | drop `extraKnownMarketplaces` (and, in a second run, `known_marketplaces.json`) from the marketplace source list in `loomwright/scripts/config-integrity.d/plugins.sh` |
| `test-config-integrity.sh` — H6 settings-hook script byte change ⇒ hook `changed` | leave `script.sha256` out of the hook identity compare in `loomwright/scripts/config-integrity.d/hooks.sh` |
| `test-config-integrity.sh` — E3 `repos.<A>` entry is `match` only in repo A | match `repos.*` entries for every repo key, not only the current one, in `loomwright/scripts/config-integrity.d/mcp.sh` |
| `test-config-integrity.sh` — E4 `hosts.codex: not_covered`, no `codex` call | delete the `~/.codex/` / `command -v codex` detection in `loomwright/scripts/config-integrity.d/hooks.sh` (or run `codex --version` there; the argv log then shows a call) |
| `test-config-integrity.sh` — E5 hashes stable with spaces / quotes / backtick | build the hashed hook-command string with an unquoted `$cmd` (word-split) in `loomwright/scripts/config-integrity.d/hooks.sh` |
| `test-config-integrity.sh` — E6 no `env` value anywhere | record MCP `env` values (not only key names) in the server item in `loomwright/scripts/config-integrity.d/mcp.sh` |
| `test-config-integrity.sh` — D1 fixture-tree hash equals the schema doc's recomputation | sort the `<sha256>  <relpath>` lines without `LC_ALL=C` (or drop the two-space separator) in `loomwright/scripts/config-integrity.d/plugins.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Leg framework + `plugin` and `marketplace` legs, approve sections, fixtures, the schema doc's hash-basis paragraph and fixture-tree hash | H3, H5, E2, R1 (plugin / marketplace / settings sources), R2 (a, b, f for plugins), the D1 hash-basis half (paragraph, fixture tree, recomputed hash, and the test asserting equality with it); H1 / H2 / H6 plugin halves | 3 modify, ~14 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | `mcp_server` and settings `hook` legs, pinned-launcher rule, Codex `not_covered`, surface table | H1, H2, H4, H6, E1, E3, E4, E5, E6, R1 (`.mcp.json`, `~/.claude.json`), R2 (all six), D2 | 2 modify, ~8 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | BLOCKED (by #1) |
| 3 | Driver cases, the rest of the schema doc, vendor-coupling allowances, changelog fragment, running-system evidence | H7, D1 (item kinds, approved-file sections, drift reasons, `mcp_entry_unpinned`, `legs.*` / `hosts`, the log-event example; the hash-basis half is Subtask 1's), V1, V2, V3 | 5 modify, 1 create | `skills/unit-testing/SKILL.md`, `skills/ci-cd/SKILL.md` | BLOCKED (by #2) |

### Subtask Contracts

```yaml
# Subtask 1 — leg framework + plugin / marketplace legs (LAUNCHABLE)
provides:
  - {kind: "file", path: "loomwright/scripts/config-integrity.d/sources.sh"}
  - {kind: "file", path: "loomwright/scripts/config-integrity.d/plugins.sh"}
  - {kind: "file", path: "loomwright/scripts/test-config-integrity.d/01-plugins-marketplaces.sh"}
  - {kind: "file", path: "loomwright/scripts/fixtures/config-integrity/plugin-root/hooks/hooks.json"}
  - {kind: "file", path: "loomwright/scripts/fixtures/config-integrity/marketplace/.claude-plugin/marketplace.json"}
  - {kind: "symbol", path: "loomwright/scripts/config-integrity.sh", name: "config-integrity.d"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/config-integrity.md", name: "content_hash"}
requires: []
lanes:
  - "loomwright/docs/result-schemas/config-integrity.md"
  - "loomwright/scripts/config-integrity.sh"
  - "loomwright/scripts/config-integrity.d/sources.sh"
  - "loomwright/scripts/config-integrity.d/plugins.sh"
  - "loomwright/scripts/test-config-integrity.sh"
  - "loomwright/scripts/test-config-integrity.d/01-plugins-marketplaces.sh"
  - "loomwright/scripts/fixtures/config-integrity/**"
external_requires:
  - "Claude Code plugin docs (plugin scopes / enabledPlugins precedence, installed_plugins.json, known_marketplaces.json) read on the web, cited with the read date in the surface table"

# Subtask 2 — MCP + settings-hook legs, Codex, surface table (BLOCKED by #1)
provides:
  - {kind: "file", path: "loomwright/scripts/config-integrity.d/mcp.sh"}
  - {kind: "file", path: "loomwright/scripts/config-integrity.d/hooks.sh"}
  - {kind: "file", path: "loomwright/scripts/test-config-integrity.d/02-mcp.sh"}
  - {kind: "file", path: "loomwright/scripts/test-config-integrity.d/03-hooks-codex.sh"}
  - {kind: "file", path: "loomwright/scripts/test-config-integrity.d/04-errors-mutations.sh"}
  - {kind: "file", path: "loomwright/scripts/fixtures/config-integrity/bin/codex"}
  - {kind: "symbol", path: "loomwright/scripts/config-integrity.d/mcp.sh", name: "mcp_entry_unpinned"}
  - {kind: "symbol", path: "loomwright/scripts/config-integrity.sh", name: "out of reach"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/config-integrity.d/sources.sh"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/config-integrity.sh", name: "config-integrity.d"}
lanes:
  - "loomwright/scripts/config-integrity.sh"
  - "loomwright/scripts/config-integrity.d/sources.sh"
  - "loomwright/scripts/config-integrity.d/mcp.sh"
  - "loomwright/scripts/config-integrity.d/hooks.sh"
  - "loomwright/scripts/test-config-integrity.sh"
  - "loomwright/scripts/test-config-integrity.d/02-mcp.sh"
  - "loomwright/scripts/test-config-integrity.d/03-hooks-codex.sh"
  - "loomwright/scripts/test-config-integrity.d/04-errors-mutations.sh"
  - "loomwright/scripts/fixtures/config-integrity/**"
external_requires:
  - "Claude Code settings / hooks / MCP docs (settings scopes incl. managed settings, hooks schema, .mcp.json and ~/.claude.json mcpServers, managed MCP) read on the web, cited with the read date in the surface table"

# Subtask 3 — driver cases, schema doc, manifest, release, evidence (BLOCKED by #2)
provides:
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh", name: "C10"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/config-integrity.md", name: "mcp_entry_unpinned"}
  - {kind: "file", path: "changelog.d/config-check-plugins-marketplaces-mcp-hooks.md"}
  - {kind: "symbol", path: "docs/evidence/config-integrity.md", name: "Validation 3 (08b)"}
requires:
  - {from: "2", kind: "file", path: "loomwright/scripts/config-integrity.d/hooks.sh"}
  - {from: "2", kind: "file", path: "loomwright/scripts/config-integrity.d/mcp.sh"}
lanes:
  - "loomwright/scripts/test-supervisor-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh"
  - "loomwright/docs/result-schemas/config-integrity.md"
  - "loomwright/docs/vendor-coupling-manifest.json"
  - "docs/evidence/config-integrity.md"
  - "changelog.d/config-check-plugins-marketplaces-mcp-hooks.md"
  - "loomwright/capabilities.json"
external_requires:
  - "a live, authenticated `claude -p` session started with a scratch HOME for Validation 3 (may be impossible on this Mac; see Risk Assessment)"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-config-integrity.sh
- loomwright/docs/result-schemas/config-integrity.md:1-40 — where the hash-basis paragraph and fixture-tree hash go
- loomwright/scripts/config-integrity.sh:44-93 — header: approved file, SURFACE TABLE, ITEM KINDS, STATUSES (extend here, the single authority)
- loomwright/scripts/config-integrity.sh:144-153 — `ci_sev` precedence and `ci_item` token line
- loomwright/scripts/config-integrity.sh:195-217 — `ci_read_approved` one-object validation, where the new sections are validated
- loomwright/scripts/config-integrity.sh:219-241 — `ci_repo_requested` placeholder idiom for names
- loomwright/scripts/config-integrity.sh:260-394 — `ci_check`: where the legs are sourced and wired, and the jq output builder
- loomwright/scripts/config-integrity.sh:429-490 — `ci_repo_key` and `ci_approve`: plan lines and the umask 077 write
- loomwright/scripts/test-config-integrity.sh:52-120 — test helpers `new_case`, `ci`, `jf`
- loomwright/scripts/janitor-report.sh:1083-1110 — `_jr_plugv_installed` / `_jr_plugv_verdict`: the existing v2 `installed_plugins.json` reader (shape and fail-closed idiom to mirror)
- loomwright/scripts/rules-check.sh:300-316 — `_rc_sha256_file`: the self-contained hasher chain to copy (Design decisions entry 2)

### Pack 2
- check: bash loomwright/scripts/test-config-integrity.sh
- loomwright/scripts/config-integrity.sh:44-93 — header tables (add MCP / hook rows, the out-of-reach list)
- loomwright/scripts/config-integrity.sh:429-490 — `ci_approve` (the `mcp_entry_unpinned` report and `repos.<key>` entries)
- mysql-mcp/.mcp.json:1-20 — the shape of the fixture plugin `.mcp.json`

### Pack 3
- check: bash scripts/ci-local.sh --affected
- loomwright/scripts/test-supervisor-next-step.sh:1690-1745 — `ci_drive` / `ci_parked` / the H6 case shape to copy for H7
- loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh:1-50 — the LEGS header and the real-check seam
- loomwright/docs/result-schemas/config-integrity.md:1-40 — the document table to extend
- docs/evidence/config-integrity.md:1-45 — 08a's evidence layout (scratch repo, env scrub, `claude -p` command)

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2 ──→ Subtask 3
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | `config-integrity.sh`, `config-integrity.d/sources.sh`, `test-config-integrity.sh`, `fixtures/config-integrity/**` | YES |
| Subtask 2 | Subtask 3 | none (3 reads 2's output) | YES (requires) |
| Subtask 1 | Subtask 3 | `loomwright/docs/result-schemas/config-integrity.md` (1 writes the hash-basis paragraph, 3 the rest) | YES (transitive) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Batch 3:** Subtask 3 (after Subtask 2)
- **Recommended workers:** 1
- **Estimated batches:** 3

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |
| 3 | `skills/unit-testing/SKILL.md`, `skills/ci-cd/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): the scope is context-bound (about 30 files, more than 800 lines) | HIGH | Three sequential subtasks, each with its own suite check; the legs live in `config-integrity.d/` so no single file balloons |
| Feasibility (Phase 2.5): the plan needs files outside Touches (`config-integrity.d/`, `test-config-integrity.d/`, `vendor-coupling-manifest.json`) | MEDIUM | Listed in `## Scope widening` as `pending-coordinator` for the coordinator's re-gate |
| Feasibility (Phase 2.5): Validation 3 needs a live session with a scratch `HOME`, and 08a could not authenticate one on this Mac | HIGH | Try to keep auth while pointing the check at the scratch `HOME` (e.g. start the session with real HOME and give the check `--project` plus the scratch HOME only in the hook and driver env), or record honestly with no `Verdict:` line and the exact owner commands. Never write a PASS line that was not observed |
| Validation-gate label: `docs/evidence/config-integrity.md` already exists, so an unlabelled `Verdict: PASS for Validation 3` does not count | MEDIUM | Use `Verdict: PASS for 08b-config-check-plugins-marketplaces-mcp-hooks Validation 3` (V3) |
| A pre-08b approved file (only `cli`) makes every loaded plugin / server / hook `unlisted`, so unattended runs park until one re-approve | MEDIUM | Intended fail-closed reading ("loaded but not approved"). The `drift` message names `config-integrity.sh approve`, and the changelog fragment says to re-approve once after upgrading |
| Dogfooding: running from this checkout as `--plugin-dir` makes every local edit Loomwright-root drift | MEDIUM | The requirement's mitigation: re-approve, or run from a copied root. State it in the changelog fragment |
| SessionStart `--report` 3 s budget vs hashing about 7 plugin trees | MEDIUM | Hash a tree with one `find … -type f` plus one batched hasher call (never one process per file). Measure on this Mac's enabled plugins and put the number in the PR body and evidence file |
| Undocumented store formats (`installed_plugins.json` v2 `plugins` values are arrays of per-scope entries) | MEDIUM | A shape mismatch is `unreadable`, never `match`; the surface-table row names the file to fix |
| Fixture dot-paths (`.claude/`, `.claude.json`) committed under the repo can be picked up by tools or ignore rules | LOW | Commit them as `dot-claude…` names and copy them to dotted paths in the temp HOME / repo at test time |
| Item names come from user config and reach park messages and the log | MEDIUM | Printable-token check with an `<unprintable-name>` placeholder (the `ci_repo_requested` idiom); E5 / E6 / R2(e) pin it |
| Not covered by this item: `statusLine.command` and other settings keys that run a command but are not `hooks` | LOW | Out of the requirement's scope. Note it in the surface table's out-of-reach list so 08c or a follow-up can take it |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 3
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-25-config-check-plugins-marketplaces-mcp-hooks.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-25T12:40:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1323
- **Branch:** feature/config-check-plugins-marketplaces-mcp-hooks
- **Files changed:** 39
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 1
- **Heal reason:** needs_human
- **Heal remaining issues:** 6
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Added plugin, marketplace, MCP-server and settings-hook legs to the run-start config check (config-integrity.d/ parts, approve sections, content hash, pinned-launcher rule, Codex not_covered), driver cases, schema doc, vendor-coupling allowances and a changelog fragment. Review round 1 found two HIGH bugs, fixed in f2e94ca4. Round 2 found two new HIGH (flag value with '/' still leaks into hook names; hashing every absolute word makes a log-writing hook drift forever — regression from the fix) and three MEDIUM, and the V3 Verdict line needs the owner's ruling. Escalated after the one fix-the-rest round; PR left open.

## Not verified
- **test-session-resume.sh hl7** — 4 failures from the cli-only hl_approve fixture (subtask 1; fixed in subtask 3)
- **check-vendor-coupling.sh** — breach rows needed subtask 3's allowance rows (subtask 1, 2; fixed in subtask 3)
- **live SessionStart check --report** — measured with stubs, not in a live session (subtask 1, 2)
- **ci-local --affected after subtask 2 commits** — no CI slot under load (subtask 2; subtask 3 ran it green)
- **V3 clause: transcript never holds the hook's full command** — the live session's model read ~/.claude/settings.json itself after the park; Loomwright output carried basename + hash only; owner decides (subtask 3)
- **approve --confirm from a real owner TTY** — tests used CONFIG_INTEGRITY_TTY_SEAM (subtask 3)
- **live session with a scratch HOME** — cannot sign in on this Mac; real auth kept, scratch HOME given to Loomwright only (subtask 3)
