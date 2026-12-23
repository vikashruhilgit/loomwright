<!-- bump: patch -->
Supervisor's pre-flight sync no longer fails a per-PR lane on the owner's append files
The owner's `append_files` (automation profile, 18.33.0) let the fill planner and the lane scope re-gate start two
items that share only files many items append to, but Supervisor Phase 1.5 PRE-FLIGHT SYNC inside the lane still
counted an open PR on such a file as an OVERLAP and, under `--non-interactive`, failed the lane closed with
`preflight_overlap_detected` and no PR (run automate-2026-12-17-202218 lane L16: #1282 on `capabilities.json`, #1280
on `ARCHITECTURE_CONTRACTS.md`, both listed). The preflight report now carries `overlaps` (each overlapping commit or
PR with the paths it shares), and `supervisor-next-step.sh preflight-route` records `preflight_clear` when every one of
those paths is an append file, read through the new read-only `automate-lanes.sh lane-append-files` by the same rule
the other two gates use (a lane of a `wave_mode: off` run). Any other shared path, a wave run, no list, an unreadable
profile, a checkout that is not a lane, or a report with no `overlaps` keeps the fail-closed park, and SUPERSEDED is
never exempt. A real conflict in an append file is still caught when the second PR catches up with the base. Release
PRs get no special case: their version files are a real conflict for a branch that edits them, and their
`capabilities.json` is covered once the owner lists it.
