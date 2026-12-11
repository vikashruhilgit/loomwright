# =============================================================================
declare -F tat_part >/dev/null && [ -n "${TOP:-}" ] && [ -d "$TOP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-trail.sh, never standalone (its fixtures need the suite's \$TOP)" >&2; exit 2; }
echo "== F. finalize-empty / resume-glob --finalize (a closed-out run finalizes itself) =="
# SKILL §1.5 `finalize-empty` row, §3 "`done`", §4 step 1. closeout never writes
# `done`; a finished lane run stayed paused/awaiting_go and every RESUME listed it.
# AUTD, fe_rf and cls are set in 00-shared.sh: 05b-closeout-others reads them too.
fe_glob() { (cd "$P" && bash "${FE_H:-$SPYD/automate-helpers.sh}" resume-glob "$AUTD" --finalize 2>"$FX/fe.err"); }

# (F0) invariant: a closeout that checks off the LAST Queue item leaves ## Status: paused.
fe_invariant() { # <fixture-n> <scripts-dir> → 0 when the run stayed paused/awaiting_go with remaining 0
  closeout_fixture "$1"
  (cd "$P" && bash "$2/automate-helpers.sh" closeout "$RF_REL" "$REQ" "$PRURL" >/dev/null)
  [ "$(bash "$H" remaining "$P/$RF_REL")" = 0 ] && grep -qxF -- "## Status: paused" "$P/$RF_REL" && grep -qxF -- "- pause_reason: awaiting_go" "$P/$RF_REL"
}
if fe_invariant 200 "$SPYD"; then ok "(F0) closeout checking off the last item leaves ## Status: paused / awaiting_go (remaining 0) — closeout never writes done"; else no "(F0) closeout state: $(grep -E '^## Status|^- pause_reason' "$P/$RF_REL" | tr '\n' '|')"; fi
MUTF="$TOP/mutd-done"; mkdir -p "$MUTF"; cp "$HERE"/*.sh "$HERE"/*.py "$MUTF/"; cp -R "$HERE/automate-helpers.d" "$MUTF/"; cp -R "$HERE/automate-trail.d" "$MUTF/"; cp -R "$HERE/setup-memory.d" "$HERE/meta-sync.d" "$MUTF/"
awk '{ print } index($0, "    echo \"closeout: reconciled — ## Current $item status done, pause_reason $want\"")==1 { print "    { sed \"s/^## Status: paused/## Status: done/\" \"$rf\" > \"$rf.m\" && mv \"$rf.m\" \"$rf\"; }" }' "$TB" > "$MUTF/automate-trail.sh"
if cmp -s "$TB" "$MUTF/automate-trail.sh" || ! bash -n "$MUTF/automate-trail.sh"; then no "(F0) closeout-writes-done mutant not built"
elif fe_invariant 201 "$MUTF"; then no "(F0) mutation control REFUTED: a closeout that writes done still passed the invariant leg"
else ok "(F0) control: a closeout mutant that writes '## Status: done' turns the invariant leg red ($(grep '^## Status' "$P/$RF_REL"))"
fi

# (F1) branch mode OFF: closeout leaves the eligible state; resume-glob --finalize finalizes it.
closeout_fixture 202
run_closeout >/dev/null
[ -n "$(git -C "$P" diff --cached --name-only)" ] && ok "(F1) precondition: closeout's trail-pr left trail blobs staged in the primary index" || no "(F1) precondition: nothing staged after closeout"
plain_before="$(cd "$P" && bash "$H" resume-glob "$AUTD")"
[ "$plain_before" = "$AUTD/$RUN_ID.md" ] && ok "(F1) plain resume-glob lists the closed-out run (the incident)" || no "(F1) plain list: $plain_before"
spy_reset
lst="$(fe_glob)"; rc=$?
sed 's/^/    | /' "$FX/fe.err"
[ "$rc" -eq 0 ] && [ -z "$lst" ] && ok "(F1) resume-glob --finalize: exit 0 and the finalized run is NOT listed" || no "(F1) rc=$rc list='$lst'"
grep -qxF -- "## Status: done" "$P/$RF_REL" && grep -qxF -- "- pause_reason: null" "$P/$RF_REL" && ok "(F1) ## Status: done + pause_reason: null" || no "(F1) state: $(grep -E '^## Status|^- pause_reason' "$P/$RF_REL" | tr '\n' '|')"
grep -qxF -- "- item: $REQ | status: done | pr: $PRURL | branch: feature/x" "$P/$RF_REL" && ok "(F1) ## Current item line byte-unchanged" || no "(F1) item line changed"
grep -qE '^- [^ ]+ auto-finalized: queue empty after closeout$' "$P/$RF_REL" && ok "(F1) Progress: auto-finalized: queue empty after closeout" || no "(F1) no auto-finalized line"
grep -qE "^trail-pr $P/$RF_REL --reason done\$" "$SPYLOG" && ok "(F1) trail-pr <runfile> --reason done via the dispatcher (the Termination call)" || no "(F1) trail-pr call: $(tr '\n' '|' < "$SPYLOG" 2>/dev/null)"
grep -qE '^- [^ ]+ trail-pr: (opened|pushed|skipped)' "$P/$RF_REL" && ok "(F1) the trail line is appended to ## Progress" || no "(F1) trail line not appended"
grep -qxF "finalize-empty: finalized $AUTD/$RUN_ID.md" < <(head -n1 "$FX/fe.err") && grep -q '^trail-unstage: ' "$FX/fe.err" && ok "(F1) stderr: finalized line + trail-unstage line" || no "(F1) stderr: $(tr '\n' '|' < "$FX/fe.err")"
stg="$(git -C "$P" diff --cached --name-only)"
[ -z "$stg" ] && ok "(F1) mode off: the primary index carries NO staged path of the finalized run" || no "(F1) still staged: $(printf '%s' "$stg" | tr '\n' ' ')"
[ ! -d "$P/.supervisor/run.lock" ] && ok "(F1) run lock released" || no "(F1) run lock leaked"
c1="$(cksum < "$P/$RF_REL")"
o2="$(cd "$P" && bash "$H" finalize-empty "$RF_REL")"
[ "$o2" = "finalize-empty: skipped — not paused" ] && [ "$c1" = "$(cksum < "$P/$RF_REL")" ] && ok "(F1) a second finalize is a no-op ('$o2')" || no "(F1) second finalize: '$o2'"
# af/39a AC7: ONE dry-run sweep summary line per run end, AFTER the trail line (never inside the
# staged rewrite) — and the second (no-op) finalize above did not add another.
fe_sw="$(grep -nE '^- [^ ]+ sweep \(dry run\): sweep: summary — dry run: ' "$P/$RF_REL" | cut -d: -f1)"
fe_tr="$(grep -nE '^- [^ ]+ trail-pr: (opened|pushed|skipped)' "$P/$RF_REL" | tail -n1 | cut -d: -f1)"
[ "$(printf '%s\n' "$fe_sw" | grep -c .)" = 1 ] && [ -n "$fe_tr" ] && [ "$fe_sw" -gt "$fe_tr" ] \
  && ok "(F1) AC7 finalize-empty appends exactly ONE '<ts> sweep (dry run): sweep: summary — dry run: …' Progress line, after its trail line" \
  || no "(F1) sweep line(s) at '$(printf '%s' "$fe_sw" | tr '\n' ' ')' vs trail line $fe_tr"
grep -q '^sweep' "$FX/fe.err" && no "(F1) the sweep line leaked into finalize-empty's printed output" || ok "(F1) the sweep summary is appended to ## Progress only (finalize-empty's printed lines unchanged)"
# af/39g AC4: ONE `<ts> process registry: <proc-registry.sh summary line>` line, directly BEFORE the sweep line
# (and the no-op second finalize above added none); printed nowhere.
fe_rg="$(grep -nE '^- [^ ]+ process registry: proc-registry: summary — ' "$P/$RF_REL" | cut -d: -f1)"
[ "$(printf '%s\n' "$fe_rg" | grep -c .)" = 1 ] && [ -n "$fe_sw" ] && [ "$fe_rg" = "$((fe_sw - 1))" ] \
  && ! grep -q 'proc-registry' "$FX/fe.err" \
  && ok "(F1) af/39g finalize-empty appends exactly ONE '<ts> process registry: proc-registry: summary — …' line, directly before its sweep line" \
  || no "(F1) registry line(s) at '$(printf '%s' "$fe_rg" | tr '\n' ' ')' vs sweep line $fe_sw"
# … and a summary that prints nothing (a silent proc-registry.sh in a copied scripts dir) ⇒ the pinned skipped form
FERG="$TOP/fe-regsilent"; mkdir -p "$FERG"; cp "$HERE"/*.sh "$HERE"/*.py "$FERG/"; cp -R "$HERE/automate-helpers.d" "$FERG/"; cp -R "$HERE/automate-trail.d" "$FERG/"; cp -R "$HERE/setup-memory.d" "$HERE/meta-sync.d" "$FERG/"
printf '#!/usr/bin/env bash\nexit 0\n' > "$FERG/proc-registry.sh"
closeout_fixture 207; run_closeout >/dev/null
FE_H="$FERG/automate-helpers.sh" fe_glob >/dev/null
fe_rg="$(grep -nE '^- [^ ]+ process registry: ' "$P/$RF_REL" | cut -d: -f1)"
fe_sw="$(grep -nE '^- [^ ]+ sweep \(dry run\): ' "$P/$RF_REL" | cut -d: -f1)"
[ "$(printf '%s\n' "$fe_rg" | grep -c .)" = 1 ] && [ -n "$fe_sw" ] && [ "$fe_rg" = "$((fe_sw - 1))" ] \
  && grep -qE '^- [^ ]+ process registry: proc-registry: summary — skipped: no output$' "$P/$RF_REL" \
  && ok "(F1) af/39g a silent proc-registry.sh summary ⇒ ONE 'process registry: proc-registry: summary — skipped: no output' line before the sweep line" \
  || no "(F1) silent summary: $(grep 'process registry' "$P/$RF_REL" | tr '\n' '|') (sweep line $fe_sw)"
# Control: without the mode-off trail-unstage the finalized run's trail blobs stay staged.
MUTU="$TOP/mutd-unstage"; mkdir -p "$MUTU"; cp "$HERE"/*.sh "$HERE"/*.py "$MUTU/"; cp -R "$HERE/automate-helpers.d" "$MUTU/"; cp -R "$HERE/automate-trail.d" "$MUTU/"; cp -R "$HERE/setup-memory.d" "$HERE/meta-sync.d" "$MUTU/"
grep -v 'l="$(bash "$HLP" trail-unstage "$rf_abs"' "$TB" > "$MUTU/automate-trail.sh"
if cmp -s "$TB" "$MUTU/automate-trail.sh" || ! bash -n "$MUTU/automate-trail.sh"; then no "(F1) unstage mutant not built"
else
  closeout_fixture 203; run_closeout >/dev/null
  FE_H="$MUTU/automate-helpers.sh" fe_glob >/dev/null
  grep -qxF -- "## Status: done" "$P/$RF_REL" && [ -n "$(git -C "$P" diff --cached --name-only)" ] \
    && ok "(F1) control: without trail-unstage the finalized run leaves staged trail paths (the clean-index assertion is load-bearing)" || no "(F1) unstage control did not discriminate"
fi
# (F1b) the pause_reason line is authored by current-set (SKILL §3 "every write of …
# its `- pause_reason:` line is ONE current-set call"), run on the STAGED copy — the
# run file itself still changes in one runfile-write.
grep -qE "^current-set /[^ ]*/$AUTD/$RUN_ID\.md\.fe\.[A-Za-z0-9]+ --pause-reason null\$" "$SPYLOG" \
  && ok "(F1b) finalize-empty writes pause_reason via current-set --pause-reason null on the staged copy" \
  || no "(F1b) current-set call: $(grep '^current-set' "$SPYLOG" 2>/dev/null | tr '\n' '|')"
