# Supervisor Job: When an /automate item stops, the owner is told why in plain words

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L1
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-11-13-220042-park-notices-say-why-in-plain-words.md
- **Base commit:** ef8f708b29e569e0963a40222cc9c8f3e1100059

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-safe shell + `jq` + JSON data file, the stack every `loomwright/scripts/*.sh` already uses |
| 2 | Dependency Availability | GO | no new dependency; `jq` is already resolved by `automate-next-step.sh` as `$JQ` |
| 3 | Architecture Fit | GO | sibling-script pattern (`automate-next-step.sh` already shells out to `notify-desktop.sh`, `automate-helpers.sh`); the plain-language rule and `glossary.json` (the dependency story) are on main |
| 4 | Scope vs Supervisor Capability | GO | 13 files (8 modify — two of them test parts — and 5 create), ~400 changed lines, under the `context-bound` 800-line bound; a single worker's checklist, single subtask |
| 5 | Hard Blockers | CAUTION | no hard blocker; the plan needs 6 files outside the requirement's Touches (see `## Scope widening`) — recorded for the coordinator's re-gate in this `--parallel` lane |

**Overall Verdict:** CAUTION

## Task
**Goal:** Every time an `/automate` item stops on a `PARK: <code>` reason, the owner is shown one plain sentence saying why it stopped and what they can do, alongside the unchanged code, from one tested sentence list that cannot fall behind the codes.

**Problem Statement:**
The owner whose `/automate` item has stopped needs a plain sentence of why and what to do, because today only the code (`PARK: ctx_carries_gate_owned_key`, `PARK: rules_gate_head_mismatch`, …) reaches them.
Currently the scripts emit 44 distinct park codes: 39 printed as a literal `PARK: <code>` (in `automate-helpers.sh`, `automate-helpers.d/runfile.sh`, `automate-next-step.sh`, `classify-risk.sh`) and 5 more passed as the first argument of `automate-next-step.sh`'s `ns_mp_due` (`base_moved_since_ready`, `checkout_not_on_pr_head`, `feedback_unreadable`, `pr_unreadable`, `ready_stale_feedback`), printed as `PARK: $reason`. The owner sees them through (a) the `park` instruction `automate-next-step.sh` emits (`ns_emit_park` → its `message`), which the `/automate` driver relays, and (b) the desktop notification `ns_notify` sends at the GATE park — which today says "ready to merge — /automate parked awaiting_merge" even when the merge gate parked on a reason, never naming it. This makes the moment the owner must act the least readable message.
Success looks like: every park instruction that carries a park code also carries an additive `why` field (plain sentence first, then the raw code), the driver shows `why` first and the raw text under Details, the GATE-park notification names the plain reason, and a test fails the moment a script gains a park code with no sentence.

## Design decisions
- decision: where the code → plain-sentence lookup lives (T2: a new script)
  chosen: a new standalone `loomwright/scripts/park-plain.sh` reading `loomwright/skills/plain-language/park-reasons.json`, called by `automate-next-step.sh` as a sibling (`bash "$HERE/park-plain.sh" …`), with its own `loomwright/scripts/test-park-plain.sh` (CI globs every `loomwright/scripts/test-*.sh`) — axes: stack yes, manifest yes, blast radius partial (two files outside Touches), test cost yes, reversibility yes (4 yes)
  rejected: inline `jq` lookup inside `automate-next-step.sh` — test cost partial (every park path must be reached through the 6413-line next-step harness to test the lookup and its fallbacks) and reversibility partial (welded into a 6413-line file past the §"Module layout" threshold; a second owner surface would copy it) (3 yes)
  rejected: a new `automate-helpers.sh` subcommand in an `automate-helpers.d/` family file — blast radius partial (dispatcher registration, `_AH_HELP_SEGMENTS`, a `fixtures/automate-helpers-help/*.golden` file and the dispatch/modules tests all change) and test cost partial (a new `TAH_PARTS` part plus its group) (3 yes)
  rejected: no script — the driver prompt reads `park-reasons.json` itself — test cost no (the fallback and fail-safe behaviour would live in model prose, not tested code)
  evidence: `grep -n 'bash "$HERE/notify-desktop.sh"' loomwright/scripts/automate-next-step.sh` (the sibling-call idiom); `scripts/ci-local.sh` `suite=(loomwright/scripts/test-*.sh …)`; `loomwright/scripts/test-automate-helpers.sh` `TAH_PARTS="01-config …"` and `_AH_HELP_SEGMENTS="config runfile …"` in `automate-helpers.sh` (the registration a family file needs); `wc -l` at base: `automate-next-step.sh` 6413
  revisit when: a second consumer needs the lookup from inside `automate-helpers.sh`'s own process (then move it into a family file)
  status: confirmed

