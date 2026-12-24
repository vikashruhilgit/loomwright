#!/usr/bin/env bash
# test-dispatch-pr-postmortem.sh — self-tests for the churn-gated auto-postmortem
# dispatcher (review-heal). Runs in an isolated temp dir (never touches the real
# .supervisor/). Exit 0 = all pass, 1 = any failure. Mirrors test-dispatch-pr-review.sh
# convention. UNCOUNTED by the doc-currency gate (test-*.sh).
#
# The dispatcher's ALWAYS-exit-0 invariant (AC12) means every case below also asserts
# rc == 0; the behavioral assertion is the gating SIDE EFFECT (did/didn't write a
# marker, did/didn't emit DRY_RUN_DISPATCH). The real `claude` process is NEVER
# launched: LOOMWRIGHT_POSTMORTEM_DISPATCH_DRY_RUN=1 short-circuits the launch
# path while still exercising all the gating + marker logic.
#
# Covers:
#   1.  clean PR (no churn triggers) -> no dispatch, exit 0 (AC9 no-op).
#   2.  fix_cycles > threshold -> dispatch (AC10/AC11).
#   3.  fix_cycles == threshold (default 2) -> no dispatch (boundary, AC9/AC11).
#   4.  decision == ESCALATED -> dispatch even with low fix_cycles (AC10).
#   5.  --repeat-check-failure -> dispatch (AC10).
#   6.  --unresolved-bot-feedback -> dispatch (AC10).
#   7.  --no-auto-postmortem suppresses even on heavy churn (AC13).
#   8.  config auto_postmortem:false suppresses even on heavy churn (AC13).
#   9.  configurable threshold: config .postmortem_churn_threshold raises the bar (AC11).
#   10. --postmortem-churn-threshold flag overrides config + default (AC11).
#   11. marker prevents re-dispatch (same PR twice); a different PR dispatches.
#   12. missing PR url -> graceful no-op, exit 0.
#   13. launch-form contract: emitted command is headless AND NAMESPACED
#       `claude -p "/loomwright:pr-postmortem <url>"` — two regression guards:
#       (a) bare `/pr-postmortem` (no namespace) is "Unknown command" under detached `claude -p`
#           (the PR #67 bug — bare plugin slash commands don't resolve in headless print mode);
#       (b) plain `claude "<prompt>"` without -p opens an interactive REPL that hangs when
#           detached (F2 review fix).
#   14. claude binary absent -> fail-safe no-op (non-dry-run; exit 0, no marker, no launch)
#       — exercises the binary-absent fallback the dry-run cases never reach.
#   15. (af/39e) process registry: a real (non-dry-run) launch with a sleeping stub claude registers ONE
#       `postmortem` entry for the stub's own pid (registered asynchronously from inside the detached
#       subshell, --expect waited past nohup's exec) with the 1h default cap; DRY_RUN registers nothing; an
#       unwritable registry still launches with exit/stdout unchanged; a mutant with the registration line
#       deleted registers nothing. The suite exports its own LOOMWRIGHT_PROC_REGISTRY_DIR.
#   16. (usage budget A5) spawn markers: the real session's env carries LOOMWRIGHT_UNATTENDED with the kind
#       worker and the dispatching session's LOOMWRIGHT_RUN_ID by inheritance; from a clean (env -i)
#       dispatching env the run id stays unset (never invented); a flipped kind word reaches the session.
#   17. isolation: the DRY_RUN line and the real launch's argv both carry `--plugin-dir <this plugin root>`,
#       `--setting-sources user` and `--strict-mcp-config`, never `--mcp-config`; a real launch from a folder
#       that is not a loomwright plugin root (none, or another plugin's) refuses PLUGIN_ROOT_UNRESOLVED (exit 0,
#       no marker, claude never runs); mutation controls: the flags or the --plugin-dir pair deleted from the
#       real launch line ⇒ the argv assertion goes red.
#   18. permissions: the DRY_RUN line and the real argv carry `--permission-mode dontAsk`, the pinned allowlist
#       (exactly the tools and Bash shapes /loomwright:pr-postmortem runs, its script calls anchored to this
#       copy's scripts/) and `--disallowedTools WebFetch,WebSearch,Task`; every plugin script the command and its
#       skill run (gather, append, curation-status) has a bare and a double-quoted allowlist entry, and no entry
#       admits git, gh, Edit, Write, a network tool or a shell writer; mutation
#       controls: the allowlist pair deleted from the real launch, and a gather-script entry dropped from the
#       builder ⇒ the matching assertion goes red.
#   19. isolation flags come from session-isolation-lib.sh: with it missing (or empty) nothing launches
#       (ISOLATION_UNRESOLVED, exit 0, no marker, DRY_RUN included); a changed library value reaches the launch.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DISPATCH="$HERE/dispatch-pr-postmortem.sh"
. "$HERE/wait-lib.sh"
# af/39e: the suite's own process registry (a real launch registers its claude); removed on exit, and any
# stub claude still running is stopped
PROC_REG_TMP="$(mktemp -d)"
export LOOMWRIGHT_PROC_REGISTRY_DIR="$PROC_REG_TMP/procs"
PM_STUB_PIDS=""
trap 'for _p in $PM_STUB_PIDS; do kill -TERM "$_p" 2>/dev/null; done; rm -rf "$PROC_REG_TMP"' EXIT
# The dispatcher's real launch pins --plugin-dir to the folder above its scripts/ and refuses PLUGIN_ROOT_UNRESOLVED
# when that folder is not a loomwright plugin root, so the mutants built under PROC_REG_TMP/<dir>/ need one.
mkdir -p "$PROC_REG_TMP/.claude-plugin"; printf '{\n  "name": "loomwright"\n}\n' > "$PROC_REG_TMP/.claude-plugin/plugin.json"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

