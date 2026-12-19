## AUTOMATE_QUEUE_ADD_JSON

The machine-readable output of `scripts/automate-queue.sh add <parent_runfile> --item <item>… --by owner --owner-command <cmd> --json`. That is the owner adding items to a live per-PR `--parallel N` run's `## Queue` (requirement `parallel-automate/26`, Studio decision D157). The protocol is `skills/automate-loop/lanes.md` §"Adding items to a live run", and the script's header is the code-level authority. A host shows this object and never parses the run file to learn what was added.

> **Not a hook-validated result block.** This is a script's stdout. No hook validates it.

**All or nothing.** If any item is refused, `added` is `[]`, every refusal is listed, the run file is byte-unchanged, and the exit is 3. Otherwise every item is added and the exit is 0. A usage error (exit 2) prints text, not this object.

**Versioning.** `schema_version: 1`. A new key is additive and keeps the version (`schema-versioning.md`). A client must ignore keys it does not know.

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `run_id` | string | The run id (the run file's name without `.md`). `""` when the file is not a run file |
| `added` | array | One `{item, fill, reason}` per added item, in the order given. `[]` on a refusal |
| `added[].item` | string | The row as written in `## Queue` (a path relative to the checkout) |
| `added[].fill` | string | `start` when the dry fill would start it now, else `wait`. It is advice. The coordinator's next fill decides |
| `added[].reason` | string | `can start at the next fill`, or the planner's own first `wait` reason (`plan-waves --fill`), as its kind followed by its fields. For an added item that is one of `depends <item>`, `blocked <why>`, `full <N>`, `alone_other <item>` (a running or earlier item declared `## Touches` unknown, so it runs alone) or `conflict <item> <path> <provenance> …`. The add's own checks rule out `depends_missing` and `alone`. A client shows a kind it does not know as it is |
| `refused` | array | One `{item, code, words}` per refusal. `[]` on success |
| `refused[].item` | string | The item as given, or `run` for a refusal of the whole call |
| `refused[].code` | string | One of `not_a_run_file`, `run_not_live`, `not_parallel`, `wave_run`, `owner_command_missing`, `run_busy`, `no_items`, `item_missing`, `plan_doc`, `abandoned`, `already_done`, `not_ready`, `in_this_run`, `in_other_run`, `no_touches`, `no_depends_on`, `duplicate` or `plan_breaks`. A client shows an unknown code's `words` as they are |
| `refused[].words` | string | Plain words for the owner, with the next step where there is one |
| `limit` | object \| null | `{value, processed, unchecked_after, past_limit}` on success, else `null`. `value` is the run's `--limit`, or `null` when none is set. `processed` counts the checked-off rows, and `unchecked_after` counts the rows still to do after the add. `past_limit` is how many added items will not start in this run unless the limit is raised |
| `woke` | string \| null | The last line `automate-auto-resume.sh fire … --trigger queue_added` printed (`auto-resume: queue_added — resumed the coordinator …` or `auto-resume: held — …`). `null` on a refusal |
