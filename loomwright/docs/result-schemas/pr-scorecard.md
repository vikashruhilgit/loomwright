## PR_SCORECARD

The card `scripts/pr-scorecard.sh` builds for one Loomwright-opened PR: a marker line, a one-line internal header, one row per signal Loomwright already records (merge-gate outcome line, risk class, rubric, `/verify`, review rounds, tokens), and a `PR_SCORECARD` machine block. `build` prints it; `post` upserts it as one PR comment. The script's header is the code-level authority for its calls and stderr codes; this file is the contract for the card, the block's fields and the rules that fill them.

**Naming.** This is the **PR scorecard**. It is not the **feature scorecard** (`scripts/build-feature-scorecard.sh`, `docs/feature-scorecard.json`, `/insights` §"Feature scorecard", `/propose --from-scorecard`), which scores the plugin's own optional features and is never posted on a PR. Prose, the schema heading, the marker and the script name all say "PR scorecard" or `pr-scorecard`, never bare "scorecard".

> **Not a hook-validated result block.** A script's stdout and a PR comment body. No hook validates it.

**Advisory only.** The card states facts already recorded elsewhere. It is not a merge decision, carries no score, percentage, grade, rank or badge, changes no `heal_decision`, blocks nothing and merges nothing. It never runs the merge gate, never re-derives, lists or counts a gate condition, and never edits the PR's title, body or state.

**Fail-SAFE.** Every refusal, `gh` failure, missing `jq` or render failure prints ONE stderr line `pr-scorecard: <code> — <detail>` and exits 0, with no card printed and nothing posted (no half-built card). A signal that cannot be read is shown as its named status, never as `0`, `false`, `pass` or blank. Usage errors exit 2.

**Versioning.** `schema_version: 1`. A new field or a new status is additive and keeps the version (`schema-versioning.md`). A client must ignore fields it does not know. The block never carries a `header` field: the header is a rendering of the block, never data.

### Calls

```
bash "<plugin root>/scripts/pr-scorecard.sh" build <pr_url> [--root <dir>]
bash "<plugin root>/scripts/pr-scorecard.sh" post  <pr_url> [--root <dir>]
```

`<pr_url>` is `https://github.com/<owner>/<repo>/pull/<n>` (a trailing `/` is dropped); anything else is refused `bad_pr_url`. `--root` names the checkout whose `.supervisor/` is read and whose git repo the risk classifier diffs; without it the root is run-root.sh's `lw_run_root` (as `read-token-ledger.sh` resolves it), else the working directory. `gh` is `LOOMWRIGHT_GH_BIN` when set, `jq` is `LOOMWRIGHT_JQ_BIN` when set. `LOOMWRIGHT_HOST_MODE=1` is refused `host_mode_unsupported`. Nothing calls `post` automatically.

`build` is read-only: its one `gh` call is `gh pr view <pr_url> --json headRefOid,headRefName,baseRefName`. A PR whose head or base cannot be read is refused `gh_pr_view_failed` (the card always names the head it was built on).

**Loomwright-opened check.** The URL must be named by a joined `session_end.pr_url`, a `pr_created` event under `.supervisor/logs/`, or an `/automate` run file's `## Current` / `## Progress` (rules below). Otherwise one `not_loomwright_pr` stderr line, no card, exit 0.

### Card layout

1. Line 1 is exactly `<!-- loomwright:pr-scorecard -->`, no leading whitespace. The default marker filter of `classify-bot-review.sh` (`<!-- loomwright:` prefix) drops the card, so it is never counted as review feedback.
2. Line 2 is the header (`### Header line`).
3. A blank line, then a Markdown table `| Signal | Status | Value |`, one row per signal in the order merge gate, risk class, rubric, `/verify`, review rounds, tokens. Rows are never collapsed.
4. A blank line, then the machine block (placement below).