PR="https://github.com/acme/widgets/pull/42"
PR2="https://github.com/acme/widgets/pull/99"

# fresh_repo — make an isolated temp working dir with a .supervisor/ skeleton.
fresh_repo() {
  local d; d="$(mktemp -d)"
  mkdir -p "$d/.supervisor"
  printf '%s' "$d"
}

# run_dispatch <workdir> <args...> — run the dispatcher in DRY_RUN mode from inside
# <workdir>. Captures stdout in RUN_OUT, rc in RUN_RC.
run_dispatch() {
  local wd="$1"; shift
  RUN_OUT="$( cd "$wd" && LOOMWRIGHT_POSTMORTEM_DISPATCH_DRY_RUN=1 bash "$DISPATCH" "$@" 2>/dev/null )"
  RUN_RC=$?
}

# marker_count <workdir> — number of marker files written under postmortem-dispatch.
marker_count() {
  local wd="$1"
  ls -1 "$wd/.supervisor/postmortem-dispatch" 2>/dev/null | grep -c . || true
}

echo "== 1. clean PR (no churn triggers) -> no-op (AC9) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --fix-cycles 1 --decision READY
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "clean-PR: exit 0, no dispatch, no marker"
else
  no "clean-PR wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 2. fix_cycles > threshold -> dispatch (AC10/AC11) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --fix-cycles 3 --decision PASS
if [ "$RUN_RC" -eq 0 ] && grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 1 ]; then
  ok "fix-cycles-over-threshold: dispatch emitted + 1 marker written"
else
  no "fix-cycles-over-threshold wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 3. fix_cycles == default threshold (2) -> no dispatch (boundary) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --fix-cycles 2 --decision PASS
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "boundary: fix_cycles==threshold does NOT dispatch (> not >=)"
else
  no "boundary wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 4. decision == ESCALATED -> dispatch despite low fix_cycles (AC10) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --fix-cycles 0 --decision ESCALATED
if [ "$RUN_RC" -eq 0 ] && grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 1 ]; then
  ok "escalated: dispatch emitted even with fix_cycles=0"
else
  no "escalated wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 5. --repeat-check-failure -> dispatch (AC10) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --fix-cycles 1 --decision PASS --repeat-check-failure
if [ "$RUN_RC" -eq 0 ] && grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 1 ]; then
  ok "repeat-check-failure: dispatch emitted"
else
  no "repeat-check-failure wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 6. --unresolved-bot-feedback -> dispatch (AC10) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --fix-cycles 1 --decision PASS --unresolved-bot-feedback
if [ "$RUN_RC" -eq 0 ] && grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 1 ]; then
  ok "unresolved-bot-feedback: dispatch emitted"
else
  no "unresolved-bot-feedback wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 7. --no-auto-postmortem suppresses even on heavy churn (AC13) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --fix-cycles 9 --decision ESCALATED --no-auto-postmortem
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "--no-auto-postmortem: suppressed despite heavy churn, no dispatch, no marker"
else
  no "--no-auto-postmortem wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 8. config auto_postmortem:false suppresses even on heavy churn (AC13) =="
WD="$(fresh_repo)"
printf '{"auto_postmortem": false}\n' > "$WD/.supervisor/config.json"
run_dispatch "$WD" "$PR" --fix-cycles 9 --decision ESCALATED
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "config auto_postmortem:false: suppressed despite heavy churn"
else
  no "config-opt-out wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 8b. legacy-path fallback: ONLY .supervisor/notify-config.json present -> read unchanged (AC1) =="
WD="$(fresh_repo)"
# Back-compat: an old install with ONLY the legacy file must still be read. The
# legacy file opts out via auto_postmortem:false; heavy churn would otherwise
# dispatch. Suppression proves the legacy fallback path is honored.
printf '{"auto_postmortem": false}\n' > "$WD/.supervisor/notify-config.json"
run_dispatch "$WD" "$PR" --fix-cycles 9 --decision ESCALATED
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "legacy-fallback: legacy notify-config.json honored (suppressed despite heavy churn)"
else
  no "legacy-fallback wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 8c. both files present -> new .supervisor/config.json wins (AC2) =="
WD="$(fresh_repo)"
# New file opts out (auto_postmortem:false); legacy file does NOT opt out
# (auto_postmortem:true). If new-wins holds, heavy churn is suppressed.
printf '{"auto_postmortem": false}\n' > "$WD/.supervisor/config.json"
printf '{"auto_postmortem": true}\n'  > "$WD/.supervisor/notify-config.json"
run_dispatch "$WD" "$PR" --fix-cycles 9 --decision ESCALATED
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "both-present: new config.json wins (suppressed), legacy true ignored"
else
  no "both-present wrong — new file should win (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 9. configurable threshold via config raises the bar (AC11) =="
