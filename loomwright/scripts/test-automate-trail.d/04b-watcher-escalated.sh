# =============================================================================
# 04b-watcher-escalated — the WE (escalated park: watcher armed + settle re-check) and K (SKILL wiring, Part B)
# sections, moved verbatim out of 04-watcher-branch-mode.sh (2026-12-11) so they run in their own pool group:
# the one part took 222 s on a quiet CI runner, WE about half of it. WATCH and MARK come from 00-shared.sh.
declare -F tat_part >/dev/null && [ -n "${TOP:-}" ] && [ -d "$TOP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-trail.sh, never standalone (its fixtures need the suite's \$TOP)" >&2; exit 2; }
echo "== WE. escalated park: watcher armed + settle re-check (automate-followups/31) =="
# Every leg runs the watcher against an `escalated` park whose ## Current carries
# the `- escalation_cause:` line Subtask 1's `current-escalation` writes.
ESHA="1e35336aaaabbbbccccddddeeeeffff000011112"
we_park() { # <cause> [current-escalation flags…] — turn the fixture's park into an escalated one
  local c="$1"; shift
  (cd "$P" && bash "$H" current-set "$RF_REL" --item "$REQ" --status escalated --pr "$PRURL" --branch feature/x --pause-reason escalated >/dev/null \
    && bash "$H" current-escalation "$RF_REL" --cause "$c" "$@" >/dev/null)
}
# we_open: the PR is OPEN at head $ESHA with an empty rollup (review iteration 1: the
# watcher reports only when the recorded sha IS the PR's current headRefOid and every
# OTHER rollup check is settled green — both read from the armed re-check's own
# `gh pr view --json headRefOid,statusCheckRollup`, a second call the state poll never makes).
# WE_GH wraps the stub for this section: it answers that rollup-only read itself from
# prs.json WITHOUT popping state-seq (the stub pops one state per `pr view <url>` call,
# and the rollup read is not a state poll), and with $GH_STUB_DIR/rollup-fail present it
# fails ANY read naming statusCheckRollup. Every other call goes to the stub unchanged.
WE_GH="$TOP/we-gh"
cat > "$WE_GH" <<'WEGH'
#!/usr/bin/env bash
d="$GH_STUB_DIR"
case "$*" in *statusCheckRollup*)
  if [ -f "$d/rollup-fail" ]; then echo "$*" >> "$d/argv.log"; echo 'GraphQL: statusCheckRollup timed out' >&2; exit 1; fi ;;
esac
case "${1:-} ${2:-}" in "api repos/"*"/compare/"*)   # the head-moved notice's compare: compare.json, else a failed read
  echo "$*" >> "$d/argv.log"; [ -f "$d/compare.json" ] || exit 1
  if [ -f "$d/compare-fail-once" ]; then rm -f "$d/compare-fail-once"; echo 'HTTP 502' >&2; exit 1; fi
  cat "$d/compare.json"; exit 0 ;;
esac
case "${1:-} ${2:-} ${4:-} ${5:-} ${6:-}" in "pr view --json headRefOid,statusCheckRollup ")
  echo "$*" >> "$d/argv.log"
  jq -e --arg h "${3:-}" '[.[] | select(.url == $h)] | last' "$d/prs.json" || exit 1
  exit 0 ;;
esac
exec "$WE_STUB" "$@"
WEGH
chmod +x "$WE_GH"
export WE_STUB="$LOOMWRIGHT_GH_BIN"
export LOOMWRIGHT_GH_BIN="$WE_GH"
we_open() { jq --arg h "$ESHA" '.[0].state = "OPEN" | .[0].headRefOid = $h | .[0].statusCheckRollup = []' "$GH_STUB_DIR/prs.json" > "$GH_STUB_DIR/p.tmp" && mv "$GH_STUB_DIR/p.tmp" "$GH_STUB_DIR/prs.json"; }
we_watch() { (cd "$P" && LOOMWRIGHT_MERGE_WATCH_INTERVAL=0 LOOMWRIGHT_MERGE_WATCH_MAX_SECONDS=60 bash "$WATCH" "$RF_REL" "$REQ" "$PRURL" </dev/null 2>&1); }
we_n() { grep -c -- "$1" "$P/$RF_REL" 2>/dev/null || true; }
# check polling = `run view` and every `api` read but a compare: the close-out after the merge asks GitHub's compare
# whether the merged head contains the local branch (merged-head.sh), which polls no check
we_calls() { grep -E '^(run view|api )' "$GH_STUB_DIR/argv.log" 2>/dev/null | grep -vcE '^api repos/[^ ]*/compare/' || true; }
rj() { jq -cn --argjson a "$1" --arg s "$2" --arg c "$3" --arg h "${4:-$ESHA}" '{attempt:$a,status:$s,conclusion:$c,headSha:$h}'; }

# (E1, AC8 + AC12) escalated park, cause check_red ⇒ armed, merge closes it out,
# no check polling at all.
closeout_fixture 401; spy_reset; we_open
we_park check_red --check ci --run-id 555 --attempt 1 --sha "$ESHA"
grep -qE '^- escalation_cause: check_red \| check: ci' "$P/$RF_REL" && ok "(E1) fixture: ## Current carries the current-escalation line" || no "(E1) fixture line: $(cur_block "$P/$RF_REL" | tr '\n' '|')"
printf 'OPEN\nOPEN\nMERGED\n' > "$GH_STUB_DIR/state-seq"; rj 2 completed success > "$GH_STUB_DIR/run-seq"
wout="$(we_watch)"
[ "$(spy_count '^closeout ' "$SPYLOG")" = "1" ] && grep -qxF -- "- [x] $REQ" "$P/$RF_REL" && ok "(E1) AC8: an escalated park's watcher closes the item out on merge (one closeout)" || no "(E1) closeout: $wout"
[ "$(we_calls)" = "0" ] && [ "$(we_n 'merge-watch: now mergeable:')" = "0" ] && [ "$(spy_count automate_escalation_recheck "$SPYLOG.webhook")" = "0" ] && ok "(E1) AC12: check_red ⇒ no check polling, no re-check report" || no "(E1) check_red polled: calls=$(we_calls)"
[ "$(spy_count notify "$SPYLOG.notify")" = "1" ] && [ "$(spy_count automate_merge_watch "$SPYLOG.webhook")" = "1" ] && ok "(E1) one merge notify, as for awaiting_merge" || no "(E1) notify count"

