declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# 03c-closeout-sidecars — the AC, AK, AN, AO, AP, AE and AE6-AE7 sections, moved verbatim out of
# 03-fixes-to-finalize.sh (2026-12-11) so each runs in its own pool group: they build their own parents
# and lanes and read only what 00-shared.sh sets.
# ---- AC: a lane whose run wrote an Orchestrator task plan is removable with no hand push -------------
# Operator-run 2026-10-10 Phase 0.2: the plan (`.supervisor/requirements/<slug>-plan.md`, a meta-managed
# path) rode neither wave-end push, so after a "closeout complete" re-run lane-remove still refused
# `metadata not pushed (local_ahead 1)` until a hand meta-sync push. Same real scripts as AB; the stub's
# status counts EVERY managed file that differs from its fake remote, as the real status does.
ac() { REMOTE11="$T/remote-ac" LOOMWRIGHT_LANES_META_SYNC="$T/meta-f11.sh" LOOMWRIGHT_LANES_HELPERS="$SC/automate-helpers.sh" \
  LOOMWRIGHT_LANES_TRAIL="$T/ab-spy.sh" LOOMWRIGHT_GH_BIN="$T/ab-gh" bash "${AC_S:-$S}" "$@" 2>&1; }
PARENT6=automate-2026-10-10-090000; RF6="$P/.supervisor/automate/$PARENT6.md"; LR6="$T/work/primary-lanes/$PARENT6"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENT6" > "$RF6"
ac_lane() { # <n> <pr> — an AB-shaped lane (own parent) at ready_for_release whose run also wrote a task plan
  local rq=".supervisor/requirements/t/ac$1.md"
  run lane-create "$RF6" "$(tal_item "$1")" "$1" >/dev/null; ABL="$LR6/L$1"; ABRF="$ABL/.supervisor/automate/$PARENT6-L$1.md"
  LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$ABL" --owner-command "$OWN" >/dev/null; wait_gone "$ABL"
  mkdir -p "$ABL/.supervisor/requirements/t" "$ABL/.supervisor/jobs/done"
  printf '# ac\n\n## Status: pending\n' > "$ABL/$rq"
  printf '# brief\n- **Source requirement:** %s\n\n## Outcome\n- **PR:** %s\n' "$rq" "$2" > "$ABL/.supervisor/jobs/done/2026-10-10-ac$1.md"
  printf '# Automate Run: %s-L%s\n\n## Status: paused\n\n## Source\n- backlog: lane\n\n## Run Config\n- limit: 1\n\n## Queue\n- [ ] %s\n\n## Current\n- item: %s | status: ready_for_release | pr: %s | branch: feature/ac\n- pause_reason: ready_for_release\n\n## Progress\n- 2026-10-10T00:00:00Z drain READY\n' \
    "$PARENT6" "$1" "$rq" "$rq" "$2" > "$ABRF"
  printf '# Task Plan: ac%s\n\n## EPIC ac%s\n- [x] **ac%s-1** do it\n' "$1" "$1" "$1" > "$ABL/.supervisor/requirements/ac$1-plan.md"
}
mkdir -p "$T/remote-ac"; PAC="https://github.com/o/r/pull/61"; PLAC=".supervisor/requirements/ac1-plan.md"
ac_lane 1 "$PAC"; L511="$ABL"
printf '# claim\n\n## Status: done\n- **PR:** %s\n' "$PAC" > "$L511/.supervisor/requirements/claimed-plan.md"
out="$(STUB_PR_STATE=OPEN ac lane-convert-ready "$L511")"; rc=$?
check "AC1 wave-end conversion (PR open) exits 0 and pushes the task plan with the non-claim files" \
  "$rc:$(cmp -s "$L511/$PLAC" "$T/remote-ac/$PLAC" && echo pushed)" "0:pushed"
check "AC1b … a *-plan.md carrying a done heading is a claim: never on the exact list" \
  "$([ -e "$T/remote-ac/.supervisor/requirements/claimed-plan.md" ] && echo pushed || echo kept-local)" kept-local
rm -f "$L511/.supervisor/requirements/claimed-plan.md"
out="$(STUB_PR_STATE=MERGED ac lane-convert-ready "$L511")"; rc=$?
check "AC2 the merged re-run closes out (exit 0, closeout complete)" "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '; closeout complete$' | tr -d ' ')" "0:1"
has "AC2b … and its last line names the state the lane now reads, not a conversion" "$(printf '%s\n' "$out" | tail -n1)" \
  "lane-convert-ready: L1 reads done / awaiting_go (a re-run converts nothing); metadata pushed to test-meta"
