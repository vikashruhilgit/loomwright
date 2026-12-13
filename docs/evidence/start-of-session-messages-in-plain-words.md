# Evidence — start-of-session messages in plain words (Validation 2)

What a newly opened session in this checkout is shown at the top, after the change. Both captures were taken on
2026-12-13 (03:51 UTC) on branch `feature/start-of-session-messages-in-plain-words`, with subtask 1's commit
`29761348` checked out plus this change's working tree (the same tree this file is committed with). This checkout
has follow-up drafts waiting (357 drafts under `.supervisor/requirements/proposed/`, 332 of them follow-ups, the
oldest 46 days old), so the follow-up notice fires. Nothing below is hand-written except the prose and the
headings. The only edit to the output is path redaction: a home directory reads `/Users/<name>/`.

Environment: macOS, Claude Code 2.1.333, jq 1.7.1. The commands ran in this lane's own environment, which has
`LOOMWRIGHT_HOST_MODE=1` and a per-lane `LOOMWRIGHT_HOST_STATE_DIR` set (the hook then writes nothing in the
repo; its debounce markers go to that state dir). Two notices are absent from both captures, for reasons checked
after the captures: `bash loomwright/scripts/curation-status.sh nudge` printed nothing (no curation count past its
threshold), and the backlog reader (`automate-helpers.sh backlog --json --offline`, whose totals include
`"conflict":33`) took 18 s on this checkout's requirements tree, past the hook's 10 s
`LOOMWRIGHT_SR_BACKLOG_TIMEOUT` default, so the hook dropped it and wrote no marker. That is the fail-safe this
change keeps unchanged, not a wording problem. The other startup notices had nothing to report here.

Verdict: PASS for 2026-11-13-220041-start-of-session-messages-in-plain-words Validation 2

The quoted notices read as plain sentences, say what is waiting, and keep their commands:
`/backlog --state follow_up` and `followup-bundle` for the follow-up drafts, `proc-registry.sh list --scan`,
`proc-registry.sh reap` and `/janitor` for the background process.

## (a) A real fresh headless session started with the changed plugin

Run from the repo root. `--include-hook-events` makes the stream carry each hook's response event.

```text
$ claude -p --output-format stream-json --verbose --include-hook-events --plugin-dir loomwright "reply ok" < /dev/null > /tmp/ac7-stream.jsonl
$ echo $?
0
$ jq -r 'select(.type=="system" and .subtype=="init") | .plugins[] | select(.name=="loomwright") | "\(.source) \(.version) \(.path)"' /tmp/ac7-stream.jsonl
loomwright@inline 18.18.0 /Users/<name>/studio-work/loomwright-lanes/automate-2026-12-09-005520/L12/loomwright
$ jq -r 'select(.type=="result") | .result' /tmp/ac7-stream.jsonl
ok
```

The loaded loomwright is this checkout's copy (`loomwright@inline`), not an installed one. The session fired three
`SessionStart:startup` hook responses: one printing `{}`, one printing nothing, and the one carrying the
`session-resume.sh` envelope, which is this event:

```text
$ jq -c 'select(.type=="system" and .subtype=="hook_response" and .hook_event=="SessionStart" and (.stdout|length) > 3) | {type, subtype, hook_name, hook_event, exit_code, outcome, output}' /tmp/ac7-stream.jsonl | jq .
{
  "type": "system",
  "subtype": "hook_response",
  "hook_name": "SessionStart:startup",
  "hook_event": "SessionStart",
  "exit_code": 0,
  "outcome": "success",
  "output": "{\n  \"hookSpecificOutput\": {\n    \"hookEventName\": \"SessionStart\",\n    \"additionalContext\": \"**Background processes:** 1 need a look — 0 running longer than expected, 0 still running though the run that started them is gone or finished, 1 that look like the plugin's but are not in its process list. List them with `proc-registry.sh list --scan`; stop the plugin's own with `proc-registry.sh reap` (without --apply it only shows what it would stop), and the others with `/janitor`\\nFollow-up tasks from earlier reviews are waiting: 332 (written down for later, not started), the oldest 46 days old. See them with /backlog --state follow_up, then bundle the ones you want into a work item with followup-bundle\"\n  }\n}\n"
}
```

## (b) The hook script run directly

Run from the repo root right after (a), in the same environment.

```text
$ printf '{"source":"startup"}' | bash loomwright/scripts/session-resume.sh | jq -r .hookSpecificOutput.additionalContext
**Background processes:** 1 need a look — 0 running longer than expected, 0 still running though the run that started them is gone or finished, 1 that look like the plugin's but are not in its process list. List them with `proc-registry.sh list --scan`; stop the plugin's own with `proc-registry.sh reap` (without --apply it only shows what it would stop), and the others with `/janitor`
Follow-up tasks from earlier reviews are waiting: 332 (written down for later, not started), the oldest 46 days old. See them with /backlog --state follow_up, then bundle the ones you want into a work item with followup-bundle
```

Before this change the same two notices read
`**Background processes:** 1 item(s) need attention (0 overdue, 0 orphaned, 1 unregistered) — inspect with …` and
`automate: 332 follow-up drafts, oldest 46d — /backlog --state follow_up, then followup-bundle`.

## Not shown by these captures

The other startup notices (curation, finished-but-unfiled jobs, leftover worktrees, run history, merge watcher,
backlog) had nothing to report in this checkout at capture time, so their new wording is proven by
`loomwright/scripts/test-session-resume.sh` (each line pinned exactly, plus `(sb1)`–`(sb3)` for the 8000-character
startup bound with all eight notices firing at once, and `(sb4)`–`(sb6)` for its edges, including the last-resort
`... [truncated]` cut when the other notices alone pass the bound), not by this file.