Every recorded value rendered into the header or a row is made Markdown/HTML-inert: line breaks become a space, and `&`, `<`, `>`, `[`, `]`, backtick, `|`, `@`, `*`, `~` and `\` become HTML entities (a backslash would otherwise escape the next character and undo one of these steps), and so does every `_` in an underscore run that does not have an ASCII letter or digit on both sides (`not_run` stays as it is: an underscore between two alphanumerics can neither open nor close emphasis). An entity alone does not stop an autolink (the renderer decodes it back to text before linking), so a zero-width space (`&#8203;`) is also put inside each autolink trigger: after `#` before a digit (an issue reference), after `GH-` (any case) before a digit (an issue reference), between `www` and `.` (a bare domain), between `:` and `//` (a scheme URL) and after `@` (a mention or an email address). So a recorded value never forms a tag, a comment close, a link, an autolink, an issue reference, an image, a code span, a table cell break, a mention, emphasis or a second line. The values are shown, not interpreted. Other GitHub auto-references a renderer may add on its own (a commit SHA of this repository, for example) are not neutralised.

### Machine block placement

The block is the last part of the card:

````
<details><summary>PR_SCORECARD machine block (schema_version 1)</summary>

```json
{...one line of JSON...}
```

</details>
````

It is the card's only ` ```json ` fence, and its JSON is ONE line: extract it as the line after the line that is exactly ` ```json `. The JSON is built only with `jq` (`--arg` / `--argjson`), never by string concatenation. In that line `<`, `>`, backtick, `!`, `@` and the `(` of `](` are written as JSON `\u` escapes; they occur only inside JSON strings, so the parsed values are unchanged and the raw text carries no tag, comment close, link, image or code span.

### Fields

One object. Every field below is always present, and the block holds no other field; a value that is not known is `null` (or `[]` for a list), and the signal's `status` says why.

