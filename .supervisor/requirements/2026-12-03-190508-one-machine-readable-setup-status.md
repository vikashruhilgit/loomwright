# One machine-readable /setup status (`setup-status.sh --json`)

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1152

> **Origin (2026-12-03).** Item 4 of the Loomwright Studio host-contract proposal (Studio's action area reads one status object instead of calling each `setup-*.sh` itself). Prior art: closed PR #1078 (branch `claude/setup-status-json-031d43`, head b7079eb), which ended `/review-pr` ESCALATED with one HIGH open. Its escalation comment lists what held and what did not; use it as evidence, not as the spec.

**As a** host app (Loomwright Studio) showing the owner which optional Loomwright capabilities are set up,
**I want** one read-only command that prints a row per `/setup` module with its state, a short reason, the fix and the names of what the owner must supply,
**so that** the host shows a true status and never tells the owner a module is done when it is not.

### Acceptance Criteria

**Happy path**
- [ ] Given any project, when `setup-status.sh --json` runs, then it prints ONE JSON object `{schema_version, generated_at, network, modules: [{module, state, detail, fix, fix_kind, inputs}]}` with one row per module of the `/setup` Pattern 2 registry, in registry order — the module list is read from the registry at run time, never restated.
- [ ] Given a module, then `state` is one of `done | missing | partial | unknown`; `fix` and `fix_kind` are null exactly when `state` is `done`; `inputs` lists NAMES only, never values.
- [ ] Given each module, then its row is derived from that module's own authoritative read-only resolver or status path (e.g. providers from `resolve-routing.sh`'s per-seat resolution in every case, base branch from the base-branch resolver), not from re-parsing its config.

**Never a guessed done**
- [ ] Given providers, then `done` only when at least one seat resolves to a non-Claude provider (any source, including the `voter_provider` alias); seats that resolve to Claude with a reason (not granted, write not granted, CLI unavailable, unknown seat, refused config) ⇒ `partial` with that reason token; no seat routed and no reason ⇒ `missing`; resolver output unreadable ⇒ `unknown`.
- [ ] Given observability with telemetry on and not console mode, when the OTLP endpoint is checked, then ONE anchored URL-shape validation runs first (string type, trimmed, optional scheme, optional userinfo, a bracketed IPv6 or DNS-label host, optional numeric port, optional path); any value it rejects — empty, whitespace, `http://`, `http:localhost:4318`, `https:/localhost:4318`, `http://%`, `http://:::`, `localhost:4318:9`, `http://.`, non-string — is `partial`, never `done`.
- [ ] Given a well-formed endpoint, then a loopback/any-address host (`localhost` any case, `127.*`, `0`, a decimal IPv4 integer for 127.x, `[::1]`, `[::ffff:127.*]`, `0.0.0.0`, `[::]`) is LOCAL and goes to the local-stack check (stack copy `docker-compose.yml` + `.env` present, containers healthy); only a non-local host is `done — external endpoint`.

**Robustness and secrecy**
- [ ] Given any argument or environment, then the script exits 0 and prints valid JSON (strict UTF-8, control and high bytes mapped), except `-h/--help`, which is documented as the one plain-text exit.
- [ ] Given `HOME` unset or empty, then every row is `unknown` with `inputs: ["HOME"]`.
- [ ] Given `--root` at a subdirectory or inside the repo's `.git`, then it resolves to the work tree's top level; a git dir no work tree owns is refused through the error object.
- [ ] Given credentials in the environment or user-scope config (webhook URL, telemetry destination, `DB_PASS`, OTLP endpoint/headers), then no value appears in any field; a second scrub covers credentials only (not identifiers such as `DB_NAME`), runs before the 160-char `detail` cap, longest first.
- [ ] Given offline mode (default), then nothing is written in the project or under the user's config dir; given `--network`, the only possible write is the base-branch resolver recording `refs/remotes/origin/HEAD`, and the header, schema doc and changelog say exactly that.

**Docs**
- [ ] The output schema has its own result-schema doc and index entry, and `docs/command-parts/setup/dashboard.md` either matches the script's rules in the same change or points to the script as the source (house rule: a restated list is updated with its authority).

### Non-goals
- Registering this report in `capabilities.json`'s `reports[]` (separate story, after the registry exists). This story still regenerates `capabilities.json`, because its `result_schemas` list picks up the new schema.
- Changing any module's own setup flow or its write behaviour.

### Owner decisions
- 2026-12-03: setup-status ships first and may run in parallel with the capability-contract stories (owner answer, /product-owner session).

### Priority: MVP
**Rationale:** independent of the registry, directly usable by the host, and the prior attempt showed the hard part is "never a guessed done".

### Assumptions
- Every module has, or can call, a read-only status path; where the dashboard prose is the only source today, the script ports it and the prose then points at the script.

### Dependencies
- Depends on: none
- Blocks: the setup-status report entry story

### Risks
- Endpoint and routing edge cases keep surfacing (they did for three review rounds); mitigated by the single anchored validation and resolver-derived rows above.

## Validation (must pass before merge)
1. **Static — tests:** `bash loomwright/scripts/test-setup-status.sh` passes, with one case per AC above, each shown to fail on the pre-change script (or on a mutant where the script is new); `bash scripts/ci-local.sh --affected` is green, including the vendor-coupling, token-budget, doc-currency and pipefail-grep gates.
2. **Static — portability:** the script runs under macOS `/bin/bash` 3.2 and Linux bash, offline run leaves `git status --porcelain --ignored` unchanged.

## Depends on
none

## Touches
loomwright/scripts/setup-status.sh
loomwright/scripts/test-setup-status.sh
loomwright/docs/result-schemas/setup-status-json.md
loomwright/docs/RESULT_SCHEMAS.md
loomwright/docs/schema-versioning.md
loomwright/capabilities.json
loomwright/docs/command-parts/setup/dashboard.md
loomwright/docs/vendor-coupling-manifest.json
changelog.d/setup-status-json.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-11T19:00:13Z
- **Brief:** .supervisor/jobs/done/2026-12-10-setup-status-json.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1152
