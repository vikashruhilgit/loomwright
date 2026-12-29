# Evidence: the record-only trial of a pre-planning requirement check

Requirement: `2026-12-29-205031-pre-planning-requirement-check-runs-as-a-record-only-trial`.

## Status of Validation 4: owed by the owner, not done

`requirement-check.sh` has not judged a real requirement yet, and the trial has not been turned on. This file therefore
carries no pass verdict, and the pull request waits for one, with auto-merge on as well. An agent must not do these
steps: turning the trial on and marking a verdict are the owner's.

What the owner still has to do. The installed plugin does not have this feature until the pull request merges, so all of
steps 1 to 4 happen in one session that loads the plugin from this branch:

0. Wait until no `/automate` run is working in your main checkout of this repository (parked is fine). Use that
   checkout, because the requirement files are not in git and a new clone has none. In a new terminal window, go to its
   top folder and run:

   ```bash
   git fetch origin
   git checkout feature/pre-planning-requirement-check-trial
   git pull --ff-only
   claude --plugin-dir "$PWD/loomwright"
   ```

   Do not type the next steps in a session an `/automate` run started: there the trial cannot be switched or marked.
1. Turn the trial on for this repository: `/loomwright:backlog --trial on`. The answer must say that the trial is on for
   `vikashruhilgit/loomwright`. If the command does not know `--trial`, the session did not load this branch: redo step 0.
2. Pick a requirement file that exists (`ls .supervisor/requirements` shows them) and run
   `/loomwright:launch-pad goal: ".supervisor/requirements/<file>.md"` with its real name. With a path that does not
   exist nothing is checked. The check runs in the background and stops itself after two minutes at the latest.
3. When Launch Pad has ended and those two minutes have passed, run `/loomwright:backlog` and look at the board's last
   line, the trial line. It must say that a verdict waits for your mark. If it counts the requirement as `not checked`,
   repeat step 2 with the same file; if as `invalid`, repeat it with another file.
4. Run `/loomwright:backlog --trial` and answer its question with anything but `Skip`. Then run `/loomwright:backlog`
   again: the trial line must count one more marked than in step 3.
5. In this file, replace the paragraph under "Output of the owner's run" below with one code fence that holds: the answer
   of step 1, the command of step 2, the trial line of step 3, and the report and the trial line of step 4. Leave out the
   rest of the board. This file is public: if a recorded hole is not fixed yet, leave out its text, and the
   requirement's name too if that gives it away.
6. Only when every step went as described, add the verdict line directly above that code fence, at the start of a line
   and outside any fence. The merge gate counts the line only when the fenced output comes after it.
7. Commit this file on this branch and push it. The merge gate reads the pushed file, not the one on your disk.

The verdict line reads `Verdict: PASS for 2026-12-29-205031-pre-planning-requirement-check-runs-as-a-record-only-trial Validation 4`.
It means: the owner turned the trial on, one real Launch Pad run recorded a verdict, `/backlog` showed it, and the
owner's mark was saved. It does not say that the check is good at finding holes; the trial itself answers that later.

### Output of the owner's run

Not run yet. The owner replaces this paragraph with two things, in this order: first the verdict line, then directly
under it the code fence with the output of steps 1 to 4 that step 5 names.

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
