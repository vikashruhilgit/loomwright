## CONFIG_INTEGRITY_CHECK (run-start config check, the approved-state file and `config_integrity_check`)

The result `scripts/config-integrity.sh check` prints: the ONE run-start config check that the Supervisor INIT and every `/automate` PICK call before an unattended run starts, and that the SessionStart hook runs as an advisory. Part 08a judges two legs — the Claude Code CLI against the floor in `docs/cli-floor.json` (and the owner-approved version), and whether Loomwright's hooks loaded in this session. The script's header is the code-level authority for the surface table, the item kinds, the statuses, their precedence and the park reasons; this file is the contract for the keys. It also defines the approved-state file and the `config_integrity_check` session-log event.

> **Not a hook-validated result block.** A script's stdout. No hook validates it; the two drivers parse it fail-CLOSED (an empty or unrecognised answer reads `unreadable`).

**Fail-CLOSED decision, fail-SAFE log.** Exit 0 = `match` | `absent`; exit 1 = a refusing status; exit 2 = a usage error (one stderr line). Anything the decision needs that cannot be read is `unreadable`, never `match` or `absent`. The session-log append is separate from the decision and never changes it.

**No content.** The output, the log line and every park message carry kinds, names, versions, reason tokens and counts only — never the raw `claude --version` line, and never a value from a repo-relative file.

**Versioning.** `schema_version: 1`. A new key, item kind or leg is additive and keeps the version (`schema-versioning.md`); parts 08b and 08c add legs and item kinds this way. A client must ignore keys it does not know.

### Calls

```
config-integrity.sh check   [--project <root>] [--session-id <id>] [--json] [--report]
config-integrity.sh approve [--project <root>] [--confirm]
```

`--json` prints the document below as one compact line; without it `check` prints text lines (`CONFIG_INTEGRITY_CHECK v1 status=<status>`, one line per leg, `item:` / `advisory:` lines, the `REPO_REQUESTED_*` lines). `--report` is the SessionStart form: it appends nothing and writes nothing (it can never create `.supervisor/`); without `--json` it prints the `message` line on a refusing status and nothing otherwise. `--project` defaults to the cwd's run root (`run-root.sh`).

