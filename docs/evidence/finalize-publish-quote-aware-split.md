# Evidence — the finalize-publish guard splits commands quote-aware (#1049, #1030)

Real output from this repository, captured 2026-11-30 on branch `feature/finalize-publish-guard-quote-aware-split`
against base commit `eed9dfc0b4e52940ea6605467729277a5de70f1c`. Nothing in the tables is hand-written: each
rc was produced by running `loomwright/scripts/guard-finalize-publish.sh` directly with a synthetic
PreToolUse[Bash] payload. The "base" column ran the guard taken from `eed9dfc` (`git show
eed9dfc:loomwright/scripts/guard-finalize-publish.sh`, beside copies of its sourced helpers). The "new"
column ran the changed guard. A newline in a command is shown as `<newline>`, and a `|` inside a cell is
escaped as `\|`.

## The change in one paragraph

`cmd_has_publish` used to cut the command into segments on `&&` `||` `;` `|` `&` `(` `)` backticks and
newlines BEFORE it read quotes. So a separator inside a quoted argument became a real cut: a quoted `cd /tmp`
moved the directory a later real `git push` was judged at (#1049, fail-open), and `mark_parens` had to mark
every quoted `(` / `)` as untrusted, which put an unknown target in scope of every live run (#1030, false
positive). Now one quote-aware scanner (`scan_cmd`) decides both the cuts and the parenthesis stack: text
inside quotes is an argument. Every construct that runs code inside or around quotes falls back to the old
quote-blind reading and makes the target unknown (section "How fail-closed is kept" below).

## Validation 2 — the requirement's evidence tables, re-run

Setting for #1049, as in the requirement: a scratch repo `R` (`git init`, branch `feat`) whose
`.supervisor/state.md` holds a `## Session` block with `session_id: sid-live`, `branch: feat`,
`status: running`, and no marker. Payload `cwd` = `R`, `CLAUDE_PROJECT_DIR=R`, `session_id: sid-live`.

| command | base rc (eed9dfc) | new rc |
|---|---|---|
| `git push` (control) | 2 | 2 |
| `git commit -m "x; cd /tmp"; git push` | 0 | 2 |
| `git commit -m 'x \| cd /tmp'; git push` | 0 | 2 |
| `git commit -m "x<newline>cd /tmp"; git push` | 0 | 2 |
| `git commit -m "x & cd /tmp"; git push` | 0 | 2 |
| `git commit -m "x \|\| cd /tmp"; git push` | 0 | 2 |
| `git commit -m "x && cd /tmp" && git push` | 2 | 2 |
| `git commit -m "x (cd /tmp) y"; git push` | 2 | 2 |

Every #1049 row now returns 2, like the control. The last two rows returned 2 on the base commit only by
accident: a missing directory (`/tmp" `) and a quoted paren (PAREN_UNSURE). They now return 2 because the push
is judged at the run's checkout. The suite proves this: the AC2 legs stay denied under the `m-unsure`
mutant, and the (b) mutation control turns the balanced `&& cd /tmp` and `(cd /tmp )` legs red.

Setting for #1030, as in the requirement: a primary checkout with two linked worktrees. `guppy` has no run
of its own and is the session's project dir and `cwd`. The sibling worktree `dolphin` holds a `running`
`state.md`.

| command | base rc (eed9dfc) | new rc |
|---|---|---|
| `gh pr create --title 'fix (PRs #324, 325)' --body b` | 2 | 0 |
| `gh pr create --title "fix (PRs #324)" --body b` | 2 | 0 |
| `gh pr create --title 'fix PRs #324, 325' --body b` (control) | 0 | 0 |

The parenthesised rows now return what the parenthesis-free control returns, and the control is unchanged.

## Further rows the brief names (same #1049 setting unless noted)

| command | base rc (eed9dfc) | new rc |
|---|---|---|
| `echo "${x:-"; cd /tmp; "}"; git push` | 0 | 2 |
| `echo ${x:-a; cd /tmp; b}; git push` | 0 | 2 |
| `bash <<<"true; git push"` | 2 | 2 |
| `echo "x; git push" \| sh` | 0 | 2 |
| `echo "x; git push" \| bash -s a` | 0 | 2 |
| `echo "x; git push" \| xargs -I{} sh -c {}` | 0 | 2 |
| `git commit -F - <<<"fix; cd /tmp"; git push` | 0 | 2 |
| `bash -c "cd /tmp<newline>git push"` | 2 | 0 |
| `echo "$(git push)"` | 2 | 2 |
| `git commit -m "a && git push"` | 2 | 0 |
| `git\<newline>push` | 2 | 0 |
| (#1030 setting) `gh pr create --title "${T:-fix}" --body b` | 0 | 0 |
| (#1030 setting) `cat <<EOF >f<newline>body<newline>EOF<newline>git push -u origin guppy-br` | 0 | 0 |

Review iteration 1 (the run checkout, live run, no marker; the middle column is the branch before the
fix, bash 5 and `/bin/bash` 3.2 alike):

| command | branch rc before the fix | new rc |
|---|---|---|
| `echo ${x:- #}; git push` (also a tab, `${x:-a #b}`, `y=${x:- #}`) | 0 | 2 |
| `(( x = 1 # 2 )); git push` / `echo $(( 1 # 2 )); git push` | 0 | 2 |
| `source <(echo 'x; git push')` / `. <(…)` / zsh `source =(…)` | 0 | 2 |
| `. /dev/fd/3 3<<<'x; git push'` / `bash /dev/fd/3 3<<<'…'` / `source /proc/self/fd/0 <<<'…'` | 0 | 2 |
| `eval $(printf '%s' 'x; git push')` | 0 | 2 |
| `bash -c "$(printf 'git push')"` / `bash -c $(printf 'git push')` (also rc 0 on eed9dfc) | 0 | 2 |
| ``echo "x; git push" \| sh; echo `true` `` / `echo $'a'; echo "x; git push" \| sh` | 0 | 2 |
| `echo \(; echo "git push" \| sh` / a here-doc, then `echo "x; git push" \| sh` | 0 | 2 |

Two notes on this table:

- **The `xargs` row (D3).** The plan review recorded this as rc 2 on the base commit, but the measured value
  is 0. The old split leaves the word `push" `, whose stray quote swallows the space. The form is now denied
  on purpose: a shell behind `xargs` takes its words from stdin, so it is a stdin shell (section below).
- **The four 2 -> 0 rows are intended.**
  - `bash -c "cd /tmp<newline>git push"`: the push really runs in `/tmp` (owner decision 2026-11-30, AC10).
  - `git commit -m "a && git push"`: the quoted text is a commit message, not a command.
  - `git\<newline>push`: the shell removes a backslash-newline, so it runs `gitpush`, which is not a publish.
    The old code put a space there instead (see "Behaviour changes").

## Changed existing cases (AC7)

One existing leg in `loomwright/scripts/test-guard-finalize-publish.sh` changed its expected rc:

| leg | command (cwd = the run checkout `$RU`) | old rc | new rc | rule |
|---|---|---|---|---|
| `own session, quoted paren in a foreign-worktree push` | `(cd $FWT && git commit -m "fix(x): y"; git push)` | 2 | 0 | A quoted plain paren is text and adds no unknown target, so the push is judged where it runs: the foreign worktree `$FWT`, outside the run. Mutation (c) turns it red again. |

No other existing leg changed its expected rc. The two `:)` / `see note)` cases at the top of
`QUOTED_PAREN_CASES` still deny, but for a new reason: the push runs in the run checkout, so the target
is known. They are no longer denied as an unknown target. The comment above `QUOTED_PAREN_CASES` now says so.

Existing mutation controls whose target code the rewrite changed. Each one was re-pinned, none was deleted
or left `inconclusive`, and each now also checks `[ -s "$MUTF" ] && bash -n "$MUTF"`:

| control | path it now pins | how |
|---|---|---|
| `mutation (subshell, fallback)` (`m-paren`) | fallback | The leg is led by a `<<` here-doc (`$HD`), which sends the whole command down the fallback. The scanner's copy of the rule is `subshell restore, scanner`. |
| `mutation (unsure, scanner)` / `mutation (unsure, fallback)` (`m-unsure`) | both | The `PAREN_UNSURE` -> unknown-target line is shared. The `:)` leg runs through the scanner and must stay denied. The quoted-`$( )` leg is untrusted, so it pins the fallback. |
| `mutation (quote-blind parens, fallback)` (`m-quoteblind`) | fallback | Its sed swaps the fallback's `mark_parens` call, so the leg is `$HD` + the review's `:)` subshell. The scanner's copy is `quote-blind parens, scanner`. |
| `mutation (F4 separators)` | both | The backtick leg pins the fallback's `for sep in` loop. The other three go through the scanner, whose OPEN / CLOSE lines and unquoted-separator `&` the sed removes. |
| `mutation (escaped paren, fallback)` (`m-escparen`) | fallback | Legs led by `$HD`. The scanner's copy is `escaped paren, scanner`. |
| `mutation (backtick, fallback)` (`m-backtick`) | fallback | Leg led by `$HD`. The scanner's copy is `backtick, scanner`. |
| `mutation (sentinel bytes)` (`m-sentinel`) | both | The sentinel line runs before both paths. Deleting it sends the forged-byte leg through the scanner. |
| `mutation (F4 line continuation)` | fallback | The join line now lives in the fallback branch and removes the backslash-newline (no space), so the leg is led by `$HD`. The scanner's copies are `line continuation read as a space`, `line continuation kept, scanner` and `comment continued across a backslash-newline`. |
| `mutation (F4 shell -c unwrap)` | scanner | Gains the leg `bash -c 'x; git push'`: with the split quote-aware, only the unwrap finds that push. |

## Behaviour changes beyond the two issues

- **A backslash-newline is removed, never replaced by a space.** This is what the shell does. With a space,
  `echo a\<newline>#b; git push` (the shell's one word `a#b`, then a real push) would read as a comment that
  hides the push, now that comments are read. Also, a comment never continues across a backslash-newline
  (the shell runs the next line), so the scanner reads backslash-newlines itself. Before, `git status #
  x\<newline>git push` returned rc 0 on the base commit, and the new guard denies it.
- **A `#` right after `)` or a redirect operator is untrusted.** After a subshell's `)` it starts a comment,
  but after `$( … )`'s `)` it is part of the word. One pass cannot tell these apart, so the command falls back.
- **`tokenize` reads `$'…'` as `'…'`.** So `bash -c $'git push'` now names a publish (rc 0 on the base commit).
  An ANSI-C string was already untrusted, so the target stays unknown.
- **The stdin-shell re-read cuts at every quote character.** So `echo "git push" | sh`, `bash -i <<<"git
  push"` and `printf '%s\n' "git push" | bash` are found too. The quote-blind cut alone leaves no publish
  in them.
- **Speed.** `scan_cmd` and `tokenize` read characters through a short window. `${s:$i:1}` costs O(length
  of s) in bash, so a per-character pass over a long PR body was quadratic. Measured on a 31 534-character
  `gh pr create --body "…"` (homebrew bash 5.3):
  - the base commit took 7 s;
  - the new guard took 16 s before the window and 4 s after it.

  The window has its own boundary legs and mutation control (`scan window without lookahead overlap`).

## How fail-closed is kept

The guard is a fail-CLOSED hook (`onFailure: "block"`, no `|| true`). The quote-aware split widens what
it reads as "not a command", so each way that could fail open is pinned. Each claim below names the legs
(`AC8: …`, `AC9: …`, `AC10: …` in the suite) and the mutation controls that back it.

1. **An unbalanced or untrusted quote resolves to an unknown target.**
   - An unterminated quote falls back and adds the unknown target.
     - Legs: `AC8: an unterminated quote -> unknown -> denied` (plain cwd outside every run) and the
       `L_UNTERM` leg from the run checkout.
     - Control: `unterminated quote trusted`.
   - So do an ANSI-C `$'…'`, an escaped `\(` / `\)`, any backtick, a double-quoted `$(` / `$((`, a complex
     `${…}`, a literal marker byte, and a `#` right after `)` or a redirect. Each has a plain-cwd or
     run-checkout `AC8: …` leg.
     - Controls: `ANSI-C read as a plain quote`, `escaped paren, scanner`, `backtick, scanner`, `(d) double-quoted $( trusted`, `complex ${…} trusted`, `literal quoted-newline marker byte`, `mutation (sentinel bytes)`, `# right after ) trusted`, `# right after > trusted`.
     - The fallback copies keep their own controls: `mutation (escaped paren, fallback)`,
       `mutation (backtick, fallback)`, `mutation (unsure, fallback)`.
2. **The allow paths now open only for quoted plain text.**
   - A quoted separator, `cd`, `pushd`, `popd` or `git -C` never moves the judged directory.
     - Legs: the `AC1: …`, `AC2: …` and `AC3: …` legs.
     - Controls: (a) `quoted separator cuts` (incl. the D4 quoted `git -C <run> push` text and the AC10
       allow leg), (b) `quoted cd / pushd / popd moves the dir` (incl. the D2 quoted-`popd` leg from a plain
       cwd), `quote-blind parens, scanner`, `subshell restore, scanner`.
   - A quoted plain paren adds no unknown target.
     - Legs: the `AC4: …` and `AC5: …` legs.
     - Controls: (c) `quoted paren -> PAREN_UNSURE` turns the #1030 legs and the changed foreign-worktree
       leg red. `AC5 marker HEAD check` proves the AC5 legs are allowed by the marker: the publish WAS
       found and HEAD matched. They are never allowed because the publish went undetected.
   - A plain `${NAME…}` stays trusted.
     - Leg: `AC8: --title "${T:-fix}" in the #1030 setting -> allowed`.
     - Control: `every ${ untrusted`.
3. **Every construct that runs code stays unknown, and code in quotes is still found.**
   - The quote-blind fallback still finds `echo "$(git push)"` and ``echo "`git push`"``.
     - Leg: `AC9: a push the shell runs -> denied`.
     - Control: `untrusted construct, no fallback`.
   - A shell that reads its commands from stdin re-reads the whole command quote-blind, with every quote a
     cut, and the target unknown. The forms are `… | sh`, `bash <<<"…"`, `bash -s a`, `bash /dev/stdin`,
     `sh -s`, `source /dev/stdin`, `. /dev/stdin` and `xargs -I{} sh -c {}`.
     - Legs: the `AC8/D1/D3: …` legs.
     - Controls: `stdin shell fallback (D1)` covers every form. Each detection also has its own control:
       `stdin shell: -s (D1)`, `stdin shell: /dev/stdin operand (D1)` (also `bash -`),
       `stdin shell: source / . (D1)`, `stdin shell: xargs … sh -c {} (D3)`,
       `stdin shell: xargs sh <operand> (D3)` and `stdin re-read cuts at quotes`.
   - A `bash -c` / `sh -c` / `eval` string is still unwrapped as code, and its own `cd` moves the directory
     inside it.
     - Legs: `AC10: …`.
     - Controls: `mutation (F4 shell -c unwrap)`, `eval unwrap`, `QNL decoded back to a newline`,
       `double-quoted line continuation kept`, and (a) for the allow leg.
   - A quote the shell does not read never hides a push: an apostrophe in an unquoted `#` comment, an
     escaped `\'`, or a here-doc body.
     - Legs: the `AC9: …` legs.
     - Controls: `comment read for quotes`, `escaped quote opens a quote`, `here-doc read quote-aware`.
   - A `<<<` here-string is read quote-aware (control: `here-string falls back`), and a `<<` here-doc adds
     no unknown target of its own (control: `here-doc adds an unknown target`).
4. **A `#` the shell does not read as a comment falls back (review iteration 1).**
   - Inside `${…}` and inside `(( … ))` / `$(( … ))` the shell reads a word-initial `#` as text, so a
     push on the same line runs. Three overlapping rules fall back for it: an unquoted `${…}` whose body
     holds a space or tab is complex, a word-initial `#` inside an unclosed `(` is untrusted, and a
     skipped comment whose text holds `)` or `}` is untrusted. `$#`, `${#x}`, `${x#y}` and a mid-word `#`
     are no comment start, and the push after them is found.
     - Legs: `AC9: a # the shell does not read as a comment, then a push -> denied` and
       `AC9: a # that is no comment start, then a push -> denied`.
     - Controls: the `)` / `}` rule alone catches every leg, so it has no control of its own. Each control
       drops it plus ONE other rule: `comment in an unquoted ${…} trusted` (drops the space / tab rule)
       and `comment in an unclosed ( trusted` (drops the unclosed-`(` rule).
5. **Code fed through a pipe, an fd or a substitution is a stdin shell (review iteration 1).**
   - A source / `.` / shell operand that is empty (a dropped `<( … )`), starts with `=` (zsh `=( … )`),
     or names `/dev/fd/<n>` or `/proc/<pid>/fd/<n>` sets STDIN_SH. So does an eval / source / shell
     segment that ends where a substitution was cut out of it (`eval $( … )`, `bash -c "$( … )"`).
     - Legs: `AC8/D1: code fed through a pipe, an fd or a substitution -> denied`.
     - Controls: `stdin shell: pipe / fd operand (D1)`, `stdin shell: substitution argument (D1)`, and
       `stdin shell: process substitution (D1)`, which drops both rules because either one catches
       `source <( … )` / `=( … )`. `stdin shell fallback (D1)` also covers these legs.
   - The quote-cut re-read runs whenever a stdin shell was seen, also when the command already fell back
     for a backtick, a `$'…'`, an escaped paren or a `<<` here-doc. A fourth argument marks the re-read so
     it never re-reads its own string.
     - Legs: `AC8/D1: a stdin shell in a command that fell back -> denied`.
     - Controls: `stdin re-read in fallback mode (D1)` (restores the old `fall = 0` condition), and
       `stdin shell fallback (D1)` also covers these legs.

The fallback can only ADD cuts, segments, publishes and unknown targets compared with the scanner. An
unknown target is in scope of every live run in the repo, so a wrong guess in the fallback can deny but
never allow.

## Known limits (unchanged by design, stated in `loomwright/docs/HOOKS.md`)

- **Here-docs.** A command holding an unquoted `<<` here-doc keeps the old quote-blind reading as a whole.
  So a quoted separator plus `cd` anywhere in it can still move the judged directory (the requirement's
  here-doc non-goal).
- **Command strings handed to other programs.** A string given to a program other than
  `bash`/`sh`/`zsh`/`dash`/`ksh -c` or `eval` (`watch`, `su -c`, `script -c`, `flock -c`, `ssh`, `trap '…'`)
  is read as text. Such a string with no separator in it already was: `trap "x; git push" EXIT` returns
  rc 0 on both the base commit and the new guard.
- **Shells the guard does not name.** Only the basenames `bash`, `sh`, `zsh`, `dash` and `ksh` are
  unwrapped or detected as stdin shells. `busybox sh`, `find -exec sh -c '…'`, and other shells such as
  `fish`, `mksh` or `tcsh` (also when fed on stdin) are read as text.