# (E2, AC12) findings / other / a re-checkable cause naming ANOTHER PR ⇒ no polling.
closeout_fixture 402
for wc in findings other foreign; do
  spy_reset; we_open; : > "$GH_STUB_DIR/argv.log"
  if [ "$wc" = foreign ]; then
    we_park check_pending --check ci --run-id 555 --attempt 1 --sha "$ESHA"
    (cd "$P" && bash "$H" current-set "$RF_REL" --item "$REQ" --status escalated --pr "https://github.com/acme/widgets/pull/70" --branch feature/x --pause-reason escalated >/dev/null)
  else we_park "$wc"; fi
  printf 'OPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"; rj 1 completed success > "$GH_STUB_DIR/run-seq"
  we_watch >/dev/null
  [ "$(we_calls)" = "0" ] && [ "$(spy_count automate_escalation_recheck "$SPYLOG.webhook")" = "0" ] && ok "(E2) AC12: $wc ⇒ no check polling" || no "(E2) $wc polled: $(we_calls)"
done

# (E2b, af36-remainder/01 AC8) validation_unrun is an engine-side park cause (an unrun
# running-system Validation step), never a check: even with a run id whose run is green on
# the PR head — the exact shape E3 reports — the watcher never polls and never writes
# `now mergeable`; a merge still closes the item out.
closeout_fixture 420; spy_reset; we_open; : > "$GH_STUB_DIR/argv.log"
we_park validation_unrun --check "V2 Running system" --run-id 555 --attempt 1 --sha "$ESHA"
grep -qE '^- escalation_cause: validation_unrun \| check: V2 Running system' "$P/$RF_REL" && ok "(E2b) fixture: ## Current carries the validation_unrun line" || no "(E2b) fixture line: $(cur_block "$P/$RF_REL" | tr '\n' '|')"
printf 'OPEN\nOPEN\nOPEN\nOPEN\nMERGED\n' > "$GH_STUB_DIR/state-seq"; { rj 1 completed success; rj 1 completed success; } > "$GH_STUB_DIR/run-seq"
we_watch >/dev/null
[ "$(we_calls)" = "0" ] && [ "$(we_n 'merge-watch: now mergeable:')" = "0" ] && [ "$(spy_count automate_escalation_recheck "$SPYLOG.webhook")" = "0" ] && ok "(E2b) validation_unrun ⇒ no check polling, never 'now mergeable', no recheck notify" || no "(E2b) validation_unrun re-checked: calls=$(we_calls) $(grep 'mergeable' "$P/$RF_REL")"
[ "$(spy_count '^closeout ' "$SPYLOG")" = "1" ] && ok "(E2b) the merge still closes a validation_unrun park out (one closeout)" || no "(E2b) closeouts=$(spy_count '^closeout ' "$SPYLOG")"

# (E3, AC10) check_pending → completes green ⇒ exactly one now-mergeable line +
# one recheck notify, then keeps watching and closes out on the merge.
closeout_fixture 403; spy_reset; we_open
we_park check_pending --check claude-review --run-id 555 --attempt 1 --sha "$ESHA"
printf 'OPEN\nOPEN\nOPEN\nOPEN\nMERGED\n' > "$GH_STUB_DIR/state-seq"
{ rj 1 in_progress ""; rj 1 completed success; } > "$GH_STUB_DIR/run-seq"
wout="$(we_watch)"
[ "$(we_n "merge-watch: now mergeable: claude-review green on $ESHA")" = "1" ] && ok "(E3) AC10: exactly one 'now mergeable: claude-review green on <sha>' Progress line" || no "(E3) now-mergeable lines: $(we_n 'now mergeable')"
[ "$(spy_count automate_escalation_recheck "$SPYLOG.webhook")" = "1" ] && [ "$(spy_count automate_merge_watch "$SPYLOG.webhook")" = "1" ] && [ "$(spy_count notify "$SPYLOG.notify")" = "2" ] && ok "(E3) AC10: one automate_escalation_recheck notify (distinct type) + the one merge notify" || no "(E3) webhook: $(cat "$SPYLOG.webhook" 2>/dev/null | tr '\n' '|')"
[ "$(we_calls)" = "2" ] && [ "$(spy_count '^closeout ' "$SPYLOG")" = "1" ] && ok "(E3) latched after the report (2 run-view polls), then the merge closed it out" || no "(E3) calls=$(we_calls) closeouts=$(spy_count '^closeout ' "$SPYLOG")"
grep -q '^run view 555 --json attempt,status,conclusion,headSha$' "$GH_STUB_DIR/argv.log" && ! grep -q '^run rerun\|^pr merge' "$GH_STUB_DIR/argv.log" && ok "(E3) polls via gh run view <run_id>; no rerun, no merge call" || no "(E3) argv: $(tr '\n' '|' < "$GH_STUB_DIR/argv.log")"

# (E4, AC10) check_pending → completes non-green ⇒ one still-failing line carrying
# the rerun command; a restarted watcher does not report it again.
closeout_fixture 404; spy_reset; we_open
we_park check_pending --check claude-review --run-id 555 --attempt 1 --sha "$ESHA"
printf 'OPEN\nOPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"; rj 1 completed failure > "$GH_STUB_DIR/run-seq"
we_watch >/dev/null
[ "$(we_n 'merge-watch: still failing: claude-review failure — rerun: gh run rerun 555 --failed')" = "1" ] && [ "$(spy_count automate_escalation_recheck "$SPYLOG.webhook")" = "1" ] && ok "(E4) AC10: one 'still failing … — rerun: gh run rerun 555 --failed' line + one recheck notify" || no "(E4) still-failing: $(grep 'still failing' "$P/$RF_REL")"
spy_reset; printf 'OPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"
we_watch >/dev/null
[ "$(we_n 'merge-watch: still failing:')" = "1" ] && [ "$(spy_count automate_escalation_recheck "$SPYLOG.webhook")" = "0" ] && ok "(E4) a restarted watcher finds the report in ## Progress and stays silent" || no "(E4) restart re-reported"

