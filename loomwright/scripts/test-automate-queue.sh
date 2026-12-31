#!/usr/bin/env bash
# test-automate-queue.sh — self-tests for automate-queue.sh add (parallel-automate/26: the owner adds items to a
# live per-PR parallel run's Queue). Hermetic: every checkout, run file and requirement lives under one mktemp -d root;
# run-lock.sh and automate-auto-resume.sh are stubs that record their calls; lane-status --json is a fixture file;
# the planner (plan-waves), runfile-write and progress-append are the real helpers. No network, no claude.
#
# Groups:
#   (a) happy path: rows appended at the end of ## Queue in order, ONE queue-add: Progress line with the counts,
#       the dry fill's start / wait reason per item, --json shape, the lock taken as automate-queue-add (never
#       --force-unlock) and released, auto-resume fired with --trigger queue_added AFTER the release
#   (a') the dry fill's other wait reasons for an added item: depends (on another added item), full N (more free
#       items than free slots), alone_other (a running lane declared Touches unknown)
#   (b) the limit: items past --limit are added, and the line and JSON say how many and that they will not start
#   (c) run refusals: not_a_run_file, run_not_live (paused, and held), not_parallel, wave_run, owner command missing
#       (BLOCKED), run_busy (the lock stays held past --lock-wait) — each exit 3 with the run file byte-unchanged
#   (d) item refusals: item_missing, plan_doc (_BACKLOG-, ## Checklist), abandoned, already_done (stamp, another run's
#       check-off), not_ready (parked, proposed/), in_this_run, in_other_run, no_touches, no_depends_on, duplicate
#   (e) plan_breaks: an unknown dependency and a dependency cycle fail the dry fill; all or nothing — a good item
#       beside a refused one is not added
#   (f) the re-check under the lock: a Queue that changed between the checks and the lock is checked again
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
Q="$SCRIPT_DIR/automate-queue.sh"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
check() { if eval "$2"; then ok "$1"; else no "$1"; fi; }

if ! command -v jq >/dev/null 2>&1; then
  echo "test-automate-queue: jq absent — skipping"; echo "RESULT: 0 passed, 0 failed (jq absent, vacuous)"; exit 0
fi
[ -f "$Q" ] || { echo "  FAIL: $Q does not exist"; echo "RESULT: 0 passed, 1 failed"; exit 1; }

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT
BIN="$ROOT/bin"; mkdir -p "$BIN"
cat > "$BIN/runlock" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_REC/runlock.calls"
if [ "$1" = acquire ]; then
  [ -n "${STUB_LOCK_HOOK:-}" ] && bash -c "$STUB_LOCK_HOOK"
  [ "${STUB_LOCK_HELD:-0}" = 1 ] && { echo "run_lock_held owner=automate-lanes:x pid=1 age=5"; exit 1; }
