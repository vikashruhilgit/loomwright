<!-- bump: minor -->
A host such as Loomwright Studio can show how the requirement check trial is going
`requirement-check.sh tally --json` is now the declared report `requirement-check`: counts and status only, never verdict text, a requirement's name or a hole. It says `status: ok`, or `unavailable` / `unreadable` with no counts at all, so a missing figure never looks like a 0; with `--json` it no longer fails in a folder without a GitHub address. The script's capability entry now also says that the check sends the requirement's text to a model (`egress`), which it always did.
