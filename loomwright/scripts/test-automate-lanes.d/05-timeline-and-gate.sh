declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# ---- AJ: lane timeline (the step rail the /lanes pane draws) ----------------------------------------------
# _lanes_timeline over fixture run files / Supervisor state: 7 steps from `## Progress` lines, the
# Supervisor phase only when its state was created at/after the pick, the current step colored by state.
AJ="$T/aj"; mkdir -p "$AJ/lane/.supervisor"; AJRF="$AJ/run.md"; AJSM="$AJ/lane/.supervisor/state.md"
ajt() { ( . "$S"; _lanes_timeline "$AJRF" "$AJ/lane/.supervisor" "${3:-$(jq -n '"2026-10-11T10:00:00Z" | fromdateiso8601')}" "$1" "${2:--}" ); }
ajp() { printf '# Automate Run: x\n\n## Current\n- item: a.md | status: running\n\n## Progress\n' > "$AJRF"; printf '%s\n' "$@" >> "$AJRF"; }
ajp '- 2026-10-11T03:19:01Z run started (lane L1 of p)' '- trail-gate: clear — an undated line is skipped' \
  '- 2026-10-11T03:19:14Z picked a.md' '- 2026-10-11T03:55:09Z launch-pad: Plan Review attempt 1/3 FAIL' \
  '- 2026-10-11T04:13:15Z launch-pad: brief saved .supervisor/jobs/pending/x.md' \
  '- 2026-10-11T06:11:10Z ran /autonomous → PR https://x/pull/1 (FINALIZE; Phase 4.5 next)' \
  '- 2026-10-11T06:32:20Z /autonomous done: SUPERVISOR_RESULT completed, heal PASS' \
  '- 2026-10-11T06:32:42Z owned drain started — /review-pr https://x/pull/1' \
  '- 2026-10-11T06:36:53Z drain round 1: 1 validated bot finding fixed' '- 2026-10-11T06:48:15Z drain round 2: fixed' \
  '- 2026-10-11T07:05:55Z drain READY → converged' '- 2026-10-11T07:10:18Z dismissed: drop d1.md' \
  '- 2026-10-11T07:24:02Z parked ready_for_release — PR https://x/pull/1 READY' '- 2026-10-11T09:40:56Z auto-finalized: queue empty after closeout'
out="$(ajt merged)"
check "AJ1 merged ⇒ every step done, label Done, no current" \
  "$(jq -r '"\([.steps[].state] | unique | join(","))|\(.label)|\(.current)|\(.steps | length)"' <<<"$out")" "done|Done|null|7"
check "AJ2 boundaries: picked starts Plan, brief saved starts Build, durations from the lines" \
  "$(jq -r '[.steps[] | "\(.id)=\(.started_at | .[11:19])/\(.duration_s)"] | join(" ")' <<<"$out")" \
  "pick=03:19:01/13 plan=03:19:14/3241 build=04:13:15/8345 heal=06:32:20/22 drain=06:32:42/2256 decide=07:10:18/824 merge=07:24:02/8214"
check "AJ3 the run starts at its first dated line; a step keeps its last 4 lines" \
  "$(jq -r '"\(.started_at)|\(.steps[4].lines | length)|\(.steps[4].lines[0] | .[0:13])"' <<<"$out")" "2026-10-11T03:19:01Z|4|owned drain s"
out="$(ajt ready_for_release)"
check "AJ4 parked ⇒ Merge is current and waiting on the owner" "$(jq -r '"\(.current)|\(.steps[6].state)|\(.steps[5].state)"' <<<"$out")" "merge|waiting|done"
# AJ4b: a park BEFORE the drain is no Merge evidence (run automate-2026-10-15-163325 L5, 2026-10-16: Launch
# Pad blocked, the lane read "Merge · escalated, step 7 of 7" with Pick..Decide green). It stays on Plan.
ajp '- 2026-10-11T08:00:00Z run created (lane L5 of p)' '- 2026-10-11T08:01:00Z picked a.md' \
  '- 2026-10-11T08:20:00Z ran /autonomous --single-iteration — no PR: Launch Pad blocked (Plan Review FAIL 3/3; owner chose Refine offline)' \
  '- 2026-10-11T08:20:05Z parked escalated (no PR) — Launch Pad blocked; revised brief draft kept'
out="$(ajt escalated)"
AJ4B_GOT='"\(.current)|\(.label)|\(.steps[0].state)|\(.steps[1].state)|\([.steps[2:][].state] | unique | join(","))|\(.steps[1].lines[-1] | .[0:16])"'
check "AJ4b a park before the drain stays on the step reached: Plan trouble, Build..Merge pending" \
  "$(jq -r "$AJ4B_GOT" <<<"$out")" "plan|Plan|done|trouble|pending|parked escalated"
sed 's/if test("^parked ") then \["park"\]/if test("^parked ") then ["merge"]/' "$SB" > "$MUT/lanes-aj4b.sh"
if ! cmp -s "$SB" "$MUT/lanes-aj4b.sh" && bash -n "$MUT/lanes-aj4b.sh"; then
  out="$( ( . "$MUT/lanes-aj4b.sh"; _lanes_timeline "$AJRF" "$AJ/lane/.supervisor" "$(jq -n '"2026-10-11T10:00:00Z" | fromdateiso8601')" escalated - ) )"
  check "AJ4c mutation (every park is Merge again) trips AJ4b: Merge current, Pick..Decide done" \
    "$(jq -r "$AJ4B_GOT" <<<"$out")" "merge|Merge|done|done|done,trouble|ran /autonomous "
