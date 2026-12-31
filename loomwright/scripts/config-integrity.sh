#!/usr/bin/env bash
# config-integrity.sh — THE run-start config check (part 08a: the `cli` and `hooks_loaded` legs; part
# 08b: the opt-in legs of §LEGS, their code in config-integrity.d/; part 08c: the instruction files,
# §INSTRUCTIONS) and
# the owner-terminal `approve` of the one user-scope approved-state file. This header is the single
# authority for the surface table, the item kinds, the statuses and the park reasons below; docs and
# the two drivers point here and never restate them. Schema contract:
# docs/result-schemas/config-integrity.md (CONFIG_INTEGRITY_CHECK v1, the approved file, the
# `config_integrity_check` session-log event).
#
# WHY: an unattended run on a Claude Code too old to honour `onFailure: "block"` (a crashed fail-CLOSED
# guard then fails open), or in a `--bare` / plugin-less session (no guard hook loads at all), runs for
# hours with every fail-closed guard silently missing. This check refuses to start such a run.
#
# usage:
#   config-integrity.sh check   [--project <root>] [--session-id <id>] [--json] [--report]
#   config-integrity.sh approve [--project <root>] [--confirm]
#   config-integrity.sh approve --confirm --owner-host studio --expect <review_id> [--project <root>]
#   config-integrity.sh revoke  [--confirm [--owner-host studio]]
#   config-integrity.sh diff    [--project <root>]
#   config-integrity.sh review  --json [--project <root>]
#
# check — prints ONE CONFIG_INTEGRITY_CHECK v1 result (one compact JSON object with --json, else text
#   lines). Exit 0 = `match` | `absent`; exit 1 = a refusing status; exit 2 = a usage error (unknown
#   subcommand or flag; one stderr line). A missing or malformed --session-id is NOT a usage error: it
#   is `unreadable`, exit 1. It runs `claude --version` ONCE (5 s deadline: background + `kill -0` poll
#   + kill — macOS has no `timeout`) and nothing else of the CLI, and never runs a hook it judges.
#   --project <root>  the repo root to judge (default: the cwd's run root, run-root.sh `lw_run_root`)
#   --report          the SessionStart advisory form: appends NOTHING and writes nothing anywhere (its
#                     only files are its own temp files under TMPDIR, each removed before it exits), so it can
#                     never create `.supervisor/`. Without --json it prints exactly one line on a
#                     refusing status (the `message`) and nothing on `match` / `absent`.
#   Every other call (a gate call) appends one `config_integrity_check` line to
#   `<root>/.supervisor/logs/<session_id>.jsonl` ONLY when `<root>/.supervisor/logs/` already exists —
#   fail-SAFE and separate from the fail-CLOSED decision; it never creates `.supervisor/`.
#   jq missing ⇒ `unreadable`, printed without jq, exit 1.
#
# approve — prints what would be approved (`new` / `changed` / `unchanged` / `removed` / `kept` items) and
#   writes nothing. With --confirm it writes the approved file — ONLY from the owner's own terminal:
#   `config_write_needs_owner_terminal` (one stderr line, exit 1, the file byte-unchanged) when
#   the host's session variable is set (CI_SESSION_ENV below — every Claude Code tool env carries it)
#   or stdin is not a TTY, so a run can never approve
#   itself. Refuses (exit 1, nothing written, a dry run too) when the CLI version is unreadable, a
#   leg's source is unreadable (it never records a partial picture), or the approved file is
#   malformed (move it aside first). It replaces each leg's section under this repo's key whole (other
#   keys kept), so a project-scoped item no longer loaded is `removed`; it MERGES each global section, so
#   a global item this project does not load is `kept` (another project may load it; delete its key by
#   hand to drop it), except a recorded own root, which is `removed`. TTY seam for self-tests only: CONFIG_INTEGRITY_TTY_SEAM=tty|notty,
#   honoured ONLY when HERMETIC_TEST_ENV=1 (hermetic-test-env.sh); it never bypasses the session-variable test.
#   Honest limit: a process that unsets that variable and allocates a pty can pass this check; it is a
#   guard against a run approving itself by accident or by a plain command, not against a hostile host.
#   In the owner's terminal (the same test) it also prints the added lines of each drifted instruction
#   file, except for a scope with no baseline yet (one summary line; `diff` prints them); anywhere else,
#   counts only.
#   It holds one lock from before it reads the approved file until it has replaced it (owner.sh
#   `ci_approve_lock`), so two approves at once both land; one that waits too long refuses.
#
# approve --owner-host studio — the same write for Loomwright Studio, which has no terminal
#   (config-integrity.d/owner.sh). Two separate tests, both needed: `ci_owner_studio` (the session variable unset; no
#   Claude process above this one; the direct parent is the Studio kernel launchd runs; anything unreadable
#   refuses) and `--expect` (the `review_id` recomputed from the state it is about to write is the one the owner
#   was shown). So a file that moved after the review approves nothing. Auto memory, which `review` does not cover, keeps
#   its recorded part. Prints ONE CONFIG_INTEGRITY_APPROVE v1 JSON line; exit 0 = approved or nothing to write,
#   1 = refused (nothing written), 2 = a usage error. Honest limit: it proves the caller, not the owner's press; and a
#   hostile program running as the owner could imitate the call or write the approved file itself.
#
# revoke — turns the approval off again, for EVERY project (there is one approved file): `check` then answers `absent`.
#   The same callers as `approve`: the owner's own terminal, or `--owner-host studio` from the Studio service itself; a
#   session, a lane or a script is refused. The file is moved aside by one rename under approve's lock, never deleted
#   (`approved-config.revoked-<UTC time>.json` beside it, `moved_to` in the answer), and the text copies stay. A
#   symlink, a folder or a file that is no approval in its place is left alone and refused. Every form prints ONE
#   CONFIG_INTEGRITY_REVOKE v1 JSON line; without --confirm it only says what it would do. Exit 0 = revoked, nothing
#   to revoke, or the look; 1 = refused, the approval is as it was; 2 = a usage error. Honest limit: `approve`'s.
#   A `check` that is running when it lands answers `absent`. No count of running lanes: no run records whether it
#   started under an approval.
#
# diff — the owner's read of the instruction drift: per drifted file `<why> <scope> <path>: +<n> -<n>`, each
#   added line as `+ <line>` with every byte outside printable ASCII escaped (`\xHH`), then the
#   removed-lines count. With the session variable (CI_SESSION_ENV) set it prints counts only and says to
#   run it in a terminal. Writes nothing. Exit 0 = everything was read (drift or not); 1 = something could
#   not be read; 2 = a usage error. Honest limit: a process that unsets that variable can read the lines.
#
# review — everything `approve` would record differently, as ONE CONFIG_INTEGRITY_REVIEW v1 JSON document for a
#   program that shows it to the owner (config-integrity.d/review.sh): per change its kind, scope, name, added
#   and removed lines, the spans that may hold a secret, and why it cannot be approved; plus `review_id`, one
#   fingerprint of all of it. It needs no session id, writes nothing and approves nothing. With the session
#   variable (CI_SESSION_ENV) set: names and counts only, no lines and no `review_id`. Exit 0 = everything was
#   read (changes or not); 1 = something could not be read (`approve` would refuse too); 2 = a usage error.
#   Honest limit: the one of `diff`.
#
# THE APPROVED FILE — `~/.claude/loomwright/approved-config.json`, mode 0600 (`umask 077` + temp +
#   rename), `schema_version: 1`. (`instruction_baseline`, a separate top-level key: §INSTRUCTIONS.) Global sections (`cli`, plus one object per leg of CI_LEGS below,
#   `<section>.<item name>` = the recorded item) and `repos.<repo-key>.<section>` objects for
#   project-scoped items. The repo key is resolve-egress-config.sh's
#   REPO_SLUG, so a lane clone (origin = the primary's URL) shares its primary's key. Keys this part
#   does not know are kept verbatim by `approve`. A leg's section that is not an object of objects
#   reads `malformed`. A file with no section for a leg (written before that leg existed) approves
#   nothing of its kind: every loaded item of it reads `unlisted` until one re-`approve`. A
#   repo-relative file can only REQUEST, never grant:
#   any `*.json` at depth <= 2 under `<root>/.supervisor/` or `<root>/.agent/` with a key path naming an
#   approval (a key containing `approv`, any case), and any file named `approved-config.json` under
#   them (depth <= 4), prints a `REPO_REQUESTED_APPROVAL=<relpath>[#<keypath>]` line, and a key that
#   "allows" an MCP server or a hook (its last key containing `allow`, its path naming `mcp`, `hook` or
#   `server`, any case) a `REPO_REQUESTED_ALLOW=<relpath>#<keypath>` line — names only, never a value,
#   at most 5 lines per file — and never changes a status — the egress.json rule. No leg reads a
#   repo-relative file for an approval.
#
# SURFACE TABLE (host × kind × source × key; the Claude Code doc each row rests on, and its read date):
#   | host        | kind         | source                                   | key                         | doc (read)                                              |
#   |-------------|--------------|------------------------------------------|-----------------------------|---------------------------------------------------------|
#   | claude-code | cli          | `claude --version` stdout, first line    | first `N.N.N` token         | `claude --help` / `claude --version` (2026-12-24)       |
#   | claude-code | cli          | docs/cli-floor.json                      | `.min_cli` (the floor)      | https://code.claude.com/docs/en/hooks §onFailure + scripts/fixtures/onfailure-block-probe.json (2026-10-12) |
#   | claude-code | cli          | the approved file (above)                | `.cli.version` (recorded, never compared) | — (Loomwright's own file)                               |
#   | claude-code | hooks_loaded | env of the checking process              | CI_BARE_ENV (below)         | `claude --help`, `--bare`: sets that variable to 1 and skips plugin hooks (2026-12-24) |
#   | claude-code | hooks_loaded | `<git common dir>/loomwright/hooks-live/` | `<session_id>` marker file  | https://code.claude.com/docs/en/hooks §SessionStart (2026-12-24); written by session-resume.sh |
#   | claude-code | plugin       | `~/.claude/plugins/installed_plugins.json` | `.version` 2, `.plugins["<name>@<mkt>"][]` `scope` `projectPath` `installPath` `version` | https://code.claude.com/docs/en/plugins/loading §Check which stage a plugin reached (2026-12-25) |
#   | claude-code | plugin       | each settings scope (see `source` rows)  | `enabledPlugins` — merged key by key, the highest source naming an id wins | https://code.claude.com/docs/en/plugins/loading §Find where a plugin is enabled; https://code.claude.com/docs/en/settings-reference §enabledPlugins (2026-12-25) |
#   | claude-code | plugin       | the effective plugin root (CI_HERE/..)   | every file + symlink under it (`content_hash`); `.claude-plugin/plugin.json` `.name` `.version` | https://code.claude.com/docs/en/plugins-reference §Environment variables `${CLAUDE_PLUGIN_ROOT}`, §manifest (2026-12-25) |
#   | claude-code | marketplace  | `~/.claude/plugins/known_marketplaces.json` | `<name>` `source` `installLocation` (+ `<installLocation>/.claude-plugin/marketplace.json`) | https://code.claude.com/docs/en/plugins/loading §Check which stage a plugin reached (2026-12-25) |
#   | claude-code | marketplace  | each settings scope (see `source` rows)  | `extraKnownMarketplaces`    | https://code.claude.com/docs/en/settings-reference §extraKnownMarketplaces (2026-12-25) |
#   | claude-code | source       | `~/.claude/settings.json` (claude_user_settings), `<root>/.claude/settings.json` (claude_project_settings), `<root>/.claude/settings.local.json` (claude_local_settings) | precedence user < project < local | https://code.claude.com/docs/en/settings §Settings precedence (2026-12-25) |
#   | claude-code | source       | managed `managed-settings.json` then `managed-settings.d/*.json` (C order) in `/Library/Application Support/ClaudeCode/` (macOS) or `/etc/claude-code/` (claude_managed_settings) | highest precedence | https://code.claude.com/docs/en/managed-settings §Split a file-based policy across teams (2026-12-25) |
#   | claude-code | mcp_server   | `~/.claude.json` (claude_user_mcp)        | top-level `mcpServers` (user scope) | https://code.claude.com/docs/en/mcp §User scope, §Scope hierarchy and precedence (2026-12-25) |
#   | claude-code | mcp_server   | `~/.claude.json` (claude_local_mcp)       | `projects[<root>].mcpServers` (local scope; the root as given, then its physical path) | https://code.claude.com/docs/en/mcp §Local scope (2026-12-25) |
#   | claude-code | mcp_server   | `<root>/.mcp.json` (project_mcp_json)     | `mcpServers` (project scope) | https://code.claude.com/docs/en/mcp §Project scope (2026-12-25) |
#   | claude-code | mcp_server   | each managed settings file (claude_managed_settings) | `managedMcpServers` (ranks above every scope) | https://code.claude.com/docs/en/managed-mcp §Provide servers through managed settings (2026-12-25) |
#   | claude-code | mcp_server   | each loaded plugin root (plugin_mcp)      | `.mcp.json` `mcpServers`, then `.claude-plugin/plugin.json` `mcpServers` (an inline map, or `./…json` files) | https://code.claude.com/docs/en/mcp §Plugin-provided MCP servers; https://code.claude.com/docs/en/plugins-reference §mcpServers (2026-12-25) |
#   | claude-code | hook         | each settings scope (see `source` rows)   | `hooks.<event>[].{matcher, hooks[]}` (`type`, `command` / `args`, or the handler's own fields) | https://code.claude.com/docs/en/hooks §Hook locations, §Hook handler fields, §Exec form and shell form (2026-12-25) |
#   | claude-code | hook         | the file a command hook names             | its bytes (`script.sha256`; a symlink resolved, then hashed) | https://code.claude.com/docs/en/hooks §Reference scripts by path (2026-12-25) |
#   | claude-code | instruction  | user dir: CLAUDE.md, rules/              | CI_INSTR_USER (below)       | https://code.claude.com/docs/en/memory §Choose where to put CLAUDE.md files, §User-level rules (2026-12-26) |
#   | claude-code | instruction  | user dir: CLAUDE.local.md                | CI_INSTR_USER               | https://code.claude.com/docs/en/memory §How CLAUDE.md files load: read when the user dir is at or above the working directory (2026-12-26) |
#   | claude-code | instruction  | user dir: agents/, commands/, skills/, output-styles/, workflows/ | CI_INSTR_USER | https://code.claude.com/docs/en/claude-directory (2026-12-26) |
#   | claude-code | instruction  | user dir: projects/<project>/memory/     | report-only (auto memory)   | https://code.claude.com/docs/en/memory §Storage location (2026-12-26) |
#   | claude-code | instruction  | each loaded plugin root                  | CI_INSTR_PLUGIN (below)     | https://code.claude.com/docs/en/plugins-reference §Plugin directory structure (2026-12-25) |
#   | claude-code | instruction  | `<root>/`                                | `classify-risk.sh --trusted-root-list` | — (Loomwright's own trusted-root lists) |
#   | codex       | host         | `~/.codex/`, `codex` on PATH              | presence only (`hosts.codex`; nothing parsed, codex never run) | — (Loomwright's own rule: Codex is not covered) |
#   Named by the docs and NOT applied (each makes the judged set a superset, so it can only add
#   refusals): a `managed-mcp.json` (exclusive control), `allowedMcpServers` / `deniedMcpServers` /
#   `disabledMcpServers`, `.mcp.json` approvals (`enabledMcpjsonServers`), `disableAllHooks`.
#
# OUT OF REACH (the out of reach list: what a session can load that this check cannot read, named so
#   nobody assumes it is judged): the desktop app's plugin store (`~/Library/Application Support/Claude/`) and the
#   `--plugin-dir` the app passes; other `--plugin-dir` arguments on a session's command line (a check
#   inside a session cannot see them); MCP servers added at runtime that are in no config file
#   (`--mcp-config`, an SDK host's in-process servers, the claude.ai connectors); a plugin's `.mcpb` /
#   `.dxt` bundle or bundle URL (a bundle file under the root is covered by its content hash); hooks in
#   skill or subagent frontmatter (covered only through their plugin's content hash, or not at all
#   outside a plugin); `~/.claude.json` under a `CLAUDE_CONFIG_DIR`; instruction text the covered files only
#   point to (an `@path` import, what a symlink points to), a managed CLAUDE.md, instruction files above the
#   project root, subagent memory outside the project (the user dir's agent-memory/), an `autoMemoryDirectory`
#   elsewhere and instruction files under a `CLAUDE_CONFIG_DIR`; and Codex (`hosts.codex`
#   below — its plugins, marketplaces, MCP servers and hooks are not read).
#
# LEGS (the opt-in legs after `cli` / `hooks_loaded`: each judges ONLY when the approved file is
#   `present`, else its `legs.<leg>.status` is `not_checked` and it reads nothing). CI_LEGS lists each as
#   `<leg>:<item kind>`; `<leg>` is both the `legs.<leg>` key and the approved-file section. Its code is
#   `ci_leg_<leg>_collect <root>` in a config-integrity.d/ part (CI_PARTS, listed by name, never
#   globbed; a part that is missing or fails to load reads `unreadable` {tool, config-integrity.d/<part>.sh,
#   missing} for every leg). A collector reads config files only and sets CI_LEG_ITEMS (comma-joined
#   `{name, scope: global|repo, record, cmp, hash_key[, out][, refuse]}` objects: `record` is what
#   `approve` writes, `cmp` the record keys compared, `hash_key` the record key (or key path) shown as
#   `approved_hash` / `actual_hash` on `changed` when no differing `cmp` key holds a hash (else the
#   FIRST differing one is shown: a hex value, a `{sha256}` object, or a `[{path, sha256}]` list's first
#   differing entry, so a change to one hashed file shows that file's two hashes — `ci_leg_diff`), `out`
#   extra item keys (each a hash or a token), `show` (hooks, only when CI_WANT_TEXT=1) the hashed command text,
#   `refuse` a token that keeps `approve` from recording it — check then adds one advisory line) and CI_LEG_BAD
#   (`<kind>\t<name>\t<why>` lines, each an `unreadable` item). The compare (`ci_leg_diff`) is shared:
#   loaded but not approved ⇒ `unlisted`, approved with a different `cmp` value ⇒ `changed`, approved
#   but no longer loaded ⇒ `missing` — a `drift` item only for an item recorded `own: true` (Loomwright's
#   own plugin root), else one advisory line and no refusal.
#
# INSTRUCTIONS (the instruction leg, `legs.instructions`: opt-in like §LEGS, but with its own line-level
#   compare — config-integrity.d/instructions.sh `ci_instr_check`, not a CI_LEGS entry). It covers the files
#   an unattended run obeys, in scopes:
#     user:claude       the CI_INSTR_USER data list under the user dir, the one the claude_user_settings
#                       file is in (settings files belong to the hooks leg). This project's auto memory
#                       is listed here report-only: it never refuses.
#     plugin:<id>       CI_INSTR_PLUGIN under each root the plugin leg loaded (its item names and
#                       install paths, never a second enumeration). Keyed by id, not by path: an install path
#                       carries the version, so a path key would make every update read as new files.
#     repo:<repo key>   every TRACKED file under the root that matches an entry of `classify-risk.sh
#                       --trusted-root-list` (THE source of those names; `.git/` left out): shared by every
#                       checkout of the repo. An empty or odd listing is `unreadable`.
#     repo:<repo key>@checkout-<id>   the untracked and gitignored files that match, keyed by THIS checkout
#                       (<id> = 16 hex of the SHA-256 of the root's physical path), since they differ per
#                       checkout: approving in one lane clone or worktree never touches another's. A file
#                       that moves between the two (it became tracked, or untracked) is judged in its new
#                       scope only. A failed `git ls-files` leaves every file to the checkout scope.
#                       Honest limits: a checkout approves its own local files once, and a moved checkout
#                       (a new path) re-approves them; tracked files still share one baseline, so two
#                       checkouts at different commits can read each other's tracked files as changed or
#                       removed unless they are via_git.
#                       A directory below the root holding a `.git` entry that git opens as a repository of
#                       its own (its own top level, a git dir that is not the root's) is another repo: not
#                       covered, one advisory line. An empty, malformed or back-pointing `.git` takes nothing
#                       out (the owner agreed, 2026-12-26). Honest limit: a file placed in a real nested repository inside a
#                       session's own instruction dir is only named by that line.
#   Many untracked files of one dependency folder (`node_modules`) are covered like any other and are one line of the
#   list (instructions.sh `_ci_instr_group`); `diff` names each.
#   A lane's own settings file (hooks.sh `ci_lane_file`: untracked, and exactly what `/automate` writes into a
#   fresh lane for this plugin root) is no item of this leg or of the hook leg; anything else in it is.
#   A symlink is compared by its target string and never followed (one advisory line), and by its TYPE: the
#   baseline's `links` map names each approved symlink, so a file swapped for a link whose target string
#   equals its bytes (or a link swapped for such a file) reads `instruction_lines_added`, never `same`.
#   via_git — a project file never drifts when it is clean against HEAD (index, HEAD and the working bytes,
#   no filter applied, are one blob) and that blob is the one at `origin/<base>`: it reached the base through
#   a PR. <base> is read locally, a read-only subset of resolve-base-branch.sh's precedence (that script is the
#   authority): `<root>/.supervisor/config.json` `.base_branch`, else origin/HEAD's target. Its origin/HEAD
#   repair and `gh` steps are left out, so a check makes no network call and writes no ref. No base ⇒ nothing
#   is via_git. A path `origin/<base>` lists whose blob cannot be read is `unreadable`. Honest limits: the
#   local origin/<base> ref is trusted as it stands; the repo-local `.supervisor/config.json` `.base_branch`
#   chooses WHICH branch counts as reviewed, so a run that can write that file and put a branch on origin
#   (and fetch it) can make its own file read via_git — the check trusts the project's own config here, as
#   resolve-base-branch.sh does; and a file deleted through a PR reads `instruction_removed` until one
#   re-`approve`.
#   The baseline — `instruction_baseline.<scope>.files{<path>: <sha256>}` in the approved file (+ `install_path`
#   for a plugin scope) and the approved bytes in `config-integrity.d/<sha256>` beside that file (0600).
#   The copies are the files WHOLE. The project scope holds `.mcp.json` and the project's settings files
#   (settings.local.json included), which can carry tokens, so a copy may hold a secret; no copy is ever
#   pruned, so a rotated secret stays in one until the owner deletes it by hand. `diff` and `approve` in the
#   owner's terminal print such a line like any other.
#   `approve` replaces each scope this run loads whole (via_git files included) and keeps every other
#   scope. A file with no baseline entry reads `instruction_new`, so an approved file written before this leg
#   existed reads `drift` until one re-`approve`.
#   No line of any covered file reaches `check`, the log or a park: path tokens and counts only.
#
# ITEM KINDS (`items[]` = `{kind, name, why}` — names and reason tokens only, never content):
#   cli           name `version` (why `below_min` | `not_found` | `timeout` | `exit_nonzero`
#                 | `no_version`) or `floor` (why `floor_unreadable`)
#   hooks_loaded  name <the bare-mode variable, CI_BARE_ENV> (why `bare_session`) | `marker` (why `missing`) |
#                 `session_id` (why `missing` | `malformed`) | `git_common_dir` (why `unresolvable`)
#   approved_file name `approved-config.json` (why `malformed` | `unreadable`) | `HOME` (why `unset`)
#   project       name `root` (why `missing` | `unreadable` — a path the line basis cannot carry) |
#                 `repo_key` (why `unreadable`: covered project files, but no repo key)
#   tool          name `jq` (why `missing` | `failed` — present but could not build the result) |
#                 `config-integrity.d/<part>.sh` | `ci_leg_<leg>_collect` | `ci_instr_check` (why `missing`) |
#                 `mktemp` | `sha256` | `find` | `git` | `classify-risk.sh` (its listing) |
#                 `awk` | `tr` (the selection of the covered files) (why `failed`)
#   plugin        name `<name>@<marketplace>` (an installed_plugins.json id) or `<manifest name>@plugin-dir`
#                 (Loomwright's own root outside the store) | `own_root` (why `unlisted` | `changed` |
#                 `missing` | `unreadable`); `changed` adds `approved_hash` / `actual_hash` (content_hash)
#   marketplace   name `<marketplace name>` (why `unlisted` | `changed` | `unreadable`); `changed` adds
#                 `approved_hash` / `actual_hash` (manifest_sha256); only its `source` is compared
#   mcp_server    name `<server>` (user / local / project / managed: one per name, the highest scope's
#                 definition) or `plugin:<plugin id>:<server>` (why `unlisted` | `changed` | `unreadable`
#                 — a hashed file present but unreadable); every drift item adds `source`; `changed`
#                 adds `approved_hash` / `actual_hash` (the first differing of command_file_sha256,
#                 script_file_sha256 and a `files` entry, else identity_sha256). approve token
#                 `mcp_entry_unpinned` (mcp.sh `unpinned`, the pinned-launcher rule): never recorded, so
#                 it stays `unlisted`. Honest limit: the rule reads the command and its argv only, so a
#                 runner behind a shell wrapper (`sh -c "npx …"`) or a runner it does not name is not
#                 judged (its identity and command file are still compared)
#   hook          name `<event>:<script basename | handler type>:<12 hex>` (why `unlisted` | `changed` |
#                 `unreadable`; the basename is the command word's, or an interpreter's script operand's
#                 — never an option's value: hooks.sh `nameword`); every drift item adds `source` and
#                 `command_sha256`; `changed` adds `approved_hash` / `actual_hash` (the first differing of
#                 command_sha256, script.sha256 and a `files` entry, else script.sha256). Never the
#                 command text
#   source        name a settings source token (claude_user_settings | claude_project_settings |
#                 claude_local_settings | claude_managed_settings) | `installed_plugins.json` |
#                 `known_marketplaces.json` | `.mcp.json` | `claude.json` | `<plugin id>:<file>` (a
#                 plugin's MCP file) | `mcp_servers` / `hooks` (a leg's own read failed) (why
#                 `unreadable` | `malformed`)
#   instruction   name `<path relative to its scope root>`, or `<unprintable-path>` (the scope itself when a
#                 plugin root is gone) (why `instruction_new` | `instruction_lines_added` — its content differs,
#                 lines removed only included | `instruction_removed` | `unreadable` — the file, its blob at
#                 origin/<base>, or the approved copy of its baseline hash); every item adds `scope`, a drift
#                 item `lines_added` / `lines_removed`; an auto-memory item adds `report_only: true`, comes
#                 last, and is never the cause of `status`
#   A name read from user config is a printable token or `<unprintable-name>` (sources.sh `tok`).
#   Items are listed worst status first, so `items[0]` names the cause of `status`.
#
# STATUSES (precedence, the worst wins): unreadable > cli_below_min > hooks_not_loaded > drift > absent > match
#   unreadable        something the decision needs could not be read (a CLI hang past 5 s, a non-zero
#                     exit, no `N.N.N`, a malformed approved or floor file, a missing/malformed session
#                     id, no git common dir for the root, jq missing) — never `match` or `absent`
#   cli_below_min     the CLI is older than `min_cli` (inclusive compare). NOT opt-in: runs with no
#                     approved file too; the only way past it is updating Claude Code
#   hooks_not_loaded  the bare-mode variable is set (a `--bare` session), or no hooks-live marker for the
#                     session after one 1 s re-read. NOT opt-in
#   drift             a leg item is `unlisted` /
#                     `changed` / an own-root `missing`, or an instruction file is new, changed or removed
#                     (opt-in: the approved file is `present`); the only way past it is `approve`
#   absent            no approved file: proceeds with one advisory line naming `config-integrity.sh approve`
#   match             everything read and matched
#   Leg statuses: `legs.cli.status` ok | below_min | unreadable | not_checked;
#                 `legs.hooks_loaded.status` ok | not_loaded | unreadable | not_checked;
#                 `legs.plugins.status`, `legs.marketplaces.status`, `legs.mcp_servers.status`,
#                 `legs.hooks.status` (every CI_LEGS leg) and `legs.instructions.status` (which adds
#                 `via_git`, a count, once checked) ok | drift | unreadable | not_checked.
#   hosts: `{}`, or `{codex: "not_covered"}` when the approved file is present and `~/.codex/` exists or
#                 `codex` is on PATH (hooks.sh `ci_hosts_detect`; one advisory line, never a refusal).
#
# PARK REASONS (the call sites; no override flag, config key or env var skips the check in v1):
#   Supervisor INIT (supervisor-next-step.sh `sn_init`, after the .supervisor/ bootstrap, before the
#     brief leaves pending/): unattended + exit 1 ⇒ park, error `config_integrity_<status>`
#     (config_integrity_unreadable | config_integrity_cli_below_min | config_integrity_hooks_not_loaded
#     | config_integrity_drift). Interactive: unreadable / cli_below_min park; hooks_not_loaded / drift
#     warn once, record a Decisions Log entry and proceed.
#   /automate PICK (automate-next-step.sh step `config-integrity`, between `ceiling` and `meta-push`):
#     exit 1, or an empty / unrecognised answer (read as `unreadable`) ⇒ RUN-level park
#     `pause_reason: config_integrity_refused`, `## Current` `- config_integrity: <status>`, run lock
#     released; `--resume` re-runs the check.
#   SessionStart (session-resume.sh): `check --report`, advisory only, never refuses.
#
# Bash 3.2 / BSD-safe: no namerefs, mapfile, associative arrays or GNU-only flags.
set -u

