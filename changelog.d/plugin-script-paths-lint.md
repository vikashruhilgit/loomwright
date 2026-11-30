<!-- bump: patch -->
Skill prose calls plugin scripts through the plugin root, and CI fails on a new repo-relative call
Agent, command and skill prose runs in the user's project, where `scripts/<x>.sh` does not exist, so a
repo-relative call to a script that only ships under `loomwright/scripts/` exits 127. Four lines still made such a
call: the async-orchestration FINALIZE step 4 `worktree-audit.sh report` prose, the supervisor-readiness hand-stamp
`exec-acceptance-hash.sh <brief-path>` sentence and the workflow-management Phase 4 FINALIZE example's two
`worktree-salvage.sh` lines. Each now reads `bash "${CLAUDE_PLUGIN_ROOT}/scripts/<x>.sh"` with its arguments
unchanged; the two finalize.md lines annotated `protocol form` stay as they are. This was the second sighting of the
class (#996, #1016), each fixed one-off. A new gate, `scripts/check-plugin-script-paths.sh`, runs in CI's `static`
job and fails naming `file:line` and the fix form for any `bash scripts/<x>.sh` or `bash "scripts/<x>.sh"` in a
`loomwright/{agents,commands,skills,docs/command-parts}` `*.md` file (split files included), or in one of the two
`loomwright/docs/` files a prompt tells the model to Read and follow as steps (`supervisor-legacy-phases.md`,
`PROVIDER_ROUTING.md`), whose `<x>` exists under
`loomwright/scripts/` but not under the repo-root `scripts/`, unless that line says `protocol form`. It reads the
exemption from the line itself, keeps no allowlist or count file, and fails closed on zero scanned files. Its
self-test, `scripts/test-check-plugin-script-paths.sh`, reproduces the pre-fix lines at their own line numbers,
re-runs against the pre-fix commit when the clone has it, and turns each pinned check red on a mutant copy. The
loop inventory's two rows quoting the old FINALIZE step 4 text now quote the fixed line. The `--legacy` file's
FINALIZE Point 5 `check-children-settled.sh` call and its finalize-gate marker writer `guard-finalize-publish.sh
write-marker` now go through the plugin root too: on `--legacy`, `--continue` and a run with no `job:` brief that file
is what runs, so the old "protocol form" note beside Point 5 no longer held and is gone.
