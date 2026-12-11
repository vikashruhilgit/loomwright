<!-- bump: minor -->
setup-status.sh --json prints one machine-readable /setup status, and the no-arg dashboard renders it
A host app no longer has to call each `setup-*.sh` and re-implement the dashboard prose. The new read-only
`loomwright/scripts/setup-status.sh --json [--root <dir>] [--network]` prints one JSON object, `schema_version: 1`,
with a row per module of the `/setup` Pattern 2 registry, read from the registry at run time and in its order:
`{module, state, detail, fix, fix_kind, inputs}`, where `state` is `done`, `missing`, `partial` or `unknown`, `fix`
and `fix_kind` are null exactly when the row is `done`, `fix_kind` is `runnable` or `manual_input`, and `inputs`
carries names, never values. Each row comes from the module's own read-only check: providers from
`resolve-routing.sh seat` for every listed seat (`done` only when a seat resolves to a non-Claude provider), base
branch from the base-branch resolver, memory, rules and status line from their helpers' `check`. The observability
row runs ONE anchored URL-shape check on the OTLP endpoint, then parses its host as an IPv6 or IPv4 address the
way a WHATWG URL parser does, before the local/external split, so a malformed or scheme-confused endpoint (`[1:2]`,
`999.999.999.999`) reads `partial`, never `done — external endpoint`, and loopback spellings such as `0`,
`0177.0.0.1`, `2130706433`, `[0::1]` and `[::ffff:127.0.0.1]` go to the local-stack check. The script always exits 0 with strict UTF-8
JSON (a usage error, a missing `jq` or an unusable `--root` prints `{"schema_version":1,"error":"…"}`), scrubs every
known credential value from `detail` before its 160-character cap, and is offline by default: a `gh` stub and a
`GIT_ALLOW_PROTOCOL` naming no real transport keep it from writing anything in the project or under the user's
config dir. With `--network` the ONLY possible write is the base-branch resolver recording
`refs/remotes/origin/HEAD` in the project's git dir (git also writes that ref's reflog entry, creating the
directories holding the two when they do not exist yet). The contract is `docs/result-schemas/setup-status-json.md`
(`SETUP_STATUS_JSON` in `RESULT_SCHEMAS.md` and `capabilities.json`). The `/setup` no-arg dashboard now runs
`setup-status.sh --json --network` once and renders its rows instead of restating each module's check, so the two
can no longer disagree. `test-setup-status.sh` pins each acceptance case and runs a mutant of the script for each.
