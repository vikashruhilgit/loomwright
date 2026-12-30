#!/usr/bin/env bash
# test-run-sessions.sh — self-tests for run_sessions.py, the lookup from a run file to its sessions,
# transcripts and session logs. Hermetic: every file lives under a fresh mktemp -d, and every call names
# its projects folder. Exit 0 = all pass.
#
#   S1 items: Queue first, then picked extras, `./` dropped, each once
#   S2 session ids: named lines, .owner, log cc_session_id, run-created line, phase-timing record; order
#   S3 an item whose name is a prefix of another's takes only its own sessions
#   S4 transcripts: main, subagents with their type, a missing or broken meta.json
#   S5 logs: checkout, run_checkout, host_state, lane_copy (newest), none; the build session's log wins
#   S6 a host-state record that is not one absolute path to this lane's folder is ignored
#   S7 unreadable or broken input: no error, exit 0; bad usage: exit 1
#   S8 nothing is written

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SUT="$HERE/run_sessions.py"
export PYTHONDONTWRITEBYTECODE=1
pass=0; fail=0
is() { # is <label> <got> <want>
  if [ "$2" = "$3" ]; then echo "  ok: $1"; pass=$((pass+1)); else echo "  FAIL: $1"; echo "    got:  $2"; echo "    want: $3"; fail=$((fail+1)); fi
}
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
W="$T/w"; P="$T/projects"; RUN=automate-2026-01-02-030405
mkdir -p "$W/.supervisor/automate" "$W/.supervisor/logs" "$P/-a" "$P/-b"
F="$W/.supervisor/automate/$RUN.md"
cat > "$F" <<EOF
# Automate Run: fixture
## Queue
- [x] ./req/a.md
- [ ] req/b.md # note
## Progress
- 2026-01-02T03:04:05Z run created (session c0c0, plugin 1.0.0)
- 2026-01-02T03:05:00Z picked req/a.md
- 2026-01-02T03:05:01Z session_id s-drv (req/a.md) phase=driver
- 2026-01-02T03:06:00Z session_id s-lp (./req/a.md) phase=launch-pad
- 2026-01-02T03:07:00Z session_id s-sup (req/a.md) phase=supervisor
- 2026-01-02T03:08:00Z picked req/a.md.extra
- 2026-01-02T03:09:00Z session_id s-other (req/a.md.extra) phase=supervisor
EOF
py() { python3 -c "import sys; sys.path.insert(0, '$HERE'); import run_sessions as r; text = r.read_text('$F'); $1"; }
lookup() { python3 "$SUT" lookup --run "$F" --item "$1" --logs-dir "$W/.supervisor/logs" --projects-dir "$P"; }
ids() { sed -n 's/^id	//p' | tr '\n' ' ' | sed 's/ $//'; }
where() { python3 "$SUT" logs-dir --run "${1:-$F}" --item req/a.md --root "$W" --projects-dir "$P" | sed "s#$T#T#"; }

echo "== S1. items =="
is "queue, then picked extras" "$(py 'print(r.items(text))')" "['req/a.md', 'req/b.md', 'req/a.md.extra']"
is "picked items" "$(py 'print(r.picked_items(text))')" "['req/a.md', 'req/a.md.extra']"

echo "== S2. session ids =="
printf 'pid=1\ncc_session_id=cc-owner\n' > "$W/.supervisor/logs/s-lp.owner"
printf '%s\n' '{"cc_session_id":"cc-log"}' 'not json "cc_session_id"' '{"cc_session_id":7}' '{"cc_session_id":"cc-log"}' > "$W/.supervisor/logs/s-sup.jsonl"
is "named, owner, log and run-created ids, in order" "$(lookup req/a.md </dev/null | ids)" "c0c0 s-drv s-lp cc-owner s-sup cc-log"
is "phase-timing's ids come first" "$(printf '{"session_id":"s-sup","cc_session_id":"cc-pt"}' | lookup req/a.md | ids)" "cc-pt c0c0 s-sup cc-log s-drv s-lp cc-owner"
is "phases of the named ids" "$(py "print(r.named_ids(text, 'req/a.md'))")" "[('s-drv', 'driver'), ('s-lp', 'launch-pad'), ('s-sup', 'supervisor')]"

echo "== S3. a longer item name is another item =="
is "only its own session" "$(lookup req/a.md.extra </dev/null | ids)" "c0c0 s-other"

