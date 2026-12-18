# Evidence — park notices say why in plain words (Validation 3)

What the owner is shown when an `/automate` item stops on a park code, after this change, taken from the shipped
scripts. Both captures were taken on 2026-12-17 on branch `feature/park-notices-say-why-in-plain-words` (base
`ef8f708b`), with this change's working tree, the same tree this file is committed with. Nothing below is
hand-written except the prose, the headings and the `<runfile>` / `<scratch>` placeholders that stand for a
scratch path.

Environment: macOS, jq 1.7.1, no network (the scratch run stubs `gh`).

Verdict: PASS for 2026-11-13-220042-park-notices-say-why-in-plain-words Validation 3

The raw `PARK:` line is unchanged and still printed in full, under the new plain sentence. The park instruction
gains a `why` holding that same sentence; its `message` and every other key are what they were. The
`awaiting_merge` notification text keeps its existing words and adds the sentence at the end; the payload sent to
`notify-desktop.sh` also carries the sentence as `why`, and when the whole text would pass that script's
200-character cap the desktop banner shows the sentence first, so the cap trims the route instead of the reason.

## (i) A real merge-gate park, rendered by park-plain.sh

A `ctx.json` that carries a key only the gate may compute (`high_risk`) makes the shipped `gate-eval` park first,
before any network read.

```text
$ printf '{"drain_result":"READY","termination_reason":"converged","ready_sha":"028cbed6b8e3588f93731d6b862f0bc334de1d96","high_risk":false}\n' > <scratch>/ctx.json
$ L="$(bash loomwright/scripts/automate-helpers.sh gate-eval https://github.com/example-owner/example-repo/pull/1 <scratch>/ctx.json --root <scratch>)"; echo "exit=$?"
exit=0
$ printf '%s\n' "$L"
PARK: ctx_carries_gate_owned_key
$ bash loomwright/scripts/park-plain.sh "$L"; echo "exit=$?"
The automatic merge was handed a ready-made answer to a safety check it must always work out itself, so it refused to merge; this points to a fault in the run's own records, not in your change, so review the pull request and merge it yourself if it looks right.
PARK: ctx_carries_gate_owned_key
exit=0
```

Line 1 is the code's sentence from `loomwright/skills/plain-language/park-reasons.json`; line 2 is the input,
verbatim.

## (ii) The owner-facing park instruction from the driver at its GATE step

The shipped `automate-next-step.sh` was driven from a READY drain report to its GATE park in a scratch checkout
built the way the next-step suite builds one: the `gate-eval-unprotected-branch-park` golden case's run file,
tree and setup in a fresh `git init` repo; `gh` stubbed from that case's table; the merge watcher, notify and run
lock replaced by a recorder through `NEXT_STEP_WATCH_CMD` / `NEXT_STEP_NOTIFY_CMD` / `NEXT_STEP_LOCK_CMD`; the
claim scope and the usage budget off, as in the suite. The driver ran from a scratch `scripts/` directory whose
entries are symlinks to the real scripts, except `automate-helpers.sh`, a stub that prints the park line from (i)
for `gate-eval` and passes every other subcommand to the real helper. `park-plain.sh` is the real one, reached
through its symlink.

```text
$ automate-next-step.sh <runfile> --inline-phases --non-interactive --result '{"drain_result":"READY","termination_reason":"converged","ready_sha":"028cbed6b8e3588f93731d6b862f0bc334de1d96"}'
exit=0
{
  "do": "park",
  "step": "park",
  "run_id": "automate-2026-10-13-181331",
  "item": ".supervisor/requirements/automate-followups/39a-sweep-and-janitor.md",
  "pr": "https://github.com/vikashruhilgit/loomwright/pull/555",
  "coordinator_model": "session",
  "status": "paused",
  "pause_reason": "awaiting_merge",
  "pending_decisions": 1,
  "message": "parked awaiting_merge",
  "why": "The automatic merge was handed a ready-made answer to a safety check it must always work out itself, so it refused to merge; this points to a fault in the run's own records, not in your change, so review the pull request and merge it yourself if it looks right."
}
```

