# Evidence — a Loomwright Studio run holds the PR claim through a trusted bot login

Requirement: `.supervisor/requirements/generic-claim-budget/2026-12-04-082908-the-pr-claim-is-loomwrights-own.md`
(Validation 2: a Loomwright Studio run with `LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit` and
`LOOMWRIGHT_CLAIM_TRUSTED_BOTS=loomwright-studio-b92b3c[bot]` takes the claim on a studio-sandbox PR, and its
drain starts). Branch `feature/pr-claim-generic-core`.

**Status in one line: NOT YET RUN.** The worker that built this change cannot act as the Loomwright Studio
GitHub App (it holds no App credentials), so the live take below is still to be run by the owner. This file
carries the exact commands and no verdict line; the validation stays open until the owner pastes the live
output below and adds the verdict.

## What changed (the paths the commands below use)

- The claim helper is core code at `loomwright/scripts/pr-claim.sh`; its spec is `loomwright/docs/PR_CLAIM.md`.
- The old path is kept as a one-line exec: `loomwright/scripts/adapters/pr-claim.sh` runs
  `exec bash "<its dir>/../pr-claim.sh" "$@"`, so a caller that still names it reaches the same helper.
- A marker counts when its author is OWNER / MEMBER / COLLABORATOR, or when its `user.login` is listed in
  `LOOMWRIGHT_CLAIM_TRUSTED_BOTS` exactly and its `user.type` is `Bot` (`PR_CLAIM.md` "Who counts").

## Checked read-only on 2026-12-22 (the premise, not the validation)

The App's comments on `vikashruhilgit/studio-sandbox` carry the login and type the new rule matches, and the
association that made every take fail before:

```
$ gh api 'repos/vikashruhilgit/studio-sandbox/issues/comments?per_page=100&sort=created&direction=desc' \
    --jq '[.[] | select(.user.type == "Bot")] | map([.id, .author_association, .user.login, .user.type, .created_at, (.issue_url | split("/") | last)] | @tsv) | .[0:6][]'
7629185664	CONTRIBUTOR	loomwright-studio-b92b3c[bot]	Bot	2026-12-11T17:38:42Z	65
6979068293	CONTRIBUTOR	loomwright-studio-b92b3c[bot]	Bot	2026-11-18T12:50:51Z	20
```

The offline suite pins the take itself: `bash loomwright/scripts/test-pr-claim.sh`, leg C3 ("a take whose
comment is authored by a listed bot (CONTRIBUTOR, type Bot) reads back as the holder ⇒ taken …, exit 0") and
its control (the same take with the bot not listed ⇒ `did not read back`, exit 12).

## Commands to run (owner, with the Studio App's credentials)

1. Pick an open studio-sandbox PR with no live claim (`<n>` below). Start a Loomwright Studio run on it with
   these two settings in the run's environment (plain env, inherited by every session the run starts; never a
   command prefix in a prompt):

   ```bash
   export LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit
   export LOOMWRIGHT_CLAIM_TRUSTED_BOTS='loomwright-studio-b92b3c[bot]'
   ```

2. When the run reaches its take, copy the driver's claim line from the run file's `## Progress`
   (`taken holder=… lease_until=… comment=…`), then the line that proves the drain started after it: the run
   file's `## Current` `owned_drain_started` line, or the drain's first `## Progress` line.

3. Optional direct probe of the same take, as the App (its installation token in `GH_TOKEN`), outside a run:

   ```bash
   GH_TOKEN=<the App installation token> \
   LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit \
   LOOMWRIGHT_CLAIM_TRUSTED_BOTS='loomwright-studio-b92b3c[bot]' \
   LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/trusted-bot-live \
     bash loomwright/scripts/pr-claim.sh take https://github.com/vikashruhilgit/studio-sandbox/pull/<n>
   # expect: taken holder=loomwright@<host>/trusted-bot-live lease_until=… comment=…   (exit 0)
   LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit LOOMWRIGHT_CLAIM_TRUSTED_BOTS='loomwright-studio-b92b3c[bot]' \
   LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/trusted-bot-live GH_TOKEN=<the App installation token> \
     bash loomwright/scripts/pr-claim.sh release https://github.com/vikashruhilgit/studio-sandbox/pull/<n>
   # expect: released removed=1 label=removed
   ```

   The same take with `LOOMWRIGHT_CLAIM_TRUSTED_BOTS` unset is the control: it must answer
   `unreadable reason=claim comment … did not read back as a counting marker …`, exit 12.

## Live output

Not captured yet. Paste the fenced output of step 2 (the `taken …` line and the drain-start line) here; only
when both are present does the verdict line for Validation 2 go above it.