fi
exit 0
EOF
cat > "$BIN/ar" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_REC/ar.calls"
printf 'after-release %s\n' "$(grep -c '^release' "$STUB_REC/runlock.calls" 2>/dev/null)" >> "$STUB_REC/ar.calls"
echo "auto-resume: queue_added — resumed the coordinator (stub)"
EOF
chmod +x "$BIN"/*
export LOOMWRIGHT_QUEUE_RUN_LOCK="$BIN/runlock" LOOMWRIGHT_QUEUE_AUTO_RESUME="$BIN/ar" \
  LOOMWRIGHT_QUEUE_NOW="2026-12-19T09:00:00Z" LOOMWRIGHT_QUEUE_LOCK_WAIT_S=0

R=.supervisor/requirements/x
# req <name> <depends|-> <touches|-> [<status>] — one requirement file (`-` leaves the section out)
req() {
  { printf '# %s\n\n## Status: %s\n' "$1" "${4:-pending}"
    [ "$2" = - ] || printf '\n## Depends on\n%s\n' "$2"
    [ "$3" = - ] || printf '\n## Touches\n%s\n' "$3"; } > "$P/$R/$1.md"
}
# fixture <name> [<status>] [<parallel>] [<wave line>] — a checkout with a running per-PR run file; sets P, RF, RUN, STUB_REC
fixture() {
  P="$ROOT/$1/p"; RUN="automate-2026-12-19-100000"; RF="$P/.supervisor/automate/$RUN.md"
  mkdir -p "$P/$R" "$P/.supervisor/automate" "$ROOT/$1/rec"; STUB_REC="$ROOT/$1/rec"; export STUB_REC
  ( cd "$P" && git init -q )
  req 01-a none src/a.txt done; req 02-b none src/a.txt; req 03-c none src/c.txt; req 04-d none src/a.txt
  req 05-e 03 src/e.txt
  cat > "$RF" <<EOF
# Automate Run: $RUN — test
## Status: ${2:-running}
## Source
- backlog x
## Run Config
- mode: safe | limit: 9 | trust_unprotected: false
- parallel: ${3:-3}
${4:-- wave_mode: off (source: profile)}
## Queue
- [x] $R/01-a.md
- [ ] $R/02-b.md

## Current
- item: null
- pause_reason: null
## Progress
- 2026-12-19T00:00:00Z started run
EOF
  printf '{"lanes":[{"lane":"L1","item":"%s/02-b.md","state":"running"}]}\n' "$R" > "$ROOT/$1/status.json"
  export LOOMWRIGHT_QUEUE_STATUS_JSON="$ROOT/$1/status.json"
}
rows() { awk '/^## Queue/{q=1;next} /^## /{q=0} q && /^- \[/' "$RF"; }
prog() { awk '/^## Progress/{p=1;next} /^## /{p=0} p' "$RF"; }
sum() { cksum < "$RF"; }
add() { ( cd "$P" && bash "$Q" add "$RF" "$@" ); }
own=(--by owner --owner-command "/automate add (owner)")

echo "(a) happy path"
fixture a
out="$(add "$R/03-c.md" "$R/04-d.md" "${own[@]}")"; rc=$?
check "a1 exit 0" '[ "$rc" = 0 ]'
check "a2 rows appended at the end of the Queue, in order" '[ "$(rows | tail -n 2 | tr "\n" "|")" = "- [ ] $R/03-c.md|- [ ] $R/04-d.md|" ]'
check "a3 the blank line before the next section is kept" '[ -z "$(awk "/^- \\[ \\] .*04-d.md/{getline; print; exit}" "$RF")" ]'
check "a4 ONE queue-add Progress line with the counts" '[ "$(prog | grep -c "queue-add:")" = 1 ] && grep -qxF -- "- 2026-12-19T09:00:00Z queue-add: added 2 item(s) by owner — $R/03-c.md, $R/04-d.md; Queue now 4 rows (3 to do); limit 9, processed 1" <<<"$(prog)"'
check "a5 an independent item can start" 'grep -qF "queue-add: $R/03-c.md — start: can start at the next fill" <<<"$out"'
check "a6 an item sharing files with a running lane is added, with its wait reason" 'grep -qF "queue-add: $R/04-d.md — wait: conflict $R/02-b.md src/a.txt declared" <<<"$out"'
check "a7 the lock is taken as automate-queue-add, never forced, and released" 'grep -q "^acquire --owner automate-queue-add --root " "$STUB_REC/runlock.calls" && grep -q "^release --owner automate-queue-add" "$STUB_REC/runlock.calls" && ! grep -q -- "--force-unlock" "$STUB_REC/runlock.calls"'
check "a8 auto-resume fired once with queue_added, after the release" '[ "$(grep -c "^fire " "$STUB_REC/ar.calls")" = 1 ] && grep -q "^fire .*/$RUN.md --trigger queue_added$" "$STUB_REC/ar.calls" && grep -q "^after-release [1-9]" "$STUB_REC/ar.calls"'
fixture a9
j="$(add --item "$R/03-c.md" "${own[@]}" --json)"; rc=$?
check "a9 --item and --json: schema 1, the added item and its fill, limit, woke" '[ "$rc" = 0 ] && jq -e --arg i "$R/03-c.md" ".schema_version == 1 and .run_id == \"automate-2026-12-19-100000\" and .added == [{item: \$i, fill: \"start\", reason: \"can start at the next fill\"}] and .refused == [] and .limit == {value: 9, processed: 1, unchecked_after: 2, past_limit: 0} and (.woke | test(\"queue_added\"))" <<<"$j" >/dev/null'

echo "(a') each wait reason the dry fill can give an added item"
fixture a10
out="$(add --item "$R/03-c.md" --item "$R/05-e.md" "${own[@]}")"; rc=$?
check "a10 an added item that depends on another added item waits: depends" '[ "$rc" = 0 ] && grep -qF "queue-add: $R/03-c.md — start: can start at the next fill" <<<"$out" && grep -qF "queue-add: $R/05-e.md — wait: depends $R/03-c.md" <<<"$out"'
fixture a11 running 2; req 06-f none src/f.txt
out="$(add --item "$R/03-c.md" --item "$R/06-f.md" "${own[@]}")"; rc=$?
check "a11 more free items than free slots: the extra one waits full N" '[ "$rc" = 0 ] && grep -qF "queue-add: $R/03-c.md — start: can start at the next fill" <<<"$out" && grep -qF "queue-add: $R/06-f.md — wait: full 2" <<<"$out"'
fixture a12; req 02-b none unknown
out="$(add --item "$R/03-c.md" "${own[@]}")"; rc=$?
check "a12 a running lane whose Touches is unknown: the added item waits alone_other" '[ "$rc" = 0 ] && grep -qF "queue-add: $R/03-c.md — wait: alone_other $R/02-b.md" <<<"$out"'

