## SETUP_STATUS_JSON

The machine-readable `/setup` status: `scripts/setup-status.sh --json [--root <dir>] [--network]` prints one line of JSON with a row per module in the `/setup` Pattern 2 registry (`skills/setup/SKILL.md`), in registry order. A host app reads it instead of calling each `setup-*.sh` status path on its own. The module list is read from the registry, never restated by the script; a registry module the script has no check for still gets a row, as `unknown`. `scripts/test-setup-status.sh` covers each state per module, registry drift, planted-secret redaction and read-only behaviour.

> **Not a hook-validated result block.** This is a script's stdout. No hook validates it, and nothing here is an agent result block.

**Fail-SAFE.** The script always exits 0 and always prints valid JSON, a usage error and a missing `jq` included (the error object below). The one non-JSON output is `-h`/`--help`, which prints the script's header as plain text (exit 0). Offline it writes nothing in the project or under `~/.claude`; with `--network` the reused base-branch resolver's `git remote set-head origin -a` may record `refs/remotes/origin/HEAD` (and its reflog entry) in the project's `.git`, and nothing else. A `--root` inside a git work tree reports on that work tree's top-level; a `--root` at or inside a work tree's `.git` reports on the work tree that owns that `.git`, and a git dir no work tree owns (bare, a linked worktree's admin dir) is refused with the error object. With `HOME` unset or empty the user-scope config cannot be located, so every row is `unknown` with `inputs: ["HOME"]`, never guessed. The `providers` row is derived from `setup-routing.sh status`'s `resolved seats` lines (the routing resolver's own per-seat answer), read in every case — no `config.json`, no `routing` key, the `.voter_provider` alias, any `.routing` — never from the shape of `.routing`. In order: no resolved-seat line readable is `unknown`; an `UNPARSEABLE` config is `partial`; at least one seat resolving to a provider other than `claude` (any source) is `done`; else a seat with a non-empty `reason=` makes it `partial` with the first such reason token (`config_unparseable`, `routing_default_not_claude`, `provider_not_granted`, `unknown_seat`, …); else `missing` (Claude everywhere). An observability endpoint on a loopback or any-address host (`localhost` in any case, `127.*`, `[::1]`, `0.0.0.0`, `[::]`) is local, so the local stack is checked. The endpoint counts only as a JSON string, trimmed; its host is parsed (scheme optional, `user@`, path and port dropped). Telemetry on (not console) with no usable endpoint — absent, non-string, empty or whitespace-only, or an empty or malformed host (`http://`) — is `partial`, never `done`. A local host without the copied stack (`docker-compose.yml` and `.env`) is `partial`; only a non-local host is `done` as an external endpoint.

**Offline by default.** Without `--network`, `gh` resolves to a failing stub and every git remote transport is refused, so a check that would have needed the network reads `unknown` and says so.

**Versioning.** The document carries `schema_version: 1`. A new key is additive and keeps the version; a breaking change bumps it (`schema-versioning.md`, the `setup-status-json` entry). A client must ignore keys it does not know.

### Keys

| Key | Type | Meaning |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `generated_at` | string | UTC ISO 8601 (`YYYY-MM-DDTHH:MM:SSZ`) |
| `network` | boolean | `true` iff `--network` was given |
| `modules` | array | One row per registry module, in registry order, each module exactly once |

Each `modules[]` row:

| Key | Type | Meaning |
|---|---|---|
| `module` | string | The registry module name (e.g. `base-branch`, `mysql-mcp`) |
| `state` | `"done"` \| `"missing"` \| `"partial"` \| `"unknown"` | `missing` means the optional module is not set up, not that something is broken; `unknown` means the check could not decide |
| `detail` | string | A short reason, at most 160 characters |
| `fix` | string \| null | The command that moves the module on (e.g. `/setup base-branch set <branch>`); `null` exactly when `state` is `done` |
| `fix_kind` | `"runnable"` \| `"manual_input"` \| null | `manual_input` when the owner must supply something (a webhook URL, `DB_*` env, a branch name, a destination repo, a decision to replace); `null` exactly when `fix` is |
| `inputs` | array of strings | The NAMES of what the owner must supply, never a value; `[]` when nothing |

**Secrets never leave.** A webhook URL, the telemetry destination repo, any `DB_*` value and the OTLP endpoint/headers are reported as set or unset only. Each check builds its `detail` from fixed text, and as a second fence every known credential value (webhook URL, telemetry destination, `DB_PASS`, the OTLP endpoint/headers) is scrubbed out of every row's `detail` (replaced by `[redacted]`). `DB_HOST`, `DB_USER` and `DB_NAME` are identifiers: the first fence keeps them out, and they are not scrubbed, so `DB_NAME=main` cannot redact a base branch named `main`. The other row fields are fixed text and are never scrubbed.

### Examples

A row (abridged document):

```json
{"schema_version":1,"generated_at":"2026-12-03T10:00:00Z","network":false,"modules":[{"module":"webhook","state":"missing","detail":"not set","fix":"/setup webhook","fix_kind":"manual_input","inputs":["webhook_url"]}]}
```

The error object (usage error, missing `jq`, unreadable registry), on its own:

```json
{"schema_version":1,"error":"jq not found — setup-status.sh --json needs jq"}
```

Control characters in the message (from `--root` or an unknown argument) are replaced by spaces, so the error object is always valid JSON.
