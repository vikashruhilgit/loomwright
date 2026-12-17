---
description: Work out selvedge.json for this app - a separate Bash+Read scout scans the repo and looks at the running app read-only, you are asked only what it could not find, and nothing is written before your yes
argument-hint: "[origin, such as https://staging.example.com]"
---

# /selvedge:setup

Works out the settings selvedge needs for this app: the first time, and as a checkup later. You
(the main thread) hand the looking to the `scout` subagent (tools: Bash and Read only), ask the
user the questions the CLI left open, show the one summary, and run the write only after a yes.
You never decide a setting and never write `selvedge.json` or `.selvedge/profile.json` yourself:
the `selvedge setup` CLI finds, decides and writes.

Origin (optional): `$ARGUMENTS`

## 1. Check the CLI and the argument

Check `command -v selvedge` first; when it finds nothing, tell the user to run
`<plugin dir>/bin/selvedge install-cli` and stop. Empty `$ARGUMENTS` is the usual case: the scan
finds the origin. Otherwise it must be one origin, exactly `scheme://host[:port]`; for anything
else print `usage: /selvedge:setup [origin]` and stop.

Run every `selvedge setup` command below at the repo root (`git rev-parse --show-toplevel`).

## 2. Spawn the scout

Use the Agent tool with `subagent_type: "selvedge:scout"`. Its prompt gives the repo root, the
origin when `$ARGUMENTS` named one, and, on a later pass (step 4), the session folder to continue
as well (give the origin again each time: a continued scan does not remember it). Nothing else:
it works from the CLI and the source, not from your reading of the code. Never do its work in the
main thread if the spawn fails: report the error and stop.

## 3. Read the open questions

Take `session:` from the scout's `SELVEDGE_SETUP_RESULT` block, then Read
`<session>/proposal.json` yourself: the open questions are its `questions` list, never the scout's
prose. Each is `{id, sentence, found, why, options, suggested}`; the one whose `id` is `write` is
the final confirmation (step 6), every other one is a setting question. If the block says
`stopped:`, report that reason and stop.

## 4. Ask what is open

- With no way to ask (a non-interactive session, or no question tool): ask nothing, record nothing and write nothing. Run `selvedge setup propose <session>`, print its output as it is (it ends with the open questions and the line `setup: needs_owner (<n> questions)`), and stop there.
- Ask each setting question yourself, one at a time, with your question tool: its `sentence`, then
  `found` and `why`, then the `options` in the order given (the first is the suggested answer),
  with room for the user's own value. The scout never asks; you never skip a question or answer
  one for the user, the suggested answer included.
- Record each answer as the user gave it, as one single-quoted argument:
  `selvedge setup answer <session> <id> '<value>'`. The value is the option chosen or the user's
  own value in the same form; the CLI refuses a value it cannot take (exit 2, nothing recorded)
  and names the form it wants: show that line and ask again.
- A `no` to `confirm_remote_origin` ends the run: say that nothing was requested from that origin
  and nothing was written, and stop.
- After an answer to `confirm_remote_origin` or `origin`, the app has not been looked at yet:
  spawn the scout again (step 2) with the session folder to continue, then repeat step 3 and this
  step for what is still open. At most two such extra passes; after that go on to step 5.

## 5. Show the summary

Run `selvedge setup propose <session>` again, after the last answer, and show its output as
printed: what was found (each with its evidence), what could not be checked, the proposed
`selvedge.json` or the proposed edits with their reasons, proposed hooks (text only: approving
stays with `selvedge env approve`), suggestions from past runs, and the answers given. This is the
one summary the user sees before anything is written; do not shorten or reword it. If its open
questions still hold a setting question, go back to step 4.

## 6. Write, only after a yes

Never by default:

- Ask before writing: ask the user once, with the `write` question's own sentence and its `found` line (what would be written).
- On an explicit yes, run `selvedge setup apply <session> --yes` and print what it prints (the
  files written, and a refusal as it is: do not retry a refusal with different arguments). Any
  other answer writes nothing: say so, and that running `/selvedge:setup` again starts over.

Hooks are never written by this command, a suggestion from past runs is never applied by it, and
nothing under `.selvedge/runs/` is touched.
