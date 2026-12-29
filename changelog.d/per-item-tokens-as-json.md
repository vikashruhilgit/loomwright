<!-- bump: minor -->
feat(tokens): the per-item token table can be read as JSON, and one lookup finds a run's sessions
`read-token-ledger.sh --per-item <run> --json` prints the per-item token table as one versioned object: the same
windows and numbers, and a word with empty numbers where the table prints "not recorded" or "no transcripts", never 0.
The way from a run file to its sessions, transcripts and session logs now lives in one place, `run_sessions.py`,
for every report to share. It also finds the session logs of runs that worked in another checkout or a parallel
lane, so the JSON form can show build and self-review figures that the table reports as not recorded. The table
itself is unchanged.
