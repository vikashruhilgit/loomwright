---
name: pr-postmortem
description: Inline, READ-ONLY post-hoc analysis protocol for `/pr-postmortem <pr-url>` — gathers an existing PR's review/churn signals via pr-postmortem-gather.sh, categorizes each evidenced review round into one of 6 root-cause classes, attributes it to a flow stage, prints a human-readable root-cause report, and appends one fail-safe POSTMORTEM_RESULT trend line to .supervisor/postmortem/results.jsonl. Use when implementing or invoking the `/pr-postmortem` command.
allowed-tools: [Read, Bash]
version: "1.3.0"
lastUpdated: "2026-06-13"
---

# PR Postmortem Skill

The **single source of truth** for the `/pr-postmortem <pr-url>` workflow. This is a **reference contract** skill (markdown prose, NOT executable code), in the same spirit as `skills/autonomous-loop/SKILL.md` and `skills/review-heal/SKILL.md`. The `/pr-postmortem` command (`commands/pr-postmortem.md`) is a thin inline shell that points here as its authority.

The goal: after an agent-generated PR has absorbed multiple rounds of post-PR review-and-fix, ask **"why did this PR need back-and-forth?"** and bucket each round into a reproducible root-cause class — so the churn becomes a measurable trend instead of anecdote. The accumulated trend file (`.supervisor/postmortem/results.jsonl`) is the **seed corpus for a future synthetic eval harness** (the deferred M2b part-2b headless-`claude` evaluator described in `docs/SPIKES/SYSTEM_TWIN_ROADMAP.md`).

---

## Hard Invariants

1. **READ-ONLY on the analyzed repo.** The workflow runs `gh pr view` plus a fail-safe `gh api repos/{owner}/{repo}/issues/{n}/comments` fetch (both read-only) through the gather script and reasons inline. It NEVER writes to, branches, commits to, or comments on the analyzed PR or its repo.
2. **Inline on the main thread.** No sub-agents are spawned (no `Task`), no extra model/API calls beyond the main thread's own reasoning (the one exception is the opt-in `postmortem_classifier` seat under Step 3, used only when routing config names it). Categorization is done by the main thread reading the gathered JSON.
3. **The ONLY write is the trend append** — exactly one JSONL line to `.supervisor/postmortem/results.jsonl` under the *current working* `.supervisor/`, never the analyzed repo. The append is **jq-built (injection-safe), fail-safe, and MUST NEVER crash the command.**
4. **Graceful on unavailable.** If the gather script returns `{"status":"unavailable",...}`, print one clear line and exit — no partial trend write, no stack trace.
5. **`${CLAUDE_PLUGIN_ROOT}` for the gather script.** Always invoke it as `${CLAUDE_PLUGIN_ROOT}/scripts/pr-postmortem-gather.sh` — the canonical Claude Code variable that resolves to the plugin install dir at runtime. Never use a repo-relative `loomwright/...` path; that only resolves for the maintainer (documented invariant in CLAUDE.md).

---

## The 6 Root-Cause Classes

Each categorized review round is assigned **exactly ONE** class (a round with no concrete evidence is not categorized at all — Step 3 omits it). Definitions are crisp so categorization is reproducible across runs:

| Class | Definition (assign when the round's evidence shows…) |
|---|---|
| `plan_gap` | The brief/plan itself was incomplete or wrong — a requirement, acceptance criterion, or edge case was never specified, so the implementation faithfully built the wrong/partial thing. The reviewer is pointing at *missing intent*, not a coding mistake. |
| `missing_context` | The implementation was reasonable given what the worker saw, but it lacked context that existed elsewhere in the codebase (an existing helper, a sibling module's pattern, a prior decision). Reviewer says "we already have X" / "this duplicates Y" / "see existing Z". |
| `convention_mismatch` | The code works but violates a project convention, style, naming, structure, or doc-currency rule (e.g. count claims, lint, formatting, import order, frontmatter keys). Reviewer is enforcing *how we do things here*, not correctness. |
| `execution_bug` | A genuine defect in the produced code — wrong logic, off-by-one, null/falsy coercion, a broken branch, an unhandled case, a typo that changes behavior. The intent and context were fine; the code is wrong. |
| `quality_gap` | Non-defect quality shortfalls: missing tests, missing error handling, weak validation parity, missing branch coverage, inadequate logging — the code is correct but under-hardened. (Distinct from `execution_bug`: nothing is *wrong*, something is *missing*.) |
| `scope_too_large` | The PR tried to do too much at once, making review hard and churn likely — the reviewer asks to split, descope, or the round exists mostly because the diff was sprawling. Size/`changed_files`/`additions` are the dominant signal. |

### Optional `self_heal_miss` flag (boolean, per round)

Set `self_heal_miss: true` when the round is something **Supervisor Phase 4.5 self-heal should have caught but didn't** — i.e. the finding falls in any class of the repo-agnostic Self-Heal Miss-Class Checklist — `skills/quality-checklist/SKILL.md` §"Self-Heal Miss-Class Checklist" is the authority for the class list (not restated here, so a class added there applies here unchanged). These rounds are the highest-signal entries for hardening self-heal. Default `false` when unsure.

### Optional `dismissed_then_raised` flag (boolean, per round — dismissed-findings-01)

**Not a 7th root-cause class.** `categories[]`'s `class` field has NO closed JSON-schema enum in `docs/RESULT_SCHEMAS.md` §POSTMORTEM_RESULT — the 6 classes above are narrative-documented here, in this skill, not enum-validated — so this signal is an ADDITIVE PER-ROUND BOOLEAN, mirroring `self_heal_miss` exactly, never a new string value for `class`.

Set `dismissed_then_raised: true` when a finding the drain or Phase 4.5 self-heal **dismissed** on an earlier round (`gather.dismissed_findings[]`, populated by `pr-postmortem-gather.sh` from the `<!-- loomwright:dismissed round=<n> -->` marker comments — see Step 2 below) later reappears, in substance, in a **HUMAN-authored** review comment or thread on this same PR (`review_comments[]` entries whose author does not look like a review bot). The match is a **normalised substring match**: lowercase both texts, collapse internal whitespace, and check whether the dismissed finding's text (or a clearly-recognizable core phrase of it) appears inside the human comment's text — an exact-string requirement would miss trivial rephrasing; a bare keyword match would over-trigger, so use judgment on borderline cases and prefer `false` when the match is not clearly the SAME finding. Default `false` when `gather.dismissed_findings` is empty or no human comment references any dismissed item.

When `dismissed_then_raised: true`, attribute `flow_stage: self_heal` (a dismissal a human later re-raised is exactly the class of signal `self_heal` already covers below — the automated loop's own validate-then-fix judgment was wrong, whether that judgment ran in the drain or in Phase 4.5). This is its own root-cause signal distinct from `self_heal_miss`: `self_heal_miss` flags a finding self-heal *never saw*; `dismissed_then_raised` flags a finding self-heal *saw, judged stale/invalid/already-addressed, and was wrong about* — a sharper, higher-confidence miss because the loop's own reasoning is on record (`gather.dismissed_findings[].reason`) and demonstrably contradicted by the later human comment.

### Optional `approach_challenged` flag (boolean, per round)

**Not a 7th root-cause class.** For the same reason as `dismissed_then_raised` above, this signal is an ADDITIVE PER-ROUND BOOLEAN, mirroring `self_heal_miss` exactly, never a new string value for `class`.

Set `approach_challenged: true` when the round's evidence questions the chosen approach, library, tool or mechanism rather than the code's correctness — the reviewer proposes a different way, not a fix. Typical phrasing: "why not …", "use X instead", "already provides", "simpler to", "reinvent", "the platform / SDK / library / harness already". The `class` is UNCHANGED — one of the six, by the finding's own language (typically `missing_context` or `plan_gap`) — and so is `flow_stage` (typically `launch_pad`, where the approach was chosen). A correctness question that happens to use the phrase ("why not null-check here?") is not a challenge to the approach. **Mixed rounds count:** a round is flagged when ANY of its findings challenges the approach, even alongside correctness findings — the rework that finding caused is approach-caused, whichever finding sets the `class`. Default `false` only when it is genuinely unclear whether any finding challenges the approach; `false` on every round where the check did not trigger, never omitted. For ledger lines written before this flag existed, `scripts/postmortem-approach-baseline.sh` prints a labelled phrase-match guess and never writes it back.

### Flow-stage attribution (per round)

Attribute each round to the stage of the agent flow where the root cause was introduced:

| Stage | Assign when… |
|---|---|
| `launch_pad` | Root cause is upstream planning — `plan_gap`, or a `scope_too_large` that a better-scoped brief would have prevented. |
| `worker` | Root cause is in implementation — `execution_bug`, `convention_mismatch`, `missing_context`, or a `quality_gap` a worker should have covered. |
| `self_heal` | The round is a `self_heal_miss` — Phase 4.5 had the integrated diff and should have caught it. |
| `unknowable` | Reserved for a round that HAS a concrete finding (a reviewer comment naming a defect, or a fix headline naming what changed) whose stage still cannot be told from the evidence. Prefer this over guessing a stage. It is NOT the bucket for a round with no concrete finding at all — such a round is omitted (Step 3), never classified `unknowable`. |

---

## Protocol (inline, in order)

### Step 1 — Parse input
Accept a PR URL (`https://github.com/OWNER/REPO/pull/N`) or the short form `OWNER/REPO#N`. Pass the raw argument straight to the gather script — input validation lives there (it emits `{"status":"unavailable","reason":"bad_input"}` on a malformed reference).

### Step 2 — Run the Subtask-1 gather script
```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/pr-postmortem-gather.sh" "<input>"
```
Run it as that plain command and read the object it prints (called `GATHERED` below). Never capture it with `VAR="$(…)"`: the drain's postmortem session runs under a pinned allowlist that denies any command line carrying a `$` (see Step 5). The script emits exactly ONE JSON object on stdout and always exits 0. Two shapes:

- **Success** (NO `status` field): `{ repo, number, title, agent_generated_guess, additions, deletions, changed_files, commits:[{headline,is_review_fix}], review_rounds, review_rounds_source, review_comments:[{author,snippet}], ci_checks:[{name,state}], dismissed_findings:[{round,finding,reason,source}] }`.
- **Unavailable**: `{"status":"unavailable","reason":"<slug>"}` (slugs: `jq_unavailable`, `gh_unavailable`, `bad_input`, `pr_inaccessible`, `normalize_failed`).

**`dismissed_findings` (dismissed-findings-01, additive):** the itemised `<!-- loomwright:dismissed round=<n> -->` marker comments the `--until-mergeable` drain and Phase 4.5 self-heal post on the analyzed PR (`skills/review-heal/SKILL.md` §"Dismissed-findings marker comment") — `[]` when the PR carries none. Consumed by the `dismissed_then_raised` signal above; NOT itself a review round and never counted toward `review_rounds`.

**`review_rounds` counts three signals** (MAX of the three): review-fix commit headlines (the narrow phrase set — whose `address(es)? review` alternative accepts an optional intervening "code" since v14.23.3, covering "address code review findings …" headlines the adjacency requirement missed on a private downstream repo — plus the two explicit anchored forms `pr #N review` / `review #N` — word-bounded, so "preview #2" never matches; the PR's first commit never counts as a review-fix, whatever its subject says, because `commits[0]` is the oldest commit on the current head, normally the one that opened the PR (after a force-push or squash it can postdate a review — a bounded miss, since `review_rounds` is a MAX) — so `commits[0].is_review_fix` is always `false`), formal churn-review submissions, and **bot-authored issue-comment review rounds** — a comment whose author looks like a review bot (login `claude`, `github-actions*`, or any `*[bot]`) and whose body carries a review marker (a word-bounded review STEM — "review", "reviewed", "reviewer(s)", "reviewing", "reviews" — or "finding(s)" ANYWHERE in the body; widened in v14.23.2 from the heading-anchored form because bot comments in that shape open with `## Overview` and mention review only in running text, and widened again in v15.76.1 from the bare lexeme after a PR #223 bot comment opening "Reviewed <sha>. … Two minor findings" was dropped; still word-bounded so "Deploy Preview"/"previewed" never match), followed by at least one later push (comment `created_at` vs commit `committedDate`). The third signal covers repos whose review feedback arrives as CI-workflow comments (e.g. `claude[bot]` from a claude-review workflow) instead of GitHub review objects — the mode that previously reported `review_rounds: 0` despite real churn. `review_rounds_source` names the dominant signal (`fix_commits` | `formal_reviews` | `bot_comments` | `none`; ties resolve in that order). The issue-comments fetch is fail-safe and bounded to a single `?per_page=100` page: if it errors, the gather degrades to the two legacy signals, and hostile-typed comment fields degrade element-locally — never an unavailable emit, never a non-zero exit. Known bounded over-count: an all-clear closer ("recommend merge") followed by any later commit (housekeeping, version bump, rebase) books one phantom bot round — accepted noise for a trend-only signal (`review_rounds` is a MAX); a phrasing-based negative anchor on closers was considered and rejected as brittle.

Detect the unavailable shape by reading the object: when it has `"status": "unavailable"`, print
`pr-postmortem: PR data unavailable (<reason>) — nothing to analyze. No trend line written.` with its `reason`
and stop. This is Invariant 4: clear one-liner, graceful exit, NO partial trend write.

### Step 3 — Categorize each review round
For each review round / review-fix signal that has concrete evidence (driven by `review_rounds`, the `review_comments[]` bodies, and the `is_review_fix` commits), the main thread assigns:
- exactly one **class** from the 6 above,
- the optional **`self_heal_miss`** boolean,
- the optional **`dismissed_then_raised`** boolean (dismissed-findings-01),
- the optional **`approach_challenged`** boolean,
- a **`flow_stage`** from the 4 above,
- a short **evidence snippet** (the review-comment snippet or review-fix commit headline that justifies the call).

Categorization heuristics (reproducible, evidence-first):
- Read the `review_comments[].snippet` text — the language usually maps directly to a class (e.g. "already have"/"duplicates" → `missing_context`; "split this PR"/"too big" → `scope_too_large`; "missing test"/"no error handling" → `quality_gap`; "this is wrong"/"breaks when" → `execution_bug`; "naming"/"style"/"count is stale" → `convention_mismatch`; "we never specced"/"requirement missing" → `plan_gap`).
- If `review_rounds` exceeds the number of usable comment snippets, attribute each residual round from a concrete `is_review_fix` commit headline when one exists (the headline names what was fixed — classify from it like any other evidence). A residual round with no concrete finding — e.g. a bot verify/all-clear comment where the only evidence is that "a push followed" — has nothing to classify: OMIT it from `categories[]` and from the `flow_stages` tally. Never classify such a round `flow_stage: unknowable` with a best-fit class: that books a guess as a ledger entry, and enough of them cross `propose-work.sh`'s threshold as a non-actionable candidate (churn-ledger PR #47 rounds 1, 2, 3, 5). `unknowable` stays reserved for a round that has a concrete finding whose stage cannot be told (flow-stage table above).
- **`review_comments[]` is a superset of the rounds — never derive the round count from it.** The gather script intentionally includes approval-bodied reviews (e.g. an `APPROVED` "LGTM after fix") AND review-shaped bot issue comments (including a final all-clear comment with no follow-up push, which is correctly not a round) in `review_comments[]` as context, but only `review_rounds` counts as rounds. Categorize at most `review_rounds` rounds; a round with no concrete evidence is omitted (previous bullet), so `categories[]` may hold fewer entries than `review_rounds`. Treat surplus comment snippets (approvals, follow-up acknowledgements, post-final-push bot comments) as evidence/context only.
- When `review_rounds_source` is `bot_comments`, the per-round evidence usually lives in the bot-comment snippets (`review_comments[]` entries from a review-bot author — login `claude`, `github-actions*`, or any `*[bot]`) — read those first, then fall back to commit headlines.
- Apply the Self-Heal Miss-Class Checklist to set `self_heal_miss` (and thereby lean `flow_stage: self_heal`) where the evidence matches one of its classes.
- **`dismissed_then_raised` (dismissed-findings-01):** when `gather.dismissed_findings` is non-empty, before finalizing each round check whether its evidence (the `review_comments[]` snippet, restricted to HUMAN-authored entries — i.e. NOT a review-bot login) contains, via normalised substring match (see the flag's own definition above), the text of any `dismissed_findings[]` item. When it does, set `dismissed_then_raised: true` and `flow_stage: self_heal` on that round — the class assignment (one of the 6 above) is UNCHANGED, still driven by the finding's own language exactly as every other round; only the flow-stage attribution is forced to `self_heal`, because a re-raised dismissal means the loop's own validate-then-fix judgment (not the underlying code defect's nature) is what needs fixing.
- **`approach_challenged`:** set it `true` on a round where any finding proposes a different approach, library, tool or mechanism instead of a fix, even when the round's other findings are correctness fixes (the phrasing in the flag's own definition above, e.g. "why not use X" / "the SDK already provides this"); assign the class and `flow_stage` exactly as for any other round.

**Seat routing.** Step 3's categorization is the `postmortem_classifier` seat: run `resolve-routing.sh seat postmortem_classifier` and follow `docs/PROVIDER_ROUTING.md` §"Routed seat protocol". On `PROVIDER=claude` Step 3 runs inline as written, unchanged. On another provider only the categorization goes out (the gathered JSON in, `categories[]` back, checked for the role marker); the gather script, the Step 4 report and the Step 5 trend append stay on the main thread. On a non-`ok` result or failed check, Step 3 runs inline and one `seat_routing postmortem_classifier provider=<p> reason=<r>` line is logged.

### Step 4 — Print the categorized root-cause report
Human-readable, to stdout. Include:
- **PR identity:** `repo#number — title`, and `agent_generated_guess`.
- **Size:** `additions`/`deletions`/`changed_files`.
- **review_rounds** total.
- **Per-round lines:** `round N: class=<class>  self_heal_miss=<bool>  approach_challenged=<bool>  flow_stage=<stage>  evidence="<snippet>"` — one per categorized round, printed literally in this plain-text form with `true`/`false` values; **never render the rounds as a Markdown table** or any other layout (a table loses the `key=value` tokens); when Step 3 omitted any no-evidence rounds, say how many (e.g. `2 of 5 rounds omitted: no concrete finding`) so the gap between `review_rounds` and the listed rounds is explained, not silent.
- **Root-cause narrative:** 2–4 sentences answering *why this PR needed back-and-forth* — the dominant class, whether self-heal should have caught it, and the stage most implicated.

### Step 5 — Append exactly ONE POSTMORTEM_RESULT trend line (fail-safe)
Append-only, jq-built, best-effort, through ONE script: `scripts/pr-postmortem-append.sh` reads the gather object on stdin, stamps `ts` and `plugin_version` itself, builds the line with a single `jq` (the object below), creates `.supervisor/postmortem/` and appends with `>>`. It always exits 0 and prints one line (`trend line appended`, or a `trend append failed (best-effort)` / `PR data unavailable` / `jq unavailable` warning, nothing written). The report from Step 4 is already printed, so the append is genuinely best-effort.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/pr-postmortem-gather.sh" "<input>" | bash "${CLAUDE_PLUGIN_ROOT}/scripts/pr-postmortem-append.sh" --categories '<CATEGORIES_JSON>' --self-heal-misses <SELF_HEAL_MISSES> --approach-challenges <APPROACH_CHALLENGES> --flow-stages '<FLOW_STAGES_JSON>' --summary '<SUMMARY>'
```

Write that one command line with every `<…>` replaced by its literal value, single-quoted where shown. **No `$`, backtick or single quote anywhere on the line** (rephrase a summary or evidence text that holds one): the drain starts this command in a headless session whose pinned allowlist (`dispatch-pr-postmortem.sh` PERMISSIONS) admits the two scripts by path and never pre-approves a line carrying a `$` — so no `VAR=…`, no `$(…)`, no `"$CATEGORIES_JSON"`. The gather runs again here (a read): the trend line is built from the gather object, never from text the main thread retyped.

The script's jq object (repo, number and the provenance fields by field access on the gather object; everything else through `--arg` / `--argjson`):

```
{
  schema_version: 1,
  ts: $ts,
  repo: .repo,
  number: .number,
  agent_generated_guess: .agent_generated_guess,
  review_rounds: .review_rounds,
  additions: .additions,
  deletions: .deletions,
  changed_files: .changed_files,
  categories: $categories,
  self_heal_misses: $self_heal_misses,
  approach_challenges: $approach_challenges,
  flow_stages: $flow_stages,
  summary: $summary,
  plugin_version: $plugin_version,
  pr_url: .pr_url,
  branch: .branch,
  changed_paths: .changed_paths,
  brief_path: null,
  job_path: null
}
```

Where the main thread builds, before the command (each a literal on the command line):
- `CATEGORIES_JSON` — a JSON array of per-round objects `[{round, class, self_heal_miss, dismissed_then_raised, approach_challenged, flow_stage, evidence}]`, one per CATEGORIZED round (at most `review_rounds`; a round Step 3 omitted has no entry), written as compact JSON; an `evidence` snippet is your own short paraphrase, never pasted PR text, and holds no `$`, backtick or single quote. The script refuses (writes nothing) a value that is not a JSON array. `dismissed_then_raised` (dismissed-findings-01) and `approach_challenged` are additive here exactly like `self_heal_miss` — `false` on every round where the check did not trigger, never omitted.
- `SELF_HEAL_MISSES` — integer count of rounds with `self_heal_miss: true`.
- `APPROACH_CHALLENGES` — integer count of rounds with `approach_challenged: true` (`0` when none).
- `FLOW_STAGES_JSON` — object tallying rounds per stage, e.g. `{"launch_pad":1,"worker":2,"self_heal":0,"unknowable":0}` — tallied over the `CATEGORIES_JSON` entries, so an omitted round is counted in neither: the sum of the `flow_stages` values equals the length of `categories[]`, which keeps `build-floor.sh`'s `flow_stage_counter_disagreements` compare clean for `/pr-postmortem` lines. Always emit all four keys (`0` when unused).
- `SUMMARY` — the one-line root-cause narrative (plain string, passed via `--arg`).

**Injection safety:** every value flows through `--arg`/`--argjson` inside the script; the analyzed PR's repo/title/number come straight off the gather object on its stdin via field access (`.repo`, `.number`, …). No PR text is ever concatenated into a JSON string.

**Provenance fields (additive, Learning Loop Phase 4 — advisory only, never gates):** `pr_url`, `branch`, and `changed_paths` are sourced jq-natively off the gather object (the gather now emits them — `.pr_url` / `.branch` / `.changed_paths`, each already `null`/`[]`-tolerant at the gather), so no extra interpolation is introduced. `brief_path` and `job_path` are best-effort and typically **unknowable** for an arbitrary external PR — they default to `null` literals (never invent paths). A future enrichment may populate them when the analyzed PR maps to a local `.supervisor/jobs/done/` brief; until then `null` is the correct, honest value. All five are **additive, optional**; old corpus lines without them remain valid and `schema_version` stays `1`.

---

## POSTMORTEM_RESULT trend-line schema (`schema_version: 1`)

One JSON object per line in `.supervisor/postmortem/results.jsonl`:

| Field | Type | Notes |
|---|---|---|
| `schema_version` | int | `1` |
| `ts` | string | UTC `YYYY-MM-DDTHH:MM:SSZ` |
| `repo` | string | `owner/repo` (from gather) |
| `number` | int | PR number (from gather) |
| `agent_generated_guess` | bool | best-effort agent-PR heuristic (from gather) |
| `review_rounds` | int | from gather |
| `additions` / `deletions` / `changed_files` | int | size (from gather) |
| `categories` | array | per-round `[{round, class, self_heal_miss, dismissed_then_raised, approach_challenged, flow_stage, evidence}]`, one per categorized round — may hold fewer entries than `review_rounds` (no-evidence rounds are omitted, Step 3) — `dismissed_then_raised` (dismissed-findings-01) and `approach_challenged` are **additive**; absent in lines written before each flag existed, which remain valid — `schema_version` stays `1` |
| `self_heal_misses` | int | count of rounds flagged `self_heal_miss` |
| `approach_challenges` | int | **additive, optional** — count of rounds flagged `approach_challenged`; absent in older lines, which remain valid — `schema_version` stays `1` |
| `flow_stages` | object | tally per stage `{launch_pad, worker, self_heal, unknowable}` over `categories[]` — its values sum to `categories[]`'s length (omitted rounds appear in neither) |
| `summary` | string | one-line root-cause narrative |
| `plugin_version` | string | **additive, optional** — plugin version at analysis time, read defensively from `${CLAUDE_PLUGIN_ROOT}/.claude-plugin/plugin.json` via jq (`"unknown"` fallback); absent in older lines, which remain valid — `schema_version` stays `1` |
| `pr_url` | string \| null | **additive, optional** — PR URL (from gather `.url // null`); absent in older lines, which remain valid — `schema_version` stays `1` |
| `branch` | string \| null | **additive, optional** — PR head branch (from gather `.headRefName // null`); absent in older lines, which remain valid — `schema_version` stays `1` |
| `changed_paths` | array | **additive, optional** — changed file paths (from gather `[(.files // [])[].path]`, `[]` when absent); absent in older lines, which remain valid — `schema_version` stays `1` |
| `brief_path` | string \| null | **additive, optional** — local `.supervisor/jobs/done/` brief path when the PR maps to one; `null` by default (unknowable for an external PR — never invented). A future enrichment may populate it; absent in older lines, which remain valid — `schema_version` stays `1` |
| `job_path` | string \| null | **additive, optional** — local job-file path when known; `null` by default (unknowable for an external PR — never invented); absent in older lines, which remain valid — `schema_version` stays `1` |

This file is **append-only** and the **seed corpus for the deferred synthetic eval harness**. It is never read back **by this skill** (write-only trend) — though a separate advisory reader, `scripts/read-postmortem.sh` (Learning Loop Phase 4), now consults it for prior-churn hints — and lives under the current working `.supervisor/`, never the analyzed repo.

---

## Failure Modes (all fail-safe — command always exits 0)

| Situation | Behavior |
|---|---|
| Gather returns `unavailable` | Print one line with the reason; exit 0; NO trend write. |
| `jq` missing at append time | Print one best-effort warning; skip append; exit 0 (report already printed). |
| `mkdir`/`>>` fails (read-only fs, perms) | The append script prints one best-effort warning and exits 0. |
| A `--categories` / `--flow-stages` value that is not the JSON type named, or a count that is not a whole number | The append script writes nothing, prints one best-effort warning and exits 0. |
| Thin evidence for a round (no concrete finding — e.g. a bot verify/all-clear comment and only "a push followed") | Attribute it from a concrete `is_review_fix` headline when one exists; otherwise omit it from `categories[]` and `flow_stages` and say so in the report — never classify it `flow_stage: unknowable`, never invent reviewer intent. |

## See Also

- `loomwright/scripts/pr-postmortem-gather.sh` — the read-only gather script whose single JSON object this protocol consumes.
- `loomwright/commands/pr-postmortem.md` — the thin inline command shell that points here.
- `loomwright/scripts/pr-postmortem-append.sh` — the one writer of the trend line (Step 5).
- `loomwright/scripts/run-eval.sh` — the `record_result` append-only JSONL pattern the append script mirrors.
- `loomwright/skills/quality-checklist/SKILL.md` — the Self-Heal Miss-Class Checklist used to set `self_heal_miss`.
