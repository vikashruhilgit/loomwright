## LOOP_EVIDENCE_JSONL

What `scripts/build-loop-evidence.sh --jsonl` prints (cockpit report `loop-evidence`): one line per finished run, then summaries. The script's header is the code-level authority; how a run file is read is in `scripts/run_endings.py`'s.

> **Not a hook-validated result block.** A script's stdout. No hook validates it, and nothing in a run reads it.

**Read-only and fail-SAFE.** It writes nothing and always exits 0. What it could not read is in the `data_quality` notes.

**What a run is.** One item worked on in one `/automate` run file, once that file says it is finished; or one `session_end` of a session outside `/automate`. A parallel lane's item counts in the lane only. A run that is in both a run file and a session log is one run, and so are two finished runs that name one PR.

**Unknown is never 0.** A value nobody recorded is `-` or `insufficient_data(<why>)`. Every value of a `run` or `era_bucket` line is text. Lines and keys are additive: a client must ignore the ones it does not know.

| `type` | Holds |
|---|---|
| `run` | One finished run (below) |
| `era_bucket` | Sums over the runs of one era: `runs`, `landed`, `clean`, `durable`, `avg_heal_iterations`, `avg_review_rounds`, `fix_cycles`, `class_mix`, `advisory_tokens`. `<name>_known` is how many runs have an answer (the share's denominator); `<name>_runs` is how many runs an average or a sum is from |
| `run_endings` | How the runs in the run files ended (below). Absent without run files or `python3` |
| `meta` | `heal_signal_trend`, `rubric_column` |
| `data_quality` | `notes`: what was missing or could not be read |

### A `run` line

| Key | Meaning |
|---|---|
| `run` | The run's name: its session log's `task_id`, else `<run id>:<item file>` |
| `landed` | `yes` (a landing commit is in history), `yes(run_file)` (the run file says the PR merged and no commit here names it, as for a lane that merged through a wave), `no(not_in_history)` (a session outside `/automate` only), `insufficient_data(no_pr_url)`, `insufficient_data(no_merge_record)`, or `insufficient_data` alone (a session outside `/automate` whose git history could not be read) |
| `clean` | `yes`, `no (<signals>)`, or `insufficient_data(no_postmortem)`; `insufficient_data(fix_rounds_not_recorded)` is 0 review rounds with no record of repairs either way |
| `durable` | `yes`, `no (<commit>)`, `pending(<14d)`, `insufficient_data`, or `-` when it is not known to have landed |
| `cheap` | `real:<n>t`, `proxy:<n>B`, or `insufficient_data`. Only a session log has it |
| `heal_iterations`, `fix_cycles`, `rubric_score` | From the session log, else from the run's result files when they are about its PR |
| `review_rounds`, `classes` | From `postmortem/results.jsonl` |
| `era`, `version` | From the log's `plugin_version`, else `date_fallback:<day>` |
| `run_id`, `item`, `pr`, `ended_at` | From the run file. All but `pr` are `-` for a session outside `/automate` |
| `source` | `run_file`, `log` or `run_file+log` |
| `ending` | `merged` (the run file says so) or `done` (the item is checked off and no merge is stated) |

### The `run_endings` line

| Key | Meaning |
|---|---|
| `run_is` | What a run is, in words |
| `finished`, `merged` | Finished runs from the run files, and those whose file says the PR merged |
| `not_finished` | Runs by the file's own word: `abandoned`, `skipped`, `paused`, `waiting` (its PR is parked for the owner), `running`, `not_done` (the file is closed and the item is not checked off) |
| `never_picked` | Queue rows no run worked on: `abandoned`, `skipped`, `queued` |
| `counted_once` | Finished runs left out because another one has their PR or item |
| `sessions_of_unfinished_runs` | Session log endings that belong to a run its file does not call finished. They are not runs here |
| `run_files`, `run_files_without_dated_pick`, `unreadable_run_files`, `unreadable_result_files` | How much was read. An early file without times on its lines counts by its Queue rows |

### Limits

- A lane still working has its run file in its own clone, so it appears here after its close-out.
- A run file keeps one result file, so of a run with several items only the last one has self-review and repair rounds without a log.
- `clean` and `durable` are heuristics; the script's header says how each is found.