CI_HERE="${BASH_SOURCE[0]%/*}"
[ "$CI_HERE" = "${BASH_SOURCE[0]}" ] && CI_HERE="."
CI_HERE="$(cd "$CI_HERE" 2>/dev/null && pwd)" || CI_HERE="."
CI_SELF="$CI_HERE/config-integrity.sh"
CI_FLOOR_FILE="$CI_HERE/../docs/cli-floor.json"
CI_TAB="$(printf '\t')"
CI_CLI_DEADLINE_TICKS=50   # 5 s in 0.1 s ticks
# The host's names, each written ONCE here (every other use goes through these):
CI_SESSION_ENV=CLAUDECODE          # set in every Claude Code session's tool environment
CI_BARE_ENV=CLAUDE_CODE_SIMPLE     # set by `claude --bare` (no plugin hooks load)
CI_USER_REL=.claude/loomwright     # the user-scope Loomwright dir under HOME
# The instruction files under the user dir (§INSTRUCTIONS; one doc row each in the surface table): THE user-scope
# data list, `/` = the whole directory. The plugin list reuses its first entry, the host's memory file name.
CI_INSTR_USER="CLAUDE.md CLAUDE.local.md agents/ commands/ skills/ rules/ output-styles/ workflows/"
CI_INSTR_PLUGIN="${CI_INSTR_USER%% *} agents/ commands/ skills/ hooks/hooks.json"

