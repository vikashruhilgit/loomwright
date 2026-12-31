## CONFIG_INTEGRITY_CHECK (run-start config check, the approved-state file and `config_integrity_check`)

The result `scripts/config-integrity.sh check` prints: the ONE run-start config check that the Supervisor INIT and every `/automate` PICK call before an unattended run starts, and that the SessionStart hook runs as an advisory. Part 08a judges two legs — the Claude Code CLI against the floor in `docs/cli-floor.json` and whether Loomwright's hooks loaded in this session. Part 08b adds four opt-in legs — every plugin, marketplace, MCP server and settings hook a session of the project will load, compared with what the owner approved; they judge only when the approved file is `present`. Part 08c adds the instruction files (the text an unattended run obeys), compared line by line with an owner-approved baseline: §"The instruction baseline". The script's header is the code-level authority for the surface table, the item kinds, the statuses, their precedence and the park reasons; this file is the contract for the keys. It also defines the approved-state file and the `config_integrity_check` session-log event.

> **Not a hook-validated result block.** A script's stdout. No hook validates it; the two drivers parse it fail-CLOSED (an empty or unrecognised answer reads `unreadable`).

**Fail-CLOSED decision, fail-SAFE log.** Exit 0 = `match` | `absent`; exit 1 = a refusing status; exit 2 = a usage error (one stderr line). Anything the decision needs that cannot be read is `unreadable`, never `match` or `absent`. The session-log append is separate from the decision and never changes it.

**No content.** The output, the log line and every park message carry kinds, names, versions, reason tokens, hashes and counts only — never the raw `claude --version` line, a hook's command text, an MCP server's `env` or header value, a line of an instruction file, or a value from a repo-relative file. The exceptions are for the owner: `diff`, and `approve` in the owner's terminal, print the added instruction lines, and `review` prints changed lines and values outside a session (§"The review document"). What `approve --confirm` stores is a different matter: whole copies of the covered files (§"The instruction baseline").

**Versioning.** `schema_version: 1`. A new key, item kind or leg is additive and keeps the version (`schema-versioning.md`); parts 08b and 08c add legs and item kinds this way. A client must ignore keys it does not know.

### Calls

```
config-integrity.sh check   [--project <root>] [--session-id <id>] [--json] [--report]
config-integrity.sh approve [--project <root>] [--confirm]
config-integrity.sh diff    [--project <root>]
config-integrity.sh review  --json [--project <root>]
```

`--json` prints the document below as one compact line; without it `check` prints text lines (`CONFIG_INTEGRITY_CHECK v1 status=<status>`, one line per leg, a `hosts:` line when `hosts` is not empty, `item:` / `advisory:` lines, the `REPO_REQUESTED_*` lines). `--report` is the SessionStart form: it appends nothing and writes nothing (it can never create `.supervisor/`); without `--json` it prints the `message` line on a refusing status and nothing otherwise. `--project` defaults to the cwd's run root (`run-root.sh`). `diff` is for the owner's terminal and writes nothing: its output and exit codes are in §"The instruction baseline". `review` is for a program that shows the owner the changes, and writes nothing: §"The review document".