# (E5, AC11) check_red_unrelated: the recorded red attempt never reports; a NEWER
# attempt (a human rerun) green ⇒ one now-mergeable; non-green ⇒ one still-failing.
for wv in green red; do
  if [ "$wv" = green ]; then closeout_fixture 405; fin=success; else closeout_fixture 406; fin=failure; fi
  spy_reset; we_open
  we_park check_red_unrelated --check ci --run-id 777 --attempt 1 --sha "$ESHA"
  printf 'OPEN\nOPEN\nOPEN\nOPEN\nOPEN\nOPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"
  { rj 1 completed failure; rj 1 completed failure; rj 1 completed failure; rj 2 in_progress ""; rj 2 completed "$fin"; } > "$GH_STUB_DIR/run-seq"
  we_watch >/dev/null
  if [ "$wv" = green ]; then
    [ "$(we_n "merge-watch: now mergeable: ci green on $ESHA")" = "1" ] && [ "$(we_n 'merge-watch: still failing:')" = "0" ] && ok "(E5) AC11: red attempt 1 silent; attempt 2 green ⇒ one now-mergeable" || no "(E5) green: $(grep -E 'mergeable|failing' "$P/$RF_REL" | tr '\n' '|')"
    [ "$(we_calls)" = "5" ] && ok "(E5) reported on the 5th poll (the first completed attempt 2), then latched" || no "(E5) calls=$(we_calls)"
  else
    [ "$(we_n 'merge-watch: still failing: ci failure — rerun: gh run rerun 777 --failed')" = "1" ] && [ "$(we_n 'merge-watch: now mergeable:')" = "0" ] && [ "$(spy_count automate_escalation_recheck "$SPYLOG.webhook")" = "1" ] && ok "(E5) AC11: attempt 2 red ⇒ one still-failing line with the rerun command" || no "(E5) red: $(grep -E 'mergeable|failing' "$P/$RF_REL" | tr '\n' '|')"
  fi
done

# (E6) no run id recorded ⇒ the check-runs API by name, on the recorded sha.
closeout_fixture 407; spy_reset; we_open
we_park check_pending --check claude-review --sha "$ESHA"
printf 'OPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"
jq -cn '{check_runs:[{name:"ci",status:"completed",conclusion:"success",started_at:"t1"},{name:"claude-review",status:"completed",conclusion:"success",started_at:"t2",details_url:"https://github.com/acme/widgets/actions/runs/999/job/1"}]}' > "$GH_STUB_DIR/api-seq"
we_watch >/dev/null
grep -q "^api repos/acme/widgets/commits/$ESHA/check-runs" "$GH_STUB_DIR/argv.log" && [ "$(we_n "merge-watch: now mergeable: claude-review green on $ESHA")" = "1" ] && ok "(E6) no run id ⇒ gh api commits/<sha>/check-runs by name ⇒ one now-mergeable" || no "(E6) argv: $(tr '\n' '|' < "$GH_STUB_DIR/argv.log")"

# (E6b, V5) a spaced (matrix) check name recorded whole — what escalation-cause writes since it
# reads the snapshot through wait-for-checks-line.sh — is found by name on the no-run-id path
# ⇒ one now-mergeable. Control: the word-split name the old parser recorded (`test`) matches no
# check run ⇒ never reported (the silent loss V5 describes).
for wn in "test (18.x)" "test"; do
  closeout_fixture 408; spy_reset; we_open; : > "$GH_STUB_DIR/argv.log"
  we_park check_pending --check "$wn" --sha "$ESHA"
  printf 'OPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"
  jq -cn '{check_runs:[{name:"lint",status:"completed",conclusion:"success",started_at:"t1"},{name:"test (18.x)",status:"completed",conclusion:"success",started_at:"t2",details_url:"https://github.com/acme/widgets/actions/runs/998/job/1"}]}' > "$GH_STUB_DIR/api-seq"
  we_watch >/dev/null
  if [ "$wn" = "test (18.x)" ]; then
    [ "$(we_n "merge-watch: now mergeable: test (18.x) green on $ESHA")" = "1" ] && ok "(E6b) V5: spaced check name 'test (18.x)', no run id ⇒ found by name ⇒ one now-mergeable" || no "(E6b) spaced name not reported: $(grep -E 'mergeable|failing|escalation_cause' "$P/$RF_REL" | tr '\n' '|')"
  else
    [ "$(we_n 'merge-watch: now mergeable:')" = "0" ] && ok "(E6b) V5 control: the word-split name 'test' matches no check run ⇒ never reported" || no "(E6b) control: truncated name reported"
  fi
done