# shellcheck source=run-root.sh
. "$CI_HERE/run-root.sh" 2>/dev/null || true
# shellcheck source=guard-backstop.sh
. "$CI_HERE/guard-backstop.sh" 2>/dev/null || true

# The legs (§LEGS) and the config-integrity.d/ parts that define them, each listed by name (never
# globbed: a stray file there is never sourced). sources.sh first: the leg parts use its readers; the
# mcp_servers leg reads the plugin leg's loaded roots, so `plugins` runs before it. `instructions` is a
# part but no CI_LEGS entry (§INSTRUCTIONS); it reads the plugin leg's roots too.
CI_PARTS="sources plugins mcp hooks instructions review owner"
CI_LEGS="plugins:plugin marketplaces:marketplace mcp_servers:mcp_server hooks:hook"
CI_PARTS_MISSING=""
for _ci_part in $CI_PARTS; do
  # shellcheck source=/dev/null
  if [ -f "$CI_HERE/config-integrity.d/$_ci_part.sh" ] && [ -r "$CI_HERE/config-integrity.d/$_ci_part.sh" ] \
     && [ -s "$CI_HERE/config-integrity.d/$_ci_part.sh" ] && . "$CI_HERE/config-integrity.d/$_ci_part.sh" 2>/dev/null; then :
  else CI_PARTS_MISSING="$CI_PARTS_MISSING $_ci_part"; fi
