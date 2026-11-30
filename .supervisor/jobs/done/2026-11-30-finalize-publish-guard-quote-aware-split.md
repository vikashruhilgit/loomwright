# Supervisor Job: The finalize-publish guard splits commands quote-aware, so quoted text never moves or blurs the publish target

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/guppy
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: vikashruhilgit/finalize-guard-quote-aware
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (one prunable worktree under a scratch dir; unrelated)
- **Source requirement:** .supervisor/requirements/2026-11-30-073031-finalize-publish-guard-splits-commands-quote-aware.md
- **Base commit:** eed9dfc0b4e52940ea6605467729277a5de70f1c

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | A bash 3.2-safe shell script plus its co-located static `test-*.sh` suite, the repo's standard shape |
| 2 | Dependency Availability | GO | No new dependency; the guard and the suite already require `jq` and `git` |
| 3 | Architecture Fit | GO | The change replaces the segment split inside `cmd_has_publish` / `mark_parens`; hook wiring, run-root resolution and the marker lifecycle are untouched |
| 4 | Scope vs Supervisor Capability | CAUTION | 3 modified files + 2 created, one worker. The evidence file `docs/evidence/finalize-publish-quote-aware-split.md` is outside the requirement's `## Touches` (Criterion 20 needs it in place of PR-body evidence); this is asked once at Phase 6 (`LP-SCOPE`) |
| 5 | Hard Blockers | GO | `guard-finalize-publish.sh` and its suite are not on the test-integrity guard's protected list (`guard-test-integrity.sh` names the file only in header comments) |

**Overall Verdict:** CAUTION

## Task
**Goal:** One quote-aware reading of the command decides both the segment split and the parenthesis stack in `guard-finalize-publish.sh`. Text inside single or double quotes is an argument: it is never cut into a segment, never moves `CUR_DIR`, and never sets `PAREN_UNSURE` just for holding a `(` or `)`. Every construct that really runs code inside or around quotes stays fail-closed.

**Problem Statement:**
An owner running Supervisor and `/automate` runs across several worktrees of one repo needs the finalize-publish guard to read a separator, a parenthesis or a `cd` inside a quoted argument as text. Today the guard reads them as shell syntax.
Today `cmd_has_publish` cuts the command on `&&` `||` `;` `|` `&` `(` `)` backticks and newlines before it reads quotes (header: "The split runs BEFORE quotes are read"). So `git commit -m "x; cd /tmp"; git push` judges the real push at `/tmp` and allows it during a live run with no marker. This is the fail-open, issue #1049, re-checked at planning time on the base commit: rc 0. Separately, `mark_parens` sets `PAREN_UNSURE=1` for every quoted `(` / `)`, so `gh pr create --title "fix (PRs #324)" --body b` is denied whenever any run in the repo is live. This is the false positive, issue #1030: rc 2.
Success: every #1049 row in the requirement's evidence table returns 2, the #1030 parenthesised rows return what their parenthesis-free rows return, and every construct that runs code stays an unknown target.

