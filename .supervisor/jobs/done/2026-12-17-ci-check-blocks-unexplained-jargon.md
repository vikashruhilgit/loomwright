# Supervisor Job: CI stops new unexplained jargon in fixed owner-facing messages

## Environment
- **Project:** loomwright (lane L2 clone of the loomwright repo)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-11-13-220043-ci-check-blocks-unexplained-jargon.md
- **Base commit:** ef8f708b29e569e0963a40222cc9c8f3e1100059

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-safe shell + jq, the same stack as every root CI gate (`scripts/check-prompt-history-refs.sh`) |
| 2 | Dependency Availability | GO | jq and git only; both already required by the sibling ratchet gate. The glossary it reads exists: `loomwright/skills/plain-language/glossary.json` (the dependency story `2026-11-13-220040-plain-language-rule-and-glossary` is `## Status: done`) |
| 3 | Architecture Fit | GO | a new fail-CLOSED root CI gate with a committed per-file baseline that may only go down — the exact model of the history-refs ratchet; `scripts/ci-local.sh` derives its gate list from `.github/workflows/ci.yml`, so a new ci.yml step is picked up locally with no ci-local change |
| 4 | Scope vs Supervisor Capability | GO | 2 modify + 4 create, well under the single-agent threshold |
| 5 | Hard Blockers | GO | none |

**Overall Verdict:** GO

## Task
**Goal:** Add a fail-CLOSED CI ratchet, `scripts/check-plain-language.sh`, that counts glossary terms used without an explanation in the fixed text the plugin's hook scripts (and the start-of-session helpers) print for the owner, against a per-file baseline that may only go down.

**Problem Statement:**
The owner needs fixed owner-facing messages to stay in plain words because a cleanup that is not enforced drifts back.
Currently, the plain-language rule and glossary (`loomwright/skills/plain-language/`) say how to word owner text, and the start-of-session notices were rewritten, but nothing stops the next change from adding "drain", "park" or "READY" to a hook message with no explanation. This causes jargon to creep back silently.
Success looks like: a change that adds an unexplained glossary term to an owner-facing string in a surface file turns CI red, naming the file, line, term and the glossary's plain phrase; today's existing uses are frozen in a baseline so the first run is green.