WD="$(fresh_repo)"
printf '{"postmortem_churn_threshold": 5}\n' > "$WD/.supervisor/config.json"
run_dispatch "$WD" "$PR" --fix-cycles 3 --decision PASS    # 3 > default 2 but not > 5
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "config threshold 5: fix_cycles=3 below raised bar, no dispatch"
else
  no "config-threshold (below) wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
# now exceed the raised bar
run_dispatch "$WD" "$PR" --fix-cycles 6 --decision PASS    # 6 > 5
if [ "$RUN_RC" -eq 0 ] && grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 1 ]; then
  ok "config threshold 5: fix_cycles=6 exceeds raised bar, dispatch emitted"
else
  no "config-threshold (above) wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 10. --postmortem-churn-threshold flag overrides config + default (AC11) =="
WD="$(fresh_repo)"
printf '{"postmortem_churn_threshold": 5}\n' > "$WD/.supervisor/config.json"
run_dispatch "$WD" "$PR" --fix-cycles 2 --decision PASS --postmortem-churn-threshold 1   # 2 > 1 (flag beats config 5)
if [ "$RUN_RC" -eq 0 ] && grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 1 ]; then
  ok "--postmortem-churn-threshold 1: overrides config 5, fix_cycles=2 trips, dispatch emitted"
else
  no "flag-threshold-override wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 11. marker prevents re-dispatch (same PR twice) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --fix-cycles 3 --decision PASS          # first dispatch
FIRST_RC=$RUN_RC
run_dispatch "$WD" "$PR" --fix-cycles 3 --decision PASS          # second call, same PR
if [ "$FIRST_RC" -eq 0 ] && [ "$RUN_RC" -eq 0 ] \
   && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") \
   && [ "$(marker_count "$WD")" -eq 1 ]; then
  ok "re-dispatch blocked: 2nd call no-op, still exactly 1 marker"
else
  no "re-dispatch guard wrong (2nd rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
# sanity: a DIFFERENT PR still dispatches (marker is per-PR)
run_dispatch "$WD" "$PR2" --fix-cycles 3 --decision PASS
if grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 2 ]; then
  ok "different PR dispatches independently (2 markers)"
else
  no "per-PR marker keying wrong (out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 12. missing PR url -> graceful no-op =="
WD="$(fresh_repo)"
run_dispatch "$WD" --fix-cycles 9 --decision ESCALATED          # heavy churn, but no PR url
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "missing-pr-url: exit 0, no dispatch"
else
  no "missing-pr-url wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 13. launch-form contract: headless NAMESPACED 'claude -p \"/loomwright:pr-postmortem <url>\"' (regression guards: bare-slash-command Unknown-command bug + interactive-REPL bug) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --fix-cycles 9 --decision ESCALATED          # force a dispatch so the form is emitted
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
# Must be headless (-p present) AND invoke the NAMESPACED slash command with the PR url. Two
# regressions guarded: (a) bare `/pr-postmortem` is "Unknown command" under detached `claude -p`
# (the PR #67 bug); (b) plain `claude "<prompt>"` (no -p) opens an interactive REPL that hangs
# when detached. The namespaced match also fails the bare form: bare emits `"/pr-postmortem `
# (a `/` before the name) whereas the required form has `:pr-postmortem` (a `:` before it).
if [ "$RUN_RC" -eq 0 ] \
   && grep -Eq '(^| )-p( |$)|(^| )--print( |$)' < <(printf '%s' "$LINE") \
   && grep -q "/loomwright:pr-postmortem $PR" < <(printf '%s' "$LINE"); then
  ok "launch-form: headless -p + namespaced /loomwright:pr-postmortem <url> ($LINE)"
else
  no "launch-form missing -p or namespaced slash command (line='$LINE')"
fi
rm -rf "$WD"

echo "== 14. claude binary absent -> fail-safe no-op (NOT dry-run; exit 0, no marker, no launch) =="
WD="$(fresh_repo)"
# Real (non-dry-run) path with a claude binary that does not exist: the churn gate trips
# (heavy churn) but the 'claude not on PATH' check must exit 0 WITHOUT writing a marker or
# launching anything — so a later run that DOES have claude can still dispatch (marker not
# pre-consumed). Exercises the binary-absent fallback the dry-run cases never reach.
RUN_OUT="$( cd "$WD" && LOOMWRIGHT_CLAUDE_BIN=claude-does-not-exist-xyz bash "$DISPATCH" "$PR" --fix-cycles 9 --decision ESCALATED 2>/dev/null )"; RUN_RC=$?
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "claude-absent: exit 0, no marker, no dispatch (fail-safe)"
else
  no "claude-absent fallback wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 15. (af/39e AC13/AC16) real launch => ONE postmortem entry for the claude pid; DRY_RUN none; unwritable registry still launches; mutation control =="