else bad "AJ4c mutation did not apply (the park classification moved)"; fi
rm -f "$MUT/lanes-aj4b.sh"
# AJ4g: gate-auto.sh's records are filed by their code — an AUT-* gate (asked before the pick) on Pick, an LP-*
# gate (Launch Pad Phase 6) on Plan — whatever words their free-text reason carries (`re-drain`, `launch pad`).
ajp '- 2026-10-11T08:00:00Z run created (lane L1 of p)' \
  '- 2026-10-11T08:00:10Z auto-answered AUT-QUEUE: Process — folder source; no re-drain pending' \
  '- 2026-10-11T08:00:20Z auto-escalated AUT-RESUME: high_risk' '- 2026-10-11T08:01:00Z picked a.md' \
  '- 2026-10-11T08:10:00Z auto-answered LP-SAVE-NOTE: Save and exit — PASS with notes, max severity LOW' \
  '- 2026-10-11T08:11:00Z auto-escalated LP-SAVE: high_risk (item a.md)'
AJ4G_GOT='[.steps[] | "\(.id):" + ([.lines[] | select(startswith("auto-")) | split(" ")[1] | rtrimstr(":")] | join(","))] | join(" ")'
check "AJ4g auto-answered / auto-escalated AUT-* lines file under Pick, LP-* lines under Plan" \
  "$(ajt running | jq -r "$AJ4G_GOT")" "pick:AUT-QUEUE,AUT-RESUME plan:LP-SAVE-NOTE,LP-SAVE build: heal: drain: decide: merge:"
sed 's/test("^(auto-answered|auto-escalated) AUT-")/test("^(auto-escalated) AUT-")/' "$SB" > "$MUT/lanes-aj4g.sh"
if ! cmp -s "$SB" "$MUT/lanes-aj4g.sh" && bash -n "$MUT/lanes-aj4g.sh"; then
  out="$( ( . "$MUT/lanes-aj4g.sh"; _lanes_timeline "$AJRF" "$AJ/lane/.supervisor" "$(jq -n '"2026-10-11T10:00:00Z" | fromdateiso8601')" running - ) | jq -r "$AJ4G_GOT")"
  check "AJ4h mutation (the auto-answered AUT-* alternation dropped) files AUT-QUEUE by its reason (Drain) — the case AJ4g catches" \
    "$out" "pick:AUT-RESUME plan:LP-SAVE-NOTE,LP-SAVE build: heal: drain:AUT-QUEUE decide: merge:"
else bad "AJ4h mutation did not apply (the auto-answered classification moved)"; fi
rm -f "$MUT/lanes-aj4g.sh"
# AJ4i: the Merge arm matches `closeout ` with its space — a lane clone's start line `closeout-others: skipped`
# is no Merge evidence, nor is closeout.sh's colon-form skip line; both leave the lane on Pick.
ajp '- 2026-10-11T08:00:00Z run created (lane L1 of p)' '- 2026-10-11T08:00:05Z closeout-others: skipped — lane clone' \
  '- 2026-10-11T08:00:09Z closeout: skipped — pr not merged (open)'
check "AJ4i closeout-others (lane start) and closeout: skipped stay on Pick, never Merge" \
  "$(ajt running | jq -r '"\(.current)|\([.steps[] | select(.lines | length > 0) | .id] | join(","))"')" "pick|pick"
# AJ4j: run-started's first Progress line (`started run <id> from <source> (…)`, automate-helpers.sh) files under Pick
# like the older hand-written `run created` / `run started` lines — the real line of run automate-2026-12-17-202218's shape
ajp '- 2026-12-17T14:52:18Z started run automate-2026-12-17-202218 from backlog (21 items in the Queue, limit 43, parallel 5)'
check "AJ4j the run-started line (started run … from backlog (…)) files under Pick" \
  "$(ajt running - "$(jq -n '"2026-12-17T15:00:00Z" | fromdateiso8601')" | jq -r '"\(.current)|\([.steps[] | select(.lines | length > 0) | .id] | join(","))"')" "pick|pick"
# AJ4d: the no-PR RUN line's wording is not pinned — other Launch Pad phrasings reach Plan too; one that names
# the Supervisor (it started) or carries a PR URL still reaches Build.
aj4d() { ajp '- 2026-10-11T08:01:00Z picked a.md' "- 2026-10-11T08:20:00Z ran /autonomous $1" '- 2026-10-11T08:20:05Z parked escalated (no PR)'; ajt escalated | jq -r .current; }
check "AJ4d unpinned Launch Pad wordings reach Plan; Supervisor / a PR URL reach Build" \
  "$(aj4d '— blocked: Launch Pad NO-GO (no PR)'),$(aj4d '(aborted, status_reason launch_pad_blocked)'),$(aj4d '— no PR: Supervisor failed after Launch Pad'),$(aj4d '→ PR https://x/pull/9 (Launch Pad brief reused)')" \
  "plan,plan,build,build"
# AJ4e: the PINNED no-PR line (per-item-loop.md step 2) — its status_reason token decides Plan vs Build. The
# Plan-stage set is written out HERE (never read back from the code), and every other value of the closed
# AUTONOMOUS_RUN enum must read Build, so a new enum value has to be placed on purpose + mutation control.
AJ4E_PLAN="launch_pad_blocked user_aborted_at_launch_pad launch_pad_cant_ask_non_interactive user_discarded_at_phase_6
  user_aborted_at_no_go user_aborted_at_plan_review_fail rubric_dropped_from_brief concurrent_session_detected
  non_interactive_without_fallback invalid_max_iterations conflicting_mode_flags run_lock_held"
