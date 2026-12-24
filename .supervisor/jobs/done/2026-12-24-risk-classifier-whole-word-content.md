# Supervisor Job: The risk classifier's class-(a) content rules match whole words, not letters inside other words

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L28
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-gaps-2026-12-21/2026-12-21-231601-risk-classifier-content-rules-match-whole-words-not-letters-inside-words.md
- **Base commit:** c9a13ca824c56f081e3c4d3d21ffe421d7c92470

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash 3.2-safe shell + `jq`, `grep -E`, BSD/GNU `sed -E`, `tr`; no new dependency |
| 2 | Dependency Availability | GO | Nothing new; the classifier already requires `jq` |
| 3 | Architecture Fit | GO | `classify-risk.sh` keeps the heuristic as DATA lists read by both the classifier and `--kind-table`; a word-forms list beside `GENERIC_GLOBS` fits that shape |
| 4 | Scope vs Supervisor Capability | GO | 3 modify + 1 create, well under the single-agent threshold |
| 5 | Hard Blockers | CAUTION | Needs two paths outside the item's Touches: `loomwright/docs/result-schemas/supervisor-result.md` (the ONE committed copy of `--kind-table`, byte-compared by `test-classify-risk.sh` E1) and the `changelog.d/` fragment. Asked once at Phase 6 (`LP-SCOPE`) — in this `--parallel` lane recorded `pending-coordinator` |

**Overall Verdict:** CAUTION

## Task
**Goal:** Make `classify-risk.sh`'s class-(a) security/financial/migration **content** rules count a changed line only when the keyword is a whole identifier part (or one of its listed word forms), so prose such as "Authority" or "author" in a changelog, doc or evidence line no longer reads high-risk — while every path rule, class (b), the size class, the project `.agent/risk.json` extension, the fail-closed `unclassifiable` paths and the `reasons[]` format stay exactly as they are.

**Problem Statement:**
The owner running `/automate` with the trusted-merge gate (and every Phase 4.5 red-team lens run) needs the built-in class-(a) content rules to fire on code that handles credentials and not on prose words that happen to contain `auth` or `token`, because today the match is a case-insensitive substring (`content_hits` → `grep -icF`).
Currently, PR #1068 (base `abb03cfd`, squash `1f17b338`) reads `{"high_risk":true,"reasons":["content: 1 changed line(s) matched *auth*"]}` on today's `main` only because a changelog/version-history line says "Authority" (reproduced at Launch Pad time; issue #1069 — #1050, #1056, #1061, #1063, #1066 parked the same way). The committed live-case fixture `fixtures/risk-policy-live-case/pr1267.tsv` shows the same: its 2 `*auth*` hits are both "Protocol authority". This causes small PRs to park as high risk and the parks that remain to lose meaning.
Success looks like: the MUST-match / MUST-NOT-match table below is pinned by `test-classify-risk.sh`, and `bash loomwright/scripts/classify-risk.sh abb03cfd 1f17b338` reports no `content:` reason for `*auth*`.

**Scope note (owner policy, R5 as amended 2026-12-22):** this repo's automation profile now carries a non-empty `risk_paths`, so `gate-eval` (which passes `--owner-policy`) replaces classes (a)–(c) here and counts keywords only on listed paths. The change still matters for the built-in heuristic: the Phase 4.5 lens (never passes the flag), `gate-eval` on any repo with no policy, and the fallback when the profile is unreadable. The `--owner-policy` keyword count (`on a high-risk path matched`) is deliberately left unchanged: it only adds a reason to a path that already parks, so changing it cannot change a verdict, and the requirement predates that mode (Risk Assessment row 4).

