<!-- bump: patch -->
The review drain and merge gate refuse a PR that changes a `.claude/` folder at any depth, not only at the repo root
Claude Code loads the rules, `CLAUDE.md` and skills of a `.claude/` folder in a subfolder once a session reads a file next to it, and a session
started in that subfolder also gets its commands, agents and hooks (probed on 2.1.358). `classify-risk.sh` listed the folder at the repo
root only, so a PR adding `docs/x/.claude/rules/y.md` was not a trusted-root change. The folder is now an any-depth entry: any file under
it, a symlink in its place, a deletion and a rename all count, in any letter case, and nothing in a PR switches that off. The run-start config
check reads the same list and its matcher now follows the same rule, so it covers those files too: a checkout that holds one, untracked
files included, reads `drift` until the owner runs `config-integrity.sh approve --confirm`. A `.mcp.json` in a subfolder is still not covered.