done
unset _ci_part
CI_WANT_TEXT=0  # 1 only in `review` outside a session: the hook leg then keeps each command's text on its item (`show`)
CI_HOSTS="{}"   # `hosts` of the result: a leg that detects a host it does not cover sets it

ci_usage() { printf 'config-integrity: usage: config-integrity.sh check [--project <root>] [--session-id <id>] [--json] [--report] | approve [--project <root>] [--confirm [--owner-host studio --expect <review_id>]] | revoke [--confirm [--owner-host studio]] | diff [--project <root>] | review --json [--project <root>]\n' >&2; return 2; }

# ci_sid_ok <id> — guard-backstop.sh's bs_valid_sid (the shape guard-arm.sh applies before an id is
# used in a path) plus the `[A-Za-z0-9._:-]{1,128}` shape the /automate driver uses. A library that
# failed to load accepts no id.
ci_sid_ok() {
  declare -F bs_valid_sid >/dev/null 2>&1 && bs_valid_sid "$1" && [[ "$1" =~ ^[A-Za-z0-9._:-]{1,128}$ ]]
}

ci_semver_ok() { [[ "$1" =~ ^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}$ ]]; }

# ci_ver_ge <a> <b> — 0 when a >= b (numeric per component; both already pass ci_semver_ok).
ci_ver_ge() {
  local a1 a2 a3 b1 b2 b3
  IFS=. read -r a1 a2 a3 <<CI_EOF
$1
CI_EOF
  IFS=. read -r b1 b2 b3 <<CI_EOF
$2
CI_EOF
  [ $((10#$a1)) -ne $((10#$b1)) ] && { [ $((10#$a1)) -gt $((10#$b1)) ]; return; }
  [ $((10#$a2)) -ne $((10#$b2)) ] && { [ $((10#$a2)) -gt $((10#$b2)) ]; return; }
  [ $((10#$a3)) -ge $((10#$b3)) ]
}

# ci_sev <status> — sets CI_SEV and starts no subshell: ci_item runs once per item, and an approved file with no
# instruction baseline makes an item of every covered file (`--report` runs under a 3 s limit).
CI_SEV=0
ci_sev() {
  case "$1" in
    unreadable) CI_SEV=5 ;; cli_below_min) CI_SEV=4 ;; hooks_not_loaded) CI_SEV=3 ;; drift) CI_SEV=2 ;; *) CI_SEV=0 ;;
  esac
}

# Items: one `<sev>\t<status>\t<kind>\t<name>\t<why>[\t<extra>]` line each (tokens only — never
# content). <extra> is an optional compact JSON object of additive item keys (hashes only).
CI_ITEMS=""
ci_item() { ci_sev "$1"; CI_ITEMS+="${CI_SEV}${CI_TAB}$1${CI_TAB}$2${CI_TAB}$3${CI_TAB}$4${5:+$CI_TAB$5}
"; }

# ci_read_cli — sets CI_CLI_ACTUAL (N.N.N) and returns 0, or sets CI_CLI_WHY and returns 1. One
# `claude --version`, stdin from /dev/null, stdout to a temp file, 5 s deadline then kill. Only the
# parsed version token is kept; the raw line never leaves this function.
CI_CLI_ACTUAL=""; CI_CLI_WHY=""
ci_read_cli() {
  local bin tmp pid i=0 rc line=""
  bin="$(command -v claude 2>/dev/null)" || bin=""
  [ -n "$bin" ] || { CI_CLI_WHY=not_found; return 1; }
  tmp="$(mktemp "${TMPDIR:-/tmp}/ci-cli.XXXXXX" 2>/dev/null)" || { CI_CLI_WHY=not_found; return 1; }
  "$bin" --version > "$tmp" 2>/dev/null < /dev/null 9>&- &   # 9: approve's lock is not the CLI's to keep
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$i" -ge "$CI_CLI_DEADLINE_TICKS" ]; then
      kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; rm -f "$tmp"; CI_CLI_WHY=timeout; return 1
    fi
    sleep 0.1; i=$((i + 1))
  done
  wait "$pid"; rc=$?
  IFS= read -r line < "$tmp" 2>/dev/null || [ -n "$line" ] || line=""
  rm -f "$tmp"
  [ "$rc" -eq 0 ] || { CI_CLI_WHY=exit_nonzero; return 1; }
  if [[ "$line" =~ (^|[^0-9.])([0-9]{1,9})\.([0-9]{1,9})\.([0-9]{1,9})([^0-9]|$) ]]; then
    CI_CLI_ACTUAL="${BASH_REMATCH[2]}.${BASH_REMATCH[3]}.${BASH_REMATCH[4]}"
    return 0
  fi
  CI_CLI_WHY=no_version
  return 1
}

# ci_read_floor — prints `.min_cli` of docs/cli-floor.json (schema_version 1, N.N.N), else nothing + 1.
# Slurped (-s) and held to exactly ONE object document: a file of zero or several JSON documents
# reads unreadable, never the field of whichever document happens to pass.
ci_read_floor() {
  local f
  f="$(jq -r -s 'if length == 1 and (.[0] | type) == "object" and .[0].schema_version == 1
      and ((.[0].min_cli | type) == "string") then .[0].min_cli else empty end' "$CI_FLOOR_FILE" 2>/dev/null)" || f=""
  ci_semver_ok "$f" || return 1
  printf '%s' "$f"
}

# ci_read_approved — sets CI_APPROVED (absent | present | malformed | unreadable | unset),
# CI_APPROVED_CLI (the pinned version, empty when the file holds no `cli` item) and CI_APPROVED_DOC
# (the one document, compact; `{}` unless present). Every CI_LEGS section, global and under each
# `repos.<key>`, must be an object of objects, and `instruction_baseline` an object of
# `{files: {<path>: <sha256>}[, links: {<path>: true}]}` objects. That key is left out of CI_APPROVED_DOC, which travels as ONE
# argument (Linux caps one at 128 KiB): the instruction leg reads it from the file.
CI_APPROVED=""; CI_APPROVED_CLI=""; CI_APPROVED_FILE=""; CI_APPROVED_DOC="{}"
ci_read_approved() {
  local v secs="" l
  CI_APPROVED_DOC="{}"
  for l in $CI_LEGS; do secs="${secs:+$secs,}\"${l%%:*}\""; done
  [ -n "${HOME:-}" ] || { CI_APPROVED=unset; return 0; }
  CI_APPROVED_FILE="$HOME/$CI_USER_REL/approved-config.json"
  if [ ! -e "$CI_APPROVED_FILE" ] && [ ! -L "$CI_APPROVED_FILE" ]; then CI_APPROVED=absent; return 0; fi
  [ -f "$CI_APPROVED_FILE" ] && [ -r "$CI_APPROVED_FILE" ] || { CI_APPROVED=unreadable; return 0; }
  # Slurped (-s) and held to exactly ONE object document (the shape automate-next-step.sh's
  # ns_config_integrity reads): zero or several documents read malformed, never present.
  v="$(jq -r -s --argjson secs "[$secs]" '
    def secok($o): [$secs[] as $s | ($o | has($s) | not) or (($o[$s] | type) == "object" and ([$o[$s][] | type == "object"] | all))] | all;
    if length == 1 and (.[0] | type) == "object" then .[0] else null end
    | if type == "object" and .schema_version == 1
      and ((has("cli") | not) or ((.cli | type) == "object" and ((.cli.version | type) == "string")))
      and ((has("repos") | not) or ((.repos | type) == "object" and ([.repos[] | type == "object" and secok(.)] | all)))
      and secok(.)
      and ((has("instruction_baseline") | not) or ((.instruction_baseline | type) == "object"
           and ([.instruction_baseline[] | type == "object" and (.files | type) == "object"
                 and ([.files[] | type == "string" and test("\\A[0-9a-f]{64}\\z")] | all)
                 and ((has("links") | not) or ((.links | type) == "object" and ([.links[] | . == true] | all)))] | all)))
    then "ok\t" + (.cli.version // "") + "\t" + (del(.instruction_baseline) | tojson) else empty end' "$CI_APPROVED_FILE" 2>/dev/null)" || v=""
  case "$v" in
    "ok$CI_TAB"*) v="${v#ok$CI_TAB}"; CI_APPROVED_CLI="${v%%"$CI_TAB"*}"; CI_APPROVED_DOC="${v#*"$CI_TAB"}" ;;
    *) CI_APPROVED=malformed; return 0 ;;
  esac
  if [ -n "$CI_APPROVED_CLI" ] && ! ci_semver_ok "$CI_APPROVED_CLI"; then CI_APPROVED=malformed; CI_APPROVED_CLI=""; return 0; fi
  CI_APPROVED=present
}

# ci_repo_requested <root> — the REPO_REQUESTED_APPROVAL lines (names only; an unprintable path or key
# prints a placeholder, so no repo-controlled text reaches the output).
ci_repo_requested() {
  local root="$1" base f rel k depth
  for base in .supervisor .agent; do
    [ -d "$root/$base" ] || continue
    find "$root/$base" -maxdepth 4 -type f \( -name '*.json' -o -name approved-config.json \) 2>/dev/null \
      | env LC_ALL=C sort | while IFS= read -r f; do
        rel="${f#"$root"/}"
        depth="${rel//[!\/]/}"
        [[ "$rel" =~ ^[A-Za-z0-9._/-]{1,200}$ ]] || rel="<unprintable-path>"
        if [ "${f##*/}" = approved-config.json ]; then
          printf 'REPO_REQUESTED_APPROVAL=%s\n' "$rel"; continue
        fi
        [ "${#depth}" -le 2 ] || continue
        jq -r '[paths | map(tostring)]
          | map(. as $p | join(".") as $j
                | if ($j | test("approv"; "i")) then "APPROVAL\t" + $j
                  elif ($p[-1] | test("allow"; "i")) and ($j | test("mcp|hook|server"; "i")) then "ALLOW\t" + $j
                  else empty end) | .[0:5][]' "$f" 2>/dev/null \
          | while IFS="$CI_TAB" read -r fam k; do
            [[ "$k" =~ ^[A-Za-z0-9._-]{1,80}$ ]] || k="<unprintable-key>"
            printf 'REPO_REQUESTED_%s=%s#%s\n' "$fam" "$rel" "$k"
          done
      done
  done
}

ci_project_root() { # <given or empty> — prints the root to judge, or nothing + 1
  local p="$1" r=""
  if [ -n "$p" ]; then
    [ -d "$p" ] || return 1
    (cd "$p" 2>/dev/null && pwd)
    return
  fi
  if declare -F lw_run_root >/dev/null 2>&1 && r="$(lw_run_root "$PWD" 2>/dev/null)" && [ -n "$r" ]; then
    printf '%s' "$r"
  else
    printf '%s' "$PWD"
  fi
}

ci_plural() { [ "$1" = 1 ] && printf '1 item' || printf '%s items' "$1"; }

# ---------------------------------------------------------------------------------------------- legs
# ci_legs_collect <root> — runs every CI_LEGS collector (§LEGS). Sets CI_LEG_ALL (`<leg>\t<kind>\t<items
# JSON array>` per leg) and CI_LEGS_BAD (`<leg>\t<kind>\t<name>\t<why>` per unreadable finding; a part
# that did not load makes every leg unreadable).
CI_LEG_ALL=""; CI_LEGS_BAD=""; CI_LEG_ITEMS=""; CI_LEG_BAD=""
ci_legs_collect() {
  local root="$1" l leg kind p k n w
  CI_LEG_ALL=""; CI_LEGS_BAD=""
  for l in $CI_LEGS; do
    leg="${l%%:*}"; kind="${l#*:}"
    CI_LEG_ITEMS=""; CI_LEG_BAD=""
    if [ -n "$CI_PARTS_MISSING" ]; then
      for p in $CI_PARTS_MISSING; do CI_LEG_BAD="${CI_LEG_BAD}tool${CI_TAB}config-integrity.d/$p.sh${CI_TAB}missing
"; done
    elif ! declare -F "ci_leg_${leg}_collect" >/dev/null 2>&1; then
      CI_LEG_BAD="tool${CI_TAB}ci_leg_${leg}_collect${CI_TAB}missing
"
    else
      "ci_leg_${leg}_collect" "$root"
    fi
    while IFS="$CI_TAB" read -r k n w; do
      [ -n "$k" ] && CI_LEGS_BAD="${CI_LEGS_BAD}${leg}${CI_TAB}${k}${CI_TAB}${n}${CI_TAB}${w}
"
    done <<CI_EOF
$CI_LEG_BAD
CI_EOF
    CI_LEG_ALL="${CI_LEG_ALL}${leg}${CI_TAB}${kind}${CI_TAB}[${CI_LEG_ITEMS}]
"
  done
}

# ci_leg_items_of <leg> — the items JSON array of a leg collected EARLIER in this ci_legs_collect run
# (CI_LEGS order), `[]` when it has not run. A later leg reads an earlier one's loaded set this way.
ci_leg_items_of() {
  local leg kind items
  while IFS="$CI_TAB" read -r leg kind items; do
    [ "$leg" = "$1" ] && { printf '%s' "$items"; return 0; }
  done <<CI_EOF
$CI_LEG_ALL
CI_EOF
  printf '[]'
}

# ci_leg_diff <check|plan|review> <leg> <kind> <items JSON array> <repo key> — the one compare against
# CI_APPROVED_DOC (`<leg>` globally, then `repos.<key>.<leg>`; a repo-scoped item looks in its repo
# section first). check prints `drift\t<kind>\t<name>\t<why>\t<extra JSON>` item lines and
# `ADV\t<line>` advisory lines; plan prints `new | changed | unchanged | removed | kept | refused
# <kind>:<name>` (`kept`: a global item this project does not load, which approve keeps — see ci_approve).
# Names leave through `tok`; `changed` carries two hashes (hex only, else null): those of the first
# differing `cmp` key that holds one (`chash`: a hex value, a `{sha256}` object, or a list's first
# differing `{sha256}` entry), else the two `hash_key` values (a record key or a key path array). An
# item's optional `out` object adds item keys to every drift line of it, each value a hex hash or a
# `tok` token (never content). An unlisted or
# changed item that carries `refuse` adds one advisory line: approve will not record it as it stands.
# review (config-integrity.d/review.sh only) prints one JSON object per `new | changed | removed` item, with
# both records and the raw name: content, which `ci_review` prints outside a session alone.
ci_leg_diff() {
  jq -r -n --arg mode "$1" --arg leg "$2" --arg kind "$3" --argjson items "$4" --arg key "$5" \
    --argjson doc "$CI_APPROVED_DOC" "$(ci_jq_defs)"'
    def hx: if type == "string" and test("^[0-9a-f]{64}$") then . else null end;
    def hk($o; $k): $o | getpath([$k] | flatten) | hx;
    def hv: if type == "object" then (.sha256 | hx) else hx end;
    def hpair($x; $y): if ($x | type) == "array" or ($y | type) == "array"
      then (($x // []) as $p | ($y // []) as $q
            | first(range(0; [($p | length), ($q | length)] | max) as $j | select($p[$j] != $q[$j])
                    | {approved_hash: ($p[$j] | hv), actual_hash: ($q[$j] | hv)}))
      else {approved_hash: ($x | hv), actual_hash: ($y | hv)} end;
    def chash: . as $c
      | first($c.i.cmp[] as $k | select($c.a[$k] != $c.i.record[$k]) | hpair($c.a[$k]; $c.i.record[$k])
              | select(.approved_hash != null or .actual_hash != null))
        // (if $c.i.hash_key != null then {approved_hash: hk($c.a; $c.i.hash_key), actual_hash: hk($c.i.record; $c.i.hash_key)}
            else {} end);
    def outk: (.out // {}) | with_entries(.value |= (hx // tok));
    ($doc[$leg] // {}) as $ag | (if $key == "" then {} else ($doc.repos[$key][$leg] // {}) end) as $ar
    | [$items[] | . as $i
        | (if $i.scope == "repo" then ($ar[$i.name] // $ag[$i.name]) else ($ag[$i.name] // $ar[$i.name]) end) as $a
        | if $a == null then {st: "unlisted", i: $i}
          elif ([$i.cmp[] as $k | $a[$k] == $i.record[$k]] | all) then {st: "same", i: $i}
          else {st: "changed", i: $i, a: $a} end] as $d
    | [($ag + $ar) | to_entries[] | .key as $n | select($items | any(.name == $n) | not) | {n: .key, a: .value}] as $g
    | if $mode == "check" then
        ($d[] | select(.st != "same")
          | ["drift", $kind, (.i.name | tok), .st,
             ((if .st == "changed" then chash else {} end) + (.i | outk) | tojson)] | join("\t")),
        ($d[] | select(.st != "same" and .i.refuse != null)
          | "ADV\t\($kind):\(.i.name | tok) cannot be approved as configured (\(.i.refuse | tok)): approve does not record it, so it stays \(.st)"),
        ($g[] | if .a.own == true then (["drift", $kind, (.n | tok), "missing", "{}"] | join("\t"))
                else "ADV\tapproved \($kind):\(.n | tok) is no longer loaded (missing): recorded, not refused" end)
      elif $mode == "review" then
        ($d[] | select(.st != "same") | {kind: $kind, name: (.i.name | tok), raw: .i.name, scope: .i.scope,
           change: (if .st == "unlisted" then "new" else "changed" end), refuses: true,
           refuse: (if .i.refuse == null then null else .i.refuse | tok end),
           approved: (.a // null), actual: .i.record, show: (.i.show // null)} | tojson),
        ($g[] | .n as $n | select(($ar | has($n)) or .a.own == true)
          | {kind: $kind, name: (.n | tok), raw: .n, scope: (if $ar | has($n) then "repo" else "global" end), change: "removed",
             refuses: (.a.own == true), refuse: null, approved: .a, actual: null, show: null} | tojson)
      else
        ($d[] | if .i.refuse != null then "refused \($kind):\(.i.name | tok) \(.i.refuse | tok)"
                elif .st == "unlisted" then "new \($kind):\(.i.name | tok)"
                elif .st == "changed" then "changed \($kind):\(.i.name | tok)"
                else "unchanged \($kind):\(.i.name | tok)" end),
        ($g[] | .n as $n | if ($ar | has($n)) or .a.own == true then "removed \($kind):\(.n | tok)"
                else "kept \($kind):\(.n | tok) (global; not loaded here, another project may load it)" end)
      end' 2>/dev/null
}

# ci_legs_check <root> — the legs' share of `check`: `not_checked` unless the approved file is present,
# else every leg's `unreadable` items (once per kind:name), its `drift` items and its advisory lines.
# Sets CI_LEGS_JSON (the `legs.<leg>` members), CI_LEGS_TEXT (one text line per leg), CI_LEGS_ADV.
# The instruction leg (§INSTRUCTIONS) runs after them, in the same shape.
CI_LEGS_JSON=""; CI_LEGS_TEXT=""; CI_LEGS_ADV=""
ci_legs_check() {
  local root="$1" key="" l leg kind items st diff seen="|" bl k n w a b c d e
  CI_LEGS_JSON=""; CI_LEGS_TEXT=""; CI_LEGS_ADV=""
  if [ "$CI_APPROVED" != present ]; then
    for l in $CI_LEGS instructions; do
      CI_LEGS_JSON="${CI_LEGS_JSON:+$CI_LEGS_JSON,}\"${l%%:*}\":{\"status\":\"not_checked\"}"
      CI_LEGS_TEXT="${CI_LEGS_TEXT}${l%%:*}: status=not_checked
"
    done
    return 0
  fi
  key="$(ci_repo_key "$root")"
  ci_legs_collect "$root"
  while IFS="$CI_TAB" read -r bl k n w; do
    [ -n "$k" ] || continue
    case "$seen" in *"|$k:$n|"*) continue ;; esac
    seen="$seen$k:$n|"
    ci_item unreadable "$k" "$n" "$w"
  done <<CI_EOF
$CI_LEGS_BAD
CI_EOF
  while IFS="$CI_TAB" read -r leg kind items; do
    [ -n "$leg" ] || continue
    st=ok
    printf '%s' "$CI_LEGS_BAD" | cut -f1 | grep -qxF -- "$leg" && st=unreadable
    if ! diff="$(ci_leg_diff check "$leg" "$kind" "$items" "$key")"; then
      diff=""; st=unreadable; ci_item unreadable tool jq failed
    fi
    while IFS="$CI_TAB" read -r a b c d e; do
      case "$a" in
        drift) [ "$e" = "{}" ] && e=""; ci_item drift "$b" "$c" "$d" "$e"; [ "$st" = ok ] && st=drift ;;
        ADV) CI_LEGS_ADV="${CI_LEGS_ADV}$b
" ;;
      esac
    done <<CI_EOF
$diff
CI_EOF
    CI_LEGS_JSON="${CI_LEGS_JSON:+$CI_LEGS_JSON,}\"$leg\":{\"status\":\"$st\"}"
    CI_LEGS_TEXT="${CI_LEGS_TEXT}$leg: status=$st
"
  done <<CI_EOF
$CI_LEG_ALL
CI_EOF
  if [ -n "$CI_PARTS_MISSING" ]; then
    CI_INSTR_ST=unreadable   # the missing part is already an item, raised by the legs above
  elif ! declare -F ci_instr_check >/dev/null 2>&1; then
    CI_INSTR_ST=unreadable; ci_item unreadable tool ci_instr_check missing
  else
    ci_instr_check "$root" "$key"
    CI_LEGS_ADV="${CI_LEGS_ADV}${CI_INSTR_ADV}"
  fi
  CI_LEGS_JSON="${CI_LEGS_JSON:+$CI_LEGS_JSON,}\"instructions\":{\"status\":\"$CI_INSTR_ST\",\"via_git\":${CI_INSTR_VIA:-0}}"
  CI_LEGS_TEXT="${CI_LEGS_TEXT}instructions: status=$CI_INSTR_ST via_git=${CI_INSTR_VIA:-0}
"
  # Hosts this check does not cover (hooks.sh): `hosts` + one advisory line, never a refusal.
  declare -F ci_hosts_detect >/dev/null 2>&1 && ci_hosts_detect
  return 0
}

# --------------------------------------------------------------------------------------------- check
ci_check() {
  local project="" sid="" sid_given=0 json=0 report=0 root="" floor="" cli_status=ok hooks_status=ok
  local d="" status="" sorted="" advisory="" message="" first_kind="" first_name="" first_why="" n_drift=0
  local rr="" out="" bare="" reread_pid="" before=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --project) [ $# -ge 2 ] || { ci_usage; return 2; }; project="$2"; shift 2 ;;
      --session-id) sid_given=1; if [ $# -ge 2 ]; then sid="$2"; shift 2; else sid=""; shift; fi ;;
      --json) json=1; shift ;;
      --report) report=1; shift ;;
      *) ci_usage; return 2 ;;
    esac
  done
  root="$(ci_project_root "$project")" || root=""

  if ! command -v jq >/dev/null 2>&1; then
    ci_check_no_jq "$root" "$sid" "$json" "$report"
    return 1
  fi

  # ---- cli leg (not opt-in) ----
  ci_read_approved
  case "$CI_APPROVED" in
    malformed|unreadable) ci_item unreadable approved_file approved-config.json "$CI_APPROVED" ;;
    unset) ci_item unreadable approved_file HOME unset ;;
  esac
  if ! floor="$(ci_read_floor)"; then floor=""; ci_item unreadable cli floor floor_unreadable; cli_status=unreadable; fi
  if ci_read_cli; then
    if [ -n "$floor" ] && ! ci_ver_ge "$CI_CLI_ACTUAL" "$floor"; then
      ci_item cli_below_min cli version below_min; cli_status=below_min
    fi
    # The approved `cli.version` is a record, never a pin: an update of the CLI refuses nothing.
  else
    ci_item unreadable cli version "$CI_CLI_WHY"; cli_status=unreadable
  fi

  # ---- hooks_loaded leg (not opt-in) ----
  case "${!CI_BARE_ENV:-}" in ''|0|false) bare="" ;; *) bare=1 ;; esac
  if [ -z "$root" ]; then
    ci_item unreadable project root missing; hooks_status=unreadable
  fi
  if [ "$sid_given" = 0 ] || [ -z "$sid" ]; then
    ci_item unreadable hooks_loaded session_id missing; hooks_status=unreadable
  elif ! ci_sid_ok "$sid"; then
    ci_item unreadable hooks_loaded session_id malformed; hooks_status=unreadable
  fi
  if [ -n "$root" ]; then
    if ! declare -F lw_hooks_live_dir >/dev/null 2>&1 || ! d="$(lw_hooks_live_dir "$root")" || [ -z "$d" ]; then
      d=""; ci_item unreadable hooks_loaded git_common_dir unresolvable; hooks_status=unreadable
    fi
  fi
  if [ -n "$bare" ]; then
    ci_item hooks_not_loaded hooks_loaded "$CI_BARE_ENV" bare_session
    [ "$hooks_status" = ok ] && hooks_status=not_loaded
  elif [ "$hooks_status" = ok ]; then
    # No marker yet: the ONE 1 s re-read. Its second is a background `sleep 1` that the opt-in legs run
    # inside (it is waited for below, so the re-read still comes at least 1 s after this first read);
    # the item it may add is the only hooks_not_loaded one, so appending it after the legs' items
    # leaves the severity-sorted order unchanged.
    [ -f "$d/$sid" ] || { sleep 1 & reread_pid=$!; }
  fi

  # ---- the opt-in legs (§LEGS) ----
  before="$CI_ITEMS"
  ci_legs_check "$root"
  if [ "$CI_APPROVED" = present ] && [ ! -e "$CI_APPROVED_FILE" ] && [ ! -L "$CI_APPROVED_FILE" ]; then
    # Revoked while the legs were read: answer what a check that starts now would.
    CI_ITEMS="$before"; CI_RO_ITEMS=""; CI_HOSTS="{}"; CI_APPROVED=absent
    ci_legs_check "$root"
  fi
  if [ -n "$reread_pid" ]; then
    wait "$reread_pid" 2>/dev/null
    if [ ! -f "$d/$sid" ]; then ci_item hooks_not_loaded hooks_loaded marker missing; hooks_status=not_loaded; fi
  fi

  # ---- decision ----
  sorted="$(printf '%s' "$CI_ITEMS" | env LC_ALL=C sort -s -t "$CI_TAB" -k1,1nr)"
  n_drift="$(printf '%s\n' "$sorted" | cut -f2 | grep -cx drift)" || n_drift=0
  status="$(printf '%s\n' "$sorted" | sed -n '1p' | cut -f2)"
  if [ -z "$status" ]; then
    if [ "$CI_APPROVED" = absent ]; then status=absent; else status=match; fi
  fi
  first_kind="$(printf '%s\n' "$sorted" | sed -n '1p' | cut -f3)"
  first_name="$(printf '%s\n' "$sorted" | sed -n '1p' | cut -f4)"
  first_why="$(printf '%s\n' "$sorted" | sed -n '1p' | cut -f5)"
  case "$status" in
    unreadable) message="the run-start config check could not read $first_kind:$first_name ($first_why): unattended runs will refuse to start until it reads" ;;
    cli_below_min) message="Claude Code $CI_CLI_ACTUAL is older than the floor $floor: unattended runs will refuse to start — update Claude Code" ;;
    hooks_not_loaded) message="Loomwright's hooks are not loaded in this session ($first_name: $first_why): unattended runs will refuse to start — start Claude Code with the Loomwright plugin and without --bare" ;;
    drift) message="config changed since you approved it: $(ci_plural "$n_drift") ($first_kind:$first_name $first_why) — run \`bash $CI_SELF approve\` in your terminal"
      case "$CI_TAB$sorted" in *"${CI_TAB}drift${CI_TAB}instruction${CI_TAB}"*) message="$message (\`diff\` there shows the added instruction lines)" ;; esac ;;
  esac
  [ -n "$message" ] && advisory="$message
