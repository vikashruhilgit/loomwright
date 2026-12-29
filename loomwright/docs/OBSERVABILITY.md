# Observability (Local Langfuse + OTel Collector)

How the plugin's optional observability module works: where the signals come from, where they go, what is pinned, and how to troubleshoot it. Configured via `/setup observability` (authority: the `setup` skill — `${CLAUDE_PLUGIN_ROOT}/skills/setup/SKILL.md`); this document is the reference companion.

> **Repo vs. runtime paths:** repo-relative paths like `loomwright/scripts/otel/...` below describe this repo's layout only. Anything executed at runtime resolves through `${CLAUDE_PLUGIN_ROOT}/...` (e.g. `${CLAUDE_PLUGIN_ROOT}/scripts/otel/docker-compose.yml`), and the running stack always operates on the **copy** at `~/.claude/loomwright/observability/` — never on the plugin install dir.

---

## Architecture

**The plugin emits NO spans itself.** The only telemetry emitter is **Claude Code's native OpenTelemetry support**, switched on by `CLAUDE_CODE_ENABLE_TELEMETRY=1` in the user-scope settings env block. The plugin's observability module configures *where those native signals go* — nothing more.

```
Claude Code CLI (native OTel, CLAUDE_CODE_ENABLE_TELEMETRY=1)
        │  OTLP http/protobuf → localhost:4318
        ▼
otel-collector (contrib, bundled)
        │  attributes/genai_token_rename processor:
        │    input_tokens            → gen_ai.usage.input_tokens
        │    output_tokens           → gen_ai.usage.output_tokens
        │    cache_read_tokens       → gen_ai.usage.cache_read.input_tokens
        │    cache_creation_tokens   → gen_ai.usage.cache_creation.input_tokens
        │  TRACES forwarded; metrics/logs terminated in a debug exporter
        ▼
Langfuse v3 (self-hosted) — /api/public/otel (Basic auth)
        └─ stores traces (web + worker + postgres + clickhouse + redis + minio)
```

- The collector receives OTLP over HTTP on `0.0.0.0:4318` and renames Claude-Code-style flat token-count span attributes to OTel GenAI semantic-convention names (the `attributes/genai_token_rename` processor in `scripts/otel/otel-collector-config.yaml`), so Langfuse's GenAI views can read usage off the spans.
- A persistent sending queue (`file_storage` extension, directory `/var/lib/otelcol/file_storage`) buffers spans across Langfuse downtime and collector restarts.

## Env-block reference (the 8 keys)

`/setup observability init` deep-merges exactly these keys into the `env` object of `~/.claude/settings.json`:

| Key | Value |
|---|---|
| `CLAUDE_CODE_ENABLE_TELEMETRY` | `1` |
| `OTEL_METRICS_EXPORTER` | `otlp` |
| `OTEL_LOGS_EXPORTER` | `otlp` |
| `OTEL_TRACES_EXPORTER` | `otlp` |
| `OTEL_EXPORTER_OTLP_PROTOCOL` | `http/protobuf` |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | the collector endpoint (default `http://localhost:4318`) |
| `OTEL_EXPORTER_OTLP_HEADERS` | auth headers for the OTLP hop, e.g. `Authorization=Basic <base64(pk:sk)>` |
| `OTEL_RESOURCE_ATTRIBUTES` | `service.version=<plugin version>` (read from `plugin.json` at init — this is what powers per-plugin-version slicing) |

Console mode is the one sanctioned variant: exporters set to `console`, OTLP keys omitted/removed (useful for verification — see below).

> **External-endpoint header note:** `OTEL_EXPORTER_OTLP_HEADERS` is a comma-separated `key=value` list; a base64 Basic-auth value ends in `=` padding (e.g. `Authorization=Basic dXNlcjpwYXNz==`). The **local** backend is unaffected — the bundled collector accepts unauthenticated OTLP and ignores this header. For the **existing-endpoint** backend the header string is taken verbatim from what you supply, so paste exactly the `Authorization=Basic …` value your provider gives you; if a remote endpoint rejects it, confirm the exporter split the value on the *first* `=` (the OTel default) rather than choking on the trailing pad.

