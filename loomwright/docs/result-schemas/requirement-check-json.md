## REQUIREMENT_CHECK_JSON

The one object `scripts/requirement-check.sh tally --json` prints: how the trial of the check before planning is going in this repository. A host shows it as it is and scores nothing. Declared as the `requirement-check` report in `docs/cockpit.json`.

> **Not a hook-validated result block.** A script's stdout. No hook validates it.

**Counts and status only.** Never verdict text, a requirement's name or a hole: a hole may not be fixed yet.

**Read-only, fail-SAFE.** Exit 0 always with `--json`. It reads the trial's setting and records under the user's home and the checkout's `origin`; no network, no model, no write. A count is made fresh on every call.

**Versioning.** `schema_version: 1`. A new key is additive (`schema-versioning.md`); ignore keys you do not know.

**Trial off is not zero.** With `trial: "off"` the counts are those of records made while it was on. When there are none, show that it is off, not a row of zeros.

| Key | Meaning |
|---|---|
| `status` | `ok` \| `unavailable` (no `origin` that names a repository, or the script lacks what it needs) \| `unreadable` (the records could not be read). When it is not `ok`, `schema_version` and `status` are the only keys |
| `repo` | `owner/repo` in lower case |
| `trial` | `on`, `off`, or `unreadable` when the setting cannot be read; then the trial does not run |
| `finished`, `answer` | `answer` is `null` until the trial has enough marks, then `passed`, `did not pass` or `not enough evidence`. A practical bar for a small sample, not a measured accuracy |
| `judged`, `marked`, `waiting` | Requirements with a verdict, those the owner has marked, and those whose newest verdict still waits for a mark |
| `stops_right`, `stops_wrong`, `misses` | The owner's marks: a `stop` that was right or wrong, and a hole the check did not see |
| `not_checked`, `invalid`, `unreadable` | Requirements the check could not judge, answers that broke its rules, and record files that could not be read |
| `needed_items`, `needed_stops`, `ends_at` | What is still missing for an answer, and the number of marks at which it ends as `not enough evidence` |
| `count_started_again` | The instructions or the model of the check changed, so older verdicts no longer count |
| `instructions_version`, `model` | The check these counts belong to |
