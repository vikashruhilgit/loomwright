<!-- bump: patch -->
The detached review drain loads the plugin copy its allowlist admits
`dispatch-pr-review.sh` built every allowlisted `Bash(bash <dir>/<script> *)` rule from its own folder but launched
the runner without `--plugin-dir`, so the runner loaded the installed copy and its prompt's script calls named the
installed folder. A dispatch from a repo checkout therefore had every plugin-script call refused until the model
guessed the checkout path (three refusals on PR #1126's drain), and ran installed-version prompts against checkout
scripts. Both the `DRY_RUN_DISPATCH` line and the real launch now pass `--plugin-dir <the folder above those
scripts>`, which replaces the installed copy (`loomwright@inline`) while `--agent loomwright:review-pr-runner` still
resolves (live probe: `scripts/fixtures/drain-plugin-dir-probe.json`). The real launch refuses with
`PLUGIN_ROOT_UNRESOLVED` (exit 0, no marker, no lock, no worktree) when that folder has no loomwright
`.claude-plugin/plugin.json`. The allowlist still names one folder. `test-dispatch-pr-review.sh` adds legs 9b and 53
and checks the real launch args in leg 29, and the dispatcher copies in it and in `test-worktree-salvage.sh` now sit
under a plugin root.
