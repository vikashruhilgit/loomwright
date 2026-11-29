# pr-claim.sh: live round trip (Validation 2), 2026-11-29

**Result: NOT RUN. Two preconditions are missing, so this file has no verdict line.** The steps that did
run, and what each one showed, are below. The whole round trip is still owed. It needs the two things in
"Missing preconditions".

Environment: macOS, `gh` signed in as the owner of `vikashruhilgit/studio-sandbox` (public, ADMIN), Orca CLI
1.4.277 at `/Applications/Orca.app/…/bin/orca`, `node` v24.11.1. The loomwright-orca checkout is resolved by
the helper from the installed claim-guard hook (`checkout=claim_guard`, `~/Documents/work/personal/loomwright-orca`).
The helper has since moved to `loomwright/scripts/adapters/orca/pr-claim.sh`; the transcript below keeps the
path it ran at.

## Missing preconditions

1. **A throwaway PR could not be opened from this session.** The throwaway branch was created through the
   API, and then `gh pr create` was denied by Loomwright's own publish guard. This worker session runs inside
   the `/automate` run that ships this item, and the guard refuses every `gh pr create` from it until that
   run's Supervisor publishes through FINALIZE. The PR could have been opened with a raw `gh api POST …/pulls`,
   which the guard cannot see, but that would bypass a safety gate, so it was not done. The branch was deleted
   again (see "Cleanup").

   ```
   $ gh pr create -R vikashruhilgit/studio-sandbox --head pr-claim-live-20261129 --base main --title "throwaway: pr-claim.sh live round trip" --body "…"
   PreToolUse:Bash hook error: finalize_publish_guard: denied — automate_run_unrun: run automate-2026-11-29-073720 is waiting on its /autonomous run spawn for .supervisor/requirements/orca-claim/2026-11-28-065541-pr-claim-01-helper.md, and this publish is not that spawn's Supervisor's (publish branch 'feature/pr-claim-01-helper'; …). Run the spawn's invocation — Launch Pad, then the Supervisor publishes through FINALIZE — or answer the driver with --result; never publish the item by hand
   ```