## Acceptance Criteria

**Happy path**
- [ ] Given any of the 44 park codes a script can emit (the literal `PARK: <code>` set plus the `ns_mp_due <code>` set), when `bash loomwright/scripts/park-plain.sh "PARK: <code>"` runs, then line 1 of its output is that code's plain sentence from `loomwright/skills/plain-language/park-reasons.json` (why it stopped and what the owner can do, in everyday words per `loomwright/skills/plain-language/SKILL.md` — no internal term without its `glossary.json` plain phrase or a parenthesised explanation) and the following line(s) carry the input text verbatim.
- [ ] Given a park instruction `automate-next-step.sh` emits through `ns_emit_park` whose `message` contains a `PARK: <code>` (the merge-park, the token-ceiling park) or whose item's recorded gate line starts `PARK: ` (the GATE park and the decide-step parks that follow it), when it is emitted, then it carries an additive `why` field holding `park-plain.sh`'s line 1, and `commands/automate.md` tells the driver to show `why` first in the owner's summary with the raw `message` / `PARK:` line under `Details`.
- [ ] Given the GATE park after a `gate-eval` `PARK: <code>`, when `ns_notify awaiting_merge` fires, then the notification text keeps its existing words as a prefix and appends the plain sentence; parks with no park code send exactly today's text.
- [ ] Given `loomwright/scripts/test-park-plain.sh`, when a non-test script under `loomwright/scripts/` gains a `PARK: <code>` literal or an `ns_mp_due <code>` call whose code has no `.reasons` entry in `park-reasons.json`, then the test fails naming the code (the codes stay the authority, harvested from the scripts, never from the JSON).

**Edge cases**
- [ ] Given the `PARK: <code>` lines, every `## Progress` / `## Current` line, the park instruction's existing keys (`message`, `pause_reason`, `escalation_cause`, `pending_decisions`, `auto_followed_up`, …) and every other machine-read field, when this change lands, then they are byte-identical, and the existing pins (`13-merge-parked-lib.sh`'s `(.message | startswith("PARK: " + $r))`, `09-mutants-tail.sh`'s `*) ns_watch; ns_notify awaiting_merge` mutant needle, `test-automate-next-step.sh`'s `^notify escalated `) pass with no edit to their expected values.
- [ ] Given a park whose text has detail after the code (`PARK: token_ceiling total=<n> max=<n>`, `PARK: checks_not_green — <names>`, `PARK: rules_check_failed (<ids>)`), when `park-plain.sh` renders it, then the plain sentence is line 1 and the full original text, detail included, follows unchanged.
- [ ] Given an unknown code (`PARK: no_such_code`) or malformed input (empty, `PARK:` with no code, text with no `PARK:`), when `park-plain.sh` renders it, then line 1 is the generic sentence "stopped for a reason Loomwright doesn't have a plain explanation for yet" and the raw input follows — never empty output.

**Error scenarios**
- [ ] Given `park-reasons.json` is missing, unreadable or not valid JSON (`PARK_PLAIN_REASONS=<path>` points the script at a test copy), when `park-plain.sh` runs, then it prints the generic sentence plus the raw input and exits 0; and in `automate-next-step.sh` a failing, missing or empty `park-plain.sh` only omits `why` — the park itself (status, run file, `message`, lock release, watcher) is unaffected.

