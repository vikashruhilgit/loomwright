# Supervisor Job: Park asks the merge bot whether it accepts before handing the claim over

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/lw-1065-receiver-readiness
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: lw/1065-receiver-readiness
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-02-023436-park-asks-the-merge-bot-whether-it-accepts-before-handing-the-claim-over.md
- **Base commit:** 1f17b338aed9da3f8f58164e9e5e0be485f70ea7

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq + the existing stub-based suite; no new dependency |
| 2 | Dependency Availability | GO | `claim-step.js receiver` shipped in loomwright-orca#26 (6090fa7); the owner's local loomwright-orca checkout (the claim-guard one) already contains `receiver` (checked read-only) |
| 3 | Architecture Fit | GO | the receiver step lives in `pr-claim.sh release --parked`, the one place allowed to run `claim-step.js` and the Orca send (test-pr-claim.sh B10) |
| 4 | Scope vs Supervisor Capability | GO | one script, its suite, one driver-test stub tweak, two docs, one fragment, one evidence file — single worker |
| 5 | Hard Blockers | CAUTION | needs two paths outside the requirement's Touches: `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` (its stub claim-step answers every call as a handover, so the new receiver call turns G2/G4/G7 red) and `docs/evidence/pr-claim-receiver-readiness.md` (the evidence rule moves Validation 3's output and the mutation list out of the PR body) — asked once at Phase 6 (`LP-SCOPE`) |

**Overall Verdict:** CAUTION

## Task
**Goal:** `pr-claim.sh release --parked` asks `claim-step.js receiver --to <merge bot>` before handing the claim over, hands over only on exit 0, and otherwise releases, labels and sends a status HANDOFF v1 to a stand-in bot, so no parked PR is stranded with a non-accepting bot or silently forgotten.

**Problem Statement:**
The owner running `/automate --auto-merge` with Orca needs a park to hand the claim only to a merge bot that accepts work, because on loomwright#1061 and #1063 the claim moved to a read-only `pr-merge`, nobody acted, and the owner had to release the claims by hand.
Currently, `cmd_release_parked` runs `claim-step.js handover` without asking; loomwright-orca's `handover` now refuses with `reason: not-accepting`, but the park treats that like any refusal: release + label and **no message to anyone**.
Success looks like: a non-accepting, unknown or unavailable receiver (or a `not-accepting` handover refusal) frees the PR, labels it `loomwright:parked` and tells a stand-in bot; every other existing outcome is byte-for-byte unchanged.