# A stub claude that records its own pid and sleeps (TERM ends it). `#!/usr/bin/env bash` on purpose: the launch
# then passes nohup AND env before its final command line, the two look-alike stages the registration waits past.
PM_BIN="$PROC_REG_TMP/bin"; mkdir -p "$PM_BIN"
cat > "$PM_BIN/stub-claude" <<'CLEOF'
#!/usr/bin/env bash
printf '%s\n' "$$" > "$PM_STUB_PIDFILE"
trap 'kill "$c" 2>/dev/null; exit 0' TERM
sleep 30 & c=$!
wait "$c"
CLEOF
chmod +x "$PM_BIN/stub-claude"
# pm_real <dispatcher> <registry dir> — one real launch from a fresh repo; sets PM_RC PM_OUT PM_PID (the stub's
# own pid, '' when it never started) and PM_WD
pm_real() {
  PM_WD="$(fresh_repo)"; PM_PID=""
  PM_OUT="$( cd "$PM_WD" && unset LOOMWRIGHT_PROC_MAX_S_POSTMORTEM && PM_STUB_PIDFILE="$PM_WD/stub.pid" \
      LOOMWRIGHT_CLAUDE_BIN="$PM_BIN/stub-claude" LOOMWRIGHT_PROC_REGISTRY_DIR="$2" bash "$1" "$PR" --fix-cycles 9 --decision ESCALATED 2>/dev/null )"
  PM_RC=$?
  if wait_for_cmd 10 test -s "$PM_WD/stub.pid"; then PM_PID="$(cat "$PM_WD/stub.pid")"; PM_STUB_PIDS="$PM_STUB_PIDS $PM_PID"; fi
}
pm_entries() { { cat "$1"/*.json 2>/dev/null || true; } | jq -c -s '[.[] | select(.kind == "postmortem")]' 2>/dev/null || echo '[]'; }
pm_has_entry() { [ "$(pm_entries "$1" | jq 'length' 2>/dev/null)" = 1 ]; }
pm_stop() { [ -n "$PM_PID" ] && kill -TERM "$PM_PID" 2>/dev/null; [ -z "$PM_PID" ] || wait_for_pid_gone "$PM_PID" 10; }
REG15="$PROC_REG_TMP/procs15"
pm_real "$DISPATCH" "$REG15"
WAIT_LIB_WHAT="a postmortem entry in $REG15" wait_for_cmd 15 pm_has_entry "$REG15"
E15="$(pm_entries "$REG15")"
BAD15="$(jq -r --arg p "${PM_PID:-0}" --arg pr "$PR" '
  if length != 1 then "\(length) postmortem entries (want 1)" else .[0] | [
    (if (.pid | tostring) != $p then "pid \(.pid) is not the stub claude pid \($p)" else empty end),
    (if .max_lifetime_s != 3600 then "max_lifetime_s \(.max_lifetime_s) (want the 1h default 3600)" else empty end),
    (if ((.purpose // "") | contains($pr)) | not then "purpose \(.purpose)" else empty end),
    (if ((.stop_hint // "") | contains("kill -TERM \($p)")) | not then "stop_hint \(.stop_hint)" else empty end)
  ] | join("; ") end' <<<"$E15" 2>/dev/null)" || BAD15="unreadable entries: $E15"
# the entry's identity must still match the live stub (it was hashed after the exec, not on nohup's line)
LIVE15="$(LOOMWRIGHT_PROC_REGISTRY_DIR="$REG15" bash "$HERE/proc-registry.sh" list | awk -F'\t' '$2 == "postmortem" { print $5 }')"
OUT15_OK="$PM_OUT"
pm_stop
if [ "$PM_RC" -eq 0 ] && [ -n "$PM_PID" ] && [ -z "$BAD15" ] && [ "$LIVE15" = running ] && [ "$(marker_count "$PM_WD")" -eq 1 ]; then
  ok "real launch registered ONE postmortem entry: pid = the claude ($PM_PID), 1h default cap, classified running (hashed after the exec)"
else
  no "postmortem registration wrong (rc=$PM_RC pid='$PM_PID' class='$LIVE15' markers=$(marker_count "$PM_WD"): $BAD15)"
fi
rm -rf "$PM_WD"
WD="$(fresh_repo)"
( cd "$WD" && LOOMWRIGHT_PROC_REGISTRY_DIR="$PROC_REG_TMP/procs15dry" LOOMWRIGHT_POSTMORTEM_DISPATCH_DRY_RUN=1 bash "$DISPATCH" "$PR" --fix-cycles 9 --decision ESCALATED >/dev/null 2>&1 )
if [ "$(pm_entries "$PROC_REG_TMP/procs15dry" | jq 'length' 2>/dev/null)" = 0 ]; then ok "DRY_RUN registers nothing (nothing launched)"
else no "DRY_RUN wrote a registry entry: $(pm_entries "$PROC_REG_TMP/procs15dry")"; fi
rm -rf "$WD"
# AC16: the registry dir is a regular file (unwritable) — the launch, its exit code and stdout are unchanged
: > "$PROC_REG_TMP/not-a-dir"
pm_real "$DISPATCH" "$PROC_REG_TMP/not-a-dir"
R16="$PM_RC:$([ -n "$PM_PID" ] && echo launched || echo none):$(marker_count "$PM_WD")"
pm_stop
if [ "$R16" = "0:launched:1" ] && [ "$PM_OUT" = "$OUT15_OK" ]; then
  ok "unwritable registry: still launched, exit 0, stdout unchanged"
else
  no "unwritable registry changed the launch ($R16, out='$PM_OUT' vs '$OUT15_OK')"
fi
rm -rf "$PM_WD"
# mutation control: a scripts/ dir whose dispatch-pr-postmortem.sh lacks its ONE registration call line (gated:
# the line occurs once, the copy non-empty, differing, bash -n) ⇒ no entry appears within the same bounded wait
MUTD15="$PROC_REG_TMP/mut"; mkdir -p "$MUTD15"
_ln=(); for e in "$HERE"/*; do [ "${e##*/}" = dispatch-pr-postmortem.sh ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$MUTD15/"
C15="$(grep -c 'register --pid' "$DISPATCH")"
grep -v 'register --pid' "$DISPATCH" > "$MUTD15/dispatch-pr-postmortem.sh"
if [ "$C15" != 1 ] || [ ! -s "$MUTD15/dispatch-pr-postmortem.sh" ] || cmp -s "$DISPATCH" "$MUTD15/dispatch-pr-postmortem.sh" \
   || ! bash -n "$MUTD15/dispatch-pr-postmortem.sh" 2>/dev/null; then
  no "postmortem-registration mutant not built (registration lines=$C15)"
else
  pm_real "$MUTD15/dispatch-pr-postmortem.sh" "$PROC_REG_TMP/procs15mut"
  if [ -n "$PM_PID" ] && ! WAIT_LIB_WHAT="no entry (mutant)" wait_for_cmd 8 pm_has_entry "$PROC_REG_TMP/procs15mut" 2>/dev/null; then
    ok "MUTATION: the registration line deleted ⇒ the claude launched but no postmortem entry (the registration assertion goes red)"
  else
    no "MUTATION did not discriminate (pid='$PM_PID' entries=$(pm_entries "$PROC_REG_TMP/procs15mut"))"
  fi
  pm_stop
  rm -rf "$PM_WD"
fi

echo "== 16. (usage budget A5) spawn markers: the detached session carries LOOMWRIGHT_UNATTENDED=<worker kind> and inherits the dispatching session's LOOMWRIGHT_RUN_ID (never invented); mutation control =="
# A stub claude that logs its two markers (one `markers run=… kind=…` line) to MK16_LOG and exits.
cat > "$PM_BIN/stub-claude-markers" <<'CLEOF'
#!/usr/bin/env bash
printf 'markers run=%s kind=%s\n' "${LOOMWRIGHT_RUN_ID-unset}" "${LOOMWRIGHT_UNATTENDED-unset}" >> "$MK16_LOG"
CLEOF
chmod +x "$PM_BIN/stub-claude-markers"
# mk16_run <dispatcher> <with-run-id|clean> — one real launch from a fresh repo; prints the stub's marker line (minus
# its `markers ` prefix), or nothing when it never ran. with-run-id: the dispatching env carries a run id and a foreign
# kind; clean: the dispatching env is built with env -i and an explicit whitelist (no marker at all).
mk16_run() {
  local wd log; wd="$(fresh_repo)"; log="$wd/markers.log"
  if [ "$2" = clean ]; then
    ( cd "$wd" && env -i PATH="$PATH" HOME="$wd/.fakehome" TMPDIR="${TMPDIR:-/tmp}" LOOMWRIGHT_DESKTOP_NOTIFICATIONS=0 \
        LOOMWRIGHT_SCRIPT_EVENTS=0 LOOMWRIGHT_PROC_REGISTRY_DIR="$PROC_REG_TMP/procs16" MK16_LOG="$log" \
        LOOMWRIGHT_CLAUDE_BIN="$PM_BIN/stub-claude-markers" bash "$1" "$PR" --fix-cycles 9 --decision ESCALATED >/dev/null 2>&1 )
  else
    ( cd "$wd" && LOOMWRIGHT_RUN_ID=automate-2026-12-02-090000 LOOMWRIGHT_UNATTENDED=foreign-kind MK16_LOG="$log" \
        LOOMWRIGHT_PROC_REGISTRY_DIR="$PROC_REG_TMP/procs16" LOOMWRIGHT_CLAUDE_BIN="$PM_BIN/stub-claude-markers" \
        bash "$1" "$PR" --fix-cycles 9 --decision ESCALATED >/dev/null 2>&1 )
  fi
  wait_for_cmd 10 test -s "$log" >/dev/null 2>&1 || true
  sed -n '1s/^markers //p' "$log" 2>/dev/null
  rm -rf "$wd"
}
S16A="$(mk16_run "$DISPATCH" with-run-id)"
if [ "$S16A" = "run=automate-2026-12-02-090000 kind=worker" ]; then
  ok "session env: the dispatching session's LOOMWRIGHT_RUN_ID passes through; LOOMWRIGHT_UNATTENDED is the dispatcher's own kind worker"
else
  no "session markers wrong with a dispatching run id ('$S16A')"
fi
S16B="$(mk16_run "$DISPATCH" clean)"
if [ "$S16B" = "run=unset kind=worker" ]; then
  ok "session env from a clean (env -i) dispatching env: LOOMWRIGHT_RUN_ID stays unset (never invented), kind worker"
else
  no "session markers wrong from a clean dispatching env ('$S16B')"
fi
# mutation control = the brief's Pin mutations row for this file: the kind word flipped (gated: once, differs, bash -n)
MUTD16="$PROC_REG_TMP/mut16"; mkdir -p "$MUTD16"
_ln=(); for e in "$HERE"/*; do [ "${e##*/}" = dispatch-pr-postmortem.sh ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$MUTD16/"
C16="$(grep -cF 'LOOMWRIGHT_UNATTENDED=worker' "$DISPATCH")"
sed 's/LOOMWRIGHT_UNATTENDED=worker/LOOMWRIGHT_UNATTENDED=automate/' "$DISPATCH" > "$MUTD16/dispatch-pr-postmortem.sh"
if [ "$C16" != 1 ] || [ ! -s "$MUTD16/dispatch-pr-postmortem.sh" ] || cmp -s "$DISPATCH" "$MUTD16/dispatch-pr-postmortem.sh" \
   || ! bash -n "$MUTD16/dispatch-pr-postmortem.sh" 2>/dev/null; then
  no "postmortem kind mutant not built (kind words=$C16)"