hasnt "AC2c … never 'converted … to awaiting_merge' on a re-run" "$(printf '%s\n' "$out" | tail -n1)" "converted L1 to awaiting_merge"
out="$(ac lane-remove "$L511")"; rc=$?
check "AC3 lane-remove then removes the lane — no hand meta-sync push" "$rc:$([ -d "$L511" ] && echo kept || echo removed)" "0:removed"
has "AC3b … reading lane-remove: removed" "$out" "lane-remove: removed L1 "
# AC4 mutation control: the same lane lifecycle with the task-plan line dropped from the exact list
# reproduces the incident — closeout complete, then lane-remove refuses on the one unpushed plan.
sed 's|"\$LN_DIR"/.supervisor/requirements/\*-plan.md ||' "$SB" > "$MUT/automate-lanes.sh"
check "AC4a mutation removed the task-plan glob from the non-claim list" "$(grep -c 'requirements/\*-plan.md' "$MUT/automate-lanes.sh" | tr -d ' ')" 0
ac_lane 2 "https://github.com/o/r/pull/62"; L512="$ABL"
AC_S="$MUT/automate-lanes.sh" STUB_PR_STATE=OPEN ac lane-convert-ready "$L512" >/dev/null
out="$(AC_S="$MUT/automate-lanes.sh" STUB_PR_STATE=MERGED ac lane-convert-ready "$L512")"
has "AC4b mutation: the merged re-run still reads closeout complete" "$(printf '%s\n' "$out" | tail -n1)" "; closeout complete"
out="$(AC_S="$MUT/automate-lanes.sh" ac lane-remove "$L512")"; rc=$?
check "AC4c mutation: lane-remove refuses on the unpushed plan (the 2026-10-10 incident)" \
  "$rc:$(printf '%s' "$out" | grep -c 'metadata not pushed (local_ahead 1)' | tr -d ' ')" "1:1"

# ---- AK: a lane whose worker filed a proposed/ requirement is removable; an unpushed path is NAMED ----
# Wave W4 (run automate-2026-10-11-182243): L2's worker filed its out-of-scope follow-up as
# `.supervisor/requirements/proposed/twin-remediation-11-…md` (## Status: proposed). It rode neither
# wave-end push (the exact list had no proposed/ entry; trail-pr carries only this run's dismissed
# drafts), so fleet-closeout printed `waiting — L2 metadata not pushed (local_ahead 1)` forever and the
# coordinator found the file by a hand list-managed diff. Same real scripts and fake remote as AC.
AKD=".supervisor/requirements/proposed/twin-remediation-11-loomwright-root-migration.md"
AKC=".supervisor/requirements/proposed/ak-claimed.md"
ak_files() { # <lane dir> — the filed draft (its body names the lane: the fake remote is shared, so two
  # lanes' identical drafts would read as already pushed), plus a done-headed one (a claim: never listed)
  printf '# twin-remediation/11 — LOOMWRIGHT_ROOT migration\n\n## Status: proposed\n\n## Problem\nfiled by the %s worker\n' "${1##*/}" > "$1/$AKD"
  printf '# claim\n\n## Status: done\n- **PR:** %s\n' "$PAC" > "$1/$AKC"
}
mkdir -p "$T/remote-ac/.supervisor/requirements/proposed"; : > "$T/remote-ac/.supervisor/requirements/proposed/pulled.md"
ac_lane 3 "https://github.com/o/r/pull/63"; L513="$ABL"; mkdir -p "$L513/.supervisor/requirements/proposed"; ak_files "$L513"
: > "$L513/.supervisor/requirements/proposed/pulled.md"   # a draft the lane only pulled (same bytes as the branch): never unpushed
out="$(STUB_PR_STATE=OPEN ac lane-convert-ready "$L513")"; rc=$?
check "AK1 wave-end conversion (PR open) exits 0 and pushes the worker-filed proposed/ draft" \
  "$rc:$(cmp -s "$L513/$AKD" "$T/remote-ac/$AKD" && echo pushed)" "0:pushed"
check "AK1b … a done-headed proposed/ file is a claim: never on the exact list" \
  "$([ -e "$T/remote-ac/$AKC" ] && echo pushed || echo kept-local)" kept-local
out="$(STUB_PR_STATE=MERGED ac lane-convert-ready "$L513")"; rc=$?
check "AK2 the merged re-run closes out (exit 0, closeout complete)" "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '; closeout complete$' | tr -d ' ')" "0:1"
out="$(ac lane-remove "$L513")"; rc=$?
check "AK3 lane-remove refuses on the one unpushed (claim) file and NAMES it" \
  "$rc:$(printf '%s\n' "$out" | grep -cxF "lane-remove: refused — L3 — metadata not pushed (local_ahead 1) — paths: $AKC" | tr -d ' ')" "1:1"
out="$(ac fleet-closeout "$RF6")"
has "AK3b … and fleet-closeout's waiting line names the path (no hand list-managed diff)" "$out" \
  "fleet-closeout: waiting — L3 metadata not pushed (local_ahead 1) — paths: $AKC"
