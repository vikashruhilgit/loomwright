---
description: Generate a local, Obsidian-friendly insights dashboard (work · quality · session performance) from the plugin's session logs — read-only, no data leaves your machine
effect: local-write
needs: [jq]
exclusive: false
subcommands: []
flags: [--force]
---

> **Read-only on your work; writes only a derived report.** `/insights` reads the session logs the plugin already wrote (`.supervisor/logs/*.jsonl`) — plus, for the Token economics **Per-item cost** subsection only, `/automate` run files and Claude Code's own transcripts (its projects directory, or `LOOMWRIGHT_CC_PROJECTS_DIR`) — and writes a derived dashboard to `.supervisor/insights/` (gitignored). It touches no code, no agent, no state, and sends nothing anywhere. It does **not** compute token/dollar **billing cost** — that data lives in Claude Code's own transcripts (see the Cost note / `ccusage`). Separately it may roll up an advisory **Token economics** section from additive `token_ledger` events (real usage vs transcript-byte proxy) when those lines exist.

# Command: /insights

> **This is the plugin's deterministic _run scoreboard_** — it measures *this plugin's own runs* (work, quality, session performance, eval pass-rate, System Twin growth) from the logs it writes, computed with jq. For whole-usage **coaching** across all your Claude Code work, use **Claude Code Insights** (the built-in feature); for token/$ **billing cost**, use **`ccusage`** (see the Cost note below). The dashboard's **Token economics** section is a separate advisory ledger/proxy rollup from `token_ledger` events — not a substitute for ccusage. `/insights` is distinct from, not a replacement for, either.

## Purpose

The plugin already records rich **work**, **quality**, and **session-performance** signals per run — completion status, self-heal outcome/iterations, rubric scores, subtasks completed, files changed, PR links, the additive **`plugin_version`** stamp (`"unknown"` for older logs), and (when present) the **System Twin hard signal** (contract-conformance status + violations, benchmark status/value/delta) — but there's no way to *see* them. `/insights` rolls those logs up into a single markdown dashboard plus one note per run, with **Dataview-compatible frontmatter** so the same files render as a live, sortable board if you open `.supervisor/` in Obsidian (and as plain markdown tables everywhere else).

## Usage

```bash
/insights                                          # Rebuild the dashboard (subject to the curation-readiness check)
/insights --force                                  # Rebuild regardless of how little has accumulated since the last run
```

## Parameters

| Parameter | Required | Default | Description |
|-----------|----------|---------|-------------|
| `--force` | No | off | Skips the **curation-readiness check** (see "Curation cadence" below) and rebuilds the dashboard regardless of how few session logs have accumulated since the last build. Without it, `/insights` declines — advisory, exit 0, never an error — when fewer than `threshold` new session logs postdate `.supervisor/insights/dashboard.md`. **Only logs carrying a `session_end` event are counted**, because that is the sole event `build-insights.sh` consumes — a log without one contributes nothing to a rebuild (measured on this repo 2026-08-09: 27 of 62 logs qualify). Unlike `/dreaming`, this count is a genuine watermark rather than a consumed set: `/insights` re-reads the *whole* corpus on every run, so "newer than the last build" is an exact statement of what it has yet to see. **The threshold is an UNVALIDATED starting guess** (in-script default `10`, override at `.curation.thresholds.insights` in `.supervisor/config.json`), so `--force` is the expected escape hatch, not an emergency one. |

## Curation cadence (readiness check — no new state file)

`/insights`' last run is **derived, never stored**: it is the mtime of `.supervisor/insights/dashboard.md`, the artifact `build-insights.sh` already writes. A derived value cannot go stale, so `/insights` deliberately does **not** write a last-run record of its own (`.supervisor/curation-state.json` holds `/dreaming` only).

### Step 0 — readiness (runs BEFORE the aggregator)

```bash
LOOMWRIGHT_CURATION_REMOTE=0 bash "${CLAUDE_PLUGIN_ROOT}/scripts/curation-status.sh" status
```