### settings.json merge semantics

The init flow **never blind-overwrites** `~/.claude/settings.json`:

1. A **timestamped backup** of the existing file is written first.
2. The env block is applied via **jq deep-merge** — only the 8 keys above are touched; unrelated keys (and unrelated top-level sections) are preserved byte-for-byte.
3. If the existing file **fails to parse as JSON, the flow aborts** — it never half-writes a corrupted settings file.

## Per-project auto-labeling (`service.name`)

The user-scope env block above sets `OTEL_RESOURCE_ATTRIBUTES=service.version=<plugin version>` globally. To additionally label **each repo** with its own `service.name`, the plugin auto-maintains a per-project override:

- **Trigger:** a `SessionStart` hook (`${CLAUDE_PLUGIN_ROOT}/scripts/set-otel-resource-attrs.sh`, a new entry alongside `session-resume.sh` — it gets its OWN entry because it must also fire on the `startup` source, where `session-resume.sh` runs only its dedicated startup arm and never reaches the probe) AND the `/setup observability` init-tail (run once at the end of a successful init so the current repo is labeled immediately).
- **Gate:** telemetry enabled — `CLAUDE_CODE_ENABLE_TELEMETRY == "1"` (from `~/.claude/settings.json` OR env). The gate is the enable flag ONLY, not the endpoint/exporter. Off → silent no-op. The helper is fail-safe and ALWAYS exits 0.
- **Target:** `<project>/.claude/settings.local.json`, key `.env.OTEL_RESOURCE_ATTRIBUTES`. The project-level value overrides the user-level one, so the helper writes `service.name=<repo-basename>,service.version=<plugin version>`.
- **Value-level merge:** only `service.name`/`service.version` are restated; any OTHER attributes already in the value are preserved.

> **One-session-lag caveat:** `settings.local.json` is read at session start, *before* this SessionStart hook writes it — so a brand-new repo's very first session may emit the prior (or absent) `service.name` value; the label takes effect from the NEXT session. The `/setup observability` init-tail invocation (which labels the current repo synchronously during init) and a best-effort `$CLAUDE_ENV_FILE` write cover the enabling session itself. Removal: `/setup observability remove` best-effort strips the CURRENT repo's label; other repos' auto-written labels are left in place but are INERT while telemetry is off.

