<!-- bump: patch -->
The finalize-publish guard splits commands quote-aware, so quoted text never moves or blurs the publish target
`guard-finalize-publish.sh` used to cut a command into segments before it read quotes. So
`git commit -m "x; cd /tmp"; git push` judged the real push at `/tmp` and let it through during a live run
with no finalize-gate marker (#1049), and every quoted `(` / `)` made the target unknown, so
`gh pr create --title "fix (PRs #324)"` was denied whenever any worktree of the repo held a live run (#1030).
One quote-aware scanner now decides both the segment cuts and the parenthesis stack: text inside quotes is an
argument, never a cut, a `cd` or an unknown target, unless it holds a code opener bash may evaluate later.
Every construct that runs code inside or around quotes (a double-quoted `$( … )`, quoted text holding a `$(`,
`<(`, `>(` or `() {`, as in `declare -a 'a[$( … )]=1'`, `PS4='$( … )'` or an exported `BASH_FUNC_f%%` value,
a backtick, an escaped paren, `$'…'`, an unterminated quote, a complex `${…}`, a shell
reading its commands from stdin, a pipe, an fd or a substitution, including `xargs … sh -c`, and a publish spelled
inside the substitution of `source <( … )` or `eval $( … )`, a command string held in a variable, as in `eval "$X"` or `bash -c "${X}"`, and a `#`
anywhere but top level: the guard reads a `#` as a comment only when nothing is open, so `${x:- #}`,
`(( x = 1 # 2 ))` and an assignment subscript `m[ #k]=1`) falls back to the old quote-blind reading and makes
the target unknown. An `alias` value, a `trap` string and a `mapfile` / `readarray` / `compgen` / `complete`
argument are read as code, with the directory unknown. Code a program prints at run time
(`eval $(echo git push)`) is still not seen (a known limit, as on the base commit). An unquoted `<<` here-doc keeps the old reading. A backslash-newline is now removed as the
shell removes it, and long commands are read through a short window, so a large PR body is checked faster than
before. Evidence and the list of changed test cases: `docs/evidence/finalize-publish-quote-aware-split.md`.