`why`, verbatim:

```text
The automatic merge was handed a ready-made answer to a safety check it must always work out itself, so it refused to merge; this points to a fault in the run's own records, not in your change, so review the pull request and merge it yourself if it looks right.
```

`message`, verbatim (unchanged by this change):

```text
parked awaiting_merge
```

The run file's park line, unchanged in form:

```text
- 2026-12-17T15:52:43Z parked awaiting_merge https://github.com/vikashruhilgit/loomwright/pull/555 — gate-eval PARK: ctx_carries_gate_owned_key; 1 dismissed decision(s) pending
```

The recorded `awaiting_merge` notification (`notify <kind> <runfile> <message>`): today's words, then
` — <sentence>`.

```text
notify awaiting_merge <runfile> PR https://github.com/vikashruhilgit/loomwright/pull/555 ready to merge — /automate parked awaiting_merge for .supervisor/requirements/automate-followups/39a-sweep-and-janitor.md — The automatic merge was handed a ready-made answer to a safety check it must always work out itself, so it refused to merge; this points to a fault in the run's own records, not in your change, so review the pull request and merge it yourself if it looks right.
```

The driver printed nothing on stderr.

## (iii) The desktop banner, rendered by the real notify-desktop.sh

The payload `ns_notify` sends for the notification in (ii) (`notification_type: automate_park`, the recorded
message, and the sentence as `why`), piped into the shipped `notify-desktop.sh` from a scratch directory with
`osascript` replaced by a stub on `PATH` that records its arguments (`LOOMWRIGHT_NOTIFY_CLICK=off`, debounce off).
Re-captured 2026-12-18 after the character-boundary cut fix (byte-identical to the 2026-12-17 capture: this
sentence's cut point is ASCII), on the same tree this file is committed with.

```text
$ printf '%s' "$PAYLOAD" | bash loomwright/scripts/notify-desktop.sh; echo "exit=$?"
exit=0
$ cat <scratch>/banner.log
-e display notification "The automatic merge was handed a ready-made answer to a safety check it must always work out itself, so it refused to merge; this points to a fault in the run's own records, not in your change, so ..." with title "Claude Code" sound name "Glass"
```

The Linux path (a stub `uname` printing `Linux`, `DISPLAY=:0`, `notify-send` replaced by the same recording stub)
hands `notify-send` the same body:

```text
-a Claude Code Claude Code The automatic merge was handed a ready-made answer to a safety check it must always work out itself, so it refused to merge; this points to a fault in the run's own records, not in your change, so ...
```

The same payload without its `why` field (what the banner showed before the review fix; it is also what any
message without a matching `why` still shows) cuts the sentence after three words:

```text
-e display notification "PR https://github.com/vikashruhilgit/loomwright/pull/555 ready to merge — /automate parked awaiting_merge for .supervisor/requirements/automate-followups/39a-sweep-and-janitor.md — The automati..." with title "Claude Code" sound name "Glass"
```

The next-step suite's B20e leg drives the driver itself to this park with the recorder unset and asserts the
banner opens with the sentence; `test-notify-desktop.sh` P1-P6 pin the rule on both notifier paths (only `automate_park`,
only over the cap, only when the message ends with its `why`; the reordered body is cut on a character boundary,
so a `why` that puts the joining em-dash across the cut still reaches the banner as valid UTF-8).

## Honest limits

- (ii) stubs `gate-eval` and `gh`; it does not merge or read a real pull request. (i) is the real `gate-eval`, and
  the next-step suite's B20a leg runs the real `gate-eval` (stubbed `gh`) to its `unprotected_branch` park with the
  same result shape.
- The `/automate` driver's summary (showing `why` first, the `message` under Details) is model behaviour that
  `commands/automate.md` instructs; no live `/automate` session was run for this capture.
- The lane pane (`/lanes`) still shows only the park code; it is a sibling plugin and outside this change.
- A sentence longer than the banner cap fills the whole banner, so the pull request link and item path are
  then not on the banner; they stay in the run's progress record and the `/automate` summary.