**Validation evidence**
- [ ] Given a real park produced by the shipped scripts — (i) `bash loomwright/scripts/automate-helpers.sh gate-eval <pr_url> <ctx.json>` with a `ctx.json` carrying a gate-owned key such as `high_risk` (parks `PARK: ctx_carries_gate_owned_key` before any network read), rendered by `bash loomwright/scripts/park-plain.sh "<that line>"`; and (ii) the owner-facing `park` instruction from `bash loomwright/scripts/automate-next-step.sh <scratch runfile> --result …` driven to its GATE step in a scratch checkout with the same `NEXT_STEP_*` seams the next-step suite uses and a gate-eval stub printing that `PARK:` line (or a scratch `/automate` run on an unprotected branch) — when they run, then a committed evidence file `docs/evidence/park-notices-say-why-in-plain-words.md` contains the commands run, the raw `PARK:` line, the `park-plain.sh` output, the park instruction's `why` and `message` verbatim, and the declared line `Verdict: PASS for 2026-11-13-220042-park-notices-say-why-in-plain-words Validation 3` (column 0, outside any fence) above that output, and the PR body links to it.
- [ ] Given the change, when `bash scripts/ci-local.sh --affected` runs, then it passes, `test-park-plain.sh` included (requirement Validation 1), with no edit to the expected values of the existing tests that pin `PARK: <code>` lines and run-file contents (requirement Validation 2).
- [ ] Given the lane, when the PR is opened, then it carries `changelog.d/park-notices-say-why-in-plain-words.md` and does not bump any version file (wave lane: `bash scripts/check-version-bump.sh` passes on the fragment alone).

## Scope widening
> Paths this plan needs outside the source requirement's `## Touches`.
- `loomwright/scripts/park-plain.sh` (create) — the lookup's home (Design decisions; §"Module layout": `automate-next-step.sh` is 6413 lines)
- `loomwright/scripts/test-park-plain.sh` (create) — the completeness, fallback and fail-safe test; CI runs it by its `test-*.sh` glob
- `loomwright/docs/result-schemas/automate-run.md` (modify) — its `**\`park\` also carries:**` closed key list must name `why`
- `loomwright/scripts/test-automate-next-step.d/13-merge-parked-lib.sh` (modify) — the merge-park pin: a merge-park carries `why`
- `loomwright/scripts/test-automate-next-step.d/02-branches.sh` (modify) — the GATE-park pin: `why` and the appended notification sentence
- `docs/evidence/park-notices-say-why-in-plain-words.md` (create) — the Validation 3 running-system evidence (root `docs/evidence/`, beside the sibling plain-language stories)
- accepted: AUT-OVERLAP 2026-12-17

## House Rules
> Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- A count or version claim lives in exactly ONE authoritative machine-readable place (plugin.json, hooks.json, or the agents/commands/skills directories themselves). Every other surface either derives it at read time or omits the number entirely — prose says 'see hooks.json', never restating a literal count (a literal here would itself become a live claim needing maintenance, which is the trap this rule names). A sync-checking CI gate is the LAST resort, kept only where a consumer genuinely needs a second static copy.
  - id: process-a-count-or-version-claim-lives-in-exactly-one-authoritative-machine-readable-place-plugin-json-hooks-json-or-the-agents-commands-skills-directories-themselves-every-other-surface-either-derives-it-at-read-time-or-omits-the-number-entirely-prose-says-see-hooks-json-never-restating-a-literal-count-a-literal-here-would-itself-become-a-live-claim-needing-maintenance-which-is-the-trap-this-rule-names-a-sync-checking-ci-gate-is-the-last-resort-kept-only-where-a-consumer-genuinely-needs-a-second-static-copy
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)
- When one surface restates a list, table or enumeration owned by another, the restating copy is updated in the SAME change as its authority, or it is replaced by a pointer to that authority — a second copy that drifts silently is the defect, not the drift.
  - id: process-when-one-surface-restates-a-list-table-or-enumeration-owned-by-another-the-restating-copy-is-updated-in-the-same-change-as-its-authority-or-it-is-replaced-by-a-pointer-to-that-authority-a-second-copy-that-drifts-silently-is-the-defect-not-the-drift
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)