**Recommended shape (the worker may choose another that meets every AC):** one character scanner replaces the `&&` pre-replace, `mark_parens` and the `for sep in …` loop. It tracks quote state the way the shell does: single quotes are literal, and inside double quotes `\` escapes only `$` `` ` `` `"` `\` and newline. Outside quotes it emits the segment cuts and the same OPEN / CLOSE lines as today. Inside quotes it keeps the text. A quoted newline becomes a NEW internal marker byte, which `tokenize` turns back into a newline. Two reasons: the read loop is `while IFS= read -r seg`, so a raw quoted newline would still cut, and a `bash -c` string needs its real newline back for the inner walk. Three cases are kept apart:
- **AC8's untrusted constructs** (double-quoted `$(` / `$((`, any backtick, an escaped `\(` / `\)`, `$'…'`, an unterminated quote, a literal marker byte, and a complex `${…}`): the scanner falls back to TODAY's quote-blind split AND sets `PAREN_UNSURE`. So `echo "$(git push)"` is still found as a publish, as today (rc 2 on the base commit), and its target is unknown.
  - A **complex `${…}`**, quoted or not, is a `${` whose body (up to its matching `}`, counting nested `${`) holds a quote, a backtick, or a character the split cuts on (`;` `&` `|` `(` `)` newline). A `${` with no matching `}` counts too. Inside `${…}` the shell reads nested quotes and separators as part of ONE word. Real bash prints `; cd /tmp; ` for `echo "${x:-"; cd /tmp; "}"` and stays in its directory (checked at planning time), but a scanner that only toggles on `"` reads that `;` as a cut. Both `echo "${x:-"; cd /tmp; "}"; git push` and `echo ${x:-a; cd /tmp; b}; git push` return rc 0 on the base commit (verified), so they are a #1049 fail-open by another quoting path.
  - A plain `${NAME}` / `${NAME:-main}` / `${#NAME}` stays trusted, so `--title "${T}"` gains no unknown target and no #1030-style false positive comes back.
- **A shell that reads its commands from stdin:** a `bash`/`sh`/`zsh`/`dash`/`ksh` segment with no `-c` string and no script operand (`… | sh`, `bash <<<"…"`). When any segment is one, the whole command is read again by today's quote-blind fallback, and its target is unknown. Quoted text fed to a shell is code, not text. `bash <<<"true; git push"` returns rc 2 on the base commit only because the old split cut inside the quotes, and `echo "x; git push" | sh` returns rc 0 on the base commit (both verified). One way to build it: `seg_is_publish`'s shell arm sets a flag when its option loop ends with no `-c` and no operand, and the top level re-runs the walk in fallback mode when the flag is set.
- **An unquoted `<<` here-doc operator (a `<<` NOT followed by a third `<`):** fall back to today's quote-blind split with today's `PAREN_UNSURE` rules (today's `mark_parens`), and add no unknown target of its own. Here-docs then read exactly as on the base commit (the requirement's non-goal). The fallback covers the whole command, so a command holding a here-doc keeps today's fail-open for a quoted separator plus `cd`. This is a documented known limit (AC13), not fixed here. A `<<<` here-string has no body and never triggers the fallback: its word is read quote-aware like any other word.
- **A word-initial unquoted `#` comment, and a backslash-escaped character outside quotes (`\'`, `\"`):** no fallback and no unknown target. The scanner follows the shell. It skips a comment to the end of its line and reads no quotes in it (the newline still cuts). It copies an escaped character as text and reads no quote from it.

## Acceptance Criteria

**Fail-open closed (#1049). Each fails on today's code:**
- [ ] AC1 — Given a live run with no marker, when the command is any fail-open row of the #1049 table (`;`, `|`, newline, `&`, `||` inside single or double quotes, followed by `cd /tmp`, then a real `; git push`), then the guard denies (exit 2), the same as the plain `git push` control.
- [ ] AC2 — Given the same live run, when the quoted text holds `&& cd /tmp` or `(cd /tmp)` before a real publish, then the guard denies, and the deny no longer depends on a missing directory or on PAREN_UNSURE (the target is the run's checkout).
- [ ] AC3 — Given any command, a `cd`, `pushd`, `popd` or `git -C` that appears only inside a quoted argument never changes the directory a later publish is judged at.

**False positive removed (#1030):**
- [ ] AC4 — Given another worktree of the repo holds a live run, when the session runs `gh pr create --title "fix (PRs #324)" --body b` (and the single-quoted form, and a `--body` holding parentheses), then the guard returns the same result as for the same command without the parentheses (allowed in the #1030 table's setting).
- [ ] AC5 — Given the session's own live run with a valid finalize-gate marker matching HEAD, when it publishes with a parenthesised `--title` / `--body` / `-m`, then it is allowed exactly as the parenthesis-free command is.

**Real syntax still splits (no regression):**
- [ ] AC6 — Unquoted `&&` `||` `;` `|` `&` newlines and `( … )` groups still cut segments; an unquoted `( cd x … )` still saves and restores `CUR_DIR`; the `&` of a redirection (`2>&1`, `>&2`, `&>f`) still does not cut.
- [ ] AC7 — Every existing case in `loomwright/scripts/test-guard-finalize-publish.sh` still passes, except cases that pinned the old cut-inside-quotes behaviour. Each such case changes in this PR with a comment naming the new rule (for example, `git commit -m "a && git push"` is no longer read as a publish). A committed evidence file, `docs/evidence/finalize-publish-quote-aware-split.md`, lists each changed case with its old rc, its new rc and the rule. The PR body links to it. Known at planning time: one leg becomes allowed, `own session, quoted paren in a foreign-worktree push -> denied (fail CLOSED, needs the marker)` (`(cd $FWT && git commit -m "fix(x): y"; git push)`, cwd = the run checkout), because the push now runs at the foreign worktree. Several existing mutation controls target code that the rewrite changes: at least `m-quoteblind`, `m-paren`, the `m-unsure` pair, the F4 `separators` control, `m-escparen`, `m-backtick` and `m-sentinel`. Each is re-pinned to the new code and still reports its mutant red. None is deleted and none is left `inconclusive`. The fallbacks (AC8's untrusted constructs, the `<<` operator) keep a copy of today's quote-blind split and `mark_parens`, so each re-pinned control states in its comment which path it targets: the new scanner or the fallback. Where an old rule now lives in both, the fallback copy keeps its existing control and the scanner's copy is covered by an AC12 control. A control re-pinned to the fallback never stands in for the scanner. Every control this PR re-pins or adds checks `[ -s "$MUTF" ] && bash -n "$MUTF"` before trusting its rc. A mutant broken by a deleted line exits 2 and would otherwise read as caught.

**Still fail-closed (target unknown, in scope of every live run):**
- [ ] AC8 — Each of these still makes the target unknown: a `$( … )` or `$(( … ))` inside double quotes, any backtick (quoted or not), a backslash-escaped `\(` / `\)` (quoted or not), an ANSI-C `$'…'` string, an unterminated quote, a literal byte of the walk's own internal markers (the new quoted-newline marker included), and a complex `${…}`, quoted or not (Task, recommended shape). Each has a deny leg in a live-run fixture. The `${…}` deny legs are `echo "${x:-"; cd /tmp; "}"; git push` and `echo ${x:-a; cd /tmp; b}; git push`, each with cwd = the run checkout; both return rc 0 on the base commit. Their allow counterpart is `gh pr create --title "${T:-fix}" --body b` in the #1030 setting (no run in the session's worktree, a live run in another worktree): rc 0, the same as `--title fix`. A shell that reads its commands from stdin also falls back and makes the target unknown. Its deny legs are `bash <<<"true; git push"` and `echo "x; git push" | sh`, cwd = the run checkout; the second returns rc 0 on the base commit.
- [ ] AC9 — Code inside quotes is still found as a publish: `echo "$(git push)"` and `` echo "`git push`" `` still deny, as they do on the base commit. An apostrophe or quote that the shell does not read as a quote never hides a later real publish. Three places are covered, and each denies in a live run with no marker:
  - inside an unquoted word-initial `#` comment: `git status # it's`, then a newline, then `git push` (rc 2 on the base commit, verified), and the same with a second apostrophe on a later line;
  - an escaped `\'` outside quotes: `echo it\'s; git push`;
  - inside a here-doc body: `cat <<EOF` / `it's` / `EOF` / `git push 'x'`.

  A `<<<` here-string is not a here-doc: `git commit -F - <<<"fix; cd /tmp"; git push` with cwd = the run checkout denies (rc 2). Its quoted word is text, so the push is judged at the run checkout. This leg fails on today's code: it returned rc 0 on the base commit (verified at planning time). Here-doc bodies keep today's reading (the requirement's non-goal). An unquoted `<<` operator (not `<<<`) falls back to the quote-blind split with today's `PAREN_UNSURE` rules and adds no unknown target. So a parenthesis-free here-doc command (`cat <<EOF >f` / `body` / `EOF` / `git push -u origin <its branch>`) is still allowed, exactly as on the base commit, when it runs from a worktree with no run of its own while another worktree holds a live run.
- [ ] AC10 — A `bash -c` / `sh -c` / `eval` string is still unwrapped and judged as a command, as today (depth ≤ 3). A quoted string handed to one of them is code, not text. Three commands each deny in a live run with no marker when the cwd is the run checkout: `bash -c 'x; git push'`, `bash -c "echo a<newline>git push"` (a quoted newline inside the string still separates its commands) and `eval "git commit -m 'a; b'; git push"`. The child shell's own `cd` still moves the directory for the commands after it inside the string. So `bash -c "cd /tmp<newline>git push"` with cwd = the run checkout is an ALLOW leg (rc 0): the push runs at `/tmp`, outside every run. The existing `bash -c 'git -C $FWT push'` -> allowed leg already relies on this. The ALLOW leg fails on today's code: it was rc 2 on the base commit (verified at planning time), because the outer split cut the string at its quoted newline and judged `git push"` at the run checkout. A test that expects this command to be denied is wrong (owner decision 2026-11-30).

**Tests and mutations:**
- [ ] AC11 — Each fail-open row, each #1030 row and each still-fail-closed construct above (AC1–AC5, AC8–AC10) has its own leg in `test-guard-finalize-publish.sh`.
- [ ] AC12 — Each new quote-aware rule has a mutation control in the suite's `mutant` style: (a) cutting on a quoted separator again, (b) letting a quoted `cd` move `CUR_DIR`, (c) setting PAREN_UNSURE for any quoted paren again, (d) not treating `$(` inside double quotes as unknown. Each mutant must turn its legs red, and the control reports `inconclusive` when its `sed` did not change the guard. Each mutant is also gated on `bash -n` (lesson fa32a308).

**Docs:**
- [ ] AC13 — `loomwright/docs/HOOKS.md`'s finalize-publish guard row changes in the same change, on four points:
  - It says the split and the parenthesis stack are quote-aware. The **Allow:** clause's `segments cut on` text says the cuts happen only outside quotes. The **Where:** clause's `a quoted or backslash-escaped` `(` / `)` text drops "quoted": a quoted plain paren no longer makes the target unknown.
  - It says which constructs still make the target unknown (AC8's list, the complex `${…}` and the stdin-reading shell included).
  - It drops the known-limit sentence that begins `splitting inside quotes is deny-leaning`.
  - It adds a new known limit: a command string handed to a program other than `bash`/`sh`/`zsh`/`dash`/`ksh -c` or `eval` (`watch`, `su -c`, `script -c`, `flock -c`, `ssh`) is read as text. That is already true today for such a string with no separator in it. A shell reached on stdin (`… | sh`, `bash <<<"…"`) is NOT in this limit: it falls back (AC8).
  - It adds a second new known limit: a command holding an unquoted `<<` here-doc keeps today's quote-blind reading as a whole. A separator plus `cd` in its body, or in a quoted argument anywhere in that command, can still move the judged directory (the here-doc non-goal of this change). A `<<<` here-string is not affected.

  The guard's own comments say the same in the same change: the header over `cmd_has_publish` / `mark_parens` (or their replacement), and the scope header's line `Only UNQUOTED parens drive that; a quoted` … `makes the target unknown`. So do two more comments that state the old rule: `tokenize`'s header (`segments are cut before quotes are read — see split below`) and the test file's comment above `QUOTED_PAREN_CASES` (`is split before quotes are read — deny-leaning, see the header`).

**Validation and release:**
- [ ] AC14 — Given the change, when the requirement's two evidence tables are re-run against the changed guard (the requirement's Validation 2), then every #1049 row returns 2, the #1030 parenthesised rows return what their parenthesis-free rows return, and the control rows are unchanged. The re-run's commands and rc values are written to the committed evidence file `docs/evidence/finalize-publish-quote-aware-split.md`, and the PR body links to it.
- [ ] AC15 — `bash loomwright/scripts/test-guard-finalize-publish.sh` and `bash loomwright/scripts/test-guard-onfailure.sh` pass. `bash scripts/ci-local.sh --affected` passes locally, including `loomwright/scripts/test-citation-drift.sh` and `scripts/check-doc-currency.sh` for the HOOKS.md edit. GitHub's required `ci` check passes on the PR.
- [ ] AC16 — `bash scripts/check-version-bump.sh` passes with the branch carrying the unfolded `patch` fragment `changelog.d/finalize-publish-quote-aware-split.md`. The worker does NOT run `bash scripts/bump-version.sh` and does not edit `CHANGELOG.md`, `plugin.json`, `marketplace.json` or `capabilities.json`: an unfolded fragment merged without a bump is legal (`changelog.d/README.md`).
- [ ] AC17 — The evidence file `docs/evidence/finalize-publish-quote-aware-split.md` has a section `## How fail-closed is kept`. It says that an unbalanced or untrusted quote resolves to an unknown target, that the allow paths now open only for quoted plain text, and that every construct that runs code stays unknown. Each claim names the AC8–AC10 leg or the AC12 mutation control that backs it.

**PR body (FINALIZE, owner decision 2026-11-30):** one PR closes both issues. Its body carries `Closes #1030` and `Closes #1049`, and links the evidence file above for the fail-closed explanation and the changed-case list.

## Owner-mandated deferred issues (Plan Review attempt 3/3, LP-SAVE-NOTE 2026-11-30)

> Added at save time on the owner's instruction, AFTER the Plan Review PASS (attempt 3/3). No review attempt was left, so this section has NOT been plan-reviewed. These are MANDATORY worker tasks with the same weight as the Acceptance Criteria. The owner's note, verbatim: "Phase 4.5 treats any missing as FAIL."

- [ ] D1 — (Plan Review MEDIUM: the stdin-shell definition misses shells that read stdin with an operand.) Owner: "stdin-shell fallback must cover bash -s <args>, bash /dev/stdin, sh -s, source /dev/stdin, . /dev/stdin — deny legs incl. echo "x; git push" | bash -s a, each with a mutation that turns it red."
- [ ] D2 — (Plan Review MEDIUM: row (b) cannot turn a quoted-`popd` leg red with cwd = the run checkout, because an unknown target is in scope.) Owner: "mutation pinning the quoted popd leg." Reviewer's suggested shape: leg `git commit -m "x; popd"; git push` with cwd = a plain dir outside every run's scope (rc 0); under mutation (b) applied to `popd`, the quoted popd makes the target unknown and the leg must return rc 2.
- [ ] D3 — (Plan Review MEDIUM: `echo "x; git push" | xargs -I{} sh -c {}` was rc 2 at base only through the old split and becomes rc 0.) Owner: "name xargs … sh -c {} as a known limit in HOOKS.md, or deny it if cheap."
- [ ] D4 — (Plan Review LOW: `git -C` never moves `CUR_DIR` even unquoted, so row (b)'s quoted `git -C /tmp` cell is unclear.) Owner: "make row (b)'s git -C mutation explicit." Reviewer's suggested shape: pin the quoted `x; git -C /tmp push` text with mutation (a) (a quoted publish must stay text), or name the exact mutation the control applies.

## Scope widening
- docs/evidence/finalize-publish-quote-aware-split.md
- accepted: LP-SCOPE 2026-11-30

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

**How the brief honors them:** no count is added to any doc or comment. The HOOKS.md row and the test header name constructs, never "N cases". HOOKS.md's guard row restates the guard's unknown-target construct list, so it changes in this same change as the guard's header comments (AC13).

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| guard | `loomwright/scripts/guard-finalize-publish.sh` (1187 — the scanner replaces `mark_parens` and the `for sep in` split inside `cmd_has_publish`, the guard's single command-reading authority. A sourced module would be a new runtime file that the fail-closed `onFailure: block` leaf must load, and a path outside the requirement's Touches) | — | HIGH |
| tests | `loomwright/scripts/test-guard-finalize-publish.sh` (993 — the guard's single self-test home; the new legs and controls reuse its `mutant`, `run_guard_json`, `payload_full`, `new_repo` and `expect` helpers, and a split part would be outside Touches) | — | HIGH |
| docs | `loomwright/docs/HOOKS.md` (128) | `docs/evidence/finalize-publish-quote-aware-split.md` | HIGH |
| release | — | `changelog.d/finalize-publish-quote-aware-split.md` | HIGH |

> **Validator-owned surfaces:** `scripts/check-doc-currency.sh` and `loomwright/scripts/test-citation-drift.sh` scan `loomwright/docs/HOOKS.md`. Any code citation added to HOOKS.md prose uses a descriptive anchor or a pinned `file:N [pins: …]` form, never a bare line number.

**Module layout:** the change adds one new responsibility, "quote-aware command scanning". It lives in the guard and replaces `mark_parens` in place (reason in the row above). No helper is copied. `guard-test-integrity.sh`'s quote-aware `split_simple_commands` was studied and not reused. It emits NUL-separated simple commands with pipe flags and here-doc skipping, it has no OPEN / CLOSE stack and no redirect-`&` handling, and the requirement leaves its behaviour unchanged.

## Touched-file invariants

> Grounded at base `eed9dfc0b4e52940ea6605467729277a5de70f1c`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/guard-finalize-publish.sh`**
  - **Keep bash 3.2 compatibility:** replacements stay plain variable expansions; see the comment `bash 3.2 keeps literal quotes in a quoted replacement`.
  - **Keep the exit contract:** the allow path exits exactly 0 (`allow() { exit 0; }`) and every deny is `deny "…"` (exit 2), because the hooks.json leaf carries `"onFailure": "block"` and NO `|| true`.
  - **Keep the unknown target:** it is `UNK='?'` and stays in scope (fail CLOSED). The line `[ "$PAREN_UNSURE" = 1 ] && PUB_DIRS[${#PUB_DIRS[@]}]="$UNK"` stays.
  - **Extend the sentinel check** `case "$s" in *"$AMP"*|*"$OPEN"*|*"$CLOSE"*|*"$STK_SEP"*) PAREN_UNSURE=1 ;; esac` with the new marker byte (see `## Closed enumerations touched`).
  - **Redirect behaviour, stated as behaviour rather than as lines to keep:** the `&` of `>&` `<&` `&>` never cuts, and AMP never cuts. The whole swap line at the `s="${s//">&"/$GT$AMP}"` anchor (it also holds the `<&` and `&>` swaps) stays as a pre-pass before the scanner, because the F4 `redirect-aware split` control's `sed` targets it.
  - **The `&&` pre-replace** (`s="${s//"&&"/$NL}"`) is replaced by the scanner. An unquoted `x&&>f` then reaches the scanner as `x&` + AMP + `>f` and reads as `x & &>f`. For the guard that tokenizes exactly like `x && >f`: the lone `&` cuts and `&>f` is dropped as a redirect, so neither reading can find or hide a publish. No new leg is added for it. Redirect behaviour stays pinned by the existing `REDIRECT_DENY_CASES` / `REDIRECT_ALLOW_CASES` and the F4 `redirect-aware split` and `redirect tokens` controls, which must still report red.
  - **Reuse** `tokenize` (already quote-aware per segment), `resolve_dir`, and `seg_is_publish`'s `bash|sh|zsh|dash|ksh)` and `eval)` unwraps at depth `-lt 3`.
  - **Fired by:** the hooks.json `PreToolUse` matcher `Bash`.
  - **Pinned by:** `test-guard-finalize-publish.sh` (`QUOTED_PAREN_CASES`, `EVASION_CASES`, `ALLOW_CASES`, `REDIRECT_DENY_CASES`, `UNKNOWN_CASES` and the `mutant` controls) and `test-guard-onfailure.sh` (`for g in guard-test-integrity.sh guard-finalize-publish.sh`).
- **`loomwright/scripts/test-guard-finalize-publish.sh`** — keep:
  - `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"` first, then `set -uo pipefail`;
  - the `HARNESS RULE: never pipe a producer into the guard` (payloads go in via a here-string, `<<<"$p"`);
  - every fixture under `mktemp -d "$TMP/…"`;
  - mutants built with `mutant() { MUTF="$TMP/$1.sh"; …` and judged `inconclusive` when `MUTOK` is 0;
  - the closing `RESULT: $pass passed, $fail failed` line and its exit status;
  - no literal case count in comments (house rule).
- **`loomwright/docs/HOOKS.md`** — keep the row heading text `PreToolUse (Bash) finalize-publish guard — automate-followups/33` (other docs link to it), its `**Known limits (not detected):**` lead, and one table row per hook (the row stays one line).

## Closed enumerations touched

> Sibling grep at base `eed9dfc0b4e52940ea6605467729277a5de70f1c`: `grep -rnF 'STK_SEP' --exclude=CHANGELOG.md --exclude-dir=.git --exclude-dir=.supervisor .` returns 5 hits, all in `loomwright/scripts/guard-finalize-publish.sh`:
> - the definition `OPEN=$'\003'; CLOSE=$'\004'; STK_SEP=$'\002'`;
> - the marker-byte comment `# the walk's own marker bytes (AMP, OPEN, CLOSE, STK_SEP) must never come from the command itself`;
> - the sentinel check;
> - the two stack lines in `cmd_has_publish`, which use only `STK_SEP` and need no change.
>
> The AMP sibling adds `AMP=$'\001'` and the `tokenize` decode branch (`elif [ "$c" = "$AMP" ]; then w="$w&"`).

- **New internal marker byte for a quoted newline** (sibling: `AMP` / `STK_SEP`). Its value is a control byte the walk does not already use: `\001`–`\004` are taken, so for example `$'\005'`. It must be named in:
  - `loomwright/scripts/guard-finalize-publish.sh`, the definition site beside `OPEN=$'\003'; CLOSE=$'\004'; STK_SEP=$'\002'`: extend.
  - `loomwright/scripts/guard-finalize-publish.sh`, the marker-byte comment `(AMP, OPEN, CLOSE, STK_SEP)`: extend with the new marker's name.
  - `loomwright/scripts/guard-finalize-publish.sh`, the two stack lines (`stk="$CUR_DIR$STK_SEP$stk"`): no change (they handle only the stack separator).
  - `loomwright/scripts/guard-finalize-publish.sh`, the sentinel check `case "$s" in *"$AMP"*|*"$OPEN"*|*"$CLOSE"*|*"$STK_SEP"*) PAREN_UNSURE=1 ;; esac`: extend, so a literal byte in the command makes the target unknown.
  - `loomwright/scripts/guard-finalize-publish.sh`, the `tokenize` quoted branch (`elif [ "$c" = "$AMP" ]; then w="$w&"`): extend with a branch that decodes the new byte back to a newline.
  - `loomwright/scripts/test-guard-finalize-publish.sh`, the forged-marker leg (`FORGE=` fixture, `forged OPEN/CLOSE bytes around a real cd -> denied`): extend with a leg that carries the new byte literally (AC8).
  - `loomwright/docs/HOOKS.md`, the guard row's phrase `a literal byte of the walk's own internal markers`: no change (it already covers every marker byte without listing them).

## Pin mutations

**Leg-shape rule for every row below:** a mutant that misreads quotes must not leave an odd number of quotes open, because the AC8 unterminated-quote fallback would then catch it and the leg would stay green. So each Pin cell names a leg where the mutant's reading is balanced and the misread quoted region swallows every real publish. Every leg that expects rc 0 under its mutant runs with a cwd that is a plain directory outside every run's scope (like `$PLAIN_Q` / `$MPLAIN`), unless the row says otherwise. The project dir is the live run's checkout, and that run has no marker.

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-guard-finalize-publish.sh` — AC1 deny legs, cwd = the run checkout (`git commit -m "x; cd /tmp"; git push` and the `\|`, newline, `&`, `\|\|` forms, single- and double-quoted); and the AC10 ALLOW leg `bash -c "cd /tmp<newline>git push"`, cwd = the run checkout | (a) make the new scanner cut on a separator inside quotes again (each AC1 leg's push is then judged at `/tmp` and must return rc 0; the AC10 allow leg's string is cut at its quoted newline, so `git push"` is judged at the run checkout and must return rc 2) |
| `test-guard-finalize-publish.sh` — AC2/AC3 deny legs, cwd = the run checkout (quoted `&& cd /tmp`, quoted `(cd /tmp)`, quoted `pushd /tmp` / `git -C /tmp`) | (b) let a `cd` / `pushd` / `git -C` inside a quoted argument move `CUR_DIR` (the legs must return rc 0) |
| `test-guard-finalize-publish.sh` — AC4 allow legs (`--title "fix (PRs #324)"`, the single-quoted form, a parenthesised `--body`; no marker, run from a worktree with no run of its own) and the CHANGED leg `own session, quoted paren in a foreign-worktree push` (`(cd $FWT && git commit -m "fix(x): y"; git push)`, now rc 0) | (c) set `PAREN_UNSURE=1` for any quoted `(` / `)` again (every one of these legs must return rc 2) |
| `test-guard-finalize-publish.sh` — AC8 deny leg `echo "$(cd <plain>)"; git push`, cwd = a plain dir outside every run's scope | (d) drop the double-quoted `$(` from the untrusted-construct test, so the region reads as text and adds no unknown target (the push is judged at the plain cwd and must return rc 0) |
| `test-guard-finalize-publish.sh` — AC9 deny legs `echo "$(git push)"` / `` echo "`git push`" `` | drop the quote-blind fallback for an untrusted construct, keeping quoted text as text (no publish is found; the legs must return rc 0) |
| `test-guard-finalize-publish.sh` — AC9 deny leg `git status # it's` / `git push` / `echo don't` (two apostrophes, one per side of the push) | read quotes inside an unquoted `#` comment (the comment's `'` pairs with `don't` and swallows the push; the leg must return rc 0) |
| `test-guard-finalize-publish.sh` — AC9 deny leg `echo it\'s; git push; echo don't` | read a backslash-escaped `\'` outside quotes as opening a quote (it pairs with `don't` and swallows the push; the leg must return rc 0) |
| `test-guard-finalize-publish.sh` — AC9 deny leg `cat <<EOF` / `it's` / `EOF` / `git push` / `echo don't` | drop the `<<` fallback (the body's `'` pairs with `don't` and swallows the push; the leg must return rc 0) |
| `test-guard-finalize-publish.sh` — AC9 deny leg, here-string `git commit -F - <<<"fix; cd /tmp"; git push`, cwd = the run checkout | make a `<<<` here-string also trigger the `<<` fallback (the quote-blind split reads `cd /tmp` as real and judges the push at `/tmp`; the leg must return rc 0) |
| `test-guard-finalize-publish.sh` — AC9 allow leg, a parenthesis-free here-doc (`cat <<EOF >f` / `body` / `EOF` / `git push -u origin <its branch>`) from a worktree with no run of its own while another worktree holds a live run | make the `<<` fallback also add an unknown target (the allow leg must return rc 2) |
| `test-guard-finalize-publish.sh` — AC8 deny leg unterminated quote `git commit -m "x; cd /tmp; git push`, cwd = the run checkout | treat an unterminated quote as closed at the end of the command, with no fallback (the push is swallowed; the leg must return rc 0) |
| `test-guard-finalize-publish.sh` — AC8 deny leg ANSI-C `echo $'a\'b'; git push; echo c'd` (read with `$'` as a plain `'`, it has four apostrophes and the second pair swallows the push) | read `$'` as a plain single quote, with no fallback (the leg must return rc 0) |
| `test-guard-finalize-publish.sh` — AC8 deny leg with the new quoted-newline marker byte written literally in the command, exactly `eval "echo x<marker byte>cd /tmp"; git push`, cwd = the run checkout (built with `printf`, as the `FORGE=` fixture is). `tokenize` decodes the byte into a newline, so the eval walk reads a false `cd /tmp`. Real bash runs `echo` with the byte in its argument and never changes directory | remove the new marker byte from the sentinel check (the eval walk moves `CUR_DIR` to `/tmp` and the push is judged there; the leg must return rc 0) |
| `test-guard-finalize-publish.sh` — AC8 deny legs `echo "${x:-"; cd /tmp; "}"; git push` and `echo ${x:-a; cd /tmp; b}; git push`, cwd = the run checkout | drop the complex-`${…}` check from the untrusted-construct test (the `;` inside the braces cuts, `cd /tmp` reads as real and the push is judged at `/tmp`; both legs must return rc 0) |
| `test-guard-finalize-publish.sh` — AC8 allow leg `gh pr create --title "${T:-fix}" --body b` in the #1030 setting | make every `${` untrusted (an unknown target in scope of the other worktree's live run; the leg must return rc 2) |
| `test-guard-finalize-publish.sh` — AC8 deny legs `bash <<<"true; git push"` and `echo "x; git push" \| sh`, cwd = the run checkout | drop the stdin-reading-shell fallback (the quoted text stays text, no publish is found, and both legs must return rc 0) |
| `test-guard-finalize-publish.sh` — AC5 allow legs (own live run, a valid finalize-gate marker matching HEAD, parenthesised `--title` / `--body` / `-m`). These are no-regression legs: no quote-handling mutant can deny a publish that a valid marker allows | make the marker's HEAD comparison fail for every marker (in the HEAD loop, compare `cur_head` against an empty value instead of `$m_head`); each leg must return rc 2. This proves the leg reaches the marker-allow path, so it is allowed because the publish WAS found and the marker matched, never because the publish went undetected |
| `test-guard-finalize-publish.sh` — AC10 deny leg `bash -c "echo a<newline>git push"`, cwd = the run checkout | make `tokenize` stop decoding the quoted-newline marker back to a newline (the inner walk sees one `echo` segment and no push; the leg must return rc 0) |
| `test-guard-finalize-publish.sh` — AC10 deny leg `eval "git commit -m 'a; b'; git push"` | disable the `eval)` unwrap in `seg_is_publish` (the leg must return rc 0; no existing control mutates that arm) |
| `test-guard-finalize-publish.sh` — AC10 deny leg `bash -c 'x; git push'` | disable the `bash\|sh\|zsh\|dash\|ksh)` unwrap (the leg must return rc 0; after the change only the unwrap finds this push, so the existing F4 `shell -c unwrap` control gains this leg) |

Each row is one named mutation control in the test file, built with `mutant` and gated on `MUTOK=1`, `[ -s "$MUTF" ]` and `bash -n "$MUTF"`. Before writing a control, the worker confirms that its leg returns the stated rc under the mutant. That way a fallback that catches the leg is found then, not at Phase 4.5. The code each mutation targets is new, so the Mutation cells describe it rather than quote it. They are not machine-applicable, so the Phase 4.5 reviewer applies each one. Any further changed case the worker records in the evidence file (AC7) gets a row of its own in the PR's test file.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Quote-aware segment split and paren stack in the finalize-publish guard, with deny/allow legs, mutation controls, HOOKS.md row and evidence | all | 3 modify, 2 create | `skills/quality-checklist/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/guard-finalize-publish.sh"}
  - {kind: "file", path: "loomwright/scripts/test-guard-finalize-publish.sh"}
  - {kind: "file", path: "loomwright/docs/HOOKS.md"}
  - {kind: "file", path: "docs/evidence/finalize-publish-quote-aware-split.md"}
  - {kind: "symbol", path: "docs/evidence/finalize-publish-quote-aware-split.md", name: "How fail-closed is kept"}
  - {kind: "file", path: "changelog.d/finalize-publish-quote-aware-split.md"}
requires: []
lanes:
  - "loomwright/scripts/guard-finalize-publish.sh"
  - "loomwright/scripts/test-guard-finalize-publish.sh"
  - "loomwright/docs/HOOKS.md"
  - "docs/evidence/finalize-publish-quote-aware-split.md"
  - "changelog.d/finalize-publish-quote-aware-split.md"
external_requires: []
```

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/quality-checklist/SKILL.md` (pre/post-task gates); the test file's own harness, not `skills/unit-testing/SKILL.md` (Jest/Vitest) |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| A quote-aware split widens what the guard reads as "not a command"; a mistake fails OPEN on a fail-CLOSED gate | HIGH | Untrusted constructs fall back to today's quote-blind split plus an unknown target (Task, recommended shape). Each new rule has a mutation control (AC12, Pin mutations), and each still-unknown construct has a deny leg (AC8–AC10) |
| A quote the shell does not read as a quote (`#` comment, `\'`, here-doc body) opens a scanner quote that swallows a later real `git push`. The old newline split could not fail open this way | HIGH | AC9 legs plus their mutation rows; here-docs fall back to today's reading |
| A quoted newline kept raw is still cut by `while IFS= read -r seg`, and one replaced by a space hides the second command of a `bash -c "a<newline>git push"` string | HIGH | A dedicated marker byte that `tokenize` decodes, added to the sentinel check (AC8, AC10, two mutation rows) |
| A nested quote or separator inside `${…}` (quoted or not) misleads a scanner that only toggles on quotes, and fails OPEN by another quoting path (found in Plan Review attempt 2; rc 0 on the base commit) | HIGH | A complex `${…}` is an untrusted construct (Task, AC8), with two deny legs, a plain-`${T}` allow leg, and a mutation row each way |
| Quoted text fed to a shell on stdin (`bash <<<"…"`, `… \| sh`) is code; reading it as text would turn an accidental deny into an allow | MEDIUM | A stdin-reading shell falls back to the quote-blind reading with an unknown target (Task, AC8), with deny legs and a mutation row |
| A command holding a here-doc keeps today's quote-blind reading, so the #1049 fail-open survives there (here-doc non-goal) | MEDIUM | Documented as a known limit in HOOKS.md (AC13). A `<<<` here-string is excluded from the fallback and pinned by its own deny leg and mutation row |
| `echo "$(git push)"` is denied today only because the split cuts inside the quotes; treating the quoted region as text would allow it | HIGH | AC9 leg and its fallback mutation row |
| The AC10 ALLOW leg (`bash -c "cd /tmp<newline>git push"`) flips a base-commit rc 2 to rc 0; the previous Launch Pad attempt got this wrong | MEDIUM | Owner decision 2026-11-30 stated in AC10; pinned by mutation row (a), which must turn the allow leg red (rc 2) |
| Existing legs and mutants pin the old cut-inside-quotes code, and a bulk rewrite could hide a real regression | MEDIUM | AC7: change one case at a time with a comment, list every changed case in the evidence file, and keep every re-pinned mutant red |
| A command string handed to `watch` / `su -c` / `script -c` / `flock -c` holding a separator was denied by accident and is now allowed | MEDIUM | Documented as a known limit (AC13). Today the same string without a separator is already allowed, so this is not a new class of miss |
| Feasibility (Phase 2.5): the evidence file is outside the requirement's Touches | MEDIUM | Asked once at Phase 6 (`LP-SCOPE`); recorded under `## Scope widening` when accepted |
| bash 3.2 O(n²) string ops on long commands in a per-character scanner | LOW | A single pass with `${s:$i:1}`, as `mark_parens` and `tokenize` do today; no `${var//…}` inside the loop (project memory: macOS bash 3.2) |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-30-finalize-publish-guard-quote-aware-split.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-11-30T05:26:21Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1050
- **Branch:** feature/finalize-publish-guard-quote-aware-split
- **Files changed:** 5
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** guard-finalize-publish.sh (fail-closed) rewritten with a quote-aware scanner; #1049 fail-open and #1030 false positive fixed; D1–D4 implemented. All three Phase 4.5 reviews returned FAIL, each on a new fail-open of one class: quoted text the shell later executes. Fixes 65676d0 and 778241d were re-reviewed and held. The final fix, b15606a (quoted text holding $( <( >( or () { falls back), was not re-reviewed. Suite 497/0 on bash 5 and /bin/bash 3.2; onfailure 20/0; ground truth 2/2. Human adversarial review of b15606a is needed before merge.

## Not verified
- **installed PreToolUse[Bash] hook runtime** — the suite runs the script directly; no live hook was fired against the installed plugin copy (subtask 1)
- **GitHub required ci check** — still pending at completion (subtask 1)