"
  advisory="${advisory}${CI_LEGS_ADV}"
  [ "$CI_APPROVED" = absent ] && advisory="${advisory}no approved config yet: run \`bash $CI_SELF approve\` in your own terminal to pin this setup (the CLI floor and the hooks check apply either way)
"
  [ -n "$root" ] && rr="$(ci_repo_requested "$root")"
  # Report-only findings join `items` here, after the decision, so none can become `status` or the message.
  [ -z "${CI_RO_ITEMS:-}" ] || sorted="${sorted:+$sorted
}${CI_RO_ITEMS%
}"

  # The items AND the advisory lines travel on stdin, never as an argument: a first check after 08c can list
  # hundreds of files, and one advisory line per symlink can pass the per-argument limit (128 KiB on Linux)
  # or the whole argument limit. They are split at the one `\n<RS>\n` separator (RS = \036, a byte no item
  # or advisory line carries: items are tokens, advisory lines name only printable tokens).
  out="$(printf '%s\n\036\n%s' "$sorted" "$advisory" | jq -R -s -c --arg status "$status" --arg floor "$floor" --arg actual "$CI_CLI_ACTUAL" \
    --arg cli_status "$cli_status" --arg hooks_status "$hooks_status" \
    --arg rr "$rr" --arg approved "$CI_APPROVED" --arg message "$message" \
    --argjson legx "{$CI_LEGS_JSON}" --argjson hosts "$CI_HOSTS" '
    def lines($s): $s | split("\n") | map(select(length > 0));
    split("\n\u001e\n") as $parts
    | $parts[0] as $items
    | ($parts[1:] | join("\n")) as $advisory
    | {schema_version: 1, status: $status,
     legs: ({cli: {floor: (if $floor == "" then null else $floor end),
                   actual: (if $actual == "" then null else $actual end),
                   status: $cli_status},
             hooks_loaded: {status: $hooks_status}} + $legx),
     hosts: $hosts,
     items: (lines($items) | map(split("\t") | {kind: .[2], name: .[3], why: .[4]}
                                 + (if (.[5] // "") == "" then {} else (.[5] | fromjson) end))),
     advisory: lines($advisory),
     repo_requested: lines($rr),
     approved_file: $approved,
     message: (if $message == "" then null else $message end)}')" || out=""
  if [ -z "$out" ]; then
    # jq failed to build the object: fail CLOSED with the jq-less form.
    ci_check_no_jq "$root" "$sid" "$json" "$report" failed
    return 1
  fi

  [ "$report" = 0 ] && ci_log_append "$root" "$sid" "$out"
  if [ "$json" = 1 ]; then
    printf '%s\n' "$out"
  elif [ "$report" = 1 ]; then
    [ -n "$message" ] && printf '%s\n' "$message"
  else
    printf 'CONFIG_INTEGRITY_CHECK v1 status=%s\n' "$status"
    printf 'cli: floor=%s actual=%s status=%s\n' "${floor:--}" "${CI_CLI_ACTUAL:--}" "$cli_status"
    printf 'hooks_loaded: status=%s\n' "$hooks_status"
    printf '%s' "$CI_LEGS_TEXT"
    [ "$CI_HOSTS" = "{}" ] || printf 'hosts: %s\n' "$CI_HOSTS"
    printf '%s\n' "$sorted" | while IFS="$CI_TAB" read -r _s _st k n w; do
      [ -n "$k" ] && printf 'item: %s:%s %s\n' "$k" "$n" "$w"
    done
    printf '%s' "$advisory" | while IFS= read -r a; do printf 'advisory: %s\n' "$a"; done
    [ -n "$rr" ] && printf '%s\n' "$rr"
  fi
  case "$status" in match|absent) return 0 ;; *) return 1 ;; esac
}

# ci_log_append <root> <sid> <result json> — one `config_integrity_check` line, ONLY into an existing
# `<root>/.supervisor/logs/`; kinds, names, versions and counts only. Fail-SAFE: every failure is
# silent and never changes the decision.
ci_log_append() {
  local root="$1" sid="$2" line
  [ -n "$root" ] && [ -d "$root/.supervisor/logs" ] && ci_sid_ok "$sid" || return 0
  line="$(printf '%s' "$3" | jq -c --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" '
    {event: "config_integrity_check", ts: $ts, schema_version, status, legs, hosts, items,
     approved_file, counts: {items: (.items | length), repo_requested: (.repo_requested | length)}}' 2>/dev/null)" || return 0
  [ -n "$line" ] && printf '%s\n' "$line" >> "$root/.supervisor/logs/$sid.jsonl" 2>/dev/null
  return 0
}

# ci_check_no_jq <root> <sid> <json> <report> [why] — the fail-CLOSED form when jq is missing (why
# `missing`, the default) or failed to build the result (why `failed`): `unreadable`, printf only.
ci_check_no_jq() {
  local root="$1" sid="$2" why="${5:-missing}" msg legx="" l
  msg="the run-start config check could not read tool:jq ($why): unattended runs will refuse to start until it reads"
  for l in $CI_LEGS instructions; do legx="$legx,\"${l%%:*}\":{\"status\":\"not_checked\"}"; done
  if [ "$3" = 1 ]; then
    printf '{"schema_version":1,"status":"unreadable","legs":{"cli":{"floor":null,"actual":null,"status":"not_checked"},"hooks_loaded":{"status":"not_checked"}%s},"hosts":{},"items":[{"kind":"tool","name":"jq","why":"%s"}],"advisory":["%s"],"repo_requested":[],"approved_file":"not_checked","message":"%s"}\n' "$legx" "$why" "$msg" "$msg"
  elif [ "$4" = 1 ]; then
    printf '%s\n' "$msg"
  else
    printf 'CONFIG_INTEGRITY_CHECK v1 status=unreadable\nitem: tool:jq %s\nadvisory: %s\n' "$why" "$msg"
  fi
  if [ "$4" = 0 ] && [ -n "$root" ] && [ -d "$root/.supervisor/logs" ] && ci_sid_ok "$sid"; then
    printf '{"event":"config_integrity_check","schema_version":1,"status":"unreadable","items":[{"kind":"tool","name":"jq","why":"%s"}],"counts":{"items":1,"repo_requested":0}}\n' "$why" \
      >> "$root/.supervisor/logs/$sid.jsonl" 2>/dev/null
  fi
  return 0
}

# ------------------------------------------------------------------------------------------- approve
# ci_owner_terminal — 0 only in the owner's own terminal: the session variable unset AND stdin a TTY (the TTY
# seam replaces only the `-t 0` test, and only under HERMETIC_TEST_ENV=1). Sets CI_OT_WHY on refusal.
CI_OT_WHY=""
ci_owner_terminal() {
  if [ -n "${!CI_SESSION_ENV:-}" ]; then CI_OT_WHY="$CI_SESSION_ENV is set (a Claude Code session)"; return 1; fi
  if [ "${HERMETIC_TEST_ENV:-}" = 1 ] && [ -n "${CONFIG_INTEGRITY_TTY_SEAM:-}" ]; then
    [ "$CONFIG_INTEGRITY_TTY_SEAM" = tty ] && return 0
    CI_OT_WHY="stdin is not a terminal"; return 1
  fi
  [ -t 0 ] && return 0
  CI_OT_WHY="stdin is not a terminal"; return 1
}

# ci_git_env_clear — drops the inherited git variables that would make `git` answer for another repo than the
# judged root (`cd` and `-C` do not override them). For a subshell only.
ci_git_env_clear() {
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE
}

ci_repo_key() { # <root> — resolve-egress-config.sh's REPO_SLUG (only that key is read)
  [ -n "$1" ] || return 0
  (ci_git_env_clear; cd "$1" 2>/dev/null && bash "$CI_HERE/resolve-egress-config.sh" 2>/dev/null) | sed -n 's/^REPO_SLUG=//p' | head -n1
}

# ci_approve — both owner paths. In the terminal it talks to the owner in text; with `--owner-host studio` it does the
# same work, bound to `--expect`, and answers a program in one JSON line (config-integrity.d/owner.sh).
CI_AP_WHY=""; CI_AP_PLAN=""; CI_AP_KEY=""; CI_AP_AT=""; CI_AP_WROTE=0
ci_approve() {
  local project="" confirm=0 host="" expect="" expect_given=0 rc
  while [ $# -gt 0 ]; do
    case "$1" in
      --project) [ $# -ge 2 ] || { ci_usage; return 2; }; project="$2"; shift 2 ;;
      --confirm) confirm=1; shift ;;
      --owner-host) [ $# -ge 2 ] && [ "$2" = studio ] || { ci_usage; return 2; }; host="$2"; shift 2 ;;
      --expect) [ $# -ge 2 ] || { ci_usage; return 2; }; expect="$2"; expect_given=1; shift 2 ;;
      *) ci_usage; return 2 ;;
    esac
  done
  if [ -z "$host" ]; then
    [ "$expect_given" = 0 ] || { ci_usage; return 2; }
    _ci_approve_run "$project" "$confirm" "" ""; return
  fi
  # The host form is whole or nothing: no dry run of it, and never an approval that names no fingerprint.
  [ "$confirm" = 1 ] && [[ "$expect" =~ ^[0-9a-f]{64}$ ]] || { ci_usage; return 2; }
  declare -F ci_owner_studio >/dev/null 2>&1 && declare -F ci_review_id >/dev/null 2>&1 \
    || { printf 'config-integrity: approve: config-integrity.d/ did not load; nothing written\n' >&2; return 1; }
  _ci_approve_run "$project" 1 "$host" "$expect" > /dev/null; rc=$?
  ci_approve_answer "$rc" "$expect"
  return "$rc"
}