else
  S16M="$(mk16_run "$MUTD16/dispatch-pr-postmortem.sh" with-run-id)"
  if [ "$S16M" = "run=automate-2026-12-02-090000 kind=automate" ]; then
    ok "MUTATION: the kind word flipped to automate reaches the session — the kind assertion goes red"
  else
    no "MUTATION (kind word) did not discriminate ('$S16M')"
  fi
fi

echo "== 17. isolation: --plugin-dir <plugin root> + --setting-sources user --strict-mcp-config, never --mcp-config =="
ROOT17="$(cd "$HERE/.." && pwd)"
# (a) the DRY_RUN line
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --fix-cycles 9 --decision ESCALATED
LINE17="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
if [ "$RUN_RC" -eq 0 ] && grep -qF -- " --plugin-dir $ROOT17 " <<<"$LINE17" \
   && grep -qF -- " --setting-sources user " <<<"$LINE17" && grep -qF -- " --strict-mcp-config " <<<"$LINE17" \
   && ! grep -qF -- "--mcp-config" <<<"$LINE17"; then
  ok "DRY_RUN line carries --plugin-dir $ROOT17 + --setting-sources user --strict-mcp-config, no --mcp-config"
else
  no "DRY_RUN line lacks the isolation flags or the plugin dir (line='$LINE17')"