`LOOMWRIGHT_CURATION_REMOTE=0` is **load-bearing, not decoration**: without it, `status` makes ONE `gh pr list` round-trip to compute `/pr-postmortem`'s `pending` — a value *this* command never reads (only the `/insights` row feeds the decision below). Measured, that call is the difference between ~0.3 s and ~1.1 s on every `/insights` invocation. Only `/pr-postmortem`, which actually consumes the count, leaves the valve unset.

**A configured threshold of `0` is honoured, not rejected.** `readiness` compares `pending >= threshold`, so `0` means "always ready — report the cadence, never decline"; it is the standing counterpart to the per-run `--force` flag. Negative and non-integer values express no coherent threshold and fall back to the labelled default.

Read the `/insights` row. If `ready=no` **and `--force` was not passed**, print the probe's `decline(/insights)` message **verbatim** and stop without running the aggregator — **exiting 0**. The decline is advisory: never an error, never a hook failure, never a block. With `--force`, ignore `ready` entirely and proceed. If the probe reports `pending=unknown`, **do not decline** — `unknown` means "do not suppress, but do not claim a number", never a fabricated zero.

Why a gate at all: `build-insights.sh` was re-measured at **6.3 s on this repo (2026-08-09)**. That is fine for an explicit run and far too slow to be worth spending on a corpus that has barely moved.

These readiness lines are printed by this command shell. `build-insights.sh` is **untouched** by the cadence work — it remains the single source of truth for the dashboard itself.

### Run report (four mandatory lines)

Every `/insights` run — declined or completed — ends with these four lines:

- **When it last ran** — the `last_run` / `age_days` the probe reported (the dashboard's mtime, or `never`).
- **What changed since** — the pending count the probe reported (session logs carrying `session_end` that postdate the dashboard).
- **What it produced this time** — the dashboard path plus the per-run note count actually written.
- **What that will improve** — the concrete downstream effect (e.g. "the heal-PASS rate is now visible release-over-release").

**Final report and questions:** Read `${CLAUDE_PLUGIN_ROOT}/skills/plain-language/SKILL.md` before writing the final report or asking the owner a question, and follow it (plain summary first, technical items under `Details`); the `decline(/insights)` message stays verbatim, the dashboard files and the readiness lines stay exactly as they are, and the run still ends with the four lines above.

## What it does

Runs the deterministic aggregator and reports where it wrote:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/build-insights.sh"
```

1. Reads every `.supervisor/logs/*.jsonl`, takes each run's `session_end` event (tolerant of older logs with fewer fields), and computes the aggregates with `jq` (real numbers, not estimates).
2. Writes **`.supervisor/insights/dashboard.md`** — Summary (sessions, completed/failed, stranded close-outs — the SessionEnd closer's synthetic `session_ended_without_completion` records, kept out of Failed, the completion rate and the per-version table —, completion rate, self-heal PASS count, avg heal iterations, first-pass PASS rate and findings per item — from the additive `heal_first_decision` / `heal_new_findings` `session_end` fields, "not recorded" when no run carries them — total subtasks/files), a **Wall-clock (phases · machine vs owner)** section (per-phase medians and the latest run's spans, plus one row per `/automate` item's `item_timing` event — pick→park, owner, machine, share of owner time that is exact — all derived by `scripts/phase-timing.sh` from logged timestamps; a span with a missing endpoint renders "not recorded", never 0; `session_end` carries no duration field), an optional **System Twin hard-signal** section (contract-conformance + benchmark trend; see below), a **Per-version insights** section (runs / heal-PASS rate / avg heal iterations / avg rubric score, grouped by the additive `plugin_version` stamp; see below), a **Knowledge sources** section (which memory sources runs reported consulting; suppressed when none; see below), an **Eval fitness function** section, a **Heal-signal catch-rate (MEASURE)** section (the self-heal confusion-matrix trend; suppressed when no data; see below), a **Loop evidence (unattended-quality funnel)** section (bounded summary of `scripts/build-loop-evidence.sh` — era-buckets table + funnel headline, "no data" note when absent; see below), a **Feature scorecard** section (see below), a **Missing-drain reconciliation** section (heal-outcome PRs with no review-drain dispatch marker; a PR with a trusted-root refusal marker is its own `refused (<regime>)` row, no drain ran; suppressed when no corpus), a **Brain Context Baseline** section (dormant in v1 — intentionally suppressed until activated), a **System Twin growth** section, a Cost note (ccusage $), an advisory **Token economics** section (`token_ledger` real vs proxy), a Recent-sessions table (with a Twin conformance/Δ column), a **Corpus health** section, and an Obsidian/Dataview snippet.
3. Writes **`.supervisor/insights/runs/<session_id>.md`** — one note per run with YAML frontmatter (`status`, `rubric_score`, `heal_iterations`, `subtasks_completed`, `files_changed`, `pr_url`, `plugin_version` (`"unknown"` for older logs), and when present `contract_conformance_status`, `contract_violations`, `benchmark_status`, `benchmark_value`, `benchmark_delta`, …).

### System Twin hard-signal trend

When runs carry them, `/insights` also surfaces the **System Twin hard signal** sourced from the *same* `session_end` events — the six flat fields `contract_conformance_status`, `contract_violations`, `benchmark_status`, `benchmark_metric`, `benchmark_value`, `benchmark_delta`. The dashboard aggregates them into a dedicated section: runs reporting conformance, conformance-pass count, total (advisory) contract violations, benchmark regressed/improved counts, and the latest benchmark value/delta — so you can watch **contract-conformance and benchmark delta over time**.

This is **advisory only** — it never blocks a PR or changes a heal decision — and **tolerant of older logs**: runs that predate these fields are simply omitted from the hard-signal counts, and if *no* run reports them the section is suppressed entirely (no fabricated zeros), so the dashboard renders unchanged.

### Eval fitness function + System Twin growth

Two sections that are **always rendered** whenever a dashboard is written (unlike the optional hard-signal section, which is suppressed when absent):

- **Eval fitness function** — the deterministic eval-corpus pass-rate, sourced from `.supervisor/eval/results.jsonl` (written by `scripts/run-eval.sh`). Shows the **latest pass-rate** (e.g. `6/6`) and a **trend** oldest → newest (e.g. `4/4 → 5/6 → 6/6`), bounded to the most recent ~10 points. When no eval runs have been recorded yet, it shows a benign "no data yet" line.
- **System Twin growth** — how the contract store has grown, sourced from `.supervisor/twin/contracts/*.md` and `.supervisor/twin/.provenance.jsonl`. Shows the current **contract count** (live `*.md` files) and a **cumulative count of `add` events** grouped by date, oldest → newest (e.g. `10 contracts (2 → 4 → 12)`), bounded to ~8 points. The trend counts append-only `add` provenance events, so it can **exceed** the current contract count when contracts are re-added or updated over time (12 add-events vs 10 current files in that example). When the twin store is missing/empty it shows a benign "no data yet" line.

Both are advisory and computed with jq (never guessed); both degrade gracefully (the script always exits 0).

### Heal-signal catch-rate (MEASURE leg)

A section that surfaces **how well the self-heal pass actually catches problems** on this repo's own PR history — the MEASURE leg of the Local Twin path (`docs/SPIKES/LOCAL_TWIN_PATH.md`). It is sourced from `.supervisor/heal-signal/results.jsonl`, an append-only trend ledger written by **`scripts/measure-heal-signal.sh`** (the re-runnable, READ-ONLY self-heal confusion-matrix instrument — harvests the heal signal from done-brief `## Outcome` blocks, joins it to the `/pr-postmortem` churn labels, and emits a recall / false-positive / false-negative matrix). The dashboard shows the **latest catch-rate (recall)**, **false-negatives / N**, **coverage** (share of heal-signal PRs that carry a model-classified label), **self-heal-lane churn share**, and a **catch-rate trend** oldest → newest (bounded ~10 points).

Because the labels are **churn** (`/pr-postmortem`), these numbers are **advisory / DIRECTIONAL** — they never gate a PR or change a heal decision. Like the System-Twin-hard-signal and Knowledge-sources sections, it is **suppressed entirely when no scored matrix exists** (no `results.jsonl`, or a fresh ledger with only unscored `n=0` records) — no fabricated zeros. It shows the ledger's age and the newest row's repos; when that row is over 14 days old or names a repo that is not this project (any `tmp.*` name, or none of this checkout, its main checkout or its `origin` repo), it says **stale** and prints the refresh command instead of numbers. Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/measure-heal-signal.sh"` to refresh the ledger (each run appends one trend point); pass `--backfill N` to print a bounded plan for raising coverage (it never auto-dispatches `/pr-postmortem`).

### Loop evidence (unattended-quality funnel)

A **bounded** summary of the READ-ONLY funnel builder **`scripts/build-loop-evidence.sh`** — the per-run unattended-quality funnel **landed → clean → durable → cheap**, computed from existing `.supervisor/` data plus a read-only `git log` over every finished run (one item of an `/automate` run file, or a session outside `/automate`) ("clean" applies the false-zero rule: drain-internal fix signals count against a PR even when it shows 0 GitHub review rounds). The dashboard embeds ONLY the **era-buckets table** (runs grouped by advisory-surface eras: rules seams ≥15.1.0, orientation memos ≥15.12.0) plus a one-line **funnel headline** (e.g. "N of M finished runs verifiably clean (K of L measured runs — runs with review data)", where "measured" = runs whose clean stage isn't an `insufficient_data(...)` label) — the full per-run table (dozens of rows) is deliberately **not inlined** so the dashboard stays skimmable; a pointer line tells you to run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/build-loop-evidence.sh"` directly for the per-run detail (add `--jsonl` for machine-readable records).

**Advisory only** — the builder never gates anything and always exits 0, and the dashboard section mirrors that: the invocation is guarded so the dashboard build can **never** fail because of it. It is **always rendered** (the Eval-fitness / Token-economics "degrade to a note" convention, not full suppression): when the builder is missing or emits no usable run records, the section shows a one-line "no data" note. Re-run `/insights` any time to refresh it (the summary is recomputed from the builder's live output — there is no separate ledger to maintain).

### Feature scorecard

One row per feature from `scripts/build-feature-scorecard.sh --json` over the same `.supervisor/`: ran, caught, cost, last fired and a **suggested** verdict, plus the "needs an emitter" and "unregistered" lists. The feature list lives in `docs/feature-scorecard.json` only. Advisory, guarded like Loop evidence: a missing builder or registry renders a `Feature scorecard unavailable` line, never an empty table.

### Per-version insights

A dedicated table groups `session_end` events by the **additive `plugin_version` stamp** (recorded since v14.24.0; events from older logs that lack the field group under `"unknown"`). One row per version, newest first: **runs**, **heal-PASS rate**, **avg heal iterations** (across runs that report `heal_iterations`), and **avg rubric score** (each `"M/N"` parsed to a percentage; `—` when no run carries one). This makes quality regressions/improvements visible **release-over-release** — e.g. a heal-PASS rate that drops after a version bump points at that release. Advisory only, computed with jq, tolerant of mixed-version logs.

### Knowledge sources

A dedicated section surfaces the additive **`knowledge_sources_used`** array from the *same* `session_end` events (emitted since v14.28.0) — the flat, lowercase set of memory sources a run reported actually consulting (vocabulary: `docs/result-schemas/session-end-jsonl.md` §"Knowledge-source tag vocabulary"; old spellings are normalized at read time, so `project-memory` and `project_memory` count as one tag). The dashboard reports the **count of runs reporting a source** (e.g. `2 of 3`), a **Top source tags** table (each tag by frequency, descending), and a **Per-version usage** table (runs-with-a-source grouped by `plugin_version`, newest first). This is the Phase 2 "memory APPLY" signal — it distinguishes *memory existed* from *memory was actually used*. Advisory only (never blocks a PR or changes a heal decision), computed with jq, and **tolerant of older logs**: runs without the field count as none, and if *no* run reports any source the section is suppressed entirely (no fabricated zeros, mirroring the hard-signal section).

If there are no logs yet, it says so and writes nothing. Re-run any time to refresh.

## Cost (tokens / $)

**Dollar / billing cost is not captured by this plugin** — by design it records *what work was done and how well*, not *how many dollars it cost*. Token/$ billing figures live in Claude Code's own transcripts (`~/.claude/projects/`). For real figures use:

```bash
npx ccusage@latest            # daily token/$ table
npx ccusage@latest session    # per-session breakdown
```

…or Claude Code's built-in `/cost`. The dashboard shows an explicit Cost stub pointing at `ccusage` rather than faking dollar amounts.

## Token economics

An **advisory** section (always rendered when a dashboard is written; never gates) that rolls up additive `"event":"token_ledger"` lines from `.supervisor/logs/*.jsonl` (emitted by `scripts/emit-token-ledger.sh` on SubagentStop telemetry hooks — see `docs/TELEMETRY.md` §Token ledger). It is **separate from Cost / ccusage**:

- **Real usage** (`proxy: false`) — when usage/token fields are present; per-`agent_type` input/output totals. The expected path today: the hook payload carries no usage, so the emitter reads real usage from the agent's own transcript (`usage_source: transcript`). A **cache-hit ratio** is shown only when real cache fields (`cache_read_input_tokens` / `cache_creation_input_tokens`, top-level or under `usage`) exist; otherwise that line is omitted.
- **Transcript-byte proxy** (`proxy: true`, `token_proxy_kind: transcript_bytes`) — byte counts of agent transcripts, **explicitly labelled as a proxy and never as tokens** (only when neither the SubagentStop payload nor the agent's transcript yields usage).
- **Per-session context size** — the proxy lines grouped by the ledger's `session_id`: each session's **largest** recorded transcript (a maximum, not a sum, because the same growing transcript is snapshotted many times), the p50 / p90 / largest across sessions, the five largest sessions, and how many exceed an **advisory** threshold (`SESSION_CONTEXT_THRESHOLD_BYTES`, default 3000000 bytes, a starting value just under the p90 of this plugin's own ledger when the section shipped). When any session is over, it prints the one-line remedy: split at a natural checkpoint, catch up with `/handoff` in a fresh session, and resume with `/supervisor --continue` (or re-run `/automate`). It never gates anything. With no ledger, or no proxy lines, it prints a "no data" note instead of a zero; sessions with only real-usage (token) lines are listed as not sized.
- **Per-item cost (real usage)** — what each recent `/automate` item cost, per phase, from real transcript usage (never the proxy ledger, no dollars); spec: `docs/OBSERVABILITY.md` §"Per-item `/automate` cost".
- **Absent / malformed** — heading + a short degrade note when no ledger lines exist (Corpus health style); malformed JSONL lines are skipped per-line; the script always exits 0.

Reserved future key `graph_context_used` is ignored by this reader (emitters must not write it yet).

## View in Obsidian (optional)

The output is plain markdown — open it in any editor or on GitHub. To get a *live dashboard*: point an Obsidian vault at `.supervisor/` (or symlink `.supervisor/insights` into a vault) and install the **Dataview** plugin. Then a note like:

````markdown
```dataview
TABLE status, rubric_score, heal_iterations, files_changed, pr_url
FROM "insights/runs"
SORT created DESC
```
````

…renders as a sortable, always-current board of every run. Obsidian is purely the optional viewer — the value is the generated markdown.

## See Also
- `scripts/build-insights.sh` — the deterministic aggregator (jq); `scripts/test-insights.sh` — its self-test.
- `scripts/measure-heal-signal.{sh,py}` — the READ-ONLY self-heal catch-rate instrument feeding the **Heal-signal catch-rate (MEASURE)** section (`scripts/test-measure-heal-signal.sh` — its self-test).
- `scripts/build-loop-evidence.sh` — the READ-ONLY unattended-quality funnel builder feeding the **Loop evidence** section (run it directly for the full per-run table the dashboard deliberately does not inline).
- `scripts/build-feature-scorecard.sh` — the READ-ONLY per-feature builder feeding the **Feature scorecard** section.
- `commands/telemetry.md` — the opt-in counterpart that *sends* a scored summary to GitHub Issues; `/insights` is the local, private, visual view.
- `commands/dreaming.md` — learns from past runs (inward); `commands/capability-check.md` — scans new Claude Code features (outward); `/insights` *measures* the runs.
