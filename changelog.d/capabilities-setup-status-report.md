<!-- bump: minor -->
Cockpit: setup-status report and setup-base-branch signal
`capabilities.json` now publishes a `setup-status` report (`scripts/setup-status.sh --json`, one row per `/setup`
module) and a `setup-base-branch` signal that fires when the base-branch row's `state` is not `done` and resolves to
`/setup base-branch`, so a host can show a setup gap and offer the step that fixes it. RFC 6901 addresses
`modules[]` by position, so the signal reads `/modules/9/state`; `test-build-capabilities.sh` runs
`setup-status.sh` and pins that row to `base-branch`, so a reorder of the `/setup` module table fails CI instead of
pointing the signal at another module. `test-cockpit-reports.sh` now resolves `check.fields` and signal pointers
the RFC 6901 way, so a numeric segment indexes an array, and `CAPABILITIES_CONTRACT.md` drops its "no `setup`
section yet" note.