fi
rm -rf "$WD"
# (b) the real launch's argv, recorded by a stub claude (one argument per line)
cat > "$PM_BIN/argv-claude" <<'CLEOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$PM_ARGV_FILE.tmp" && mv "$PM_ARGV_FILE.tmp" "$PM_ARGV_FILE"
CLEOF
chmod +x "$PM_BIN/argv-claude"
# argv17 <dispatcher> — one real launch from a fresh repo; prints the stub's argv joined with '|', or '' when
# the stub never ran; A17_RC A17_WD A17_ERR are set by the caller-visible globals
argv17() {
  A17_WD="$(fresh_repo)"
  A17_ERR="$( cd "$A17_WD" && PM_ARGV_FILE="$A17_WD/argv" LOOMWRIGHT_CLAUDE_BIN="$PM_BIN/argv-claude" \
      LOOMWRIGHT_PROC_REGISTRY_DIR="$PROC_REG_TMP/procs17" bash "$1" "$PR" --fix-cycles 9 --decision ESCALATED 2>&1 >/dev/null )"
  A17_RC=$?
  if [ "${2:-}" != no-wait ]; then WAIT_LIB_WHAT="the stub claude's argv" wait_for_cmd 10 test -s "$A17_WD/argv"; fi
  A17_ARGV="$(paste -sd '|' "$A17_WD/argv" 2>/dev/null || true)"
}
AT17="Read,Grep,Glob,Bash(bash $HERE/pr-postmortem-gather.sh *),Bash(bash \"$HERE/pr-postmortem-gather.sh\" *),Bash(bash $HERE/pr-postmortem-append.sh *),Bash(bash \"$HERE/pr-postmortem-append.sh\" *),Bash(bash $HERE/curation-status.sh status),Bash(bash \"$HERE/curation-status.sh\" status),Bash(jq *)"
WANT17="-p|--plugin-dir|$ROOT17|--setting-sources|user|--strict-mcp-config|--permission-mode|dontAsk|--allowedTools|$AT17|--disallowedTools|WebFetch,WebSearch,Task|/loomwright:pr-postmortem $PR"
argv17 "$DISPATCH"
if [ "$A17_RC" -eq 0 ] && [ "$A17_ARGV" = "$WANT17" ] && [ "$(marker_count "$A17_WD")" -eq 1 ]; then
  ok "real launch argv: $A17_ARGV"
else
  no "real launch argv wrong (rc=$A17_RC argv='$A17_ARGV' want='$WANT17' markers=$(marker_count "$A17_WD"))"