**Design (the contract is the pinned table, not the regex):**
1. A new DATA list in `classify-risk.sh`, beside `GENERIC_GLOBS`, named exactly `CONTENT_WORD_FORMS` (a single-quoted string, one `<pattern>=<forms>` line per class-(a) word pattern, forms space-separated in exactly the order below), each form a lowercase `[a-z]` word, a trailing `*` meaning "any lowercase letters follow". Each forms line, and every literal a `## Pin mutations` row flips or deletes, appears exactly once in the file (the header comment points at the list instead of restating the forms lines). Required content:
   - `*auth*=auth auths authn authz authenticat* authoriz* authoris* oauth unauthoriz* unauthenticat*`
   - `*authz*=authz`
   - `*security*=security`
   - `*crypto*=crypto*`
   - `*secret*=secret secrets`
   - `*token*=token tokens`
   - `*payment*=payment payments`
   - `*migration*=migration migrations`
   The slash-bearing class-(a) entries (`migrations/`, `terraform/`, `packages/contracts/`) have no forms line and keep today's substring content match (they are path fragments, not words). Class (b) words (`workflow`, `automation`, `orchestration`) have no forms line and keep today's substring content match.
2. Changed lines are normalized ONCE (refs mode) into a parallel file, one output line per changed line, under `LC_ALL=C`: split camelCase with exactly these two `sed -E` expressions, in this order — `s/([A-Z]+)([A-Z][a-z])/\1 \2/g` then `s/([a-z0-9])([A-Z])/\1 \2/g` — lowercase, then map every byte outside `a-z` and newline to a space with exactly `tr -c 'a-z\n' ' '` (so `_`, `-`, `.`, `/`, digits and punctuation are all boundaries). `content_word_hits <pattern>` then counts normalized lines matching `(^| )(<forms as an ERE alternation, * → [a-z]*>)( |$)`. Forms are fixed `[a-z*]` data, never caller text, so the ERE cannot be injected.
3. `content_hits_for <pat> <lit>`: the forms of `<pat>` when `CONTENT_WORD_FORMS` has a line for it → `content_word_hits`; otherwise → today's `content_hits "<lit>"` unchanged. The generic (a)/(b)-word loop's content step becomes exactly `  n="$(content_hits_for "$pat" "$lit")"` followed by the unchanged reason line `  [ "$n" -gt 0 ] && reason "content: $n changed line(s) matched $pat"`.
4. `content_hits` itself, the project `content[]` loop (`n="$(content_hits "$w")"`), the `--owner-policy` keyword loop, every path branch, trusted-root, protected, gate-config, size, the dedupe/cap and every `unclassifiable` exit are not edited.
5. `--kind-table` (the single source) states the new content rule for row (a) and prints the forms from `CONTENT_WORD_FORMS` (no second copy); `docs/result-schemas/supervisor-result.md`'s `<!-- risk-table:begin/end -->` block is regenerated from it byte-for-byte. The header comment's heuristic block and HONEST LIMITS are updated (a comment or variable whose identifier part IS a form — `token`, `secret` — still trips (a); prose containing the whole word still trips, by design: no file is excluded).

## Acceptance Criteria
**Happy path:**
- [ ] Given a diff whose only changed line is a `changelog.d/` line containing "Authority", when `classify-risk.sh` runs, then it reports no `content:` reason for `*auth*` (and `high_risk` is not set by that line).
- [ ] Given a diff whose changed code lines contain `AUTH_TOKEN`, `authToken`, `authenticate(`, `authorization`, `oauth`, `OAuth2`, `x-auth-header`, `access_token`, `csrfToken`, `client_secret` or `payments`, when the classifier runs, then each still produces a `content:` reason for its class-(a) pattern.
- [ ] Given the class-(a) content patterns, then a test table in `loomwright/scripts/test-classify-risk.sh` (a section headed with the word `MUST-NOT`) pins both lists, one fixture per token, each on an innocuous code path (`src/app/handler.ts`): tokens that MUST match — the list above plus `UnauthorizedException`, `unauthenticated` and `JWTToken` — each asserting `has_reason "content: 1 changed line(s) matched <pattern>"` for every pattern the token names (`AUTH_TOKEN` / `authToken` assert both `*auth*` and `*token*`); and tokens that MUST NOT — at least `Authority`, `author`, `authored`, `Authorship`, `secretary` — each asserting `high_risk` false and no `content:` reason. The test fails if either list changes behaviour — proven by the mutation controls in `## Pin mutations`.

