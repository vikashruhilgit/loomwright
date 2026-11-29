<!-- bump: patch -->
The test-integrity guard denies git apply, patch and other in-place writers of protected files
In an armed session the guard's Bash matcher now denies `git apply`, `git am` and `patch` when an argument or the
patch's own header paths name a protected file, and denies them outright when it cannot read the patch (stdin, `-`,
a `<` redirect, even one attached to the word before it as in `git apply<p.patch`, a process substitution, a missing
path, `git am --continue`), or cannot judge it: a `git am` mailbox git rewrites before applying (base64 or
quoted-printable, `format=flowed`, a StGIT series file, an unknown `--patch-format`), a header path in C quotes with a
`\` escape, a `patch` with a third operand. Header lines are read with leading blanks stripped, so an indented patch is
judged too. It also denies `git checkout`/`git restore`/`git checkout-index` of a protected pathspec, `perl -i`, `dd
of=`, an `rsync` whose destination, or any operand after the first, is protected, or that copies a protected file into
a directory (including from a local source directory's tree), and an interpreter one-liner whose code string names a
protected path, including after a redirect such as `python3 2>/dev/null -c …`. The same verbs on other paths, and the
read-only forms (`git apply --check`, `patch --dry-run`, `git am --abort`), stay allowed. A newline inside a quoted
argument now stays inside its command, and a here-doc body sent to a command that never runs it (`git commit -F -
<<'EOF'`, `gh pr create --body "$(cat <<'EOF' …)"`) is skipped when its delimiter is quoted, or is unquoted and the
body holds no `$`, backtick or backslash, so a commit message line that starts with `patch` is no longer denied. A
body fed to `bash`, `sh` or a pipe, an unquoted body bash would expand, and a body whose delimiter line is not found
exactly (`EOF)`, `EOF `) are still judged line by line. Before this, `git apply
p.patch` rewrote `hooks.json` with the guard allowing it (issue #1023). `docs/HOOKS.md` now says the opt-out is read
only from the environment the session was launched with, so a `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 <cmd>` prefix has
no effect, and lists what the matcher still cannot see, among them a directory or `.` pathspec, a git global option
with a separate value (#1028) and a `time`/`nice`/`nohup`/`timeout` prefix (#1029).