fi
rm -rf "$A17_WD"
# (c) not a loomwright plugin root: none, or another plugin's manifest ⇒ PLUGIN_ROOT_UNRESOLVED, nothing launched
for C17 in none other; do
  R17="$(mktemp -d "$PROC_REG_TMP/root17.XXXXXX")"; mkdir -p "$R17/scripts"
  [ "$C17" = other ] && { mkdir -p "$R17/.claude-plugin"; printf '{"name": "stackpack"}\n' > "$R17/.claude-plugin/plugin.json"; }
  for e in "$HERE"/*; do [ "${e##*/}" = dispatch-pr-postmortem.sh ] || ln -s "$e" "$R17/scripts/"; done
  cp "$DISPATCH" "$R17/scripts/dispatch-pr-postmortem.sh"
  argv17 "$R17/scripts/dispatch-pr-postmortem.sh" no-wait
  sleep 1   # a launch, were there one, is detached: give it the time to write its argv
  if [ "$A17_RC" -eq 0 ] && grep -qF PLUGIN_ROOT_UNRESOLVED <<<"$A17_ERR" && [ ! -e "$A17_WD/argv" ] && [ "$(marker_count "$A17_WD")" -eq 0 ]; then
    ok "root $C17: PLUGIN_ROOT_UNRESOLVED, exit 0, no marker, claude never ran"
  else
    no "root $C17: wrong (rc=$A17_RC err='$A17_ERR' argv='$A17_ARGV' markers=$(marker_count "$A17_WD"))"
  fi
  rm -rf "$A17_WD"
done
# (d) mutation controls on the ONE real launch line (gated: the pattern occurs once on it, the copy differs, bash -n)
MUTD17="$PROC_REG_TMP/mut17"; mkdir -p "$MUTD17"
_ln=(); for e in "$HERE"/*; do [ "${e##*/}" = dispatch-pr-postmortem.sh ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$MUTD17/"
for M17 in flags plugin-dir allowlist; do
  case "$M17" in
    flags)      PAT17=' $ISOLATION_FLAGS --permission-mode'; REP17=' --permission-mode' ;;
    plugin-dir) PAT17=' -p --plugin-dir "$PM_PLUGIN_ROOT" $ISOLATION_FLAGS'; REP17=' -p $ISOLATION_FLAGS' ;;
    allowlist)  PAT17=' --allowedTools "$PM_ALLOWED_TOOLS"'; REP17='' ;;
  esac
  N17="$(grep -F 'nohup env LOOMWRIGHT_UNATTENDED=worker' "$DISPATCH" | grep -cF -- "$PAT17")"
  PAT17="$PAT17" REP17="$REP17" awk '/nohup env LOOMWRIGHT_UNATTENDED=worker/ { i = index($0, ENVIRON["PAT17"]); if (i) $0 = substr($0, 1, i - 1) ENVIRON["REP17"] substr($0, i + length(ENVIRON["PAT17"])) } { print }' \
    "$DISPATCH" > "$MUTD17/dispatch-pr-postmortem.sh"
  if [ "$N17" != 1 ] || cmp -s "$DISPATCH" "$MUTD17/dispatch-pr-postmortem.sh" || ! bash -n "$MUTD17/dispatch-pr-postmortem.sh" 2>/dev/null; then
    no "mutant ($M17 deleted) not built (pattern hits on the launch line=$N17)"
  else
    argv17 "$MUTD17/dispatch-pr-postmortem.sh"
    case "$M17" in flags) GONE17="|--setting-sources|" ;; plugin-dir) GONE17="|--plugin-dir|" ;; allowlist) GONE17="|--allowedTools|" ;; esac
    if [ -n "$A17_ARGV" ] && ! grep -qF -- "$GONE17" <<<"|$A17_ARGV|"; then
      ok "MUTATION: $M17 deleted from the real launch ⇒ the argv assertion goes red ($A17_ARGV)"
    else
      no "MUTATION ($M17 deleted) did not discriminate (argv='$A17_ARGV')"
    fi
    rm -rf "$A17_WD"
  fi
done

echo "== 18. permissions: dontAsk + the pinned /pr-postmortem allowlist + the disallowed tools =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --fix-cycles 9 --decision ESCALATED
LINE18="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
if grep -qF -- " --permission-mode dontAsk --allowedTools $AT17 --disallowedTools WebFetch,WebSearch,Task \"/loomwright:pr-postmortem $PR\"" <<<"$LINE18"; then
  ok "DRY_RUN line carries --permission-mode dontAsk, the allowlist and the disallowed tools"
else
  no "DRY_RUN line lacks the pinned permissions (line='$LINE18')"
fi
rm -rf "$WD"
# every plugin script the command and its skill run is admitted, by this copy's absolute path
PMDOCS18="$HERE/../commands/pr-postmortem.md $HERE/../skills/pr-postmortem/SKILL.md"
# shellcheck disable=SC2086  # two file paths, no spaces
SCRIPTS18="$(grep -ohE 'bash "\$\{CLAUDE_PLUGIN_ROOT\}/scripts/[A-Za-z0-9_.-]+\.sh"' $PMDOCS18 | sed 's#.*/scripts/##; s#"$##' | sort -u)"
MISS18=""
for sc in $SCRIPTS18; do
  { grep -qF "Bash(bash $HERE/$sc " <<<"$AT17," && grep -qF "Bash(bash \"$HERE/$sc\" " <<<"$AT17,"; } || MISS18="$MISS18 $sc"