> **Untracked-file caveat:** the auto-write targets `<project>/.claude/settings.local.json`, which is gitignored **by convention** (Claude Code's own default project scaffolding ignores it). In a consuming repo that does *not* gitignore that path, the auto-written file shows up as an untracked (and potentially committable) change. The written value is only the repo basename + plugin version — non-sensitive — but if you don't want the file appearing, add `.claude/settings.local.json` to that repo's `.gitignore` (or run `/setup observability remove` to strip the label and disable telemetry). The label is only written when telemetry is enabled.

## Documented limitation: Langfuse ingests TRACES ONLY

Langfuse's OTLP endpoint (`/api/public/otel`) **accepts traces only** — metrics and logs are not ingested. Consequence: **Claude Code's native cost/token METRICS do not land in Langfuse.** Token usage is still visible per-trace via the renamed `gen_ai.usage.*` span attributes, but the metrics stream itself terminates in the collector's debug exporter (deliberately, so the CLI never sees export errors). This is documented Langfuse behavior, not something the bundled stack works around.

## Session-start health probe

`${CLAUDE_PLUGIN_ROOT}/scripts/session-resume.sh` (the recovery-context `SessionStart` hook — the observability probe rides inside it and adds no new hook entry) also runs `observability_probe`:

- **Inherits the host hook's outer gates:** `session-resume.sh` runs its full digest only on `SessionStart` sources `resume`/`clear`/`compact` (a fresh `startup` runs only the dedicated startup arm — curation nudge + stranded-brief line — which exits above the probe, so the probe is never reached on startup) AND early-exits when the working directory has no `.supervisor/` dir. The probe is called after those gates, so — by design — the down-stack warning fires only when you resume/clear/compact **inside a Supervisor-managed repo**. Observability config is global (`~/.claude/settings.json`), so a session in a non-`.supervisor/` repo with a down stack gets no warning; this is intentional (the hook's primary job is Supervisor recovery context, and `/setup observability status` reports stack health on demand anywhere).
- **Gated on the env block:** runs only when `~/.claude/settings.json` has `env.CLAUDE_CODE_ENABLE_TELEMETRY` truthy (explicit `0`/`false` is treated as unconfigured) AND a non-empty `env.OTEL_EXPORTER_OTLP_ENDPOINT`. Missing `jq`/`curl`/settings → strict no-op, byte-identical to pre-probe hook output.
- **Probe:** `curl --max-time 1` against the base of the configured OTLP endpoint (any `/v1/traces|metrics|logs` suffix stripped). Any HTTP response counts as up.
- **Debounce:** on failure it appends a bounded warning and writes a 24h marker file (`~/.claude/loomwright/observability/.last-warned`); a fresh (<24h) marker suppresses the entire warning.
- **It NEVER starts Docker.** It only prints the exact restart command:

  ```bash
  docker compose -p loomwright-observability -f ~/.claude/loomwright/observability/docker-compose.yml up -d
  ```

> **Note:** the down-stack probe is hosted by `session-resume.sh`. The per-project auto-labeler (`set-otel-resource-attrs.sh`, see "Per-project auto-labeling" above) is a SEPARATE, additional `SessionStart` hook entry — it intentionally also fires on the `startup` source, where `session-resume.sh` runs only its dedicated startup arm and never reaches the probe.

### Compose project-name convention

The stack's compose project is always **`loomwright-observability`** (named volumes: `loomwright-observability_*`), pinned two ways: every documented command carries `-p loomwright-observability` explicitly, and the generated `.env` contains `COMPOSE_PROJECT_NAME=loomwright-observability` (compose v2 loads `.env` from the `-f` file's directory, so even a bare `docker compose -f … up -d` joins the same project). A command with neither would derive project `observability` from the directory basename and silently create a second parallel stack on fresh empty volumes — orphaning the existing traces and fighting over ports.

## Pinned versions

Every image in `scripts/otel/docker-compose.yml` is pinned (no `:latest`, no floating major tags). The two load-bearing pins:

| Component | Image | Pin |
|---|---|---|
| Langfuse v3 (web + worker) | `langfuse/langfuse`, `langfuse/langfuse-worker` | **3.82.0** |
| OTel Collector | `otel/opentelemetry-collector-contrib` | **0.116.1** |

Supporting services (also pinned there): `postgres:16.6-alpine`, `clickhouse/clickhouse-server:24.8.6.70-alpine`, `redis:7.4.1-alpine`, `minio/minio:RELEASE.2024-11-07T00-52-20Z` (Langfuse v3 hard-requires S3-compatible blob storage; MinIO provides it locally).

## Per-role attribution (`agent.name`) — verification required

Whether Claude Code's native spans carry a usable `agent.name` attribute for subagents spawned from a **third-party-marketplace plugin** (i.e. whether per-agent-role attribution like `supervisor-runner` vs `worker` survives, or is redacted/generic) has **NOT yet been verified empirically** on this plugin. Do not assume per-role dashboards will work until you have checked.

**How to verify on your first real session:** temporarily set `OTEL_TRACES_EXPORTER=console` (console mode; OTLP keys removed) in the settings env block, run a session that spawns at least one subagent, and inspect the console-printed spans for `agent.name` (or equivalent) values. If the attribute is present and role-specific, per-role attribution will work in Langfuse; if it is absent or redacted, treat traces as session-scoped only. Restore the `otlp` exporters afterwards.

