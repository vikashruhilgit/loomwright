# wave-title fixture

Live inputs from `/automate` run `automate-2026-12-09-005520` (2026-12-08 → 16), read by `test-wave-build.sh` W15.

- `automate-2026-12-09-005520.lanes`: the lane table's L13–L17 rows (lane paths replaced by `<lanes>/<lane>`).
  L13–L15 were wave 5 (PR #1192), L16–L17 wave 6 (PR #1206).
- `automate-2026-12-09-005520.md`: the run file as wave 6 was being built: its `## Current` still read
  `- wave: 1` (written before current-wave renumbered re-plans), and `## Progress` held the five `wave built:`
  lines of waves 1–5, copied verbatim.

Both PRs came out titled with `re/2026` ids, and #1206 as "Wave 1".