done
if [ -n "$SCRIPTS18" ] && [ -z "$MISS18" ] && [ "$(printf '%s\n' $SCRIPTS18 | wc -l | tr -d ' ')" -ge 3 ]; then
  ok "every plugin script /pr-postmortem runs has a bare and a quoted allowlist entry ($(printf '%s ' $SCRIPTS18))"
else
  no "a script /pr-postmortem runs is not admitted (scripts='$SCRIPTS18' missing='$MISS18')"
fi
BAD18="$(printf '%s' "$AT17" | tr ',' '\n' | grep -E '^(Edit|Write|WebFetch|WebSearch|Task)|^Bash\((git|gh|curl|wget|bash \*|sh |echo|printf|mkdir)' || true)"
if [ -z "$BAD18" ]; then ok "no allowlist entry admits git, gh, Edit, Write, Task, a network tool or a shell writer"; else no "allowlist too wide: $BAD18"; fi
# mutation control: the gather script's entry dropped from the builder ⇒ the coverage check goes red
MUTD18="$PROC_REG_TMP/mut18"; mkdir -p "$MUTD18"
_ln=(); for e in "$HERE"/*; do [ "${e##*/}" = dispatch-pr-postmortem.sh ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$MUTD18/"
sed 's#^PM_SCRIPTS="pr-postmortem-gather.sh #PM_SCRIPTS="#' "$DISPATCH" > "$MUTD18/dispatch-pr-postmortem.sh"
if cmp -s "$DISPATCH" "$MUTD18/dispatch-pr-postmortem.sh"; then
  no "mutant (gather entry dropped) not built"
else
  WD="$(fresh_repo)"
  RUN_OUT="$( cd "$WD" && LOOMWRIGHT_POSTMORTEM_DISPATCH_DRY_RUN=1 bash "$MUTD18/dispatch-pr-postmortem.sh" "$PR" --fix-cycles 9 2>/dev/null )"
  if ! grep -qF "pr-postmortem-gather.sh" <<<"$RUN_OUT" && grep -q DRY_RUN_DISPATCH <<<"$RUN_OUT"; then
    ok "MUTATION: the gather entry dropped from build_pm_allowed_tools ⇒ the launch no longer admits it (coverage check would go red)"
  else
    no "MUTATION (gather entry dropped) did not discriminate (out='$RUN_OUT')"
  fi
  rm -rf "$WD"
fi

echo "== 19. the isolation flags come from session-isolation-lib.sh =="
MUTD19="$PROC_REG_TMP/mut19"; mkdir -p "$MUTD19"
_ln=(); for e in "$HERE"/*; do case "${e##*/}" in dispatch-pr-postmortem.sh|session-isolation-lib.sh) ;; *) _ln+=("$e") ;; esac; done
[ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$MUTD19/"
cp "$DISPATCH" "$MUTD19/dispatch-pr-postmortem.sh"
WD="$(fresh_repo)"
ERR19="$( cd "$WD" && LOOMWRIGHT_POSTMORTEM_DISPATCH_DRY_RUN=1 bash "$MUTD19/dispatch-pr-postmortem.sh" "$PR" --fix-cycles 9 2>&1 >"$WD/out19" )"; RC19=$?
if [ "$RC19" -eq 0 ] && grep -qF ISOLATION_UNRESOLVED <<<"$ERR19" && ! grep -q DRY_RUN_DISPATCH "$WD/out19" && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "no session-isolation-lib.sh ⇒ ISOLATION_UNRESOLVED, exit 0, no DRY_RUN line, no marker"
else
  no "missing library not refused (rc=$RC19 err='$ERR19' out='$(cat "$WD/out19")' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"
printf 'LW_ISOLATION_FLAGS=""\n' > "$MUTD19/session-isolation-lib.sh"
WD="$(fresh_repo)"
ERR19="$( cd "$WD" && LOOMWRIGHT_POSTMORTEM_DISPATCH_DRY_RUN=1 bash "$MUTD19/dispatch-pr-postmortem.sh" "$PR" --fix-cycles 9 2>&1 >"$WD/out19" )"
if grep -qF ISOLATION_UNRESOLVED <<<"$ERR19" && [ "$(marker_count "$WD")" -eq 0 ]; then ok "an empty LW_ISOLATION_FLAGS ⇒ ISOLATION_UNRESOLVED, no marker"; else no "empty library value not refused (err='$ERR19')"; fi
rm -rf "$WD"
printf 'LW_ISOLATION_FLAGS="--setting-sources user --strict-mcp-config --probe-flag"\n' > "$MUTD19/session-isolation-lib.sh"
WD="$(fresh_repo)"
OUT19="$( cd "$WD" && LOOMWRIGHT_POSTMORTEM_DISPATCH_DRY_RUN=1 bash "$MUTD19/dispatch-pr-postmortem.sh" "$PR" --fix-cycles 9 2>/dev/null )"
if grep -qF -- " --strict-mcp-config --probe-flag --permission-mode " <<<"$OUT19"; then ok "a changed library value reaches the launch line (the flags are read, not copied)"; else no "the library value did not reach the launch (out='$OUT19')"; fi
rm -rf "$WD"

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