rm -f "$L513/$AKC"
out="$(ac lane-remove "$L513")"; rc=$?
check "AK4 with the claim gone lane-remove removes the lane — the filed draft needed no hand push" "$rc:$([ -d "$L513" ] && echo kept || echo removed)" "0:removed"
# AK5 mutation control: the proposed/ glob dropped from the non-claim list reproduces wave W4 — the
# filed draft never reaches the branch and lane-remove refuses on it (still named).
sed 's| "\$LN_DIR"/.supervisor/requirements/proposed/\*.md||' "$SB" > "$MUT/automate-lanes.sh"
check "AK5a mutation removed the proposed/ glob" "$(grep -c 'requirements/proposed/\*.md; do$' "$MUT/automate-lanes.sh" | tr -d ' ')" 0
ac_lane 4 "https://github.com/o/r/pull/64"; L514="$ABL"; mkdir -p "$L514/.supervisor/requirements/proposed"; ak_files "$L514"; rm -f "$L514/$AKC"
AC_S="$MUT/automate-lanes.sh" STUB_PR_STATE=OPEN ac lane-convert-ready "$L514" >/dev/null
AC_S="$MUT/automate-lanes.sh" STUB_PR_STATE=MERGED ac lane-convert-ready "$L514" >/dev/null
out="$(AC_S="$MUT/automate-lanes.sh" ac lane-remove "$L514")"; rc=$?
check "AK5b mutation: lane-remove refuses on the unpushed filed draft (the wave W4 incident)" \
  "$rc:$(printf '%s\n' "$out" | grep -cF "metadata not pushed (local_ahead 1) — paths: $AKD" | tr -d ' ')" "1:1"
# AK6 mutation control: without `--paths` on lane-remove's status read the refusal names nothing (the
# pre-fix line) — so AK3 / AK3b are what pin the naming.
sed 's|--root "\$LN_DIR" --paths 2>|--root "$LN_DIR" 2>|' "$SB" > "$MUT/automate-lanes.sh"
check "AK6a mutation dropped --paths from the status read" "$(grep -cF -- '--root "$LN_DIR" --paths 2>' "$MUT/automate-lanes.sh" | tr -d ' ')" 0
out="$(AC_S="$MUT/automate-lanes.sh" ac lane-remove "$L514")"; rc=$?
check "AK6b mutation: the refusal reads the bare pre-fix line, no path named" \
  "$rc:$(printf '%s\n' "$out" | grep -c 'metadata not pushed (local_ahead 1)$' | tr -d ' ')" "1:1"

# ---- AN: a lane whose Launch Pad kept a revised brief draft is removable with no hand push ------------
# Run automate-2026-10-15-163325 (L5, L9): the lane's Launch Pad kept `.supervisor/automate/<run_id>.brief-draft.md`
# (Plan Review FAIL×3 → "Refine offline"). A managed path on neither wave-end push — not the exact list,
# not a trail-pr candidate — so fleet-closeout waited on `local_ahead 1 — paths: …brief-draft.md` until
# the owner approved a hand `meta-sync push --paths-from`. Same real scripts and fake remote as AC / AK.
ac_lane 5 "https://github.com/o/r/pull/65"; L515="$ABL"
AND=".supervisor/automate/$PARENT6-L5.brief-draft.md"; ANF=".supervisor/automate/$PARENT6-L9.brief-draft.md"
printf '# Brief draft (revised after Plan Review FAIL 3/3)\n\nkept by %s\n' L5 > "$L515/$AND"
printf '# another run'"'"'s draft\n' > "$L515/$ANF"   # not this lane's run id: never on the list
: > "$META_LOG"
out="$(STUB_PR_STATE=OPEN ac lane-convert-ready "$L515")"; rc=$?
check "AN1 wave-end conversion (PR open) exits 0 and pushes the lane's brief draft" \
  "$rc:$(cmp -s "$L515/$AND" "$T/remote-ac/$AND" && echo pushed)" "0:pushed"
has "AN1b … the exact non-claim push list names the draft" "$(grep '^f11-paths:' "$META_LOG" | head -1)" " $AND "
check "AN1c … another run id's brief draft is never on the list" \
  "$([ -e "$T/remote-ac/$ANF" ] && echo pushed || echo kept-local):$(grep -c "$ANF" "$META_LOG" | tr -d ' ')" "kept-local:0"
