<!-- bump: minor -->
A read-only fill-plan report gives every queued item of a parallel run its current reason
`scripts/automate-lanes.sh lane-fill <parent_runfile> --json`, published as the cockpit report `fill-plan`
(args `lane-fill <runfile> --json`, `needs_input: ["runfile"]`), prints ONE object (docs/result-schemas/lane-fill-json.md,
schema_version 1) computed now from the run's lane-status document and the planner, never from the `<run_id>.fill.json`
record that went stale between fills (run automate-2026-12-17-202218: a host showed 1 of 5 lanes running while 3 ran,
and 12 of 17 queued items had no reason). It carries `running` and `max`, the free-slot rows exactly as `--write`
records them, and one row per unchecked `## Queue` item, in Queue order, with its kind, plain-words text, fix, its own
lane and the other lane the reason names (`companion_lane`). Items the planner reached only after every slot was taken
get a second reading, the new `plan-waves --fill --each`, that checks each one alone against the running and starting
items, so their reason is a shared file, missing Touches, or the new kind `no_free_slot`. It writes nothing, and every
refused or unreadable source gives `status: "unknown"` with a reason, exit 0. The cockpit contract gains an optional
report `needs_input` (the action placeholder rule; `test-cockpit-reports.sh` fills `<runfile>` with a seeded run file).
