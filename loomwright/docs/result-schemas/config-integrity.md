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

When `jq` is missing the script prints a fixed `unreadable` document (`items: [{kind: "tool", name: "jq", why: "missing"}]`, both legs `not_checked`) without jq and exits 1.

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
