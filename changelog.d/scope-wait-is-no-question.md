<!-- bump: minor -->
A lane waiting after Serialize reads as waiting, never as an owner question
`lane-status` names the wait on the lane's line (`scope_hold (L9 waits for L8 (Serialize): no owner question — …)`),
`--json` carries `scope_wait: {after, ready}`, the `--inbox` `scope_wait` row says there is no owner question and
names the coordinator's next step, the same `serialize` re-run, "now" once the awaited lane reads ready_for_release,
and `lane-scope-check` prints a `waiting —` line first. `lanes.md` step 8a says a serialized lane is not re-gated. A
coordinator that saw only `scope_hold` for a waiting lane re-gated it and asked the owner AUT-DRIFT while the step was
the serialize re-run (run automate-2026-12-09-005520).