# (E7, AC9) park → fix-now re-drain → re-park of the SAME PR: both parks run the
# documented launch line (`nohup bash <watcher> <runfile> <item> <pr_url> </dev/null >log &`;
# its env-unset prefix is omitted — the watcher unsets those vars itself, first line).
# dbl_arm <watcher> → DA1/DA2/DA3 = the three assertions.
dbl_arm() {
  local w="$1" i lg1 lg2
  lg1="$TOP/da1-$2.log"; lg2="$TOP/da2-$2.log"
  ( cd "$P" && LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_MERGE_WATCH_MAX_SECONDS=60 nohup bash "$w" "$RF_REL" "$REQ" "$PRURL" </dev/null >"$lg1" 2>&1 & )
  i=0; while [ ! -s "$P/$MARK" ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i+1)); done
  DPID="$(awk -F'\t' '$1=="pid"{print $2}' "$P/$MARK" 2>/dev/null)"
  # The second launcher's own pid is kept, and its EXIT is awaited before its log is read — it exits right
  # after `already running`. This replaced a fixed `sleep 0.3` quiet period (iq02 T07). Bounded: a
  # mutant whose second launch keeps running as a watcher is read after 5 s, its log then is not the
  # one-line `already running`, so DA1 still goes red.
  ( cd "$P" && LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_MERGE_WATCH_MAX_SECONDS=60 nohup bash "$w" "$RF_REL" "$REQ" "$PRURL" </dev/null >"$lg2" 2>&1 ) &
  DA_L2=$!
  i=0; while ! grep -qE 'already running|started|replaced' "$lg2" 2>/dev/null && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i+1)); done
  wait_for_pid_gone "$DA_L2" 5 2>/dev/null || :
  disown "$DA_L2" 2>/dev/null || :
  DA1=1; DA2=1; DA3=1
  [ -n "$DPID" ] && [ "$(cat "$lg2")" = "merge-watch: already running pid=$DPID" ] || DA1=0
  [ -n "$DPID" ] && kill -0 "$DPID" 2>/dev/null || DA2=0
  [ -n "$DPID" ] && [ "$(awk -F'\t' '$1=="pid"{print $2}' "$P/$MARK" 2>/dev/null)" = "$DPID" ] || DA3=0
}
closeout_fixture 408; spy_reset; we_open
we_park check_red --check ci --run-id 555 --attempt 1 --sha "$ESHA"
dbl_arm "$WATCH" fixed
[ "$DA1" = 1 ] && ok "(E7) AC9 (1): the second launch prints 'merge-watch: already running pid=<first pid>'" || no "(E7) second launch: $(cat "$TOP/da2-fixed.log")"
[ "$DA2" = 1 ] && ok "(E7) AC9 (2): the first watcher is still alive after the second launch" || no "(E7) first watcher pid=$DPID gone"
[ "$DA3" = 1 ] && ok "(E7) AC9 (3): the marker's pid field is unchanged" || no "(E7) marker: $(tr '\n' '|' < "$P/$MARK" 2>/dev/null)"
jq '.[0].state = "MERGED"' "$GH_STUB_DIR/prs.json" > "$GH_STUB_DIR/p.tmp" && mv "$GH_STUB_DIR/p.tmp" "$GH_STUB_DIR/prs.json"
i=0; while [ -e "$P/$MARK" ] && [ "$i" -lt 400 ]; do sleep 0.1; i=$((i+1)); done
[ ! -e "$P/$MARK" ] && [ "$(spy_count '^closeout ' "$SPYLOG")" = "1" ] && [ "$(spy_count automate_merge_watch "$SPYLOG.webhook")" = "1" ] && grep -qxF -- "- [x] $REQ" "$P/$RF_REL" && ok "(E7) AC9: the merge then yields exactly one closeout + one merge notify" || no "(E7) closeouts=$(spy_count '^closeout ' "$SPYLOG") marker=$([ -e "$P/$MARK" ] && echo left)"
[ -n "$DPID" ] && kill "$DPID" 2>/dev/null
# mutation control: delete EXACTLY the same-pr_url `already running` branch.
MUT9="$TOP/mut9"; mkdir -p "$MUT9"; cp -R "$SPYD"/* "$MUT9/"
awk 'skip { skip = 0; next } /elif \[ "\$v" -eq 0 \] && \[ "\$opr" = "\$pr_url" \]; then/ { skip = 1; next } { print }' "$WATCH" > "$MUT9/automate-merge-watch.sh"
if [ -s "$MUT9/automate-merge-watch.sh" ] && ! cmp -s "$WATCH" "$MUT9/automate-merge-watch.sh" && bash -n "$MUT9/automate-merge-watch.sh" \
   && [ "$(( $(wc -l < "$WATCH") - $(wc -l < "$MUT9/automate-merge-watch.sh") ))" = "2" ]; then
  ok "(E7) AC9 mutant is valid (non-empty, differs by exactly the 2-line branch, bash -n clean)"
  closeout_fixture 409; spy_reset; we_open
  we_park check_red --check ci --run-id 555 --attempt 1 --sha "$ESHA"
  dbl_arm "$MUT9/automate-merge-watch.sh" mut
  [ "$DA1$DA2$DA3" != 111 ] && ok "(E7) AC9 mutant (same-pr_url branch deleted) is detected: (1)(2)(3)=$DA1$DA2$DA3" || no "(E7) AC9 mutant survived the double-arm assertions"
  for kp in "$DPID" "$(awk -F'\t' '$1=="pid"{print $2}' "$P/$MARK" 2>/dev/null)"; do [ -n "$kp" ] && kill "$kp" 2>/dev/null; done
  i=0; while [ -e "$P/$MARK" ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i+1)); done
else no "(E7) AC9 mutant invalid (empty / identical / bash -n / not exactly 2 lines)"; fi

# (E8, AC13 watcher half) no executed `gh run rerun` / `gh pr merge` / `git push`
# / approval in the watcher (or the classifier); comment and string mentions excluded.
we_exec_re='(^|[;&|({]|then|do|else|&&|\|\|)[[:space:]]*("?\$\{?GH\}?"?|gh)[[:space:]]+(run[[:space:]]+rerun|pr[[:space:]]+merge|pr[[:space:]]+review)|(^|[;&|({]|then|do|else)[[:space:]]*git[[:space:]]+push'
for wf in "$HERE/automate-merge-watch.sh" "$HERE/automate-helpers.d/escalation.sh"; do
  bad="$(grep -vE '^[[:space:]]*#' "$wf" | grep -nE "$we_exec_re" || true)"
  [ -z "$bad" ] && ok "(E8) AC13: $(basename "$wf") executes no gh run rerun / gh pr merge / git push / approval" || no "(E8) $(basename "$wf"): $bad"
done
[ "$(printf '%s\n' '  "$GH" run rerun "$rid" --failed' 'gh pr merge --squash "$u"' '  then git push origin x' | grep -cE "$we_exec_re")" = 3 ] && ok "(E8) the scan's positive control matches executed forms" || no "(E8) scan regex vacuous"
grep -qF 'rerun: gh run rerun' "$HERE/automate-merge-watch.sh" && ok "(E8) the rerun command is printed for the owner (string), never run" || no "(E8) rerun string missing"

# (E9, review iteration 1 — stale per-item state) a recorded sha that is NOT the PR's
# current headRefOid (a later push, or a line left over from an earlier item) ⇒ no
# check polling, no report.
closeout_fixture 410; spy_reset; we_open; : > "$GH_STUB_DIR/argv.log"
we_park check_pending --check claude-review --run-id 555 --attempt 1 --sha aaaaaaa
printf 'OPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"; rj 1 completed success aaaaaaa > "$GH_STUB_DIR/run-seq"
we_watch >/dev/null
[ "$(we_calls)" = "0" ] && [ "$(we_n 'merge-watch: now mergeable:')" = "0" ] && [ "$(spy_count automate_escalation_recheck "$SPYLOG.webhook")" = "0" ] && ok "(E9) recorded sha != PR head ⇒ no polling, no 'now mergeable', no recheck notify" || no "(E9) stale sha reported: calls=$(we_calls) $(grep 'mergeable' "$P/$RF_REL")"
# The state polls never name the rollup; the armed line's head + rollup come from ONE
# `--json headRefOid,statusCheckRollup` read, after which the stale line latches (no more).
[ "$(grep -c -- '--json state,headRefOid$' "$GH_STUB_DIR/argv.log")" = "3" ] && [ "$(grep -c -- '--json headRefOid,statusCheckRollup$' "$GH_STUB_DIR/argv.log")" = "1" ] \
  && [ "$(grep -c '^pr view ' "$GH_STUB_DIR/argv.log")" = "4" ] && ! grep -q -- '--json state,headRefOid,statusCheckRollup' "$GH_STUB_DIR/argv.log" \
  && ok "(E9) head + rollup come from the armed re-check's own gh pr view (3 state polls carry no rollup; one rollup read, then the stale line latches)" || no "(E9) argv: $(tr '\n' '|' < "$GH_STUB_DIR/argv.log")"
# mutation control: delete EXACTLY the head-mismatch latch ⇒ the stale line reports.
MUT10="$TOP/mut10"; mkdir -p "$MUT10"; cp -R "$SPYD"/* "$MUT10/"
grep -vxF '  case "$head" in "$sha"*) ;; *) case "$sha" in "$head"*) ;; *) recheck_done=1; return 0 ;; esac ;; esac' "$WATCH" > "$MUT10/automate-merge-watch.sh"
if [ -s "$MUT10/automate-merge-watch.sh" ] && ! cmp -s "$WATCH" "$MUT10/automate-merge-watch.sh" && bash -n "$MUT10/automate-merge-watch.sh" \
   && [ "$(( $(wc -l < "$WATCH") - $(wc -l < "$MUT10/automate-merge-watch.sh") ))" = "1" ]; then
  closeout_fixture 413; spy_reset; we_open
  we_park check_pending --check claude-review --run-id 555 --attempt 1 --sha aaaaaaa
  printf 'OPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"; rj 1 completed success aaaaaaa > "$GH_STUB_DIR/run-seq"
  (cd "$P" && LOOMWRIGHT_MERGE_WATCH_INTERVAL=0 LOOMWRIGHT_MERGE_WATCH_MAX_SECONDS=60 bash "$MUT10/automate-merge-watch.sh" "$RF_REL" "$REQ" "$PRURL" </dev/null >/dev/null 2>&1)
  [ "$(we_n 'merge-watch: now mergeable: claude-review green on aaaaaaa')" = "1" ] && ok "(E9) mutant (head check deleted) reports the stale sha — the latch is load-bearing" || no "(E9) mutant did not discriminate"
else no "(E9) head-check mutant invalid (empty / identical / bash -n / not exactly 1 line)"; fi
# (E9b) the escalated item's merge: closeout's `current-set --status done` clears the
# line; a second closeout leaves the run file byte-identical.
closeout_fixture 411; spy_reset; we_open
we_park check_pending --check claude-review --run-id 555 --attempt 1 --sha "$ESHA"
jq '.[0].state = "MERGED"' "$GH_STUB_DIR/prs.json" > "$GH_STUB_DIR/p.tmp" && mv "$GH_STUB_DIR/p.tmp" "$GH_STUB_DIR/prs.json"
run_closeout >/dev/null
if ! grep -q '^- escalation_cause:' "$P/$RF_REL" && grep -q 'status: done' < <(cur_block "$P/$RF_REL"); then ok "(E9b) closeout clears the escalated item's escalation_cause line"; else no "(E9b) line survived closeout: $(cur_block "$P/$RF_REL" | tr '\n' '|')"; fi
we_ck="$(cksum < "$P/$RF_REL")"; run_closeout >/dev/null
[ "$(cksum < "$P/$RF_REL")" = "$we_ck" ] && ok "(E9b) a second closeout leaves the run file byte-identical" || no "(E9b) second closeout changed the run file"

# (E10, review iteration 1 — verdict before a more-severe signal) the recorded check
# completes green but ANOTHER rollup check is still pending / red / the rollup is
# unreadable ⇒ no 'now mergeable'; control: only the recorded check itself in the rollup ⇒ reported.
for wo in pending red unreadable self; do
  closeout_fixture 412; spy_reset; we_open
  case "$wo" in
    pending) rl='[{"name":"ci","status":"IN_PROGRESS","conclusion":""}]' ;;
    red) rl='[{"name":"ci","status":"COMPLETED","conclusion":"FAILURE"},{"context":"lint","state":"SUCCESS"}]' ;;
    unreadable) rl='null' ;;
    self) rl='[{"name":"claude-review","status":"IN_PROGRESS","conclusion":""},{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"},{"context":"lint","state":"SUCCESS"}]' ;;
  esac
  jq --argjson r "$rl" '.[0].statusCheckRollup = $r' "$GH_STUB_DIR/prs.json" > "$GH_STUB_DIR/p.tmp" && mv "$GH_STUB_DIR/p.tmp" "$GH_STUB_DIR/prs.json"
  we_park check_pending --check claude-review --run-id 555 --attempt 1 --sha "$ESHA"
  printf 'OPEN\nOPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"; rj 1 completed success > "$GH_STUB_DIR/run-seq"
  we_watch >/dev/null
  if [ "$wo" = self ]; then
    [ "$(we_n "merge-watch: now mergeable: claude-review green on $ESHA")" = "1" ] && ok "(E10) control: other rollup checks settled green (recorded check excluded by name) ⇒ one now-mergeable" || no "(E10) control did not report: $(grep -E 'mergeable|failing' "$P/$RF_REL" | tr '\n' '|')"
  else
    [ "$(we_n 'merge-watch: now mergeable:')" = "0" ] && [ "$(spy_count automate_escalation_recheck "$SPYLOG.webhook")" = "0" ] && ok "(E10) recorded check green but another check $wo ⇒ no 'now mergeable'" || no "(E10) $wo reported now mergeable"
  fi
done

# (E11, review iteration 1 — fail-open on incomplete evidence) a run view with no
# headSha is no evidence the run is for the recorded sha ⇒ no report.
closeout_fixture 414; spy_reset; we_open
we_park check_pending --check claude-review --run-id 555 --attempt 1 --sha "$ESHA"
printf 'OPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"; jq -cn '{attempt:1,status:"completed",conclusion:"success"}' > "$GH_STUB_DIR/run-seq"
we_watch >/dev/null
[ "$(we_n 'merge-watch: now mergeable:')" = "0" ] && [ "$(spy_count automate_escalation_recheck "$SPYLOG.webhook")" = "0" ] && ok "(E11) a run view without headSha ⇒ no 'now mergeable'" || no "(E11) headSha-less run reported"

# (E12, review iteration 2 — permanent latch on an absent/stale line) the brief's AC9
# flow end to end: park (check_red line) arms the watcher → PICK's `running` drops the
# line → the re-park writes a FRESH check_pending line and its launch prints `already
# running` ⇒ the KEPT watcher still reports exactly once (the latch is keyed on the
# line's content, never permanent). we_pr <n> — `pr view` calls so far.
we_pr() { grep -c '^pr view ' "$GH_STUB_DIR/argv.log" 2>/dev/null || true; }
we_until_polls() { local n0 i=0; n0="$(we_pr)"; while [ "$(we_pr)" -lt $((n0 + $1)) ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i+1)); done; }
# repark_flow <watcher> <fixture_n> <tag> → RP_ALREADY (second launch line ok), RP_N (now-mergeable lines), RP_R (recheck notifies)
repark_flow() {
  local w="$1" i pid lg2="$TOP/rp2-$3.log"
  closeout_fixture "$2"; spy_reset; we_open; : > "$GH_STUB_DIR/argv.log"; rm -f "$GH_STUB_DIR/state-seq" "$GH_STUB_DIR/run-seq"
  we_park check_red --check ci --run-id 555 --attempt 1 --sha "$ESHA"
  rj 1 completed success > "$GH_STUB_DIR/run-seq"
  ( cd "$P" && LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_MERGE_WATCH_MAX_SECONDS=120 nohup bash "$w" "$RF_REL" "$REQ" "$PRURL" </dev/null >"$TOP/rp1-$3.log" 2>&1 & )
  i=0; while [ ! -s "$P/$MARK" ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i+1)); done
  pid="$(awk -F'\t' '$1=="pid"{print $2}' "$P/$MARK" 2>/dev/null)"
  we_until_polls 2
  (cd "$P" && bash "$H" current-set "$RF_REL" --item "$REQ" --status running >/dev/null)   # PICK drops the line
  we_until_polls 2
  we_park check_pending --check claude-review --run-id 555 --attempt 1 --sha "$ESHA"
  ( cd "$P" && LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_MERGE_WATCH_MAX_SECONDS=120 nohup bash "$w" "$RF_REL" "$REQ" "$PRURL" </dev/null >"$lg2" 2>&1 & )
  i=0; while ! grep -qE 'already running|started|replaced' "$lg2" 2>/dev/null && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i+1)); done
  RP_ALREADY=0; [ -n "$pid" ] && [ "$(cat "$lg2")" = "merge-watch: already running pid=$pid" ] && RP_ALREADY=1
  i=0; while [ "$(we_n 'merge-watch: now mergeable:')" = 0 ] && [ "$i" -lt 6 ]; do we_until_polls 1; i=$((i+1)); done
  we_until_polls 3   # further polls after any report must stay silent
  RP_N="$(we_n "merge-watch: now mergeable: claude-review green on $ESHA")"
  RP_R="$(spy_count automate_escalation_recheck "$SPYLOG.webhook")"
  jq '.[0].state = "MERGED"' "$GH_STUB_DIR/prs.json" > "$GH_STUB_DIR/p.tmp" && mv "$GH_STUB_DIR/p.tmp" "$GH_STUB_DIR/prs.json"
  i=0; while [ -e "$P/$MARK" ] && [ "$i" -lt 400 ]; do sleep 0.1; i=$((i+1)); done
  [ -n "$pid" ] && kill "$pid" 2>/dev/null
  return 0
}
repark_flow "$WATCH" 415 fixed
[ "$RP_ALREADY" = 1 ] && ok "(E12) AC9: the re-park's launch prints 'already running pid=<kept watcher>'" || no "(E12) second launch: $(cat "$TOP/rp2-fixed.log")"
[ "$RP_N" = 1 ] && [ "$RP_R" = 1 ] && ok "(E12) AC10 after a re-park: the kept watcher reads the fresh check_pending line ⇒ exactly one now-mergeable + one recheck notify" || no "(E12) kept watcher: now-mergeable=$RP_N notifies=$RP_R"
# mutation control: delete EXACTLY the content-change reset ⇒ the latch is permanent again.
MUT12="$TOP/mut12"; mkdir -p "$MUT12"; cp -R "$SPYD"/* "$MUT12/"
grep -vxF '       [ "$esc_now" = "$esc_seen" ] || { esc_seen="$esc_now"; recheck_done=0; }' "$WATCH" > "$MUT12/automate-merge-watch.sh"
if [ -s "$MUT12/automate-merge-watch.sh" ] && ! cmp -s "$WATCH" "$MUT12/automate-merge-watch.sh" && bash -n "$MUT12/automate-merge-watch.sh" \
   && [ "$(( $(wc -l < "$WATCH") - $(wc -l < "$MUT12/automate-merge-watch.sh") ))" = "1" ]; then
  repark_flow "$MUT12/automate-merge-watch.sh" 416 mut
  [ "$RP_N" = 0 ] && ok "(E12) mutant (permanent latch restored) misses the re-park's fresh line — the reset is load-bearing" || no "(E12) mutant did not discriminate: now-mergeable=$RP_N"
else no "(E12) permanent-latch mutant invalid (empty / identical / bash -n / not exactly 1 line)"; fi

# (E13) the content-keyed latch never re-reports one line: a restarted watcher over the
# SAME check_pending line finds its now-mergeable report in ## Progress and stays silent.
closeout_fixture 417; spy_reset; we_open; rm -f "$GH_STUB_DIR/run-seq"
we_park check_pending --check claude-review --run-id 555 --attempt 1 --sha "$ESHA"
printf 'OPEN\nOPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"; rj 1 completed success > "$GH_STUB_DIR/run-seq"
we_watch >/dev/null
spy_reset; printf 'OPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"
we_watch >/dev/null
[ "$(we_n "merge-watch: now mergeable: claude-review green on $ESHA")" = "1" ] && [ "$(spy_count automate_escalation_recheck "$SPYLOG.webhook")" = "0" ] && ok "(E13) one line, two watchers (restart) ⇒ still exactly one now-mergeable report" || no "(E13) restart re-reported: $(we_n 'now mergeable')"

# (E14, review iteration 3 — restart latch keyed on text that does not identify the
# event) check_red_unrelated park (ci, run 777, attempt 1) → attempt 2 fails ⇒ one
# still-failing line → re-park (running → escalated) recording attempt 2 → attempt 3
# fails ⇒ a SECOND still-failing line. The restart latch is the gitignored
# `<run_id>.merge-watch-reported` sidecar (item + PR + line content), never a search
# of the whole run file. e14_flow <watcher> <fixture_n> → E14_A (lines after the
# first watcher), E14_B (after the re-parked one), E14_R (its recheck notifies).
E14_SC=".supervisor/automate/$RUN_ID.merge-watch-reported"
E14_FAIL='merge-watch: still failing: ci failure — rerun: gh run rerun 777 --failed'
e14_run() { (cd "$P" && LOOMWRIGHT_MERGE_WATCH_INTERVAL=0 LOOMWRIGHT_MERGE_WATCH_MAX_SECONDS=60 bash "$1" "$RF_REL" "$REQ" "$PRURL" </dev/null >/dev/null 2>&1); }
e14_flow() {
  closeout_fixture "$2"; spy_reset; we_open; rm -f "$GH_STUB_DIR/run-seq"
  we_park check_red_unrelated --check ci --run-id 777 --attempt 1 --sha "$ESHA"
  printf 'OPEN\nOPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"; rj 2 completed failure > "$GH_STUB_DIR/run-seq"
  e14_run "$1"; E14_A="$(we_n "$E14_FAIL")"
  (cd "$P" && bash "$H" current-set "$RF_REL" --item "$REQ" --status running >/dev/null)
  we_park check_red_unrelated --check ci --run-id 777 --attempt 2 --sha "$ESHA"
  spy_reset; printf 'OPEN\nOPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"; rj 3 completed failure > "$GH_STUB_DIR/run-seq"
  e14_run "$1"; E14_B="$(we_n "$E14_FAIL")"; E14_R="$(spy_count automate_escalation_recheck "$SPYLOG.webhook")"
  return 0
}
e14_flow "$WATCH" 418
[ "$E14_A" = 1 ] && [ "$E14_B" = 2 ] && [ "$E14_R" = 1 ] && [ "$(we_n "$E14_FAIL (attempt 3)")" = 1 ] && ok "(E14) AC11 after a re-park: attempt 3 red ⇒ a second still-failing line naming its attempt + one recheck notify" || no "(E14) lines=$E14_A/$E14_B notifies=$E14_R: $(grep 'still failing' "$P/$RF_REL" | tr '\n' '|')"
git -C "$P" check-ignore -q "$E14_SC" && ok "(E14) the reported-line sidecar is gitignored (not *.md ⇒ never in a trail)" || no "(E14) sidecar not gitignored"
spy_reset; printf 'OPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"
e14_run "$WATCH"
[ "$(we_n "$E14_FAIL")" = 2 ] && [ "$(spy_count automate_escalation_recheck "$SPYLOG.webhook")" = 0 ] && ok "(E14) the same line across a restart ⇒ no repeat (sidecar)" || no "(E14) restart re-reported: $(we_n "$E14_FAIL")"
printf 'other-item\t%s\t%s\n' "$PRURL" "$(cut -f3- "$P/$E14_SC")" > "$P/$E14_SC"
spy_reset; printf 'OPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"
e14_run "$WATCH"
[ "$(we_n "$E14_FAIL")" = 3 ] && [ "$(spy_count automate_escalation_recheck "$SPYLOG.webhook")" = 1 ] && ok "(E14) another item's sidecar entry never silences this item's line" || no "(E14) foreign sidecar suppressed: $(we_n "$E14_FAIL")"
# mutation control: replace EXACTLY the sidecar comparison with the old whole-run-file search.
MUT14="$TOP/mut14"; mkdir -p "$MUT14"; cp -R "$SPYD"/* "$MUT14/"
cat > "$TOP/mut14.line" <<'ML'
  awk -v b="merge-watch: still failing: $chk " -v r="gh run rerun ${rid:-<run_id>} --failed" 'index($0, b) && index($0, r) { f = 1 } END { exit !f }' "$rf_abs" 2>/dev/null && return 0
ML
E14_T='  [ "$(cat "$REPORTED" 2>/dev/null)" = "$key" ] && return 0'
T="$E14_T" awk 'NR == FNR { r = $0; next } $0 == ENVIRON["T"] { print r; next } { print }' "$TOP/mut14.line" "$WATCH" > "$MUT14/automate-merge-watch.sh"
if [ -s "$MUT14/automate-merge-watch.sh" ] && ! cmp -s "$WATCH" "$MUT14/automate-merge-watch.sh" && bash -n "$MUT14/automate-merge-watch.sh" \
   && [ "$(grep -cxF "$E14_T" "$WATCH")" = 1 ] && [ "$(grep -cxF "$E14_T" "$MUT14/automate-merge-watch.sh")" = 0 ] \
   && [ "$(wc -l < "$WATCH")" = "$(wc -l < "$MUT14/automate-merge-watch.sh")" ]; then
  e14_flow "$MUT14/automate-merge-watch.sh" 419
  [ "$E14_A" = 1 ] && [ "$E14_B" = 1 ] && ok "(E14) mutant (whole-run-file search restored) swallows attempt 3's report — the line-keyed sidecar is load-bearing" || no "(E14) mutant did not discriminate: lines=$E14_A/$E14_B"
else no "(E14) whole-file-search mutant invalid (empty / identical / bash -n / not a 1-for-1 line swap)"; fi

# (E15) the merge read never depends on the rollup. (a) An armed check_pending line whose
# every statusCheckRollup read fails (WE_GH's rollup-fail): the state polls still read
# OPEN, OPEN, MERGED and the watcher closes the item out. A watcher whose poll names the
# rollup fails every poll and never sees the merge (capped at 10 s here).
closeout_fixture 431; spy_reset; we_open; : > "$GH_STUB_DIR/argv.log"
we_park check_pending --check claude-review --run-id 555 --attempt 1 --sha "$ESHA"
printf 'OPEN\nOPEN\nMERGED\n' > "$GH_STUB_DIR/state-seq"; rj 1 in_progress "" > "$GH_STUB_DIR/run-seq"
: > "$GH_STUB_DIR/rollup-fail"
(cd "$P" && LOOMWRIGHT_MERGE_WATCH_INTERVAL=0 LOOMWRIGHT_MERGE_WATCH_MAX_SECONDS=10 bash "$WATCH" "$RF_REL" "$REQ" "$PRURL" </dev/null >/dev/null 2>&1)
rm -f "$GH_STUB_DIR/rollup-fail"
[ "$(spy_count '^closeout ' "$SPYLOG")" = "1" ] && grep -qxF -- "- [x] $REQ" "$P/$RF_REL" && [ "$(grep -c 'statusCheckRollup' "$GH_STUB_DIR/argv.log")" -ge 1 ] \
  && ok "(E15) a failing statusCheckRollup read never hides the merge: MERGED is read and the item is closed out (rollup read attempted and failed)" \
  || no "(E15) merge hidden by the rollup read: closeouts=$(spy_count '^closeout ' "$SPYLOG") argv=$(tr '\n' '|' < "$GH_STUB_DIR/argv.log")"
# (b) no armed re-check — the plain awaiting_merge park, and a check_red line (never
# re-checked) ⇒ no call names statusCheckRollup; the state polls alone drive the merge.
for wv in none check_red; do
  if [ "$wv" = none ]; then closeout_fixture 432; else closeout_fixture 433; fi
  spy_reset; we_open; : > "$GH_STUB_DIR/argv.log"
  [ "$wv" = none ] || we_park check_red --check ci --run-id 555 --attempt 1 --sha "$ESHA"
  printf 'OPEN\nOPEN\nMERGED\n' > "$GH_STUB_DIR/state-seq"
  we_watch >/dev/null
  [ "$(grep -c -- '--json state,headRefOid$' "$GH_STUB_DIR/argv.log")" = "3" ] && ! grep -q 'statusCheckRollup' "$GH_STUB_DIR/argv.log" && [ "$(spy_count '^closeout ' "$SPYLOG")" = "1" ] \
    && ok "(E15) [$wv] no armed re-check line ⇒ no poll requests statusCheckRollup (3 state polls, then closeout)" \
    || no "(E15) [$wv] argv: $(tr '\n' '|' < "$GH_STUB_DIR/argv.log") closeouts=$(spy_count '^closeout ' "$SPYLOG")"
done
export LOOMWRIGHT_GH_BIN="$WE_STUB"   # the WE section's wrapper ends here

echo "== K. SKILL wiring (Part B) =="
grep -qF 'automate-merge-watch.sh' "$SKILL" && ok "SKILL names automate-merge-watch.sh" || no "SKILL lacks the watcher"
step1="$(grep -m1 -E '^1\. \*\*RECONCILE' "$SKILL")"
a="${step1%%closeout*}"; b="${step1%%PICK*}"
if [ -n "$step1" ] && [ "$a" != "$step1" ] && grep -qF -- '--session-id' <<<"$step1" && [ "${#a}" -lt "${#b}" ]; then ok "AC14: §6 step 1 runs closeout --session-id before PICK"; else no "AC14: §6 step 1 closeout wiring"; fi
hits="$(grep -nE 're-checks the PR each tick|resumes once|resume[sd]? on merge' "$SKILL" "$CMD_ALL" "$HERE/../docs/RESULT_SCHEMAS.md" "$HERE"/../docs/result-schemas/*.md "$HERE"/../docs/result-schemas/automate-run/*.md || true)"
[ -z "$hits" ] && ok "AC14: decision-9 grep has no per-tick/auto-resume claim" || no "decision-9 hits: $hits"
grep -qF '/loop` re-invokes `/automate` each tick' "$SKILL" && ok "§12's accurate /loop tick sentence kept" || no "§12 /loop sentence changed"
grep -qF 'closeout' "$HERE/../commands/automate.md" && grep -qF 'trail-pr' "$HERE/../commands/automate.md" && ok "commands/automate.md mirrors the surface" || no "commands/automate.md surface missing"

# (HMW) the head-moved notice (run automate-2026-12-17-202218, lane L2, PR #1233): an escalated check_pending park at
# the checkout's HEAD L whose PR head moved on the forge to $ESHA (the owner's "Update branch"); GitHub's compare
# L...$ESHA reads ahead / behind_by 0 ⇒ ONE `head moved:` line + ONE automate_head_moved notify, latched (a restarted
# watcher stays silent); the watcher never re-drains, pushes or merges. Before the notice nothing was said at all.
export LOOMWRIGHT_GH_BIN="$WE_GH"   # the WE wrapper again: it answers the compare from compare.json
closeout_fixture 410; spy_reset; we_open; rm -f "$GH_STUB_DIR/compare.json"
HMW_L="$(git -C "$P" rev-parse HEAD)"
we_park check_pending --check ci --sha "$HMW_L"
printf '{"status":"ahead","behind_by":0}\n' > "$GH_STUB_DIR/compare.json"
printf 'OPEN\nOPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"
we_watch >/dev/null
[ "$(we_n "merge-watch: head moved: $PRURL parked escalated check_pending at $HMW_L; its head is now $ESHA (moved on the forge)")" = "1" ] && [ "$(spy_count automate_head_moved "$SPYLOG.webhook")" = "1" ] \
  && ok "(HMW1) a forge-side head move past an escalated check_pending park ⇒ one head moved line + one automate_head_moved notify" \
  || no "(HMW1) lines: $(grep 'head moved' "$P/$RF_REL" | tr '\n' '|') webhook: $(tr '\n' '|' < "$SPYLOG.webhook" 2>/dev/null)"
[ "$(grep -c "^api repos/.*/compare/$HMW_L...$ESHA" "$GH_STUB_DIR/argv.log")" = "1" ] && ! grep -q '^pr merge\|^run rerun' "$GH_STUB_DIR/argv.log" \
  && ok "(HMW1) the compare read once for the new head; no merge, no rerun" || no "(HMW1) argv: $(tr '\n' '|' < "$GH_STUB_DIR/argv.log")"
