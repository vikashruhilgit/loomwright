<!-- bump: patch -->
The finalize-publish guard no longer crashes on a wrapper option with no value
A command that mentions a publish and has a segment ending in a value-taking wrapper option (`git push; env -u`,
or a here-doc body line ending in `exec -a`) made the PreToolUse guard die with `words[$j]: unbound variable`.
skip_opts stepped past the missing value and returned an index beyond the command's words, and the wrapper walk
read it under `set -u`. Because the guard is a fail-closed leaf (`onFailure: block`), the crash blocked the
command in every project, inside a Supervisor run or not. skip_opts now never returns past the last word, so
such a command gets the guard's real verdict. A new self-test leg drives every value-taking option in
skip_opts's table, inside and outside a run, with a mutation control that drops the clamp.