## Acceptance Criteria
- [ ] **AC1 Ask first.** Given every pre-check passes (today's step 1), when the park runs, then before `handover` it runs, through `claim_step` (same watchdog, same child env, holder = the run's holder), `node <checkout>/cli/lib/cli/src/claim-step.js receiver --to <merge bot>` where `<merge bot>` is the same `$MERGE_BOT` value `handover` gets; no GitHub write happens before it (the head read `gh pr view` is a read and stays before it).
- [ ] **AC2 Accepting ⇒ today.** Given `receiver` exits 0 (the sole accept — the park keys on the exit code, never on `accepting` alone), when the park continues, then the handover, label, send and the send-failed hand-back (today's steps 2–4 and 6) run exactly as today, with today's result lines (`released parked=… handover=done handoff=sent checkout=<src>` and the `handoff=failed … restored=` line) unchanged.
- [ ] **AC3 Not accepting / unknown / unavailable ⇒ the receiver fallback.** Given `receiver` exits 11, 20, 2, any other non-zero code, or times out, then **no `handover` call runs** and the park takes the receiver fallback, in this order (pinned by the shared call log): (a) the plain release (`release_for_park`), (b) then `loomwright:parked` (`add_parked_label`), (c) then one `"${ORCA_CLI_COMMAND:-orca}" orchestration send --to bot:<stand-in> --type status --subject "loomwright-handoff <o/r>#<n>" --body-file -` with today's `loomwright-handoff v1` body on stdin, under the watchdog (`run_watched`). `reason` is `not_accepting` (exit 11), `receiver_unknown` (exit 20), `receiver_unavailable` (exit 2 or any other code), or `timeout` when the watchdog fired.
- [ ] **AC4 Refused handover with not-accepting ⇒ the same fallback.** Given `receiver` exits 0 but `handover` then exits 11 or 20 with a single JSON object whose `reason` is `not-accepting`, then the park takes the AC3 receiver fallback with `handover=refused` (its reason comes from the SAME exit-code mapping the receiver uses — one `rcv_why <rc>` helper holding the single `case`, so each pinned case literal stays on one line) and reason `not_accepting` (exit 11) or `receiver_unknown` (exit 20). Any other handover refusal (`held`, `not-held`, `lost-race`, no parseable answer, a timeout) keeps today's `park_fallback refused` exactly (release, label, no send, `handover=refused handoff=skipped reason=<why>`).
- [ ] **AC5 The stand-in.** Given the receiver fallback runs, then the stand-in is `$LOOMWRIGHT_ORCA_MERGE_BOT` (read through `ENV_MERGE_BOT_NAME`) when it is set and non-empty; else `$LOOMWRIGHT_ORCA_DEV_BOT` (read through `ENV_DEV_BOT_NAME`) when it passes the same validity rule the body's `dev-bot:` line uses today (non-empty, not `none` case-insensitively, passes `valid_holder`, not `loomwright@…`) — that rule lives in ONE helper both `handoff_body` and the stand-in call, which caches its verdict (a `DEV_OK_CACHED=1` line, set on the first call) so `dev_bot_invalid` is warned at most once per run — `cmd_release_parked` builds the body (`handoff_body >"$TMPD/body"`) before the receiver call, so on the receiver fallback with the merge-bot env unset the helper is called twice in one park; else there is none, no send runs and the line reads `handoff=skipped stand_in=none`.
- [ ] **AC6 Result line.** Given the receiver fallback runs, then stdout is exactly one line `released parked=added|failed handover=refused|skipped handoff=sent|failed|skipped stand_in=<bot|none> reason=<why> checkout=<src>[ release note]` — `handover=skipped` for AC3, `refused` for AC4; `handoff=failed` appends ` (<send's first error line>)` (or ` (timeout)` when the send's watchdog fired) to the reason text; a failed send is not retried and runs no hand-back (the claim is already free); every outcome of this fallback (sent included) writes today's one `pr-claim: park handover=<…> handoff=<…> reason=<…> pr=<o/r>#<n>` stderr line via `park_note`; exit is 0 on every path (fail-SAFE). `stand_in=` sits before `reason=`, so the driver's parser (`automate-next-step.sh` `ns_claim_finish`, which takes `reason=` up to ` checkout=`) reads `parked=` / `handover=` / `handoff=` / `reason=` unchanged.
- [ ] **AC7 Tests.** `loomwright/scripts/adapters/orca/test-pr-claim.sh` Part B teaches the stub claim-step the `receiver` subcommand (its exit, stdout and sleep set per leg; default exit 0 with one accepting JSON object `{v, receiver, accepting, reason, since}` as the contract prints it; a `receiver` call never does the handover swap) and gains legs, each asserting the call order from the shared log (receiver before any gh write; no `handover` in AC3 legs; release → label → send) and the exact result line, for: receiver exit 0 (today's handover path, existing B-legs updated only to expect the receiver call first), 11, 20, 2, an unexpected code (e.g. 7), a timeout; handover refused `not-accepting` with exit 11 and with exit 20; a `held` handover refusal (today's no-send fallback unchanged); stand-in = merge-bot env, = dev bot when the merge-bot env is unset, = none (no send, `handoff=skipped stand_in=none`; run with the merge-bot env unset and an invalid dev bot, so `handoff_body` and the stand-in resolver both call the helper, stderr carries exactly one `dev_bot_invalid` line and the body says `dev-bot: none`); the fallback send failing (`handoff=failed`, reason carries ` (<first error line>)`, no hand-back call).
- [ ] **AC8 Driver test stays honest.** `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh`'s stub claim-step answers `receiver` (accepting, exit 0, by default) without logging it as a handover, so G2, G4 and G7 keep their pins unchanged; one new leg sets the stub receiver to exit 11 and asserts the Progress line `claim released (handover: skipped, parked label: added, handoff: sent not_accepting)` and no handover call — the file still names no Orca vendor string (every setting name via `pr-claim.sh seams`; `test-adapter-core-cleanliness.sh` leg L stays green).
- [ ] **AC9 Docs + evidence.** The PARK section of `pr-claim.sh`'s header, the park section of `loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md`, and the PR-claim paragraph of `loomwright/docs/result-schemas/automate-run.md` (its `handoff:` / reason enumeration and the Progress-line forms) describe the receiver step, the receiver fallback, the stand-in rule and the reasons `not_accepting` / `receiver_unknown` / `receiver_unavailable`, citing loomwright-orca `docs/HANDOFF.md` §"Receiver readiness"; one `changelog.d/` fragment, no hand-edited version file; and a committed evidence file `docs/evidence/pr-claim-receiver-readiness.md` contains (i) the output of `node <loomwright-orca checkout>/cli/lib/cli/src/claim-step.js receiver --to pr-merge; echo exit=$?` run on this machine and which park branch it selects today, under the column-0 line `Verdict: PASS for Validation 3`, and (ii) each AC7/Pin-mutation row with the leg it turned red — and the PR body links to it.

## Scope widening
- docs/evidence/pr-claim-receiver-readiness.md
- loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh
- accepted: LP-SCOPE 2026-12-02

## House Rules
> Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- A count or version claim lives in exactly ONE authoritative machine-readable place (plugin.json, hooks.json, or the agents/commands/skills directories themselves). Every other surface either derives it at read time or omits the number entirely — prose says 'see hooks.json', never restating a literal count (a literal here would itself become a live claim needing maintenance, which is the trap this rule names). A sync-checking CI gate is the LAST resort, kept only where a consumer genuinely needs a second static copy.
  - id: process-a-count-or-version-claim-lives-in-exactly-one-authoritative-machine-readable-place-plugin-json-hooks-json-or-the-agents-commands-skills-directories-themselves-every-other-surface-either-derives-it-at-read-time-or-omits-the-number-entirely-prose-says-see-hooks-json-never-restating-a-literal-count-a-literal-here-would-itself-become-a-live-claim-needing-maintenance-which-is-the-trap-this-rule-names-a-sync-checking-ci-gate-is-the-last-resort-kept-only-where-a-consumer-genuinely-needs-a-second-static-copy
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)
- When one surface restates a list, table or enumeration owned by another, the restating copy is updated in the SAME change as its authority, or it is replaced by a pointer to that authority — a second copy that drifts silently is the defect, not the drift.
  - id: process-when-one-surface-restates-a-list-table-or-enumeration-owned-by-another-the-restating-copy-is-updated-in-the-same-change-as-its-authority-or-it-is-replaced-by-a-pointer-to-that-authority-a-second-copy-that-drifts-silently-is-the-defect-not-the-drift
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| park | `loomwright/scripts/adapters/orca/pr-claim.sh` (841 — the receiver step, receiver fallback and stand-in are appended inside `cmd_release_parked`'s section: test-pr-claim.sh B10 allows exactly this file to run `claim-step.js` / the Orca send, so no new module may hold them) | — | HIGH |
| park tests | `loomwright/scripts/adapters/orca/test-pr-claim.sh` (1095 — new legs appended to Part B: they reuse its stub claim-step, stub orca, `pp` / `events` / `field_of` / `has_err_line` helpers and the shared call log, which no other file has) | — | HIGH |
| driver test | `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` (570 — a one-branch stub tweak plus one leg in its existing G block; it owns the driver's `--parked` fixtures) | — | HIGH |
| docs | `loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md` (153), `loomwright/docs/result-schemas/automate-run.md` (167) | `changelog.d/park-receiver-readiness.md` | HIGH |
| evidence | — | `docs/evidence/pr-claim-receiver-readiness.md` | HIGH |

> **Validator-owned surfaces:** `scripts/check-doc-currency.sh` and `loomwright/scripts/test-citation-drift.sh` scan the two docs; new prose citations use descriptive anchors, never a bare unpinned `file:N`. `scripts/check-version-bump.sh` reads `changelog.d/`.

**Module layout:** the stand-in validity rule already exists inside `handoff_body` (the `dev_ok` lines); it is lifted into one helper in `pr-claim.sh` that `handoff_body` and the stand-in both call — never a second copy. `loomwright/scripts/adapters/orca/fixtures/` (in Touches) needs no change: no fixture carries a park result line.

## Touched-file invariants

> Grounded at base `1f17b338aed9da3f8f58164e9e5e0be485f70ea7`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/adapters/orca/pr-claim.sh`** — keep: the park is fail-SAFE, exit 0 on every path (`fail-SAFE, exit 0 on every path`); the fallback order release first, then label (`# park_fallback <refused|skipped> <reason>: release first, THEN the label, no handoff. Exits 0.`); pre-check fallbacks stay `park_fallback skipped <why>` with no receiver call and no send (e.g. `park_fallback skipped orca_unavailable`); only exit 0 + one `ok: true` object is a done handover (`claim_step_ok handover || park_fallback refused`); bash 3.2 + BSD/GNU (`# Self-test: test-pr-claim.sh. Portability: bash 3.2, BSD + GNU.`), no `timeout(1)`. reuse: `claim_step` / `run_watched` (watchdog, `RUN_RC` 124 on timeout, `RUN_TIMED_OUT`), `claim_step_why`, `first_line`, `one_line`, `release_for_park`, `add_parked_label`, `park_note`, `handoff_body`, the settings read through name constants (`MERGE_BOT="${!ENV_MERGE_BOT_NAME:-pr-merge}"`, `local dev="${!ENV_DEV_BOT_NAME:-}"`), `valid_holder`, `lower`. mirror: the result-line consumer `loomwright/scripts/automate-next-step.sh` `ns_claim_finish` (`rs="${l#* reason=}"; rs="${rs% checkout=*}"; rs="${rs% restored=*}"` and `case "$l" in "released parked="*)`) — the new line must start `released parked=` and put `stand_in=` before `reason=`; the contract side is loomwright-orca `claim-step.js receiver` (exit 0 accepting, 11 not accepting, 20 unknown, 2 bad input / old CLI) and `handover`'s `reason: not-accepting` refusal (exit 11 or 20). fired by: `automate-next-step.sh` `ns_claim_finish` (`ns_claim release "$PR" --parked --reason`) after a `gate-eval` `PARK:`. pinned by: `loomwright/scripts/adapters/orca/test-pr-claim.sh` (`released parked=added handover=done handoff=sent checkout=env`, `B10_RE='orchestration send|claim-step\.js|…`), `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` (`claim handed to pr-merge (handover: done, parked label: added, handoff: sent)`), `loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh` (`PARKOUT released parked=added handover=done handoff=sent checkout=env` — its stub claim-step answers `{"ok": true}` to every call, so a receiver call reads accepting and AN30/AN31 stay green unchanged).
- **`loomwright/scripts/adapters/orca/test-pr-claim.sh`** — keep: Part B's stub contract (`# STUB_CS_SLEEP (handover), STUB_BACK_OUT / STUB_BACK_RC (the hand-back, told by --holder),`) — the hand-back is still told by `--holder`, and a stub with no `STUB_CS_OUT` and exit 0 still does the handover swap; B9 checkouts read-only (`file listing, contents and mtimes identical before and after every one of $PP_N legs`); B10 one place (`release --parked in adapters/orca/pr-claim.sh is the only code naming the send, claim-step.js or the Orca settings`); the hermetic env `UNSET` list gains any new `STUB_RCV_*` name (`-u STUB_ORCA_RC -u STUB_ORCA_ERR -u STUB_ORCA_SLEEP`). reuse: `pp`, `events`, `nonget`, `field_of`, `has_block`, `park_state`, `rel_then_label`, `note_line`, `has_err_line`, `parse_handoff`. changed pins: existing legs that pin the full call order or the first claim-step call (`EXPECT_EV="gh PRVIEW pr view 7 -R $P --json headRefOid`, `field_of claim-step 1 holder`, the exact `node.log` equality, `nonget | sed -n 5p`) gain the receiver call first and shift their index by one — the assertion intent is unchanged.
- **`loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh`** — keep: it names no vendor string (`the guard marker) comes from`); G2's pins (`[ "$(p16_order)" = "claim-step label cli " ]`, one line in `cs.log`), G4's (`claim released (handover: refused, parked label: added, handoff: skipped lost-race)`) and G7's (`"claim-step label cli claim-step "`) stay byte-identical — the stub's `receiver` answer must not be logged as a `>>> claim-step` block or a `cs.log` line, and must ignore `STUB_CS_OUT` / `STUB_CS_RC`. reuse: `g_park`, `p16_order`, `p16_prog`, `CASE_RF`.
- **`loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md`, `loomwright/docs/result-schemas/automate-run.md`** — keep: the Progress-line forms the driver writes (`<ts> claim released (handover: done|refused|skipped, parked label: added|failed, handoff: sent|skipped|failed[ <why>])`) — extended, never contradicted; descriptive anchors only (`loomwright/scripts/test-citation-drift.sh`).

## Closed enumerations touched

> Sibling grep at base `1f17b338aed9da3f8f58164e9e5e0be485f70ea7`: `grep -rnF 'claim_step_unavailable' --exclude=CHANGELOG.md .` → 19 hits in 4 files (`.supervisor/` excluded).

- **`not_accepting`, `receiver_unknown`, `receiver_unavailable`** (sibling: `claim_step_unavailable`) — must be named in:
  - `loomwright/scripts/adapters/orca/pr-claim.sh` — the PARK header's reason list (`(claim_step_unavailable; with no jq the release cannot read the markers, so it reports`) — extend (AC9).
  - `loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md` — the fallback bullet (`- **The fallback** (HANDOFF.md §5): a refused handover`) — extend.
  - `loomwright/docs/result-schemas/automate-run.md` — the PR-claim paragraph's Progress-line forms (`claim released (handover: done|refused|skipped, parked label: added|failed, handoff: sent|skipped|failed[ <why>])`) — extend: the receiver fallback adds `handoff: sent` with `handover: skipped|refused`.
  - `loomwright/scripts/adapters/orca/test-pr-claim.sh` — precheck legs — no change: each leg pins its own reason, not a closed list.
  - `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` — G5's Progress pin — no change: one reason per leg, not a closed list.
  - `docs/evidence/pr-claim-live.md` — a dated live transcript — no change: historical evidence, never rewritten.
  - `loomwright/docs/result-schemas/schema-versioning.md` — names the `pr_claim_handoff` event only (`grep -nE 'orca_unavailable|claim_step_unavailable|lost-race'` → 0 hits) — no change: it lists no reason values.
- **`stand_in=`** (sibling: `checkout=`) — a new result-line token; its only reader is `ns_claim_finish`, which needs no change because `stand_in=` precedes `reason=` (AC6).

## Pin mutations

The new code must carry these literal lines (each unique in `pr-claim.sh`) so the rows are machine-applicable: `claim_step receiver "$HOLDER" receiver --to "$MERGE_BOT"`; in the exit-code `case`: `11) RCV_WHY=not_accepting ;;`, `20) RCV_WHY=receiver_unknown ;;`, `*) RCV_WHY=receiver_unavailable ;;`; in the receiver fallback: `release_for_park   # receiver fallback (a)`; after the case: `[ "$RUN_TIMED_OUT" = 0 ] || RCV_WHY=timeout`; in the handover-refusal branch: `park_receiver_fallback refused "$RCV_WHY"   # AC4: handover refused not-accepting`; in the stand-in resolver: `STAND_IN="${!ENV_MERGE_BOT_NAME}"` and `STAND_IN="$DEV_OK_BOT"`; in the receiver fallback: `[ -n "$STAND_IN" ] || receiver_fallback_done skipped` (prints the line, writes the stderr note, exits 0) and `RCV_HANDOFF=failed   # send failed: no retry, no hand-back`; in the dev-bot helper: `DEV_OK_CACHED=1`. Each of these sits on its own line, so deleting it leaves valid bash; `RCV_WHY=timeout` and `receiver_fallback_done skipped` each occur on exactly one line of the file.

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/adapters/orca/test-pr-claim.sh` — receiver exit 11 leg (no `handover` call; result line `… handover=skipped handoff=sent stand_in=… reason=not_accepting …`) | delete `claim_step receiver "$HOLDER" receiver --to "$MERGE_BOT"` in `loomwright/scripts/adapters/orca/pr-claim.sh` (skipping the receiver call) |
| `loomwright/scripts/adapters/orca/test-pr-claim.sh` — receiver exit 20 leg (`reason=receiver_unknown`, no handover) | flip `20) RCV_WHY=receiver_unknown ;;` → `20) RCV_WHY= ;;` in `loomwright/scripts/adapters/orca/pr-claim.sh` (exit 20 treated as accepting) |
| `loomwright/scripts/adapters/orca/test-pr-claim.sh` — receiver exit 2 leg and unexpected-code (7) leg (`reason=receiver_unavailable`, no handover) | flip `*) RCV_WHY=receiver_unavailable ;;` → `*) RCV_WHY= ;;` in `loomwright/scripts/adapters/orca/pr-claim.sh` (exit 2 treated as accepting) |
| `loomwright/scripts/adapters/orca/test-pr-claim.sh` — receiver exit 11 leg's order check (DELETE of our marker before the label, label before the orca send) | delete `release_for_park   # receiver fallback (a)` in `loomwright/scripts/adapters/orca/pr-claim.sh` (the send then goes out with no release before it) |
| `loomwright/scripts/adapters/orca/test-pr-claim.sh` — stand-in = dev bot leg (merge-bot env unset, valid dev bot ⇒ send `--to bot:<dev bot>`, `stand_in=<dev bot>`) | delete `STAND_IN="$DEV_OK_BOT"` in `loomwright/scripts/adapters/orca/pr-claim.sh` (dropping the dev-bot stand-in branch) |
| `loomwright/scripts/adapters/orca/test-pr-claim.sh` — B1's changed order pin (`EXPECT_EV` with the receiver call first, then handover, label, send) and the changed `node.log` / `field_of claim-step` pins | delete `claim_step receiver "$HOLDER" receiver --to "$MERGE_BOT"` in `loomwright/scripts/adapters/orca/pr-claim.sh` (the order log loses its first claim-step call) |
| `loomwright/scripts/adapters/orca/test-pr-claim.sh` — receiver timeout leg (`reason=timeout`, no handover, no child left) | delete `RCV_WHY=timeout` (the whole line) in `loomwright/scripts/adapters/orca/pr-claim.sh` (a timeout then reads `receiver_unavailable`) |
| `loomwright/scripts/adapters/orca/test-pr-claim.sh` — handover refused `not-accepting` legs, exit 11 and exit 20 (`handover=refused handoff=sent … reason=not_accepting` or `receiver_unknown`) | delete `park_receiver_fallback refused "$RCV_WHY"   # AC4: handover refused not-accepting` in `loomwright/scripts/adapters/orca/pr-claim.sh` (falls through to today's no-send `park_fallback refused`) |
| `loomwright/scripts/adapters/orca/test-pr-claim.sh` — stand-in = merge-bot env leg (send `--to bot:<merge-bot env>`, `stand_in=<merge-bot env>`) | delete `STAND_IN="${!ENV_MERGE_BOT_NAME}"` in `loomwright/scripts/adapters/orca/pr-claim.sh` |
| `loomwright/scripts/adapters/orca/test-pr-claim.sh` — stand-in = none leg (no orca call, `handoff=skipped stand_in=none`) | delete `receiver_fallback_done skipped` (the whole guard line) in `loomwright/scripts/adapters/orca/pr-claim.sh` (a send to `bot:` then runs) |
| `loomwright/scripts/adapters/orca/test-pr-claim.sh` — fallback send failing leg (`handoff=failed`, reason carries ` (<first error line>)`, no hand-back call) | flip `RCV_HANDOFF=failed   # send failed: no retry, no hand-back` → `RCV_HANDOFF=sent   # send failed: no retry, no hand-back` in `loomwright/scripts/adapters/orca/pr-claim.sh` |
| `loomwright/scripts/adapters/orca/test-pr-claim.sh` — stand-in = none leg with an invalid dev bot (exactly one `dev_bot_invalid` stderr line) | delete `DEV_OK_CACHED=1` in `loomwright/scripts/adapters/orca/pr-claim.sh` (the second call re-validates and warns again) |
| `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` — the new receiver-exit-11 leg (Progress `claim released (handover: skipped, parked label: added, handoff: sent not_accepting)`) | flip `11) RCV_WHY=not_accepting ;;` → `11) RCV_WHY= ;;` in `loomwright/scripts/adapters/orca/pr-claim.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Receiver check, receiver fallback and stand-in in the park, with tests, docs and evidence | all | 5 modify, 2 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/adapters/orca/pr-claim.sh", name: "claim_step receiver \"$HOLDER\" receiver --to \"$MERGE_BOT\""}
  - {kind: "symbol", path: "loomwright/scripts/adapters/orca/pr-claim.sh", name: "RCV_WHY=receiver_unknown"}
  - {kind: "symbol", path: "loomwright/scripts/adapters/orca/pr-claim.sh", name: "stand_in="}
  - {kind: "symbol", path: "loomwright/scripts/adapters/orca/test-pr-claim.sh", name: "not_accepting"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh", name: "handoff: sent not_accepting"}
  - {kind: "symbol", path: "loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md", name: "Receiver readiness"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/automate-run.md", name: "receiver_unknown"}
  - {kind: "file", path: "changelog.d/park-receiver-readiness.md"}
  - {kind: "file", path: "docs/evidence/pr-claim-receiver-readiness.md"}
  - {kind: "symbol", path: "docs/evidence/pr-claim-receiver-readiness.md", name: "Verdict: PASS for Validation 3"}
requires: []
lanes:
  - "loomwright/scripts/adapters/orca/pr-claim.sh"
  - "loomwright/scripts/adapters/orca/test-pr-claim.sh"
  - "loomwright/scripts/adapters/orca/fixtures/**"
  - "loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh"
  - "loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md"
  - "loomwright/docs/result-schemas/automate-run.md"
  - "changelog.d/park-receiver-readiness.md"
  - "docs/evidence/pr-claim-receiver-readiness.md"
external_requires:
  - "loomwright-orca claim-step.js receiver subcommand (loomwright-orca#26, 6090fa7) in the owner's local loomwright-orca checkout, for Validation 3 only"
```

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Needs files outside the requirement's Touches (`16-pr-claim.sh`, `docs/evidence/pr-claim-receiver-readiness.md`) — source: Feasibility (Phase 2.5) | MEDIUM | Asked once at Launch Pad Phase 6 (`LP-SCOPE`); the driver-test edit is the minimum that keeps G2/G4/G7 honest plus one leg backing AC6's "parser unchanged" claim |
| Stub drift: the stub claim-steps must model `receiver` and the `not-accepting` refusal exactly as the contract prints them | MEDIUM | Model the stub's JSON on loomwright-orca `docs/HANDOFF.md` §"Receiver readiness" (`{v, receiver, accepting, reason, since}`; refusal `{"ok": false, "reason": "not-accepting"}` with exit 11/20); Validation 3 runs the real `receiver` once and the evidence file quotes its output |
| A receiver call in a test stub that defaults to the handover swap would swap the marker twice (test-pr-claim.sh stub: any call without `--holder` swaps) | HIGH | The stub branches on the first argument `receiver` before the swap logic and never touches `comments.json` for it; the existing B-legs then differ only by the receiver call in the order log |
| Changed order pins in existing Part B legs (index shifts) could mask a real regression if edited loosely | MEDIUM | Each changed pin keeps its full expected list with the receiver line inserted first — never loosened to a substring; the Pin-mutation row "skip the receiver call" turns them red |
| The stand-in may equal the non-accepting merge bot (merge-bot env = Tony, Tony not a receiver) | LOW | Intended by the owner (status message moves no claim); documented in the design doc |
| `handoff=failed` reason text containing ` checkout=` would truncate the driver's reason parse | LOW | Pre-existing for every reason; `one_line` caps at 200 chars; not in scope |
| CLAUDE.md "Concurrent heal loop" / shared-checkout lessons: uncommitted edits can be swept | LOW | Worker commits in its own worktree; runs `bash scripts/ci-local.sh --affected` before push (CLAUDE.md §"Pre-push test run?") |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-02-park-asks-merge-bot-receiver-readiness.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-02T04:11:13Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1071
- **Branch:** feature/park-asks-merge-bot-receiver-readiness
- **Files changed:** 7
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 0
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** pr-claim.sh release --parked now asks claim-step.js receiver --to $MERGE_BOT before the handover and hands over only on exit 0; otherwise it releases, labels and status-sends the handoff v1 body to a stand-in (merge-bot setting, else a valid dev bot, else none), with stand_in= before reason= on the result line. Tests (test-pr-claim 337/0, part 16 35/0, lanes 1428, affected 26/26), docs, changelog fragment and evidence file done; 13/13 pin mutations turn their legs red. Phase 4.5 review PASS round 1 with two LOW findings dismissed below the MEDIUM floor. Drain not dispatched here: /automate owns the drain (auto_review false).

## Not verified
- **live park on a real PR taking the receiver fallback (real stand-in send, real not-accepting handover refusal)** — pr-merge is accepting on this machine (Validation 3 exit 0), so only the stubbed suites exercise the fallback (subtask 1)