**How the check tells owner text from machine-read text (the method the script's header must state — ONE definition, in the script, never restated in the self-test):**
1. **Surfaces (which files).** (a) every script `loomwright/hooks/hooks.json` runs — derived LIVE from hooks.json with jq at each run (every `.command` string, every `…/scripts/<name>` it names mapped to `loomwright/scripts/<name>`), so a new hook script is counted with no list edit; (b) the start-of-session relay table, in the script: ONE table (`SESSION_START_CALLS`) that classifies every sibling `loomwright/scripts/<name>.sh` named on a non-comment line of `loomwright/scripts/session-resume.sh` as either `surface:<file>` — its printed line is passed to the owner as is, and `<file>` is the file that prints it (today `curation-status.sh` → `loomwright/scripts/curation-status.sh`, its `nudge` line; `automate-helpers.sh` → `loomwright/scripts/automate-helpers.d/followup.sh`, the file behind the `followup-nudge` subcommand) — or `out-of-scope:<reason>` (e.g. `proc-registry.sh`: session-resume greps its `proc-registry: summary — ` line and writes the owner notice itself, so that line is machine-read; `run-lock.sh`, `run-root.sh`: no owner text; a sibling that is already a hooks.json surface says so). The `surface:` files join the scanned set. Agent, command and skill prompts are never surfaces (requirement non-goal).
2. **Owner text (which part of a line).** On a non-comment line of a surface file: in a `.sh` file, (a) double-quoted string literals that open and close on that line, and (b) single-quoted literals that are PRINTED text — the format argument of `printf` and the arguments of `echo` — because single-quoted `printf` formats are this repo's main idiom for owner notices (e.g. the follow-up nudge `printf 'Follow-up tasks from earlier reviews are waiting: …'` in `automate-helpers.d/followup.sh`, and the `printf '**Background processes:** …'` / `printf '**Past sessions to review:** …'` lines in `session-resume.sh` / `curation-status.sh`); any other single-quoted shell text (jq/awk/sed/grep/`python3 -c` program text) is not examined. In a `.py` file, single- or double-quoted literals that open and close on that line. Only a literal containing a space counts (prose, not a value), so a comparison value such as `"READY"` or a state name never counts. Quoted segments that touch with no whitespace between them (the `'…'"'"'…'` apostrophe splice, as in the `**Background processes:**` notice in `session-resume.sh`) are joined into ONE literal before matching. The same machine-read exclusions (step 3) apply to every quote style. Honest limit the header states: a literal spanning lines (heredocs, Python docstrings) is not examined.
3. **Machine-read text (excluded even inside a surface).** Comment lines (first non-blank character `#`) and shebangs; a literal containing `PARK:`; a literal containing a `*_RESULT` token (`[A-Z][A-Z0-9_]*_RESULT`); a literal that begins with `{` or `[` (a JSON or log record); a literal of the run-file key form `- <key>: ` or `<key>=` (a key with an `_`); a line whose output is redirected to a file or discarded (`>`/`>>` to anything other than `&2` or `/dev/stderr`). The exclusion patterns live in ONE variable (`MACHINE_READ_ERE` plus the comment/redirect rules beside it).
4. **Term matching.** Each `.terms[].term` of the glossary, case-insensitive unless the entry has `"case_sensitive": true`, matched as a whole word with the boundary rule of step 5.
5. **Explained use (does not count) — the same definition as the readability eval's scorer.** `loomwright/evals/plain-language-reports/lib/score.sh` `term_explained` and `skills/plain-language/SKILL.md` §"Internal terms" ("keep the term and explain it in a few words, in parentheses, on the same line") define it; the gate mirrors them exactly, with the literal (one printed message) as the unit in place of the report's first-occurrence line: a use is explained when the same literal also carries the term's glossary `plain` phrase (case-insensitive, fixed string) OR a parenthetical of two or more words (score.sh's ERE `\([^()]*[[:alpha:]]+[[:space:]]+[[:alpha:]]+[^()]*\)`). Term matching (step 4) likewise mirrors score.sh: `-` and `_` count as word characters, and an optional plural `s` is matched (`(^|[^[:alnum:]_-])<term>s?([^[:alnum:]_-]|$)`). One helper, `is_explained`, decides it; the gate's header names score.sh as the definition it mirrors, so a change to one is a visible change to the other.

