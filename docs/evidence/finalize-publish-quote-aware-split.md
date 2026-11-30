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

## Changed cases, review iteration 2

Measured the same way as the tables above, with a third column for the review-iteration-1 guard
(`65676d0`). Settings: "run" = cwd and project dir are the run checkout (live run, no marker); "#1030" =
cwd and project dir are a linked worktree on `fix/q` with no run of its own, while the main checkout
holds the live run. Each "run" row was also run from a plain cwd with a hidden `cd <run> &&` in front, with
the same rcs.

| command | setting | base (eed9dfc) | iteration 1 (65676d0) | new |
|---|---|---|---|---|
| `declare -A m; m[ #k]=1; git push` | run | 2 | 0 | 2 |
| `m[ #k]+=1; git push` | run | 2 | 0 | 2 |
| `m[ #k]=1 && git push` | run | 2 | 0 | 2 |
| `echo $[ 1 #2 ]; git push` | run | 2 | 0 | 2 |
| `m\<newline>[ #k]=1; git push` | run | 2 | 0 | 2 |
| `X='true; git push'; eval "$X"` | run | 2 | 0 | 2 |
| `X='true; git push'; bash -c "${X}"` | run | 2 | 0 | 2 |
| `read -r X <<<'x; git push'; eval "$X"` | run | 2 | 0 | 2 |
| `alias p='x; git push'<newline>p` | run | 2 | 0 | 2 |
| `alias p='git push'` | run | 0 | 0 | 2 |
| `trap 'x; git push' EXIT` | run | 0 | 0 | 2 |
| `git push -u origin fix/q # (see #12)` | #1030 | 0 | 2 | 0 |
| `git push -u origin fix/q # [wip] {x}` | #1030 | 0 | 2 | 0 |
| `bash -c 'echo $HOME'; git push -u origin fix/q` | #1030 | 0 | 0 | 0 |

- **The `alias` and `trap` rows (0 -> 2) are intended.** An alias value or a trap string is code the shell
  runs later, so it is unwrapped with the directory unknown. Before, it was read as text.