### The document

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `status` | string | `unreadable` \| `cli_below_min` \| `hooks_not_loaded` \| `drift` \| `absent` \| `match` — the worst finding wins, in that order (precedence and meaning: the script header §STATUSES) |
| `legs.cli` | object | `{floor, actual, status}`: `floor` the `min_cli` read from `docs/cli-floor.json`, `actual` the first `N.N.N` token of `claude --version` (a `<v> (Claude Code)` suffix is parsed); either `null` when unreadable. `status` `ok` \| `below_min` \| `drift` \| `unreadable` \| `not_checked`. The floor compare is inclusive and runs whether or not an approved file exists |
| `legs.hooks_loaded` | object | `{status}`: `ok` \| `not_loaded` \| `unreadable` \| `not_checked`. `not_loaded` when the host's bare-mode variable is set (a `--bare` session; its name is in the script header) or no hooks-live marker exists for the session after one 1 s re-read |
| `items` | array | `{kind, name, why}` per finding, worst status first, so `items[0]` names the cause of `status`. Kinds and reason tokens: the script header §ITEM KINDS. `[]` on `match` / `absent` |
| `advisory` | array of strings | Human lines: the `message` on a refusing status, plus one line naming `config-integrity.sh approve` when no approved file exists |
| `repo_requested` | array of strings | `REPO_REQUESTED_APPROVAL=<relpath>[#<keypath>]`, one per repo-relative file (or key path) under `.supervisor/` / `.agent/` that names an approval. Informational only: it never changes `status` (a repo can request, never grant). Names only — an unprintable path or key prints a placeholder |
| `approved_file` | string | `present` \| `absent` \| `malformed` \| `unreadable` \| `unset` (no `HOME`) \| `not_checked` |
| `message` | string \| null | One line naming the first item and the fix (update Claude Code, start with the plugin and without `--bare`, or run `config-integrity.sh approve` in the owner's terminal); `null` on `match` / `absent` |

When `jq` is missing the script prints a fixed `unreadable` document (`items: [{kind: "tool", name: "jq", why: "missing"}]`, every leg `not_checked`, `hosts: {}`) without jq and exits 1.

### The plugin content hash

Every `plugin` item records `content_hash`: a SHA-256 over the plugin root's file tree, so one changed byte anywhere under the root (a hook script, a bundled `hooks/hooks.json` or `.mcp.json`, any nested file) is `changed`. The basis, computed by `config-integrity.d/plugins.sh` `ci_content_hash`:

1. Under the root, list every **regular file** and every **symlink**, leaving out every entry named `.git` (a directory or a file, at any depth) and everything under it. Symlinks are never followed, so a link to a directory adds one line and nothing under its target. Other entry types (fifos, sockets, devices) add nothing.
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
{ find . -name .git -prune -o -type f -exec shasum -a 256 {} + | sed 's#  \./#  #'
  printf '%s  %s\n' "$(printf '%s' "$(readlink link)" | shasum -a 256 | cut -d' ' -f1)" link
} | LC_ALL=C sort | shasum -a 256 | cut -d' ' -f1
```

`test-config-integrity.sh` asserts that `ci_content_hash` and this recomputation both equal the hash above.

### The hooks-live marker

`<git common dir>/loomwright/hooks-live/<session_id>` — the path rule is `run-root.sh` `lw_hooks_live_dir` (the one definition its writer and its reader share). SessionStart (`session-resume.sh`) writes it as its first write on every source; markers older than 7 days are pruned by the writer, never the caller's own. The check only reads it, whatever its age. It lives in the repo's git dir — in no worktree's file set and never under `.supervisor/` — in host mode too.

### The approved-state file

`~/.claude/loomwright/approved-config.json`, mode `0600` (written under `umask 077` to a temp file, then renamed), written ONLY by `approve --confirm` from the owner's own terminal (refused with `config_write_needs_owner_terminal` inside a Claude Code session — the host's session variable is set — or when stdin is not a TTY; the file is left byte-unchanged).

```json
{
  "schema_version": 1,
  "approved_at": "<UTC ISO 8601>",
  "cli": {"version": "<N.N.N>"},
  "repos": {}
}
```

| Key | Type | Meaning |
|---|---|---|
| `schema_version` | integer | `1`; any other value reads `malformed` (status `unreadable`) |
| `approved_at` | string | When `approve --confirm` last wrote the file |
| `cli` | object | Optional. `{version}` — the approved CLI version; when present, a running version that differs is `drift` `{kind: cli, name: version, why: changed}`. Absent ⇒ no CLI pin (the floor still applies) |
| `repos` | object | `repos.<repo-key>` sections for project-scoped items; the key is `resolve-egress-config.sh`'s `REPO_SLUG`, so a lane clone shares its primary's key. Part 08a records none and keeps every section verbatim |

No file ⇒ `absent` (proceed with one advisory line). An unparseable file, a wrong type or an unknown `schema_version` ⇒ `unreadable` — never `absent`. `approve` keeps every key it does not know.

### The `config_integrity_check` session-log event

Every gate call (every `check` without `--report`) appends ONE line to `<root>/.supervisor/logs/<session_id>.jsonl`, and only when `<root>/.supervisor/logs/` already exists (it never creates `.supervisor/`):

```json
{"event": "config_integrity_check", "ts": "<UTC ISO 8601>", "schema_version": 1, "status": "<status>",
 "legs": {"cli": {"floor": "<N.N.N>|null", "actual": "<N.N.N>|null", "status": "<leg status>"}, "hooks_loaded": {"status": "<leg status>"}},
 "items": [{"kind": "<kind>", "name": "<name>", "why": "<token>"}],
 "approved_file": "<state>", "counts": {"items": 0, "repo_requested": 0}}
```

The `repo_requested` lines themselves are not logged — only their count.