[ -z "$(cd "$P/$AUTD" && ls -A | grep -F '.fe.')" ] && ok "(F1b) no staged .fe. copy left behind" || no "(F1b) leftover: $(ls -A "$P/$AUTD" | tr '\n' ' ')"
# A refusing current-set leaves the run file byte-unchanged and still eligible
# (still listed; a later --finalize retries) — never a half-finalized done+awaiting_go.
MUTC="$TOP/mutd-cs"; mkdir -p "$MUTC"; cp "$HERE"/*.sh "$HERE"/*.py "$MUTC/"; cp -R "$HERE/automate-helpers.d" "$MUTC/"; cp -R "$HERE/automate-trail.d" "$MUTC/"; cp -R "$HERE/setup-memory.d" "$HERE/meta-sync.d" "$MUTC/"
mv "$MUTC/automate-helpers.sh" "$MUTC/automate-helpers.real.sh"
cat > "$MUTC/automate-helpers.sh" <<'SHIM'
#!/usr/bin/env bash
if [ "${1:-}" = current-set ]; then echo "current-set: refused — test" >&2; exit 1; fi
exec bash "$(dirname "$0")/automate-helpers.real.sh" "$@"
SHIM
closeout_fixture 206; run_closeout >/dev/null
c0="$(cksum < "$P/$RF_REL")"
lst="$(FE_H="$MUTC/automate-helpers.sh" fe_glob)"
[ "$lst" = "$AUTD/$RUN_ID.md" ] && [ "$c0" = "$(cksum < "$P/$RF_REL")" ] && grep -q 'not finalized — finalize-empty: skipped — runfile-write refused' "$FX/fe.err" \
  && [ -z "$(cd "$P/$AUTD" && ls -A | grep -F '.fe.')" ] && [ ! -d "$P/.supervisor/run.lock" ] \
  && ok "(F1b) current-set refusal ⇒ run file byte-unchanged, still listed, no staged copy, lock released" \
  || no "(F1b) refusal leg: list='$lst' stderr=$(tr '\n' '|' < "$FX/fe.err")"
lst="$(fe_glob)"
[ -z "$lst" ] && grep -qxF -- "## Status: done" "$P/$RF_REL" && grep -qxF -- "- pause_reason: null" "$P/$RF_REL" \
  && ok "(F1b) the next --finalize retries cleanly and finalizes" || no "(F1b) retry: list='$lst'"

# (F4) automate-followups/36 A4 — the order is kept on purpose: `## Status: done` is written BEFORE
# trail-pr, because the trail PR carries that stamp. So a FAILED trail-pr is not retried by a later
# --finalize (the run is no longer paused); its line sits in ## Progress and the recovery is a hand
# `trail-pr <runfile> --reason done`. A stub trail-pr records the run file's ## Status when called.
FTD="$TOP/fetrail"; mkdir -p "$FTD"; cp "$HERE"/*.sh "$HERE"/*.py "$FTD/"; cp -R "$HERE/automate-helpers.d" "$FTD/"; cp -R "$HERE/automate-trail.d" "$FTD/"; cp -R "$HERE/setup-memory.d" "$HERE/meta-sync.d" "$FTD/"
mv "$FTD/automate-helpers.sh" "$FTD/automate-helpers.real.sh"
cat > "$FTD/automate-helpers.sh" <<'SHIM'
#!/usr/bin/env bash
# `trail-pr <rf> --settle` (finalize-empty's last step, a no-op with branch mode off) is not a
# trail call: it passes through unlogged, so the counts below stay one per trail push.
if [ "${1:-}" = trail-pr ] && [ "${3:-}" != --settle ]; then
  { printf 'trail-pr saw: '; grep -m1 '^## Status:' "$2"; } >> "$FE_TRAIL_LOG"
  if [ -n "${FE_TRAIL_FAIL:-}" ]; then echo "trail-pr: skipped — gh pr create failed (stub)"; exit 0; fi
fi
exec bash "$(dirname "$0")/automate-helpers.real.sh" "$@"
SHIM
export FE_TRAIL_LOG="$TOP/fe-trail.log"
fe_trail_leg() { # <helpers dir> — closeout, then --finalize through <dir>'s shim with a failing trail-pr
  closeout_fixture "$1"; run_closeout >/dev/null
  : > "$FE_TRAIL_LOG"
  FE_LST="$(FE_TRAIL_FAIL=1 FE_H="$2/automate-helpers.sh" fe_glob)"
}
fe_trail_leg 208 "$FTD"
[ -z "$FE_LST" ] && grep -qxF -- "## Status: done" "$P/$RF_REL" && [ "$(cat "$FE_TRAIL_LOG")" = "trail-pr saw: ## Status: done" ] \
  && ok "(F4) trail-pr runs AFTER the done write: the one trail call saw '## Status: done' (the trail carries the stamp)" \
  || no "(F4) list='$FE_LST' trail log: $(tr '\n' '|' < "$FE_TRAIL_LOG")"
grep -qE '^- [^ ]+ trail-pr: skipped — gh pr create failed \(stub\)$' "$P/$RF_REL" && grep -qxF 'trail-pr: skipped — gh pr create failed (stub)' "$FX/fe.err" \
  && ok "(F4) the failed trail is visible: its line is printed and appended to ## Progress" || no "(F4) failure line missing: $(tr '\n' '|' < "$FX/fe.err")"
c1="$(cksum < "$P/$RF_REL")"
lst="$(FE_H="$FTD/automate-helpers.sh" fe_glob)"
[ -z "$lst" ] && [ "$(wc -l < "$FE_TRAIL_LOG" | tr -d ' ')" = 1 ] && [ "$c1" = "$(cksum < "$P/$RF_REL")" ] \
  && ok "(F4) a later --finalize does NOT retry the failed trail (the run is done, not listed, byte-unchanged) — the documented limit" \
  || no "(F4) retry leg: list='$lst' trail calls=$(wc -l < "$FE_TRAIL_LOG")"
o="$(cd "$P" && bash "$H" trail-pr "$RF_REL" --reason done)"
case "$o" in "trail-pr: skipped"*|"") no "(F4) hand recovery 'trail-pr --reason done' shipped nothing: '$o'" ;;
  *) ok "(F4) the documented recovery — a hand 'trail-pr <runfile> --reason done' — ships the trail ('$o')" ;; esac
# Mutation control: a trail cut BEFORE the done write records 'paused' — the order leg turns red.
MUTFT="$TOP/mutd-fetrail"; mkdir -p "$MUTFT"; cp -R "$FTD"/* "$MUTFT/"
awk 'index($0, "  local tmp; tmp=\"$(mktemp \"${rf_abs}.fe.XXXXXX\")\"")==1 { print "  bash \"$HLP\" trail-pr \"$rf_abs\" --reason done >/dev/null 2>&1  # mutant A4" } { print }' "$TB" > "$MUTFT/automate-trail.sh"
if grep -q '# mutant A4' "$MUTFT/automate-trail.sh" && bash -n "$MUTFT/automate-trail.sh"; then
  fe_trail_leg 209 "$MUTFT"
  [ "$(head -n1 "$FE_TRAIL_LOG")" = "trail-pr saw: ## Status: paused" ] \
    && ok "(F4) control: a trail-pr cut before the done write sees 'paused' — the order leg is load-bearing" \
    || no "(F4) control did not discriminate: $(tr '\n' '|' < "$FE_TRAIL_LOG")"
else
  no "(F4) mutant A4 not built"
fi

# (F2) eligibility + lock: only paused/awaiting_go/remaining-0/Current-done runs finalize.
new_fixture 204
( cd "$P" || exit 1; git checkout -q -- README; rm -f stray.txt; rm -f "$AUTD"/*.md )
fe_rf automate-a-eligible paused awaiting_go x done
fe_rf automate-b-unchecked paused awaiting_go ' ' done
fe_rf automate-c-otherreason paused awaiting_merge x done
fe_rf automate-d-curnotdone paused awaiting_go x awaiting_merge
fe_rf automate-e-eligible paused awaiting_go x done
want_all="$(printf '%s\n' "$AUTD/automate-a-eligible.md" "$AUTD/automate-b-unchecked.md" "$AUTD/automate-c-otherreason.md" "$AUTD/automate-d-curnotdone.md" "$AUTD/automate-e-eligible.md")"
[ "$(cd "$P" && bash "$H" resume-glob "$AUTD")" = "$want_all" ] && ok "(F2) plain resume-glob output unchanged (all five listed, sorted)" || no "(F2) plain list: $(cd "$P" && bash "$H" resume-glob "$AUTD" | tr '\n' ' ')"
sums() { (cd "$P/$AUTD" && cksum automate-*.md); }
s0="$(sums)"
bash "$HERE/run-lock.sh" acquire --owner fe-test-holder --root "$P" >/dev/null 2>&1
lst="$(fe_glob)"
[ "$lst" = "$want_all" ] && [ "$s0" = "$(sums)" ] && ok "(F2) run lock held ⇒ nothing finalized, every run listed, all byte-unchanged" || no "(F2) lock-held list: $(printf '%s' "$lst" | tr '\n' ' ')"
[ "$(grep -c 'not finalized — finalize-empty: skipped — run lock held by fe-test-holder' "$FX/fe.err")" = 2 ] && ok "(F2) stderr names the lock holder for both eligible runs" || no "(F2) stderr: $(tr '\n' '|' < "$FX/fe.err")"
bash "$HERE/run-lock.sh" release --owner fe-test-holder --root "$P" >/dev/null 2>&1
spy_reset
lst="$(fe_glob)"
sed 's/^/    | /' "$FX/fe.err"
want_rest="$(printf '%s\n' "$AUTD/automate-b-unchecked.md" "$AUTD/automate-c-otherreason.md" "$AUTD/automate-d-curnotdone.md")"
[ "$lst" = "$want_rest" ] && ok "(F2) lock released ⇒ the two eligible runs finalized; unchecked / other pause_reason / Current-not-done listed" || no "(F2) list: $(printf '%s' "$lst" | tr '\n' ' ')"
for r in automate-a-eligible automate-e-eligible; do grep -qxF -- "## Status: done" "$P/$AUTD/$r.md" || no "(F2) $r not done"; done
s1="$(sums | grep -v -e '-eligible\.md$')"; s0r="$(printf '%s\n' "$s0" | grep -v -e '-eligible\.md$')"
[ "$s1" = "$s0r" ] && ok "(F2) ineligible runs byte-untouched" || no "(F2) an ineligible run was modified"
[ "$(spy_count '^trail-pr .* --reason done$' "$SPYLOG")" = 2 ] && [ "$(count_creates)" = 2 ] && ok "(F2) mode off: one trail-pr --reason done (one trail PR) per finalized run" || no "(F2) trail calls: $(spy_count '^trail-pr' "$SPYLOG") creates: $(count_creates)"
[ "$(grep -c '^finalize-empty: finalized ' "$FX/fe.err")" = 2 ] && ! grep -q 'not finalized' "$FX/fe.err" && ok "(F2) stderr: two finalized lines, no ineligible noise" || no "(F2) stderr: $(tr '\n' '|' < "$FX/fe.err")"

# (F2b) the OWNER CHECK-OFF shape: a parked run whose ## Current item the owner checked off
# `# skipped:` / `# abandoned:` (§5) with nothing left in its Queue finalizes too, whatever its
# pause_reason. A plain [x] (no owner mark), another unchecked row, or a coordinator run does not.
new_fixture 209
( cd "$P" || exit 1; git checkout -q -- README; rm -f stray.txt; rm -f "$AUTD"/*.md )
fe_ck() { # <run_id> <REQ queue row tail> <extra Run Config line or ''> <extra Queue row or ''>
  cat > "$P/$AUTD/$1.md" <<RF
# Automate Run: fixture $1
## Status: paused
## Run Config
- mode: safe
$3
## Queue
- [x] $REQ$2
$4
## Current
- item: $REQ | status: failed | pr: null | branch: null
- pause_reason: escalated
## Progress
- t0 picked $REQ
RF
}
fe_ck automate-f-skipped '  # skipped: superseded by lane L9' '' ''
fe_ck automate-g-abandoned '  # abandoned: owner dropped it' '' ''
fe_ck automate-h-plainx '' '' ''
fe_ck automate-i-coord '  # skipped: superseded' '- parallel: 2' ''
fe_ck automate-j-unchecked '  # skipped: superseded' '' '- [ ] .supervisor/requirements/f/03-c.md'
ck_f="$(cd "$P" && bash "$H" finalize-empty "$AUTD/automate-f-skipped.md" --check)"; sf="$(sums)"
[ "$ck_f" = "finalize-empty: eligible $AUTD/automate-f-skipped.md (owner check-off)" ] && [ "$sf" = "$(sums)" ] && grep -qxF -- "## Status: paused" "$P/$AUTD/automate-f-skipped.md" \
  && ok "(F2b) --check names the owner check-off shape and writes nothing" || no "(F2b) --check: '$ck_f'"
ck_h="$(cd "$P" && bash "$H" finalize-empty "$AUTD/automate-h-plainx.md" --check)"
ck_i="$(cd "$P" && bash "$H" finalize-empty "$AUTD/automate-i-coord.md" --check)"
ck_j="$(cd "$P" && bash "$H" finalize-empty "$AUTD/automate-j-unchecked.md" --check)"
[ "$ck_h" = "finalize-empty: skipped — pause_reason escalated, not awaiting_go" ] \
  && [ "$ck_i" = "finalize-empty: skipped — coordinator run (its lanes close through lanes.md)" ] \
  && [ "$ck_j" = "finalize-empty: skipped — 1 unchecked item(s) remain" ] \
  && ok "(F2b) no owner mark / coordinator run / an unchecked row left ⇒ skipped with its reason" || no "(F2b) skips: '$ck_h' | '$ck_i' | '$ck_j'"
s0="$(sums)"
spy_reset
lst="$(fe_glob)"
want_rest="$(printf '%s\n' "$AUTD/automate-h-plainx.md" "$AUTD/automate-i-coord.md" "$AUTD/automate-j-unchecked.md")"
[ "$lst" = "$want_rest" ] && ok "(F2b) resume-glob --finalize closes the skipped and abandoned runs, lists the other three" || no "(F2b) list: $(printf '%s' "$lst" | tr '\n' ' ')"
# the three refusals are by design (ineligible), so resume-glob prints nothing for them — only the two finalized runs' lines
! grep -q 'not finalized' "$FX/fe.err" && [ "$(grep -c '^finalize-empty: finalized ' "$FX/fe.err")" = 2 ] \
  && ok "(F2b) stderr: two finalized lines, no 'not finalized' noise for plain [x] / coordinator / unchecked-row runs" || no "(F2b) stderr: $(tr '\n' '|' < "$FX/fe.err")"
for r in automate-f-skipped:skipped automate-g-abandoned:abandoned; do
  f="$P/$AUTD/${r%%:*}.md"
  grep -qxF -- "## Status: done" "$f" && grep -qxF -- "- pause_reason: null" "$f" && grep -q " auto-finalized: queue empty after owner check-off (${r#*:})$" "$f" \
    && grep -qF -- "- item: $REQ | status: failed | pr: null" "$f" \
    && ok "(F2b) ${r%%:*}: done, pause_reason null, 'after owner check-off (${r#*:})', ## Current item line untouched" || no "(F2b) ${r%%:*}: $(grep -E '^## Status|pause_reason|auto-finalized' "$f" | tr '\n' '|')"
done
s1="$(sums | grep -v -e '-skipped\.md$' -e '-abandoned\.md$')"; s0r="$(printf '%s\n' "$s0" | grep -v -e '-skipped\.md$' -e '-abandoned\.md$')"
[ "$s1" = "$s0r" ] && ok "(F2b) the three ineligible runs are byte-untouched" || no "(F2b) an ineligible run was modified"
[ "$(spy_count '^trail-pr .* --reason done$' "$SPYLOG")" = 2 ] && ok "(F2b) one trail-pr --reason done per finalized run" || no "(F2b) trail calls: $(spy_count '^trail-pr' "$SPYLOG")"

# (F3) branch mode ON: finalized; trail-pr meta-pushes (no PR), no trail-unstage.
export LOOMWRIGHT_MEMORY_REPO_ALLOWLIST="acme/widgets,vikashruhilgit/loomwright"
new_fixture 205; bm_switch
fe_rf "$RUN_ID" paused awaiting_go x done
: > "$GH_STUB_DIR/argv.log"
lst="$(fe_glob)"
sed 's/^/    | /' "$FX/fe.err"
[ -z "$lst" ] && grep -qxF -- "## Status: done" "$P/$RF_REL" && ok "(F3) branch mode: finalized and not listed" || no "(F3) list='$lst' status=$(grep '^## Status' "$P/$RF_REL")"
grep -q "^trail-pr: meta-pushed $BMB" "$FX/fe.err" && ! grep -q '^trail-unstage' "$FX/fe.err" && ok "(F3) trail meta-pushed; no trail-unstage in branch mode" || no "(F3) stderr: $(tr '\n' '|' < "$FX/fe.err")"
[ "$(count_creates)" = 0 ] && ok "(F3) no gh pr create in branch mode" || no "(F3) a PR was created"
grep -qxF -- "## Status: done" < <(bm_show "$RF_REL0") && ok "(F3) the metadata branch holds the finalized run file" || no "(F3) branch run file not done"
# The trail, process-registry and sweep lines are appended AFTER the trail push; the settle
# push (trail-pr --settle, finalize-empty's last step) must carry them, so the branch copy is
# the local file byte for byte — before the settle the branch stayed those three lines behind.
grep -q "^trail-pr: settled $BMB" "$FX/fe.err" && grep -q ' sweep (dry run): ' "$P/$RF_REL" \
  && cmp -s <(bm_show "$RF_REL0") "$P/$RF_REL" \
  && ok "(F3) settle: the metadata branch's run file equals the local one, run-end lines included ('trail-pr: settled $BMB')" \
  || no "(F3) settle: branch copy differs from local: $(diff <(bm_show "$RF_REL0") "$P/$RF_REL" | head -4 | tr '\n' '|') stderr: $(grep 'settle' "$FX/fe.err" | tr '\n' '|')"
unset LOOMWRIGHT_MEMORY_REPO_ALLOWLIST

# =============================================================================
echo "== CL. closeout-classify: every closeout string is classified; kept/unknown/refusal ⇒ leftover (automate-followups/32 Part A) =="
# SKILL §1.5 `closeout-classify` row, §6 step 1 "Close-out leftover gate".
# (CL1) table drift guard: every closeout string template automate-trail.sh can
# print (closeout, _co_current, _sync_primary's SYNC_SKIP) matches a CLOSEOUT_TABLE
# row — a new string must be classified on purpose, never fall through as unknown.
co_templates() { # <automate-trail.sh> → one sample line per closeout string template
  awk '/^_sync_primary\(\) \{/{on=1} /^# finalize-empty \(SKILL/{on=0} on && $0 !~ /^[[:space:]]*#/' "$1" \
    | grep -oE '((echo |=)"(\$S |closeout: )[^"]*"|SYNC_SKIP="[^"]*")' \
    | sed -E 's/^(echo |=)"//; s/^SYNC_SKIP="/closeout: skipped — /; s/"$//; s/^\$S /closeout: skipped — /' \
    | sed -E 's/\$\([^)]*\)/X/g; s/\$\{[^}]*\}/X/g; s/\$[A-Za-z_][A-Za-z0-9_]*/X/g' \
    | grep -vxE 'closeout: skipped —( X)? ?' | sed '/^$/d' | env LC_ALL=C sort -u   # "$S $SYNC_SKIP": the SYNC_SKIP templates carry it
}
cl_unknown() { # <automate-trail.sh> → the templates the classifier reads as unknown
  local t
  while IFS= read -r t; do
    grep -q "	unknown	" < <(printf '%s\n' "$t" | cls --run r --item i --pr p) && printf '%s\n' "$t"
  done <<CLT
$(co_templates "$1")
CLT
  return 0
}
ntpl="$(co_templates "$TB" | wc -l | tr -d ' ')"
unk="$(cl_unknown "$TB")"
[ "$ntpl" -ge 30 ] && [ -z "$unk" ] && ok "(CL1) all $ntpl closeout string templates in automate-trail.sh match a CLOSEOUT_TABLE row" || no "(CL1) templates=$ntpl unclassified: $(printf '%s' "$unk" | tr '\n' '|')"
MUTCL="$TOP/mutd-cl"; mkdir -p "$MUTCL"
awk '{ print } index($0, "  if [ \"$st\" != \"merged\" ]; then echo \"$S pr not merged")==1 { print "  echo \"$S a brand-new refusal nobody classified\"" }' "$TB" > "$MUTCL/automate-trail.sh"
if cmp -s "$TB" "$MUTCL/automate-trail.sh"; then no "(CL1) drift mutant not built"
else
  case "$(cl_unknown "$MUTCL/automate-trail.sh")" in *"a brand-new refusal nobody classified"*) ok "(CL1) control: a new unclassified closeout string is caught by the drift guard" ;; *) no "(CL1) control: drift guard missed a new string" ;; esac
