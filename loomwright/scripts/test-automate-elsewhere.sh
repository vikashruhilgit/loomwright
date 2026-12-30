#!/usr/bin/env bash
# test-automate-elsewhere.sh — a run never builds an item another run of the checkout already finished, and never
# builds one another run is building right now (automate-helpers.d/elsewhere.sh, the driver's `elsewhere` step,
# plan-waves, lane-create, fleet-closeout). Run A finishes its item through the REAL closeout; run B is driven by the
# REAL automate-next-step.sh. gh, the config check and the budget are stand-ins; no network, no model call.
#   T1  finished in A ⇒ B checks it off naming A and its PR, and picks the next item
#   T2  it was B's last item ⇒ B ends `done`
#   T3  being built in A ⇒ B takes the next item; only held items left ⇒ parks claimed_elsewhere, lock released
#   T4  after that park: A closed out ⇒ B skips it; A retired ⇒ B picks it (each through --resume)
#   T5  the text changed after the finish ⇒ built as before, and the run file says so
#   T6  no proof ⇒ never checked off: a hand-checked row, a bare stamp, another item with the same file name, a skipped row
#   T7  an unreadable run file ⇒ built as before, and said once
#   T8  an item that needs a held one is held too; two runs that both claim an item never wait for each other
#   T9  --parallel: plan-waves, --fill and lane-create leave finished and claimed items out; dependents of a finished
#       one start; this run's own lanes are never "another run"; the coordinator stop names the next step
#   T10 a --parallel run whose items were all finished elsewhere is ended by fleet-closeout
#   T11 a finish recorded in a parallel run's file (fleet-closeout writes it: test-automate-lanes.d/04), and an item stamped by backlog-stamp, are proof
#   T12 the version leaves stamps out and nothing else
#   T13 inside a lane the driver never asks
#   T14 an unmerged PR is never a finish: a stamp (done_with_escalation, or an owner's done) while another run still holds
#       the item ⇒ held, its dependents too; a done_with_escalation stamp nobody holds ⇒ built as before, and said
# shellcheck source=hermetic-test-env.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -P)"
S="${ELSEWHERE_SCRIPTS:-$HERE}"   # another scripts directory: how the suite is shown to fail without the fix
H="$S/automate-helpers.sh"
pass=0; fail=0
ok() { pass=$((pass + 1)); echo "  PASS: $1"; }
no() { fail=$((fail + 1)); echo "  FAIL: $1"; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 — got '$2', want '$3'"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) no "$1 — no '$3' in: $(printf '%s' "$2" | tr '\n' '|' | cut -c1-600)" ;; esac; }
hasnt() { case "$2" in *"$3"*) no "$1 — found '$3'" ;; *) ok "$1" ;; esac; }

W="$(mktemp -d)"; W="$(cd "$W" && pwd -P)"
trap 'chmod -R u+rw "$W" 2>/dev/null; rm -rf "$W"' EXIT
export HOME="$W/home" LOOMWRIGHT_PROC_REGISTRY_DIR="$W/procs" LOOMWRIGHT_CLAIM_OWNERS=none
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t.invalid
sw="$(bash "$HERE/usage-budget.sh" seams 2>/dev/null | sed -n 's/^env_switch=//p')"; [ -z "$sw" ] || export "$sw=off"
mkdir -p "$HOME" "$W/bin"
cat > "$W/bin/gh" <<'G'
#!/usr/bin/env bash
case "$*" in
  "auth status"*) exit 0 ;;
  "pr view"*)
    [ ! -f "$EW_GH_OPEN" ] || { case "$*" in *" -q "*|*--jq*) echo OPEN ;; *) echo '{"number":7,"state":"OPEN","mergedAt":null,"headRefName":"feature/x","headRefOid":"0000000000000000000000000000000000000000","url":"https://github.com/acme/widgets/pull/7"}' ;; esac; exit 0; }
    case "$*" in *" -q "*|*--jq*) echo MERGED ;; *) echo '{"number":7,"state":"MERGED","mergedAt":"2026-12-30T00:00:00Z","headRefName":"feature/x","headRefOid":"0000000000000000000000000000000000000000","url":"https://github.com/acme/widgets/pull/7"}' ;; esac ;;
  "pr list"*) echo '[]' ;;
  *) exit 1 ;;