rm -f "$L515/$ANF"
out="$(STUB_PR_STATE=MERGED ac lane-convert-ready "$L515")"; rc=$?
check "AN2 the merged re-run closes out (exit 0, closeout complete)" "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '; closeout complete$' | tr -d ' ')" "0:1"
out="$(ac lane-remove "$L515")"; rc=$?
check "AN3 lane-remove then removes the lane — the brief draft needed no hand push" "$rc:$([ -d "$L515" ] && echo kept || echo removed)" "0:removed"
# AN4 mutation control: the brief-draft entry dropped from the exact list reproduces the incident —
# closeout complete, then lane-remove refuses and names the one unpushed draft.
sed 's| "\$LN_RUN.brief-draft.md"; do$|; do|' "$SB" > "$MUT/automate-lanes.sh"
check "AN4a mutation removed the brief-draft entry" "$(grep -c 'LN_RUN.brief-draft.md"; do$' "$MUT/automate-lanes.sh" | tr -d ' ')" 0
ac_lane 6 "https://github.com/o/r/pull/66"; L516="$ABL"
printf '# Brief draft (revised after Plan Review FAIL 3/3)\n\nkept by %s\n' L6 > "$L516/.supervisor/automate/$PARENT6-L6.brief-draft.md"
AC_S="$MUT/automate-lanes.sh" STUB_PR_STATE=OPEN ac lane-convert-ready "$L516" >/dev/null
AC_S="$MUT/automate-lanes.sh" STUB_PR_STATE=MERGED ac lane-convert-ready "$L516" >/dev/null
out="$(AC_S="$MUT/automate-lanes.sh" ac lane-remove "$L516")"; rc=$?
check "AN4b mutation: lane-remove refuses on the unpushed brief draft (the L5 / L9 incident)" \
  "$rc:$(printf '%s\n' "$out" | grep -cF "metadata not pushed (local_ahead 1) — paths: .supervisor/automate/$PARENT6-L6.brief-draft.md" | tr -d ' ')" "1:1"

# ---- AO: a lane whose own result sidecar fails sidecar-check is removable (issue #616) -------------------
# Run automate-2026-10-15-163325 (L16): the lane's Supervisor wrote ground_truth with pass_rate and no
# counts, trail-pr's evidence gate excluded the sidecar (correctly), and that one excluded file then held
# lane-remove at `local_ahead 1` forever — the only way out was a hand exact-path push that bypasses the
# gate. lane-remove now exempts ONLY this lane's own failing result sidecars, proves salvage holds them
# byte-for-byte, and names them; a valid unpushed sidecar, any other path, or a conflict still refuses.
ao_sidecar() { # <lane dir> <lane n> <ground_truth flow value> — this lane's supervisor-result sidecar
  printf 'SUPERVISOR_RESULT:\n  schema_version: 1\n  task_id: ao%s\n  status: completed\n  pr_url: https://github.com/o/r/pull/7%s\n  branch: feature/ao\n  subtasks_completed: 1\n  subtasks_failed: 0\n  heal_loop_ran: false\n  heal_iterations: null\n  heal_decision: null\n  heal_fixable_issues_fixed: 0\n  heal_remaining_issues: 0\n  summary: ao\n  ground_truth: %s\n' \
    "$2" "$2" "$3" > "$1/.supervisor/automate/$PARENT6-L$2.supervisor-result.md"
}
AOBAD='{checked: true, status: pass, pass_rate: "2/2"}'
ac_lane 7 "https://github.com/o/r/pull/77"; L517="$ABL"; ao_sidecar "$L517" 7 "$AOBAD"
AOS=".supervisor/automate/$PARENT6-L7.supervisor-result.md"
STUB_PR_STATE=OPEN ac lane-convert-ready "$L517" >/dev/null; STUB_PR_STATE=MERGED ac lane-convert-ready "$L517" >/dev/null
check "AO0 precondition: the malformed sidecar is unpushed and fails sidecar-check" \
  "$([ -e "$T/remote-ac/$AOS" ] && echo pushed || echo local):$(bash "$SC/automate-helpers.sh" sidecar-check "$L517/$AOS" | grep -c '^fail ' | tr -d ' ')" "local:1"
cp "$L517/$AOS" "$T/ao-orig.md"
out="$(ac lane-remove "$L517")"; rc=$?
check "AO1 lane-remove removes the lane — the excluded sidecar no longer holds it" "$rc:$([ -d "$L517" ] && echo kept || echo removed)" "0:removed"
has "AO1b … and the removed line names the sidecar kept in salvage only" "$out" "kept in salvage only (failed sidecar-check, never pushed): $PARENT6-L7.supervisor-result.md"
aosv="$(ls -d "$LR6"/salvage/L7-removed-* 2>/dev/null | head -1)"
check "AO1c … salvage holds it byte-for-byte" "$(cmp -s "$T/ao-orig.md" "$aosv/supervisor/automate/$PARENT6-L7.supervisor-result.md" && echo same)" same
ac_lane 8 "https://github.com/o/r/pull/78"; L518="$ABL"
STUB_PR_STATE=OPEN ac lane-convert-ready "$L518" >/dev/null; STUB_PR_STATE=MERGED ac lane-convert-ready "$L518" >/dev/null
# written AFTER the pushes: a valid sidecar would ride trail-pr, so only a late one is unpushed
ao_sidecar "$L518" 8 '{checked: false, status: skipped}'
out="$(ac lane-remove "$L518")"; rc=$?
check "AO2 a VALID unpushed sidecar still refuses (only a failing one is exempt) and is named" \
  "$rc:$(printf '%s\n' "$out" | grep -cF "metadata not pushed (local_ahead 1) — paths: .supervisor/automate/$PARENT6-L8.supervisor-result.md" | tr -d ' ')" "1:1"
