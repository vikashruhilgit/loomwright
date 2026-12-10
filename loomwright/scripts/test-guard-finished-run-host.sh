#!/usr/bin/env bash
# test-guard-finished-run-host.sh — a FINISHED Supervisor run no longer gates publishes under host mode
# (lane L1 / L3 of run automate-2026-12-09-005520, PRs #1130 / #1135).
#
# Under host mode the lane's repo `.supervisor/state.md` is the seed Context-Keeper wrote at INIT
# (`status: running`, `phase: INIT`); nothing deterministic ever closes it, because the projector
# (build-state.sh) writes only the gate-dir copy. When the run ends, its log gets `session_end` and the
# projected gate copy — the SAME session id — reads completed / failed. The guard's host-mode UNION read
# the stale seed as live anyway, so every later push on the run's branch, from a resume or a fix re-drain
# in a NEW Claude Code session, was asked for a finalize-gate marker only the long-gone session could
# have written.
#
# Every leg drives the REAL PreToolUse[Bash] guard (guard-finalize-publish.sh on a hook payload) from a
# FRESH session: a new payload session id, no finalize-gate marker, no guard state. The gate copy is
# produced by the REAL projector from the run's log; only the network is stubbed (origin is a local bare
# repo, and an allowed push is then run for real against it).
#   F1  finished run (session_end completed), fresh session        -> push allowed, lands; --if-live not_live
#   F2  finished by the stranded close-out (session_end failed)    -> push allowed (the L1 shape)
#   F3  fix re-drain: a fix commit on top of a parking marker      -> refold line + push allowed, lands
#   L1  live run (subtask_complete last, no session_end)           -> push denied (no marker)
#   L2  gate copy reads terminal but the log's last event is NOT session_end -> still live, denied
#   L3  gate copy from an OLDER session, repo seed names a new live one -> still live, denied (union kept)
#   L4  resumed run: session_end, then a later subtask_complete     -> live again, denied
#   R1  resumed: the seed re-written after the session_end (a --continue's Context-Keeper)  -> live, denied
#   R2  an /automate run spawn pending at the run root (a --continue about to resume)      -> live, denied
#   R3  a live `supervisor:` run-lock holder at the run root                               -> live, denied
#   R4  a session_end with no ts (cannot date the end against the seed)                    -> live, denied
#   W1  lost worker on a live run: write-marker --if-live refuses children_unsettled; push denied
#
# HARNESS RULE (as test-guard-finalize-publish.sh): the payload goes to the guard by here-string, never a pipe.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD="$HERE/guard-finalize-publish.sh"
PROJECTOR="$HERE/build-state.sh"
REFOLD="$HERE/release-refold.sh"
REALBASH="$(command -v bash)"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
for c in jq git; do command -v "$c" >/dev/null 2>&1 || { echo "FATAL $c required" >&2; exit 1; }; done

# The fixture logs carry fixed 2026-12-09 timestamps, and build-state.sh's staleness backstop turns a run whose
# newest owner line is LOOMWRIGHT_STALE_RUN_SECONDS (default 86400) old into `failed`. Without this pin every leg
# that needs a LIVE run (L1) went red the day after the fixture was written. No leg here is about staleness.
export LOOMWRIGHT_STALE_RUN_SECONDS=3153600000
TMP="$(mktemp -d "${TMPDIR:-/tmp}/guard-finished-run.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"

PSID="f4b7d0cb-0000-4000-8000-000000000001"   # the run's plugin session id
BR="feature/ready-means-every-check-green"
PARK_CC="cc-parking-session"                  # the Claude Code session that ran Supervisor (gone)
FRESH_CC="cc-fresh-resume-session"            # the resume / fix re-drain session (new)

