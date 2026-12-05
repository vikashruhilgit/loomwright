# Trusted merge and hands-off close-out — plan doc (index document, not an implementable item)

## Status: done (index document — nothing to implement)

## Why now
On 2026-12-05 the owner reported three recurring frictions in `/automate`: Loomwright says "all good" while CI is red,
it asks the owner to merge when every check and review is already good, and close-out (cleanup, new session, lock)
behaves differently on different paths. Answer history across this machine's sessions shows the owner takes the
recommended option almost every time (for example `LP-SCOPE` 60/60, `SUP-CHILDREN` 28/28, `AUT-QUEUE` 18/18).
Checked against origin/main 8dc8bac: READY judges only required checks (#700, open), the auto-merge gate parks
`base_not_main` on any non-`main` repo, leftovers are handled three different ways, and merge / continue / cleanup
are per-run flags or not configurable at all.

## Checklist
- [ ] .supervisor/requirements/2026-12-05-093301-ready-means-every-check-at-the-head-is-green.md
- [ ] .supervisor/requirements/2026-12-05-093302-auto-merge-gate-uses-the-configured-base-branch.md
- [ ] .supervisor/requirements/2026-12-05-093303-one-close-out-leftover-handler-for-every-path.md
- [ ] .supervisor/requirements/2026-12-05-093304-per-repo-automation-profile-set-via-setup.md
- [ ] .supervisor/requirements/2026-12-05-093306-capabilities-declare-host-callable-reports-and-actions.md

## Owner decisions
- 2026-12-05: "green" = every check at the judged head finished and not failing; exceptions only through a named `ignore_checks` list.
- 2026-12-05: one source of truth — a per-repo profile in user scope (`~/.claude/loomwright/`, keyed by repo slug), written only through Loomwright's writer script; Studio edits that profile and keeps no merge policy of its own; Studio approval runs `/automate --merge-parked`. Missing, unreadable or unknown ⇒ safe.
- 2026-12-05: auto-clean only leftovers that cannot lose work; unpushed or unreachable work always stops for the owner.
- 2026-12-05 (after Studio's review): an unset repo means `merge: ask`; `required_reviews` and `trust_unprotected` join the profile; `coordinator_model` and `cheap` stay out of it; an explicit `--mode safe` is never raised by the profile; host-callable scripts are declared in `capabilities.json` (separate item 093306).
- 2026-12-05 (later): 093306 rewritten to add two entries to item 190510's host surfaces registry instead of a second `reports`/`actions` design; it now depends on 190510 and 093304. All open items run from `_BACKLOG-2026-12-05-153000-all-open-items.md`.

## Order
| Item | Delivers | Depends on | Can run in parallel with |
|---|---|---|---|
| 093301 | READY / gate / park require every check green; `ignore_checks` | none | none |
| 093302 | auto-merge gate uses the resolved base branch | 093301 | none (shares `gate_eval`) |
| 093303 | one `closeout-settle` leftover handler for all callers | 093302 | none (shares `automate-helpers.sh`, `automate-next-step.sh`) |
| 093304 | per-repo automation profile (merge, after_merge, cleanup, checks, `required_reviews`, `trust_unprotected`) + `/setup automate` | 093303 | none |
| 093306 | `automation-profile.get` / `.set` entries in 190510's host surfaces registry | 190510, 093304 | none (declares 093304's script in 190510's registry) |

## Run
/loomwright:automate --backlog .supervisor/requirements/_BACKLOG-2026-12-05-093305-trusted-merge-and-hands-off-closeout.md

Safe mode, sequential (N = 1). Items 093301–093304 each touch `automate-helpers.sh` or `automate-next-step.sh`, and 093306 declares 093304's script, so none can share a wave.
- After 093306 merges, Studio refreshes its conformance checks for the new release and changes its lq7 mapping (Studio repo).
- Hotspots: `loomwright/scripts/automate-helpers.sh` (093301–093303), `loomwright/scripts/automate-next-step.sh` (093301, 093303, 093304),
  `loomwright/skills/automate-loop/modes-and-merge-gate.md` (093301, 093302, 093304).
- After 093303 merges, run `_BACKLOG-2026-11-21-053300-lane-resume-and-closeout-gaps.md` (#964): its item 03 should close lanes out through the new handler.

## Considered and not queued
- **An env-var ceiling set by Studio's kernel over the profile.** Dropped: with Studio writing the same profile there is one source, so no precedence rule is needed.
- **A repo-relative `.supervisor/config.json` key for merge mode.** Rejected: a repo (or an agent in it) could switch on its own auto-merge; same reason consent moved to `egress.json`.
- **Auto-merge under `--parallel`.** Not changed; lanes stay owner-merged through the wave PR.
- **#710 (escalated `check_red` never re-gates after CI turns green).** Related to 093301 but the opposite direction; not queued here.

## Revisit when
A merge happens under `merge: auto` that the owner would have refused, a READY is reported with any red check at the head, or a close-out leftover is cleaned that held unpushed work.