rm -f "$L518/.supervisor/automate/$PARENT6-L8.supervisor-result.md"
ac_lane 9 "https://github.com/o/r/pull/79"; L519="$ABL"; ao_sidecar "$L519" 9 "$AOBAD"
printf '# filed\n\n## Status: proposed\n\nby L9\n' > "$L519/.supervisor/requirements/ao9-extra.md"
STUB_PR_STATE=OPEN ac lane-convert-ready "$L519" >/dev/null; STUB_PR_STATE=MERGED ac lane-convert-ready "$L519" >/dev/null
printf '# changed after the push\n' >> "$L519/.supervisor/requirements/ao9-extra.md"
out="$(ac lane-remove "$L519")"; rc=$?
check "AO3 a failing sidecar plus any other unpushed path still refuses" "$rc:$([ -d "$L519" ] && echo kept)" "1:kept"
cat > "$T/meta-conflict.sh" <<EOF
#!/usr/bin/env bash
case "\$1" in status) printf 'conflict 1\n  %s\n' "$AOS" | sed 's/L7/L9/' ;; *) exit 0 ;; esac
EOF
git -C "$L519" checkout -q -- . 2>/dev/null; rm -f "$L519/.supervisor/requirements/ao9-extra.md"
out="$(LOOMWRIGHT_LANES_META_SYNC="$T/meta-conflict.sh" REMOTE11="$T/remote-ac" LOOMWRIGHT_LANES_HELPERS="$SC/automate-helpers.sh" \
  LOOMWRIGHT_LANES_TRAIL="$T/ab-spy.sh" LOOMWRIGHT_GH_BIN="$T/ab-gh" bash "$S" lane-remove "$L519" 2>&1)"; rc=$?
check "AO4 a conflict on the failing sidecar still refuses (exempt only on local_ahead)" \
  "$rc:$(printf '%s\n' "$out" | grep -c 'metadata not pushed (conflict 1)' | tr -d ' ')" "1:1"
# AO5 mutation control: the exemption dropped ⇒ the L16 incident (refuses naming the sidecar).
sed 's|_lanes_only_bad_sidecars "\$ms" \|\||false \|\||' "$SB" > "$MUT/automate-lanes.sh"
check "AO5a mutation removed the exemption call" "$(grep -c '_lanes_only_bad_sidecars "\$ms" ||' "$MUT/automate-lanes.sh" | tr -d ' ')" 0
ac_lane 10 "https://github.com/o/r/pull/80"; L520="$ABL"; ao_sidecar "$L520" 10 "$AOBAD"
AC_S="$MUT/automate-lanes.sh" STUB_PR_STATE=OPEN ac lane-convert-ready "$L520" >/dev/null
AC_S="$MUT/automate-lanes.sh" STUB_PR_STATE=MERGED ac lane-convert-ready "$L520" >/dev/null
out="$(AC_S="$MUT/automate-lanes.sh" ac lane-remove "$L520")"; rc=$?
check "AO5b mutation: lane-remove refuses on the excluded sidecar (the L16 incident)" \
  "$rc:$(printf '%s\n' "$out" | grep -cF "metadata not pushed (local_ahead 1) — paths: .supervisor/automate/$PARENT6-L10.supervisor-result.md" | tr -d ' ')" "1:1"

# ---- AP: a lane with every phase result sidecar is removable with no hand push (wave 7) ----------------
# Run automate-2026-10-15-163325 wave 7 (L21–L24, the first fresh-session-per-phase run): each lane's Launch
# Pad phase wrote `<run_id>.launch-pad-result.md`, a managed path on neither wave-end push (trail-pr's
# sidecar list named only supervisor-result / review-heal-result), so lane-remove refused `local_ahead 1`
# until the owner approved a hand exact-list meta push. The sidecar NAMES are read from phase.sh's own
# PH_SIDECAR case (the naming authority), so a phase added there that trail-pr's derived glob misses
# turns this red. Same real scripts and fake remote as AC / AK / AN.
AP_KINDS="$(sed -n 's|^ *[a-z-]*) PH_SIDECAR="\$d/\$PH_RUN\.\([a-z-]*-result\)\.md" ;;$|\1|p' "$SB" | tr '\n' ' ')"
check "AP0 phase.sh names three phase sidecars, each <run_id>.<kind>-result.md" "$AP_KINDS" "launch-pad-result supervisor-result review-heal-result "
ap_sidecars() { # <lane dir> <lane n> — one sidecar per phase.sh name; the typed two pass sidecar-check
  local k f
  for k in $AP_KINDS; do
    f="$1/.supervisor/automate/$PARENT6-L$2.$k.md"
    case "$k" in
      supervisor-result) ao_sidecar "$1" "$2" '{checked: false, status: skipped}' ;;
      review-heal-result) printf 'REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: READY\n  iterations: 1\n  issues_fixed: 0\n  remaining_issues: 0\n  pr_url: "https://github.com/o/r/pull/8%s"\n  notified: true\n  rounds: 1\n' "$2" > "$f" ;;
      *) printf 'LAUNCH_PAD_RESULT:\n  schema_version: 1\n  status: saved\n  saved_brief_path: .supervisor/jobs/pending/ap%s.md\n  summary: Plan Review PASS 1/3\n' "$2" > "$f" ;;
    esac
  done
}
# a fresh parent (lanes 1..10 of the AC parent are taken; a number above 10 needs --parallel)
PARENT6=automate-2026-10-10-091000; RF6="$P/.supervisor/automate/$PARENT6.md"; LR6="$T/work/primary-lanes/$PARENT6"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENT6" > "$RF6"
ac_lane 1 "https://github.com/o/r/pull/81"; L521="$ABL"; ap_sidecars "$L521" 1
for k in supervisor-result review-heal-result; do
  check "AP1 precondition: the $k sidecar passes sidecar-check" \
    "$(bash "$SC/automate-helpers.sh" sidecar-check "$L521/.supervisor/automate/$PARENT6-L1.$k.md" | cut -d' ' -f1)" ok