fi
# (CL2) literal lines.
cl_one() { printf '%s\n' "$1" | cls --run R1 --item q/01.md --pr "$PRURL"; }
for l in "closeout: synced — main at abc1234" "closeout: skipped — already synced (main at origin/main)" "closeout: skipped — ## Current is q/02.md (https://x/pull/9), not this item/PR" "closeout: skipped — ## Current already done" "closeout: removed — branch feature/x (tip == merged head abc)"; do
  [ "$(cl_one "$l")" = complete ] && ok "(CL2) complete: ${l#closeout: }" || no "(CL2) not complete: $l ⇒ $(cl_one "$l")"
done
want_row() { [ "$(cl_one "$1")" = "leftover	R1	q/01.md	$PRURL	$2	${1#closeout: }" ]; }
want_row "closeout: removed — worktree /w/a; kept /w/b still dirty after salvage" worktree && ok "(CL2) mixed 'removed — worktree A; kept B' ⇒ ONE worktree leftover row (kept wins over the verb)" || no "(CL2) mixed line: $(cl_one "closeout: removed — worktree /w/a; kept /w/b still dirty after salvage")"
# (CL2k) S3 wave-1 review: "kept" inside a NAME never flips a clean line — only the partial-removal form counts.
for l in "closeout: checked — - [x] reqs/kept-sessions.md" "closeout: skipped — already removed (no worktree on feat/kept-x)" \
         "closeout: removed — branch feat/kept-x (tip == merged head abc123def456)" "closeout: removed — worktree /w/kept-a"; do
  [ "$(cl_one "$l")" = complete ] && ok "(CL2k) a name containing 'kept' stays complete: ${l#closeout: }" || no "(CL2k) flipped to leftover: $l ⇒ $(cl_one "$l")"