AJ4E_ENUM="$(grep -m1 '^- \*\*status_reason:\*\*' "$HERE/../skills/autonomous-loop/SKILL.md" | grep -o '"[a-z0-9_]*"' | tr -d '"')"
AJ4E_BUILD=""; for x in $AJ4E_ENUM; do case " $(echo $AJ4E_PLAN) " in *" $x "*) ;; *) AJ4E_BUILD="$AJ4E_BUILD $x" ;; esac; done
AJ4E_MISS=""; for x in $AJ4E_PLAN; do case " $(echo $AJ4E_ENUM) " in *" $x "*) ;; *) AJ4E_MISS="$AJ4E_MISS $x" ;; esac; done
aj4e() { local r=""; for x in "$@"; do r="$r$(aj4d "— no PR: $x (why)"),"; done; printf '%s' "${r%,}"; }
check "AJ4e every Plan-stage token is in the AUTONOMOUS_RUN enum, and the enum's other values number 13" \
  "${AJ4E_MISS:-none}|$(echo $AJ4E_BUILD | wc -w | tr -d ' ')" "none|13"
check "AJ4e2 every Plan-stage status_reason reaches Plan" "$(aj4e $AJ4E_PLAN | tr ',' '\n' | sort -u)" plan
check "AJ4e3 every other enum value reaches Build" "$(aj4e $AJ4E_BUILD | tr ',' '\n' | sort -u)" build
check "AJ4e4 a wrapped token still reads; unknown / free text fall back to the Launch Pad match" \
  "$(aj4d '— no PR: `user_aborted_at_no_go` (why)'),$(aj4d '— no PR: "supervisor_checkpoint" (why)'),$(aj4d '— no PR: (user_aborted_at_plan_review_fail) (why)'),$(aj4d '— no PR: unknown (Launch Pad blocked)'),$(aj4d '— no PR: unknown (no reason given)'),$(aj4d '— no PR: blocked by Launch Pad')" \
  "plan,build,plan,plan,build,plan"
has "AJ4e5 per-item-loop.md step 2 pins the no-PR line" "$(cat "$HERE/../skills/automate-loop/per-item-loop.md")" \
  '`<ts> ran /autonomous — no PR: <status_reason> (<one-line why>)`'
sed 's/"concurrent_session_detected", //' "$SB" > "$MUT/lanes-aj4e.sh"
if ! cmp -s "$SB" "$MUT/lanes-aj4e.sh" && bash -n "$MUT/lanes-aj4e.sh"; then
  out="$(ajp '- 2026-10-11T08:01:00Z picked a.md' '- 2026-10-11T08:20:00Z ran /autonomous — no PR: concurrent_session_detected (two briefs)' '- 2026-10-11T08:20:05Z parked escalated (no PR)'
         ( . "$MUT/lanes-aj4e.sh"; _lanes_timeline "$AJRF" "$AJ/lane/.supervisor" "$(jq -n '"2026-10-11T10:00:00Z" | fromdateiso8601')" escalated - ) | jq -r .current)"
  check "AJ4f mutation (a Plan-stage token dropped from planstop) reads Build — the case AJ4e2 catches" "$out" build
else bad "AJ4f mutation did not apply (planstop moved)"; fi
rm -f "$MUT/lanes-aj4e.sh"
# AJ2b: the driver's PINNED plan-end line `launch-pad saved <brief>` (per-item-loop.md step 2) starts Build. Run
# automate-2026-10-15-163325 L21–L25 (2026-10-21): the timeline matched only "brief saved", so every fresh-phase
# lane's Build read "no time recorded". progress-line-match.sh is the one matcher it shares with read-token-ledger.sh.
ajt0() { ( unset LOOMWRIGHT_LANES_PROGRESS_MATCH; . "$S"; _lanes_timeline "$AJRF" "$AJ/lane/.supervisor" "$(jq -n '"2026-10-11T10:00:00Z" | fromdateiso8601')" "$1" - ); }
aj2b() { ajp '- 2026-10-11T08:00:00Z run started' '- 2026-10-11T08:01:00Z picked a.md' "- 2026-10-11T08:20:00Z $1" \
    '- 2026-10-11T08:20:01Z auto_review suppressed (backup x.config-backup.json) — running the supervisor phase (fresh session)'
  "${2:-ajt}" running | jq -r '"\(.current)@\(.steps[2].started_at | .[11:19] // "null")"'; }
check "AJ2b every real plan-end spelling starts Build at its own time; other Launch Pad lines stay on Plan" \
  "$(aj2b 'launch-pad saved .supervisor/jobs/pending/x.md'),$(aj2b 'launch-pad: brief saved .supervisor/jobs/pending/x.md'),$(aj2b 'launch pad: brief saved x.md'),$(aj2b 'Launch Pad saved brief x.md'),$(aj2b 'launch-pad: Plan Review attempt 1/3 FAIL'),$(aj2b 'launch pad: Plan Review PASS 3/3; no brief saved yet')" \
  "build@08:20:00,build@08:20:00,build@08:20:00,build@08:20:00,plan@null,plan@null"