done
out="$(STUB_PR_STATE=OPEN ac lane-convert-ready "$L521")"; rc=$?
for k in $AP_KINDS; do
  f=".supervisor/automate/$PARENT6-L1.$k.md"
  check "AP2 wave-end conversion (PR open) pushes $k" "$rc:$(cmp -s "$L521/$f" "$T/remote-ac/$f" && echo pushed)" "0:pushed"
done
out="$(STUB_PR_STATE=MERGED ac lane-convert-ready "$L521")"; rc=$?
check "AP3 the merged re-run closes out (exit 0, closeout complete)" "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '; closeout complete$' | tr -d ' ')" "0:1"
out="$(ac lane-remove "$L521")"; rc=$?
check "AP4 lane-remove removes the lane — no phase sidecar needed a hand push" "$rc:$([ -d "$L521" ] && echo kept || echo removed)" "0:removed"
# AP5 mutation control: trail-pr's derived glob replaced by the pre-fix two-name hand list reproduces
# wave 7 — closeout complete, then lane-remove refuses naming the one unpushed launch-pad sidecar.
APT="$SC/automate-trail.d/trail-pr.sh"; cp "$APT" "$T/ap-trail-pr.orig"
sed 's|for p in "\$1/\$2"\.\*-result\.md; do|for p in "$1/$2".review-heal-result.md "$1/$2".supervisor-result.md; do|' "$T/ap-trail-pr.orig" > "$APT"
check "AP5a mutation replaced the derived sidecar glob" "$(grep -c '"\$1/\$2"\.\*-result\.md' "$APT" | tr -d ' ')" 0
ac_lane 2 "https://github.com/o/r/pull/82"; L522="$ABL"; ap_sidecars "$L522" 2
STUB_PR_STATE=OPEN ac lane-convert-ready "$L522" >/dev/null; STUB_PR_STATE=MERGED ac lane-convert-ready "$L522" >/dev/null
out="$(ac lane-remove "$L522")"; rc=$?
cp "$T/ap-trail-pr.orig" "$APT"
check "AP5b mutation: lane-remove refuses on the unpushed launch-pad sidecar (the wave 7 incident)" \
  "$rc:$(printf '%s\n' "$out" | grep -cF "metadata not pushed (local_ahead 1) — paths: .supervisor/automate/$PARENT6-L2.launch-pad-result.md" | tr -d ' ')" "1:1"

# ---- AE: lane-convert-ready finalizes a closed-out lane (A1) -----------------------------------------
# The AB scripts (real closeout / finalize-empty / trail-pr, branch mode on in $SC) on lanes of a fresh
# parent. Mode on ⇒ ONE `finalize —` line, before the last, and `## Status: done` is pushed; a re-run is a
# no-op finalize; mode off ⇒ `finalize-empty --no-trail` finalizes the lane (`## Status: done`, no trail).
PARENT9=automate-2026-10-10-110000; RF9="$P/.supervisor/automate/$PARENT9.md"; LR9="$T/work/primary-lanes/$PARENT9"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENT9" > "$RF9"; mkdir -p "$T/remote-ae"
# ae and ae_lane are defined in 00-shared.sh.
ae_lane "$RF9" "$LR9" 1 ".supervisor/requirements/t/ae1.md" "https://github.com/o/r/pull/91" awaiting_merge; L91="$ABL"; RF91="$ABRF"
out="$(STUB_PR_STATE=MERGED ae lane-convert-ready "$L91")"; rc=$?
check "AE1 merged re-run, branch mode on: exit 0 and ONE finalize line" "$rc:$(printf '%s\n' "$out" | grep -c '^lane-convert-ready: finalize' | tr -d ' ')" "0:1"
has "AE1b … it carries finalize-empty's own line" "$out" "lane-convert-ready: finalize — finalize-empty: finalized $RF91"
check "AE1c … printed BEFORE the last line, which still names closeout's state and the summary" \
  "$(printf '%s\n' "$out" | tail -n2 | head -1 | grep -c '^lane-convert-ready: finalize — ' | tr -d ' '):$(printf '%s\n' "$out" | tail -n1 | grep -c 'reads done / awaiting_go (a re-run converts nothing); metadata pushed to test-meta — .*; closeout complete$' | tr -d ' ')" \
  "1:1"