## Design decisions
- decision: how to build the jargon check and its ratchet
  chosen: a new standalone root gate `scripts/check-plain-language.sh` that copies the per-file JSON-baseline ratchet shape of `scripts/check-prompt-history-refs.sh` (baseline `{"_comment", "files": {path: int}}`, `--write-baseline`, `raise_check` against main's baseline with a bootstrap skip, `*_REQUIRE_BASE=1` in CI, base-copy filter for the printed list), with its own surface enumeration and line classifier
  rejected: add a second mode to `scripts/check-prompt-history-refs.sh` — blast radius: that gate scans runtime prompts, which are a requirement non-goal here, and it is outside this item's Touches; mixing two scanned sets and two baselines in one script couples two unrelated ratchets
  rejected: a model-judged readability eval of the strings — fits the CLAUDE.md stack: no (non-deterministic, needs network); test cost: no; and model-written text is a requirement non-goal (covered by the readability eval story)
  rejected: source or call `loomwright/evals/plain-language-reports/lib/score.sh` for term matching and `term_explained` — reversibility/test cost: no — score.sh runs its scoring loop over a samples dir as soon as it is executed or sourced (no function-only mode), and extracting `term_explained` into a shared module would edit `loomwright/evals/`, outside this item's Touches; the gate instead mirrors its definitions exactly (Task step 5) and names it in the header
  rejected: an opt-in marker comment on each owner-facing line — blast radius: no (every surface script outside Touches would need editing), and an unmarked new string would escape the check, so it fails the requirement's "a change adds a term" case
  evidence: `grep -rn "glossary.json" loomwright/evals` → `loomwright/evals/plain-language-reports/lib/score.sh` `GLOSSARY="${PLAIN_LANGUAGE_GLOSSARY:-$PLUGIN/skills/plain-language/glossary.json}"` and its `term_explained()` (plain phrase, or a two-plus-word parenthetical, on the line); `grep -n "raise_check()" scripts/*.sh` → `scripts/check-prompt-history-refs.sh:354`, `scripts/check-vendor-coupling.sh:888` (vendor-coupling's is manifest-based, not a per-file count baseline); `.github/workflows/ci.yml` step "Check prompt history references (runtime-prompt history ratchet)" is the CI shape to mirror; `scripts/ci-local.sh` header: "every `bash scripts/<gate>.sh [--self-test]` line in .github/workflows/ci.yml … (derived, not hand-listed …)"
  revisit when: a third reader of the glossary's matching rules appears (then extract `term_explained` and the term ERE into one sourced module used by score.sh and the gate), or a third per-file count ratchet is added (then extract the shared baseline/raise-check helpers into one sourced module instead of a third copy), or the classifier's false-positive rate makes contributors lower baselines by hand-editing strings to dodge it
  status: confirmed

## Acceptance Criteria
- [ ] AC1: Given a surface file (a script `loomwright/hooks/hooks.json` runs, or one of the listed start-of-session helpers), when a change adds a glossary term with no explanation to an owner-facing string literal — a double-quoted literal, or a single-quoted `printf` format / `echo` argument — then `bash scripts/check-plain-language.sh` exits 1 and prints the file, `path:line`, the term and its glossary plain phrase (e.g. `  loomwright/scripts/x.sh:12: drain — plain: "the review-and-fix loop that keeps working on the PR until it is ready to merge"`); when the base copy can be read, only the uses the base copy lacks are listed.
- [ ] AC2: Given the unexplained uses that exist on the day this lands, when the check runs, then it passes against the committed `loomwright/docs/plain-language-baseline.json` (one entry per surface file, zero-count files included), the same ratchet model as `scripts/check-prompt-history-refs.sh`: count > entry ⇒ exit 1; count < entry ⇒ exit 0 with `lower the baseline: <path> <entry> -> <count>`; a surface file with no entry, or an entry naming a file that is not a surface (orphan), ⇒ ERROR exit 1.
- [ ] AC3: Given a file brought under its baseline, when the baseline is regenerated with `--write-baseline`, then its entry decreases; and given a baseline whose entry (or whose total) is higher than main's baseline, when the check runs, then it exits 1 (`baseline rose: …` / `baseline total rose: …`). The base is `$PLAIN_LANGUAGE_BASE` when set, else `git merge-base origin/main HEAD`, else `origin/main`; an unresolvable base is a skip that `PLAIN_LANGUAGE_REQUIRE_BASE=1` (set in CI) turns into an ERROR; a base that resolves but has no baseline file is the bootstrap skip and passes even under require-base; a malformed base baseline is an ERROR.
- [ ] AC4: Given machine-read text in a surface file — a comment line, a literal containing `PARK:` or a `*_RESULT` token, a literal beginning with `{` or `[`, a run-file key literal (`- <key>: ` / `<key>=`), a line redirected to a file — and a space-free value literal such as `"READY"`, when the check runs, then none of it is counted; the script's header states this method (surfaces, owner-text literal rule, machine-read exclusions, honest limits) in one place.
- [ ] AC5: Given a term whose literal also carries its glossary plain phrase, or a parenthetical of two or more words (`drain (the review-and-fix loop)`), when the check runs, then that use is not counted — the definition of `term_explained` in `loomwright/evals/plain-language-reports/lib/score.sh`, applied per literal; a one-word parenthetical does not explain; a plural (`drains`) is matched like the term; a term marked `case_sensitive` (`READY`) is counted only in that exact case.
- [ ] AC6: Given a missing, unreadable or malformed glossary (not JSON, `.terms` not a non-empty array, an entry without a string `term` and `plain`), or a missing/malformed `hooks.json`, or a listed surface file that does not exist, or zero surface files, when the check runs, then it exits 1 with a clear `check-plain-language: ERROR — …` line naming what is missing — never a silent pass. There is no `|| true` anywhere in the gate or its CI step.
- [ ] AC7: Given the self-test `bash scripts/test-check-plain-language.sh`, when it runs offline on throwaway fixture repos (driving the gate with `--root`, `--baseline`, `--glossary`), then it covers at least: a new unexplained term fails and the output names file, term and plain phrase — once in a double-quoted literal, once in a single-quoted `printf` format copied from the follow-up nudge's shape, and once after a `'"'"'` splice in a `printf` format; a term inside single-quoted jq/awk program text is ignored; an explained term (both forms) passes; each machine-read exclusion is ignored; a case-sensitive term in lower case is ignored; a missing glossary and a malformed glossary each fail closed; below-baseline prints `lower the baseline`; baseline rise and total rise fail; bootstrap skip passes; the LIVE repo passes against the committed baseline; a one-word parenthetical does not explain; a plural is matched; adding a glossary term (fixture glossary) that a surface already uses unexplained makes the gate exit 1 for that file; and a relay-table sync case: every sibling `loomwright/scripts/<name>.sh` named on a non-comment line of `loomwright/scripts/session-resume.sh` has a row in the gate's `SESSION_START_CALLS` table (read from the gate, never restated in the test), and every `surface:` file exists, so a newly called helper turns the test red until it is classified. It sources `loomwright/scripts/hermetic-test-env.sh` as its first executable line, like `scripts/test-check-prompt-history-refs.sh`.
- [ ] AC8: Given `.github/workflows/ci.yml`, when this lands, then a new step in the `static` job — shaped exactly like the "Check prompt history references" step (fetch main into a dedicated ref `refs/plain-language/base`, `PLAIN_LANGUAGE_BASE` + `PLAIN_LANGUAGE_REQUIRE_BASE: "1"`, then `bash scripts/test-check-plain-language.sh` and `bash scripts/check-plain-language.sh`, no `|| true`) — runs the gate, and `bash scripts/ci-local.sh --affected` (which derives its gates from ci.yml) runs the new check and passes on the change.
- [ ] AC9: Given the release rule for a per-PR lane, when this lands, then the PR carries one `changelog.d/ci-check-blocks-unexplained-jargon.md` fragment (prose body, no version string), never edits `plugin.json` / `marketplace.json` / `CHANGELOG.md` by hand, and `bash scripts/check-version-bump.sh` passes.
- [ ] AC10: Given `loomwright/skills/plain-language/glossary.json`, whose `_comment` today lists its readers ("Read by skills/plain-language/SKILL.md (a prompt) and by the readability eval's scorer (jq)"), when this lands, then that `_comment` names no reader list (a pointer instead, e.g. "find its readers with `grep -rl plain-language/glossary.json`"), keeps "Add a term here, never in a prompt", and adds one sentence that a new term counts against the fixed-message baseline at once, so its existing unexplained uses are explained in the same change; nothing else in the file changes (`schema_version`, `labels`, `terms` byte-identical), and `bash loomwright/scripts/test-plain-language-eval.sh` still passes.

## Scope widening
- loomwright/skills/plain-language/glossary.json
- accepted: LP-SCOPE 2026-12-17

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

How this brief honors them: the hook-script surface set is DERIVED from `hooks.json` at run time (never a restated list of hook scripts); the glossary terms are read from `glossary.json` at run time (never restated in the gate or its test); no count of surfaces, terms or baseline total is written into any doc, header or fragment; and the reader list restated in `glossary.json`'s `_comment` is replaced in the same change by a pointer (AC10), because the gate becomes a new reader.

## Rule conflicts (open decisions)
- process-when-one-surface-restates-a-list-table-or-enumeration-owned-by-another-the-restating-copy-is-updated-in-the-same-change-as-its-authority-or-it-is-replaced-by-a-pointer-to-that-authority-a-second-copy-that-drifts-silently-is-the-defect-not-the-drift — conflict: `glossary.json`'s `_comment` lists its readers and the new gate adds one. Owner's choice: honor the rule (Launch Pad Phase 6, LP-RULE-OVR, 2026-12-17) — the `_comment` becomes a pointer in this change (AC10); the file is outside the item's Touches, so the widening goes to the owner through the coordinator (`## Scope widening`).

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| gate | — | `scripts/check-plain-language.sh` (new responsibility: the check — its own CREATE module; a separate concern from the history-refs gate) | HIGH |
| gate test | — | `scripts/test-check-plain-language.sh` | HIGH |
| baseline | — | `loomwright/docs/plain-language-baseline.json` (generated by `--write-baseline`, never hand-written) | HIGH |
| CI wiring | `.github/workflows/ci.yml` (368 — append one step beside the history-refs step: ci.yml is the single authority for CI gates and ci-local derives from it) | — | HIGH |
| glossary pointer | `loomwright/skills/plain-language/glossary.json` (23 — rewrite only the `_comment` string; the file is the glossary's one home) | — | HIGH |
| release | — | `changelog.d/ci-check-blocks-unexplained-jargon.md` | HIGH |

**Not modified:** `scripts/ci-local.sh` (949) is in the requirement's Touches but needs no change — its header says it derives every gate from ci.yml's `bash scripts/<gate>.sh` lines and every non-test ci.yml gate joins the early set, so `--affected` runs the new check automatically. Edit it only if `bash scripts/ci-local.sh --affected --list` does not list the new gate (then the change stays inside Touches).

**Module layout:** the new gate copies the baseline-validation and raise-check helpers (`valid_baseline`, `bad_entries`, base resolution, `raise_check`) from `scripts/check-prompt-history-refs.sh`. That is the second copy of the per-file count ratchet (`check-vendor-coupling.sh`'s raise check is a different, manifest-based design), below §"Module layout"'s "2+ siblings already copy" extract trigger, so no extract row; extracting would modify the history-refs gate, outside Touches. The Design decisions entry names the third ratchet as the extract point.

> **Validator-owned surfaces:** the new files are scanned by existing static gates, which must stay green: `scripts/check-test-hermetic.sh` (the new test must source `hermetic-test-env.sh` first), `scripts/check-mkdir-lock.sh` (no bare non-recursive `mkdir`), the temporary-locale check (use `export LC_ALL=C`, never `LC_ALL=C cmd`), `scripts/check-vendor-coupling.sh` (its manifest's `scan_roots` include `scripts`; prefer not to spell vendor tokens in the new script — map `…/scripts/<name>` by path shape, not by naming the plugin-root variable), and `loomwright/scripts/test-citation-drift.sh` (no bare unpinned `file:N` in committed prose/comments). Files scanned by these validators may need updates; any needed edit outside Touches is a scope widening.

## Touched-file invariants

> Grounded at base `ef8f708b29e569e0963a40222cc9c8f3e1100059`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/skills/plain-language/glossary.json`** — keep: the shape `loomwright/evals/plain-language-reports/lib/score.sh` validates with `jq -e` (`(.labels.decision | type == "string" and length > 0)` … `all(.terms[]; (.term | type == "string" and length > 0) and (.plain | type == "string" and length > 0))`) and that the new gate reads — only `_comment` changes; keep: `"schema_version": 1`; keep: the instruction `Add a term here, never in a prompt.`; pinned by: `loomwright/scripts/test-plain-language-eval.sh` (runs the eval self-test, which reads the REAL glossary in its leg C) — must stay green.
- **`scripts/ci-local.sh`** (lanes only — no edit expected) — keep, if it is edited at all: the gate-derivation regex `bash (scripts/[A-Za-z0-9_.-]+\.sh( --self-test)?|loomwright/scripts/[A-Za-z0-9_.-]+\.sh --check)` and the rule `The early set is DERIVED, never hand-listed` — a new gate is never hand-listed here.
- **`.github/workflows/ci.yml`** — keep: every correctness gate step has no `|| true` (`No \`|| true\`: fail-CLOSED correctness gate.`); keep: a ratchet's base is fetched into a DEDICATED ref, never `refs/remotes/origin/main` (`git fetch --no-tags --depth=1 origin +refs/heads/main:refs/prompt-history-refs/base`); mirror: the new step's shape matches the step named `Check prompt history references (runtime-prompt history ratchet)` (env `PROMPT_HISTORY_REFS_REQUIRE_BASE: "1"` → `PLAIN_LANGUAGE_REQUIRE_BASE: "1"`); mirror: `scripts/ci-local.sh` turns each line matching `bash (scripts/[A-Za-z0-9_.-]+\.sh( --self-test)?|loomwright/scripts/[A-Za-z0-9_.-]+\.sh --check)` into a local gate, so both new lines are written exactly `bash scripts/test-check-plain-language.sh` and `bash scripts/check-plain-language.sh` with no extra arguments; keep: root `scripts/test-*.sh` are not globbed by the suite runner (`Root scripts/test-*.sh are not globbed by`), so the self-test line is explicit in the step.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `scripts/test-check-plain-language.sh` — new unexplained term fails, output names file/term/plain phrase | delete the line in `scripts/check-plain-language.sh` that increments `violations` for a file above its entry |
| `scripts/test-check-plain-language.sh` — explained term (bracket form) passes | make `is_explained` in `scripts/check-plain-language.sh` always return 1 (not explained) |
| `scripts/test-check-plain-language.sh` — explained term (plain-phrase form) passes | delete the plain-phrase comparison line inside `is_explained` in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — `PARK:` literal ignored | delete the `PARK:` alternative from `MACHINE_READ_ERE` in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — `*_RESULT` literal ignored | delete the `_RESULT` alternative from `MACHINE_READ_ERE` in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — literal beginning with `{` or `[` ignored | delete the JSON/log-record (`{`/`[`) alternative from `MACHINE_READ_ERE` in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — run-file key literal (`- <key>: ` / `<key>=`) ignored | delete the key-form alternative from `MACHINE_READ_ERE` in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — line redirected to a file ignored | delete the redirect-to-file line skip in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — comment lines ignored | delete the comment-line skip in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — term in a single-quoted `printf` format counted | delete the single-quoted printed-text branch (the `printf`/`echo` single-quote extraction) in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — term after a `'"'"'` splice in a `printf` format counted | split touching quoted segments into separate literals (delete the join step) in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — term in single-quoted jq/awk program text ignored | make the single-quote branch in `scripts/check-plain-language.sh` extract every single-quoted literal, not only `printf`/`echo` arguments |
| `scripts/test-check-plain-language.sh` — below-baseline prints `lower the baseline` | delete the `lower the baseline:` print line in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — baseline total rose fails | delete the line in `raise_check` of `scripts/check-plain-language.sh` that adds 1 to `violations` when the total rose |
| `scripts/test-check-plain-language.sh` — bootstrap skip passes under require-base | make the no-baseline-at-base branch of `raise_check` in `scripts/check-plain-language.sh` call `err` instead of returning |
| `scripts/test-check-plain-language.sh` — a newly added glossary term with unexplained surface uses turns the gate red | make the gate read only the first glossary term (`.terms[0]`) in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — LIVE repo passes against the committed baseline | raise one surface's count by adding an unexplained glossary term to a double-quoted literal in `loomwright/scripts/session-resume.sh` (scratch copy only) |
| `scripts/test-check-plain-language.sh` — relay-table sync | delete the `curation-status.sh` row from `SESSION_START_CALLS` in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — one-word parenthetical does not explain | change the two-plus-word parenthetical ERE in `is_explained` of `scripts/check-plain-language.sh` to accept any `( … )` |
| `scripts/test-check-plain-language.sh` — plural matched | delete the optional `s?` from the term ERE in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — space-free value literal (`"READY"`) ignored | delete the contains-a-space test for a literal in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — case-sensitive term in lower case ignored | flip the `case_sensitive` branch in `scripts/check-plain-language.sh` to always match case-insensitively |
| `scripts/test-check-plain-language.sh` — missing / malformed glossary fails closed | delete the `err` call for a missing or malformed glossary in `scripts/check-plain-language.sh` |
| `scripts/test-check-plain-language.sh` — baseline rose fails | delete the line in `raise_check` of `scripts/check-plain-language.sh` that adds the raised-entry count to `violations` |
| `scripts/test-check-plain-language.sh` — new hook script is a surface | drop the hooks.json-derived half of the surface enumeration in `scripts/check-plain-language.sh` (scan only the relay-table files) |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Plain-language jargon ratchet: gate, self-test, baseline, CI step, glossary pointer, fragment | all | 2 modify, 4 create | `skills/ci-cd/SKILL.md`, `skills/plain-language/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1 — Plain-language jargon ratchet (LAUNCHABLE)
provides:
  - {kind: "file", path: "scripts/check-plain-language.sh"}
  - {kind: "symbol", path: "scripts/check-plain-language.sh", name: "MACHINE_READ_ERE"}
  - {kind: "symbol", path: "scripts/check-plain-language.sh", name: "is_explained"}
  - {kind: "symbol", path: "scripts/check-plain-language.sh", name: "SESSION_START_CALLS"}
  - {kind: "symbol", path: "scripts/check-plain-language.sh", name: "raise_check"}
  - {kind: "symbol", path: "scripts/check-plain-language.sh", name: "PLAIN_LANGUAGE_REQUIRE_BASE"}
  - {kind: "file", path: "scripts/test-check-plain-language.sh"}
  - {kind: "file", path: "loomwright/docs/plain-language-baseline.json"}
  - {kind: "symbol", path: ".github/workflows/ci.yml", name: "bash scripts/check-plain-language.sh"}
  - {kind: "symbol", path: "loomwright/skills/plain-language/glossary.json", name: "_comment"}
  - {kind: "file", path: "changelog.d/ci-check-blocks-unexplained-jargon.md"}
requires: []
lanes:
  - "scripts/check-plain-language.sh"
  - "scripts/test-check-plain-language.sh"
  - "loomwright/docs/plain-language-baseline.json"
  - ".github/workflows/ci.yml"
  - "scripts/ci-local.sh"
  - "loomwright/skills/plain-language/glossary.json"
  - "changelog.d/ci-check-blocks-unexplained-jargon.md"
external_requires:
  - "jq (already required by every root CI gate)"
```

## Context Pack

### Pack 1
- check: bash scripts/test-check-plain-language.sh && bash scripts/check-plain-language.sh && bash scripts/ci-local.sh --affected
- scripts/check-prompt-history-refs.sh:1-75 — the header shape to mirror: scanned set, verdicts, raise-check base cases (a)/(b)/(c), honest limit, usage
- scripts/check-prompt-history-refs.sh:150-181 — `tokens_of`, `valid_baseline`, `bad_entries`: the per-file counting and fail-closed baseline validation idiom
- scripts/check-prompt-history-refs.sh:261-345 — base resolution and per-file verdicts with the base-copy filter (the getline note on an empty base file)
- scripts/check-prompt-history-refs.sh:347-400 — `raise_skip` / `raise_check` / final verdict lines
- scripts/test-check-prompt-history-refs.sh:1-60 — the self-test's fixture-repo pattern and the hermetic-env source line
- .github/workflows/ci.yml:69-83 — the history-refs CI step to mirror
- loomwright/skills/plain-language/glossary.json:1-23 — the glossary schema (`.terms[].term`, `.plain`, `case_sensitive`)
- loomwright/evals/plain-language-reports/lib/score.sh:40-123 — the glossary validation and `term_explained` / term ERE the gate mirrors exactly
- loomwright/skills/plain-language/SKILL.md:30-44 — the explained-use rule (plain phrase, or a few words in parentheses) and what counts as machine-read text
- loomwright/hooks/hooks.json:1-40 — the `.command` strings the surface set is derived from
- loomwright/scripts/automate-helpers.d/followup.sh:164 — the single-quoted `printf` format shape the gate must examine (the follow-up nudge)
- loomwright/scripts/session-resume.sh:245-256 — the `curation-status.sh nudge` relay (a `surface:` row)
- loomwright/scripts/session-resume.sh:545-565 — a `printf '**Background processes:** …'` notice built by session-resume itself from proc-registry's machine-read summary line (an `out-of-scope:` row)

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1
- **Estimated batches:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/ci-cd/SKILL.md`, `skills/plain-language/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| False positives annoy contributors (a literal the classifier calls owner text is really machine-read) | MEDIUM | The baseline ratchet keeps the first run green; the space-required literal rule and the `MACHINE_READ_ERE` exclusions cut value/record literals; the header names the method and its honest limits so a contributor can see why a line counted; the explained-use forms give a one-edit fix that also improves the message |
| False negatives: owner text the method cannot see (heredocs, multi-line literals, single-quoted text that is not a `printf`/`echo` argument) | MEDIUM | Stated as honest limits in the header; single-quoted `printf` formats and `echo` arguments ARE examined (the repo's main notice idiom); hook scripts are derived from hooks.json so new hooks are never missed; the self-test's helper-list sync case turns a newly relayed session-start helper into a red test |
| Prior churn (postmortem ledger) on `.github/workflows/ci.yml`: 18 entries / 37 rounds, recurring `convention_mismatch` and `drain_churn`, with a `self_heal_miss` in prior rounds | HIGH | Copy the history-refs step's exact shape (dedicated base ref, `*_REQUIRE_BASE: "1"`, explicit self-test line, no `|| true`) and the comment style above it; run `bash scripts/ci-local.sh --affected` before push |
| `check-vendor-coupling.sh` scans `scripts/` and may count vendor tokens in the new gate, raising its ratchet | MEDIUM | Derive hook script paths by path shape (`…/scripts/<name>`), not by naming the plugin-root variable; if the gate still flags, the manifest edit is outside Touches and goes through the lane's scope-widening record, never a silenced gate |
| The gate's explained-use rule drifts from score.sh's `term_explained` | LOW | Mirror score.sh's EREs exactly and name score.sh in the gate header; the Design decisions entry names the extract point |
| Adding a glossary term blocks CI until every existing unexplained use of it in a surface is explained in the same PR (the term-driven count rise cannot be absorbed by `--write-baseline`, since `raise_check` refuses a rising entry/total) | MEDIUM | Deliberate: a new term is new jargon to clean up. Stated as an honest limit in the gate header and in the glossary `_comment` (AC10); pinned by an AC7 case; the failure output names each use and its plain phrase, so the fix is mechanical |
| `glossary.json` is outside the item's Touches (owner chose to honor the restated-list rule) | LOW | Recorded in `## Scope widening` as `pending-coordinator`; the coordinator asks the owner once; the edit is the `_comment` string only |
| Duplicated ratchet helpers drift from `check-prompt-history-refs.sh` | LOW | Copy the helpers whole with their comments; Design decisions names the third ratchet as the extract point |
| CI's shallow checkout compares with main's tip, not the merge base, so a stale branch reads `baseline rose` | LOW | Same honest limit as the history-refs gate; state it in the header; a rebase clears it |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main
- **Release:** per-PR lane — the PR carries only `changelog.d/ci-check-blocks-unexplained-jargon.md`; it never runs `scripts/bump-version.sh` and never hand-edits a version file; requirement: `bash scripts/check-version-bump.sh` passes

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-17-ci-check-blocks-unexplained-jargon.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-18T03:41:47Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1233
- **Branch:** feature/ci-check-blocks-unexplained-jargon
- **Files changed:** 6
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Added the fail-closed plain-language ratchet (scripts/check-plain-language.sh), its self-test, generated baseline, ci.yml static step, glossary _comment pointer and changelog fragment. Three heal rounds fixed a fail-open lexer bug, a ci.yml comment that broke the history-refs self-test, a false fail-closed error on quoted braces, a pipefail-ratchet hit, an unpinned brace_end change, per-line redirects hiding other commands' messages and an unsynced score.sh copy. CI green on 579358e1. Final-fix verification left two MEDIUM findings (single-line block/subshell/pipeline-tail redirects now counted — fail-closed; two redirect branches untested) for the owner.

## Not verified
- **GitHub CI static-job step, including the refs/plain-language/base fetch** — runs only on GitHub; verified locally through ci-local --affected (subtask 1). Since then CI ran green on 579358e1.