check "AJ2b2 the default matcher path (no override) resolves beside the entry point" "$(aj2b 'launch-pad saved x.md' ajt0)" "build@08:20:00"
check "AJ2b3 an unreadable matcher fails SAFE: the timeline still reads, the line is no Build start" \
  "$(LOOMWRIGHT_LANES_PROGRESS_MATCH="$T/no-such-matcher.sh" aj2b 'launch-pad saved x.md')" "plan@null"
sed 's/elif plan_end then \["plan", "build"\] elif/elif test("launch[ -]?pad"; "i") and test("brief saved"; "i") then ["plan", "build"] elif/' "$SB" > "$MUT/lanes-aj2b.sh"
if ! cmp -s "$SB" "$MUT/lanes-aj2b.sh" && bash -n "$MUT/lanes-aj2b.sh"; then
  aj2bm() { ( . "$MUT/lanes-aj2b.sh"; _lanes_timeline "$AJRF" "$AJ/lane/.supervisor" "$(jq -n '"2026-10-11T10:00:00Z" | fromdateiso8601')" "$1" - ); }
  check "AJ2b4 mutation (the old \"brief saved\" rule back) loses the pinned line's Build start — the case AJ2b catches" \
    "$(aj2b 'launch-pad saved x.md' aj2bm)" "plan@null"
else bad "AJ2b4 mutation did not apply (the plan-end classification moved)"; fi
rm -f "$MUT/lanes-aj2b.sh"
ajp '- 2026-10-11T08:00:00Z run started' '- 2026-10-11T08:01:00Z picked a.md' \
  '- 2026-10-11T08:30:00Z ran /autonomous → PR https://x/pull/2 (SUPERVISOR_RESULT completed; heal PASS iter 1)' \
  '- 2026-10-11T08:31:00Z owned drain started' '- 2026-10-11T08:40:00Z drain round 3: fixed'
out="$(ajt running)"
check "AJ5 drain round in the label; heal reached by the ran-/autonomous heal verdict; current duration runs to now" \
  "$(jq -r '"\(.label)|\(.steps[3].state)|\(.steps[4].state)|\(.steps[4].duration_s)"' <<<"$out")" "Drain · round 3|done|active|5340"
ajp '- 2026-10-11T08:00:00Z run started' '- 2026-10-11T08:01:00Z picked a.md'
printf '# State Log\n\n## Session\n- status: running\n- phase: EXECUTE\n\n## Decisions Log\n- phase: INIT, decision: guard_armed: ok, timestamp: 2026-10-11T08:02:00Z\n- phase: PRE_FLIGHT_SYNC, decision: preflight_clear, rationale: r, timestamp: 2026-10-11T08:03:00Z\n\n## Checkpoint\n- created: 2026-10-11T08:02:00Z\n- last_updated: 2026-10-11T08:03:00Z\n' > "$AJSM"
out="$(ajt running)"
check "AJ6 Supervisor state after the pick ⇒ Build current with its phase; Plan ends at the Supervisor start" \
  "$(jq -r '"\(.label)|\(.steps[1].duration_s)|\(.steps[2].started_at)|\(.phases | map(.phase) | join(","))"' <<<"$out")" \
  "Build · EXECUTE|60|2026-10-11T08:02:00Z|INIT,PRE_FLIGHT_SYNC"
sed -i.bak 's/created: 2026-10-11T08:02:00Z/created: 2026-10-11T07:00:00Z/; s/08:02:00Z\(.*\)INIT/07:00:00Z\1INIT/' "$AJSM"; sed -i.bak 's/timestamp: 2026-10-11T08:0[23]:00Z/timestamp: 2026-10-11T07:00:00Z/' "$AJSM"
out="$(ajt running)"
check "AJ7 a Supervisor state created BEFORE the pick (the previous item's) never shows" "$(jq -r '"\(.current)|\(.phase)|\(.phases | length)"' <<<"$out")" "plan|null|0"
printf '# State Log\n\n## Session\n- status: running\n- phase: FINALIZE\n' > "$AJSM"
check "AJ8 an undated running Supervisor state still names the phase (no time invented)" \
  "$(ajt running | jq -r '"\(.label)|\(.steps[2].started_at)"')" "Build · FINALIZE|null"
check "AJ8b … but only while the lane runs" "$(ajt stalled | jq -r '"\(.current)|\(.steps[1].state)"')" "plan|trouble"
check "AJ8c a lane removed unfinished stops (held), it did not fail; abandoned still reads trouble" \
  "$(ajt removed | jq -r '.steps[1].state')|$(ajt abandoned | jq -r '.steps[1].state')" "held|trouble"
# AJ8d–AJ8m: the real Supervisor phase (run automate-2026-10-15-163325, 2026-10-16: L8 and L9 sat in Phase 4.5
# with PRs #577 / #575 open while the timeline read "Build · EXECUTE" for hours). build-state.sh projects
# `phase:` from subtask_complete / session_end only, so it reads EXECUTE through FINALIZE and Phase 4.5, and the
# canonical Decisions Log is a TABLE with no timestamp (the `- phase: … timestamp:` bullets above are the only
# shape the timeline read). Fixtures below are the canonical shapes, copied from those lanes' state.md:
# `- last_checkpoint:` (no `created:`), so only the undated-live branch trusts the state.
AJSID=sess-aj8; AJLOG="$AJ/lane/.supervisor/logs/$AJSID.jsonl"; mkdir -p "$AJ/lane/.supervisor/logs"
aj_state() { # <table rows (| n | PHASE | decision | why |) …> — a canonical state.md, phase EXECUTE, status running
  { printf '# State Log\n\n## Session\n- session_id: %s\n- branch: feature/x\n- status: running\n- phase: EXECUTE\n\n## Decisions Log\n| # | Phase | Decision | Rationale |\n|---|-------|----------|-----------|\n' "$AJSID"
    printf '%s\n' "$@"; printf '\n## Checkpoint\n- last_checkpoint: 2026-10-11 (time not captured)\n- current_phase: INIT\n'; } > "$AJSM"; }