esac
G
cat > "$W/bin/cfg" <<'C'
#!/usr/bin/env bash
echo '{"schema_version":1,"status":"match","legs":{"cli":{"floor":null,"actual":null,"status":"ok"},"hooks_loaded":{"status":"ok"}},"items":[],"advisory":[],"repo_requested":[],"approved_file":"present","message":null}'
C
chmod +x "$W/bin/gh" "$W/bin/cfg"
export NEXT_STEP_CONFIG_CHECK_CMD="$W/bin/cfg" PATH="$W/bin:$PATH" EW_GH_OPEN="$W/pr-open"
git init -q --bare "$W/o.git"; git -C "$W/o.git" symbolic-ref HEAD refs/heads/main
git clone -q "$W/o.git" "$W/seed" 2>/dev/null
( cd "$W/seed" && { git checkout -q -b main 2>/dev/null; :; } && printf '.supervisor/\n' > .gitignore && git add . && git commit -qm init && git push -q origin main )

D=.supervisor/requirements/f; X=$D/01-x.md; Y=$D/02-y.md; A=.supervisor/automate; PR=https://github.com/acme/widgets/pull/7
NULL='- item: null | status: null | pr: null | branch: null'
AT_X="- item: $X | status: awaiting_merge | pr: $PR | branch: feature/x"
req() { # <path> <word> <depends on> <touches>
  mkdir -p "$(dirname "$1")"; printf '# %s\n\n## Status: pending\n\nbuild %s\n\n## Depends on\n%s\n\n## Touches\n%s\n' "$2" "$2" "$3" "$4" > "$1"; }
rf() { # <run id> <status> <current item line> <extra run config> <queue rows…>
  local id="$1" st="$2" cur="$3" x="$4"; shift 4
  { printf '# Automate Run: %s\n## Status: %s\n## Source\n- backlog f\n## Run Config\n- mode: safe | limit: 5 | trust_unprotected: false\n%s## Queue\n' "$id" "$st" "$x"
    printf -- '- [ ] %s\n' "$@"; printf '## Current\n%s\n- pause_reason: null\n## Progress\n- t0 started\n' "$cur"; } > "$A/$id.md"; }
n=0
fresh() { # a new checkout with requirements x and y
  n=$((n + 1)); rm -f "$EW_GH_OPEN"; git clone -q "$W/o.git" "$W/c$n"; cd "$W/c$n" || exit 1
  git remote set-url origin "$W/o.git"; git remote set-head origin main >/dev/null
  mkdir -p "$A" .supervisor/jobs/done .supervisor/logs
  req "$X" x none a.txt; req "$Y" y none b.txt
  printf '# Brief\n## Environment\n- **Source requirement:** %s\n' "$X" > .supervisor/jobs/done/b.md; }
finish_a() { rf run-a paused "$AT_X" "" "$X"; bash "$H" closeout "$A/run-a.md" "$X" "$PR" --no-trail >/dev/null 2>&1; }
pick() { # <run id> — one PICK, stopped before anything is built
  OUT="$(NEXT_STEP_UNTIL=picked bash "$S/automate-next-step.sh" "$A/$1.md" --start pick --non-interactive --inline-phases --session-id "s$n" 2>&1)"; }
