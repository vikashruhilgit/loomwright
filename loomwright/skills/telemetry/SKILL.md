---
name: telemetry
description: Opt-in GitHub Issues telemetry for loomwright. Enables longitudinal analysis of agent quality by emitting structured, scored, redacted issues from `SUPERVISOR_RESULT` and `CODE_REVIEW_RESULT` blocks, plus plugin script steps that fail or warn (`scripts/emit-script-event.sh`). Use when a project wants to feed run outcomes back into the maintainer repo (or its own analytics repo) without standing up a backend.
version: "1.2.0"
lastUpdated: "2026-10"
---

# Telemetry

Opt-in feedback channel that turns finished agent runs — and plugin script
steps that fail or warn (`scripts/emit-script-event.sh`, `docs/TELEMETRY.md`
§"Script events") — into structured GitHub issues. The issue is the
database; labels are the index.

Full design: `loomwright/docs/TELEMETRY.md`.

---

## When to Use

- A project has installed the loomwright plugin and wants to
  contribute anonymised run signal to a chosen repo (the maintainer
  repo, or a private analytics repo).
- A maintainer wants to identify weak agents (e.g.
  `agent:planner-weak`) across many runs.
- A team wants to track score trends per `task:{agent-type}` after
  prompt or skill changes.

## When NOT to Use

- The project has not opted in. Telemetry is disabled by default and
  must never be silently enabled. Consent lives in the USER-SCOPE
  `~/.claude/loomwright/egress.json`, keyed by repo slug (v15.87.0,
  red-team-hardening item 02) — if there is no entry for this repo's
  slug, the hook does nothing except drop a rate-limited
  `telemetry pending` notice. A repo-relative
  `.supervisor/telemetry-consent.json` can at most *request* consent —
  it can never grant it on its own; see "Target repo" below.
- The user wants to send arbitrary data. Only the result blocks
  `SUPERVISOR_RESULT` and `CODE_REVIEW_RESULT` are
  recognised; everything else is `unknown_payload_skipped` (exit 5).
- The host project is the user's own application repo and no explicit
  target has been chosen. There is **no `origin` fallback** — see
  "Target repo" below.

---

## Quick start (project opting in)

1. Run `/telemetry enable`. The slash command asks which repo should
   receive issues (suggesting `vikashruhilgit/loomwright`, but
   accepting any `owner/repo`).
2. The command resolves this repo's slug and writes (backup-first,
   jq-deep-merge, abort-on-parse-failure):
   ```json
   { "schema_version": 1, "repos": { "<slug>": { "telemetry": "always_allow", "telemetry_repo": "<chosen>" } } }
   ```
   to the USER-SCOPE `~/.claude/loomwright/egress.json` — **never** to
   any repo-relative file (v15.87.0, red-team-hardening item 02: a
   repo-relative consent file could formerly grant its own consent).
