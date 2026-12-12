<!-- bump: minor -->
A lane waiting after Serialize reads as waiting, never as an owner question
`lane-status` names the wait on the lane's line (`scope_hold (L9 waits for L8 (Serialize): no owner question — …)`),
`--json` carries `scope_wait: {after, ready}`, the `--inbox` `scope_wait` row says there is no owner question and
names the coordinator's next step, the same `serialize` re-run, "now" once the awaited lane reads ready_for_release or closes out,
and `lane-scope-check` prints a `waiting —` line first. `lanes.md` step 8a says a serialized lane is not re-gated. A
coordinator that saw only `scope_hold` for a waiting lane re-gated it and asked the owner AUT-DRIFT while the step was
the serialize re-run (run automate-2026-12-09-005520).
An awaited lane already closed out after its merge (`awaiting_go`, or status `done` with no park) reads ready, and `lane-scope-decide … serialize` takes it like a merged one, so a serialized lane never waits on a state that cannot come. The plain `lane-status` line gives a short form; `--json` `reason` keeps the full sentence.
`lane-scope-decide … serialize` prints its integrate merge as `git -C <lane> merge --no-ff <sha> -m "<msg>"`, one command to run as it is, never a bare `git merge` "in <lane>": coordinators chained `cd <lane> &&` onto the bare form and a host gate that refuses chains refused it every time (Studio, events 112263 and 112543).