check "AE1d the lane run file reads ## Status: done (and an auto-finalized Progress line)" \
  "$(grep -c '^## Status: done' "$RF91" | tr -d ' '):$(grep -c 'auto-finalized: queue empty after closeout' "$RF91" | tr -d ' ')" "1:1"
check "AE1e … and the PUSHED run file is byte-identical to it (finalize ran before the pushes)" \
  "$(cmp -s "$RF91" "$T/remote-ae/.supervisor/automate/$PARENT9-L1.md" && echo same)" same
SAE="$(cksum < "$RF91")"
out="$(STUB_PR_STATE=MERGED ae lane-convert-ready "$L91")"; rc=$?
check "AE2 a re-run on the finalized lane: exit 0, finalize is a no-op, run file byte-unchanged" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^lane-convert-ready: finalize — finalize-empty: skipped — not paused$' | tr -d ' '):$(cksum < "$RF91")" "0:1:$SAE"
out="$(ae lane-remove "$L91")"; rc=$?
check "AE3 the finalized lane is removable (its metadata is in sync)" "$rc:$([ -d "$L91" ] && echo kept || echo removed)" "0:removed"
ae_lane "$RF9" "$LR9" 2 ".supervisor/requirements/t/ae2.md" "https://github.com/o/r/pull/92" awaiting_merge; L92="$ABL"; RF92="$ABRF"
out="$(STUB_MODE_LINE=off STUB_PR_STATE=MERGED ae lane-convert-ready "$L92")"; rc=$?
# AE4-AE4d — metadata mode off: the merged re-run finalizes WITHOUT a trail (`finalize-empty --no-trail`:
# nothing is published, no trail PR opens from the lane clone), so the lane reads `## Status: done` and
# fleet-closeout can close it out (before, it said `finalize skipped — metadata mode off` and stayed paused).
check "AE4 mode off: the merged re-run finalizes with --no-trail (ONE finalize line, finalize-empty's own)" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^lane-convert-ready: finalize' | tr -d ' '):$(printf '%s\n' "$out" | grep -cxF "lane-convert-ready: finalize — finalize-empty: finalized $RF92; trail-pr: skipped — --no-trail" | tr -d ' ')" "0:1:1"
check "AE4b … and the lane reads ## Status: done / pause_reason null, its trail line the --no-trail skip (no trail PR)" \
  "$(grep -c '^## Status: done' "$RF92" | tr -d ' '):$(cur_line "$RF92" | sed 's/.*|- //'):$(grep -cE '^- [^ ]+ trail-pr: skipped — --no-trail$' "$RF92" | tr -d ' '):$(grep -cE '^- [^ ]+ trail-pr: (opened|pushed|meta-pushed)' "$RF92" | tr -d ' ')" "1:pause_reason: null|:1:0"
# AE4c the pre-A1 done / awaiting_go state (a lane closed out before this finalize existed) is still reachable
sed -e 's/^## Status: done$/## Status: paused/' -e 's/^- pause_reason: null$/- pause_reason: awaiting_go/' "$RF92" > "$T/ae4c.rf" && mv "$T/ae4c.rf" "$RF92"
out="$(STUB_MODE_LINE=off STUB_PR_STATE=MERGED ae lane-convert-ready "$L92")"; rc=$?
has "AE4c a mode-off re-run on done / awaiting_go names that state and re-settles it (the pre-A1 path, still reachable)" "$out" \
  "already closed out (## Current done / awaiting_go) — closeout and closeout-settle run again, then the metadata push is retried"
check "AE4d … and finalizes it (--no-trail), never 'finalize skipped'" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^lane-convert-ready: finalize — finalize-empty: finalized ' | tr -d ' '):$(printf '%s\n' "$out" | grep -c 'finalize skipped' | tr -d ' '):$(grep -c '^## Status: done' "$RF92" | tr -d ' ')" "0:1:0:1"
check "AE5 a ## Current done / null lane whose ## Status is NOT done is refused (exit 1, nothing written)" \
  "$(sed -i.bak -e 's/^## Status: done$/## Status: paused/' -e 's/^- pause_reason: awaiting_go$/- pause_reason: null/' "$RF92"; S0="$(cksum < "$RF92")"; ae lane-convert-ready "$L92" >/dev/null; echo "$?:$([ "$(cksum < "$RF92")" = "$S0" ] && echo same)")" "1:same"
