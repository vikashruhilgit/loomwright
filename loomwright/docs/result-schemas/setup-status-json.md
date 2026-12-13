## SETUP_STATUS_JSON

The machine-readable `/setup` status: `scripts/setup-status.sh --json [--root <dir>] [--network]` prints one JSON object with a row for each module of the `/setup` Pattern 2 registry (`skills/setup/SKILL.md`). A host app reads it instead of calling each `setup-*.sh` itself or re-deriving the dashboard prose. The script is the source of every row's rules; this page documents the output contract, and the no-arg dashboard (`docs/command-parts/setup/dashboard.md`) renders the same rows.

> **Not a hook-validated result block.** This is a script's stdout. No hook validates it, and nothing here is an agent result block.

**Fail-SAFE.** The script always exits 0 and always prints one JSON object on one line: the status object below or the error object. The one exception is `-h` / `--help`, which prints the script's header as plain text (still exit 0).

**Versioning.** The object carries `schema_version: 1`. A new key is additive and keeps the version; a breaking change bumps it (`schema-versioning.md`, the `setup-status-json` entry). A client must ignore keys it does not know, and must not assume a fixed module list: the rows follow the registry, so a module added there appears here, as `unknown` until the script has a check for it.

### Status object

| Key | Type | Meaning |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `generated_at` | string | UTC time of the run, `YYYY-MM-DDTHH:MM:SSZ` |
| `network` | boolean | `true` when the run had `--network`, `false` offline (the default) |
| `modules` | array | One row per Pattern 2 registry module, in registry order. The list is read from the registry at run time, never restated in the script |

Each row:

| Key | Type | Meaning and null rule |
|---|---|---|
| `module` | string | The registry module name |
| `state` | `"done"` \| `"missing"` \| `"partial"` \| `"unknown"` | `done`: set up. `missing`: the optional module is not set up. `partial`: part of it is set up, or it is set up but not usable. `unknown`: the check could not decide. A row is `done` only when the module's own check proved it, never as a guess |
| `detail` | string | A short human-readable reason, at most 160 characters. Scrubbed of every known credential before the cap (see Secrets). Not a contract: a host shows it and never parses it |
| `fix` | string \| null | The next step that moves the module on: usually a slash command (`/setup observability init`, `/telemetry enable`), sometimes a shell command (`bd init`, `setup-status.sh --json --network`) or an instruction (`re-run with HOME set`). It may hold a placeholder the owner fills (`/setup base-branch set <branch>`). `null` exactly when `state` is `done` |
| `fix_kind` | `"runnable"` \| `"manual_input"` \| null | The closed set. `runnable`: `fix` needs nothing from the owner. `manual_input`: the owner must supply something first — a webhook URL, `DB_*` env, a branch name, a destination repo, a decision to replace. `null` exactly when `state` is `done` |
| `inputs` | array of strings | The NAMES of what the owner must supply (`webhook_url`, `DB_PASS`, `branch`, …), never a value. `[]` when nothing |

### Error object

`{"schema_version":1,"error":"<message>"}` — printed instead of the status object, with no `modules` key, when `jq` is missing, an argument is unknown, `--root` is not a directory, cannot be entered, or is a git dir no work tree owns, or the run fails before it can print a status. The message is printable ASCII: control bytes become spaces and bytes `0x80` and above become `?`, so the object is strict UTF-8 whatever the arguments held. A client tells the two objects apart by the `error` key.

### `--root`