done
want_row "closeout: skipped — pr not merged (awaiting_merge)" gate && ok "(CL2) 'skipped — pr not merged …' ⇒ leftover (gate)" || no "(CL2) pr not merged"
want_row "closeout: frobnicated — something new" unknown && ok "(CL2) an unknown closeout: line ⇒ leftover (unknown)" || no "(CL2) unknown line: $(cl_one 'closeout: frobnicated — something new')"
want_row "closeout: skipped — uncommitted changes outside the trail paths (README)" sync && ok "(CL2) sync skipped on a dirty primary ⇒ leftover (sync)" || no "(CL2) dirty sync"
want_row "closeout: skipped — no done brief" stamp && ok "(CL2) 'skipped — no done brief' ⇒ leftover (stamp)" || no "(CL2) no done brief"
# (CL2l) automate-followups/36 A1: a run lock held by a LIVE process is `run_lock_held` — neither
# complete nor a leftover; a dead or unreadable holder stays `leftover lock`.
o="$(cl_one "closeout: skipped — run lock held by automate:r-L1 (live pid 4242)")"
[ "$o" = "run_lock_held	R1	q/01.md	$PRURL	lock	skipped — run lock held by automate:r-L1 (live pid 4242)" ] \
  && ok "(CL2l) '… run lock held by <owner> (live pid <p>)' ⇒ ONE run_lock_held row (not complete, not leftover)" || no "(CL2l) live: $o"