## Per-item `/automate` cost (`read-token-ledger.sh --per-item`)

The Langfuse stack above is opt-in and traces-only. To find out what one `/automate` item cost, and in which phase, there is a local, read-only report that needs no stack at all:

```bash
read-token-ledger.sh --per-item .supervisor/automate/<run_id>.md [--root <checkout>]... [--projects-dir <dir>] [--call-mix | --json]
```

(the script lives in the plugin's `scripts/` directory). It prints a markdown table: one row per item of the run (every `## Queue` item, plus any picked item the Queue lacks), then one `↳` row per phase under it. Each row has the item's context tokens, output tokens, turns, peak context, subagent tokens by agent type, and wall time, then its model calls, average context per call and first-call context. `/insights` renders the same table as `### Per-item cost (real usage)` inside its `## Token economics` section, for the most recent runs by run id (how many: `PER_ITEM_COST_RUNS`, default in `build-insights.sh`). A `--parallel` wave's lane files `<run_id>-L<n>.md` count as part of their run, not as separate runs: each is costed right after its parent file. The script's header comment is the authoritative spec. This section summarises it.

**Every token figure is real usage.** The figures are summed from the per-message `message.usage` that Claude Code writes into its own session transcripts. The transcript-byte proxy of the token ledger (`docs/TELEMETRY.md` §"Token ledger") is never read or mixed in. Context = `input_tokens + cache_creation_input_tokens + cache_read_input_tokens`; output = `output_tokens`. Both are shown as the total (main thread + subagents) with the main-thread part in brackets. Turns = distinct main-thread messages; peak context = the largest single main-thread message context; subagent tokens are summed per agent type (`context/output`).

**Model calls and call mix.** One call is one model message, counted once by `message.id` (the de-duplication below). After the token columns come the number of calls (total, main thread in brackets), the average context per call (`<main> / <agents>`), and the first-call (starting) context (`<main> / <agents>`: the first main-thread call in the window, and the mean of each agent instance's first call; an instance is one transcript). `—` means that side made no call in the window. With `--call-mix` (valid only with `--per-item`), a second table follows the report: one row per item per agent type (the main thread as `main`) with instances, calls, calls per instance, mean first-call context, and the share of that agent type's context spent on each call kind. A call with several tool uses splits its context evenly across their kinds, and a message written as several lines carries the union of its lines' tool uses (de-duplicated by `tool_use` id). One line per item then gives the share of calls that used exactly one tool and the context spent on a single-tool look-up that directly followed another one in the same transcript. The call kinds, and how a tool name or Bash command maps to each, are a heuristic whose one home is the header of `token-ledger-call-kinds.sh` (in the plugin's `scripts/` directory); `other` is its own column, never dropped.

**`--json`.** The same report as one versioned JSON object (`docs/result-schemas/per-item-tokens-json.md`), for a program to read. It also finds the session logs of a run that worked in another checkout or a parallel lane, so it can fill Build and Phase 4.5 figures the table prints as `not recorded`.

**Session resolution: run file → `.owner` / log `cc_session_id` → transcripts.** The lookup is `scripts/run_sessions.py`, shared by every report that needs an item's sessions.

1. Item scope and wall time come from `phase-timing.sh --run <run file> --item <item> --logs-dir <root>/.supervisor/logs`. The report reads its `pick`, `park`, `pick_to_park.seconds`, `ran /autonomous` and `owned_drains[]` as-is and does not re-derive the item segment. An item's wall time is therefore exactly phase-timing's.
2. The item's plugin session ids are phase-timing's `session_id` plus every `session_id <sid> (<item>)` Progress line that names the item.
3. Each `<sid>` resolves to Claude Code session ids: the `cc_session_id=` line of `<root>/.supervisor/logs/<sid>.owner`, every distinct `"cc_session_id"` in `<root>/.supervisor/logs/<sid>.jsonl` (one `/autonomous` session can span several Claude Code sessions), and `<sid>` itself (a lane run records the Claude Code id directly, and so does a fresh-phase run's `session_id <sid> (<item>) phase=driver` line, which names the `/automate` coordinator session that drives the phases). A `run created (session <uuid>, …)` (or `run created (session <uuid>)`) Progress line adds `<uuid>`.
4. Each Claude Code id is looked up as `<projects>/*/<id>.jsonl` (the main thread) and `<projects>/*/<id>/subagents/agent-*.jsonl` (subagents; the agent type is the sibling `agent-*.meta.json` `agentType`, last `:` segment). `<projects>` is `--projects-dir`, else `LOOMWRIGHT_CC_PROJECTS_DIR`, else Claude Code's default projects directory under `$HOME`.

The report prints the ids it tried for each item under the table, with the transcript-file count.

**Message-id de-duplication.** A transcript writes one message several times (once per streamed content block), and a forked or resumed session copies earlier messages into its own file. Usage is therefore counted **once per `message.id`** across every file read. The report takes the line with a non-null `stop_reason` when there is one, else the per-field maximum. That is the same rule `emit-token-ledger.sh` applies. A copy that lacks its `meta.json` takes the agent type from a copy that has one.

**Phases** are counted by message timestamp, over half-open windows between Progress lines. Launch Pad runs from `picked` to `launch-pad saved`. Build runs to `FINALIZE:`. Phase 4.5 runs to `ran /autonomous`, with one sub-row per `Phase 4.5 iter <n>` line (each line ENDS iteration n) and a sub-row for any time after the last iter line. There is one Drain row per entry in phase-timing's `owned_drains[]`, and a fix-now re-drain is marked. Decide runs from the last drain's end to `parked`. The model-written lines (`launch-pad saved`, `FINALIZE:`, `Phase 4.5 iter`) are matched case-insensitively as a prefix. A missing boundary makes **both** spans next to it `not recorded`, never 0, and so does a span whose end precedes its start. A span that holds no usage record prints `no usage in window` in its token cells, never 0. With no `parked` line, the item's wall time and Decide print `not recorded`, and the item total runs to the last recorded boundary, which the Window cell names. An item parked and then resumed in the same run has work after phase-timing's `park`, which is the FIRST `parked` line. Any later item line of a work kind counts as that work: a resume `picked` line, a `session_id` line, a second `ran /autonomous`, an `owned drain started` line (a fix-now re-drain's too, with or without a recorded end), or a later `launch-pad saved`, `FINALIZE:` or `Phase 4.5 iter` line. Its token window and Decide run to the first `parked` line after its latest work boundary (or to that boundary when there is none), the Window cell says `resumed after park`, and stderr names `work_after_park`. The Wall cell stays phase-timing's pick → first park. So every phase window lies inside the item window, and no phase row is larger than its item row.

**Lanes.** With repeated `--root`, a root whose `.supervisor/lane.json` names this run as `parent_run_id` contributes its lane run file's items, shown as `[L<n>] <item>` and resolved against that lane's own logs. The given run file is read against the first root that is not such a lane. Without the lane roots (for example a parent run file read in the primary checkout), a Queue item that the parent did not pick but a sibling lane run file `<run_id>-L<n>.md`, next to the parent, has a `picked` line for reads `picked in lane <run_id>-L<n>`, with stderr reason `picked_in_lane`. Its cost is in that lane file's own table, so cost the lane file too. It never reads `not picked`.

**Fail SAFE.** The report always exits 0 and names a reason on stderr. `no_transcripts` means an item's ids resolved to no transcript file; that item gets ONE row with `no transcripts` in every cell before the model-call cells, which read `—`, never a 0 that reads as cheap. `no_usage_in_window` means transcripts were found and read, but none holds an assistant `message.usage` record between the item's pick and its end; that item likewise gets ONE row with `no usage in window` in those cells and `—` in its model-call cells. Under `--call-mix` either item gets one call-mix row with its reason and no number. `/insights` counts both reasons in a note under the table. The other reasons are `run_file_unreadable`, `jq_unavailable`, `phase_timing_unavailable`, `not_picked`, `picked_in_lane`, `tmpdir_unavailable`, `session_lookup_unavailable` and, under `--call-mix` only, `call_kinds_unreadable` (the classifier could not be sourced: both tables still print, and no call-kind share is shown rather than a guessed one).

**Honest limits.**

- The `/automate` engine's own main-thread tokens are counted **only when its Claude Code session id is resolvable** through the chain above (the fresh-phase `phase=driver` line, a `run created (session <uuid>, …)` line, or a session log/owner file that names it). A fresh-phase run file written before the driver line existed names no coordinator session, so its items under-count by that session's share (13% of one lane item, measured 2026-10-28).
- A Claude Code session that wrote into a plugin session log for unrelated work is counted too, because the log names it.
- Gaps between boundaries (for example `ran /autonomous` → `owned drain started`) belong to no phase, so phase rows need not add up to the item row.
- A message whose final transcript line is missing is counted at its per-field maximum, which can under-count its output.
- Transcripts that have been removed (pruned sessions, deleted lane clones) read `no_transcripts`.
- CI-side `claude-review` spend is never seen.
- **No dollar figures**: the plugin has no price table.

The baseline later automate-speed items are measured against is `docs/evidence/automate-speed-baseline.md` (repo root).

## Troubleshooting

### (a) Collector exits / restarts on first boot — file_storage permission failure

The `otel-collector-contrib` image is **distroless and runs as non-root UID 10001** by default. A freshly created named volume mounted at the `file_storage` path (`/var/lib/otelcol/file_storage`) is root-owned, so a non-root collector's `create_directory`/write would **permission-fail on the very first boot** and stall `wait-healthy`. **The bundled compose handles this by setting `user: "0:0"` on the `otel-collector` service** — it runs as root and creates the directory cleanly, so the default first boot needs no manual step. This is an accepted trade for a local-only collector.

If you prefer to keep the collector non-root (remove the `user: "0:0"` override), pre-seed the volume ownership before first boot instead (the `-p` flag is load-bearing here — it makes the pre-seed act on the real stack's `loomwright-observability_otel_collector_queue` volume, not a freshly created `observability_*` one):

  ```bash
  docker compose -p loomwright-observability -f ~/.claude/loomwright/observability/docker-compose.yml run --rm --user 0:0 --entrypoint sh otel-collector -c 'chown -R 10001:10001 /var/lib/otelcol/file_storage'
  ```

### (b) Stack is down — session-start warning

If the stack is stopped, the session-start probe prints a bounded warning (debounced to once per 24h) with the restart command. Run it, or use `/setup observability` to repair the stack:

```bash
docker compose -p loomwright-observability -f ~/.claude/loomwright/observability/docker-compose.yml up -d
```

### (c) Traces not appearing in Langfuse

The collector forwards to Langfuse's `/api/public/otel` with **Basic auth built from the Langfuse project keypair**. If traces never appear:

1. Check the collector logs for `401`/`403` from `langfuse-web` — that means the Basic auth credentials don't match the project keys.
2. Verify the headless-provisioning init keys (`LANGFUSE_INIT_PROJECT_PUBLIC_KEY` / `LANGFUSE_INIT_PROJECT_SECRET_KEY` in the stack's `.env`) match what the collector config sends — these are created on first boot by Langfuse's `LANGFUSE_INIT_*` provisioning, so a regenerated `.env` after first boot will NOT change the keys already stored in postgres.
3. Confirm the CLI is actually exporting: env block present in `~/.claude/settings.json` and the session restarted after the merge (env changes only apply to new sessions).
4. Remember the traces-only limitation above — missing *metrics* in Langfuse is expected behavior, not a failure.
