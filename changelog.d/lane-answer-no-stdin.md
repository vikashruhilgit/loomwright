<!-- bump: minor -->
lane-answer takes the answer as a flag, so a host that refuses pipes can answer a lane
`lane-answer <lane_dir> <tool_use_id|scope_hold> --answer <label>` (question "0"; `--note-file <path>` adds the note) and
`--answers-file <path>` (the same JSON stdin took) give the answer without a pipe, here-string or redirect. Stdin still
works when neither flag is given. A host whose command gate refuses every pipe could not answer any lane before (Studio,
run automate-2026-12-09-005520, events 112425 and 112428). `lanes.md` and the `--inbox --json` contract now name the
flag forms first.
`phase-answer` (a fresh phase session's relayed question) takes the same `--answer` / `--note-file` / `--answers-file`
flags, and the driver's fresh-phase `then` now names `--answer` instead of a stdin pipe. An empty `--answers-file` or `--note-file` path, or an empty note file, is refused instead of falling back to
stdin or reading as no note.
