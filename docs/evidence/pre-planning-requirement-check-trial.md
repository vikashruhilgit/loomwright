# Evidence: the record-only trial of a pre-planning requirement check

Requirement: `2026-12-29-205031-pre-planning-requirement-check-runs-as-a-record-only-trial`.

## Status of Validation 4: owed by the owner, not done

`requirement-check.sh` has not judged a real requirement yet, and the trial has not been turned on. This file therefore
carries no pass verdict, and the pull request waits for one, with auto-merge on as well. An agent must not do these
steps: turning the trial on and marking a verdict are the owner's.

What the owner still has to do, in a session of their own, outside an `/automate` run (inside one the script refuses
to switch the trial or to save a mark):

1. Turn the trial on for this repository: `/backlog --trial on`.
2. Run one real `/launch-pad` from a requirement file, for example
   `/launch-pad goal: .supervisor/requirements/<file>.md`. The check runs in the background and stops itself after two
   minutes at the latest.
3. Run `/backlog` and look at its last line, the trial line.
4. Mark the verdict: `/backlog --trial`. Then run `/backlog` again: the line's numbers must have changed to match.
5. Paste the output of steps 1 to 4 under "Output of the owner's run" below, inside one code fence. If a
   recorded hole is not fixed yet, leave its text out, because this file is public.
6. When that output is as expected, add the verdict line directly above that code fence, at the start of a line and
   outside any fence. The merge gate counts the line only when the fenced output comes after it.

The verdict line reads `Verdict: PASS for 2026-12-29-205031-pre-planning-requirement-check-runs-as-a-record-only-trial Validation 4`.
It means: the owner turned the trial on, one real Launch Pad run recorded a verdict, `/backlog` showed it, and the
owner's mark was saved. It does not say that the check is good at finding holes; the trial itself answers that later.

### Output of the owner's run

Not run yet. The owner replaces this paragraph with two things, in this order: first the verdict line, then directly
under it the code fence with the output of steps 1 to 4.

## What the automated tests show, and what they do not

`loomwright/scripts/test-requirement-check.sh` covers the script with a stand-in for the `claude` command and a
temporary home folder, and checks that the prompts name the calls. `test-automate-helpers.sh`'s `18-backlog` part
checks that the board ends with the script's own trial line. No test calls a real model, and none shows that a live
Launch Pad session follows its instruction to start the check. Only the owner's run shows that.

## Honest limit: what the model sees besides our text

Loomwright sends the call two things: the requirement and the check's instructions. The call has no tools, no MCP
servers and no project text. The `claude` command itself still adds its own note to every call: the temporary working
folder, the date, the account's email address and general advice on handling files. This was probed on 2026-12-29 with
CLI 2.1.358 on Haiku. The flags `--exclude-dynamic-system-prompt-sections` and `--restricted`, and the variable
`CLAUDE_CODE_DISABLE_ATTACHMENTS=1`, do not remove it. `CLAUDE_CODE_SIMPLE=1` cannot be used, because with it the
command does not read the login.