3. From the next qualifying agent run, the `SubagentStop` hook invokes
   `${CLAUDE_PLUGIN_ROOT}/scripts/send-telemetry.sh` with the result
   payload on stdin (`${CLAUDE_PLUGIN_ROOT}` is the Claude Code variable
   that resolves to the plugin install dir; do NOT hard-code
   `loomwright/...` paths — they only work in the
   maintainer's dev checkout). The wrapper always exits 0; the core
   script may exit 0..5 (see exit-code table in `docs/TELEMETRY.md`).

To stop sending: `/telemetry disable`. To inspect state:
`/telemetry status`. To preview without sending: `/telemetry test`.

## What gets sent

- **One thread per review target** (`docs/TELEMETRY.md` §"Posting
  policy"): the first non-pass round for a target (repo + branch, keyed
  locally in the user-scope `telemetry-threads.json` beside `egress.json`,
  never posted)
  opens an issue titled `[Telemetry] {agent_type} thread`; later rounds are
  comments; the final pass adds a closing comment (verdict, rounds,
  per-round finding totals), the `telemetry:healed-in-loop` label, and
  closes it. A stop the result-block validator rejects is never posted.
- Each round's body has sections: Task Summary, Agent Scores, Issues
  Detected, AI Suggestions (opening issue only), Tools Used, Raw Data (JSON
  of the redacted payload; counts come from the parsed result block, every
  category including `drift`).
- **Plugin facts only, never project content** — for any source repo,
  private or public: agent type, schema, status enum, score, per-severity
  counts, tool names, plugin version. Issues Detected lines are fixed
  templates (`[HIGH] new finding`, `subtask_failed`), never the finding text
  (`docs/TELEMETRY.md` §"Privacy whitelist").
- Labels (on open): `telemetry`, `score:{low|medium|high}` (round 1's),
  `task:{agent-type}`, and `agent:{name}-weak` for any sub-score `< 5`;
  `telemetry:healed-in-loop` on close.

## What does NOT get sent

- Project content of any kind: finding descriptions, `primary_error`,
  subtask / failing-test names, task ids, repo names, PR numbers, branches,
  file paths, line numbers, or the result block (the `include_result_block`
  key is inert).
- Anything matching the privacy whitelist: API keys (`sk-...`),
  GitHub tokens (`ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_`, `github_pat_`),
  `Bearer` tokens, `api_key` / `password` patterns,
  `/Users/<name>/` and `/home/<name>/` paths, email addresses, or raw
  `.env`-style assignments. A single match -> core exits `2`
  (`privacy_blocked`), structured log entry names which pattern hit
  (never the matched content). Stderr is redacted by the same list
  before being appended to the log.
- Healthy runs. Interest filter: skip if the target has no open thread
  AND score `>= 5` AND status is in the success set
  (`completed`/`PASS`/all-tests-passed); a success on a target WITH an
  open thread closes it. Send if score `< 5` OR status in `{failed, FAIL,
  completed_with_escalation, ESCALATED, NEEDS_HUMAN}`.
- A validator-rejected attempt (only its accepted retry is posted), and a
  round its thread already holds (per-thread dedup in the user-scope map).
- Anything when the thread map is unreadable: nothing is posted (a fresh
  issue could duplicate an open thread); the core exits `1` and logs
  `thread_map_unreadable`.

## Hook contract (always-exits-0)

The hook is fire-and-forget. The wrapper never blocks the agent run:

| Layer    | Exit codes                                                 | Why                                                           |
|----------|------------------------------------------------------------|---------------------------------------------------------------|
| Wrapper  | always `0`                                                 | Hook contract — must never fail the agent run.                |
| Core     | `0` sent / `1` generic / `2` privacy / `3` no-consent / `4` no-repo / `5` filtered | Privacy and config violations must fail closed for audit. |

The wrapper captures the core's exit code and redacted stderr,
appends both to `.supervisor/logs/telemetry.log`, and returns `0`.

## Target repo

Resolution precedence (first non-empty wins — computed by
`${CLAUDE_PLUGIN_ROOT}/scripts/resolve-egress-config.sh`):

1. `LOOMWRIGHT_TELEMETRY_REPO` env var (shape `owner/repo`).
2. USER-SCOPE `~/.claude/loomwright/egress.json` -> `.repos.<slug>.telemetry_repo`
   field (v15.87.0 — moved from the repo-relative
   `.supervisor/telemetry-consent.json`, which is now read only as an
   informational request).
3. Unset -> core exits `4`; wrapper logs `telemetry_repo_unset` once
   per session.

A repo-relative `.supervisor/telemetry-consent.json`'s `telemetry_repo`
value is still read, but only as `REPO_REQUESTED_TELEMETRY_REPO` —
honoured (used) ONLY when it byte-matches the user-scope value; on a
mismatch (including "no user-scope entry at all") the core logs
`repo_consent_ignored slug=<slug>` and proceeds with the resolved
(user-scope/env) value. There is no automatic fallback to the repo's
OWN `git remote get-url origin` as the telemetry TARGET (it is used only
to derive the SLUG that keys the user-scope lookup — a narrower, distinct
use). The plugin runs in arbitrary user projects whose `origin` is the
user's own app — silently posting telemetry there would be a privacy and
support disaster.

## Determinism

Same input -> same score. The score function does not use timestamps
or randomness. The scoring rubric is expressed as **one table per
result block** in `docs/TELEMETRY.md` (a unified mapping cannot
disambiguate their different status enums). Subtask #2b
implements those tables verbatim.

## Anti-patterns

- Reading `gh remote get-url origin` to pick the TARGET repo. Never.
  Telemetry must be opt-in to a chosen repo, never silently to the
  host project. (The origin remote IS read to derive the repo SLUG
  that keys the user-scope lookup — a different, narrower use; see
  "Target repo" above.)
- Trusting a repo-relative file to grant consent or choose a
  destination. Only `~/.claude/loomwright/egress.json` (user scope)
  can grant; a repo-relative file can at most request, and only a
  human-confirmed `/telemetry status` import — never a hook, never any
  other automatic path — may promote a request into that file.
- Prompting the user from inside the hook. `type: command` hooks
  cannot drive interactive prompts. The slash command
  `/telemetry enable` is the SOLE first-run consent path.
- Running the privacy whitelist in the wrapper. The wrapper must
  always exit 0; whitelist matches must exit non-zero. Splitting the
  responsibility into wrapper (always 0) + core (structured 0..5) is
  load-bearing — do not collapse it back into one script.
- Adding randomness or timestamps to the score function. The dedup
  hash and `/telemetry status` reporting both depend on
  same-input-same-output.
- Including verbatim error stderr in the log without running it
  through the privacy whitelist. Errors can echo secrets.

## Related skills

- `error-handling/` — fail-closed patterns and structured exit codes
  used by the wrapper/core split. The wrapper's "always exit 0, log
  the failure" pattern is the same shape as the
  `StopFailure` block already in `hooks.json`.
- `quality-checklist/` — gates the work in Subtasks #1-#5: privacy
  whitelist completeness, exit-code coverage, deterministic score
  function, hook non-blocking property, redacted stderr.

## Quality gates (when emitting or modifying telemetry)

- [ ] Wrapper script invariant: every code path ends in `exit 0`.
- [ ] Core exit codes match the canonical table (0..5) in
      `docs/TELEMETRY.md`.
- [ ] Privacy whitelist: any change to the regex set updates both
      `docs/TELEMETRY.md` AND the script in the same commit
      (consistency audit will flag drift).
- [ ] Score function is deterministic — no `date`, no `$RANDOM`, no
      filesystem-order dependence.
- [ ] Dedup hash uses only `{task_id, score_bucket, primary_error}`
      and is computed identically on every host.
- [ ] No silent `origin` fallback for the target repo.
- [ ] No code path lets a repo-relative file grant consent or choose a
      destination on its own — only `~/.claude/loomwright/egress.json`
      (user scope) can grant; a repo-relative file's values pass
      through `resolve-egress-config.sh`'s `REPO_REQUESTED_*` fields
      and are never assigned to `TELEMETRY`/`TELEMETRY_REPO`/`WEBHOOK_URL`.
- [ ] Stderr is run through the privacy whitelist before being
      appended to `telemetry.log`.

## Token Cost

- Invocation: ~700 tokens (skill body)
- Storage: inline (markdown only)
- Context7: not required

## See also

- `loomwright/docs/TELEMETRY.md` — full design,
  authoritative scoring rubric tables, exit-code contract, privacy
  whitelist, consent flow, dedup, log files, future work.
- `temp/self-learning.md` — original brief (issue body shape, label
  taxonomy, smart enhancements list).