# _ci_approve_no <token> <message> — one refusal: the message on stderr, the token for a host's answer.
_ci_approve_no() { CI_AP_WHY="$1"; printf 'config-integrity: %s; nothing written\n' "$2" >&2; return 1; }

# _ci_approve_run <project> <confirm: 1|0> <host: studio|""> <review_id|"">
_ci_approve_run() {
  local project="$1" confirm="$2" host="$3" expect="$4"
  local root="" key="" rr="" plan="" json="" dir="" tmp="" ts="" via=terminal
  local secs="" sec leg kind items lplan l _l k n w
  if [ -n "$host" ]; then
    via="$host"
    ci_owner_studio || { _ci_approve_no "$CI_OT_TOKEN" "config_write_needs_owner_host: $CI_OT_WHY"; return 1; }
  elif [ "$confirm" = 1 ] && ! ci_owner_terminal; then
    printf 'config-integrity: config_write_needs_owner_terminal: %s — run `bash %s approve --confirm` in your own terminal; nothing written\n' "$CI_OT_WHY" "$CI_SELF" >&2
    return 1
  fi
  command -v jq >/dev/null 2>&1 || { _ci_approve_no tool_unavailable 'approve: jq is required'; return 1; }
  # One approve at a time, from before the approved file is read until it is replaced.
  if [ "$confirm" = 1 ] && [ -n "${HOME:-}" ]; then
    ci_approve_lock
    case "$?" in
      0) ;;
      1) _ci_approve_no busy 'approve: another approve or a revoke is still running'; return 1 ;;
      *) _ci_approve_no lock_unavailable 'approve: the lock of the approved file could not be taken'; return 1 ;;
    esac
  fi
  root="$(ci_project_root "$project")" || root=""
  ci_read_approved
  case "$CI_APPROVED" in
    unset) _ci_approve_no approved_file_unreadable 'approve: HOME is unset'; return 1 ;;
    malformed|unreadable) _ci_approve_no approved_file_unreadable "approve: $CI_APPROVED_FILE is $CI_APPROVED — move it aside and re-run"; return 1 ;;
  esac
  if ! ci_read_cli; then
    _ci_approve_no cli_unreadable "approve: the Claude Code version is unreadable ($CI_CLI_WHY); nothing to approve"; return 1
  fi
  if [ -z "$CI_APPROVED_CLI" ]; then plan="new cli:version $CI_CLI_ACTUAL"
  elif [ "$CI_APPROVED_CLI" != "$CI_CLI_ACTUAL" ]; then plan="changed cli:version $CI_APPROVED_CLI -> $CI_CLI_ACTUAL"
  else plan="unchanged cli:version $CI_CLI_ACTUAL"; fi
  key="$(ci_repo_key "$root")"; CI_AP_KEY="$key"
  # The legs: an unreadable source refuses the whole approve (exit 1, nothing written), so it never
  # records a partial picture.
  ci_legs_collect "$root"
  if [ -n "$CI_LEGS_BAD" ]; then
    printf '%s' "$CI_LEGS_BAD" | while IFS="$CI_TAB" read -r _l k n w; do
      [ -n "$k" ] && printf 'config-integrity: approve: %s:%s is %s\n' "$k" "$n" "$w"
    done | env LC_ALL=C sort -u >&2
    _ci_approve_no source_unreadable 'approve: a source is unreadable; nothing to approve'; return 1
  fi
  secs=""
  while IFS="$CI_TAB" read -r leg kind items; do
    [ -n "$leg" ] || continue
    lplan="$(ci_leg_diff plan "$leg" "$kind" "$items" "$key")" || { _ci_approve_no failed "approve: could not compare the $leg leg"; return 1; }
    [ -n "$lplan" ] && plan="$plan