want_row "closeout: skipped — run lock held by automate:r-L1 (holder pid 4242 not running)" lock && ok "(CL2l) a dead holder ⇒ leftover (lock)" || no "(CL2l) dead: $(cl_one "closeout: skipped — run lock held by automate:r-L1 (holder pid 4242 not running)")"
want_row "closeout: skipped — run lock held by unknown (holder pid unknown not running)" lock && ok "(CL2l) an unreadable holder ⇒ leftover (lock)" || no "(CL2l) unreadable holder"
CLR="$TOP/cl-held.md"; printf '# Automate Run: h\n## Status: running\n## Queue\n- [ ] q/01.md\n## Current\n- item: null | status: null | pr: null | branch: null\n- pause_reason: null\n## Progress\n- t0 run created\n' > "$CLR"
c0="$(cksum < "$CLR")"
printf 'brief-repair: skipped — nothing to repair\ncloseout: skipped — run lock held by automate:r-L1 (live pid 4242)\n' | cls --run R1 --item q/01.md --pr "$PRURL" --record "$CLR" >/dev/null
[ "$c0" = "$(cksum < "$CLR")" ] && ok "(CL2l) --record on a run_lock_held answer appends nothing (no false 'nothing to close out')" || no "(CL2l) --record appended: $(tail -n1 "$CLR")"
o="$(printf 'brief-repair: repaired x\ntrail-pr: skipped — gh failed\n' | cls --run R1)"
[ "$o" = "leftover	R1	-	-	none	no closeout: line in the input" ] && ok "(CL2) no closeout: line at all ⇒ one leftover row (nothing proves the close-out ran); brief-repair/trail-pr lines ignored" || no "(CL2) no closeout line: $o"
bash "$H" closeout-classify --bogus </dev/null >/dev/null 2>&1; [ $? -eq 1 ] && ok "(CL2) usage error exits 1" || no "(CL2) usage error rc"