echo "== S4. transcripts =="
echo '{}' > "$P/-a/s-sup.jsonl"; echo '{}' > "$P/-b/s-sup.jsonl"
mkdir -p "$P/-a/s-sup/subagents"
for a in 1 2 3; do echo '{}' > "$P/-a/s-sup/subagents/agent-$a.jsonl"; done
echo '{"agentType":"x:y:worker"}' > "$P/-a/s-sup/subagents/agent-1.meta.json"
echo '{broken' > "$P/-a/s-sup/subagents/agent-2.meta.json"
is "main copies, then subagents with their type" "$(lookup req/a.md </dev/null | grep '^transcript' | sed "s#$P#P#" | tr '\t\n' ',;')" \
  "transcript,main,s-sup,,P/-a/s-sup.jsonl;transcript,main,s-sup,,P/-b/s-sup.jsonl;transcript,sub,agent-1,worker,P/-a/s-sup/subagents/agent-1.jsonl;transcript,sub,agent-2,(unknown),P/-a/s-sup/subagents/agent-2.jsonl;transcript,sub,agent-3,(unknown),P/-a/s-sup/subagents/agent-3.jsonl;"

echo "== S5. where the session logs are =="
is "under the root" "$(where)" "checkout	T/w/.supervisor/logs"
rm -f "$W/.supervisor/logs/"*
is "nowhere" "$(where)" "none	T/w/.supervisor/logs"
mkdir -p "$T/tree/.supervisor/logs" "$T/tree/sub"; echo '{}' > "$T/tree/.supervisor/logs/s-sup.jsonl"
printf '{"type":"x"}\n{"cwd":"%s"}\n' "$T/tree/sub" > "$P/-a/s-sup.jsonl"
is "in the checkout the transcript names (from a sub-folder)" "$(where)" "run_checkout	T/tree/.supervisor/logs"
echo '{}' > "$W/.supervisor/logs/s-drv.jsonl"; echo '{}' > "$W/.supervisor/logs/s-lp.jsonl"
is "the build session's log wins over more logs elsewhere" "$(where)" "run_checkout	T/tree/.supervisor/logs"
rm -f "$W/.supervisor/logs/"*
# a lane: its run file is here, its clone was removed, lane-remove kept two copies of it
L="$W/.supervisor/automate/$RUN-L1.md"; cp "$F" "$L"
LR="$T/w-lanes/$RUN"; printf '{"cwd":"%s"}\n' "$LR/L1" > "$P/-a/s-sup.jsonl"
for c in L1-removed-20260102T000000Z-9 L1-removed-20260103T000000Z-8 L10-removed-20260104T000000Z-7; do
  mkdir -p "$LR/salvage/$c/supervisor/logs"; echo '{}' > "$LR/salvage/$c/supervisor/logs/s-sup.jsonl"; done
is "the newest copy of this lane (never L10's)" "$(where "$L")" "lane_copy	T/w-lanes/$RUN/salvage/L1-removed-20260103T000000Z-8/supervisor/logs"
rm -f "$P/-a/s-sup.jsonl"
is "the default lanes folder needs no transcript" "$(where "$L")" "lane_copy	T/w-lanes/$RUN/salvage/L1-removed-20260103T000000Z-8/supervisor/logs"
HS="$T/host/s1/lane-$RUN-L1"; mkdir -p "$HS/logs"; echo '{}' > "$HS/logs/s-sup.jsonl"
REC="$W/.supervisor/automate/$RUN.L1.host-state"; printf '%s\n' "$HS" > "$REC"
is "a host-mode lane's recorded folder comes before the copy" "$(where "$L")" "host_state	T/host/s1/lane-$RUN-L1/logs"

echo "== S6. a bad host-state record is ignored =="
for bad in "relative/lane-$RUN-L1" "$T/host/s1/lane-$RUN-L2" "$HS
$HS" ""; do
  printf '%s' "$bad" > "$REC"
  is "record '$(printf '%s' "$bad" | tr '\n' ' ' | sed "s#$T#T#g")'" "$(where "$L" | cut -f1)" "lane_copy"
done

echo "== S7. unreadable input and usage =="
out="$(python3 "$SUT" lookup --run "$T/none.md" --item x --logs-dir "$T/none" --projects-dir "$T/none" <<<'{broken' 2>&1)"; rc=$?
is "nothing readable: exit 0, no output" "$rc:$out" "0:"
printf '\377\376 session_id s-x (req/a.md)\n' > "$T/bin.md"
is "a run file that is not UTF-8" "$(python3 "$SUT" lookup --run "$T/bin.md" --item req/a.md --logs-dir "$T/none" --projects-dir "$P" </dev/null | ids)" "s-x"
for args in "" "lookup --run x" "logs-dir --run x --item y" "other" "lookup --run a --item b --logs-dir c extra"; do
  python3 "$SUT" $args >/dev/null 2>&1 </dev/null; is "usage: '$args'" "$?" "1"
done

echo "== S8. nothing is written =="
before="$(cd "$T" && find . | sort | cksum)"
lookup req/a.md </dev/null >/dev/null; where "$L" >/dev/null
is "same files after a lookup" "$(cd "$T" && find . | sort | cksum)" "$before"

echo; echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