resume() { OUT="$(NEXT_STEP_UNTIL=picked bash "$S/automate-next-step.sh" --resume "$A" --run "$1" --non-interactive --inline-phases --session-id "r$n" 2>&1)"; }
cur() { sed -n 's/^- item: \([^ ]*\) .*/\1/p' "$A/$1.md"; }
rows() { grep '^- \[' "$A/$1.md"; }
why() { sed -n 's/^- pause_reason: //p' "$A/$1.md"; }
st() { sed -n 's/^## Status: //p' "$A/$1.md"; }
prog() { sed -n '/^## Progress/,$p' "$A/$1.md"; }
lock() { bash "$S/run-lock.sh" status 2>/dev/null | head -n 1; }

echo "== T1 finished in another run"
fresh; finish_a; rf run-b running "$NULL" "" "$X" "$Y"; pick run-b
is "T1 B checks the finished item off, naming the run and its PR" "$(rows run-b)" "- [x] $X  # skipped: done in run-a, PR 7
- [ ] $Y"
is "T1 B picks the next item" "$(cur run-b)" "$Y"
has "T1 one Progress line names the run and the PR" "$(prog run-b)" "elsewhere: skipped $X — done in run-a, PR 7"
hasnt "T1 the finished item was never picked" "$(prog run-b)" "picked $X"
is "T1 no branch was cut" "$(git branch --format='%(refname:short)')" main
hasnt "T1 no PR url of the other run lands in B's run file" "$(cat "$A/run-b.md")" "$PR"
is "T1 a second close-out leaves run A's file as it is" "$(b="$(cksum < "$A/run-a.md")"; bash "$H" closeout "$A/run-a.md" "$X" "$PR" --no-trail >/dev/null 2>&1; [ "$b" = "$(cksum < "$A/run-a.md")" ] && echo same)" same

echo "== T2 it was the last item"
fresh; finish_a; rf run-b running "$NULL" "" "$X"
bash "$S/automate-next-step.sh" "$A/run-b.md" --start pick --non-interactive --inline-phases --session-id s2 >/dev/null 2>&1
is "T2 the run ends done" "$(st run-b)" done
is "T2 with no pause reason" "$(why run-b)" null
has "T2 the item is checked off with the reason" "$(rows run-b)" "# skipped: done in run-a, PR 7"
is "T2 the run lock is free" "$(lock)" UNLOCKED

echo "== T3 being built in another run"
fresh; rf run-a paused "$AT_X" "" "$X"; touch "$EW_GH_OPEN"; rf run-b running "$NULL" "" "$X" "$Y"; pick run-b
is "T3 B takes its next item" "$(cur run-b)" "$Y"
has "T3 the held item stays unchecked" "$(rows run-b)" "- [ ] $X"
has "T3 the line names the run and the PR" "$(prog run-b)" "elsewhere: $X held — being built in run-a, PR 7"
rf run-c running "$NULL" "" "$X"; bash "$S/run-lock.sh" release --owner automate:run-b >/dev/null 2>&1; pick run-c
is "T3 only a held item left: the run parks" "$(st run-c) $(why run-c)" "paused claimed_elsewhere"
has "T3 the park names the run that has it" "$(prog run-c)" "parked claimed_elsewhere — every item left is held: $X (being built in run-a, PR 7)"
has "T3 the instruction is a park" "$OUT" '"do":"park"'
is "T3 nothing is picked" "$(grep '^- item' "$A/run-c.md")" "$NULL"
is "T3 the run lock is released" "$(lock)" UNLOCKED

echo "== T4 the way back"
bash "$H" closeout "$A/run-a.md" "$X" "$PR" --no-trail >/dev/null 2>&1   # refused: the PR is open
rm -f "$EW_GH_OPEN"; resume run-c
has "T4 the PR merged: --resume closes run A out and skips the item" "$(rows run-c)" "- [x] $X  # skipped: done in run-a, PR 7"
fresh; rf run-a running "- item: $X | status: running | pr: null | branch: null" "" "$X"; rf run-c running "$NULL" "" "$X"; pick run-c
is "T4 held while run A builds it (no PR yet)" "$(why run-c)" claimed_elsewhere
sed 's/^## Status: .*/## Status: done/' "$A/run-a.md" > "$W/ra" && cp "$W/ra" "$A/run-a.md"; resume run-c
is "T4 run A retired: --resume picks the item" "$(cur run-c)" "$X"

