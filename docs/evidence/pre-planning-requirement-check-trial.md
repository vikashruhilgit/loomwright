# Evidence: the record-only trial of a pre-planning requirement check

Requirement: `2026-12-29-205031-pre-planning-requirement-check-runs-as-a-record-only-trial`.

## Validation 4: a real verdict, shown and marked

Run on 2026-12-30 with this branch's plugin at `f0fdf92c` (`claude -p --plugin-dir`), in the owner's test repository
`vikashruhilgit/studio-sandbox`, at the owner's request. It used two dummy requirements written for this run, one of
them with a deliberate hole, so nothing below describes a real open problem.

- **Turning it on:** the owner asked for the trial to be turned on in that repository; the agent ran the command.
- **Planning:** one real, non-interactive `/launch-pad` run on the requirement with the hole. Launch Pad started the
  check itself, saved its brief as usual, and printed the reminder line. The `stop` stopped nothing.
- **Second verdict:** the harmless requirement was judged by calling `requirement-check.sh start` directly.
- **The marks:** the owner answered both questions, `Right` and `All right`; the agent saved those answers.

Verdict: PASS for 2026-12-29-205031-pre-planning-requirement-check-runs-as-a-record-only-trial Validation 4

```text
$ requirement-check.sh on --confirm
The requirement check trial is on for vikashruhilgit/studio-sandbox. Launch Pad sends each requirement file it plans from to claude-opus-5-6 once and records the verdict; nothing is stopped.

$ claude -p --plugin-dir <this branch>/loomwright '/loomwright:launch-pad goal: ".supervisor/requirements/2026-12-30-trial-dummy-project-greeting-hook.md" --non-interactive'
Requirement check trial: 2 verdicts wait for your mark: /backlog --trial
  status: saved

$ requirement-check.sh list      (holes and questions shortened here)
399c2a917bbd0cb1  go  mark: none  ".supervisor/requirements/2026-12-30-trial-dummy-whisper-help.md"
d0c9ef0e37a1f3c6  stop  mark: none  ".supervisor/requirements/2026-12-30-trial-dummy-project-greeting-hook.md"
  quote: "The value is run with `eval` before the greeting is printed, without asking, in unattended runs too."

$ automate-helpers.sh backlog    (last line of the board, before the marks)
Requirement check trial: 2 judged, 0 marked (0 stops right, 0 stops wrong, 0 misses). Still needed: 20 more marked, 5 more marked stops (at 40 marked it ends as not enough evidence). 2 verdicts wait for your mark: /backlog --trial

$ requirement-check.sh mark right <id> --confirm      (one call for each verdict)
marked d0c9ef0e37a1f3c6: right
marked 399c2a917bbd0cb1: right

$ automate-helpers.sh backlog    (last line of the board, after the marks)
Requirement check trial: 2 judged, 2 marked (1 stop right, 0 stops wrong, 0 misses). Still needed: 18 more marked, 4 more marked stops (at 40 marked it ends as not enough evidence).
```

What this shows: the real model call works with these flags, a live Launch Pad session starts it, and a mark is saved and
counted. What it does not show:

- That the check is good at finding holes. One of the two dummies had an obvious hole; the trial itself answers that later.
- The `/backlog --trial` questions in a live session. The board line came from the script that `/backlog` prints, and the
  owner was asked the same two questions outside that command.
- `/automate` printing the reminder line at a real stop.

## What the automated tests show, and what they do not

`loomwright/scripts/test-requirement-check.sh` covers the script with a stand-in for the `claude` command and a
temporary home folder, and checks that the prompts name the calls. `test-automate-helpers.sh`'s `18-backlog` part
checks that the board ends with the script's own trial line. No test calls a real model, and none shows that a live
Launch Pad session follows its instruction to start the check. Only the run above shows that.

## Honest limit: what the model sees besides our text

Loomwright sends the call two things: the requirement and the check's instructions. The call has no tools, no MCP
servers and no project text. The `claude` command itself still adds its own note to every call: the temporary working
folder, the date, the account's email address and general advice on handling files. This was probed on 2026-12-29 with
CLI 2.1.358 on Haiku. The flags `--exclude-dynamic-system-prompt-sections` and `--restricted`, and the variable
`CLAUDE_CODE_DISABLE_ATTACHMENTS=1`, do not remove it. `CLAUDE_CODE_SIMPLE=1` cannot be used, because with it the
command does not read the login.