> How this brief honours them: `park-reasons.json` is a second list keyed by the scripts' codes — the consumer (the owner) genuinely needs a sentence per code, so it is kept, and `test-park-plain.sh` is the sync-checking gate harvesting the codes from the scripts. No prose surface restates the code count (write "every park code", never "44").

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## Module layout

> Line counts at base `ef8f708b` (`wc -l`); threshold per `skills/supervisor-readiness/SKILL.md` §"Module layout".

| MODIFY path | Lines at base | New responsibility's home |
|---|---|---|
| `loomwright/scripts/automate-next-step.sh` | 6413 | the lookup goes to the CREATE `loomwright/scripts/park-plain.sh`; next-step only calls it (a few lines in `ns_emit_park` and the GATE-park notify line) |
| `loomwright/docs/ARCHITECTURE_CONTRACTS.md` | 1071 | append — the `automate` budget mirror row only, in the §"Prompt Token Budgets" table this file already owns |
| `loomwright/scripts/test-automate-next-step.d/13-merge-parked-lib.sh` | 318 | append one conjunct to `mp_park` (under threshold) |
| `loomwright/scripts/test-automate-next-step.d/02-branches.sh` | 310 | append one GATE-park leg (under threshold) |
| `loomwright/docs/result-schemas/automate-run.md` | 216 | one clause in the park key list |
| `loomwright/skills/automate-loop/per-item-loop.md` | 144 | one clause in `**The park report.**` |
| `loomwright/commands/automate.md` | 139 | one driver sentence |
| `loomwright/docs/prompt-token-budgets.json` | 83 | one entry re-measured |

New code with its own home: `park-reasons.json` (the sentences), `park-plain.sh` (the lookup), `test-park-plain.sh` (completeness, fallback and fail-safe tests). No helper is copied in 2+ siblings, so there is no extract row.

## Touched-file invariants