2. **No throwaway Orca bot exists, and one cannot be made without the owner.** `orca bot create` only
   *proposes* a bot as a card in the owner's chat. It is created only when the owner accepts it. `orca bot list`
   on this computer shows six bots and no `pr-merge`, so the `handover=done handoff=sent` leg (the message in a
   bot's Home Chat with the v1 body) needs the owner to create and name a throwaway bot first. Per the brief,
   no real or shared bot was messaged.

   ```
   $ orca bot --help
     create             Propose a new bot to your owner as a card in your chat; it is created only when they accept
   ```

## Steps that ran (no effect on any PR)

### 1. The real environment passes every park pre-check, and the checkout comes from the claim guard

The probe ran against PR number 99999 of `vikashruhilgit/studio-sandbox`, which does not exist
(`gh api …/issues/99999` returned `Not Found (HTTP 404)` first). `LOOMWRIGHT_ORCA_CHECKOUT`,
`LOOMWRIGHT_CLAUDE_SETTINGS` and `ORCA_CLI_COMMAND` were unset, so the helper read the real Claude Code user
settings file and the real `orca`. The Orca CLI, `claim-step.js` (a regular file in the resolved checkout) and
`node` all passed. The live head read then failed, so the helper took the fallback and exited 0. Its release
and label calls hit the missing PR's 404, which wrote nothing.

```
$ env -u LOOMWRIGHT_ORCA_CHECKOUT -u LOOMWRIGHT_CLAUDE_SETTINGS -u ORCA_CLI_COMMAND bash loomwright/scripts/pr-claim.sh release https://github.com/vikashruhilgit/studio-sandbox/pull/99999 --parked --reason "live probe" --holder loomwright@MacBook-Pro/pr-claim-live-probe
pr-claim: release: gh: Not Found (HTTP 404)
pr-claim: parked_label=add_failed pr=vikashruhilgit/studio-sandbox#99999: gh: Not Found (HTTP 404)
released parked=failed handover=skipped handoff=skipped reason=head_unreadable checkout=claim_guard release_failed=gh: Not Found (HTTP 404)
pr-claim: park handover=skipped handoff=skipped reason=head_unreadable pr=vikashruhilgit/studio-sandbox#99999
exit=0
```

### 2. The real `claim-step.js handover` accepts the helper's exact argv and answers in the shape the helper reads

The command is the helper's handover call, with the holder in the child's env. On the missing PR the
reference CLI's first read fails, so it answers `ok: false` with exit 2. The helper reads exactly that
answer as `handover=refused` and takes the fallback (stub leg B8 `{"ok":false,"error":…}` exit 2).

```
$ env LOOMWRIGHT_CLAIM_HOLDER=<holder> node ~/Documents/work/personal/loomwright-orca/cli/lib/cli/src/claim-step.js handover --repo vikashruhilgit/studio-sandbox --pr 99999 --to lw-claim-live-nobot --lease-minutes 60
{"ok":false,"error":"gh api --paginate --slurp failed: gh: Not Found (HTTP 404)"}
exit=2
```

### 3. The real `orca orchestration send` refuses a bot that does not exist

This is the helper's send line, with the v1 body on stdin, sent to a bot name that `orca bot list` does not
show. Orca refused it with exit 1, which is the `handoff=failed` path (hand-back, then release; stub leg
B11(e)). The list of bot names and the request id are elided below.

```
$ printf 'loomwright-handoff v1\nrepo: vikashruhilgit/studio-sandbox\npr: 99999\n…' | orca orchestration send --to bot:lw-claim-live-nobot --type handoff --subject "handoff vikashruhilgit/studio-sandbox#99999" --body-file -
error: runtime_error: There is no bot named lw-claim-live-nobot on this computer (its bots: …), so pick one of those or do the work yourself. One on a paired computer needs --on <computer> before --to. Orchestration mutation request ID: ….
exit=1
```

## Not checked

- The claim guard's checkout is at `a1de67b` or later. `git` was not run in the checkout, which must never be
  written to or have git run in it. What was checked instead: its `cli/lib/cli/src/claim-step.js` lists
  `handover` among its operations and accepted the handover argv above.
- The Orca panel showing the claim while it is held. This needs the owner's Orca window and a held claim on a
  real PR.

## Known divergence from the reference reader

The helper counts a `lease_until` only in the CLAIM.md v1 form (`YYYY-MM-DDTHH:MM:SS[.frac]Z`), while
`src/claim.ts` reads it with `Date.parse`, which also counts `+00:00` offsets, minute precision (`…T13:00Z`) and
no-Z local times; `fixtures/pr-claim-contract-v1.json` pins those three forms as not counting, and the upstream
`claim.ts` fix is a follow-up the coordinator reports to loomwright-orca.

## Steps still owed (the full Validation 2, once both preconditions hold)

Run these from a session outside a live `/automate` run, on a throwaway PR in `vikashruhilgit/studio-sandbox`.
Set `H=$(bash loomwright/scripts/adapters/orca/pr-claim.sh holder --run-id pr-claim-live)`.

1. Add a stale `loomwright:parked` label. Run `pr-claim.sh take <pr> --holder $H`: it should print `taken …`,
   and the label should be gone.
2. `pr-claim.sh take <pr> --holder loomwright@other/rival` should print `held …` and exit 10.
3. `pr-claim.sh renew <pr> --holder $H` should print `renewed …`.
4. `LOOMWRIGHT_ORCA_MERGE_BOT=<missing bot> pr-claim.sh release <pr> --parked --holder $H` should print
   `handover=done handoff=failed … restored=true checkout=claim_guard`. Afterwards there should be no marker,
   `loomwright:claimed` should be gone and `loomwright:parked` should be on.
5. Take again. `ORCA_CLI_COMMAND=/nonexistent pr-claim.sh release <pr> --parked --holder $H` should print
   `handover=skipped handoff=skipped reason=orca_unavailable` and exit 0. There should be no marker, and the
   label should be on.
6. Take again. `LOOMWRIGHT_ORCA_MERGE_BOT=<throwaway bot> pr-claim.sh release <pr> --parked --holder $H`
   (`LOOMWRIGHT_ORCA_CHECKOUT` unset) should print `handover=done handoff=sent checkout=claim_guard`. The one
   marker should be the throwaway bot's, `loomwright:parked` should be on, and that bot's Home Chat should show
   the v1 body with `dev-bot: none`.
7. Close the PR unmerged and delete its branch.

## Cleanup

The throwaway branch `pr-claim-live-20261129` (one commit adding `pr-claim-live.txt`) was deleted. No PR was
opened, no label was added and no comment was written to any PR.

```
$ gh api -X DELETE repos/vikashruhilgit/studio-sandbox/git/refs/heads/pr-claim-live-20261129 && echo deleted
deleted
```
