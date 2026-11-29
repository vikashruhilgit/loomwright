<!-- bump: minor -->
Every other script that read the first listed worktree now uses the run root
The previous release moved the state, log, ledger and run-lock writers onto `run-root.sh`. The remaining scripts
that picked "their" checkout from the first entry of `git worktree list --porcelain` now follow the same rule.
Run in a linked worktree, `automate-helpers.sh meta-entry` and `meta-sync.sh` with no `--root` pulled the
metadata branch into the primary checkout (seen on 2026-11-28 from the linked worktree `yellowtail`). They now
pull into the checkout they run in (`lw_run_root`); a dangling run-root link falls back to that checkout's own
toplevel, never the first listed worktree, and adds no new reason or exit value. `session-resume.sh`'s
metadata-branch hint reads the same root. `guard-arm.sh`'s skip-trace log, `automate-trail.sh sweep` and
`janitor-report.sh` read the run root's `.supervisor/`, lane table and `-lanes/` folder, while still listing
every worktree and keeping git-object work (branch list and delete, `worktree remove`, the `<primary>-*`
sibling scan) on the primary. `sweep` reads `worktrees.log` from both the primary and the run root.
`notify-desktop.sh`, `send-telemetry.sh`, `worktree-audit.sh` and `session-resume.sh` take their host-mode root
from `lw_run_root`; host mode's state dir does not depend on that root, so this changes nothing they write.
`host-mode.sh`'s gate key hashes `lw_repo_main` (repo identity), so the primary and its linked worktrees still
share one gate root. A run in the primary checkout behaves exactly as before. Behaviour changes: `meta-sync.sh`
run by hand from a linked worktree now syncs that worktree, not the primary (`--root` still overrides); and in a
bare-repo layout, where the first listed worktree is the bare directory, `lw_repo_main` fails and the host-mode
gate key falls back to each worktree's own path, so each worktree gets its own gate root where they used to
share one. New leg 18 in `loomwright/scripts/test-run-root.sh` fails if any file under `loomwright/scripts/`
other than `run-root.sh` reads the first entry. The replay of the incident and the five Touches scripts that
needed no change are in `docs/evidence/every-first-worktree-caller-run-root.md`. Known follow-up: the
`StopFailure` hook in `hooks.json` still reads the first entry inline for its host-mode `failures.log`.
