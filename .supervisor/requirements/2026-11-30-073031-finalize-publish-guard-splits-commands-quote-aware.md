# The finalize-publish guard splits commands quote-aware, so quoted text never moves or blurs the publish target

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1050

**Story: The finalize-publish guard splits commands quote-aware, so quoted text never moves or blurs the publish target** (type: story)

**As an** owner running Supervisor and `/automate` runs across several worktrees of one repo,
**I want** `guard-finalize-publish.sh` to treat a separator, a parenthesis or a `cd` inside a quoted argument as text, never as shell syntax,
**so that** a commit message holding `; cd /tmp` can no longer let a later push skip FINALIZE point 5 (a fail-open hole), and a PR title holding `(PRs #324)` is no longer denied as an unknown target (a false positive).

Sources, fixed together on owner decision (same root cause):
- GitHub issue https://github.com/vikashruhilgit/loomwright/issues/1049: fails **open**, the more important of the two.
- GitHub issue https://github.com/vikashruhilgit/loomwright/issues/1030: a false positive (studio-dev, `/automate` run, 2026-11-29, Loomwright 18.1.2).

## Problem

`cmd_has_publish` in `loomwright/scripts/guard-finalize-publish.sh` cuts the command into segments on `&&` `||` `;` `|` `&` `(` `)` backticks and newlines **before it reads quotes** (its header comment: "The split runs BEFORE quotes are read … It also cuts inside quotes"). Each segment is then walked, and a `cd` / `pushd` / `git -C` segment moves `CUR_DIR`, the directory that later publishes are judged at.