echo "(b) the limit"
fixture b
sed -i.bak 's/limit: 9/limit: 2/' "$RF" && rm -f "$RF.bak"
out="$(add "$R/03-c.md" "$R/04-d.md" "${own[@]}")"; rc=$?
check "b1 items past the limit are still added" '[ "$rc" = 0 ] && [ "$(rows | grep -c "^- \\[ \\]")" = 3 ]'
check "b2 the line says how many are past the limit" 'grep -qF "limit 2, processed 1; 2 item(s) are past limit 2 and will not start in this run unless the limit is raised" <<<"$(prog)" && grep -qF "2 item(s) are past limit 2" <<<"$out"'

echo "(c) run refusals (exit 3, run file byte-unchanged)"
refused() { # <label> <code> <out> <rc> <sum before>
  RC_="$4" CODE_="$2" OUT_="$3" S0_="$5"
  check "$1" '[ "$RC_" = 3 ] && grep -q "refused $CODE_ — " <<<"$OUT_" && [ "$(sum)" = "$S0_" ] && [ ! -s "$STUB_REC/ar.calls" ]'
}
fixture c1; printf 'not a run\n' > "$P/.supervisor/automate/x.md"
out="$( cd "$P" && bash "$Q" add "$P/.supervisor/automate/x.md" "$R/03-c.md" "${own[@]}" )"; rc=$?
check "c1 not_a_run_file" '[ "$rc" = 3 ] && grep -q "refused not_a_run_file" <<<"$out"'
fixture c2 paused; s0="$(sum)"; out="$(add "$R/03-c.md" "${own[@]}")"; rc=$?; refused "c2 run_not_live (paused)" run_not_live "$out" "$rc" "$s0"
fixture c3; bash "$SCRIPT_DIR/automate-hold.sh" hold "$RF" --by owner --reason test --owner-command x >/dev/null 2>&1; s0="$(sum)"
out="$(add "$R/03-c.md" "${own[@]}")"; rc=$?; refused "c3 run_not_live (held)" run_not_live "$out" "$rc" "$s0"
fixture c4 running 1; s0="$(sum)"; out="$(add "$R/03-c.md" "${own[@]}")"; rc=$?; refused "c4 not_parallel" not_parallel "$out" "$rc" "$s0"
fixture c5 running 3 "- budget: off"; s0="$(sum)"; out="$(add "$R/03-c.md" "${own[@]}")"; rc=$?; refused "c5 wave_run" wave_run "$out" "$rc" "$s0"
fixture c6; s0="$(sum)"; out="$(add "$R/03-c.md" --by owner --owner-command "  ")"; rc=$?
check "c6 no owner command ⇒ BLOCKED, exit 3, nothing written, no lock taken" '[ "$rc" = 3 ] && grep -qx "queue-add: BLOCKED — no owner command — need the owner" <<<"$out" && [ "$(sum)" = "$s0" ] && [ ! -s "$STUB_REC/runlock.calls" ]'
fixture c7; s0="$(sum)"; out="$(STUB_LOCK_HELD=1 add "$R/03-c.md" "${own[@]}")"; rc=$?; refused "c7 run_busy when the lock stays held" run_busy "$out" "$rc" "$s0"
out="$( cd "$P" && bash "$Q" add "$RF" "$R/03-c.md" --by owner --owner-command x --lock-wait )"; rc=$?
check "c8 a value flag with no value is a usage error (exit 2)" '[ "$rc" = 2 ]'

