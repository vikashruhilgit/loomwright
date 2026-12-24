# Review-heal — Escalation cause

Read this file only when the drain ends `ESCALATED` (the driver's `escalate` step has already set the fields it describes); a drain that ends `READY` never reads it. `SKILL.md` keeps the heading below as a pointer, so every `§"Escalation cause"` citation still resolves. The bare `§U2.5` below names a section of `SKILL.md`.

### Escalation cause (automate-followups/31)

Every `ESCALATED` v2 exit also sets `escalation_cause` + `escalation_check`/`_run_id`/`_attempt`/`_sha` (values and meaning: `docs/result-schemas/review-heal-result.md`):

| ESCALATED site | `escalation_cause` |
|---|---|
| bound hit; §U2.5 wait elapsed; confirming pass red/unreadable/unsettled (on `pushed_sha`) | the classifier's fields |
| only human-judgment findings | `findings` |
| the fix worker's push refused or failed (`push_failed`, not `claim_lost`, not `command_refused` bar a refused `git push`, not a write-seat failure) — the fix commit is on the checkout, unpushed | `push_failed` |
| rules gate, round ledger, `ci_untrusted` (keeps its `termination_reason`), the trusted-root refusal — `trusted_root_changed`, `trusted_root_unreadable` (each keeps its `termination_reason`; one PR comment), channel-unknown, fork, release re-fold refused (#512), required-check metadata unavailable, the PR claim — `claimed`, `claim_unreadable`, `claim_lost`, `claim_holder_not_in_session` (each keeps its `termination_reason`; no PR comment), a command the allowlist refused the fix worker — `command_refused` (the comment names the command and the head it was seen on) | `other` |

`findings`/`push_failed`/`other` set the four companions to `null`. The classifier is one fail-safe call, `scripts/automate-helpers.sh escalation-cause <pr_url> --sha <sha>`: it prints one `escalation_cause: <cause> check=… run_id=… attempt=… sha=…` line; copy each field as-is. The cause is informational — it never changes `decision` (only `/automate`'s RECONCILE reads `push_failed`, to retry that one push — `skills/automate-loop/per-item-loop.md` §6 step 4), and nothing here reruns a check (`gh run rerun` stays human), merges, pushes or approves.