<!-- pr-scorecard-fields:begin — the first column is every key path of the block, objects included (`a.b` = key `b` inside object `a`) -->
| Field | Type | Meaning |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `pr_url` | string | The PR URL the card was built for |
| `head_sha` | string | The PR's live `headRefOid` at build time (the header shows its first 7 characters) |
| `head_ref` | string | The PR's `headRefName` at build time |
| `built_at` | string | UTC ISO 8601 build time |
| `joined_sessions` | array of strings | Every joined session id, in join order (`### Session join order`) |
| `signals` | object | One object per signal, keyed in row order |
| `signals.merge_gate` | object | The merge-gate row (`### Gate attribution`) |
| `signals.merge_gate.status` | string | `available` \| `not_evaluated` \| `unavailable (unrecognised gate outcome)` |
| `signals.merge_gate.line` | string \| null | The attributed gate outcome line, verbatim (`<ts> <text>`, the Progress line without its `- `) |
| `signals.merge_gate.outcome` | string \| null | `MERGE` \| `PARK` |
| `signals.merge_gate.reason_code` | string \| null | The `PARK:` reason code (`### Gate attribution`), else `null` |
| `signals.merge_gate.head_mark` | string \| null | `head unpinned` whenever `status` is `available` (no recorded gate line carries a head SHA); never `current` |
| `signals.merge_gate.run_file` | string \| null | The run file's name the line came from |
| `signals.merge_gate.conditions` | string | Always `skills/automate-loop/SKILL.md §10` — the only pointer to the gate's conditions |
| `signals.risk_class` | object | The risk-class row: `classify-risk.sh origin/<baseRefName> <headRefOid>` run on the root, no `git fetch` |
| `signals.risk_class.status` | string | `available` \| `unclassifiable` \| `unavailable (classifier output unreadable)` |
| `signals.risk_class.high_risk` | boolean \| null | `classify-risk.sh`'s `high_risk` as printed (`null` ⇒ `unclassifiable`) |
| `signals.risk_class.reasons` | array of strings | `classify-risk.sh`'s `reasons` as printed (an `unclassifiable: <reason>` entry carries the classifier's reason) |
| `signals.risk_class.base_ref` | string | `origin/<baseRefName>` — the base the classifier diffed |
| `signals.risk_class.head_ref` | string | The live head SHA the classifier diffed |
| `signals.risk_class.source` | string | Always `classify-risk.sh` — the row is the classifier's output, never a gate condition result |
| `signals.rubric` | object | The rubric row |
| `signals.rubric.status` | string | `available` \| `no rubric` \| `unavailable (no session_end)` \| `unavailable (malformed rubric_score)` |
| `signals.rubric.score` | string \| null | `N/M` from the joined `session_end.rubric_score` |
| `signals.rubric.session_id` | string \| null | The session whose `session_end` supplied it |
| `signals.verify` | object | The `/verify` row |
| `signals.verify.status` | string | Always `unavailable (no PR-attributable verify source)` (`### /verify`) |
| `signals.review_rounds` | object | The review-rounds row: two counts, each with its own status |
| `signals.review_rounds.status` | string | `available` when either part is `available`, else `unavailable (no review-round source)` |
| `signals.review_rounds.phase45_iterations` | object | Phase 4.5 iterations |
| `signals.review_rounds.phase45_iterations.status` | string | `available` \| `unavailable (no session_end)` \| `unavailable (no heal_iterations)` |
| `signals.review_rounds.phase45_iterations.value` | integer \| null | `heal_iterations` from the joined `session_end` |
| `signals.review_rounds.phase45_iterations.session_id` | string \| null | The session whose `session_end` supplied it |
| `signals.review_rounds.drain_rounds` | object | Drain rounds |
| `signals.review_rounds.drain_rounds.status` | string | `available` \| `not_run` (the ledger reads `{}`) \| `unavailable (unreadable drain ledger)` |
| `signals.review_rounds.drain_rounds.value` | integer \| null | `rounds` from `drain-rounds.sh read <pr_url>` |
| `signals.tokens` | object | The tokens row (no header slot) |
| `signals.tokens.status` | string | `available` \| `not recorded` \| `unavailable (ledger unreadable)` \| `unavailable (no joined session)` |
| `signals.tokens.total` | integer \| null | `TOTAL` summed over every joined session `read-token-ledger.sh --session <id>` could read |
| `signals.tokens.input` | integer \| null | `INPUT`, summed the same way |
| `signals.tokens.output` | integer \| null | `OUTPUT`, summed the same way |
| `signals.tokens.cache_read` | integer \| null | `CACHE_READ`, summed the same way |
| `signals.tokens.cache_create` | integer \| null | `CACHE_CREATE`, summed the same way |
| `signals.tokens.events` | integer \| null | `EVENTS`, summed the same way (`null` when no ledger was readable) |
| `signals.tokens.sessions` | array of strings | The joined sessions whose ledger was read |
| `signals.tokens.unreadable_sessions` | array of strings | The joined sessions whose ledger printed `LEDGER_UNREADABLE=1` |
| `signals.tokens.coverage` | string | What the figure leaves out (`### Tokens coverage`) |
<!-- pr-scorecard-fields:end -->

### Statuses

`available` means the value fields hold the recorded value. Every other status names why there is none: `not_run` (the drain ledger is absent, so no drain ran), `not_evaluated` (no recorded gate line is attributable to this PR), `no rubric` (the joined `session_end` records `rubric_score: null`), `not recorded` (the ledger was readable but recorded no usage), `unclassifiable` (the classifier printed `high_risk: null`), and `unavailable (<reason>)`. A status is shown verbatim. A missing or unreadable signal is never `0`, `false`, `pass` or blank; a recorded `0` (for example `heal_iterations: 0`) is a value and is `available`.

Rubric: `N/M` is accepted only as two integers with `M ≥ 1` and `N ≤ M`; anything else is `unavailable (malformed rubric_score)`. `heal_iterations` and `rounds` are accepted only as non-negative integers.