# lane <name> — a lane clone on $BR (one commit, pushed to a bare origin), its gate dir outside the clone,
# and the INIT seed Context-Keeper writes: running / INIT, no `- branch:` line (L1's seed verbatim in shape).
# Sets R (clone), G (gate dir), O (origin)
lane() {
  R="$TMP/$1/lane"; G="$TMP/$1/state/lane-$1"; O="$TMP/$1/origin.git"
  mkdir -p "$R" "$G/logs" && chmod 700 "$TMP/$1/state" "$G" "$G/logs"
  git init -q --bare "$O"
  ( cd "$R" && git init -q . && git config user.email t@e.x && git config user.name t \
      && echo a > a && git add a && git commit -qm init && git branch -M "$BR" \
      && git remote add origin "$O" && git push -q origin "HEAD:$BR" ) >/dev/null 2>&1 || { echo "FATAL lane setup" >&2; exit 1; }
  printf '.supervisor/\n' > "$R/.git/info/exclude"
  mkdir -p "$R/.supervisor"
  seed "$PSID"
}
# seed <sid> [touch stamp] — Context-Keeper's last write of the repo seed; dated 2026-12-09 01:30Z (before every
# fixture's session_end) unless a stamp is given, `now` keeps the write time (a resume re-writing it)
seed() {
  printf '## Session\n- session_id: %s\n- task_id: t1\n- status: running\n- phase: INIT\n\n## Task\nx\n' "$1" > "$R/.supervisor/state.md"
  [ "${2:-}" = now ] || TZ=UTC touch -t "${2:-202612090130.00}" "$R/.supervisor/state.md"
}
# log <lines...> — the run's gate-dir session log (owner = the parking session), then the REAL projector
log() {
  local f="$G/logs/$PSID.jsonl" l
  printf '{"event":"session_start","session_id":"%s","cc_session_id":"%s","ts":"2026-12-09T00:00:00Z"}\n' "$PSID" "$PARK_CC" > "$f"
  for l in "$@"; do
    case "$l" in
      child-ok) printf '{"event":"agent_identity","agent_id":"w1","cc_session_id":"%s"}\n{"event":"agent_lifecycle","state":"ended","agent_id":"w1","seam":"subagent_stop","cc_session_id":"%s"}\n' "$PARK_CC" "$PARK_CC" ;;
      child-lost) printf '{"event":"agent_identity","agent_id":"w2","cc_session_id":"%s"}\n' "$PARK_CC" ;;
      subtask) printf '{"event":"subtask_complete","session_id":"%s","cc_session_id":"%s","ts":"2026-12-09T01:00:00Z"}\n' "$PSID" "$PARK_CC" ;;
      end-completed) printf '{"event":"session_end","session_id":"%s","cc_session_id":"%s","status":"completed","ts":"2026-12-09T02:00:00Z"}\n' "$PSID" "$PARK_CC" ;;
      end-stranded) printf '{"event":"session_end","type":"session_end","session_id":"%s","cc_session_id":"%s","status":"failed","reason":"session_ended_without_completion","ts":"2026-12-09T03:39:21Z"}\n' "$PSID" "$PARK_CC" ;;
    esac >> "$f"
  done
  project
}
project() { ( cd "$R" && LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$G" "$REALBASH" "$PROJECTOR" "$PSID" "$R" ) >/dev/null 2>&1; }
gate_status() { sed -nE 's/^- status:[[:space:]]*//p' "$G/state.md" 2>/dev/null | head -1; }
# fresh — the publishing session is a fresh one: no finalize-gate marker for it, no guard state, no log of its own
fresh() {
  local f
  for f in "$G/logs/$FRESH_CC.jsonl" "$G/guard" "$R/.supervisor/guard" "$R/.supervisor/logs"; do
    [ -e "$f" ] && { echo "FATAL not a fresh session: $f" >&2; exit 1; }
  done
  return 0
}
# guard <command> — the real hook, host mode on, a fresh payload session id. Sets RC / OUT / ERR
guard() {
  local p
  p="$(jq -n -c --arg c "$1" --arg s "$FRESH_CC" --arg d "$R" '{session_id:$s, cwd:$d, hook_event_name:"PreToolUse", tool_name:"Bash", tool_input:{command:$c}}')"
  OUT="$(cd "$R" && LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$G" CLAUDE_PROJECT_DIR="$R" "$REALBASH" "$GUARD" 2>"$TMP/err" <<<"$p")"; RC=$?
  ERR="$(cat "$TMP/err")"
}
marker() { WOUT="$(cd "$R" && LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$G" CLAUDE_PROJECT_DIR="$R" "$REALBASH" "$GUARD" write-marker "$@" 2>/dev/null)"; WRC=$?; }
push_lands() { git -C "$R" push -q origin "HEAD:$BR" >/dev/null 2>&1 && [ "$(git -C "$O" rev-parse "$BR")" = "$(git -C "$R" rev-parse HEAD)" ]; }
PUSH="git push origin HEAD:$BR"

echo "== finished run: the stale INIT seed does not gate a fresh session's push =="
# F1
lane f1; log child-ok subtask end-completed; fresh
[ "$(gate_status)" = completed ] || no "F1 fixture: the projector did not close the gate copy ($(gate_status))"
guard "$PUSH"
if [ "$RC" = 0 ] && [ -z "$OUT" ] && push_lands; then ok "F1: session_end completed, fresh session, no marker -> push allowed and lands"
else no "F1: rc=$RC out=$OUT err=$ERR"; fi
marker --if-live
if [ "$WRC" = 0 ] && printf '%s' "$WOUT" | jq -e '.status == "not_live"' >/dev/null 2>&1 && [ ! -e "$G/logs/$PSID.finalize-gate" ]; then
  ok "F1: write-marker --if-live reads the finished run as not live (nothing written)"
else no "F1 --if-live: rc=$WRC out=$WOUT"; fi

# F2 — L1's shape: the session died; the stranded close-out wrote session_end failed
lane f2; log child-ok subtask end-stranded; fresh
[ "$(gate_status)" = failed ] || no "F2 fixture: gate copy reads $(gate_status), want failed"
guard "$PUSH"
if [ "$RC" = 0 ] && [ -z "$OUT" ] && push_lands; then ok "F2: stranded close-out (session_end failed), fresh session -> push allowed and lands"
else no "F2: rc=$RC out=$OUT err=$ERR"; fi

echo "== fix re-drain after a fix commit (L3 / PR #1135) =="
# F3 — the parking session's marker names the old head; the fix worker commits, then runs the drain's push list
lane f3; log child-ok subtask end-completed; fresh
old="$(git -C "$R" rev-parse HEAD)"
printf '{"children_check":"settled","children_status":"settled","head_sha":"%s","ts":"2026-12-09T02:00:00Z"}\n' "$old" > "$G/logs/$PSID.finalize-gate"
( cd "$R" && echo fix >> a && git commit -qam "fix: review finding" ) >/dev/null 2>&1
okf=1
for line in "bash $REFOLD" "$PUSH"; do
  guard "$line"
  [ "$RC" = 0 ] && [ -z "$OUT" ] || { okf=0; no "F3: '$line' denied: rc=$RC out=$OUT"; }
done
if [ "$okf" = 1 ] && push_lands; then ok "F3: fix commit past the parking marker -> the drain's refold + push lines are allowed; the fix lands"
elif [ "$okf" = 1 ]; then no "F3: allowed but the push did not land"; fi

echo "== a live run is still gated =="
# L1 — live: workers settled, no session_end yet
lane l1; log child-ok subtask; fresh
[ "$(gate_status)" = running ] || no "L1 fixture: gate copy reads $(gate_status), want running"
guard "$PUSH"
if [ "$RC" = 2 ] && grep -q '"permissionDecision":"deny"' <<<"$OUT" && grep -q 'finalize_publish_guard' <<<"$OUT$ERR"; then ok "L1: live run (no session_end), fresh session, no marker -> denied"
else no "L1: rc=$RC out=$OUT"; fi

# L2 — the gate copy says completed but the log does not back it (last relevant event subtask_complete)
lane l2; log child-ok subtask; fresh
sed -i.bak -e 's/^- status: running/- status: completed/' "$G/state.md" && rm -f "$G/state.md.bak"
guard "$PUSH"
if [ "$RC" = 2 ]; then ok "L2: a terminal gate copy the log does not back (no session_end last) -> still live, denied"
else no "L2: rc=$RC out=$OUT"; fi

# L3 — the gate copy is an OLDER run's (other session id, completed); the repo seed names a new live run
lane l3; log child-ok subtask end-completed; seed "a11a11a1-0000-4000-8000-00000000000b"; fresh
guard "$PUSH"
if [ "$RC" = 2 ]; then ok "L3: gate copy from an older session + a new live seed -> still live, denied (the union keeps a missing/stale gate copy from allowing)"
else no "L3: rc=$RC out=$OUT"; fi

# L4 — resumed after the end: session_end, then the resumed run completed another subtask (projected running)
lane l4; log child-ok subtask end-stranded subtask; fresh
[ "$(gate_status)" = running ] || no "L4 fixture: gate copy reads $(gate_status), want running"
guard "$PUSH"
if [ "$RC" = 2 ]; then ok "L4: a run resumed after its session_end (subtask_complete last) -> live, denied"
else no "L4: rc=$RC out=$OUT"; fi

echo "== a finished-looking run that was picked up again stays live =="
# R1 — /supervisor --continue: Context-Keeper re-wrote the seed after the stranded close-out's session_end
lane r1; log child-ok subtask end-stranded; seed "$PSID" now; fresh
guard "$PUSH"
if [ "$RC" = 2 ]; then ok "R1: the seed re-written after the session_end (a resume) -> live, denied"
else no "R1: rc=$RC out=$OUT"; fi

# R2 — an /automate --continue spawn is pending at the run root
lane r2; log child-ok subtask end-stranded; fresh
mkdir -p "$R/.supervisor/automate"; printf '{"next": "run-result"}\n' > "$R/.supervisor/automate/run-x.next-step.json"
guard "$PUSH"
if [ "$RC" = 2 ]; then ok "R2: an /automate run spawn pending at the run root -> live, denied"
else no "R2: rc=$RC out=$OUT"; fi

# R3 — a live standalone Supervisor holds the run lock (this test process is the holder)
lane r3; log child-ok subtask end-stranded; fresh
if ( cd "$R" && LOOMWRIGHT_HOLDER_PID=$$ "$REALBASH" "$HERE/run-lock.sh" acquire --owner "supervisor:$PSID" --root "$R" ) >/dev/null 2>&1; then
  guard "$PUSH"
  if [ "$RC" = 2 ]; then ok "R3: a live supervisor: run-lock holder -> live, denied"
  else no "R3: rc=$RC out=$OUT"; fi
  ( cd "$R" && "$REALBASH" "$HERE/run-lock.sh" release --owner "supervisor:$PSID" --root "$R" --force-unlock ) >/dev/null 2>&1
  guard "$PUSH"
  if [ "$RC" = 0 ]; then ok "R3 control: the lock released -> the same run reads ended, allowed"
  else no "R3 control: rc=$RC out=$OUT"; fi
else no "R3 fixture: run-lock acquire failed"; fi

# R4 — a session_end with no ts: the end cannot be dated against the seed
lane r4; log child-ok subtask; printf '{"event":"session_end","session_id":"%s","status":"failed"}\n' "$PSID" >> "$G/logs/$PSID.jsonl"; project; fresh
guard "$PUSH"
if [ "$RC" = 2 ]; then ok "R4: session_end without a ts -> can't tell, live, denied"
else no "R4: rc=$RC out=$OUT"; fi

echo "== a lost worker is still refused =="
# W1 — live run whose worker never reached a terminal row
lane w1; log child-ok child-lost subtask; fresh
marker --if-live
if [ "$WRC" != 0 ] && printf '%s' "$WOUT" | jq -e '.status == "refused"' >/dev/null 2>&1 && grep -q 'children_unsettled' <<<"$WOUT" && [ ! -e "$G/logs/$PSID.finalize-gate" ]; then
  ok "W1: live run with a lost worker -> write-marker --if-live refuses children_unsettled, no marker"
else no "W1 write-marker: rc=$WRC out=$WOUT"; fi
guard "$PUSH"
if [ "$RC" = 2 ]; then ok "W1: ... and the push stays denied"
else no "W1 push: rc=$RC out=$OUT"; fi

echo
echo "passed: $pass  failed: $fail"
[ "$fail" = 0 ]
