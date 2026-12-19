# Remaining commands use plain language: live-report evidence

No live report was captured for this change. The change was built by a worker that may not start another Claude
Code session, so neither `/handoff` nor `/setup status` was run with this branch's plugin installed. This file
therefore carries no verdict line for requirement `2026-11-13-220045-remaining-commands-use-plain-language`
Validation 2. The owner earns that line by following §"How to capture the two reports" below.

What was checked without a live session (all from the repository root, on this branch):

- `bash loomwright/scripts/test-plain-language-eval.sh` passes. It now checks every `loomwright/commands/*.md` by
  glob, plus `loomwright/skills/agent-output/SKILL.md`, and skips only `agent-help`.
- Deleting the pointer line from `loomwright/commands/handoff.md`, from `loomwright/commands/product-owner.md`, or
  the older `**Final report:**` line from `loomwright/commands/janitor.md` makes that test print
  `FAIL: loomwright/commands/<file> lost its reference to skills/plain-language/SKILL.md` and exit 1, each tried
  in a scratch copy of the plugin.

## How to capture the two reports

1. Check out this branch and start a session in a repository that has some `.supervisor/` history (this one does),
   with the branch's plugin loaded, for example:

   ```bash
   claude --plugin-dir loomwright
   ```

2. Run `/loomwright:handoff`. Copy the opening of the final report, down to and including the `## Details`
   heading, into a fenced block under a new `## /handoff` heading here. Replace your home directory with `<home>`.
3. Run `/loomwright:setup memory status` (read-only). Copy its opening the same way under a `## /setup status`
   heading.
4. Only when an opening starts with the `Done:` / `Not done:` / `Your decision:` lines, add this line at column 0
   directly above its fenced block:

   ```
   Verdict: PASS for 2026-11-13-220045-remaining-commands-use-plain-language Validation 2
   ```

   If either opening does not start that way, add no verdict line and record what it starts with instead.

## Question text left unchanged

The covered command docs spell out no owner-question text that uses a `glossary.json` term without explaining
it, so none was reworded there. Question `header` codes were not touched anywhere.

The question texts below, in a part file of `/setup`, do use such terms. They are left unchanged because the part file,
`loomwright/docs/command-parts/setup/automate.md`, is outside this change's planned files; no test pins them. Each
is asked by `/setup automate`, whose pointer line now tells the model to follow the plain-language rule when it
asks, so the terms should be explained at run time, but the written text still needs its own rewording:

| Question (the `/setup automate` key) | Unexplained term(s) |
|---|---|
| `merge`: "A READY item on `<slug>` merges with no click from you … `never` parks every READY item …" | `READY`, `park` |
| `wave`: "On `<slug>`, a `--parallel` run's lanes each park on their own PR … the other ready lane PRs …" | `park`, `lane` |
| `check_wait_max`: "How long, in seconds, the drain keeps waiting for a PR's checks … finished PRs park as escalated …" | `drain`, `park` |

The `/telemetry` question texts its doc spells out were read and kept as they are, because they contain no glossary term: the import
question ("Found a repo-relative telemetry-consent.json requesting `<value>`, but no user-scope consent is set for
this repo yet. Import it into your user-scope config now?") and the target-repo question ("Which GitHub repo
should receive telemetry issues? (owner/repo format)").