The project to report on. Default: the git top level of the current directory, else the current directory. A directory inside a work tree reports as that work tree's top level; a directory at or inside a work tree's `.git` reports as the work tree owning that `.git`; a git dir no work tree owns (bare, a linked worktree's admin dir) is refused through the error object.

### Offline and `--network` — what the run may write

Offline (the default), before any helper runs, a temp-dir `gh` stub that exits non-zero goes first on `PATH`, and `GIT_ALLOW_PROTOCOL` is exported naming no real transport, so the base-branch resolver's `git remote set-head origin -a` fails before it connects and `gh` finds nothing. A row only those steps could have decided reads `unknown` with the fix `setup-status.sh --json --network`: base-branch (no config, no origin/HEAD, a remote present) and memory (allowlist request entries the memory helper could not check without `gh`).

Writes: offline, nothing in the project and nothing under the user's config dir. With `--network` the ONLY possible write is the base-branch resolver recording `refs/remotes/origin/HEAD` in the project's git dir (git also writes that ref's reflog entry, creating the directories holding the two when they do not exist yet). One temp dir under `$TMPDIR` (the `gh` stub, captured output) is removed on exit.

### Where each row comes from

Every row comes from the module's own read-only check, called and never modified. The table names the source and the `fix_kind` / `inputs` a row can carry; the exact conditions and `detail` text live in the script.

| Module | Source | `manual_input` rows and their `inputs` |
|---|---|---|
| `observability` | the user-scope settings env block, then the OTLP endpoint check below, then the local stack | none — every non-`done` row is `runnable` |
| `telemetry` | `resolve-egress-config.sh` | consent granted with no destination repo, or no consent recorded: `telemetry_repo` |
| `notifications` | always on (built-in hooks) | none — always `done` |
| `webhook` | `resolve-egress-config.sh`'s resolved `WEBHOOK_URL` only (it sanitises the env override and the user scope); the `LOOMWRIGHT_WEBHOOK_URL` env var only picks the `source:` label | not set: `webhook_url` |
| `beads` | `bd` on `PATH` and the project's `.beads/` | none |
| `mysql-mcp` | `DB_HOST`, `DB_USER`, `DB_PASS`, `DB_NAME` set or not (names only); the pinned server version from this checkout's `mysql-mcp/.mcp.json` when readable | any unset: the unset names |
| `memory` | `setup-memory.sh check` | findings ledger withheld, a `partial` verdict, or an unparseable `.gitignore`: `[]` |
| `rules` | `seed-rules.sh check` | none |
| `statusline` | `setup-statusline.sh check` | another status line is configured: `replace_confirmation` |
| `base-branch` | `setup-base-branch.sh status` (the base-branch resolver) | the configured branch is refused, or nothing resolves it: `branch` |
| `providers` | `resolve-routing.sh seat <id>` for every id `seats` and `write-seats` list | a seat stays on Claude with a reason: `provider_grant` (`provider_not_granted`), `provider_write_grant` (`write_not_granted`), `provider_cli` (`provider_unavailable…`), else `seat_routing` |
| `automate` | `automation-profile.sh get` (the user-scope per-repo `/automate` profile, never a repo file), then `automation-profile.sh warn` (whether `merge: auto` meets a base with no enforceable protection and no required checks in effect; the protection is read only with `--network`, else the row is `unknown`) | a malformed store, an invalid value, or that `merge: auto` warning: `[]` |
| any other registry module | no check yet | none — `unknown`, fix `/setup <module>` |

With `HOME` unset or empty every row is `unknown`, fix `re-run with HOME set`, `fix_kind: "manual_input"`, `inputs: ["HOME"]`.

**Providers, in this order:** `unknown` when `resolve-routing.sh` lists no seats; else `done` when at least one seat resolves to a non-Claude provider (any source, the `voter_provider` alias included); else `unknown` when any seat's answer is unreadable (no `SEAT=` line naming that seat, or no `PROVIDER=` or `REASON=` line); else `partial` with the first non-empty `REASON` token, seats read in `seats` then `write-seats` order (a token outside `[a-z_]` reads `unrecognised_reason`); else `missing` (Claude everywhere). The script never reads `.routing` from `config.json` itself.

**Observability endpoint.** With telemetry on and not console mode, ONE anchored URL-shape check runs first: a string, trimmed, optional `http(s)://` scheme, optional userinfo, a bracketed IPv6 or DNS-label host, optional numeric port (at most 65535), optional path / query / fragment, and no whitespace or control byte anywhere. The host is then PARSED the way a WHATWG URL parser reads it, never matched by spelling: a bracketed host must be an IPv6 address (8 groups of 1-4 hex digits, fewer only with exactly one `::`, an optional trailing dotted IPv4), and a host whose last label is numeric (decimal, `0x` hex, leading-`0` octal) must be an IPv4 address (at most 4 parts, each in range) — so `[:1]`, `[1:2]` or `999.999.999.999` is rejected too. A value it rejects is `partial`, never `done`. Then a loopback or any-address host, decided on the parsed address (`localhost` and `*.localhost` in any case; IPv4 127/8 or `0.0.0.0` in any spelling — `127.1`, `0177.0.0.1`, `0x7f000001`, `2130706433`; IPv6 `::1`, `::`, `::ffff:127.0.0.0/104`, `::127.0.0.0/104`) is LOCAL and goes to the local-stack check; any other host is `done` with an external endpoint. Local stack: the stack copy (`docker-compose.yml` and `.env`) missing ⇒ `partial`; `docker` absent, failing, past its bound (`LOOMWRIGHT_SETUP_STATUS_DOCKER_TIMEOUT` seconds, default 5), or its health output unreadable ⇒ `unknown`; any container `starting` ⇒ `partial` (booting); every container `healthy` ⇒ `done` (the collector's healthcheck is liveness-only, and the detail says so); otherwise, no containers or any down or unhealthy ⇒ `partial`.

### Secrets

No credential value appears in any field. Each `detail` is built from fixed text (a helper's value line is never echoed). As a second fence, every known credential value — the webhook URL (env, user scope, repo-requested) and its sha256, the telemetry destination repo, `DB_PASS`, the OTLP endpoint and headers (settings env block and process env) — is replaced by `[redacted]` in every `detail`, longest first, BEFORE the 160-character cap. Identifiers (`DB_HOST`, `DB_USER`, `DB_NAME`) are not scrubbed: the first fence keeps them out, and scrubbing them would redact ordinary text.

### Examples

A run with a scratch `HOME` (rows abridged; the real output is one line):

```json
{"schema_version": 1, "generated_at": "2026-12-10T14:03:29Z", "network": false, "modules": [
  {"module": "observability", "state": "missing", "detail": "no user-scope settings file - OTel env block absent", "fix": "/setup observability init", "fix_kind": "runnable", "inputs": []},
  {"module": "telemetry", "state": "missing", "detail": "unset - no consent recorded for this repo", "fix": "/telemetry enable", "fix_kind": "manual_input", "inputs": ["telemetry_repo"]},
  {"module": "notifications", "state": "done", "detail": "active (built-in hooks)", "fix": null, "fix_kind": null, "inputs": []},
  {"module": "base-branch", "state": "done", "detail": "main (source: origin-head)", "fix": null, "fix_kind": null, "inputs": []},
  {"module": "providers", "state": "missing", "detail": "not routed (Claude everywhere)", "fix": "/setup providers apply", "fix_kind": "runnable", "inputs": []}]}
```

`HOME` unset (each row):

```json
{"module": "observability", "state": "unknown", "detail": "HOME is not set - user-scope config not located, not probed", "fix": "re-run with HOME set", "fix_kind": "manual_input", "inputs": ["HOME"]}
```

An unknown argument:

```json
{"schema_version":1,"error":"usage: unknown argument --bogus - setup-status.sh [--json] [--root <dir>] [--network]"}
```