### The document

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `status` | string | `unreadable` \| `cli_below_min` \| `hooks_not_loaded` \| `drift` \| `absent` \| `match` — the worst finding wins, in that order (precedence and meaning: the script header §STATUSES) |
| `legs.cli` | object | `{floor, actual, status}`: `floor` the `min_cli` read from `docs/cli-floor.json`, `actual` the first `N.N.N` token of `claude --version` (a `<v> (Claude Code)` suffix is parsed); either `null` when unreadable. `status` `ok` \| `below_min` \| `unreadable` \| `not_checked`. A version other than the approved one is `ok`: the approved version is a record, never a pin. The floor compare is inclusive and runs whether or not an approved file exists |
| `legs.hooks_loaded` | object | `{status}`: `ok` \| `not_loaded` \| `unreadable` \| `not_checked`. `not_loaded` when the host's bare-mode variable is set (a `--bare` session; its name is in the script header) or no hooks-live marker exists for the session after one 1 s re-read |
| `legs.plugins` | object | `{status}`: `ok` \| `drift` \| `unreadable` \| `not_checked` — the `plugin` items. `not_checked` (and nothing read) unless `approved_file` is `present` |
| `legs.marketplaces` | object | `{status}`, the same values — the `marketplace` items |
| `legs.mcp_servers` | object | `{status}`, the same values — the `mcp_server` items |
| `legs.hooks` | object | `{status}`, the same values — the settings-file `hook` items |
| `legs.instructions` | object | `{status}`, the same values, plus `via_git` (integer: how many project files git vouches for; left out when `not_checked`) — the `instruction` items (§"The instruction baseline"). Report-only findings never move `status` |
| `hosts` | object | `{}`, or `{"codex": "not_covered"}` when the approved file is `present` and `~/.codex/` exists or `codex` is on `PATH` (presence only: nothing there is parsed and `codex` is never run). Adds one advisory line and never changes `status`: Codex's plugins, marketplaces, MCP servers and hooks are not judged |
| `items` | array | `{kind, name, why}` per finding, worst status first, so `items[0]` names the cause of `status`. Kinds, names and reason tokens: the script header §ITEM KINDS (08b adds `plugin`, `marketplace`, `mcp_server`, `hook`; 08c adds `instruction`). `[]` on `match` / `absent`, except for `report_only: true` instruction items, which can be listed on any status, always last. A leg's drift item may carry additive keys, each a hash or a token, never content: `source` (the settings / MCP source token), `command_sha256` (a hook), and on `changed` `approved_hash` / `actual_hash` — the two hashes of the first compared key that differs and holds a hash (so a change to one hashed file — a hook's `script` or `files` entry, an MCP server's `command_file_sha256`, `script_file_sha256` or `files` entry — shows that file's two hashes), else the leg's own hash key below; `null` when not a hash. An `instruction` item adds `scope`, and on drift `lines_added` / `lines_removed` |
| `advisory` | array of strings | Human lines: the `message` on a refusing status, plus one line naming `config-integrity.sh approve` when no approved file exists |
| `repo_requested` | array of strings | `REPO_REQUESTED_APPROVAL=<relpath>[#<keypath>]`, one per repo-relative file (or key path) under `.supervisor/` / `.agent/` that names an approval, and `REPO_REQUESTED_ALLOW=<relpath>#<keypath>`, one per key path there that "allows" an MCP server or a hook (the match rules: the script header §THE APPROVED FILE). Informational only: it never changes `status` (a repo can request, never grant). Names only — an unprintable path or key prints a placeholder |
| `approved_file` | string | `present` \| `absent` \| `malformed` \| `unreadable` \| `unset` (no `HOME`) \| `not_checked` |
| `message` | string \| null | One line naming the first item and the fix (update Claude Code, start with the plugin and without `--bare`, or run `config-integrity.sh approve` in the owner's terminal); `null` on `match` / `absent` |

When `jq` is missing the script prints a fixed `unreadable` document (`items: [{kind: "tool", name: "jq", why: "missing"}]`, every leg `not_checked`, `hosts: {}`) without jq and exits 1.

### The drift reasons of the opt-in legs

One shared compare (`ci_leg_diff`) for the plugin, marketplace, MCP server and hook legs (the instruction leg has its own reasons: §"The instruction baseline"), against the approved file's global section and this repo's `repos.<repo-key>` section:

| `why` | When | Status |
|---|---|---|
| `unlisted` | loaded, but in neither section (a section the file does not have approves nothing: a pre-08b approved file reads every loaded item `unlisted` until one re-`approve`) | `drift` |
| `changed` | approved, and a compared record key (the `Compared:` list below) differs; the item adds `approved_hash` / `actual_hash` (the first differing compared hash, else the leg's hash key) | `drift` |
| `missing` | approved, no longer loaded. A refusal only for Loomwright's own plugin root (`own: true`); any other item is one advisory line and no refusal | `drift` (own root) / advisory |
| `unreadable` | the item's source or file cannot be read or parsed (a malformed store or settings file, an unreadable plugin file, a marketplace `installLocation` that does not exist, …) — never `match` or `absent` | `unreadable` |

**`mcp_entry_unpinned` — the pinned-launcher rule.** `approve` never records an MCP server launched through a package runner without an exact version (for example `{"command": "npx", "args": ["-y", "some-mcp"]}`; `some-mcp@1.2.3` or `pkg==1.0.1` is pinned — the rule, and the runners it names (npx, pnpx, bunx, `bun x`, `npm exec` / `npm x`, `pnpm` / `yarn dlx`, uvx, `uv tool run`, `uv run --with`, `pipx run`; a `.cmd` / `.exe` suffix and global flags before the subcommand are read through), is `config-integrity.d/mcp.sh` `unpinned`). A runner behind a shell wrapper (`sh -c "npx …"`) is not judged by it. Its plan prints a `refused mcp_server:<name> mcp_entry_unpinned` line; the server stays `unlisted`, so an unattended run refuses, and `check` adds one advisory line naming the token. Pin the version in the config, then re-`approve`.

### The plugin content hash

Every `plugin` item records `content_hash`: a SHA-256 over the plugin root's file tree, so one changed byte anywhere under the root (a hook script, a bundled `hooks/hooks.json` or `.mcp.json`, any nested file) is `changed`. The basis, computed by `config-integrity.d/plugins.sh` `ci_content_hash`:

1. Under the root, list every **regular file** and every **symlink**, leaving out every entry named `.git` (a directory or a file, at any depth) and everything under it, and every regular file `.in_use/<digits>` or `.in_use/<digits>.tmp.<hex>` at the root (the host writes one per open session, through that temporary name, and removes it when the session ends; any other entry there, a symlink included, is listed). Symlinks are never followed, so a link to a directory adds one line and nothing under its target. Other entry types (fifos, sockets, devices) add nothing.
2. One line per entry: `<sha256>  <relpath>` — 64 lowercase hex digits, **two spaces**, the path relative to the root with no leading `./`. For a regular file `<sha256>` is the SHA-256 of its bytes; for a symlink it is the SHA-256 of its **target string** (the bytes `readlink` prints, no trailing newline), never of the file it points to.
3. Sort the lines in **C byte order** (`LC_ALL=C sort`, whole lines) and end each line, the last included, with one newline.
4. `content_hash` = the SHA-256 of those lines, as 64 lowercase hex digits.

A root that cannot be listed, a file that cannot be read, a link whose target cannot be read, or a name holding a newline or a backslash (the line basis cannot carry it) makes the item `unreadable`, never `match`. Hashing runs one `find` per entry type and one batched hasher run per type, never one process per file, so the SessionStart `--report` call stays inside its budget.

**Fixture tree.** `scripts/fixtures/config-integrity/hash-basis/` holds `a.txt` (`alpha` + newline), `Upper.txt` and `lower.txt` (both `same` + newline: equal hashes, so only C byte order puts `Upper.txt` first) and `dir with space/b.txt` (`beta` + newline). The self-test adds a symlink `link` → `a.txt` and a `.git/HEAD` file (left out), since git cannot commit a nested `.git/`. Its sorted lines:

```
18b7cb099a9ea3f50ba899b5ba81e0d377a5f3b16f8f6eeb8b3e58cd4692b993  link
a6328afc76e9db71da297ebff4b0d3e7a7eb3b01d917c05a6573fef121b6ecb6  Upper.txt
a6328afc76e9db71da297ebff4b0d3e7a7eb3b01d917c05a6573fef121b6ecb6  lower.txt
b6a98d9ce9a2d9149288fa3df42d377c3e42737afdcdaf714e33c0a100b51060  a.txt
f2c82decdd7181cf98945929a62598db7e6b477e11f6e0eb0ae97020eff151ad  dir with space/b.txt
```

Fixture-tree content_hash: `fe230e8fc516b003fc0933bae0ed6a21c30dae9048b09224a42588c8fef993dd`

Recompute it by hand from inside the built tree (`shasum -a 256` or `sha256sum`):

```
{ find . -name .git -prune -o -type f ! -regex '\./\.in_use/[0-9][0-9]*' ! -regex '\./\.in_use/[0-9][0-9]*\.tmp\.[0-9a-f][0-9a-f]*' -exec shasum -a 256 {} + | sed 's#  \./#  #'
  printf '%s  %s\n' "$(printf '%s' "$(readlink link)" | shasum -a 256 | cut -d' ' -f1)" link
} | LC_ALL=C sort | shasum -a 256 | cut -d' ' -f1
```

`test-config-integrity.sh` asserts that `ci_content_hash` and this recomputation both equal the hash above.

### The instruction baseline

What is covered, where the names come from and the honest limits: the script header §INSTRUCTIONS (the project-scope names have one source, `classify-risk.sh --trusted-root-list`, and are never repeated here). The code is `config-integrity.d/instructions.sh`.

```json
"instruction_baseline": {
  "user:claude": {"files": {"<path under ~/.claude>": "<sha256>"}},
  "plugin:<plugin item name>": {"install_path": "<root>", "files": {"<path under the root>": "<sha256>"}},
  "repo:<repo-key>": {"files": {"<tracked path under the project root>": "<sha256>"}, "links": {"<path of a symlink>": true}},
  "repo:<repo-key>@checkout-<id>": {"files": {"<untracked or gitignored path>": "<sha256>"}}
}
```

- **Project scopes.** `repo:<repo-key>` holds the TRACKED covered files, shared by every checkout of the repo. The untracked and gitignored ones are keyed by checkout, `repo:<repo-key>@checkout-<id>` (`<id>`: the first 16 hex digits of the SHA-256 of the checkout's physical path), so approving in one lane clone or worktree never replaces another's (the owner agreed, 2026-12-26). A file that became tracked or untracked is judged in its new scope only, never also `removed` from the old one. Honest limits: each checkout approves its own local files once (again after it moves to a new path), and two checkouts at different commits can still read each other's tracked files as changed or removed unless those are `via_git`.
- **A lane's own settings file.** The project-local settings file is neither an instruction item nor a source of `hook` items when it is untracked, a regular file, and exactly what `/automate` writes into a fresh lane: the ask relay on `PreToolUse` and `PermissionRequest`, naming this plugin root (whose bytes the `plugins` leg judges). One more key, hook or word, another matcher or another plugin root, and the whole file is judged like any other. `approve` in a lane does not record it. Honest limit: a lane made by one plugin version and checked by another names another root, so it reads `drift`.
- **Nested checkouts.** A directory holding a `.git` entry is left out only when git opens it as a repository of its own (its top level is that directory, its git dir is not the root's); an empty, malformed or back-pointing `.git` takes nothing out (the owner agreed, 2026-12-26).
- **Scope keys.** A plugin scope is keyed by the plugin item's name, not its path: an install path carries the version, so a path key would make every update read as new files with no lines to compare. `install_path` is recorded and not compared.
- **The hash** is the SHA-256 of the file's bytes; for a symlink, of its target string (never followed, and one advisory line says so).
- **`links`** (optional, per scope) — `{<path>: true}` for each approved entry that is a symlink. An entry reads `same` only when its hash AND its type (regular file or symlink) match, so a file swapped for a link whose target string equals its bytes, or the reverse, reads `instruction_lines_added` (counts `0`/`0` when no line differs). A `links` value that is not `true` reads `malformed`.
- **The approved copies.** `config-integrity.d/<sha256>` beside the approved file, mode `0600`, one per distinct content, so line counts and `diff` have something to compare with. `approve` never deletes one. A baseline hash whose copy is missing (or, when it is compared, no longer hashes to its name) is `unreadable`; one `approve` stores it again.
- **The copies can hold secrets.** Each covered file is copied whole. The project scope includes `.mcp.json` and the project's settings files (`settings.local.json` too), which can carry tokens, so a token in one gets a second copy in `config-integrity.d/` beside the approved file (files `0600`, directory `0700`). Copies are never pruned: after rotating a secret, delete the old copies by hand (removing one the baseline still names reads `unreadable` until one re-`approve`). `diff`, and `approve` in the owner's terminal, print an added line of such a file like any other.
- **`via_git`.** A project file that is clean against `HEAD` and whose blob is the one at the local `origin/<base>` reached the base through a PR: it never drifts and is counted in `legs.instructions.via_git`. The base is read locally (no fetch, no ref write): the header names the two steps. With no base every project file is judged by the baseline alone. `approve` records these files too, so a later uncommitted edit is compared with the approved bytes. **Honest limit:** the base's first source is the repo-local `.supervisor/config.json` `.base_branch`, so that file chooses which branch counts as reviewed: a run that can write it and put a branch on `origin` (then fetch it) can make its own file read `via_git`. The local `origin/<base>` ref is trusted as it stands too.
- **Report-only.** This project's auto memory (`projects/<project>/memory/` under `user:claude`) is compared and listed with `report_only: true`, and can never become `status`; a part of it that cannot be listed is one advisory line.
- **`approve`** replaces every scope this run loads whole and keeps every other scope key (and other projects' auto-memory entries). In its plan a scope with no baseline yet is one summary line instead of its text; `diff` prints it.
- **No section** (an approved file written before this part) approves nothing of this kind: every covered file that is not `via_git` reads `instruction_new` until one re-`approve`. A section, scope or hash of the wrong shape reads `malformed`.

| `why` | When | Status |
|---|---|---|
| `instruction_new` | covered, not in the baseline (`lines_added` = all its lines) | `drift` |
| `instruction_lines_added` | the content differs from the approved copy; the counts are those of `diff`, so `lines_added` is `0` when lines were only removed, and both are `0` when only the final newline changed | `drift` |
| `instruction_removed` | in the baseline of a scope this run loads, no longer there (a file deleted through a PR included, until one re-`approve`) | `drift` |
| `unreadable` | the file, its blob at `origin/<base>`, or its approved copy cannot be read, or its path holds a control character or a backslash (the item then has `scope` and no counts). A failed or empty name listing is `{kind: "tool", name: "classify-risk.sh", why: "failed"}`; a tool that selects the covered files (`find`, `tr`, `awk`) and failed is named the same way | `unreadable` |

An item: `{"kind": "instruction", "name": "<path>", "why": "instruction_lines_added", "scope": "user:claude", "lines_added": 1, "lines_removed": 0}`. `name` and `scope` are printed only as `[A-Za-z0-9._/@:+-]{1,200}`, else as `<unprintable-path>`.

**A dependency folder is one item.** Ten or more untracked files of one outermost `node_modules` folder with the same `why` are one item: `name` is the folder with a trailing `/`, `files` (an additive key, only here) how many, and the line counts are their sums. Only the list is shorter: a session reads the CLAUDE.md of any folder it opens a file in, so each file stays hashed, compared, in `review_id`, recorded by `approve` and named by `diff`. Fewer files, symlinks, files git tracks and files that cannot be read keep an item each.

**`diff`** prints, per drifted file, `<why> <scope> <path>: +<n> -<n>`, each added line as `+ <line>` (every byte outside printable ASCII as `\xHH`, so an ANSI escape reads `\x1b`), then `removed lines: <n>`. Inside a Claude Code session it prints the count lines only and says to run it in a terminal. Exit 0 = everything was read, drift or not; 1 = something could not be read; 2 = a usage error.

### The review document

`review --json` prints ONE `CONFIG_INTEGRITY_REVIEW` v1 document as one compact line: every plugin, marketplace, MCP server, settings hook and instruction file that `approve` would record differently, and one fingerprint of the setup they belong to. The code is `config-integrity.d/review.sh`. It approves nothing and writes nothing (its own temp files are removed before it exits), appends no log line, uses no network and needs no session id. Exit 0 = everything was read, changes or not; 1 = something could not be read, or the document could not be built; 2 = a usage error.

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1`; new keys are additive |
| `status` | string | `none` (nothing would change) \| `changes` \| `unreadable` (exit 1) |
| `review_id` | string \| null | The fingerprint, 64 hex digits. `null` when anything was unreadable, and inside a session |
| `can_approve` | boolean | `true` when there is a `review_id` and at least one change that `approve` can record |
| `lines` | string | `shown` \| `in_session` (names and counts only) \| `none` (the review could not start) |
| `project`, `repo_key` | string \| null | The run root reviewed, and its key under `repos` |
| `approved_file` | string | The states of the check's `approved_file` |
| `cli` | object | `{approved, actual}` versions, each `null` when there is none. Shown for the record: a CLI update is no change here and refuses nothing |
| `changes` | array | One object per change (below), the four legs first, then the instruction files |
| `counts` | object | `changes`, `cannot_approve` (changes with that key set), `first_approval` (files named without their lines), `via_git` (project files git vouches for: not listed as changes) |
| `unreadable` | array | `{kind, name, why}` for each thing that could not be read; `why` is a reason token, `moved` when a file changed while it was being read |

One change:

| Key | Type | Meaning and null rule |
|---|---|---|
| `kind`, `scope`, `name` | string | The item kind; `global` / `repo` for a leg item, the baseline scope for an instruction file; the check's item name, so the two can be matched |
| `label` | string | The name as text, for a name the check prints as a placeholder. Equal to `name` inside a session |
| `change` | string | `new` \| `changed` \| `removed` |
| `refuses_run` | boolean | Whether `check` refuses an unattended run over it. `false` only for a removed leg item that is not Loomwright's own plugin root |
| `cannot_approve` | string \| null | Why `approve` will not record it as it stands (`mcp_entry_unpinned`), else `null` |
| `files` | integer | Only on the one change of a dependency folder (§"The instruction baseline"): how many instruction files it stands for. `label` says it in words too |
| `source` | string \| null | A leg item's settings, plugin or MCP source; `null` for an instruction file |
| `entry` | string \| null | Instruction files only: `file` \| `symlink` (its text is the link's target), `null` for a removed one |
| `added`, `removed` | array \| null | Lines `{text, masked[, cut: true]}`. For an instruction file its changed lines; for a leg item `<field>: <value>` lines of the fields that changed. A hook's command text is in `added` when the hook is new or its command changed, and never in `removed`: the approved file holds only its hash. `null` when not shown |
| `lines_added`, `lines_removed`, `lines_omitted` | integer | All changed lines (fields, for a leg item), and how many of them are not in `added` / `removed` |
| `not_shown` | string \| null | Why something the owner would want to see is not here: `in_session`; `first_approval` (no approved file yet, so every file is new); `approved_copy_missing` (the old text is gone: a file that changed is shown whole as `added`); `too_large` (over 1 MiB); `too_long` (over 2,000 lines on one side); `dependency_files` (many files of one dependency folder: `diff` prints them); `plugin_files` (a plugin's files are covered by its `content_hash` and not listed); `script_file` (the item names a script by path and hash, and its text is not here) |

- **`review_id`** is the SHA-256 of one canonical JSON document of the run root's physical path, the repo key, every plugin, marketplace, MCP server and hook record (with its `cannot_approve` reason), and every covered instruction file (scope, path, hash, type, and whether git vouches for it). It describes the setup and not the difference from the approved file, so approving does not move it, and two projects have two. It moves when anything `check` compares moves. It leaves out what changes by itself and is never compared: the CLI version, a marketplace's `manifest_sha256` and this project's auto memory. `ci_review_id` is its one definition: a program treats it as an opaque string.
- **The lines are the bytes fingerprinted.** Each instruction file is copied first, the copy must hash to the value in the fingerprint, and the lines come from the copy. A file that moved in between is `unreadable` (`moved`), with no `review_id`.
- **`text` is untrusted.** Show it as text, never as markup, and never hand it to a model as instructions. Letters of any script, marks, digits, punctuation, symbols, spaces and tabs are printed as they are. Every other character (controls, right-to-left overrides, zero-width characters, odd spaces, variation selectors) and every byte that is not valid UTF-8 is printed as `\xHH`. A line over 2,000 characters is cut and has `cut: true`. Look-alike letters are not detected.
- **`masked`** holds the `[start, end)` character positions (Unicode code points, not UTF-16 units) of text that may be a key, a token or a password, for the screen to cover. **It is a hint, not a guarantee.** It looks for named fields, known token shapes, URL passwords and long random strings, so a secret written in plain words is not found and some harmless strings are covered. The document itself holds the covered text: do not log or store it. An MCP server's `env` and header values are never read, only their names.
- **Inside a session** (the host's session variable is set) it prints names and counts only, with no line, no raw name and no `review_id`. Honest limit: that variable is the only test, as for `diff`, so a program that clears it gets the full document. `review` is no approval, and knowing a `review_id` proves only that this command ran.

### Approving from Studio

`approve --confirm --owner-host studio --expect <review_id> [--project <root>]` is `approve --confirm` for Loomwright Studio, which has no terminal. The code is `config-integrity.d/owner.sh`. All three flags are required together; there is no dry run of it (`review` is that). `capabilities.json` publishes it as the action `config-approve`, marked `owner_tap_only`.

**Two tests, both needed.** Neither stands in for the other.

1. **Who calls.** The host's session variable is unset; no process above this one is a Claude session (the CLI, the CLI run by `node`, the SDK's copy, the desktop app); and the direct parent is the Studio service that `launchd` itself runs (`com.loomwright.studio.kernel`). Direct parent, not any ancestor: a git hook or build step below the service may run a repo's own code. A process a session detached from itself has `launchd` as its parent, so it is refused too. Anything that cannot be read refuses. A Studio kernel started by hand, and any system without `launchd`, are refused.
2. **What was seen.** The `review_id` recomputed from the very state it is about to write must equal `--expect`. A file that moved after the review, or while it is being copied, approves nothing.

**What it records** is what `approve` records, minus what `review` does not cover: this project's auto memory keeps its recorded part. The CLI version and a marketplace's `manifest_sha256` are recorded though the fingerprint leaves them out; no check compares them. An item with `cannot_approve` stays unapproved and is named in the answer.

It prints ONE `CONFIG_INTEGRITY_APPROVE` v1 document as one line on stdout. Exit 0 = `approved` or `unchanged`; 1 = `refused`, nothing written; 2 = a usage error (one stderr line, no document).

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1`; new keys are additive |
| `status` | string | `approved` (the file was written) \| `unchanged` (everything was approved already) \| `refused` |
| `why` | string \| null | On `refused` only: `in_session`, `claude_ancestor`, `not_studio`, `caller_unreadable` (the first test); `review_moved` (the second: review again and show it); `file_moved` (a file changed while it was copied); `busy` (another approve or a revoke held the lock for 60 s); `source_unreadable`, `approved_file_unreadable`, `cli_unreadable`, `no_repo_key`, `tool_unavailable`, `lock_unavailable`, `write_failed`, `failed` |
| `review_id` | string | The `--expect` value |
| `repo_key` | string \| null | The key under `repos`; `null` when none resolved or it refused earlier |
| `approved_at` | string \| null | On `approved` only |
| `counts` | object \| null | `{new, changed, removed}` items recorded, the CLI version left out; `null` on `refused` |
| `cannot_approve` | array | `{name, why}` of each item left unapproved, `name` as `<kind>:<item name>` |

**Two at once.** Both forms of `approve`, and `revoke`, hold one kernel lock (`.approved-config.lock` beside the approved file) from before they read the file until they have replaced it, so neither loses the other's part. A killed holder leaves no lock behind.

**Honest limit.** This stops a run, a lane or a session from approving its own changes. It does not stop a hostile program running as the owner: such a program could imitate the call (take over the Studio service or its `launchd` job) or write the approved file itself. And it proves which process called, never that the owner pressed: Studio must refuse a request that came from a session.

### Turning the approval off again

`revoke [--confirm]` in the owner's own terminal, or `revoke --confirm --owner-host studio` from Loomwright Studio, takes an approval back. The code is `config-integrity.d/owner.sh`. `capabilities.json` publishes it as the action `config-revoke`, marked `owner_tap_only`. Without `--confirm` (terminal only) it says what it would do and changes nothing.

**What it does.** It moves the approved file aside, to `approved-config.revoked-<UTC time>.json` in the same folder. The next `check` answers `absent`, so an unattended run starts as it did before the first approval; the CLI floor and the hooks check still apply. There is one approved file, so this turns the check off for **every** project, and `--project` is a usage error. Nothing is deleted: the old file and the approved text copies in `config-integrity.d/` stay. A `review` after it lists the whole setup as new, because it has no approval to compare with. There is no `restore` command.

**Who may call it.** The same callers as `approve`, by the same tests: the owner's own terminal, or the Studio service itself with no Claude session above the call. A session, a lane, a script or a git hook is refused. There is no `--expect`: it approves nothing, so there is nothing reviewed to be bound to.

**All or nothing.** The move is one rename under the lock that `approve` holds. Until it succeeds the approval is in force, and a refusal leaves every file as it was. An older revoked file is never written over. A symlink, a folder or a file that is not an approval in the approved file's place is refused and left alone. A `check` that is running at that moment answers `absent`.

It prints ONE `CONFIG_INTEGRITY_REVOKE` v1 document as one line on stdout, in both forms; words for a person go to stderr. Exit 0 = `revoked`, `nothing_to_revoke` or `would_revoke`; 1 = `refused`; 2 = a usage error (one stderr line, no document).

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1`; new keys are additive |
| `status` | string | `revoked` \| `nothing_to_revoke` (there was no approved file) \| `would_revoke` (no `--confirm`) \| `refused` |
| `why` | string \| null | On `refused` only: `in_session`, `claude_ancestor`, `not_studio`, `caller_unreadable`, `not_owner_terminal` (who called); `approved_file_not_regular` (a symlink or a folder in its place); `approved_file_unreadable` (not an approval, or it cannot be read); `busy` (the lock was held for 60 s); `lock_unavailable`, `tool_unavailable`, `move_failed`, `failed` |
| `moved_to` | string \| null | On `revoked` only: the full path of the old file |
| `revoked_at` | string \| null | On `revoked` only, UTC ISO 8601 |
| `approved_at` | string \| null | When the approval was last written; `null` when there was none or it refused |
| `projects` | integer \| null | How many projects the approval names; `null` as for `approved_at` |

It does not say how many running lanes started under the approval: no run records that. A running lane is not stopped; its next config check answers `absent`.

**Honest limit.** The one of `approve`: a hostile program running as the owner could imitate the call or move the file itself, and the caller test proves which process called, never that the owner pressed.

### The hooks-live marker

`<git common dir>/loomwright/hooks-live/<session_id>` — the path rule is `run-root.sh` `lw_hooks_live_dir` (the one definition its writer and its reader share). SessionStart (`session-resume.sh`) writes it as its first write on every source; markers older than 7 days are pruned by the writer, never the caller's own. The check only reads it, whatever its age. It lives in the repo's git dir — in no worktree's file set and never under `.supervisor/` — in host mode too.

### The approved-state file

`~/.claude/loomwright/approved-config.json`, mode `0600` (written under `umask 077` to a temp file, then renamed), written ONLY by `approve --confirm`, from Loomwright Studio (§"Approving from Studio") or from the owner's own terminal (the terminal form is refused with `config_write_needs_owner_terminal` inside a Claude Code session — the host's session variable is set — or when stdin is not a TTY; the file is left byte-unchanged). `revoke` moves it aside: §"Turning the approval off again".

```json
{
  "schema_version": 1,
  "approved_at": "<UTC ISO 8601>",
  "cli": {"version": "<N.N.N>"},
  "plugins": {}, "marketplaces": {}, "mcp_servers": {}, "hooks": {},
  "repos": {"<repo-key>": {"plugins": {}, "marketplaces": {}, "mcp_servers": {}, "hooks": {}}},
  "instruction_baseline": {"<scope>": {"files": {}}},
  "approvals": {"<repo-key>": {"by": "owner", "via": "studio|terminal", "at": "<UTC ISO 8601>", "review_id": "<64 hex>|null"}}
}
```

| Key | Type | Meaning |
|---|---|---|
| `schema_version` | integer | `1`; any other value reads `malformed` (status `unreadable`) |
| `approved_at` | string | When `approve --confirm` last wrote the file |
| `approvals` | object | Per repo key (`none` when there is no key), the last approval: by whom, by which path, when, and the `review_id` it was bound to (`null` for the terminal form). A record, never compared and no proof. A file written before this key existed has none |
| `cli` | object | Optional. `{version}` — the CLI version when `approve` last ran. A record, never compared: a CLI update refuses nothing, and the floor always applies |
| `repos` | object | `repos.<repo-key>.<section>` objects for project-scoped items (a project or local settings scope, a project `.mcp.json`, `~/.claude.json` `projects[<root>]`); the key is `resolve-egress-config.sh`'s `REPO_SLUG`, so a lane clone shares its primary's key. A repo-scoped item is looked up in its repo section first, then the global one; `approve` replaces only this repo's sections and keeps every other repo key verbatim |
| `plugins` | object | `<name>` → `{version, source, install_path, content_hash}` (+ `installed_scope` for a store record, `own: true` for Loomwright's own root). Compared: `content_hash`, `version` |
| `marketplaces` | object | `<name>` → `{source, install_location, manifest_sha256}` (`manifest_sha256` `null` for a declared marketplace not fetched yet). Compared: `source` only: the host refreshes the manifest by itself and nothing in it runs, while an installed plugin is judged by its own `content_hash` |
| `mcp_servers` | object | `<name>` → `{source, transport, command, args, url, headers_helper, env_keys, header_keys, command_file_sha256, identity_sha256}` (+ `plugin` for a plugin's server, + `script_file_sha256` when an interpreter command — a shell, `python`, `node`, `ruby` or `perl`, a versioned name such as `python3.12`, `bun`, `deno` or `uv` — names an absolute script argument, + `files` `[{path, sha256}]` of every other absolute path among an interpreter command's arguments, a `--flag=<path>` value included, that names a regular file: `path` is the word as configured, only the first 6 paths are read, and the key is left out when there is none). A data file named there is hashed too, so it reads `changed` once the server writes it. A relative script path, a script URL and a script run by any other command (`tsx`, `java`, `env node`) are not hashed. `env_keys` / `header_keys` are key NAMES; this item never records a value (the approved copy of a project `.mcp.json` is the whole file, values included: §"The instruction baseline"). The plugin-root and project-dir variables and `${HOME}` are expanded in the hashed paths. Compared: `transport`, `command`, `args`, `url`, `headers_helper`, `command_file_sha256`, `script_file_sha256`, `files` |
| `hooks` | object | `<name>` → `{source, event, matcher, type, command_sha256, script[, files]}`: `command_sha256` the SHA-256 of the raw `command` string bytes (shell form), or of the compact JSON array `[command, args…]` (exec form, `args` set), or for a non-command handler of its compact JSON with keys sorted and `timeout` left out; `script` `{path, sha256}` of the file the command runs (the command word, or an interpreter's script operand — its first word that is no option and no option's value, so never a flag's value), or `null`; `files` `[{path, sha256}]` of the other files it runs that name a regular file — a later piped or chained command's command word or interpreter operand, and any other word (or `--x=<value>` value) ending in a script extension — left out when there is none. A data or output path (`tee -a $HOME/hook.log`, `--log-file /x/run.log`, a redirection target) is never hashed, so a hook writing its own log stays `match`; a data file the hook only reads is not hashed either. `$CLAUDE_PROJECT_DIR`, `$HOME` and `~/` are expanded. Compared: `command_sha256`, `script`, `files` |
| `instruction_baseline` | object | `<scope>` → `{files: {<path>: <sha256>}}` (+ `install_path` for a plugin scope, + `links` naming the symlinks): §"The instruction baseline". A separate top-level key, not a fifth leg section: it has no copy under `repos`, and `approve` replaces the scopes this run loads whole and keeps every other one |

Each of the four leg sections exists globally and under `repos.<repo-key>`; its keys are the item names of the script header §ITEM KINDS. `approve` replaces this repo's section of each leg whole, so a project-scoped item no longer loaded is `removed` from it. It MERGES each global section: this project's global items are written over it and any other global item is `kept` (its plan line says so), since another project may load it — a plugin enabled in the user settings and disabled in one project's settings is approved from either. The one exception is a recorded own root (`own: true`) that is not loaded here: it is `removed`, since its `missing` would refuse every run here. To drop a global item no project loads any more, delete its key by hand; until then `check` names it in one `missing` advisory line. A leg section that is not an object of objects reads `malformed`.

No file ⇒ `absent` (proceed with one advisory line). An unparseable file, a wrong type or an unknown `schema_version` ⇒ `unreadable` — never `absent`. `approve` keeps every key it does not know.

### The `config_integrity_check` session-log event

Every gate call (every `check` without `--report`) appends ONE line to `<root>/.supervisor/logs/<session_id>.jsonl`, and only when `<root>/.supervisor/logs/` already exists (it never creates `.supervisor/`):

```json
{"event": "config_integrity_check", "ts": "<UTC ISO 8601>", "schema_version": 1, "status": "<status>",
 "legs": {"cli": {"floor": "<N.N.N>|null", "actual": "<N.N.N>|null", "status": "<leg status>"}, "hooks_loaded": {"status": "<leg status>"},
          "plugins": {"status": "<leg status>"}, "marketplaces": {"status": "<leg status>"},
          "mcp_servers": {"status": "<leg status>"}, "hooks": {"status": "<leg status>"},
          "instructions": {"status": "<leg status>", "via_git": 0}},
 "hosts": {},
 "items": [{"kind": "<kind>", "name": "<name>", "why": "<token>"}],
 "approved_file": "<state>", "counts": {"items": 0, "repo_requested": 0}}
```

The `repo_requested` lines themselves are not logged — only their count.