echo "(d) item refusals"
fixture d
mkdir -p "$P/$R/proposed"
printf '# plan\n\n## Status: pending\n\n## Checklist\n- [ ] 03-c.md\n' > "$P/$R/_BACKLOG-plan.md"
printf '# p2\n\n## Status: pending\n\n## Checklist\n- [ ] a\n\n## Depends on\nnone\n\n## Touches\nsrc/q.txt\n' > "$P/$R/plan2.md"
req 10-ab none src/z1.txt "done_with_escalation — ABANDONED (owner)"; req 11-park none src/z2.txt parked
req 12-done none src/z3.txt done; req 13-nt none -; req 14-nd - src/z4.txt; req 15-other none src/z5.txt; req 16-oth2 none src/z6.txt
req proposed/17-prop none src/z7.txt
cat > "$P/.supervisor/automate/automate-2026-12-01-000000.md" <<EOF
# Automate Run: automate-2026-12-01-000000
## Status: paused
## Queue
- [ ] $R/15-other.md
## Progress
EOF
cat > "$P/.supervisor/automate/automate-2026-11-01-000000.md" <<EOF
# Automate Run: automate-2026-11-01-000000
## Status: done
## Queue
- [x] $R/16-oth2.md
## Progress
EOF
s0="$(sum)"
dcase() { # <label> <code> <item>
  local o r c="$2" it="$3"; o="$(add "$it" "${own[@]}")"; r=$?
  check "$1" '[ "$r" = 3 ] && grep -qF "refused $c — $it: " <<<"$o" && [ "$(sum)" = "$s0" ]'
}
dcase "d1 item_missing" item_missing "$R/99-none.md"
dcase "d2 plan_doc (_BACKLOG-)" plan_doc "$R/_BACKLOG-plan.md"
dcase "d3 plan_doc (## Checklist)" plan_doc "$R/plan2.md"
dcase "d4 abandoned" abandoned "$R/10-ab.md"
dcase "d5 already_done (stamp)" already_done "$R/12-done.md"
dcase "d6 already_done (another run checked it off)" already_done "$R/16-oth2.md"
dcase "d7 not_ready (parked)" not_ready "$R/11-park.md"
dcase "d8 not_ready (proposed/)" not_ready "$R/proposed/17-prop.md"
dcase "d9 in_this_run" in_this_run "$R/02-b.md"
dcase "d10 in_other_run (an unfinished run has it unchecked)" in_other_run "$R/15-other.md"
dcase "d11 no_touches" no_touches "$R/13-nt.md"
dcase "d12 no_depends_on" no_depends_on "$R/14-nd.md"
o="$(add "$R/03-c.md" "$R/03-c.md" "${own[@]}")"; r=$?
check "d13 duplicate in one call" '[ "$r" = 3 ] && grep -qF "refused duplicate — $R/03-c.md" <<<"$o" && [ "$(sum)" = "$s0" ]'
check "d14 no refusal fired auto-resume or took the lock" '[ ! -s "$STUB_REC/ar.calls" ] && [ ! -s "$STUB_REC/runlock.calls" ]'

o="$(add "$R/03-c.md" "$R/16-oth2.md" "$R/02-b.md" "$R/15-other.md" "$R/99-none.md" "${own[@]}")"; r=$?
check "d15 several items in one call: each gets the refusal it gets alone, in the order given" \
  '[ "$r" = 3 ] && [ "$(sed -n "s/^queue-add: refused \([a-z_]*\) — .*/\1/p" <<<"$o" | paste -sd , -)" = already_done,in_this_run,in_other_run,item_missing ]'
o="$(bash -x "$Q" add "$RF" --item "$R/03-c.md" --item "$R/16-oth2.md" --item "$R/15-other.md" "${own[@]}" 2>&1)"
check "d16 … and the other run files are read once for all of them, not once per item" '[ "$(grep -cE "^\++ ew_index " <<<"$o")" = 1 ]'

echo "(e) plan_breaks, all or nothing"
fixture e
req 20-bad 77 src/b1.txt
s0="$(sum)"; o="$(add "$R/03-c.md" "$R/20-bad.md" "${own[@]}")"; r=$?
check "e1 an unknown dependency fails the dry fill: plan_breaks, nothing added" '[ "$r" = 3 ] && grep -q "refused plan_breaks — run: .*unknown dependency 77" <<<"$o" && [ "$(sum)" = "$s0" ]'
check "e1b … and plan-waves --lint alone reads that item ok (why the dry fill exists)" 'grep -qF "Depends on ok" < <(bash "$SCRIPT_DIR/automate-helpers.sh" plan-waves "$P/$R/20-bad.md" --lint --root "$P" 2>/dev/null)'
req 21-cy 22 src/b2.txt; req 22-cy 21 src/b3.txt
o="$(add "$R/21-cy.md" "$R/22-cy.md" "${own[@]}")"; r=$?
check "e2 a dependency cycle fails the dry fill: plan_breaks" '[ "$r" = 3 ] && grep -q "refused plan_breaks — run: .*cycle" <<<"$o" && [ "$(sum)" = "$s0" ]'
o="$(add "$R/03-c.md" "$R/13x-missing.md" "${own[@]}")"; r=$?
check "e3 one refused item ⇒ the good one beside it is not added" '[ "$r" = 3 ] && [ "$(sum)" = "$s0" ] && ! grep -qF "03-c.md" < <(rows)'

echo "(f) the re-check under the lock"
fixture f
o="$(STUB_LOCK_HOOK="sed -i.bak 's#^- \\[ \\] $R/02-b.md\$#&\\n- [ ] $R/03-c.md#' '$RF' && rm -f '$RF.bak'" add "$R/03-c.md" "${own[@]}")"; r=$?
check "f1 a row added between the checks and the lock is caught: in_this_run, nothing doubled" '[ "$r" = 3 ] && grep -qF "refused in_this_run — $R/03-c.md" <<<"$o" && [ "$(rows | grep -c "03-c.md")" = 1 ] && [ ! -s "$STUB_REC/ar.calls" ]'

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
exit 0