printf 'OPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"
we_watch >/dev/null
[ "$(grep -c 'head moved:' "$P/$RF_REL")" = "1" ] && [ "$(spy_count automate_head_moved "$SPYLOG.webhook")" = "1" ] \
  && ok "(HMW2) a restarted watcher does not report the same head again" || no "(HMW2) lines=$(grep -c 'head moved:' "$P/$RF_REL")"
closeout_fixture 411; spy_reset; we_open; rm -f "$GH_STUB_DIR/argv.log"
we_park check_pending --check ci --sha "$(git -C "$P" rev-parse HEAD)"
printf '{"status":"diverged","behind_by":1}\n' > "$GH_STUB_DIR/compare.json"
printf 'OPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"
we_watch >/dev/null
[ "$(we_n 'head moved:')" = "0" ] && [ "$(spy_count automate_head_moved "$SPYLOG.webhook")" = "0" ] && ok "(HMW3) a diverged head (a rewrite, a local commit) ⇒ no notice" || no "(HMW3) $(grep 'head moved' "$P/$RF_REL")"
closeout_fixture 412; spy_reset; we_open; rm -f "$GH_STUB_DIR/argv.log"
we_park other --sha "$(git -C "$P" rev-parse HEAD)"
printf '{"status":"ahead","behind_by":0}\n' > "$GH_STUB_DIR/compare.json"
printf 'OPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"
we_watch >/dev/null
[ "$(we_n 'head moved:')" = "0" ] && ! grep -q '/compare/' "$GH_STUB_DIR/argv.log" 2>/dev/null && ok "(HMW4) an escalated other park ⇒ no notice, no compare read (the owner's)" || no "(HMW4) $(grep 'head moved' "$P/$RF_REL")"
# (HMW5) one failed compare read (a 502) latches nothing: the next poll reads it again and reports the move once
closeout_fixture 413; spy_reset; we_open; rm -f "$GH_STUB_DIR/argv.log"
we_park check_pending --check ci --sha "$(git -C "$P" rev-parse HEAD)"
printf '{"status":"ahead","behind_by":0}\n' > "$GH_STUB_DIR/compare.json"; : > "$GH_STUB_DIR/compare-fail-once"
printf 'OPEN\nOPEN\nOPEN\nOPEN\nCLOSED\n' > "$GH_STUB_DIR/state-seq"
we_watch >/dev/null
[ "$(we_n 'head moved:')" = "1" ] && [ "$(grep -c '/compare/' "$GH_STUB_DIR/argv.log")" = "2" ] && [ "$(spy_count automate_head_moved "$SPYLOG.webhook")" = "1" ] \
  && ok "(HMW5) a failed compare read is retried on the next poll (2 reads), then one head moved line + one notify" \
  || no "(HMW5) lines=$(we_n 'head moved:') compare reads=$(grep -c '/compare/' "$GH_STUB_DIR/argv.log")"
rm -f "$GH_STUB_DIR/compare.json" "$GH_STUB_DIR/compare-fail-once"
export LOOMWRIGHT_GH_BIN="$WE_STUB"