echo "== T5 the text changed after it was finished"
fresh; finish_a; printf '\nand one more thing\n' >> "$X"; rf run-b running "$NULL" "" "$X" "$Y"; pick run-b
is "T5 it is built as before" "$(cur run-b)" "$X"
has "T5 and the run file says so" "$(prog run-b)" "elsewhere: $X not skipped — its text changed after it was finished in run-a (PR 7); it is built as usual"

echo "== T6 no proof"
fresh; rf run-a done "$NULL" "" "$X"; sed "s|^- \[ \] $X|- [x] $X|" "$A/run-a.md" > "$W/ra" && cp "$W/ra" "$A/run-a.md"
rf run-b running "$NULL" "" "$X"; pick run-b
is "T6 a row checked off by hand is not proof" "$(cur run-b)" "$X"
has "T6 and is said" "$(prog run-b)" "run-a checked it off, but no record says which text was finished"
fresh; printf '\n<!-- loomwright:requirement-closeout -->\n## Status: done\n- **PR:** %s\n' "$PR" >> "$X"; rf run-b running "$NULL" "" "$X"; pick run-b
is "T6 a stamp with no version is not proof" "$(cur run-b)" "$X"
fresh; finish_a; req .supervisor/requirements/g/01-x.md x none a.txt; rf run-b running "$NULL" "" .supervisor/requirements/g/01-x.md; pick run-b
is "T6 another item with the same file name and text is another item" "$(cur run-b)" .supervisor/requirements/g/01-x.md
hasnt "T6 and needs no line" "$(prog run-b)" elsewhere:
fresh; rf run-a done "$NULL" "" "$X"; bash "$H" queue-checkoff "$A/run-a.md" "$X" "not wanted" skipped; bash "$H" finish-record "$A/run-a.md" "$X" "$PR"
rf run-b running "$NULL" "" "$X"; pick run-b
is "T6 a row another run skipped is not a finish" "$(cur run-b)" "$X"

echo "== T7 an unreadable run file"
if [ "$(id -u)" = 0 ]; then ok "T7 skipped: root reads every file"; else
  fresh; rf run-a paused "$AT_X" "" "$X"; chmod 000 "$A/run-a.md"; rf run-b running "$NULL" "" "$X"
  o="$(bash "$H" queue-elsewhere "$A/run-b.md" --apply)"; bash "$H" queue-elsewhere "$A/run-b.md" --apply >/dev/null
  has "T7 the item is built as before" "$o" "next	$X"
  is "T7 and said once" "$(prog run-b | grep -c "elsewhere: $X not skipped — the run file of run-a cannot be read")" 1
  chmod 644 "$A/run-a.md"
fi

echo "== T8 dependents and mutual claims"
fresh; req "$Y" y 01 b.txt; req "$D/03-z.md" z 02 c.txt; req "$D/04-w.md" w none d.txt
rf run-a paused "$AT_X" "" "$X"; rf run-b running "$NULL" "" "$X" "$Y" "$D/03-z.md" "$D/04-w.md"
o="$(bash "$H" queue-elsewhere "$A/run-b.md")"
is "T8 what needs a held item is held with it, however far" "$(cut -f1 <<<"$o" | tr '\n' ' ')" "building waits waits clear next "
is "T8 the free item goes first" "$(tail -n 1 <<<"$o")" "next	$D/04-w.md"
fresh; R="- item: $X | status: running | pr: null | branch: null"; rf run-a paused "$R" "" "$X"; rf run-b paused "$R" "" "$X"
is "T8 two runs claim it: the first run id goes on" "$(bash "$H" queue-elsewhere "$A/run-a.md" | head -n 1 | cut -f1)" clear
is "T8 and the other holds" "$(bash "$H" queue-elsewhere "$A/run-b.md" | head -n 1 | cut -f1)" building