aj_log() { # <pr_created ts|-> — the session log: two subtask_complete + (optionally) the hook's pr_created
  { printf '{"event":"subtask_complete","ts":"2026-10-11T08:40:00Z","session_id":"%s"}\n' "$AJSID"
    printf '{"event":"agent_lifecycle","state":"working","ts":"2026-10-11T08:41:00Z"}\nnot json\n'
    [ "$1" = - ] || printf '{"event":"pr_created","ts":"%s","url":"https://x/pull/7","session_id":"%s"}\n' "$1" "$AJSID"; } > "$AJLOG"; }
ajp '- 2026-10-11T08:00:00Z run started' '- 2026-10-11T08:01:00Z picked a.md' '- 2026-10-11T08:20:00Z launch-pad: brief saved .supervisor/jobs/pending/x.md'
AJ8_GOT='"\(.current)|\(.label)|\(.steps[2].state)|\(.steps[2].ended_at)|\(.steps[3].state)|\(.steps[3].started_at)|\(.phase)"'
aj_state '| 1 | INIT | guard_armed: ok | none |' '| 2 | EXECUTE | subtasks merged | r |' \
  '| 3 | SELF_HEAL | brief_conformance: non-empty | 9 ACs |' '| 4 | SELF_HEAL | fix iteration 1 | review FAIL, fixed |'
aj_log 2026-10-11T09:00:00Z
check "AJ8d L9's shape (phase EXECUTE, SELF_HEAL table rows, PR opened) ⇒ Heal current from the PR's time, Build done; phase stays the recorded one" \
  "$(ajt running | jq -r "$AJ8_GOT")" "heal|Heal|done|2026-10-11T09:00:00Z|active|2026-10-11T09:00:00Z|EXECUTE"
has "AJ8d2 … Heal lists the PR line and the SELF_HEAL decisions" "$(ajt running | jq -r '.steps[3].lines | join(" / ")')" \
  "Supervisor opened the PR https://x/pull/7 — Phase 4.5 / Supervisor SELF_HEAL: brief_conformance: non-empty / Supervisor SELF_HEAL: fix iteration 1"
aj_state '| 1 | INIT | guard_armed: ok | none |' '| 2 | EXECUTE | subtask3 requeued | r |'
check "AJ8e L8's shape (no SELF_HEAL row yet, PR opened) ⇒ Heal by the PR alone" "$(ajt running | jq -r "$AJ8_GOT")" \
  "heal|Heal|done|2026-10-11T09:00:00Z|active|2026-10-11T09:00:00Z|EXECUTE"
aj_state '| 1 | INIT | guard_armed: ok | none |' '| 2 | SELF_HEAL | fix iteration 1 | r |'; aj_log -
check "AJ8f SELF_HEAL table rows alone (no PR event) ⇒ Heal reached, no time invented" \
  "$(ajt running | jq -r '"\(.current)|\(.steps[3].started_at)|\(.steps[2].state)"')" "heal|null|done"
check "AJ8g … table rows are trusted like phase: not once the lane stopped (Build from the saved brief, never Heal)" "$(ajt stalled | jq -r .current)" build
aj_state '| 1 | INIT | guard_armed: ok | none |' '| 2 | EXECUTE | r | r |'; aj_log 2026-10-11T07:30:00Z
check "AJ8h a pr_created before the pick (the previous item's session) never counts" "$(ajt running | jq -r '"\(.current)|\(.label)"')" "build|Build · EXECUTE"
aj_log 2026-10-11T09:00:00Z
check "AJ8i a dated PR event stands without the live predicate: a stalled lane past its PR is in trouble at Heal" \
  "$(ajt stalled | jq -r '"\(.current)|\(.steps[3].state)"')" "heal|trouble"
# AJ8j: the only dated Build line is retrospective (`ran /autonomous → PR`, written once /autonomous returned,
# after the PR that started Heal) ⇒ Build has no known start, never one later than its end.
ajp '- 2026-10-11T08:00:00Z run started' '- 2026-10-11T08:01:00Z picked a.md' \
  '- 2026-10-11T09:30:00Z ran /autonomous → PR https://x/pull/7 (SUPERVISOR_RESULT completed; heal PASS iter 1)' '- 2026-10-11T09:31:00Z owned drain started'
AJ8J_GOT='"\(.steps[2].started_at)|\(.steps[2].ended_at)|\(.steps[3].started_at)|\(.steps[3].ended_at)"'
check "AJ8j a retrospective Build line after the PR ⇒ Build started_at null, ended at the PR; Heal from the PR to the drain" \
  "$(ajt running | jq -r "$AJ8J_GOT")" "null|2026-10-11T09:00:00Z|2026-10-11T09:00:00Z|2026-10-11T09:31:00Z"
