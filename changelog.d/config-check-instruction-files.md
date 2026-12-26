<!-- bump: minor -->
An unattended run refuses to start when an instruction file changed since the owner approved it
The run-start config check now compares the instruction files a run obeys, line by line, with an approved baseline: the
user's own (`~/.claude/CLAUDE.md`, agents, commands, skills, rules), every loaded plugin's, and each project file
`classify-risk.sh --trusted-root-list` names (a new read-only mode; the names live only in that script). A new, changed or
removed file reads `drift`, and unattended Supervisor INIT and `/automate` PICK park on it as they do on the other kinds. A
project file that is clean and equal to its copy on the base branch passes, because it got there through a PR; this
project's auto memory is reported and never refuses. Tracked project files share one baseline per repo; untracked and gitignored ones are
keyed by checkout, so approving in one clone or worktree no longer makes another refuse over its own local files (each checkout
approves those itself). `config-integrity.sh approve --confirm` records the files' hashes and
keeps a private copy of each (mode 0600, under `~/.claude/loomwright/config-integrity.d/`), and the new `config-integrity.sh diff` shows the added lines in the owner's own terminal.
Everything a run can read (the check, its log line, the park, the SessionStart line) carries file names and line counts
only, never a line's text. The check stops the run, not the reading: Claude Code itself loads files such as
`CLAUDE.local.md` into a session at startup. The stored copies are whole files, the project's `.mcp.json` and settings files
included, so they may hold secrets, and they are never pruned: delete old ones by hand after rotating a secret. **After the update, an approved file written before this part reads `drift` until you run
`config-integrity.sh approve --confirm` once more.** With no approved file, nothing changes.