Tokens: `LEDGER_UNREADABLE=1` for every joined session ⇒ `unavailable (ledger unreadable)`; no joined session ⇒ `unavailable (no joined session)`; a readable ledger whose summed `EVENTS` is 0, or whose summed `TOTAL` is 0 (only `"proxy":true` lines, which carry no usage) ⇒ `not recorded`. No dollar figure and no estimate is ever shown.

### Gate attribution

The merge-gate row copies ONE recorded gate outcome line from an `/automate` run file's `## Progress`, verbatim, only when the run file's own text ties the line to this PR. A Progress line `- <ts> <text>` is attributed when `<text>` STARTS with one of the recorded shapes with this PR's exact URL in its URL slot:

| Shape (`<url>` = this PR's URL) | Outcome |
|---|---|
| `parked awaiting_merge <url> — gate-eval <outcome>` | `MERGE` when `<outcome>` starts with the word `MERGE`; `PARK` when it starts with `PARK: ` |
| `merge-parked <url> — PARK: <reason> (<detail>)` | `PARK` |
| `merged <url> through the merge gate (gate-eval MERGE)` | `MERGE` |

Because each shape puts a separator right after the URL, `…/pull/7` never matches a line naming `…/pull/70`. A bare `gate-eval: MERGE`, a line naming another PR, a hand-written park note, or a gate word anywhere but these slots is never attributed. Among the attributed lines of every run file the newest by `<ts>` wins. None ⇒ `not_evaluated`. An attributed line whose outcome is neither `MERGE` nor `PARK: <code>` ⇒ `unavailable (unrecognised gate outcome)`.

The **reason code** of a `PARK` is the leading run of `[A-Za-z0-9_-]` after `PARK: `: it ends at the first space, `(`, `;` or any other character outside that set, so recorded free text never reaches the header. An empty run is an unrecognised outcome.

An available gate row is always marked `head unpinned`, never `current`: no recorded gate line carries the head SHA it judged. The row never evaluates, re-derives, lists or counts a gate condition; it points to `skills/automate-loop/SKILL.md` §10 only.

### Session join order

All joins compare the PR URL by exact string equality.

1. **`session_end` events** under `.supervisor/logs/*.jsonl` whose `pr_url` equals the URL, newest `ts` first. The session id is the log file's name. The newest one supplies the rubric and the Phase 4.5 iterations.
2. **`pr_created` events** (`{event: "pr_created", ts, url, session_id}`) under `.supervisor/logs/*.jsonl` whose `url` equals the URL, in file order. The session id is the event's `session_id` (else the log file's name).
3. **`/automate` run files** under `.supervisor/automate/*.md` (those carrying the `# Automate Run:` title) that name the URL. A run file names the PR when a `## Current` line or a `## Progress` line holds the URL not followed by a digit. The PR's items are the `item:` of a `## Current` line whose `pr:` equals the URL, plus, for every `## Progress` line naming the URL, the item of the latest `picked <item>` line before it (a leading `./` dropped). The run file's joined sessions are its `session_id <id> (<item>)` Progress lines naming one of those items, in file order.

`joined_sessions` is that union, first appearance kept, ids reduced to `[A-Za-z0-9_-]`. Tokens sum over every joined session; the rubric and iterations come from step 1 only.

### Tokens coverage

The token figure is what `read-token-ledger.sh --session <id>` sums for the joined sessions: the usage the token ledger recorded when those sessions' subagents stopped. It leaves out the main thread's own tokens, any CI-side review, and any detached drain session the join cannot see (the `coverage` field says so in the card). A proxy line contributes no usage.

### Header line

One line: the fixed label, the short head SHA, then one slot per signal, joined by ` · ` (space, middle dot, space):

```
Loomwright PR scorecard — internal, advisory, not a merge decision · head <first 7 of head_sha> · <slot> · <slot> · <slot> · <slot> · <slot>
```

