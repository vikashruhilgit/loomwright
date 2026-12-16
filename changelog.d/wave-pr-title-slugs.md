Wave PR titles name each item by its slug and carry the real wave number
`automate-wave.sh wave-build` titled every wave PR of run `automate-2026-12-09-005520` with `re/2026` ids
(#1148, #1192, #1206): the short id took the leading number of a `YYYY-MM-DD-HHMMSS-<slug>.md` requirement name,
which is the year. A dated name now gives its slug (two items with one slug are told apart by their date stamp);
numeric-prefix names keep `pa/21`. The wave number in the title, the PR body and the release commit no longer
repeats a number this run already built for other lanes: a `- wave:` line written before current-wave renumbered
re-plans made wave 6's PR #1206 read "Wave 1". The title is kept within GitHub's 256 characters. The branch name is
unchanged. test-wave-build.sh W15 checks both PRs' lane rows from the live run.
