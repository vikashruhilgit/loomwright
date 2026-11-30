<!-- bump: patch -->
A finished run's stale running state.md no longer gates publishes across the repo
One dead worktree whose `.supervisor/state.md` still read `running` denied every unknown-target publish from every
worktree of the repo until someone hand-edited the file (#1048). Two causes, both fixed. The PostToolUse
re-projection hook looked for `session_end` only in the log's last 20 lines, so rows a later drain appended pushed
it out of view; it now reads the last line naming `session_end` or `subtask_complete` across the whole log. The
SessionEnd close-out exited without re-projecting when the log already ended in `session_end`; it still appends
no second one, but now re-projects, so a projection the projector skipped under a held `.state.lock` is no longer
lost. The finalize-publish guard no longer reads another worktree's `running` state.md as a live run on its face
when only the repo-wide walk reaches it: such a root is passed as stale only when no `/automate` spawn is pending
there, `run-lock.sh` shows no live holder (a TTL-only lock inside its lease counts as alive), and its own log ends
in `session_end` or every sign of activity is older than `LOOMWRIGHT_STALE_RUN_SECONDS`. Anything the guard
cannot read stays live and the deny is unchanged; the session's own run root and every known publish target are
judged exactly as before, and each stale root passed prints one `finalize_publish_guard: stale run at <root>`
line on stderr. Evidence, costs and the re-run repro: `docs/evidence/stale-running-state-not-live.md`.