echo "== T9 parallel"
P2=$'- parallel: 2\n- wave_mode: off\n'
fresh; finish_a; req "$Y" y 01 b.txt; req "$D/03-z.md" z none c.txt
rf run-k paused "- item: $D/03-z.md | status: running | pr: null | branch: null" "" "$D/03-z.md"
rf run-p running "$NULL" "$P2" "$X" "$Y" "$D/03-z.md"
o="$(bash "$H" plan-waves "$A/run-p.md" --max 2 2>/dev/null)"
is "T9 plan-waves plans only what is left to build" "$o" "wave 1: $Y
blocked $X: done in run-a, PR 7
blocked $D/03-z.md: being built in run-k"
o="$(bash "$H" plan-waves "$A/run-p.md" --max 2 --fill 2>/dev/null)"
is "T9 --fill starts only that" "$(grep '^start ' <<<"$o")" "start $Y"
has "T9 lane-create refuses the finished item" "$(bash "$S/automate-lanes.sh" lane-create "$A/run-p.md" "$X" 1 --parallel 2 2>&1)" "lane-create: refused — $X: done in run-a, PR 7; nothing created"
has "T9 lane-create refuses the claimed item" "$(bash "$S/automate-lanes.sh" lane-create "$A/run-p.md" "$D/03-z.md" 1 --parallel 1 2>&1)" "being built in run-k; nothing created"
o="$(bash "$H" queue-elsewhere "$A/run-p.md" --apply)"
has "T9 the finished row is checked off" "$(rows run-p)" "- [x] $X  # skipped: done in run-a, PR 7"
has "T9 its dependent still starts" "$(bash "$H" plan-waves "$A/run-p.md" --max 2 2>/dev/null)" "wave 1: $Y"
printf '# lanes\nL1\t/x\t%s\trun-p-L1\t-\t-\t-\trunning\t-\t-\n' "$Y" > "$A/run-p.lanes"; rf run-q running "$NULL" "$P2" "$Y"
is "T9 this run's own lane is not another run" "$(bash "$H" queue-elsewhere "$A/run-p.md" | head -n 1 | cut -f1)" lane
has "T9 another run sees that lane" "$(bash "$H" queue-elsewhere "$A/run-q.md")" "building	$Y	run-p"
o="$(bash "$S/automate-next-step.sh" --resume "$A" --run run-q --non-interactive --session-id q1 2>/dev/null)"
has "T9 only held items: the coordinator stop says park" "$o" '"next":"claimed_elsewhere"'
sed 's/	running	/	removed	/' "$A/run-p.lanes" > "$W/l" && cp "$W/l" "$A/run-p.lanes"
o="$(bash "$S/automate-next-step.sh" --resume "$A" --run run-q --non-interactive --session-id q2 2>/dev/null)"
has "T9 the lane abandoned: the coordinator stop plans it" "$o" '"next":"plan_wave"'

echo "== T10 a parallel run with nothing left"
fresh; finish_a; rf run-p running "$NULL" "$P2" "$X"
o="$(bash "$S/automate-next-step.sh" --resume "$A" --run run-p --non-interactive --session-id q3 2>/dev/null)"
has "T10 the coordinator stop names fleet-closeout" "$o" '"next":"fleet_closeout"'
o="$(bash "$S/automate-lanes.sh" fleet-closeout "$A/run-p.md" 2>&1)"
is "T10 fleet-closeout ends the run" "$(st run-p) $(rows run-p)" "done - [x] $X  # skipped: done in run-a, PR 7"
is "T10 and frees the lock" "$(lock)" UNLOCKED