The slots, in this order (the builder's `HEADER_SLOT_ORDER` is the code copy of this list; the tokens signal has no slot):

<!-- pr-scorecard-header-order:begin -->
1. `merge_gate`
2. `risk_class`
3. `rubric`
4. `verify`
5. `review_rounds`
<!-- pr-scorecard-header-order:end -->

Each slot is rendered from the machine block only, as `<slot label> <value>`:

| Slot | Label | Value when `status` is `available` | Otherwise |
|---|---|---|---|
| `merge_gate` | `gate` | `MERGE (<head_mark>)` or `PARK: <reason_code> (<head_mark>)` — i.e. `… (head unpinned)` | `status` verbatim |
| `risk_class` | `risk` | `high` when `high_risk` is `true`, `not high` when `false` (never `low` or `safe`) | `status` verbatim (`unclassifiable`, …) |
| `rubric` | `rubric` | `score` (`N/M`) | `status` verbatim (`no rubric`, `unavailable (no session_end)`, …) |
| `verify` | `/verify` | — | `status` verbatim (always `unavailable (no PR-attributable verify source)`) |
| `review_rounds` | `rounds` | `phase 4.5 <a>, drain <b>` — `<a>` is `phase45_iterations.value` when that part is `available`, else its `status` verbatim; `<b>` likewise from `drain_rounds` | (the same rule per part) |

No slot is ever left out. The header states only facts in the card: no aggregate (score, percentage, grade, rank, badge, image or link) and no PR URL. It is made Markdown-inert like every rendered value.

### Posting

`post` builds the card, then upserts it:

- **Off-switch.** `.supervisor/config.json` key `pr_scorecard_post`: absent (or no config file) or `true` ⇒ on; `false` ⇒ no `gh` call is made, stderr `post_disabled` says posting is off; a config that is unreadable, not one JSON object, or whose `pr_scorecard_post` is not a boolean ⇒ no post, stderr `config_unreadable` / `config_malformed`. The switch is read before anything else.
- **Own identity.** The current identity is `gh api user --jq '.login'`, compared with each comment's `user.login` case-insensitively. An unreadable login treats every comment as someone else's and posts nothing (`gh_identity_unreadable`).
- **Upsert.** The comments are `gh api --paginate repos/<owner>/<repo>/issues/<n>/comments`. An own card is a comment whose first line is exactly the marker AND whose author is the current identity. With one or more, the oldest (`created_at`, then `id`) is edited in place (`gh api -X PATCH repos/<owner>/<repo>/issues/comments/<id>`) and none is created; with two or more, stderr `duplicate_card` names the others. With none, one comment is created (`gh api -X POST repos/<owner>/<repo>/issues/<n>/comments`). Another author's marker comment is never edited and never treated as the card. Nothing is ever deleted. An unreadable comment list posts nothing (`gh_comments_unreadable`), so a card is never duplicated blind; a failed write is `gh_write_failed`.
- It never edits the PR (no title, body or state change) and never merges.
- **Honest limit.** `post` takes no lock: two `post` runs started together on a PR with no card can each create one. The next `post` edits the oldest and names the other on stderr (`duplicate_card`); it never deletes it.

### Trust

A card is advisory text in a PR comment. A consumer must trust only a card whose comment author is the identity that runs Loomwright; a marker comment by anyone else is not the card, whatever it says. The block carries no signature.

### /verify

The `/verify` row and its header slot are always `unavailable (no PR-attributable verify source)`, and the builder has no verify reader. Loomwright's own verify run folders were removed (qa-split, 2026-11-20), and Selvedge's run records carry no git branch and no head SHA, so tying a verify run to a PR head would be invented (owner decision, 2026-12-17). **Revisit when** Selvedge records the git branch or head SHA in its run start record, its verdict or its run index; a reader can then be added additively within `schema_version: 1`.