$lplan"
    sec="$(jq -c -n --argjson items "$items" '
      def recs($s): [$items[] | select(.scope == $s and .refuse == null) | {(.name): .record}] | add // {};
      {g: recs("global"), r: recs("repo")}' 2>/dev/null)" || sec=""
    [ -n "$sec" ] || { _ci_approve_no failed "approve: could not build the $leg section"; return 1; }
    if [ -z "$key" ] && [ "$(printf '%s' "$sec" | jq -r '.r | length')" != 0 ]; then
      _ci_approve_no no_repo_key "approve: project-scoped $leg items need a repo key and none resolved for ${root:-the project}"; return 1
    fi
    secs="${secs:+$secs,}\"$leg\":$sec"
  done <<CI_EOF
$CI_LEG_ALL
CI_EOF
  if ! declare -F ci_instr_plan >/dev/null 2>&1 || ! ci_instr_plan "$root" "$key"; then
    _ci_approve_no source_unreadable 'approve: an instruction source is unreadable; nothing to approve'; return 1
  fi
  [ -n "$CI_INSTR_PLAN" ] && plan="$plan
$CI_INSTR_PLAN"
  # The fingerprint is computed from the very rows and records written below, never from a second read.
  if [ -n "$host" ]; then
    ci_expect_ok "$expect" "$root" "$key" || { _ci_approve_no review_moved 'approve: the setup is not the one that was reviewed'; return 1; }
    ci_instr_drop_unreviewed || { _ci_approve_no failed 'approve: could not prepare the instruction files'; return 1; }
    plan="$(grep -v ' report_only$' <<<"$plan")"   # those lines are not recorded here, so they are no change
  fi
  CI_AP_PLAN="$plan"
  printf 'approve: file %s\n' "$CI_APPROVED_FILE"
  printf 'approve: repo key %s\n' "${key:-none}"
  printf '%s\n' "$plan" | while IFS= read -r l; do printf 'approve: %s\n' "$l"; done
  if [ -n "$host" ]; then :; elif ci_owner_terminal; then _ci_instr_show 1 1; else _ci_instr_show 0 1; fi
  [ -n "$root" ] && rr="$(ci_repo_requested "$root")"
  [ -n "$rr" ] && printf '%s\n' "$rr"
  if [ "$confirm" = 0 ]; then
    printf 'approve: dry run — nothing written; re-run `bash %s approve --confirm` in your own terminal to write it\n' "$CI_SELF"
    return 0
  fi
  if ! grep -qE '^(new|changed|removed) ' <<<"$plan"; then
    printf 'approve: nothing changed; nothing written\n'; return 0
  fi
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)"
  if [ "$CI_APPROVED" = present ]; then
    # -s + one-document check again: a file that gained a second document since ci_read_approved
    # read it builds nothing (refused below), never a multi-document rewrite.
    json="$(jq -s --arg v "$CI_CLI_ACTUAL" --arg ts "$ts" 'if length == 1 and (.[0] | type) == "object" then .[0] | .schema_version = 1 | .cli = {version: $v} | .approved_at = $ts | .repos = (.repos // {}) else empty end' "$CI_APPROVED_FILE" 2>/dev/null)" || json=""
  else
    json="$(jq -n --arg v "$CI_CLI_ACTUAL" --arg ts "$ts" '{schema_version: 1, approved_at: $ts, cli: {version: $v}, repos: {}}' 2>/dev/null)" || json=""
  fi
  # This repo key's section of each leg is replaced whole (other keys kept). A global section is MERGED:
  # this project's global items are written over it and every other global item is kept, since another
  # project may load it (a plugin this project's settings disable) — except a recorded own root
  # (`own: true`), which is dropped when not loaded here, as its `missing` would refuse every run here.
  [ -n "$json" ] && json="$(printf '%s' "$json" | jq --argjson secs "{$secs}" --arg key "$key" '
    reduce ($secs | to_entries[]) as $e (.;
      .[$e.key] = (((.[$e.key] // {}) | with_entries(select((.value | type) != "object" or .value.own != true))) + $e.value.g)
      | if $key == "" or ($e.value.r == {} and .repos[$key] == null) then .
        else .repos[$key] = ((.repos[$key] // {}) + {($e.key): $e.value.r}) end)' 2>/dev/null)" || json=""
  # Who approved this repo's part, and by which path. A record, never compared and no proof.
  [ -n "$json" ] && json="$(printf '%s' "$json" | jq --arg key "${key:-none}" --arg via "$via" --arg ts "$ts" --arg id "$expect" '
    .approvals = ((.approvals | if type == "object" then . else {} end)
      + {($key): {by: "owner", via: $via, at: $ts, review_id: (if $id == "" then null else $id end)}})' 2>/dev/null)" || json=""
  # The instruction leg: the approved copies first, then this run's baseline scopes (each replaced whole).
  if [ -n "$json" ]; then
    ci_instr_store || { _ci_approve_no file_moved 'approve: could not store the approved instruction files (one may have changed meanwhile)'; return 1; }
    json="$(printf '%s' "$json" | jq --slurpfile ib "$CI_INSTR_T/baseline.json" '.instruction_baseline = ((.instruction_baseline // {}) + $ib[0])' 2>/dev/null)" || json=""
  fi
  [ -n "$json" ] || { _ci_approve_no failed 'approve: could not build the approved file'; return 1; }
  dir="${CI_APPROVED_FILE%/*}"
  tmp="$dir/.approved-config.json.tmp.$$"
  if ( umask 077; mkdir -p "$dir" && set -C && printf '%s\n' "$json" > "$tmp" ) 2>/dev/null && mv -f "$tmp" "$CI_APPROVED_FILE" 2>/dev/null; then
    CI_AP_WROTE=1; CI_AP_AT="$ts"
    printf 'approve: wrote %s\n' "$CI_APPROVED_FILE"
    return 0
  fi
  rm -f "$tmp" 2>/dev/null
  _ci_approve_no write_failed "approve: could not write $CI_APPROVED_FILE"
}

ci_main() {
  local cmd="${1:-}"
  [ $# -gt 0 ] && shift
  case "$cmd" in
    check) ci_check "$@" ;;
    approve) ci_approve "$@" ;;
    revoke)
      declare -F ci_revoke >/dev/null 2>&1 || { printf 'config-integrity: revoke: config-integrity.d/owner.sh did not load; nothing written\n' >&2; return 1; }
      ci_revoke "$@" ;;
    diff)
      declare -F ci_diff >/dev/null 2>&1 || { printf 'config-integrity: diff: config-integrity.d/instructions.sh did not load\n' >&2; return 1; }
      ci_diff "$@" ;;
    review)
      declare -F ci_review >/dev/null 2>&1 || { printf 'config-integrity: review: config-integrity.d/review.sh did not load\n' >&2; return 1; }
      ci_review "$@" ;;
    -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$CI_SELF"; return 0 ;;
    *) ci_usage ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  trap 'declare -F ci_instr_cleanup >/dev/null 2>&1 && ci_instr_cleanup' EXIT   # the instruction leg's scratch dir
  ci_main "$@"; exit $?
fi