# Mutation controls: each evidence source removed turns its leg red.
ajp '- 2026-10-11T08:00:00Z run started' '- 2026-10-11T08:01:00Z picked a.md' '- 2026-10-11T08:20:00Z launch-pad: brief saved .supervisor/jobs/pending/x.md'
aj_state '| 1 | INIT | guard_armed: ok | none |' '| 2 | EXECUTE | subtask3 requeued | r |'; aj_log 2026-10-11T09:00:00Z
ajm() { ( . "$1"; _lanes_timeline "$AJRF" "$AJ/lane/.supervisor" "$(jq -n '"2026-10-11T10:00:00Z" | fromdateiso8601')" "${2:-running}" - ); }
sed 's/select(.event? == "pr_created")/select(.event? == "pr_created_off")/' "$SB" > "$MUT/lanes-aj8.sh"
if ! cmp -s "$SB" "$MUT/lanes-aj8.sh" && bash -n "$MUT/lanes-aj8.sh"; then
  check "AJ8k mutation (pr_created not read) turns AJ8e red: L8 reads Build · EXECUTE again" "$(ajm "$MUT/lanes-aj8.sh" | jq -r '"\(.current)|\(.label)"')" "build|Build · EXECUTE"
else bad "AJ8k mutation did not apply (the pr_created reader moved)"; fi
aj_state '| 1 | INIT | guard_armed: ok | none |' '| 2 | SELF_HEAL | fix iteration 1 | r |'; aj_log -
sed 's/printf "T\\t%s\\t%s\\n", ph, d }/}/' "$SB" > "$MUT/lanes-aj8.sh"
if ! cmp -s "$SB" "$MUT/lanes-aj8.sh" && bash -n "$MUT/lanes-aj8.sh"; then
  check "AJ8l mutation (table rows not read) turns AJ8f red: Build · EXECUTE" "$(ajm "$MUT/lanes-aj8.sh" | jq -r '"\(.current)|\(.label)"')" "build|Build · EXECUTE"
else bad "AJ8l mutation did not apply (the table-row reader moved)"; fi
ajp '- 2026-10-11T08:00:00Z run started' '- 2026-10-11T08:01:00Z picked a.md' \
  '- 2026-10-11T09:30:00Z ran /autonomous → PR https://x/pull/7 (SUPERVISOR_RESULT completed; heal PASS iter 1)' '- 2026-10-11T09:31:00Z owned drain started'
aj_state '| 1 | INIT | guard_armed: ok | none |'; aj_log 2026-10-11T09:00:00Z
sed 's/(if \$b0 != null and \$end != null and \$b0 > \$end then null else \$b0 end) as \$b/$b0 as $b/' "$SB" > "$MUT/lanes-aj8.sh"
if ! cmp -s "$SB" "$MUT/lanes-aj8.sh" && bash -n "$MUT/lanes-aj8.sh"; then
  check "AJ8m mutation (no retrospective-start guard) turns AJ8j red: Build starts after it ended" \
    "$(ajm "$MUT/lanes-aj8.sh" | jq -r "$AJ8J_GOT")" "2026-10-11T09:30:00Z|2026-10-11T09:00:00Z|2026-10-11T09:00:00Z|2026-10-11T09:31:00Z"
else bad "AJ8m mutation did not apply (the start guard moved)"; fi
rm -f "$MUT/lanes-aj8.sh"
# AJ8n–AJ8q: whose state it is. Real state files carry no `## Checkpoint created:` (1 of 23 lanes across 8 runs;
# the rest an agent-filled `last_checkpoint:` — a bare date, "(time not captured)", a fake midnight), so only
# the live branch trusted them and a stopped lane lost its Supervisor phase. A state whose `session_id` is the
# lane's own session (the 6th argument, the lane table's) is this item's: trusted like a running one, no time.
ajp '- 2026-10-11T08:00:00Z run started' '- 2026-10-11T08:01:00Z picked a.md'
aj_state '| 1 | INIT | guard_armed: ok | none |' '| 2 | EXECUTE | subtask 1 merged | r |'; aj_log -
ajo() { ( . "${3:-$S}"; _lanes_timeline "$AJRF" "$AJ/lane/.supervisor" "$(jq -n '"2026-10-11T10:00:00Z" | fromdateiso8601')" "$1" - "$2" ); }
AJ8N_GOT='"\(.current)|\(.label)|\(.steps[2].state)|\(.phase)|\(.phase_status)|\(.steps[2].started_at)"'
check "AJ8n a stopped lane whose state is its own session's keeps its phase: Build · EXECUTE in trouble, no time invented" \
  "$(ajo stalled "$AJSID" | jq -r "$AJ8N_GOT")" "build|Build · EXECUTE|trouble|EXECUTE|running|null"
check "AJ8o … another session's state (a previous item's, a hand copy) is still never shown" \
  "$(ajo stalled sess-other | jq -r '"\(.current)|\(.phase)"'),$(ajo stalled "" | jq -r '"\(.current)|\(.phase)"'),$(ajo stalled - | jq -r '"\(.current)|\(.phase)"')" \
  "plan|null,plan|null,plan|null"
aj_state '| 1 | INIT | guard_armed: ok | none |' '| 2 | SELF_HEAL | fix iteration 1 | r |'
check "AJ8p … its SELF_HEAL table rows reach Heal on a stopped lane (AJ8g's case, now with identity)" \
  "$(ajo died "$AJSID" | jq -r '"\(.current)|\(.steps[3].state)|\(.steps[3].lines[0])"')" "heal|trouble|Supervisor SELF_HEAL: fix iteration 1"