rm -f "$RF92.bak"


# ---- AE6-AE7: dismissed follow-ups (close-out leftover marker; the extras commit names its phase) --------
# On the AE parent (lanes 3 and 4: a lane number is never reused). ae_rf re-parks a lane's run file in
# ae_lane's own shape.
ae_rf() { # <runfile> <run_id> <req> <pr> <status>
  printf '# Automate Run: %s\n\n## Status: paused\n\n## Source\n- backlog: lane\n\n## Run Config\n- limit: 1\n\n## Queue\n- [ ] %s\n\n## Current\n- item: %s | status: %s | pr: %s | branch: feature/ae\n- pause_reason: %s\n\n## Progress\n- 2026-10-10T00:00:00Z drain READY\n' \
    "$2" "$3" "$3" "$5" "$4" "$5" > "$1"
}
# AE6 a close-out leftover (the AB6 shape: the lane clone on another branch ⇒ closeout's sync skipped) is
# persisted as `<run_id>.closeout-leftover` by closeout-settle --record-marker, line 1 its human summary
# (`<kind> <name> — <why>; to salvage: <command>`; the sync is safe but lane-convert-ready's default is
# --cleanup ask) — a re-run never retries it (## Current already reads done); a later settle that ends
# complete removes the marker.
RAE6=".supervisor/requirements/t/ae6.md"; PRAE6="https://github.com/o/r/pull/93"
ae_lane "$RF9" "$LR9" 3 "$RAE6" "$PRAE6" awaiting_merge; L93="$ABL"; RF93="$ABRF"; LO93="$L93/.supervisor/automate/$PARENT9-L3.closeout-leftover"
git -C "$L93" checkout -q -b scratch
out="$(STUB_PR_STATE=MERGED ae lane-convert-ready "$L93")"; rc=$?
check "AE6 a closeout leftover ⇒ exit 0 and the marker holds settle's human summary on line 1" "$rc:$(head -1 "$LO93" 2>/dev/null)" \
  "0:sync main — safe, not cleaned under ask; to salvage: git branch -f main origin/main"
has "AE6b … the last line still names it" "$(printf '%s\n' "$out" | tail -n1)" "; closeout leftover: sync — skipped — primary checkout is on scratch (neither main nor the PR head)"
out="$(STUB_PR_STATE=MERGED ae lane-convert-ready "$L93")"; rc=$?
check "AE6c a re-run (## Current done: no closeout) leaves the marker in place" "$rc:$([ -f "$LO93" ] && echo kept || echo gone)" "0:kept"
git -C "$L93" checkout -q main
ae_rf "$RF93" "$PARENT9-L3" "$RAE6" "$PRAE6" awaiting_merge   # the owner re-parks it once the cause is fixed
out="$(STUB_PR_STATE=MERGED ae lane-convert-ready "$L93")"; rc=$?
check "AE6d a later closeout that reads complete removes the marker" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '; closeout complete$' | tr -d ' '):$([ -f "$LO93" ] && echo kept || echo gone)" "0:1:gone"
# AE7 the extras commit message names the phase: the conversion keeps its message; a merged re-run says
# `wave-end re-run (closeout, reads <status> / <pause>)`; a retry on a closed-out lane says `(metadata push retry)`.
RAE7=".supervisor/requirements/t/ae7.md"; PRAE7="https://github.com/o/r/pull/94"
ae_lane "$RF9" "$LR9" 4 "$RAE7" "$PRAE7" ready_for_release; L94="$ABL"
# the extras push's message (the trail pushes — finalize-empty's, trail-pr's — carry `<run> trail (<reason>)`)
ae7_msg() { grep -F " push " "$META_LOG" | grep -F -- "--root $L94 " | grep -v -- "--message chore(supervisor): [^ ]* trail (" | head -1 | sed 's/.* --message //'; }
: > "$META_LOG"; out="$(STUB_PR_STATE=OPEN ae lane-convert-ready "$L94")"; rc=$?
check "AE7 the conversion's extras commit keeps 'ready_for_release -> awaiting_merge (wave end)'" "$rc:$(ae7_msg)" \
  "0:chore(supervisor): $PARENT9-L4 ready_for_release -> awaiting_merge (wave end)"
: > "$META_LOG"; out="$(STUB_PR_STATE=MERGED ae lane-convert-ready "$L94")"; rc=$?
check "AE7b a merged re-run (phase closeout) names it and the state it read back" "$rc:$(ae7_msg)" \
  "0:chore(supervisor): $PARENT9-L4 wave-end re-run (closeout, reads done / awaiting_go)"
: > "$META_LOG"; out="$(STUB_PR_STATE=MERGED ae lane-convert-ready "$L94")"; rc=$?
check "AE7c a re-run on the closed-out lane (phase closed) says it is a metadata push retry" "$rc:$(ae7_msg)" \
  "0:chore(supervisor): $PARENT9-L4 wave-end re-run (metadata push retry)"