> Grounded at base `ef8f708b29e569e0963a40222cc9c8f3e1100059`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-next-step.sh`** — keep: the park `message` text exactly as built today — `ns_emit_park merge-park "PARK: $reason — $(st mp_message)"` and `ns_run_park ceiling token_ceiling "$(ns_ts) $l" 1 "token ceiling $mt: $l — parked token_ceiling"`; the Progress lines `merge-parked $PR — PARK: $reason ($detail)` and `parked awaiting_merge $PR — gate-eval $gl`; `ns_notify` stays a fail-safe emitter that always `return 0` (`ns_notify() { # <kind> <message>`) and keeps its `NEXT_STEP_NOTIFY_CMD` seam (`$NEXT_STEP_NOTIFY_CMD "$1" "$RF" "$2"`); the line `*) ns_watch; ns_notify awaiting_merge "PR $PR $(if [ "$gl" = MERGE ]` must keep its `*) ns_watch; ns_notify awaiting_merge` prefix byte-for-byte (a mutant is built from it). reuse: JSON built only with `"$JQ" -cn --arg` (the existing `x="$("$JQ" -cn --arg r "$pr_" --arg e "$esc"` in `ns_emit_park`; add `why` as one more `--arg` and an `(if $w != "" then {why: $w} else {} end)` term, omitted when empty — never shell-templated JSON); siblings are called as `bash "$HERE/<script>"` (`bash "$HERE/notify-desktop.sh"`); the gate line is read with `st gate_line`. mirror: `loomwright/docs/result-schemas/automate-run.md` `**\`park\` also carries:**` names every optional park key — add `why` there in the same change. fired by: the `/automate` driver (`commands/automate.md`) calls it for every step. pinned by: `loomwright/scripts/test-automate-next-step.d/13-merge-parked-lib.sh` `(.message | startswith("PARK: " + $r))` and `" merge-parked $MP_PR — PARK: $1 "`; `loomwright/scripts/test-automate-next-step.d/09-mutants-tail.sh` `'*) ns_watch; ns_notify awaiting_merge'`; `loomwright/scripts/test-automate-next-step.sh` `'^notify escalated '`; `loomwright/scripts/test-automate-next-step.d/07-doc-mirror.sh` (the schema doc mirrors the driver's closed lists); `loomwright/scripts/test-automate-dismissed.sh` (B: park-first order — `pk_a="$(ln_of "$PARKF" 'ns_watch; ns_notify awaiting_merge')"`, park write → watcher → notify → `  ns_release`, and `before "$L" "ns_watch" "ns_notify"` on that same line); `loomwright/scripts/test-automate-helpers.d/16-queue-gates.sh` (`qg_order`). So the notify edit stays on that ONE line, after the park write and before `  ns_release`, with `ns_watch` before `ns_notify`.
- **`loomwright/scripts/test-automate-next-step.d/13-merge-parked-lib.sh`** — keep: `mp_park`'s existing conjuncts byte-identical (`.do == "park" and .step == "merge-park" and .pause_reason == "awaiting_merge" and (.message | startswith("PARK: " + $r))`); the `why` check is one extra `and` conjunct.
- **`loomwright/scripts/test-automate-next-step.d/02-branches.sh`** — keep: every existing leg and its expected values; the new GATE-park leg is appended, using the suite's existing `rec notify` recorder (`NEXT_STEP_NOTIFY_CMD="$CASE_BIN/rec notify"` in `test-automate-next-step.sh`).
- **`loomwright/docs/prompt-token-budgets.json` + `loomwright/docs/ARCHITECTURE_CONTRACTS.md`** — keep: every budget entry is `{"budget": N, "measured": M, "note": "…"}` and `check-token-budget.sh` fails CLOSED on an over-budget command; the `automate` command has 151 tokens of headroom at base (`automate                   6761     6912  OK`), so any growth of `commands/automate.md` past it raises `"automate": {"budget": 6912, "measured": 6284` to live measured + ~10% AND its mirror row `| \`automate\` | 6912 | 6284 |` in the same change.

## Closed enumerations touched

> Sibling grep at base `ef8f708b`: `grep -rlF 'auto_followed_up' --exclude=CHANGELOG.md . | grep -v '^./.supervisor'` → 5 files.

- **`why`** (sibling: `auto_followed_up`, another optional key of the `park` instruction) — must be named in:
  - `loomwright/scripts/automate-next-step.sh` — the emitter, `ns_emit_park`'s `+ (if ($af | length) > 0 then {auto_followed_up: $af} else {} end)` — extend.
  - `loomwright/docs/result-schemas/automate-run.md` — the park key list, `**\`park\` also carries:**` — extend.
  - `loomwright/skills/automate-loop/per-item-loop.md` — `**The park report.**` paragraph describing what the final `park` instruction carries — extend (one clause).
  - `loomwright/docs/loop-inventory/automate-loop.md` — row `AL-567` describes dismissed-draft follow-ups, not the park key set — no change: not a closed list of park keys.
  - `loomwright/scripts/test-automate-next-step.d/12-dismissed-batch.sh` — asserts `auto_followed_up` on one park — no change: a pin on its own key, not a key list.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-park-plain.sh` — completeness: every harvested code has a sentence | delete `"high_risk_diff":` in `loomwright/skills/plain-language/park-reasons.json` |
| `loomwright/scripts/test-park-plain.sh` — completeness harvests the `ns_mp_due` set too | delete `"ready_stale_feedback":` in `loomwright/skills/plain-language/park-reasons.json` |
| `loomwright/scripts/test-park-plain.sh` — unknown code ⇒ generic sentence + raw input | flip `doesn't have a plain explanation for yet` → `XX` in `loomwright/scripts/park-plain.sh` |
| `loomwright/scripts/test-park-plain.sh` — missing/invalid list ⇒ generic sentence, exit 0 | the worker's one-line mutation of `park-plain.sh`'s missing-file fallback (e.g. delete its generic-sentence `printf` on the unreadable branch) — recorded in the test's header comment |
| `loomwright/scripts/test-automate-next-step.d/13-merge-parked-lib.sh` — a merge-park carries `why` | delete `--arg w "$why"` (or the `{why: $w}` term) in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.d/02-branches.sh` — GATE park: the plain sentence is appended to the `awaiting_merge` notification | the worker's one-line deletion of the ` — <sentence>` append in the `ns_notify awaiting_merge` branch of `loomwright/scripts/automate-next-step.sh` (literal recorded in the leg's comment) |
| `loomwright/scripts/test-automate-next-step.d/02-branches.sh` — GATE park instruction carries `why` from the gate line | delete the `st gate_line` fallback line of the `why` derivation in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.d/02-branches.sh` — MERGE / no-code park: notify text exactly today's, no `why` | flip the `PARK: ` prefix test of the append guard to always-true (e.g. `"PARK: "*)` → `*)`) in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-park-plain.sh` — (b) each harvested code renders its own sentence | flip `.reasons[$c]` → `.generic` in `loomwright/scripts/park-plain.sh` |
| `loomwright/scripts/test-park-plain.sh` — (c) detail stays underneath | delete the line printing the raw input in `loomwright/scripts/park-plain.sh` |
| `loomwright/scripts/test-park-plain.sh` — (f) every sentence non-empty and one line | replace one `.reasons` value with `""` in `loomwright/skills/plain-language/park-reasons.json` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Plain-sentence park notices: list, lookup script, next-step `why` field + GATE notification, driver/doc wiring, tests, evidence, fragment | all | 8 modify, 5 create | `skills/plain-language/SKILL.md`, `skills/automate-loop/SKILL.md`, `skills/unit-testing/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/skills/plain-language/park-reasons.json"}
  - {kind: "symbol", path: "loomwright/skills/plain-language/park-reasons.json", name: "ctx_carries_gate_owned_key"}
  - {kind: "file", path: "loomwright/scripts/park-plain.sh"}
  - {kind: "file", path: "loomwright/scripts/test-park-plain.sh"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "{why: $w}"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "park-plain.sh"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/automate-run.md", name: "park-plain.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.d/02-branches.sh", name: "park-plain.sh"}
  - {kind: "file", path: "docs/evidence/park-notices-say-why-in-plain-words.md"}
  - {kind: "file", path: "changelog.d/park-notices-say-why-in-plain-words.md"}
requires: []
lanes:
  - "loomwright/skills/plain-language/park-reasons.json"
  - "loomwright/scripts/park-plain.sh"
  - "loomwright/scripts/test-park-plain.sh"
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/13-merge-parked-lib.sh"
  - "loomwright/scripts/test-automate-next-step.d/02-branches.sh"
  - "loomwright/commands/automate.md"
  - "loomwright/skills/automate-loop/per-item-loop.md"
  - "loomwright/docs/result-schemas/automate-run.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "docs/evidence/park-notices-say-why-in-plain-words.md"
  - "changelog.d/park-notices-say-why-in-plain-words.md"
external_requires:
  - "jq on PATH (already required by automate-next-step.sh)"
```

**Implementation notes (the checklist for the one worker):**
1. `park-reasons.json`: `{"_comment": …, "schema_version": 1, "generic": "stopped for a reason Loomwright doesn't have a plain explanation for yet", "reasons": {"<code>": "<one sentence: why it stopped, then what the owner can do>"}}` — one entry per harvested code. Reuse the plain intent already written in `ns_mp_due`'s third argument (e.g. `head_sha_moved`: "the PR head moved since the drain's READY — a person must decide …") and in `skills/automate-loop/modes-and-merge-gate.md`'s per-condition text; follow `skills/plain-language/SKILL.md` (glossary plain phrases for `park`, `drain`, `READY`, …). A vague sentence is no better than the code: name the concrete thing and the concrete next action.
2. `park-plain.sh <text>` (also reads stdin when no argument): extract the first `PARK: ([a-z_][a-z0-9_]*)` match anywhere in the text (a message such as `token ceiling 5: PARK: token_ceiling … — parked token_ceiling` contains it mid-line); print line 1 = the sentence (or `.generic`, or the generic literal hard-coded in the script when the JSON is missing/invalid), then the raw input verbatim. Always exit 0; `PARK_PLAIN_REASONS` overrides the list path (default `"$HERE/../skills/plain-language/park-reasons.json"`). bash 3.2-safe, `jq` lookup with `--arg`.
3. `automate-next-step.sh`: in `ns_emit_park`, compute `why` from `park-plain.sh` line 1 only when the message contains `PARK: ` or `st gate_line` starts `PARK: ` (else no `why`); add it with `--arg w "$why"` as the optional term `(if $w != "" then {why: $w} else {} end)` (the literal `{why: $w}` is a provides anchor). In the GATE park's `ns_notify awaiting_merge` branch, when `$gl` starts `PARK: `, append ` — <sentence>` to the existing text, keeping the `*) ns_watch; ns_notify awaiting_merge` prefix untouched. Any failure of the call ⇒ empty `why` ⇒ omitted.
4. `test-park-plain.sh`: (a) completeness — harvest `PARK: [a-z_][a-z0-9_]*` from every non-test `*.sh`/`*.py` under `loomwright/scripts/` (recursive; excluding `test-*`, `*/fixtures/*`, `*/test-*.d/*`) plus `ns_mp_due [a-z_]+` from `automate-next-step.sh`; fail naming each code missing from `.reasons`; also fail when the harvest finds fewer than a sanity floor (an empty harvest must not pass); (b) each harvested code renders its own sentence; (c) detail stays underneath; (d) unknown/malformed ⇒ generic + raw; (e) missing / invalid JSON via `PARK_PLAIN_REASONS` ⇒ generic + raw, exit 0; (f) every sentence is non-empty and one line.
5. `13-merge-parked-lib.sh`: extend `mp_park`'s assertion with one extra conjunct — the park instruction carries a non-empty `why` (existing conjuncts byte-identical). `02-branches.sh`: one new GATE-park leg (its comment names `park-plain.sh`) through the `NEXT_STEP_NOTIFY_CMD` recorder (`rec notify` → `notify <kind> <rf> <msg>`): a gate-eval stub printing `PARK: <code>` ⇒ the recorded `notify awaiting_merge` message starts with today's text and ends with that code's sentence, and the `park` (or park-first `decide`) instruction carries `why`; gate-eval `MERGE` and a safe-mode park with no gate line ⇒ the notify text is exactly today's and no `why`.
6. Driver wiring: `commands/automate.md` — one sentence where parks are reported: a `park` instruction's `why` (when present) is the owner's plain reason, shown first; the `message` and any `PARK:` line go under `Details`, verbatim. `per-item-loop.md` `**The park report.**` — one clause naming `why`. `automate-run.md` — `why` in the park key list with its rule, naming the script: present only when the park carries a park code, holding `park-plain.sh` line 1. Keep history references out of these prompts (`check-prompt-history-refs.sh`).
7. Budgets: run `bash scripts/check-token-budget.sh`; raise `automate` (and any other entry that goes over) to live measured + ~10% with its `ARCHITECTURE_CONTRACTS.md` mirror row.
8. Evidence + fragment: write the Validation 3 evidence file (real `gate-eval` park through `park-plain.sh` and a park instruction with `why`), and `changelog.d/park-notices-say-why-in-plain-words.md` per `changelog.d/README.md`. Never run `bump-version.sh` in this lane.

## Context Pack

### Pack 1
- check: bash scripts/ci-local.sh --affected
- loomwright/scripts/automate-next-step.sh:1062-1075 — `ns_notify`: the desktop notification and the `NEXT_STEP_NOTIFY_CMD` seam
- loomwright/scripts/automate-next-step.sh:1098-1113 — `ns_emit_park`: where `why` is added to the park instruction
- loomwright/scripts/automate-next-step.sh:2379-2386 — the token-ceiling park (`PARK:` mid-message)
- loomwright/scripts/automate-next-step.sh:5629-5652 — the GATE park: Progress line, `ns_notify awaiting_merge`, `ns_emit_park park`
- loomwright/scripts/automate-next-step.sh:5842-5843 — `ns_mp_due`: the merge-park guard's codes and plain messages
- loomwright/scripts/automate-next-step.sh:5960-5969 — `ns_merge_park`: `ns_emit_park merge-park "PARK: $reason — …"`
- loomwright/skills/plain-language/SKILL.md:1-44 — the wording rule and what is never rewritten
- loomwright/skills/plain-language/glossary.json:1-23 — the plain phrases for internal terms
- loomwright/skills/automate-loop/modes-and-merge-gate.md:26-80 — each gate condition and its `PARK:` code, the source for the sentences
- loomwright/docs/result-schemas/automate-run.md:154-154 — the `park` instruction's optional keys
- loomwright/scripts/test-automate-next-step.d/13-merge-parked-lib.sh:70-80 — the merge-park assertion to extend
- loomwright/commands/automate.md:118-127 — the per-item loop summary and the final-report pointer

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/plain-language/SKILL.md`, `skills/automate-loop/SKILL.md`, `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| 44 sentences to write well; a vague sentence is no better than the code (requirement risk) | MEDIUM | Each sentence names the concrete cause and next action; reuse the plain intent already in `ns_mp_due`'s messages and the gate doc; Phase 4.5 reviews the JSON against `skills/plain-language/SKILL.md` |
| The sentence list drifts from the scripts (requirement risk) | MEDIUM | `test-park-plain.sh` harvests the codes from the scripts on every CI run (codes are the authority) with a non-empty-harvest floor, so an empty or broken harvest cannot pass |
| A park code built dynamically outside the two harvested shapes (`PARK: <literal>`, `ns_mp_due <literal>`) escapes the completeness test | MEDIUM | The worker greps `PARK: \$`/`PARK: "` constructions at base (today only `ns_merge_park`'s `PARK: $reason`, fed by `ns_mp_due` and the gate line) and states the harvest's limit in the test header; the generic sentence still shows for any unharvested code |
| Changing `message`, a Progress line or the notify prefix breaks existing pins or the mutant builder | HIGH | `why` is additive; the notify text is only appended to; Touched-file invariants name every pin; requirement Validation 2 forbids editing their expected values |
| `park-plain.sh` missing in a hermetic test copy of `scripts/` turns a park red | MEDIUM | the call is fail-safe (`2>/dev/null`, empty ⇒ no `why`); the existing next-step suites must stay green unchanged |
| The `--notify` webhook and the lane pane still show only codes | LOW | `--notify` carries the inner `/autonomous` gate events, not `/automate` park codes (`commands/automate.md` flags table), so no park webhook exists to extend. The lane pane (`loomwright-lanes/hooks/register.tsx`, which reads the PARK / `pause_reason`) IS a place a park reaches the owner and is a known gap, left for a follow-up item (a sibling plugin reached only through `lane-status`/`lane-feed`) |
| Feasibility (Phase 2.5): scope widening outside Touches (6 paths) | MEDIUM | Recorded in `## Scope widening` with `decision: pending-coordinator` for the coordinator's re-gate |
| Prompt token budget for `commands/automate.md` (151 tokens headroom) | LOW | Raise the budget and its mirror row in the same change (Touched-file invariants) |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-17-park-notices-say-why-in-plain-words.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-18T04:24:05Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1234
- **Branch:** feature/park-notices-say-why-in-plain-words
- **Files changed:** 13
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Every /automate park code now has a plain sentence (park-reasons.json + park-plain.sh); park instructions carry an additive why; the awaiting_merge desktop banner shows the reason first (UTF-8-safe cut); 3 heal fix rounds (banner cap, concrete next actions, missing-script test, Linux test portability, em-dash split) then final-fix verification PASS; 7 LOW findings dismissed below the MEDIUM floor; CI suite jobs were still pending on 64938286 at completion.

## Not verified
- **/automate driver summary showing why first, message under Details** — model behaviour from commands/automate.md prose; no live /automate session was run (subtask 1)
- **real desktop notification banner for the awaiting_merge park** — notify ran through recorders/stubs only; no real banner observed (subtask 1)