aj_state '| 1 | INIT | guard_armed: ok | none |' '| 2 | EXECUTE | subtask 1 merged | r |'
sed 's/((\$lsid != "" and (\$s.session_id \/\/ "") == \$lsid) or/(false or/' "$SB" > "$MUT/lanes-aj8n.sh"
if ! cmp -s "$SB" "$MUT/lanes-aj8n.sh" && bash -n "$MUT/lanes-aj8n.sh"; then
  check "AJ8q mutation (identity never trusted) turns AJ8n red: the stopped lane falls back to Plan, no phase" \
    "$(ajo stalled "$AJSID" "$MUT/lanes-aj8n.sh" | jq -r '"\(.current)|\(.phase)"')" "plan|null"
else bad "AJ8q mutation did not apply (the identity predicate moved)"; fi
rm -f "$MUT/lanes-aj8n.sh"
rm -f "$AJLOG"
ajp '- 2026-10-11T08:00:00Z run started' '- 2026-10-11T08:01:00Z picked a.md'   # AJ9 reads the AJ6 run file
rm -f "$AJSM"
check "AJ9 a question ⇒ the current step waits on the owner" "$(ajt awaiting_input | jq -r '.steps[1].state')" waiting
rm -f "$AJRF"
check "AJ10 no run file ⇒ Pick current, held, started from last_launch_utc" \
  "$(ajt created 2026-10-11T07:59:00Z | jq -r '"\(.current)|\(.steps[0].state)|\(.started_at)|\([.steps[1:][].state] | unique | join(","))"')" \
  "pick|held|2026-10-11T07:59:00Z|pending"
J="$(sj)"
check "AJ11 lane-status --json carries timeline, started_at and run_started_at" \
  "$(jq -r '"\(has("run_started_at"))|\(.lanes | map(.timeline | type) | unique | join(","))|\(.lanes | map(has("started_at")) | all)"' <<<"$J")" "true|object|true"
# AJ11b–AJ11c: lane-status hands _lanes_timeline the lane table's session id — a stopped lane of the fixture
# fleet with its own session's state keeps its phase through the real reader; another session's does not.
AJL="$(jq -r '[.lanes[] | select(.state != "running" and .state != "removed" and .state != "abandoned")][0].lane // empty' <<<"$J")"
AJLP="$(awk -F'\t' -v l="$AJL" '$1 == l { p = $2 } END { print p }' "$TABLE2")"; AJLS="$(awk -F'\t' -v l="$AJL" '$1 == l { s = $7 } END { print s }' "$TABLE2")"
if [ -n "$AJL" ] && [ -d "$AJLP/.supervisor" ] && [ -n "$AJLS" ] && [ "$AJLS" != - ]; then
  printf '# State Log\n\n## Session\n- session_id: %s\n- status: running\n- phase: EXECUTE\n\n## Checkpoint\n- last_checkpoint: 2026-10-11 (time not captured)\n' "$AJLS" > "$AJLP/.supervisor/state.md"
  check "AJ11b lane-status passes the lane's session id: stopped $AJL with its own state reads phase EXECUTE" \
    "$(sj | jq -r --arg l "$AJL" '.lanes[] | select(.lane == $l) | .timeline.phase')" EXECUTE
  sed -i.bak "s/^- session_id: .*/- session_id: sess-not-$AJL/" "$AJLP/.supervisor/state.md"
  check "AJ11c … and another session's state is not shown" "$(sj | jq -r --arg l "$AJL" '.lanes[] | select(.lane == $l) | .timeline.phase')" null
  rm -f "$AJLP/.supervisor/state.md" "$AJLP/.supervisor/state.md.bak"
else bad "AJ11b no stopped fixture lane with a session id to test (lane=[$AJL] sid=[$AJLS])"; fi
has "AJ12 the --verbose plain view draws the steps line" "$(run lane-status "$RF2" --verbose)" "    steps: [Pick"
check "AJ13 no wave built yet ⇒ waves is an empty list" "$(jq -c '.waves' <<<"$J")" "[]"
cp "$RF2" "$RF2.aj13"
printf '%s\n' '- wave built: wave/w3 — PR https://github.com/o/r/pull/474 (lanes: L1 PR #470; ci pass)' \
  '- 2026-10-13T00:15:43Z wave built (by hand; owner: push it): wave/p-w4 — PR https://github.com/o/r/pull/506 (lanes: L1 PR #502)' \
  '- 2026-10-13T00:20:00Z wave PR #506 ci re-run PASS' >> "$RF2"
check "AJ14 waves: every wave-build record, oldest first — an undated hand line and a parenthesised colon included" \
  "$(sj | jq -r '[.waves[] | "\(.wave)|\(.branch)|\(.pr)|\(.built_at)"] | join(" ")')" \
  "3|wave/w3|https://github.com/o/r/pull/474|null 4|wave/p-w4|https://github.com/o/r/pull/506|2026-10-13T00:15:43Z"
has "AJ15 the --verbose plain view names the wave PR" "$(run lane-status "$RF2" --verbose)" "wave 4 PR: https://github.com/o/r/pull/506  branch=wave/p-w4"
mv "$RF2.aj13" "$RF2"
# AJ16–AJ22: removed lanes and waves, from a hand-written lane table (no lane process, no gh). A removed lane's
# clone is gone; lane-status reads its run file from the salvage copy lane-remove kept, else the parent's
# `fleet closeout: <lane> … done (PR …)` line — so a lane that landed reads Done, not "Pick ✕".
AK="$T/ak"; AKP="$AK/primary"; AKL="$AK/primary-lanes/pk"; mkdir -p "$AKP/.supervisor/automate" "$AKL"
AKRF="$AKP/.supervisor/automate/pk.md"; AKT="$AKP/.supervisor/automate/pk.lanes"
printf '# Automate Run: pk\n\n## Run Config\n- parallel: 3\n\n## Progress\n%s\n%s\n%s\n' \
  '- 2026-10-14T16:00:00Z run started' \
  '- 2026-10-15T02:06:59Z wave built: wave/pk-w1 — PR https://github.com/o/r/pull/51 (lanes: L1 PR #48, L2 PR #50; ci pass; release skipped)' \
  '- fleet closeout: L2 reqs/b.md done (PR https://github.com/o/r/pull/50)' > "$AKRF"