- **The two comment rows (iteration 1's 2 -> 0) return to the base value.** Iteration 1's comment-text rule
  is gone (section "How fail-closed is kept", item 4).
- **The rule for a variable that holds code is deny-leaning.** Any `$` the outer shell expands in an
  `eval` / `-c` / `alias` / `trap` segment counts, also in a prefix (`FOO=$x bash -c '…'`). It only makes
  the target unknown when the re-read finds a publish.

Test controls changed in this iteration (expected rcs of existing legs did not change):

| control | change | why |
|---|---|---|
| `comment in an unquoted ${…} trusted`, `comment in an unclosed ( trusted` | each now drops only its own rule | The `)` / `}` comment-text rule they also dropped is gone. |
| `ANSI-C word read as $…`, `stdin shell: substitution argument (D1)` | each also drops `code_expands` | The `$` left in those legs is an outer expansion, so `code_expands` catches them too. It has its own control. |

## Changed cases, review iteration 3

Same settings as iteration 2, with a column for the review-iteration-2 guard (`778241d`). Every leg
that existed before this iteration has the same rc on `778241d` and on the new guard (measured: every
`qleg` leg of the suite run against all three guards). The rows below are the legs whose rc changed.

| command | setting | base (eed9dfc) | iteration 2 (778241d) | new |
|---|---|---|---|---|
| `declare -a 'a[$(git push)]=1'` | run | 2 | 0 | 2 |
| `typeset 'a[$(git push)]=1'` | run | 2 | 0 | 2 |
| `let 'a[$(git push)]=1'` | run | 2 | 0 | 2 |
| `let 'a[$(x; git push)]=1'` | run | 2 | 0 | 2 |
| `printf -v 'a[$(git push)]' x` | run | 2 | 0 | 2 |
| `x='a[$(git push)]'; echo $((x))` | run | 2 | 0 | 2 |
| `x='a[$(git push)]'; [[ $x -eq 0 ]]` | run | 2 | 0 | 2 |
| `x='a[$(git push)]'; echo "${!x}"` | run | 2 | 0 | 2 |
| `x='$(git push)'; echo "${x@P}"` | run | 2 | 0 | 2 |
| `PS4='$(git push)'; set -x; true` | run | 2 | 0 | 2 |
| `x='$''(git push)'; echo "${x@P}"` (split across quotes) | run | 2 | 0 | 2 |
| `x=\$'(git push)'; echo "${x@P}"` (escaped `$`) | run | 2 | 0 | 2 |
| `x='a[<(git push)]'; echo $((x))` | run | 2 | 0 | 2 |
| `env 'BASH_FUNC_f%%=() { x; git push; }' bash -c f` (also double-quoted, and split `'…=()'' {…}'`) | run | 2 | 0 | 2 |
| `cd <run> && declare -a 'a[$(git push)]=1'` | plain cwd | 2 | 0 | 2 |
| `mapfile -C 'x; git push' -c 1 a <<<y` | run | 0 | 0 | 2 |
| `readarray -C 'git push' -c 1 a <<<y` | run | 0 | 0 | 2 |
| `compgen -C 'x; git push' y` | run | 0 | 0 | 2 |
| `gh pr create --title t --body 'run $(make)'` | #1030 | 2 | 0 | 2 |
| `gh pr create --title "add f() { }" --body b` | #1030 | 2 | 0 | 2 |

- **The quoted-code-opener rows (2 -> 0 -> 2) close a fail-open iteration 2 added.** Bash evaluates
  quoted text later (an array subscript, `${!x}`, `${x@P}`, `PS4`, an exported function), so quoted
  text is trusted as plain text only when it holds no `$(`, `<(`, `>(` (with a quoted character) and no
  `() {` (with a quoted space). The word is read across quotes, so `'$''(…)'` and `\$'(…)'` are caught.
- **The `mapfile` / `readarray` / `compgen` rows (0 -> 2) are new coverage.** Their `-C` value is a
  command string bash runs. The base commit missed them too: its cut left `push'` with a stray quote.
- **The two #1030 rows (2 -> 0 -> 2) are deliberate and match the base commit.** Quoted text with a code
  opener falls back and makes the target unknown, so another worktree's live run denies it. The
  everyday forms stay allowed (`AC4: a quoted plain paren / text with no code opener in the #1030
  setting -> allowed`: `--title "fix (PRs #324)"`, the single-quoted form, `--title "${T:-fix}"`,
  `--body-file f`, `--fill`, `git push -u origin fix/q # note (y)`, `--body "(a); it's"`).

Test controls changed in this iteration (expected rcs of existing legs did not change):

| control | change | why |
|---|---|---|
| `(d) double-quoted $( trusted` | also drops the quoted-code-opener rule | That rule also catches a double-quoted `$(`. It has its own control. |
| `alias / trap code read as text` | its sed names the widened arm; three legs added | The arm now also takes `mapfile` / `readarray` / `compgen` / `complete`. |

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
   - So does quoted text holding a code opener bash may evaluate later: a `$(` / `<(` / `>(` with a
     quoted character (single or double quotes, or a backslash, read across quotes), or a `() {` with a
     quoted space (review iteration 3).
     - Legs: `AC8: a code opener inside quotes (evaluated later by bash) -> denied`, `AC8: a hidden cd
       <run> before a single-quoted $( ), from a plain cwd -> denied`, and `AC8: quoted text with a code
       opener in the #1030 setting -> unknown -> denied`.
     - Controls: `quoted code opener trusted` and `quoted function value trusted`.
     - Controls (the constructs above): `ANSI-C read as a plain quote`, `escaped paren, scanner`, `backtick, scanner`, `(d) double-quoted $( trusted`, `complex ${…} trusted`, `literal quoted-newline marker byte`, `mutation (sentinel bytes)`, `# right after ) trusted`, `# right after > trusted`.
     - The fallback copies keep their own controls: `mutation (escaped paren, fallback)`,
       `mutation (backtick, fallback)`, `mutation (unsure, fallback)`.
2. **The allow paths now open only for quoted plain text.**
   - A quoted separator, `cd`, `pushd`, `popd` or `git -C` never moves the judged directory.
     - Legs: the `AC1: …`, `AC2: …` and `AC3: …` legs.
     - Controls: (a) `quoted separator cuts` (incl. the D4 quoted `git -C <run> push` text and the AC10
       allow leg), (b) `quoted cd / pushd / popd moves the dir` (incl. the D2 quoted-`popd` leg from a plain
       cwd), `quote-blind parens, scanner`, `subshell restore, scanner`.
   - A quoted plain paren adds no unknown target. "Plain" means the quoted text holds no code opener
     (claim 1): a quoted `$(` / `<(` / `>(` or `() {` falls back, so the allow paths open only for
     quoted plain text.
     - Legs: the `AC4: …` and `AC5: …` legs, including `AC4: a quoted plain paren / text with no code
       opener in the #1030 setting -> allowed`.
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
   - Quoted text bash evaluates later is code: an array subscript (`declare` / `typeset` / `let` /
     `printf -v` / `$((x))` / `[[ -eq ]]` / `${!x}`), `${x@P}`, `PS4` and an exported `BASH_FUNC_f%%`
     value. Each holds a quoted code opener and falls back with the target unknown (claim 1's legs and
     controls `quoted code opener trusted`, `quoted function value trusted`).
   - An `alias` value, a `trap` string and a `mapfile` / `readarray` / `compgen` / `complete` argument
     are code, unwrapped with the directory unknown (item 6).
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
4. **A `#` is a comment only at top level (review iterations 1 and 2).**
   - The comment rule is fail closed by construction: `scan_cmd` skips a word-initial `#` as a comment
     only when nothing is open. Inside an open construct the shell may read it as text and run the push
     on the same line, so the command falls back. The open constructs are:
     - an unclosed `(`: a subshell, `$( … )`, `(( … ))` or `$(( … ))`;
     - an unclosed `[` of an assignment subscript or of `$[ … ]` (`m[ #k]=1`, `m[ #k]+=1`,
       `echo $[ 1 #2 ]`). A `[` opens only right after a word-initial name (or inside an open `[`), and a
       backslash-newline keeps the word a name (`m\<newline>[ #k]=1`). A test `[ … ]`, `[[ … ]]` or a
       glob opens nothing: the shell reads a `#` there as a comment;
     - a `${…}`: its body can only hold a word-initial `#` after a space, a tab, a newline, a quote or a
       cut character, and each of those already makes an unquoted `${…}` complex.
   - Iteration 1 had a third rule: a skipped comment whose text held `)` or `}` fell back. It was a
     per-form patch, and iteration 2 found the same class leaking past it (`m[ #k]=1; git push`). With
     every open construct tracked it catches nothing on its own, so it is gone. That also ends its false
     positive: `git push -u origin fix/q # (see #12)` from a worktree with no run of its own is allowed
     again (see "Changed cases, review iteration 2").
   - `$#`, `${#x}`, `${x#y}` and a mid-word `#` are no comment start, and the push after them is found.
   - Legs: `AC9: a # the shell does not read as a comment, then a push -> denied`,
     `AC9: a # inside an open [ (subscript, $[ ]), then a push -> denied`,
     `AC9: a hidden cd <run> before a subscript # and a push, from a plain cwd -> denied`,
     `AC9: a # that is no comment start, then a push -> denied`, and the allow pins
     `AC4: an everyday comment / expansion in the #1030 setting -> allowed`.
   - Controls: each open construct has one catcher, and each control drops exactly that one rule:
     `comment in an unquoted ${…} trusted`, `comment in an unclosed ( trusted`,
     `comment in an open [ trusted` and `line continuation ends the subscript NAME`.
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

6. **A command string held in a variable, an alias or a trap is code (review iteration 2).**
   - The base commit's quote-blind split cut inside every quote, so `X='true; git push'; eval "$X"` was
     denied by accident. The quote-aware split reads `'true; git push'` as an argument, so the same rule
     is now explicit. `code_expands` makes an `eval`, a shell `-c`, an `alias` or a `trap` string a stdin
     shell (the quote-cut re-read, target unknown) when the string holds a `$` and the segment has a `$`
     the outer shell expands. A `$` only inside single quotes (`bash -c 'echo $HOME'`) belongs to the
     code, which the walk unwraps itself, so it adds no unknown target.
   - An `alias` value and a `trap` string are unwrapped as command lines with the directory unknown: the
     shell runs them later, where this pass cannot tell the directory. So is every argument of `mapfile`
     / `readarray` / `compgen` / `complete`, whose `-C` value is a command string (review iteration 3).
   - Legs: `AC8: a command string held in a variable, an alias or a trap -> denied` (also the
     `mapfile -C` / `readarray -C` / `compgen -C` legs); allow pins in the
     #1030 setting for `bash -c 'echo $HOME'`, `trap 'echo $?' EXIT` and `alias ll='ls -l'`.
   - Controls: `variable-held code read as text`, `single-quoted $ read as an outer expansion` (the
     allow side) and `alias / trap code read as text`. `code_expands` also catches the legs of
     `ANSI-C word read as $…` and `stdin shell: substitution argument (D1)`, so those two controls drop
     it as well.

The fallback can only ADD cuts, segments, publishes and unknown targets compared with the scanner. An
unknown target is in scope of every live run in the repo, so a wrong guess in the fallback can deny but
never allow.

## Known limits (unchanged by design, stated in `loomwright/docs/HOOKS.md`)

- **Here-docs.** A command holding an unquoted `<<` here-doc keeps the old quote-blind reading as a whole.
  So a quoted separator plus `cd` anywhere in it can still move the judged directory (the requirement's
  here-doc non-goal).
- **Command strings handed to other programs.** A string given to a program other than
  `bash`/`sh`/`zsh`/`dash`/`ksh -c`, `eval`, `alias`, `trap`, `mapfile`, `readarray`, `compgen` or
  `complete` (`watch`, `su -c`, `script -c`, `flock -c`,
  `ssh`) is read as text. Such a string with no separator in it already was on the base commit.
- **Code a program prints at run time.** `eval $(echo git push)`, `source <(echo git push)` and
  `eval "$(cmd)"` run whatever the substitution prints. The guard reads the substitution, never its
  output, so these are allowed (rc 0 on the base commit too). A publish spelled inside the substitution
  is found: the stdin re-read cuts at every quote (item 5).
- **Code whose text the command does not show.** A variable run as a command word (`$X`), or a
  `trap "$X" EXIT` / `eval "$X"` whose `X` was set outside this command, names no publish the guard can
  see. Within one command, `X='…'` then `eval "$X"` / `bash -c "$X"` is found (item 6 above).
- **A separator inside an assignment subscript.** The shell reads `m[ ;k]=1` as one word, but both the
  scanner and the base commit's split cut at its `;` (unchanged from the base commit).
- **Shells the guard does not name.** Only the basenames `bash`, `sh`, `zsh`, `dash` and `ksh` are
  unwrapped or detected as stdin shells. `busybox sh`, `find -exec sh -c '…'`, and other shells such as
  `fish`, `mksh` or `tcsh` (also when fed on stdin) are read as text.