echo "== T11 the other two records"
fresh; rf run-p done "$NULL" "$P2" "$X"; bash "$H" queue-checkoff "$A/run-p.md" "$X"
bash "$H" finish-record "$A/run-p.md" "$X" "$PR"; rf run-b running "$NULL" "" "$X" "$Y"; pick run-b
has "T11 a record in a parallel run's file is proof" "$(rows run-b)" "- [x] $X  # skipped: done in run-p, PR 7"
fresh; bash "$H" backlog-stamp f/01-x done --pr "$PR" --confirm >/dev/null 2>&1; rf run-b running "$NULL" "" "$X" "$Y"; pick run-b
has "T11 an item stamped done, in no run, is skipped as stamped" "$(rows run-b)" "- [x] $X  # skipped: stamped done, PR 7"

echo "== T12 the version"
fresh; v="$(bash "$H" requirement-version "$X")"; finish_a
is "T12 a close-out does not change it" "$(bash "$H" requirement-version "$X")" "$v"
printf 'x\n' >> "$X"; [ "$(bash "$H" requirement-version "$X")" != "$v" ] && ok "T12 text below the stamp does" || no "T12 text below the stamp is invisible"
fresh; printf '\n```\n## Status: done\n```\n' >> "$X"; [ "$(bash "$H" requirement-version "$X")" != "$v" ] && ok "T12 a stamp quoted in a fence is text" || no "T12 a fenced stamp was dropped"

echo "== T13 inside a lane"
fresh; finish_a; printf '{"schema_version":1,"lane":"L1","run_id":"run-b","parent_run_id":"run-a","parallel":1,"single_lane":true}\n' > .supervisor/lane.json
rf run-b running "$NULL" "" "$X"; pick run-b
hasnt "T13 the driver writes no elsewhere line in a lane" "$(prog run-b)" elsewhere:
is "T13 and picks its one item" "$(cur run-b)" "$X"

echo "== T14 a stamp over an unmerged PR"
for w in done_with_escalation done; do
  fresh; touch "$EW_GH_OPEN"; req "$Y" y 01 b.txt
  rf run-a paused "- item: $X | status: escalated | pr: $PR | branch: feature/x" "" "$X"
  if [ "$w" = done ]; then bash "$H" backlog-stamp f/01-x done --pr "$PR" --confirm >/dev/null 2>&1
  else bash "$H" backlog-stamp f/01-x "$w" --pr "$PR" --owed "the docs" --confirm >/dev/null 2>&1; fi
  has "T14 $w: the stamp landed with a version" "$(cat "$X")" "- **Requirement version:** "
  rf run-b running "$NULL" "" "$X" "$Y"; pick run-b
  has "T14 $w: the row stays unchecked" "$(rows run-b)" "- [ ] $X"
  has "T14 $w: the item is held, its PR is not merged" "$(prog run-b)" "elsewhere: $X held — being built in run-a, PR 7"
  is "T14 $w: its dependent does not start: the run parks" "$(why run-b) $(cur run-b)" "claimed_elsewhere null"
  rf run-p running "$NULL" "$P2" "$X" "$Y"
  o="$(bash "$H" plan-waves "$A/run-p.md" --max 2 2>/dev/null)"
  has "T14 $w: plan-waves leaves it out as being built" "$o" "blocked $X: being built in run-a, PR 7"
  hasnt "T14 $w: plan-waves starts no dependent" "$o" "wave 1:"
  has "T14 $w: lane-create refuses it as being built" "$(bash "$S/automate-lanes.sh" lane-create "$A/run-p.md" "$X" 1 --parallel 2 2>&1)" "being built in run-a, PR 7; nothing created"
done
fresh; touch "$EW_GH_OPEN"; bash "$H" backlog-stamp f/01-x done_with_escalation --pr "$PR" --owed "the docs" --confirm >/dev/null 2>&1
rf run-b running "$NULL" "" "$X" "$Y"; pick run-b
is "T14 a done_with_escalation stamp nobody holds is not proof: built as before" "$(cur run-b)" "$X"
has "T14 and the run file says so" "$(prog run-b)" "elsewhere: $X not skipped — it is stamped done_with_escalation, but no close-out recorded its PR as merged (PR 7)"

echo; echo "test-automate-elsewhere: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