aksv() { mkdir -p "$AKL/salvage/$1/supervisor/automate"; printf '%s\n' "${@:3}" > "$AKL/salvage/$1/supervisor/automate/$2.md"; }
aksv L1-removed-20261014T120000Z-1 pk-L1 '# Automate Run: pk-L1' '## Status: running' '' '## Current' '- item: reqs/a.md | status: running | pr: https://github.com/o/r/pull/1 | branch: old'
aksv L1-removed-20261015T022615Z-37742 pk-L1 '# Automate Run: pk-L1' '## Status: done' '' '## Current' \
  '- item: reqs/a.md | status: done | pr: https://github.com/o/r/pull/48 | branch: feature/a' '' '## Progress' \
  '- 2026-10-14T16:34:52Z run started' '- 2026-10-14T16:35:00Z picked reqs/a.md' '- 2026-10-15T02:25:19Z auto-finalized: queue empty after closeout'
aksv L10-removed-20261016T000000Z-9 pk-L1 '# Automate Run: pk-L1' '## Status: running' '' '## Current' '- item: reqs/z.md | status: running | pr: https://github.com/o/r/pull/999 | branch: wrong'
{ printf '#lane\tpath\titem\trun_id\tpid\tpid_start\tsession_id\tstate\tlast_launch_utc\tblocked_reason\n'
  printf '%s\n' "L1 reqs/a.md removed" "L2 reqs/b.md removed" "L3 reqs/c.md removed" "L4 reqs/d.md created" "L5 reqs/e.md abandoned" \
    | while read -r akn akit akst; do printf '%s\t%s\t%s\tpk-%s\t-\t-\t-\t%s\t2026-10-15T00:31:53Z\t-\n' "$akn" "$AKL/$akn" "$akit" "$akn" "$akst"; done
  } > "$AKT"
akd() { ( . "$S"; _lanes_status_doc "$AKT" pk "$AKP" ); }
akl() { jq -r --arg l "$1" ".lanes[] | select(.lane == \$l) | $2" <<<"$AKJ"; }
AKJ="$(akd)"
check "AJ16 removed + salvaged run file done ⇒ outcome done, PR/branch from the NEWEST own copy (never L10's), every step done, ended at its last dated line" \
  "$(akl L1 '"\(.state)|\(.outcome)|\(.pr)|\(.branch)|\(.ended_at)|\(.timeline.label)|\([.timeline.steps[].state] | unique | join(","))|\(.started_at)"')" \
  "removed|done|https://github.com/o/r/pull/48|feature/a|2026-10-15T02:25:19Z|Done|done|2026-10-14T16:34:52Z"
check "AJ17 removed, no salvage, the parent's fleet closeout line ⇒ outcome done, PR from that line, no end time invented" \
  "$(akl L2 '"\(.outcome)|\(.pr)|\(.ended_at)|\(.timeline.label)"')" "done|https://github.com/o/r/pull/50|null|Done"
check "AJ18 removed with neither ⇒ outcome removed, its step held (not trouble)" \
  "$(akl L3 '"\(.outcome)|\(.timeline.current)|\(.timeline.steps[0].state)"')" "removed|pick|held"
check "AJ19 abandoned ⇒ outcome abandoned; a lane not launched has no outcome and no end" \
  "$(akl L5 .outcome)|$(akl L4 '"\(.outcome)|\(.ended_at)"')" "abandoned|null|null"
check "AJ20 a wave whose every lane landed reads merged; the live lanes no wave carries are the next wave (removed/abandoned left out)" \
  "$(jq -r '"\([.waves[] | "\(.wave):\(.state):\(.lanes | join(","))"] | join(" "))|\(.next_wave.wave):\(.next_wave.lanes | join(","))"' <<<"$AKJ")" \
  "1:merged:L1,L2|2:L4"
sed -i.bak '/fleet closeout: L2/d' "$AKRF"
check "AJ21 one lane not landed yet ⇒ the wave reads open" "$(akd | jq -r '.waves[0].state')" open
sed -i.bak 's/^- parallel: 3$/- parallel: 1/' "$AKRF"
check "AJ22 single-lane mode ⇒ no next wave" "$(akd | jq -c '.next_wave')" null
sed -i.bak 's/^- parallel: 1$/- parallel: 3/' "$AKRF"
AKV="$( . "$S"; _lanes_render "$(akd)" )"
has "AJ23 the plain view names each wave's state and lanes" "$AKV" "branch=wave/pk-w1  built 2026-10-15T02:06:59Z  open  lanes L1,L2"
has "AJ23b … the wave not built yet" "$AKV" "wave 2 (not built yet): lanes L4"
has "AJ23c … and how a removed lane ended, and when" "$AKV" "L1  removed — done  item=reqs/a.md  pr=https://github.com/o/r/pull/48  ended=2026-10-15T02:25:19Z"