**Edge cases:**
- [ ] Given a changed path that matches a class-(a) path glob (for example `src/auth/handler.ts` or `docs/authority.md`), when the classifier runs, then the `path:` reason is unchanged from today (`path: docs/authority.md matched *auth*`) — only content matching changes.
- [ ] Given a project `.agent/risk.json` with `content[]` words, when the classifier runs, then those project words match exactly as they do today — pinned by a case where the project word sits inside a longer word (base `base-rj-ok`'s `stripe` in a changed line `pinstripes`) and still yields `project: 1 changed line(s) matched stripe`.
- [ ] Given the class-(b) workflow words and the size class, when the classifier runs, then their behaviour is unchanged — pinned by a case where a (b) word sits inside a longer word (`subworkflows`) and still yields `content: 1 changed line(s) matched workflow`; the existing size cases and O1b stay green unedited.

**Error scenarios / invariants:**
- [ ] Given any diff, then the classifier still has NO exclude list, NO flag, NO config key and NO path that skips content matching: changelog, docs and evidence lines are matched by the same whole-word rule as code — pinned by a case where `AUTH_TOKEN` on a `changelog.d/` line and on a `docs/evidence/` line each still yields `content: 1 changed line(s) matched *auth*` (CLAUDE.md §"Failure-Mode Invariants", condition 6 has no override).
- [ ] Given the classifier cannot read the diff, then it still reports `unclassifiable` exactly as today (fail-closed unchanged) — the existing D and P10 cases stay green with their expected strings unedited.
- [ ] The `reasons[]` line format (`content: N changed line(s) matched <pattern>`) is unchanged — the reason line in the generic loop is not edited, and every new table row asserts the exact string.

**Validation (requirement `## Validation`):**
- [ ] Given base `abb03cfd` and head `1f17b338` (PR #1068: its base and its squash-merge commit, whose tree equals the PR head), when `bash loomwright/scripts/classify-risk.sh abb03cfd 1f17b338` runs, then `reasons` has no `content: … matched *auth*` entry — and a committed evidence file `docs/evidence/risk-classifier-whole-word-content.md` contains that command with its output before the change (`{"high_risk":true,"reasons":["content: 1 changed line(s) matched *auth*"],"changed_files":13,"changed_lines":337,"source":"classify-risk.sh"}`, captured by Launch Pad at base `c9a13ca8`) and after it, and the PR body links to it.
- [ ] `bash loomwright/scripts/test-classify-risk.sh` passes, including the new MUST / MUST-NOT table.
- [ ] `bash scripts/ci-local.sh --affected` passes, and every suite it lists as not covered directly is run and green; the suites that consume the classifier's live output — `test-automate-helpers.sh`, `test-gate-auto.sh`, `test-pr-scorecard.sh`, `test-replay-eval.sh`, `test-lane-policy.sh`, `test-dispatch-pr-review.sh` — are run and green whether or not it lists them.

**Supporting work (serves the lines above):**
- [ ] `bash loomwright/scripts/classify-risk.sh --kind-table` prints the new row-(a) content rule and forms, and the `<!-- risk-table:begin/end -->` block in `loomwright/docs/result-schemas/supervisor-result.md` equals it byte-for-byte (E1, P11 green).
- [ ] O1a's expected reasons drop `"content: 2 changed line(s) matched *auth*"` (both hits are "Protocol authority"), keep the 5 `*token*` hits (`check-token-budget` — `token` is a whole identifier part) and every other entry; the O1 comment says the live verdict was recorded under the substring rule. No other existing expected string in the suite changes.
- [ ] `changelog.d/risk-classifier-whole-word-content.md` exists (lane PR: fragment only, no version bump).

## Scope widening
- loomwright/docs/result-schemas/supervisor-result.md
- changelog.d/risk-classifier-whole-word-content.md
- docs/evidence/risk-classifier-whole-word-content.md
- accepted: LP-SCOPE 2026-12-24

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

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

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| classifier | `loomwright/scripts/classify-risk.sh` (651 — the single authority for the heuristic; the forms list and the matcher are siblings of `GENERIC_GLOBS` / `content_hits`, which `--kind-table` must read from the same file, so they are appended in place) | — | HIGH |
| tests | `loomwright/scripts/test-classify-risk.sh` (1328 — the classifier's co-located suite that the requirement's Validation 1 names; the new table is one more lettered section beside H/I, using the suite's own `mk_branch` / `run` helpers) | — | HIGH |
| docs | `loomwright/docs/result-schemas/supervisor-result.md` (the ONE committed `--kind-table` copy; regenerated, not hand-edited) | `changelog.d/risk-classifier-whole-word-content.md`, `docs/evidence/risk-classifier-whole-word-content.md` | HIGH |

> **Validator-owned surfaces:** `test-classify-risk.sh` E1/E2/P11 byte-compare `--kind-table` against the `<!-- risk-table:begin/end -->` block in `loomwright/docs/result-schemas/supervisor-result.md` (folded into the map above). `scripts/check-doc-currency.sh` scans `loomwright/docs/` (covered by `corpus-task: doc-currency-green`).

**Total estimated files:** 3 modify + 2 create

## Touched-file invariants

> Grounded at base `c9a13ca824c56f081e3c4d3d21ffe421d7c92470`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/classify-risk.sh`** — keep: noglob is load-bearing for glob-shaped data words — `set -fuo pipefail` stays, and the new `CONTENT_WORD_FORMS` forms (`authenticat*`, `crypto*`, …) are iterated only under it (the I-section cwd-seeded case and its `-f`-deletion mutant must stay green/red); always exit 0 and every object built with `jq --arg` (`emit_unclassifiable() {`); read-only, never `cd` (every git call is `git -C "$root"`); no eval / source of read content (`never executes any`); the reason format `reason "content: $n changed line(s) matched $pat"`; `--paths` mode has no changed lines (`: > "$tmp/lines"`), so the normalized file must be empty there too; reuse: `strip_stars` and `content_hits()` for the non-word patterns, `reason()` for every reason; mirror: `--kind-table` is the single source of `| (a) security / financial / migration |` and `docs/result-schemas/supervisor-result.md` carries its one copy between `<!-- risk-table:begin -->` / `<!-- risk-table:end -->`; untouched: the owner-policy keyword line `on="$(grep -icF -- "$lit" "$tmp/olines" || true)"` and the project line `n="$(content_hits "$w")"`; fired by: `automate-helpers.sh gate-eval` condition 6 (`--owner-policy`), the Phase 4.5 lens (`classify-risk.sh "$BASE_BRANCH" HEAD`), `gate-auto.sh` (`--paths`), `review-heal-next-step.sh` / `dispatch-pr-review.sh` (`--trusted-root`); pinned by: `test-classify-risk.sh` H (`awk '/^  n="\$\(content_hits "\$lit"\)"$/ {getline; next} {print}'`), E1 (`E1 --kind-table output == RESULT_SCHEMAS`), P10 (`P10 nine refs / --paths outputs are byte-identical`), OM3 (`grep -icF -- "\$lit" "\$tmp\/olines"`).
- **`loomwright/scripts/test-classify-risk.sh`** — keep: `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"` first; fixtures built in `mktemp -d` and run from `$ELSEWHERE` with `--root "$R"`; every mutation control gated on non-empty + differs + `bash -n` (`if [ -s "$MUT/classify-risk.sh" ] && ! cmp -s "$S" "$MUT/classify-risk.sh" && bash -n`); reuse: `mk_branch` (`mk_branch() { mk_from main "$@"; }`), `mk_from`, `run`, `j` / `jc` / `has_reason`, `ok` / `no`; update in place, never weaken: the H anchor (moves to the new generic-loop line, H1/H2 stay live), O1a's expected reasons (`O1a #1267 replay`); unchanged expected strings: P10 gold, O1b, D, B3 (`content: 1 changed line(s) matched *token*` — `const token = "abc";` still matches).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-classify-risk.sh` — MUST-NOT rows `Authority`, `author`, `authored`, `Authorship` | flip `authenticat* authoriz*` → `authenticat* author*` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — MUST-NOT row `secretary` | flip `secret secrets` → `secret*` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — MUST row `authorization` | flip `authoriz* authoris*` → `authorizx authoris*` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — MUST row `authenticate(` | flip `authz authenticat*` → `authz authenticatx` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — MUST row `oauth` | flip `authoris* oauth` → `authoris*` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — MUST row `UnauthorizedException` | flip `unauthoriz* unauthenticat*` → `unauthenticat*` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — MUST row `unauthenticated` | flip `unauthoriz* unauthenticat*` → `unauthoriz*` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — MUST row `payments` | flip `payment payments` → `payment` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — MUST rows `authToken`, `csrfToken` | flip `s/([a-z0-9])([A-Z])/\1 \2/g` → `s/([a-z0-9])([A-Z])/\1\2/g` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — MUST row `JWTToken` | flip `s/([A-Z]+)([A-Z][a-z])/\1 \2/g` → `s/([A-Z]+)([A-Z][a-z])/\1\2/g` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — MUST rows `AUTH_TOKEN`, `access_token`, `client_secret`; the `AUTH_TOKEN` on `changelog.d/` and `docs/evidence/` cases | flip `tr -c 'a-z\n' ' '` → `tr -c 'a-z_\n' ' '` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — MUST row `x-auth-header` | flip `tr -c 'a-z\n' ' '` → `tr -c 'a-z-\n' ' '` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — MUST row `OAuth2` | flip `tr -c 'a-z\n' ' '` → `tr -c 'a-z0-9\n' ' '` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — AC1 changelog "Authority" case; O1a (no `*auth*` reason) | flip `n="$(content_hits_for "$pat" "$lit")"` → `n="$(content_hits "$lit")"` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — H1 (content branch live) | delete `n="$(content_hits_for "$pat" "$lit")"` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — path pin `docs/authority.md` (`path: docs/authority.md matched *auth*`) | delete `case "$p" in *"$lit"*) reason "path: $p matched $pat" ;; esac` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — project pin `pinstripes` (`project: 1 changed line(s) matched stripe`) | flip `grep -icF -- "$1" "$tmp/lines"` → `grep -icwF -- "$1" "$tmp/lines"` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — (b) pin `subworkflows` (`content: 1 changed line(s) matched workflow`) | flip `grep -icF -- "$1" "$tmp/lines"` → `grep -icwF -- "$1" "$tmp/lines"` in `loomwright/scripts/classify-risk.sh` |

The `AUTH_TOKEN`-on-`changelog.d/`/`docs/evidence/` cases guard against a future path exclusion; no exclusion code exists to mutate, so their row is the byte-map flip that turns them red. Each flip/delete literal above occurs exactly once in the base-plus-change `classify-risk.sh` (Design 1), so `run-pin-mutations.sh` can apply every row.

Each row is also wired as an in-suite mutation control (a sed/awk copy into `$TMP`, gated on non-empty + differs + `bash -n`, asserting the named rows go red), like H and OM1–OM6.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Whole-word class-(a) content matching + pinned MUST/MUST-NOT table | all | 3 modify, 2 create | `skills/unit-testing/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/classify-risk.sh", name: "CONTENT_WORD_FORMS"}
  - {kind: "symbol", path: "loomwright/scripts/classify-risk.sh", name: "content_word_hits"}
  - {kind: "symbol", path: "loomwright/scripts/classify-risk.sh", name: "content_hits_for"}
  - {kind: "symbol", path: "loomwright/scripts/test-classify-risk.sh", name: "MUST-NOT"}
  - {kind: "file", path: "changelog.d/risk-classifier-whole-word-content.md"}
  - {kind: "file", path: "docs/evidence/risk-classifier-whole-word-content.md"}
requires: []
lanes:
  - "loomwright/scripts/classify-risk.sh"
  - "loomwright/scripts/test-classify-risk.sh"
  - "loomwright/docs/result-schemas/supervisor-result.md"
  - "changelog.d/risk-classifier-whole-word-content.md"
  - "docs/evidence/risk-classifier-whole-word-content.md"
external_requires: []
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-classify-risk.sh
- loomwright/scripts/classify-risk.sh:65-153 — header: output contract, heuristic text and HONEST LIMITS to update
- loomwright/scripts/classify-risk.sh:167-210 — the DATA lists and `print_kind_table` (the forms list goes here; row (a) text)
- loomwright/scripts/classify-risk.sh:340-379 — changed-line extraction, `--paths` empty lines, `content_hits` / `strip_stars`
- loomwright/scripts/classify-risk.sh:403-414 — the generic (a)/(b)-word loop whose content step changes
- loomwright/scripts/classify-risk.sh:450-466 — the `--owner-policy` keyword loop (left unchanged)
- loomwright/scripts/test-classify-risk.sh:90-130 — fixture repo and `mk_branch` cases
- loomwright/scripts/test-classify-risk.sh:386-396 — E1/E2 table byte-compare
- loomwright/scripts/test-classify-risk.sh:464-484 — H mutation control (anchor to move)
- loomwright/scripts/test-classify-risk.sh:985-998 — O1a/O1b live-case expected reasons
- loomwright/scripts/test-classify-risk.sh:1274-1297 — P10 gold / P11 (must stay unedited and green)
- loomwright/docs/result-schemas/supervisor-result.md:96-108 — the committed risk-table copy

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Narrowing a correctness gate: credential identifiers the substring rule matches today stop matching content — lower-case joined names (`csrftoken`, `accesstoken`, `authtoken`, `apitoken`), suffixed forms not listed (`tokenizer`, `tokenized`), and any unlisted prefix (`preauth`, `reauthenticate`). `UnauthorizedException` / `unauthorized` / `unauthenticated` are kept by the added `unauthoriz*` / `unauthenticat*` forms | HIGH | Accepted per the owner decision (2026-12-21: whole-word / identifier matching only); the MUST-match table is pinned with mutation controls; every path rule is unchanged, so a credential file under an `*auth*`/`*secret*`/`*token*` path still parks; forms are DATA, so adding one is a one-word, test-covered change; the lost cases are listed in the header HONEST LIMITS |
| Feasibility (Phase 2.5): the fix needs `loomwright/docs/result-schemas/supervisor-result.md` and a `changelog.d/` fragment outside the item's Touches | MEDIUM | Recorded under `## Scope widening` as `pending-coordinator` for the coordinator's re-gate; the doc block is regenerated from `--kind-table`, never hand-edited |
| Prior churn (postmortem ledger): `test-classify-risk.sh` (10) and `classify-risk.sh` (6) — recurring `self_heal_churn` (8), `drain_churn` (3), all at the self_heal stage | MEDIUM | Ship the mutation controls with the change (Pin mutations) and keep every existing expected string except O1a unedited, so Phase 4.5 has no "vacuous pin" or "silent re-pin" finding to raise |
| `--owner-policy` keyword count stays a substring (`on a high-risk path matched`) — two matching rules for one keyword list | LOW | Verdict-neutral (the path already parks); named in the header HONEST LIMITS; a follow-up can route it through `content_hits_for` with OM3 re-anchored |
| Portability: BSD `sed -E` / `tr` on macOS vs GNU on CI; locale-dependent `[A-Z]` ranges | MEDIUM | Run the normalization under `LC_ALL=C`; `\1 \2` back-references in `sed -E` are POSIX on both; CI's ubuntu job runs the same suite |
| Other suites consume the classifier's live output (`test-automate-helpers.sh`, `test-gate-auto.sh`/`gate-auto.sh --paths`, `test-pr-scorecard.sh`, `test-replay-eval.sh`, `test-lane-policy.sh`, `test-dispatch-pr-review.sh`) and may hold a fixture whose high-risk verdict rested on a prose substring | MEDIUM | Run those suites (plus `bash scripts/ci-local.sh --affected`) before push; a turned-red fixture is re-checked against this brief's table, never re-pinned silently |
| O1a re-pin could look like weakening a fidelity pin | LOW | The re-pin removes exactly the two "Protocol authority" hits and states why in the O1 comment; `*token*` (5) and every other entry stay |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-24-risk-classifier-whole-word-content.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-24T03:27:16Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1305
- **Branch:** feature/risk-classifier-whole-word-content
- **Files changed:** 5
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 0
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** classify-risk.sh class-(a) content rules now match whole identifier parts via CONTENT_WORD_FORMS; MUST/MUST-NOT table and 17 in-suite mutation controls pinned; kind-table doc regenerated; PR #1068 range now reads high_risk false. Phase 4.5 review PASS on round 1 (one LOW test-quality note dismissed below the MEDIUM floor).

## Not verified
- **Phase 4.5 red-team lens and automate-helpers.sh gate-eval condition 6 on a live PR** — no live /automate or Phase 4.5 run on this branch's plugin; only the consumer suites ran (subtask 1)