echo "== CL. a real close-out that kept a worktree + a branch (tip != merged head); 'Clean up now' never forces =="
REALGIT="$(command -v git)"
GSHIM="$TOP/gshim"; mkdir -p "$GSHIM"
printf '#!/usr/bin/env bash\necho "git $*" >> "$GITLOG"\nexec "%s" "$@"\n' "$REALGIT" > "$GSHIM/git"; chmod +x "$GSHIM/git"
CUD="$TOP/cud"; mkdir -p "$CUD"; cp "$SPYD"/*.sh "$SPYD"/*.py "$CUD/"; cp -R "$SPYD/automate-helpers.d" "$CUD/"; cp -R "$SPYD/automate-trail.d" "$CUD/"; cp -R "$SPYD/setup-memory.d" "$SPYD/meta-sync.d" "$CUD/"
cat > "$CUD/automate-helpers.sh" <<'SHIM'
#!/usr/bin/env bash
if [ "${1:-}" = trail-pr ]; then echo "trail-pr: skipped — stubbed"; exit 0; fi
exec bash "$(dirname "$0")/automate-helpers.real.sh" "$@"
SHIM
mv "$CUD/worktree-salvage.sh" "$CUD/worktree-salvage.real.sh"
printf '#!/usr/bin/env bash\necho "SALVAGE $1" >> "$GITLOG"\nexec bash "$(dirname "$0")/worktree-salvage.real.sh" "$@"\n' > "$CUD/worktree-salvage.sh"
export GITLOG="$TOP/git.log"
cu_closeout() { (cd "$P" && PATH="$GSHIM:$PATH" bash "$CUD/automate-helpers.sh" closeout "$RF_REL" "$REQ" "$PRURL"); }
closeout_fixture 301
( cd "$FX/wt-pr" && echo more > more.txt && git add more.txt && git commit -qm "other work, same branch name" )
moved_tip="$(git -C "$P" rev-parse feature/x)"
: > "$GITLOG"
out="$(cu_closeout)"
rows="$(printf '%s\n' "$out" | cls --run "$RUN_ID" --item "$REQ" --pr "$PRURL")"
printf '%s\n' "$rows" | sed 's/^/    | /'
[ "$(printf '%s\n' "$rows" | cut -f5 | tr '\n' ' ')" = "worktree branch " ] && ok "(CL3) one leftover row per kept step: worktree + branch" || no "(CL3) rows: $(printf '%s' "$rows" | cut -f5 | tr '\n' ' ')"
[ "$(printf '%s\n' "$rows" | cut -f1-4 | env LC_ALL=C sort -u)" = "leftover	$RUN_ID	$REQ	$PRURL" ] && ok "(CL3) every row carries run_id / item / pr (a 'Clean up now' target)" || no "(CL3) row targets: $(printf '%s' "$rows" | cut -f1-4 | tr '\n' '|')"
# "Clean up now" = re-run closeout, re-classify ONCE.
out2="$(cu_closeout)"
rows2="$(printf '%s\n' "$out2" | cls --run "$RUN_ID" --item "$REQ" --pr "$PRURL")"
[ "$(printf '%s\n' "$rows2" | cut -f5 | tr '\n' ' ')" = "worktree branch " ] && ok "(CL4) 'Clean up now' re-run: both leftovers survive (reported, asked Keep/Stop only)" || no "(CL4) re-run rows: $rows2"
[ -d "$FX/wt-pr" ] && [ "$(git -C "$P" rev-parse feature/x)" = "$moved_tip" ] && ok "(CL4) the worktree and the branch at a foreign tip are still there" || no "(CL4) foreign-tip worktree/branch removed"
grep -F "worktree remove $FX/wt-pr" "$GITLOG" >/dev/null && no "(CL4) a foreign-tip worktree was removed" || ok "(CL4) never 'git worktree remove' on the foreign-tip worktree"
grep -E '^git (.* )?branch -D' "$GITLOG" >/dev/null && no "(CL4) git branch -D ran on a foreign tip" || ok "(CL4) never 'git branch -D' on a foreign tip"
grep -E '^git (.* )?(reset|stash)( |$)|--force|^git (.* )?push( .*)? (-f|\+)' "$GITLOG" >/dev/null && no "(CL4) a reset/stash/force: $(grep -E 'reset|stash|--force' "$GITLOG" | head -3 | tr '\n' '|')" || ok "(CL4) never a reset, a stash or a force (git argv log)"
# Matching tip: the worktree is removed, and only AFTER worktree-salvage.sh ran on it.
closeout_fixture 302
: > "$GITLOG"
cu_closeout >/dev/null
ls_="$(grep -nF "SALVAGE $FX/wt-pr" "$GITLOG" | head -n1 | cut -d: -f1)"
lr_="$(grep -nF "worktree remove $FX/wt-pr" "$GITLOG" | head -n1 | cut -d: -f1)"
[ -n "$ls_" ] && [ -n "$lr_" ] && [ "$ls_" -lt "$lr_" ] && [ ! -d "$FX/wt-pr" ] && ok "(CL4) a merged-head worktree is removed only after worktree-salvage.sh ran on it (log lines $ls_ < $lr_)" || no "(CL4) salvage/remove order: salvage=$ls_ remove=$lr_"

echo "== CL. an already closed-out item: complete, nothing asked, ≤1 'nothing to close out' line after two passes =="
closeout_fixture 303
o0="$(run_closeout)"
[ "$(printf '%s\n' "$o0" | cls --run "$RUN_ID" --item "$REQ" --pr "$PRURL" --record "$P/$RF_REL")" = complete ] && ok "(CL5) the first, real close-out classifies complete" || no "(CL5) first close-out: $(printf '%s\n' "$o0" | cls)"
grep -q 'nothing to close out' "$P/$RF_REL" && no "(CL5) a close-out that changed things recorded 'nothing to close out'" || ok "(CL5) a close-out that changed things records no 'nothing to close out' line"
for cl5_pass in 1 2; do
  o="$(run_closeout)"
  v="$(printf '%s\n' "$o" | cls --run "$RUN_ID" --item "$REQ" --pr "$PRURL" --record "$P/$RF_REL")"
  [ "$v" = complete ] || no "(CL5) pass $cl5_pass: $v"
  [ "$cl5_pass" = 1 ] && { cp "$P/$RF_REL" "$FX/rf.p1"; cp "$P/$REQ" "$FX/req.p1"; }
done
n_nt="$(grep -c "closeout: nothing to close out — $REQ\$" "$P/$RF_REL")"
[ "$n_nt" = 1 ] && ok "(CL5) two idempotent passes ⇒ complete both times, exactly ONE 'closeout: nothing to close out' line" || no "(CL5) nothing-to-close-out lines: $n_nt"
cmp -s "$FX/rf.p1" "$P/$RF_REL" && cmp -s "$FX/req.p1" "$P/$REQ" && ok "(CL5) the second pass mutates nothing (run file + requirement byte-identical)" || no "(CL5) second pass mutated files"