1. **Fail-open (#1049).** A quoted separator followed by `cd <elsewhere>` becomes a real `cd` segment. A later real `git push` is then judged at `<elsewhere>`. When that is not the run's checkout, the guard allows it during a live run with no finalize-gate marker.
2. **False positive (#1030).** `mark_parens` sets `PAREN_UNSURE=1` for every `(` or `)` inside quotes, because the later split still cuts on it and a quoted `(cd x)` would otherwise read as a real `cd`. `PAREN_UNSURE` adds an unknown target, and an unknown target is in scope of every live run in the repo. So `gh pr create --title "fix (PRs #324)"` is denied whenever any run in the repo is live, while the same title without parentheses is allowed.

## Evidence — reproduced 2026-11-30 on eed9dfc (origin/main)

**#1049:** scratch repo `R` (`git init`, branch `feat`), `R/.supervisor/state.md` = `## Session` with `session_id: sid-live`, `branch: feat`, `status: running`, no marker. The guard is run directly with a PreToolUse[Bash] payload: `cwd` = `R`, `CLAUDE_PROJECT_DIR=R`, `session_id: sid-live`.

| command | rc on main |
|---|---|
| `git push` (control) | 2 — denied |
| `git commit -m "x; cd /tmp"; git push` | **0 — allowed** |
| `git commit -m 'x \| cd /tmp'; git push` | **0 — allowed** |
| `git commit -m "x<newline>cd /tmp"; git push` | **0 — allowed** |
| `git commit -m "x & cd /tmp"; git push` | **0 — allowed** |
| `git commit -m "x \|\| cd /tmp"; git push` | **0 — allowed** |
| `git commit -m "x && cd /tmp" && git push` | 2 — denied (only because `cd /tmp"` names a missing dir) |
| `git commit -m "x (cd /tmp) y"; git push` | 2 — denied (only because a quoted paren sets PAREN_UNSURE) |

**#1030:** run from linked worktree `guppy` (no run of its own) while the sibling worktree `dolphin` held a `running` state.md:

| command | rc on main |
|---|---|
| `gh pr create --title 'fix (PRs #324, 325)' --body b` | 2 — denied (`no finalize-gate marker … at run root …/dolphin`) |
| `gh pr create --title "fix (PRs #324)" --body b` | 2 — denied |
| `gh pr create --title 'fix PRs #324, 325' --body b` | 0 — allowed |

## Goal

One quote-aware reading of the command decides both the segment split and the parenthesis stack. Text inside single or double quotes is an argument: it is never cut into a segment, never moves `CUR_DIR`, and never sets PAREN_UNSURE just for holding a `(` or `)`. Every construct that really runs code inside or around quotes stays fail-closed.

## Acceptance criteria

**Fail-open closed (#1049). Each fails on today's code:**
- [ ] Given a live run with no marker, when the command is any fail-open row of the #1049 table (`;`, `|`, newline, `&`, `||` inside single or double quotes, followed by `cd /tmp`, then a real `; git push`), then the guard denies (exit 2), the same as the plain `git push` control.
- [ ] Given the same live run, when the quoted text holds `&& cd /tmp` or `(cd /tmp)` before a real publish, then the guard denies, and the deny no longer depends on a missing directory or on PAREN_UNSURE (the target is the run's checkout).
- [ ] Given any command, a `cd`, `pushd`, `popd` or `git -C` that appears only inside a quoted argument never changes the directory a later publish is judged at.

**False positive removed (#1030):**
- [ ] Given another worktree of the repo holds a live run, when the session runs `gh pr create --title "fix (PRs #324)" --body b` (and the single-quoted form, and a `--body` holding parentheses), then the guard returns the same result as for the same command without the parentheses (allowed in the #1030 table's setting).
- [ ] Given the session's own live run with a valid finalize-gate marker matching HEAD, when it publishes with a parenthesised `--title` / `--body` / `-m`, then it is allowed exactly as the parenthesis-free command is.

**Real syntax still splits (no regression):**
- [ ] Unquoted `&&` `||` `;` `|` `&` newlines and `( … )` groups still cut segments; an unquoted `( cd x … )` still saves and restores `CUR_DIR`; the `&` of a redirection (`2>&1`, `>&2`, `&>f`) still does not cut.
- [ ] Every existing case in `loomwright/scripts/test-guard-finalize-publish.sh` still passes, except cases that pinned the old cut-inside-quotes behaviour. Each such case changes in this PR with a comment naming the new rule: for example `git commit -m "a && git push"` is no longer read as a publish. The PR body lists each changed case.

**Still fail-closed (target unknown, in scope of every live run):**
- [ ] A `$( … )` or `$(( … ))` inside double quotes, any backtick (quoted or not), a backslash-escaped `\(` / `\)` (quoted or not), an ANSI-C `$'…'` string, an unterminated quote, and a literal byte of the walk's own internal markers each still make the target unknown. Each has a deny leg in a live-run fixture.
- [ ] A `bash -c` / `sh -c` / `eval` string is still unwrapped and judged as a command, as today (depth ≤ 3). A quoted string handed to one of them is code, not text: `bash -c 'x; git push'` and `bash -c "echo a<newline>git push"` (a quoted newline inside the string still separates its commands) each deny in a live run with no marker when the cwd is the run checkout.
- [ ] Inside an unwrapped `bash -c` / `sh -c` / `eval` string, the child shell's own `cd` still moves the directory for the commands after it in that string. So `bash -c "cd /tmp<newline>git push"` is **allowed** (rc 0): that push really runs in `/tmp`, outside every run, as the existing `bash -c 'git -C $FWT push'` → allowed leg already relies on. A test that expects it to be denied is wrong.

**Tests and mutations:**
- [ ] Each fail-open row, each #1030 row and each still-fail-closed construct above has its own leg in `test-guard-finalize-publish.sh`.
- [ ] Each new quote-aware rule has a mutation control in the suite's `mutant` style: (a) cutting on a quoted separator again, (b) letting a quoted `cd` move `CUR_DIR`, (c) setting PAREN_UNSURE for any quoted paren again, (d) not treating `$(` inside double quotes as unknown. Each mutant must turn its legs red, and the control reports `inconclusive` when its `sed` did not change the guard.

**Docs:**
- [ ] `loomwright/docs/HOOKS.md`'s finalize-publish guard row, in the same change, says the split and the parenthesis stack are quote-aware, which constructs still make the target unknown, and drops the "splitting inside quotes is deny-leaning" known-limit sentence. The guard's own header comments over `cmd_has_publish` / `mark_parens` say the same.

## Non-goals

- Here-doc bodies. A publish command quoted in a here-doc body handed to `gh issue create` is still denied, a known conservative false deny seen while filing #1048. Not changed here.
- Variables, aliases, functions, script files and the other known limits in the HOOKS.md row: unchanged.
- The stale `status: running` state.md across worktrees (#1048): separate issue.
- `guard-test-integrity.sh`. Its own quote-aware `split_simple_commands` may be studied or reused, but its behaviour is not changed.
- Any change to the marker lifecycle, run-root resolution, permission-file check or run-spawn gate.

## Owner decisions

- 2026-11-30 (owner via coordinator): fix #1030 and #1049 in ONE requirement, because they share a root cause (the quote-blind split in `cmd_has_publish`), with the fail-open one the more important. ACs from the owner: the split is quote-aware for `;`, `|`, `&&`, `(` and `)`; a quoted `cd` never moves the judged directory; both fail-open forms are denied; the #1030 parenthesised title is allowed; real unquoted groups and separators still split; tests plus mutations for each.
- 2026-11-30 (owner via coordinator): one PR closes both #1030 and #1049 (`Closes #1030`, `Closes #1049` in its body), and the PR body explains how fail-closed is kept.
- 2026-11-30 (owner via coordinator, after run `automate-2026-11-30-073244`'s Launch Pad failed Plan Review 3/3 on a leg that expected `bash -c "cd /tmp<newline>git push"` to deny): that command must be ALLOWED, because the push really runs in `/tmp`. The criterion is now stated explicitly. Design notes from that unsaved draft: `1030-1049-brief-draft.md` in the lw-dev bot's reports folder (advisory only; this file is the authority).
- Applying the quote-aware rule to the other separators the split cuts on (`||`, `&`, newline) follows from the owner's "quote-aware split", since each of them fails open in the repro.

## Validation (must pass before merge)

1. **Static — guard suite:** `bash loomwright/scripts/test-guard-finalize-publish.sh` passes with the new deny, allow and still-unknown legs, and each mutation control (a)–(d) reports its mutant red.
2. **Static — the repro:** both evidence tables are re-run against the changed guard. Every #1049 row returns 2, the #1030 parenthesised rows return what their parenthesis-free rows return, and the control rows are unchanged.
3. **Static — CI:** `bash scripts/ci-local.sh --affected` passes locally, and GitHub's required `ci` check passes (doc currency, citation drift, token budgets, version-bump fold).

## Priority: MVP

**Rationale:** a fail-closed publish gate that one ordinary commit message can step around is not a gate. The false positive keeps denying normal PR titles in multi-worktree runs.

### Assumptions
- Defect evidence: reproduced — the guard was run directly with synthetic payloads on eed9dfc (both tables above; #1049 in a scratch repo with a live state.md, #1030 from a linked worktree while a sibling held a live state.md).
- `guard-finalize-publish.sh` and its suite are not on the test-integrity guard's protected-basename list, so a worker in an armed session can edit them. If a guard denies an edit anyway, the worker stops and reports, never opts out.
- The quote-aware reading must follow the shell's quoting rules: single quotes are literal, and inside double quotes `\` escapes only `$` `` ` `` `"` `\` and newline. Where the guard can't be sure, it treats the target as unknown, never as known.

### Dependencies
- Depends on: none.
- Blocks: none.

### Risks
- Making the split quote-aware widens what the guard reads as "not a command". A mistake there fails **open**. That is why each new rule has a mutation control and each still-unknown construct has a deny leg.
- Existing legs pin the old cut-inside-quotes behaviour. Changing them must be one case at a time with a stated reason, never a bulk rewrite.
- The guard is a fail-CLOSED hook (`onFailure: block`, no `|| true`). The PR body must say how fail-closed is kept: an unbalanced or untrusted quote resolves to an unknown target, the allow paths now open only for quoted plain text, and every construct that runs code stays unknown.

### Handoff
Ready for: `/launch-pad goal: ".supervisor/requirements/2026-11-30-073031-finalize-publish-guard-splits-commands-quote-aware.md"`.

## Depends on
none

## Touches
loomwright/scripts/guard-finalize-publish.sh
loomwright/scripts/test-guard-finalize-publish.sh
loomwright/docs/HOOKS.md
changelog.d

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-11-30T06:31:54Z
- **Brief:** .supervisor/jobs/done/2026-11-30-finalize-publish-guard-quote-aware-split.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1050
