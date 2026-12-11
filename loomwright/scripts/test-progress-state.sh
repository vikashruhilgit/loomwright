#!/usr/bin/env bash
# test-progress-state.sh — self-tests for emit-progress-event.sh + build-state.sh
# (Fix 3 / D5 — "One writer for progress state, derived state.md", Subtask 1).
#
# DETERMINISTIC, NO LIVE SIDE EFFECTS. Every case runs inside a mktemp
# sandbox that is a REAL git repo (init'd per-case) — the SUT anchors via
# `git worktree list --porcelain`, so a real repo is required to exercise
# the actual code path (not a stand-in). The real repo's own
# `.supervisor/logs` is snapshotted and asserted untouched (mirrors
# test-token-ledger.sh's convention). Any `git worktree add` created by a
# case is removed with `git worktree remove --force` before the sandbox is
# deleted — no stray worktrees left behind.
#
# Step 0 (harness assertion, not prose): confirms the EMPIRICAL 2026-07-28
# observation this subtask's anchoring design depends on — from inside a
# REAL DETACHED linked worktree, `git worktree list --porcelain`'s first
# entry correctly resolves the MAIN checkout while bare
# `git branch --show-current` there returns EMPTY. If this ever stops being
# true on a future git version, this is the assertion that will catch it.
#
# Cases:
#   0.  Step 0 — empirical worktree/branch hazard assertion
#   1.  emitter: empty stdin -> exit 0, no log
#   2.  emitter: malformed JSON stdin -> exit 0, no log
#   3.  emitter: missing session_id (no state.md, no cc session_id) -> exit 0, no log
#   4.  emitter: missing python3 -> exit 0, no log
#   5.  emitter: missing jq -> exit 0, no log
#   5b. emitter: missing git -> exit 0, no log, no .supervisor/ side effects
#   6.  emitter: not-a-git-repo cwd -> exit 0, no log anywhere
#   7.  emitter: mismatched worktree cross-check -> exit 0, no log
#   8.  emitter: unwritable log dir -> exit 0, no log
#   9.  emitter: one-event-per-invocation (two distinct payloads -> two lines)
#   10. emitter: idempotency on repeated identical payload (stays exit 0, log grows, state.md stable)
#   11. Parallel-Path: emitter run with cwd inside a (subtask-branch) worktree
#       -> event lands in MAIN checkout's log, carrying the SESSION branch
#   12. AC-6: worktree-cwd token_ledger emission lands in the SAME log file
#   13. build-state.sh: missing jq -> exit 0, no state.md
#   14. build-state.sh: absent/empty log -> no state.md written at all
#   15. build-state.sh: subtask_complete-only log -> status running / phase EXECUTE
#   16. build-state.sh: session_end(completed) -> status completed / phase LOOP
#   17. build-state.sh: session_end(completed_with_escalation) -> mapped correctly
#   18. build-state.sh: session_end(failed) -> mapped correctly
#   19. build-state.sh: session_end with unrecognized status -> falls back to "completed"
#   20. Projector round-trip byte-identity (delete + re-project twice -> identical bytes)
#   21. Projector preserves ## Decisions Log / ## Phase Flags / ## Checkpoint
#   22. AC-5: projected state.md (status running, matching branch) satisfies
#       hook-dispatch-on-pr-create.sh Source 1 -> dispatch fires
#   22b. AC-5 negative: projected state.md (status completed, terminal) does
#        NOT satisfy Source 1 -> no dispatch (falls through / fail-closed)
#   23. AC-2: committed fixture (loaded from disk via `<` redirection, NOT
#       make_payload()) carrying the FULL real SubagentStop field set —
#       session_id, transcript_path, cwd, permission_mode, agent_id,
#       agent_type, effort, hook_event_name, stop_hook_active,
#       agent_transcript_path, last_assistant_message, background_tasks,
#       session_crons — and explicitly no `result_block` key -> emitter
#       still exits 0, writes exactly one correct event, and copies only the
#       fields it actually documents (extra real-world fields are ignored,
#       not merely present-but-unused)
#
# --- PR #116 review round (Findings 1-4) ---
#   24. build-state.sh: multi-task ordering — session_end followed by a
#       LATER subtask_complete reads as running/EXECUTE, not completed
#       (Finding 1, second half)
#   25. build-state.sh: unrecognized ## Session keys (task_id,
#       self_heal_resume_count) survive projection verbatim, stable order
#       across repeats (Finding 4)
#   26. build-state.sh: permissions preserved — 644 stays 644 (Finding 3)
#   27. build-state.sh: permissions preserved — 600 stays 600 (Finding 3)
#   28. build-state.sh: lock contention — a concurrent (fresh, non-stale)
#       lock holder makes this invocation skip safely, exit 0, leave
#       state.md untouched (Finding 2)
#   29. build-state.sh: a STALE lock (age >= 60s) is aged out and stolen —
#       no permanent wedge (Finding 2)
#   30. build-state.sh: the lock is released on the normal exit path
#       (Finding 2)
#   31. reproject-state-on-terminal.sh: fast no-op when no session_end is
#       in the log yet (Finding 1 hook)
#   32. reproject-state-on-terminal.sh: fast no-op when status is already
#       terminal (Finding 1 hook)
#   33. reproject-state-on-terminal.sh: THE FIX — mechanically re-projects a
#       session_end appended with no loomwright:worker SubagentStop
#       afterward (the production miss this whole finding is about)
#   34. reproject-state-on-terminal.sh: no-op, no side effects, when
#       state.md does not exist at all
#
# --- Run ownership + session close-out (2026-09-05 brief) ---
#   35. emitter: RUN OWNERSHIP GATE (loom_log_owner) — owner joins (AC-1);
#       foreign session lands in <foreign>.jsonl with the owned log's line
#       COUNT unchanged (AC-2); absent / empty / unreadable / no-cc_session_id
#       first line each ADOPT, asserted separately (AC-3); a functionally
#       broken jq exits 0 and ADOPTS (AC-8)
#   36. emitter: agent identity — PAYLOAD ONLY: a set LOOMWRIGHT_AGENT_TYPE is
#       IGNORED (never invented), a payload-supplied agent_type IS carried
#       through (positive control), key ABSENT when the payload has none
#       (has("agent_type")==false, not "" and not null) (AC-7)
#   37. build-state.sh: staleness backstop (LOOMWRIGHT_STALE_RUN_SECONDS) —
#       fresh owner line stays running (control), stale owner line reads
#       `failed`, a stale OWNER line with FRESH FOREIGN lines still reads
#       `failed`, and a non-integer threshold falls back to the default
#       instead of tripping `set -u` arithmetic (AC-6)
#   38. build-state.sh: the PRE-FIRST-EVENT window — with the run-creation seed
#       (`<run_id>.owner`) a run stranded before any log exists reaches `failed`
#       (38a), while a live one is left byte-identical, phase included (38b),
#       and with no seed nothing happens at all (38c); the branch refuses a
#       mismatched run id, a terminal status, an absent state.md and a malformed
#       `started_at` (38d-g), and the seed's owner beats a fresh FOREIGN first
#       log line for the age measurement (38h) without making every log-bearing
#       run read stale (38i)
#   39. reproject-state-on-terminal.sh: the arm that reaches a run stranded with
#       NO log — the only path by which a run whose terminal was KILLED before
#       its first event ever leaves `running` — plus its fresh-seed and
#       no-seed controls
#   40. emitter: agent_scope - WHICH THREAD, never WHICH ROLE. Session-named
#       transcript => "main" (40a); subagents/agent-<agent_id>.jsonl =>
#       "subagent" (40b); a path matching neither => key ABSENT (40c);
#       ANTI-VACUITY (40d): an agent_transcript_path naming a DIFFERENT agent
#       => ABSENT, never falling through to "main". Byte-parallel with
#       test-token-ledger.sh case 20 - the two emitters must not diverge; 40e
#       asserts that byte-parallelism directly, comparing the block extracted
#       from each file rather than trusting the prose that claims it; 40f pins
#       the arm the doc got wrong - a session-named transcript with NO agent_id
#       still records "main", because agent_id gates the subagent arm alone
#
# EXIT: 0 on full pass, 1 on any failed assertion.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
EMITTER="$SCRIPT_DIR/emit-progress-event.sh"
PROJECTOR="$SCRIPT_DIR/build-state.sh"
LEDGER="$SCRIPT_DIR/emit-token-ledger.sh"
DISPATCH_WRAPPER="$SCRIPT_DIR/hook-dispatch-on-pr-create.sh"
REPROJECT_HOOK="$SCRIPT_DIR/reproject-state-on-terminal.sh"
PR_FIXTURE="$SCRIPT_DIR/fixtures/posttooluse-gh-pr-create.json"
FIXDIR="$SCRIPT_DIR/progress-event-fixtures"
FULL_FIXTURE="$FIXDIR/subagentstop-full.json"

for f in "$EMITTER" "$PROJECTOR" "$LEDGER" "$DISPATCH_WRAPPER" "$REPROJECT_HOOK" "$PR_FIXTURE" "$FULL_FIXTURE"; do
  if [ ! -e "$f" ]; then
    echo "FATAL  required file not found: $f" >&2
    exit 1
  fi
done
for c in python3 jq git bash; do
  if ! command -v "$c" >/dev/null 2>&1; then
    echo "FATAL  $c required to run this suite" >&2
    exit 1
  fi
done

PASS_COUNT=0
FAIL_COUNT=0
ok() { echo "  ok: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
no() { echo "  FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then ok "$label"; else no "$label  expected='$expected' actual='$actual'"; fi
}

# Snapshot real .supervisor/logs — must be untouched by this suite.
REAL_LOGS="$REPO_ROOT/.supervisor/logs"
snapshot_real() {
  if [ -d "$REAL_LOGS" ]; then
    find "$REAL_LOGS" -type f 2>/dev/null | sort | cksum
  else
    echo "logs:ABSENT"
  fi
}
REAL_BEFORE="$(snapshot_real)"

REALBASH="$(command -v bash)"
PAYLOAD_DIR="$(mktemp -d)"
CLEANUP_DIRS=("$PAYLOAD_DIR")
CLEANUP_WORKTREES=()  # "repo_root|worktree_path" pairs
cleanup() {
  local wt
  for wt in "${CLEANUP_WORKTREES[@]:-}"; do
    [ -n "$wt" ] || continue
    local repo="${wt%%|*}" path="${wt#*|}"
    git -C "$repo" worktree remove --force "$path" >/dev/null 2>&1 || true
  done
  local d
  for d in "${CLEANUP_DIRS[@]:-}"; do
    [ -n "$d" ] || continue
    chmod -R u+rwx "$d" 2>/dev/null || true
    rm -rf "$d" 2>/dev/null || true
  done
}
trap cleanup EXIT INT TERM

# ---- helpers ------------------------------------------------------------

# init_repo — creates a fresh git repo (with one commit, branch $1) and
# echoes its absolute path. Registered for cleanup.
init_repo() {
  local branch="${1:-feature/progress-state-test}"
  local d; d="$(mktemp -d)"
  # Canonicalize (pwd -P) immediately: on macOS /tmp and $TMPDIR resolve
  # through a /private symlink, so a raw mktemp path does NOT byte-match
  # what `git -C <path> rev-parse --show-toplevel` reports. Both SUTs derive
  # their own root via git internally (always self-consistent in real use);
  # this canonicalization is ONLY so the TEST HARNESS's own pre-resolved
  # $REPO variables agree with the SUT's git-derived values for assertions.
  d="$(cd "$d" && pwd -P)"
  CLEANUP_DIRS+=("$d")
  ( cd "$d" && git init -q . \
      && git config user.email test@example.com \
      && git config user.name test \
      && echo seed > seed.txt \
      && git add seed.txt \
      && git commit -qm init \
      && git branch -M "$branch" ) >/dev/null 2>&1
  printf '%s' "$d"
}

# A curated, EXCLUSIVE PATH so `command -v <tool>` can be made to genuinely
# fail for a specific tool without disturbing every other tool the SUT
# needs (this machine colocates python3/jq/git/sed/etc in the same real
# bin dir, so a directory-level PATH edit would break unrelated tools).
CURATED_TOOLS="cat git sed tr python3 mkdir date dirname jq mktemp awk mv rm wc head bash tail stat chmod rmdir touch"
build_curated_path() {
  # Usage: build_curated_path <space-separated excluded tool names>
  local exclude=" ${1:-} "
  local dir; dir="$(mktemp -d)"
  CLEANUP_DIRS+=("$dir")
  local t real
  for t in $CURATED_TOOLS; do
    case "$exclude" in
      *" $t "*) continue ;;
    esac
    real="$(command -v "$t" 2>/dev/null || true)"
    [ -n "$real" ] || continue
    ln -sf "$real" "$dir/$t" 2>/dev/null || true
  done
  printf '%s' "$dir"
}

# run_emitter <workdir> <payload-file-or--empty> [extra PATH exclusions]
# LOOMWRIGHT_AGENT_TYPE is UNSET here so a developer export cannot supply the
# field case 36c asserts is absent. This is a SCRUB, never a default — case 36a
# sets the var explicitly through run_emitter_agent to prove it is IGNORED.
# scripts_copy — a private, cleanup-registered copy of this scripts directory; prints its path.
# A case that needs a sibling MISSING or STUBBED (41d, 42d-g) mutates the COPY and runs the
# copy's emitter (`EMITTER="$copy/emit-progress-event.sh" run_emitter …` — the emitter resolves
# its siblings from its own location). NEVER rename or overwrite the tracked file itself: the
# suite runs tests concurrently (run-self-tests.sh), and a tracked result_block_parser.py hidden
# for even one emitter run made every validator another test was driving at that moment fail
# SAFE (`{}`) — test-result-validators.sh went red only under parallelism. The same window would
# also silently disable a developer's live hooks in this checkout.
scripts_copy() {
  local d; d="$(mktemp -d)" || return 1
  CLEANUP_DIRS+=("$d")
  cp -R "$SCRIPT_DIR/." "$d/" && rm -rf "$d/__pycache__" && printf '%s\n' "$d"
}

run_emitter() {
  local wd="$1" payload="$2" exclude="${3:-}"
  local path; path="$(build_curated_path "$exclude")"
  local out rc
  if [ "$payload" = "--empty" ]; then
    out="$( cd "$wd" && unset LOOMWRIGHT_AGENT_TYPE && PATH="$path" "$REALBASH" "$EMITTER" </dev/null 2>&1 )"
  else
    out="$( cd "$wd" && unset LOOMWRIGHT_AGENT_TYPE && PATH="$path" "$REALBASH" "$EMITTER" < "$payload" 2>&1 )"
  fi
  rc=$?
  printf '%s\n' "$out"
  printf 'RC=%s\n' "$rc"
}

# run_emitter_agent <workdir> <payload-file> <LOOMWRIGHT_AGENT_TYPE value>
# Same contract as run_emitter, with the agent-type env var set EXPLICITLY by
# the calling case (36a/36b) — which assert the SUT IGNORES it. Mirrors
# test-token-ledger.sh run_sut_agent.
run_emitter_agent() {
  local wd="$1" payload="$2" atv="$3"
  local path; path="$(build_curated_path "")"
  local out rc
  out="$( cd "$wd" && PATH="$path" LOOMWRIGHT_AGENT_TYPE="$atv" "$REALBASH" "$EMITTER" < "$payload" 2>&1 )"
  rc=$?
  printf '%s\n' "$out"
  printf 'RC=%s\n' "$rc"
}

# run_emitter_brokenjq <workdir> <payload-file>
# jq is PRESENT and EXECUTABLE on PATH but always fails — the case
# `command -v jq` structurally cannot detect, and the reason the SUT probes jq
# functionally (AC-8).
run_emitter_brokenjq() {
  local wd="$1" payload="$2"
  local path; path="$(build_curated_path "jq")"
  printf '#!/bin/sh\nexit 1\n' > "$path/jq"
  chmod +x "$path/jq"
  local out rc
  out="$( cd "$wd" && unset LOOMWRIGHT_AGENT_TYPE && PATH="$path" "$REALBASH" "$EMITTER" < "$payload" 2>&1 )"
  rc=$?
  printf '%s\n' "$out"
  printf 'RC=%s\n' "$rc"
}

get_rc() { printf '%s\n' "$1" | grep '^RC=' | tail -1 | cut -d= -f2; }

logs_snapshot() {
  local wd="$1"
  find "$wd/.supervisor/logs" -type f 2>/dev/null | sort | cksum
}

make_payload() {
  # Usage: make_payload <file> <session_id> <agent_type> <agent_id>
  local file="$1" sid="$2" atype="$3" aid="$4"
  jq -n --arg sid "$sid" --arg at "$atype" --arg aid "$aid" '{
    session_id: $sid,
    agent_id: $aid,
    agent_type: $at,
    hook_event_name: "SubagentStop",
    transcript_path: "/nonexistent/session.jsonl",
    agent_transcript_path: "/nonexistent/agent.jsonl",
    last_assistant_message: "## WORKER_RESULT\n- status: completed\n"
  }' > "$file"
}

echo "== 0. Step 0 — empirical worktree/branch hazard assertion =="
REPO0="$(init_repo "main")"
WT0="$REPO0-detached-wt"
git -C "$REPO0" worktree add -q --detach "$WT0" >/dev/null 2>&1
CLEANUP_WORKTREES+=("$REPO0|$WT0")
MAIN_VIA_PORCELAIN="$(cd "$WT0" && git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')"
BRANCH_VIA_NAIVE="$(cd "$WT0" && git branch --show-current 2>/dev/null || true)"
assert_eq "step0 porcelain resolves the MAIN checkout from inside the worktree" "$REPO0" "$MAIN_VIA_PORCELAIN"
assert_eq "step0 naive 'git branch --show-current' is EMPTY in a detached worktree (the hazard)" "" "$BRANCH_VIA_NAIVE"
if [ ! -d "$WT0/.supervisor" ]; then
  ok "step0 the detached worktree itself has no .supervisor/ (confirms anchoring must NOT use \$PWD)"
else
  no "step0 unexpectedly found .supervisor/ inside the worktree"
fi

echo "== 1. emitter: empty stdin -> exit 0, no log =="
REPO1="$(init_repo)"
BEFORE1="$(logs_snapshot "$REPO1")"
OUT1="$(run_emitter "$REPO1" --empty)"
assert_eq "case1 exit 0" "0" "$(get_rc "$OUT1")"
assert_eq "case1 no new log files" "$BEFORE1" "$(logs_snapshot "$REPO1")"

echo "== 2. emitter: malformed JSON stdin -> exit 0, no log =="
REPO2="$(init_repo)"
BAD2="$PAYLOAD_DIR/bad2.json"
printf 'not { valid json' > "$BAD2"
BEFORE2="$(logs_snapshot "$REPO2")"
OUT2="$(run_emitter "$REPO2" "$BAD2")"
assert_eq "case2 exit 0" "0" "$(get_rc "$OUT2")"
assert_eq "case2 no new log files" "$BEFORE2" "$(logs_snapshot "$REPO2")"

echo "== 3. emitter: missing session_id (no state.md) -> exit 0, no log =="
REPO3="$(init_repo)"
NOSID3="$PAYLOAD_DIR/nosid3.json"
jq -n '{agent_type:"loomwright:worker", agent_id:"a1", hook_event_name:"SubagentStop"}' > "$NOSID3"
BEFORE3="$(logs_snapshot "$REPO3")"
OUT3="$(run_emitter "$REPO3" "$NOSID3")"
assert_eq "case3 exit 0" "0" "$(get_rc "$OUT3")"
assert_eq "case3 no new log files" "$BEFORE3" "$(logs_snapshot "$REPO3")"

echo "== 4. emitter: missing python3 -> exit 0, no log =="
REPO4="$(init_repo)"
P4="$PAYLOAD_DIR/p4.json"
make_payload "$P4" "sid-case4" "loomwright:worker" "a4"
BEFORE4="$(logs_snapshot "$REPO4")"
OUT4="$(run_emitter "$REPO4" "$P4" "python3")"
assert_eq "case4 exit 0" "0" "$(get_rc "$OUT4")"
assert_eq "case4 no new log files (python3 absent)" "$BEFORE4" "$(logs_snapshot "$REPO4")"

echo "== 5. emitter: missing jq -> exit 0, no log =="
REPO5="$(init_repo)"
P5="$PAYLOAD_DIR/p5.json"
make_payload "$P5" "sid-case5" "loomwright:worker" "a5"
BEFORE5="$(logs_snapshot "$REPO5")"
OUT5="$(run_emitter "$REPO5" "$P5" "jq")"
assert_eq "case5 exit 0" "0" "$(get_rc "$OUT5")"
assert_eq "case5 no new log files (jq absent)" "$BEFORE5" "$(logs_snapshot "$REPO5")"

echo "== 5b. emitter: missing git -> exit 0, no log, no .supervisor/ side effects =="
REPO5B="$(init_repo)"
P5B="$PAYLOAD_DIR/p5b.json"
make_payload "$P5B" "sid-case5b" "loomwright:worker" "a5b"
BEFORE5B="$(logs_snapshot "$REPO5B")"
OUT5B="$(run_emitter "$REPO5B" "$P5B" "git")"
assert_eq "case5b exit 0" "0" "$(get_rc "$OUT5B")"
assert_eq "case5b no new log files (git absent)" "$BEFORE5B" "$(logs_snapshot "$REPO5B")"
if [ -d "$REPO5B/.supervisor" ]; then
  no "case5b unexpectedly created .supervisor/ despite git being absent"
else
  ok "case5b no .supervisor/ side effects (git absent)"
fi

echo "== 6. emitter: not-a-git-repo cwd -> exit 0, no log anywhere =="
NOGIT6="$(mktemp -d)"
CLEANUP_DIRS+=("$NOGIT6")
P6="$PAYLOAD_DIR/p6.json"
make_payload "$P6" "sid-case6" "loomwright:worker" "a6"
OUT6="$(run_emitter "$NOGIT6" "$P6")"
assert_eq "case6 exit 0" "0" "$(get_rc "$OUT6")"
if [ -d "$NOGIT6/.supervisor" ]; then
  no "case6 unexpectedly created .supervisor/ in a non-git cwd"
else
  ok "case6 no .supervisor/ created in a non-git cwd"
fi

echo "== 7. emitter: mismatched worktree cross-check -> exit 0, no log =="
REPO7="$(init_repo)"
FAKEGITDIR7="$(mktemp -d)"
CLEANUP_DIRS+=("$FAKEGITDIR7")
cat > "$FAKEGITDIR7/git" <<EOF
#!/usr/bin/env bash
if [ "\$1 \$2 \$3" = "worktree list --porcelain" ]; then
  echo "worktree $REPO7"
  exit 0
fi
case "\$*" in
  "-C $REPO7 rev-parse --path-format=absolute --show-toplevel")
    echo "/deliberately/mismatched/root"
    exit 0
    ;;
esac
exit 1
EOF
chmod +x "$FAKEGITDIR7/git"
CURATED7="$(build_curated_path "git")"
PATH7="$FAKEGITDIR7:$CURATED7"
P7="$PAYLOAD_DIR/p7.json"
make_payload "$P7" "sid-case7" "loomwright:worker" "a7"
BEFORE7="$(logs_snapshot "$REPO7")"
OUT7="$( cd "$REPO7" && PATH="$PATH7" "$REALBASH" "$EMITTER" < "$P7" 2>&1 )"
RC7=$?
assert_eq "case7 exit 0" "0" "$RC7"
assert_eq "case7 no new log files (mismatched cross-check)" "$BEFORE7" "$(logs_snapshot "$REPO7")"

echo "== 8. emitter: unwritable log dir -> exit 0, no log =="
REPO8="$(init_repo)"
mkdir -p "$REPO8/.supervisor"
chmod 555 "$REPO8/.supervisor"
P8="$PAYLOAD_DIR/p8.json"
make_payload "$P8" "sid-case8" "loomwright:worker" "a8"
OUT8="$(run_emitter "$REPO8" "$P8")"
RC8="$(get_rc "$OUT8")"
chmod 755 "$REPO8/.supervisor"
assert_eq "case8 exit 0" "0" "$RC8"
if [ -f "$REPO8/.supervisor/logs/sid-case8.jsonl" ]; then
  no "case8 unexpectedly wrote a log despite unwritable dir"
else
  ok "case8 no log written (unwritable log dir)"
fi

echo "== 9. emitter: one-event-per-invocation =="
REPO9="$(init_repo)"
P9A="$PAYLOAD_DIR/p9a.json"; P9B="$PAYLOAD_DIR/p9b.json"
make_payload "$P9A" "sid-case9" "loomwright:worker" "a9-first"
make_payload "$P9B" "sid-case9" "loomwright:worker" "a9-second"
OUT9A="$(run_emitter "$REPO9" "$P9A")"
assert_eq "case9 first call exit 0" "0" "$(get_rc "$OUT9A")"
OUT9B="$(run_emitter "$REPO9" "$P9B")"
assert_eq "case9 second call exit 0" "0" "$(get_rc "$OUT9B")"
LOG9="$REPO9/.supervisor/logs/sid-case9.jsonl"
LINES9="$(wc -l < "$LOG9" 2>/dev/null | tr -d '[:space:]')"
assert_eq "case9 exactly one line per invocation (2 calls -> 2 lines)" "2" "$LINES9"
assert_eq "case9 line1 event" "subtask_complete" "$(sed -n 1p "$LOG9" | jq -r '.event')"
assert_eq "case9 line2 agent_id" "a9-second" "$(sed -n 2p "$LOG9" | jq -r '.agent_id')"

echo "== 10. emitter: idempotency on repeated identical payload =="
REPO10="$(init_repo)"
P10="$PAYLOAD_DIR/p10.json"
make_payload "$P10" "sid-case10" "loomwright:worker" "a10"
for i in 1 2 3; do
  OUT10="$(run_emitter "$REPO10" "$P10")"
  RC10="$(get_rc "$OUT10")"
  if [ "$RC10" != "0" ]; then no "case10 call $i not exit 0 (rc=$RC10)"; fi
done
ok "case10 three identical calls all exit 0"
LOG10="$REPO10/.supervisor/logs/sid-case10.jsonl"
LINES10="$(wc -l < "$LOG10" 2>/dev/null | tr -d '[:space:]')"
assert_eq "case10 log grows by exactly one line per identical call (3 calls -> 3 lines)" "3" "$LINES10"
# Projector must still be stable/correct after repeated identical events.
bash "$PROJECTOR" "sid-case10" "$REPO10" >/dev/null 2>&1
assert_eq "case10 projected status stable after repeats" "running" "$(sed -nE 's/^- status:[[:space:]]*//p' "$REPO10/.supervisor/state.md")"

echo "== 11. Parallel-Path: worktree cwd (subtask branch) -> event lands in MAIN log with SESSION branch =="
REPO11="$(init_repo "feature/session-branch-11")"
# Bootstrap an ACTIVE session (state.md running) so subsequent worktree-cwd
# invocations resolve to the SAME plugin session id, matching real usage.
P11SEED="$PAYLOAD_DIR/p11seed.json"
make_payload "$P11SEED" "sid-case11" "loomwright:worker" "a11-seed"
run_emitter "$REPO11" "$P11SEED" >/dev/null
WT11="$REPO11-subtask-wt"
git -C "$REPO11" worktree add -q -b subtask/case11-a "$WT11" >/dev/null 2>&1
CLEANUP_WORKTREES+=("$REPO11|$WT11")
# WT11 stands for a Supervisor worker worktree, so it is linked to its run the way
# Execute Manager links one at creation (run-root.sh mark); an unmarked linked
# worktree is its own run root (test-run-root.sh covers that case).
if bash "$SCRIPT_DIR/run-root.sh" mark "$WT11" "$REPO11" >/dev/null 2>&1; then
  ok "case11 PREMISE: the subtask worktree is marked with its run root"
else
  no "case11 PREMISE: run-root.sh mark failed for the subtask worktree"
fi
P11="$PAYLOAD_DIR/p11.json"
# SAME cc session id as the seed above, deliberately: the seed OPENED the log,
# so it is the recorded owner, and the real Parallel Path fires every worktree
# SubagentStop from that one Claude session. This case's subject is worktree
# ANCHORING (main-checkout log + SESSION branch), which is orthogonal to run
# ownership — carrying a foreign id here would silently convert it into an
# ownership test. Ownership itself is asserted separately in case 35.
make_payload "$P11" "sid-case11" "loomwright:worker" "a11-from-worktree"
OUT11="$(run_emitter "$WT11" "$P11")"
assert_eq "case11 exit 0" "0" "$(get_rc "$OUT11")"
if [ -d "$WT11/.supervisor" ]; then
  no "case11 unexpectedly created .supervisor/ inside the subtask worktree"
else
  ok "case11 no .supervisor/ created inside the subtask worktree"
fi
LOG11="$REPO11/.supervisor/logs/sid-case11.jsonl"
if [ -f "$LOG11" ]; then ok "case11 event landed in the MAIN checkout's log"; else no "case11 main-checkout log missing"; fi
LASTLINE11="$(tail -1 "$LOG11" 2>/dev/null)"
assert_eq "case11 event branch is the SESSION (main) branch, not the subtask branch" \
  "feature/session-branch-11" "$(printf '%s' "$LASTLINE11" | jq -r '.branch // empty')"
assert_eq "case11 event agent_id from the worktree-cwd call" "a11-from-worktree" "$(printf '%s' "$LASTLINE11" | jq -r '.agent_id')"

echo "== 12. AC-6: worktree-cwd token_ledger emission lands in the SAME log file =="
TRANSCRIPT12="$PAYLOAD_DIR/transcript12.jsonl"
printf 'ABCDEFGHIJ' > "$TRANSCRIPT12"   # 10 bytes
P12="$PAYLOAD_DIR/p12.json"
# Same-owner id for the same reason as case 11 — the subject here is the log
# FILE the ledger lands in, not who may join the run.
jq -n --arg tp "$TRANSCRIPT12" '{
  session_id: "sid-case11",
  agent_type: "loomwright:code-reviewer",
  agent_id: "a12-reviewer",
  agent_transcript_path: $tp
}' > "$P12"
OUT12="$( cd "$WT11" && "$REALBASH" "$LEDGER" < "$P12" 2>&1 )"
RC12=$?
assert_eq "case12 ledger exit 0 from worktree cwd" "0" "$RC12"
if [ -f "$LOG11" ]; then
  LEDGERLINE12="$(tail -1 "$LOG11")"
  assert_eq "case12 token_ledger event landed in the SAME main-checkout log" \
    "token_ledger" "$(printf '%s' "$LEDGERLINE12" | jq -r '.event')"
  assert_eq "case12 token_ledger transcript bytes" "10" "$(printf '%s' "$LEDGERLINE12" | jq -r '.token_proxy_transcript_bytes')"
else
  no "case12 main-checkout log missing"
fi

echo "== 13. build-state.sh: missing jq -> exit 0, no state.md =="
REPO13="$(init_repo)"
mkdir -p "$REPO13/.supervisor/logs"
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case13"}' > "$REPO13/.supervisor/logs/sid-case13.jsonl"
CURATED13="$(build_curated_path "jq")"
OUT13="$( cd "$REPO13" && PATH="$CURATED13" "$REALBASH" "$PROJECTOR" "sid-case13" 2>&1 )"
RC13=$?
assert_eq "case13 exit 0" "0" "$RC13"
if [ -f "$REPO13/.supervisor/state.md" ]; then
  no "case13 unexpectedly wrote state.md despite missing jq"
else
  ok "case13 no state.md written (jq absent)"
fi

echo "== 14. build-state.sh: absent/empty log -> no state.md written at all =="
REPO14="$(init_repo)"
OUT14A="$(bash "$PROJECTOR" "sid-case14-absent" "$REPO14" 2>&1)"
RC14A=$?
assert_eq "case14a exit 0 (absent log)" "0" "$RC14A"
[ -f "$REPO14/.supervisor/state.md" ] && no "case14a wrote state.md despite absent log" || ok "case14a no state.md (absent log)"
mkdir -p "$REPO14/.supervisor/logs"
: > "$REPO14/.supervisor/logs/sid-case14-empty.jsonl"
OUT14B="$(bash "$PROJECTOR" "sid-case14-empty" "$REPO14" 2>&1)"
RC14B=$?
assert_eq "case14b exit 0 (empty log)" "0" "$RC14B"
[ -f "$REPO14/.supervisor/state.md" ] && no "case14b wrote state.md despite empty log" || ok "case14b no state.md (empty log)"

echo "== 15. build-state.sh: subtask_complete-only -> status running / phase EXECUTE =="
REPO15="$(init_repo "feature/case15")"
mkdir -p "$REPO15/.supervisor/logs"
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case15"}' > "$REPO15/.supervisor/logs/sid-case15.jsonl"
bash "$PROJECTOR" "sid-case15" "$REPO15" >/dev/null 2>&1
S15="$REPO15/.supervisor/state.md"
[ -f "$S15" ] && ok "case15 state.md written" || no "case15 state.md missing"
assert_eq "case15 status" "running" "$(sed -nE 's/^- status:[[:space:]]*//p' "$S15")"
assert_eq "case15 phase" "EXECUTE" "$(sed -nE 's/^- phase:[[:space:]]*//p' "$S15")"
assert_eq "case15 session_id" "sid-case15" "$(sed -nE 's/^- session_id:[[:space:]]*//p' "$S15")"
assert_eq "case15 branch" "feature/case15" "$(sed -nE 's/^- branch:[[:space:]]*//p' "$S15")"

echo "== 16/17/18. build-state.sh: session_end status mapping =="
for pair in "completed:completed" "completed_with_escalation:completed_with_escalation" "failed:failed"; do
  raw="${pair%%:*}"; expect="${pair#*:}"
  REPOX="$(init_repo "feature/case-$raw")"
  mkdir -p "$REPOX/.supervisor/logs"
  {
    echo "{\"event\":\"subtask_complete\",\"type\":\"subtask_complete\",\"session_id\":\"sid-$raw\"}"
    echo "{\"event\":\"session_end\",\"type\":\"session_end\",\"session_id\":\"sid-$raw\",\"status\":\"$raw\"}"
  } > "$REPOX/.supervisor/logs/sid-$raw.jsonl"
  bash "$PROJECTOR" "sid-$raw" "$REPOX" >/dev/null 2>&1
  SX="$REPOX/.supervisor/state.md"
  assert_eq "session_end($raw) status" "$expect" "$(sed -nE 's/^- status:[[:space:]]*//p' "$SX")"
  assert_eq "session_end($raw) phase" "LOOP" "$(sed -nE 's/^- phase:[[:space:]]*//p' "$SX")"
done

echo "== 19. build-state.sh: session_end with unrecognized status -> falls back to 'completed' =="
REPO19="$(init_repo "feature/case19")"
mkdir -p "$REPO19/.supervisor/logs"
{
  echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case19"}'
  echo '{"event":"session_end","type":"session_end","session_id":"sid-case19","status":"bogus_status"}'
} > "$REPO19/.supervisor/logs/sid-case19.jsonl"
bash "$PROJECTOR" "sid-case19" "$REPO19" >/dev/null 2>&1
S19="$REPO19/.supervisor/state.md"
assert_eq "case19 status falls back to completed" "completed" "$(sed -nE 's/^- status:[[:space:]]*//p' "$S19")"
assert_eq "case19 phase" "LOOP" "$(sed -nE 's/^- phase:[[:space:]]*//p' "$S19")"

echo "== 20. Projector round-trip byte-identity =="
REPO20="$(init_repo "feature/case20")"
mkdir -p "$REPO20/.supervisor/logs"
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case20"}' > "$REPO20/.supervisor/logs/sid-case20.jsonl"
bash "$PROJECTOR" "sid-case20" "$REPO20" >/dev/null 2>&1
CONTENT20A="$(cat "$REPO20/.supervisor/state.md")"
rm -f "$REPO20/.supervisor/state.md"
bash "$PROJECTOR" "sid-case20" "$REPO20" >/dev/null 2>&1
CONTENT20B="$(cat "$REPO20/.supervisor/state.md")"
assert_eq "case20 round-trip byte-identical ## Session projection" "$CONTENT20A" "$CONTENT20B"

echo "== 21. Projector preserves ## Decisions Log / ## Phase Flags / ## Checkpoint =="
REPO21="$(init_repo "feature/case21")"
mkdir -p "$REPO21/.supervisor/logs"
cat > "$REPO21/.supervisor/state.md" <<'EOF'
# Supervisor State

## Config
- max_workers: 1
- mode: sequential

## Session
- session_id: STALE-OLD-ID
- task_id: old-task
- branch: feature/old-stale-branch
- phase: ACQUIRE
- status: running

## Decisions Log
| # | Phase | Decision | Rationale |
| 1 | ACQUIRE | did a thing | because reasons |

## Phase Flags
- **base_mismatch_detected**: true

## Checkpoint
- last_checkpoint: 2026-07-28T00:00:00Z
- resume_command: /supervisor --continue task: old-task
- completed_phases: [INIT, ACQUIRE]
- current_phase: ACQUIRE
- subtask_progress: 0/1
EOF
DECISIONS_BEFORE="$(sed -n '/^## Decisions Log/,/^## Phase Flags/p' "$REPO21/.supervisor/state.md")"
FLAGS_BEFORE="$(sed -n '/^## Phase Flags/,/^## Checkpoint/p' "$REPO21/.supervisor/state.md")"
CHECKPOINT_BEFORE="$(sed -n '/^## Checkpoint/,$p' "$REPO21/.supervisor/state.md")"
CONFIG_BEFORE="$(sed -n '/^## Config/,/^## Session/p' "$REPO21/.supervisor/state.md")"
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case21"}' > "$REPO21/.supervisor/logs/sid-case21.jsonl"
bash "$PROJECTOR" "sid-case21" "$REPO21" >/dev/null 2>&1
S21="$REPO21/.supervisor/state.md"
DECISIONS_AFTER="$(sed -n '/^## Decisions Log/,/^## Phase Flags/p' "$S21")"
FLAGS_AFTER="$(sed -n '/^## Phase Flags/,/^## Checkpoint/p' "$S21")"
CHECKPOINT_AFTER="$(sed -n '/^## Checkpoint/,$p' "$S21")"
CONFIG_AFTER="$(sed -n '/^## Config/,/^## Session/p' "$S21")"
assert_eq "case21 Decisions Log preserved" "$DECISIONS_BEFORE" "$DECISIONS_AFTER"
assert_eq "case21 Phase Flags preserved" "$FLAGS_BEFORE" "$FLAGS_AFTER"
assert_eq "case21 Checkpoint preserved" "$CHECKPOINT_BEFORE" "$CHECKPOINT_AFTER"
assert_eq "case21 Config preserved (untouched, unrelated section)" "$CONFIG_BEFORE" "$CONFIG_AFTER"
# The ## Session block itself MUST have been replaced (stale id/task_id gone).
if grep -q "STALE-OLD-ID" < <(printf '%s' "$(sed -n '/^## Session/,/^## Decisions Log/p' "$S21")"); then
  no "case21 stale ## Session content was NOT replaced"
else
  ok "case21 ## Session block was replaced (stale content gone)"
fi
assert_eq "case21 new session_id" "sid-case21" "$(sed -nE 's/^- session_id:[[:space:]]*//p' "$S21")"
assert_eq "case21 new status" "running" "$(sed -nE 's/^- status:[[:space:]]*//p' "$S21")"
# task_id is NOT re-derived (not in scope's derivation table) but per the
# PR #116 review Finding 4 fix, non-derived `- key:` lines already in the
# block ARE now preserved verbatim (the projector owns exactly
# session_id/branch/status/phase, not the whole block).
assert_eq "case21 non-derived task_id line PRESERVED verbatim" "- task_id: old-task" "$(grep -m1 '^- task_id:' "$S21")"

echo "== 22. AC-5: projected state.md (running, matching branch) satisfies hook-dispatch Source 1 =="
REPO22="$(init_repo "feature/example")"
mkdir -p "$REPO22/.supervisor/logs"
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case22"}' > "$REPO22/.supervisor/logs/sid-case22.jsonl"
bash "$PROJECTOR" "sid-case22" "$REPO22" >/dev/null 2>&1
mkdir -p "$REPO22/.supervisor/jobs/in-progress"
printf 'dummy job\n' > "$REPO22/.supervisor/jobs/in-progress/job.md"
DISPATCH_OUT="$( cd "$REPO22" && LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1 \
    LOOMWRIGHT_HOOK_CURRENT_BRANCH="feature/example" \
    bash "$DISPATCH_WRAPPER" < "$PR_FIXTURE" 2>/dev/null )"
DISPATCH_RC=$?
assert_eq "case22 dispatch wrapper exit 0" "0" "$DISPATCH_RC"
MARKER_COUNT22="$(ls -1 "$REPO22/.supervisor/review-dispatch" 2>/dev/null | grep -c . || true)"
assert_eq "case22 exactly one dispatch marker (Source 1 authorized)" "1" "$MARKER_COUNT22"
if grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$DISPATCH_OUT"); then
  ok "case22 DRY_RUN_DISPATCH observed — Source 1 authorized on the projected state.md"
else
  no "case22 no DRY_RUN_DISPATCH observed"
fi

echo "== 22b. AC-5 negative: projected state.md (terminal status) does NOT authorize Source 1 =="
REPO22B="$(init_repo "feature/example")"
mkdir -p "$REPO22B/.supervisor/logs"
{
  echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case22b"}'
  echo '{"event":"session_end","type":"session_end","session_id":"sid-case22b","status":"completed"}'
} > "$REPO22B/.supervisor/logs/sid-case22b.jsonl"
bash "$PROJECTOR" "sid-case22b" "$REPO22B" >/dev/null 2>&1
mkdir -p "$REPO22B/.supervisor/jobs/in-progress"
printf 'dummy job\n' > "$REPO22B/.supervisor/jobs/in-progress/job.md"
DISPATCH_OUT_B="$( cd "$REPO22B" && LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1 \
    LOOMWRIGHT_HOOK_CURRENT_BRANCH="feature/example" \
    bash "$DISPATCH_WRAPPER" < "$PR_FIXTURE" 2>/dev/null )"
DISPATCH_RC_B=$?
assert_eq "case22b dispatch wrapper exit 0" "0" "$DISPATCH_RC_B"
MARKER_COUNT22B="$(ls -1 "$REPO22B/.supervisor/review-dispatch" 2>/dev/null | grep -c . || true)"
assert_eq "case22b zero dispatch markers (terminal status correctly fails closed)" "0" "$MARKER_COUNT22B"

echo "== 23. AC-2: committed fixture (loaded via '<' redirection) -> full real field set, no result_block =="
REPO23="$(init_repo "feature/case23")"
BEFORE23="$(logs_snapshot "$REPO23")"
OUT23="$(run_emitter "$REPO23" "$FULL_FIXTURE")"
assert_eq "case23 exit 0" "0" "$(get_rc "$OUT23")"
FIXTURE_SID="fixture-progress-event-full-001"
LOG23="$REPO23/.supervisor/logs/${FIXTURE_SID}.jsonl"
if [ -f "$LOG23" ]; then ok "case23 log file created from committed fixture"; else no "case23 log file missing"; fi
LINES23="$(wc -l < "$LOG23" 2>/dev/null | tr -d '[:space:]')"
assert_eq "case23 exactly one JSONL line" "1" "$LINES23"
LINE23="$(head -1 "$LOG23")"
assert_eq "case23 event" "subtask_complete" "$(printf '%s' "$LINE23" | jq -r '.event')"
assert_eq "case23 session_id" "$FIXTURE_SID" "$(printf '%s' "$LINE23" | jq -r '.session_id')"
assert_eq "case23 cc_session_id retained" "$FIXTURE_SID" "$(printf '%s' "$LINE23" | jq -r '.cc_session_id')"
assert_eq "case23 agent_type copied" "loomwright:worker" "$(printf '%s' "$LINE23" | jq -r '.agent_type')"
assert_eq "case23 agent_id copied" "agent-fixture-full" "$(printf '%s' "$LINE23" | jq -r '.agent_id')"
assert_eq "case23 branch is the repo's session branch" "feature/case23" "$(printf '%s' "$LINE23" | jq -r '.branch // empty')"
TS23="$(printf '%s' "$LINE23" | jq -r '.ts // empty')"
case "$TS23" in
  ""|[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T*) ok "case23 ts iso-or-absent" ;;
  *) no "case23 ts invalid: $TS23" ;;
esac
# AC-2's actual claim: no result_block key on the source payload feeds through
# to no result_block-derived field on the emitted event either.
if printf '%s' "$LINE23" | jq -e 'has("result_block")' >/dev/null 2>&1; then
  no "case23 unexpectedly emitted a result_block field"
else
  ok "case23 no result_block field (AC-2)"
fi
# The extra real-world fields (cwd, permission_mode, effort, background_tasks,
# session_crons, transcript_path) are NOT documented as copied fields — assert
# they are genuinely ignored, not just coincidentally passed through raw.
# (`stop_hook_active` LEFT this list in v15.83.0: it is now a documented
# copied field — section 42 pins its copy/omit rules.)
for undocumented in cwd permission_mode effort background_tasks session_crons transcript_path; do
  if printf '%s' "$LINE23" | jq -e --arg k "$undocumented" 'has($k)' >/dev/null 2>&1; then
    no "case23 unexpectedly copied undocumented field: $undocumented"
  else
    ok "case23 undocumented field correctly ignored: $undocumented"
  fi
done

echo "== 24. build-state.sh: multi-task ordering (PR #116 review Finding 1, second half) =="
# A session_end followed by a LATER subtask_complete (the /autonomous LOOP
# shape: task 1 ends, task 2's first worker completes) must read as running,
# NOT completed — the old "any session_end present" rule got this wrong.
REPO24="$(init_repo "feature/case24")"
mkdir -p "$REPO24/.supervisor/logs"
{
  echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case24"}'
  echo '{"event":"session_end","type":"session_end","session_id":"sid-case24","status":"completed"}'
  echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case24"}'
} > "$REPO24/.supervisor/logs/sid-case24.jsonl"
bash "$PROJECTOR" "sid-case24" "$REPO24" >/dev/null 2>&1
S24="$REPO24/.supervisor/state.md"
assert_eq "case24 status is running (last event wins, not 'any session_end')" "running" "$(sed -nE 's/^- status:[[:space:]]*//p' "$S24")"
assert_eq "case24 phase is EXECUTE" "EXECUTE" "$(sed -nE 's/^- phase:[[:space:]]*//p' "$S24")"

echo "== 25. build-state.sh: unrecognized ## Session keys survive projection (Finding 4) =="
REPO25="$(init_repo "feature/case25")"
mkdir -p "$REPO25/.supervisor/logs"
cat > "$REPO25/.supervisor/state.md" <<'EOF'
# Supervisor State

## Session
- session_id: STALE-25
- task_id: task-25
- branch: feature/stale-25
- phase: ACQUIRE
- status: running
- self_heal_resume_count: 2

## Decisions Log
| # | Phase | Decision | Rationale |
EOF
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case25"}' > "$REPO25/.supervisor/logs/sid-case25.jsonl"
bash "$PROJECTOR" "sid-case25" "$REPO25" >/dev/null 2>&1
S25="$REPO25/.supervisor/state.md"
assert_eq "case25 task_id preserved" "- task_id: task-25" "$(grep -m1 '^- task_id:' "$S25")"
assert_eq "case25 self_heal_resume_count preserved" "- self_heal_resume_count: 2" "$(grep -m1 '^- self_heal_resume_count:' "$S25")"
assert_eq "case25 session_id re-derived (not the stale one)" "sid-case25" "$(sed -nE 's/^- session_id:[[:space:]]*//p' "$S25")"
assert_eq "case25 status re-derived" "running" "$(sed -nE 's/^- status:[[:space:]]*//p' "$S25")"
# Round-trip: project again, key order must be stable/deterministic.
BLOCK25_A="$(sed -n '/^## Session/,/^## Decisions Log/p' "$S25")"
bash "$PROJECTOR" "sid-case25" "$REPO25" >/dev/null 2>&1
BLOCK25_B="$(sed -n '/^## Session/,/^## Decisions Log/p' "$S25")"
assert_eq "case25 ## Session key order stable across repeated projection" "$BLOCK25_A" "$BLOCK25_B"

# Read a file's octal mode portably. NEVER branch on stat's exit code: GNU
# `stat -f` means "report FILE SYSTEM status" and exits 0 while printing a
# filesystem dump, so `stat -f %Lp x || stat -c %a x` silently captures garbage
# on Linux (macOS-green, CI-red — this repo has shipped that bug before).
# Validate the OUTPUT is octal instead, mirroring build-state.sh's own guard.
file_mode() {
  local m
  m="$(stat -c %a "$1" 2>/dev/null)"          # GNU first: BSD `stat -c` fails cleanly
  case "$m" in ''|*[!0-7]*) m="$(stat -f %Lp "$1" 2>/dev/null)" ;; esac
  case "$m" in ''|*[!0-7]*) m="" ;; esac       # still not octal => report empty, never garbage
  printf '%s' "$m"
}

echo "== 26. build-state.sh: permissions preserved — 644 stays 644 =="
REPO26="$(init_repo "feature/case26")"
mkdir -p "$REPO26/.supervisor/logs"
printf '# Supervisor State\n\n## Session\n- session_id: old\n- status: running\n- phase: EXECUTE\n\n' > "$REPO26/.supervisor/state.md"
chmod 644 "$REPO26/.supervisor/state.md"
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case26"}' > "$REPO26/.supervisor/logs/sid-case26.jsonl"
bash "$PROJECTOR" "sid-case26" "$REPO26" >/dev/null 2>&1
MODE26="$(file_mode "$REPO26/.supervisor/state.md")"
assert_eq "case26 mode stays 644 after projection" "644" "$MODE26"

echo "== 27. build-state.sh: permissions preserved — 600 stays 600 =="
REPO27="$(init_repo "feature/case27")"
mkdir -p "$REPO27/.supervisor/logs"
printf '# Supervisor State\n\n## Session\n- session_id: old\n- status: running\n- phase: EXECUTE\n\n' > "$REPO27/.supervisor/state.md"
chmod 600 "$REPO27/.supervisor/state.md"
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case27"}' > "$REPO27/.supervisor/logs/sid-case27.jsonl"
bash "$PROJECTOR" "sid-case27" "$REPO27" >/dev/null 2>&1
MODE27="$(file_mode "$REPO27/.supervisor/state.md")"
assert_eq "case27 mode stays 600 after projection (narrower than the mktemp-default coincidence)" "600" "$MODE27"

echo "== 28. build-state.sh: lock contention — concurrent projection skips safely =="
REPO28="$(init_repo "feature/case28")"
mkdir -p "$REPO28/.supervisor/logs"
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case28"}' > "$REPO28/.supervisor/logs/sid-case28.jsonl"
bash "$PROJECTOR" "sid-case28" "$REPO28" >/dev/null 2>&1
S28="$REPO28/.supervisor/state.md"
CONTENT28_BEFORE="$(cat "$S28")"
# Simulate a concurrent holder: pre-create a FRESH (non-stale) lock dir.
mkdir -p "$REPO28/.supervisor/.state.lock"
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case28"}' >> "$REPO28/.supervisor/logs/sid-case28.jsonl"
OUT28="$(bash "$PROJECTOR" "sid-case28" "$REPO28" 2>&1)"
RC28=$?
assert_eq "case28 exit 0 even under lock contention" "0" "$RC28"
CONTENT28_AFTER="$(cat "$S28")"
assert_eq "case28 state.md UNCHANGED — projection safely skipped under contention" "$CONTENT28_BEFORE" "$CONTENT28_AFTER"
if [ -d "$REPO28/.supervisor/.state.lock" ]; then
  ok "case28 the OTHER holder's (simulated) lock dir is left alone — this run did not touch a lock it did not acquire"
else
  no "case28 unexpectedly removed a lock dir it never acquired"
fi
rmdir "$REPO28/.supervisor/.state.lock" 2>/dev/null || true

echo "== 29. build-state.sh: stale lock is aged out and stolen (no permanent wedge) =="
REPO29="$(init_repo "feature/case29")"
mkdir -p "$REPO29/.supervisor/logs"
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case29"}' > "$REPO29/.supervisor/logs/sid-case29.jsonl"
mkdir -p "$REPO29/.supervisor/.state.lock"
# Back-date the lock dir well past the 60s staleness threshold (portable
# touch -t, works with both BSD and GNU touch).
OLD_STAMP="$(date -v-1H +%Y%m%d%H%M 2>/dev/null || date -d '1 hour ago' +%Y%m%d%H%M 2>/dev/null)"
if [ -n "$OLD_STAMP" ]; then
  touch -t "$OLD_STAMP" "$REPO29/.supervisor/.state.lock" 2>/dev/null || true
fi
OUT29="$(bash "$PROJECTOR" "sid-case29" "$REPO29" 2>&1)"
RC29=$?
assert_eq "case29 exit 0" "0" "$RC29"
S29="$REPO29/.supervisor/state.md"
if [ -f "$S29" ]; then
  assert_eq "case29 stale lock stolen — projection succeeded" "running" "$(sed -nE 's/^- status:[[:space:]]*//p' "$S29")"
else
  no "case29 projection did not run despite a stale (ageable) lock"
fi
if [ -d "$REPO29/.supervisor/.state.lock" ]; then
  no "case29 lock dir left behind after a successful stolen-lock projection (WEDGE)"
else
  ok "case29 lock released on exit — no permanent wedge"
fi

echo "== 30. build-state.sh: lock released on the normal (uncontended) exit path =="
REPO30="$(init_repo "feature/case30")"
mkdir -p "$REPO30/.supervisor/logs"
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case30"}' > "$REPO30/.supervisor/logs/sid-case30.jsonl"
bash "$PROJECTOR" "sid-case30" "$REPO30" >/dev/null 2>&1
if [ -d "$REPO30/.supervisor/.state.lock" ]; then
  no "case30 lock dir left behind after a normal successful projection"
else
  ok "case30 lock released after the normal exit path"
fi

echo "== 31. reproject-state-on-terminal.sh: fast no-op when no session_end present =="
REPO31="$(init_repo "feature/case31")"
mkdir -p "$REPO31/.supervisor/logs"
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case31"}' > "$REPO31/.supervisor/logs/sid-case31.jsonl"
bash "$PROJECTOR" "sid-case31" "$REPO31" >/dev/null 2>&1
S31="$REPO31/.supervisor/state.md"
CONTENT31_BEFORE="$(cat "$S31")"
OUT31="$( cd "$REPO31" && "$REALBASH" "$REPROJECT_HOOK" 2>&1 )"
RC31=$?
assert_eq "case31 exit 0" "0" "$RC31"
CONTENT31_AFTER="$(cat "$S31")"
assert_eq "case31 state.md unchanged (no session_end -> fast no-op, never touches the projector)" "$CONTENT31_BEFORE" "$CONTENT31_AFTER"

echo "== 32. reproject-state-on-terminal.sh: fast no-op when status already terminal =="
REPO32="$(init_repo "feature/case32")"
mkdir -p "$REPO32/.supervisor/logs"
{
  echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case32"}'
  echo '{"event":"session_end","type":"session_end","session_id":"sid-case32","status":"completed"}'
} > "$REPO32/.supervisor/logs/sid-case32.jsonl"
bash "$PROJECTOR" "sid-case32" "$REPO32" >/dev/null 2>&1
S32="$REPO32/.supervisor/state.md"
assert_eq "case32 pre-condition: already terminal" "completed" "$(sed -nE 's/^- status:[[:space:]]*//p' "$S32")"
CONTENT32_BEFORE="$(cat "$S32")"
OUT32="$( cd "$REPO32" && "$REALBASH" "$REPROJECT_HOOK" 2>&1 )"
RC32=$?
assert_eq "case32 exit 0" "0" "$RC32"
CONTENT32_AFTER="$(cat "$S32")"
assert_eq "case32 state.md unchanged (already terminal -> fast no-op)" "$CONTENT32_BEFORE" "$CONTENT32_AFTER"

echo "== 33. reproject-state-on-terminal.sh: THE FIX — re-projects a missed terminal transition =="
# This is Finding 1's headline reproduction: a session_end is appended to the
# log (simulating Phase 4.5's completion tail) with NO loomwright:worker
# SubagentStop firing afterward (simulating the Single-Agent Path, where
# Phase 4.5 fix tasks spawn as general-purpose, never re-invoking the
# projector). Before this fix, state.md would stay at running/EXECUTE
# forever. The hook must mechanically catch this on the next Bash call.
REPO33="$(init_repo "feature/case33")"
mkdir -p "$REPO33/.supervisor/logs"
echo '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case33"}' > "$REPO33/.supervisor/logs/sid-case33.jsonl"
bash "$PROJECTOR" "sid-case33" "$REPO33" >/dev/null 2>&1
S33="$REPO33/.supervisor/state.md"
assert_eq "case33 pre-condition: running before the completion tail" "running" "$(sed -nE 's/^- status:[[:space:]]*//p' "$S33")"
# The completion tail appends session_end directly (NOT via the emitter/worker path).
echo '{"event":"session_end","type":"session_end","session_id":"sid-case33","status":"completed_with_escalation"}' >> "$REPO33/.supervisor/logs/sid-case33.jsonl"
OUT33="$( cd "$REPO33" && "$REALBASH" "$REPROJECT_HOOK" 2>&1 )"
RC33=$?
assert_eq "case33 exit 0" "0" "$RC33"
assert_eq "case33 THE FIX: status mechanically flips to terminal" "completed_with_escalation" "$(sed -nE 's/^- status:[[:space:]]*//p' "$S33")"
assert_eq "case33 phase flips to LOOP" "LOOP" "$(sed -nE 's/^- phase:[[:space:]]*//p' "$S33")"

echo "== 34. reproject-state-on-terminal.sh: no-op when state.md is absent =="
REPO34="$(mktemp -d)"
CLEANUP_DIRS+=("$REPO34")
OUT34="$( cd "$REPO34" && "$REALBASH" "$REPROJECT_HOOK" 2>&1 )"
RC34=$?
assert_eq "case34 exit 0 (no state.md)" "0" "$RC34"
if [ -f "$REPO34/.supervisor/state.md" ]; then
  no "case34 unexpectedly created state.md from nothing"
else
  ok "case34 no state.md created when none existed"
fi

# ---- #1048 cause A1: the reproject trigger reads the WHOLE log ----------------
# scratch_scripts <mutant name> <sed program> <script basename> — a scratch dir holding a symlink to
# every script beside this suite, with <script basename> replaced by a sed-mutated copy. Sets
# SCRATCH (the dir) and MUTOK=1 only when sed changed the script and the copy is non-empty valid bash.
# Called in the current shell (never inside $( )), so both reach the caller.
scratch_scripts() {
  local d f
  d="$(mktemp -d)"; d="$(cd "$d" && pwd -P)"; CLEANUP_DIRS+=("$d")
  local _ln; _ln=(); for f in "$SCRIPT_DIR"/*; do _ln+=("$f"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$d/" 2>/dev/null || true
  rm -f "$d/$3"
  sed "$2" "$SCRIPT_DIR/$3" > "$d/$3"
  if cmp -s "$d/$3" "$SCRIPT_DIR/$3" || [ ! -s "$d/$3" ] || ! bash -n "$d/$3" 2>/dev/null; then MUTOK=0; else MUTOK=1; fi
  SCRATCH="$d"
}
# a34_fixture <sid> <tail rows...> — a repo whose state.md was projected `running` from one
# subtask_complete, then the given rows were appended to its log WITHOUT a re-projection (the run's
# completion tail, then whatever a later drain appends). Echoes the repo.
a34_fixture() {
  local sid="$1" r row; shift
  r="$(init_repo "feature/$sid")"
  mkdir -p "$r/.supervisor/logs"
  echo "{\"event\":\"subtask_complete\",\"type\":\"subtask_complete\",\"session_id\":\"$sid\"}" > "$r/.supervisor/logs/$sid.jsonl"
  bash "$PROJECTOR" "$sid" "$r" >/dev/null 2>&1
  for row in "$@"; do printf '%s\n' "$row" >> "$r/.supervisor/logs/$sid.jsonl"; done
  printf '%s' "$r"
}
st34() { sed -nE 's/^- status:[[:space:]]*//p' "$1/.supervisor/state.md"; }
LIFECYCLE21=()
for _i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21; do
  LIFECYCLE21+=("{\"event\":\"agent_lifecycle\",\"state\":\"ended\",\"agent_id\":\"drain-$_i\",\"seam\":\"subagent_stop\"}")
done
END34='{"event":"session_end","type":"session_end","session_id":"SID","status":"completed_with_escalation"}'

echo "== 34b. reproject-state-on-terminal.sh: 21 rows after session_end no longer hide it (#1048 A1) =="
REPO34B="$(a34_fixture sid-case34b "${END34/SID/sid-case34b}" "${LIFECYCLE21[@]}")"
assert_eq "case34b pre-condition: running, with 21 lines after the session_end" "running|21" \
  "$(st34 "$REPO34B")|$(sed -n '/"session_end"/,$p' "$REPO34B/.supervisor/logs/sid-case34b.jsonl" | sed 1d | wc -l | tr -d '[:space:]')"
OUT34B="$( cd "$REPO34B" && "$REALBASH" "$REPROJECT_HOOK" 2>&1 )"
assert_eq "case34b exit 0" "0" "$?"
assert_eq "case34b the hook closes state.md to the session_end's status" "completed_with_escalation" "$(st34 "$REPO34B")"
assert_eq "case34b phase LOOP" "LOOP" "$(sed -nE 's/^- phase:[[:space:]]*//p' "$REPO34B/.supervisor/state.md")"
# mutation control: check 2a restored to the 20-line tail window -> the same fixture stays running.
# The pipe is spliced in from $P34 so this source never holds the pipe-into-grep-q shape that
# test-no-pipefail-grep-q.sh bans; the sed program it builds is byte-identical to the literal form.
P34='|'
scratch_scripts m34b-tail20 \
  's/grep -E '"'"'"(session_end|subtask_complete)"'"'"' "\$LOG_FILE" 2>\/dev\/null '"$P34"' tail -1 '"$P34"' grep -qF/tail -20 "$LOG_FILE" 2>\/dev\/null '"$P34"' grep -qF/' \
  reproject-state-on-terminal.sh
M34B_DIR="$SCRATCH"
REPO34BM="$(a34_fixture sid-case34bm "${END34/SID/sid-case34bm}" "${LIFECYCLE21[@]}")"
( cd "$REPO34BM" && "$REALBASH" "$M34B_DIR/reproject-state-on-terminal.sh" >/dev/null 2>&1 )
if [ "$MUTOK" = 1 ] && [ "$(st34 "$REPO34BM")" = running ]; then
  ok "case34b mutation (tail -20 restored): the 21-row fixture stays running — the whole-log trigger is load-bearing"
else
  no "case34b mutation (tail -20 restored): inconclusive (changed=$MUTOK status=$(st34 "$REPO34BM"))"
fi

echo "== 34c. reproject-state-on-terminal.sh: a subtask_complete after session_end stays running (ordering rule) =="
REPO34C="$(a34_fixture sid-case34c "${END34/SID/sid-case34c}" \
  '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case34c"}' "${LIFECYCLE21[@]}")"
OUT34C="$( cd "$REPO34C" && "$REALBASH" "$REPROJECT_HOOK" 2>&1 )"
assert_eq "case34c exit 0" "0" "$?"
assert_eq "case34c subtask_complete after session_end -> still running" "running" "$(st34 "$REPO34C")"

echo "== 34d. the trigger's text match may pass falsely; build-state still decides by .event =="
# The trigger is a jq-free text match: a subtask_complete row that merely QUOTES "session_end" passes
# it. That costs one idempotent build-state.sh call and never a wrong write, because the projector's
# LAST_RELEVANT_EVENT rule reads `.event`. 34c cannot pin that (its trigger short-circuits before the
# projector); this case does, and its control mutates build-state.sh to "session_end whenever one exists".
REPO34D="$(a34_fixture sid-case34d "${END34/SID/sid-case34d}" \
  '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case34d","prev_event":"session_end"}')"
OUT34D="$( cd "$REPO34D" && "$REALBASH" "$REPROJECT_HOOK" 2>&1 )"
assert_eq "case34d exit 0" "0" "$?"
assert_eq "case34d a later subtask_complete whose text holds \"session_end\" -> the trigger passes, still running" "running" "$(st34 "$REPO34D")"
scratch_scripts m34d-ordering \
  's/select(.event? == "session_end" or .event? == "subtask_complete")/select(.event? == "session_end")/' build-state.sh
M34D_DIR="$SCRATCH"
REPO34DM="$(a34_fixture sid-case34dm "${END34/SID/sid-case34dm}" \
  '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case34dm","prev_event":"session_end"}')"
# the hook is reached through its symlink in the scratch dir, so it invokes that dir's mutant projector
( cd "$REPO34DM" && "$REALBASH" "$M34D_DIR/reproject-state-on-terminal.sh" >/dev/null 2>&1 )
if [ "$MUTOK" = 1 ] && [ "$(st34 "$REPO34DM")" = completed_with_escalation ]; then
  ok "case34d mutation (build-state picks session_end whenever one exists): the fixture closes — the ordering rule decides"
else
  no "case34d mutation (ordering rule): inconclusive (changed=$MUTOK status=$(st34 "$REPO34DM"))"
fi

echo "== 35. emitter: run ownership gate (loom_log_owner) =="
# The log's FIRST line records who opened the run; a `running` state.md is NOT
# on its own sufficient authority to join it (that insufficiency is the bug
# this gate fixes). Each sub-case gets its OWN repo, because the emitter
# re-projects state.md after every firing.
count_lines() { wc -l < "$1" 2>/dev/null | tr -d '[:space:]'; }

seed_owned_run() {
  # Usage: seed_owned_run <repo> <plugin-session-id> <owner-cc-session-id>
  # Writes a one-line log whose FIRST line records the owner, plus a `running`
  # state.md naming the run. Both ids are REQUIRED positionally and neither has
  # a default: a case must state the owner it asserts against, so no shared
  # fixture default can disarm the assertion under test.
  local repo="$1" psid="$2" owner="$3"
  mkdir -p "$repo/.supervisor/logs"
  printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"%s","cc_session_id":"%s"}\n' \
    "$psid" "$owner" > "$repo/.supervisor/logs/${psid}.jsonl"
  seed_running_state "$repo" "$psid"
}

seed_running_state() {
  # Usage: seed_running_state <repo> <plugin-session-id>
  local repo="$1" psid="$2"
  mkdir -p "$repo/.supervisor"
  cat > "$repo/.supervisor/state.md" <<EOF
## Session
- session_id: $psid
- status: running
- phase: EXECUTE
- branch: feature/ownership
EOF
}

make_cc_payload() {
  # Usage: make_cc_payload <file> <cc-session-id> <agent-id>
  local file="$1" cc="$2" aid="$3"
  jq -n --arg sid "$cc" --arg aid "$aid" '{
    session_id: $sid,
    agent_id: $aid,
    agent_type: "loomwright:worker",
    hook_event_name: "SubagentStop",
    last_assistant_message: "## WORKER_RESULT\n- status: completed\n"
  }' > "$file"
}

echo "-- 35a. owner matches -> still joins the plugin session id (AC-1) --"
REPO35A="$(init_repo "feature/case35a")"
seed_owned_run "$REPO35A" "sid-owner-35" "cc-owner-35"
OWNLOG35="$REPO35A/.supervisor/logs/sid-owner-35.jsonl"
P35A="$PAYLOAD_DIR/p35a.json"
make_cc_payload "$P35A" "cc-owner-35" "a35-owner"
OUT35A="$(run_emitter "$REPO35A" "$P35A")"
assert_eq "case35a exit 0" "0" "$(get_rc "$OUT35A")"
assert_eq "case35a owned log grew by exactly one line" "2" "$(count_lines "$OWNLOG35")"
assert_eq "case35a joined on the PLUGIN session id" "sid-owner-35" \
  "$(tail -1 "$OWNLOG35" | jq -r '.session_id')"
if [ -f "$REPO35A/.supervisor/logs/cc-owner-35.jsonl" ]; then
  no "case35a owner was wrongly diverted to its own cc-uuid log"
else
  ok "case35a no cc-uuid log for the owner (joined, not diverted)"
fi

echo "-- 35b. foreign session -> own log file, owned log line COUNT unchanged (AC-2) --"
REPO35B="$(init_repo "feature/case35b")"
seed_owned_run "$REPO35B" "sid-owner-35b" "cc-owner-35b"
OWNLOG35B="$REPO35B/.supervisor/logs/sid-owner-35b.jsonl"
COUNT35B_BEFORE="$(count_lines "$OWNLOG35B")"
P35B="$PAYLOAD_DIR/p35b.json"
make_cc_payload "$P35B" "cc-foreign-35b" "a35-foreign"
OUT35B="$(run_emitter "$REPO35B" "$P35B")"
assert_eq "case35b exit 0" "0" "$(get_rc "$OUT35B")"
FOREIGNLOG35="$REPO35B/.supervisor/logs/cc-foreign-35b.jsonl"
if [ -f "$FOREIGNLOG35" ]; then ok "case35b line landed in <foreign-uuid>.jsonl"; else no "case35b foreign log missing"; fi
assert_eq "case35b owned log line count UNCHANGED" "$COUNT35B_BEFORE" "$(count_lines "$OWNLOG35B")"
assert_eq "case35b foreign line carries the foreign id" "cc-foreign-35b" \
  "$(tail -1 "$FOREIGNLOG35" 2>/dev/null | jq -r '.session_id')"

echo "-- 35c. ABSENT log -> ADOPT (AC-3) --"
REPO35C="$(init_repo "feature/case35c")"
seed_running_state "$REPO35C" "sid-adopt-absent"
mkdir -p "$REPO35C/.supervisor/logs"
P35C="$PAYLOAD_DIR/p35c.json"
make_cc_payload "$P35C" "cc-any-35c" "a35c"
OUT35C="$(run_emitter "$REPO35C" "$P35C")"
assert_eq "case35c exit 0" "0" "$(get_rc "$OUT35C")"
assert_eq "case35c adopted the plugin session id (absent log)" "sid-adopt-absent" \
  "$(tail -1 "$REPO35C/.supervisor/logs/sid-adopt-absent.jsonl" 2>/dev/null | jq -r '.session_id')"
if [ -f "$REPO35C/.supervisor/logs/cc-any-35c.jsonl" ]; then
  no "case35c refused on an absent log (must ADOPT)"
else
  ok "case35c no cc-uuid fallback log (absent log ADOPTS)"
fi

echo "-- 35d. EMPTY log -> ADOPT (AC-3) --"
REPO35D="$(init_repo "feature/case35d")"
seed_running_state "$REPO35D" "sid-adopt-empty"
mkdir -p "$REPO35D/.supervisor/logs"
: > "$REPO35D/.supervisor/logs/sid-adopt-empty.jsonl"
P35D="$PAYLOAD_DIR/p35d.json"
make_cc_payload "$P35D" "cc-any-35d" "a35d"
OUT35D="$(run_emitter "$REPO35D" "$P35D")"
assert_eq "case35d exit 0" "0" "$(get_rc "$OUT35D")"
assert_eq "case35d adopted the plugin session id (empty log)" "sid-adopt-empty" \
  "$(tail -1 "$REPO35D/.supervisor/logs/sid-adopt-empty.jsonl" 2>/dev/null | jq -r '.session_id')"
if [ -f "$REPO35D/.supervisor/logs/cc-any-35d.jsonl" ]; then
  no "case35d refused on an empty log (must ADOPT)"
else
  ok "case35d no cc-uuid fallback log (empty log ADOPTS)"
fi

echo "-- 35e. UNREADABLE log -> ADOPT (AC-3) --"
# Seeded with a FOREIGN owner deliberately: a gate that COULD read this file
# would REJECT and divert to cc-any-35e.jsonl, so the absence of that file is a
# discriminating assertion. The adopted append to a mode-000 file fails and is
# absorbed (fail-SAFE), hence the unchanged-line-count assertion.
REPO35E="$(init_repo "feature/case35e")"
seed_running_state "$REPO35E" "sid-adopt-unreadable"
mkdir -p "$REPO35E/.supervisor/logs"
UNREADABLE35="$REPO35E/.supervisor/logs/sid-adopt-unreadable.jsonl"
printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-adopt-unreadable","cc_session_id":"cc-someone-else"}\n' > "$UNREADABLE35"
chmod 000 "$UNREADABLE35" 2>/dev/null || true
P35E="$PAYLOAD_DIR/p35e.json"
make_cc_payload "$P35E" "cc-any-35e" "a35e"
OUT35E="$(run_emitter "$REPO35E" "$P35E")"
assert_eq "case35e exit 0" "0" "$(get_rc "$OUT35E")"
if [ -f "$REPO35E/.supervisor/logs/cc-any-35e.jsonl" ]; then
  no "case35e refused on an unreadable log (must ADOPT, not divert)"
else
  ok "case35e no cc-uuid fallback log (unreadable log ADOPTS)"
fi
chmod 644 "$UNREADABLE35" 2>/dev/null || true
assert_eq "case35e unreadable log left untouched" "1" "$(count_lines "$UNREADABLE35")"

echo "-- 35f. first line carries NO cc_session_id -> ADOPT (AC-3) --"
REPO35F="$(init_repo "feature/case35f")"
seed_running_state "$REPO35F" "sid-adopt-noowner"
mkdir -p "$REPO35F/.supervisor/logs"
NOOWNER35="$REPO35F/.supervisor/logs/sid-adopt-noowner.jsonl"
printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-adopt-noowner"}\n' > "$NOOWNER35"
P35F="$PAYLOAD_DIR/p35f.json"
make_cc_payload "$P35F" "cc-any-35f" "a35f"
OUT35F="$(run_emitter "$REPO35F" "$P35F")"
assert_eq "case35f exit 0" "0" "$(get_rc "$OUT35F")"
assert_eq "case35f adopted (log grew) with no owner recorded" "2" "$(count_lines "$NOOWNER35")"
assert_eq "case35f adopted line joined on the plugin sid" "sid-adopt-noowner" \
  "$(tail -1 "$NOOWNER35" | jq -r '.session_id')"
if [ -f "$REPO35F/.supervisor/logs/cc-any-35f.jsonl" ]; then
  no "case35f refused when no owner was recorded (must ADOPT)"
else
  ok "case35f no cc-uuid fallback log (unrecorded owner ADOPTS)"
fi

echo "-- 35g. functionally-broken jq -> exit 0 and ADOPT (AC-8) --"
REPO35G="$(init_repo "feature/case35g")"
seed_owned_run "$REPO35G" "sid-brokenjq-35" "cc-owner-brokenjq-35"
BROKENLOG35="$REPO35G/.supervisor/logs/sid-brokenjq-35.jsonl"
P35G="$PAYLOAD_DIR/p35g.json"
make_cc_payload "$P35G" "cc-foreign-brokenjq-35" "a35g"
OUT35G="$(run_emitter_brokenjq "$REPO35G" "$P35G")"
assert_eq "case35g exit 0 with a broken jq" "0" "$(get_rc "$OUT35G")"
assert_eq "case35g broken jq ADOPTS (owned log grew)" "2" "$(count_lines "$BROKENLOG35")"
if [ -f "$REPO35G/.supervisor/logs/cc-foreign-brokenjq-35.jsonl" ]; then
  no "case35g broken jq took the refuse branch (must fail SAFE to ADOPT)"
else
  ok "case35g broken jq did not divert to a cc-uuid log"
fi

echo "== 36. emitter: agent identity — PAYLOAD ONLY, env IGNORED (AC-7) =="
# One repo PER sub-case: the emitter re-projects state.md after each firing, so
# a shared repo would make the second and third payloads depend on the
# ownership gate diverting them — coupling an agent-identity assertion to a
# different mechanism.
REPO36A="$(init_repo "feature/case36a")"
P36A="$PAYLOAD_DIR/p36a.json"
jq -n '{session_id:"sid-case36a", agent_id:"a36a", hook_event_name:"SubagentStop"}' > "$P36A"
# 36a — a SET env var must NOT reach the line. There is no env fallback in
# either emitter: the `loomwright:worker` matcher does not discriminate (grouping
# untyped live-log events by agent_id gives a fixed 2 token_ledger : 1
# subtask_complete per bucket), so injecting its name would fabricate identity.
# Absence asserted as key absence — NOT `== ""` and NOT `== null`, mirroring
# test-token-ledger.sh case18a.
OUT36A="$(run_emitter_agent "$REPO36A" "$P36A" "loomwright:worker")"
assert_eq "case36a exit 0" "0" "$(get_rc "$OUT36A")"
assert_eq "case36a LOOMWRIGHT_AGENT_TYPE is IGNORED (key absent, never invented)" "false" \
  "$(tail -1 "$REPO36A/.supervisor/logs/sid-case36a.jsonl" 2>/dev/null | jq -r 'has("agent_type")')"

REPO36B="$(init_repo "feature/case36b")"
P36B="$PAYLOAD_DIR/p36b.json"
# 36b — POSITIVE CONTROL for 36a and 36c: the field is not simply always
# absent. A payload that CARRIES agent_type still emits it verbatim, in the
# real DOUBLED-prefix vocabulary the live log uses, and the env value loses.
jq -n '{session_id:"sid-case36b", agent_id:"a36b", agent_type:"loomwright:loomwright:code-reviewer", hook_event_name:"SubagentStop"}' > "$P36B"
OUT36B="$(run_emitter_agent "$REPO36B" "$P36B" "loomwright:env-must-lose")"
assert_eq "case36b exit 0" "0" "$(get_rc "$OUT36B")"
assert_eq "case36b payload agent_type is emitted verbatim (env ignored)" "loomwright:loomwright:code-reviewer" \
  "$(tail -1 "$REPO36B/.supervisor/logs/sid-case36b.jsonl" 2>/dev/null | jq -r '.agent_type // empty')"

REPO36C="$(init_repo "feature/case36c")"
P36C="$PAYLOAD_DIR/p36c.json"
jq -n '{session_id:"sid-case36c", agent_id:"a36c", hook_event_name:"SubagentStop"}' > "$P36C"
OUT36C="$(run_emitter "$REPO36C" "$P36C")"
assert_eq "case36c exit 0" "0" "$(get_rc "$OUT36C")"
LINE36C="$(tail -1 "$REPO36C/.supervisor/logs/sid-case36c.jsonl" 2>/dev/null)"
# Absence asserted as key absence — NOT `== ""` and NOT `== null`, either of
# which a present-but-empty key would satisfy.
assert_eq "case36c agent_type key ABSENT when the payload supplies none" "false" \
  "$(printf '%s' "$LINE36C" | jq -r 'has("agent_type")')"
assert_eq "case36c the event line is still written" "subtask_complete" \
  "$(printf '%s' "$LINE36C" | jq -r '.event')"

echo "== 37. build-state.sh: staleness backstop (LOOMWRIGHT_STALE_RUN_SECONDS) (AC-6) =="
STALE_TS="2020-01-01T00:00:00Z"
FRESH_TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

echo "-- 37a. fresh OWNER line -> still running (the control that keeps 37b honest) --"
REPO37A="$(init_repo "feature/case37a")"
mkdir -p "$REPO37A/.supervisor/logs"
printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case37a","cc_session_id":"cc-owner-37a","ts":"%s"}\n' \
  "$FRESH_TS" > "$REPO37A/.supervisor/logs/sid-case37a.jsonl"
env -u LOOMWRIGHT_STALE_RUN_SECONDS bash "$PROJECTOR" "sid-case37a" "$REPO37A" >/dev/null 2>&1
assert_eq "case37a fresh owner line stays running" "running" \
  "$(sed -nE 's/^- status:[[:space:]]*//p' "$REPO37A/.supervisor/state.md" 2>/dev/null)"

echo "-- 37b. stale OWNER line -> failed --"
REPO37B="$(init_repo "feature/case37b")"
mkdir -p "$REPO37B/.supervisor/logs"
printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case37b","cc_session_id":"cc-owner-37b","ts":"%s"}\n' \
  "$STALE_TS" > "$REPO37B/.supervisor/logs/sid-case37b.jsonl"
env -u LOOMWRIGHT_STALE_RUN_SECONDS bash "$PROJECTOR" "sid-case37b" "$REPO37B" >/dev/null 2>&1
RC37B=$?
assert_eq "case37b exit 0" "0" "$RC37B"
assert_eq "case37b stale owner line reads failed" "failed" \
  "$(sed -nE 's/^- status:[[:space:]]*//p' "$REPO37B/.supervisor/state.md" 2>/dev/null)"

echo "-- 37c. stale OWNER line WITH fresh FOREIGN lines -> STILL failed (the load-bearing one) --"
# This is the exact production shape: a finished run's log kept looking fresh
# because 140 later sessions appended to it. Age must be measured over OWNER
# lines only, or the projector re-asserts `running` forever.
REPO37C="$(init_repo "feature/case37c")"
mkdir -p "$REPO37C/.supervisor/logs"
{
  printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case37c","cc_session_id":"cc-owner-37c","ts":"%s"}\n' "$STALE_TS"
  printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case37c","cc_session_id":"cc-foreign-one","ts":"%s"}\n' "$FRESH_TS"
  printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case37c","cc_session_id":"cc-foreign-two","ts":"%s"}\n' "$FRESH_TS"
} > "$REPO37C/.supervisor/logs/sid-case37c.jsonl"
env -u LOOMWRIGHT_STALE_RUN_SECONDS bash "$PROJECTOR" "sid-case37c" "$REPO37C" >/dev/null 2>&1
assert_eq "case37c fresh FOREIGN lines do not refresh a stale OWNER run" "failed" \
  "$(sed -nE 's/^- status:[[:space:]]*//p' "$REPO37C/.supervisor/state.md" 2>/dev/null)"

echo "-- 37d. non-integer LOOMWRIGHT_STALE_RUN_SECONDS -> default, no set -u arithmetic trip --"
for bad in "abc" "" "12.5" "-1"; do
  SLUG="$(printf '%s' "$bad" | tr -cd 'a-z0-9')"
  REPO37D="$(init_repo "feature/case37d-${SLUG:-empty}")"
  mkdir -p "$REPO37D/.supervisor/logs"
  printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case37d","cc_session_id":"cc-owner-37d","ts":"%s"}\n' \
    "$STALE_TS" > "$REPO37D/.supervisor/logs/sid-case37d.jsonl"
  OUT37D="$(LOOMWRIGHT_STALE_RUN_SECONDS="$bad" bash "$PROJECTOR" "sid-case37d" "$REPO37D" 2>&1)"
  RC37D=$?
  assert_eq "case37d(${bad:-empty}) exit 0" "0" "$RC37D"
  assert_eq "case37d(${bad:-empty}) falls back to the default threshold" "failed" \
    "$(sed -nE 's/^- status:[[:space:]]*//p' "$REPO37D/.supervisor/state.md" 2>/dev/null)"
done

echo "-- 37e. a VALID large threshold is honoured (keeps 37d's fallback claim discriminating) --"
REPO37E="$(init_repo "feature/case37e")"
mkdir -p "$REPO37E/.supervisor/logs"
printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"sid-case37e","cc_session_id":"cc-owner-37e","ts":"%s"}\n' \
  "$STALE_TS" > "$REPO37E/.supervisor/logs/sid-case37e.jsonl"
LOOMWRIGHT_STALE_RUN_SECONDS=99999999999 bash "$PROJECTOR" "sid-case37e" "$REPO37E" >/dev/null 2>&1
assert_eq "case37e large valid threshold keeps the same log running" "running" \
  "$(sed -nE 's/^- status:[[:space:]]*//p' "$REPO37E/.supervisor/state.md" 2>/dev/null)"

echo "== 38. build-state.sh: the pre-first-event window (run-creation seed) =="
# The window this closes: between Context-Keeper's `initialize` and the first
# worker `SubagentStop` there is NO log, so the projector returned on its
# log-exists guard before deriving anything and the staleness backstop could
# never reach a run stranded there. `.supervisor/logs/<id>.owner` — written by
# seed-run-owner.sh at run creation — supplies the two missing facts: WHO owns
# the run and WHEN it began.
seed38_state() {
  # Usage: seed38_state <repo> <run-id> <status> <phase>
  # status and phase are both REQUIRED positionally: the cases below assert on
  # BOTH (a live run's phase must survive), so a shared default for either would
  # disarm the assertion that depends on it.
  local repo="$1" rid="$2" status="$3" phase="$4"
  mkdir -p "$repo/.supervisor"
  cat > "$repo/.supervisor/state.md" <<EOF
## Session
- session_id: $rid
- status: $status
- phase: $phase
- task_id: task-38
EOF
}
seed38_owner() {
  # Usage: seed38_owner <repo> <run-id> <owner-cc-id> <started_at>
  local repo="$1" rid="$2" owner="$3" started="$4"
  mkdir -p "$repo/.supervisor/logs"
  printf 'cc_session_id=%s\nsession_id=%s\nstarted_at=%s\n' \
    "$owner" "$rid" "$started" > "$repo/.supervisor/logs/${rid}.owner"
}
st38() { sed -nE 's/^- status:[[:space:]]*//p' "$1/.supervisor/state.md" 2>/dev/null; }
ph38() { sed -nE 's/^- phase:[[:space:]]*//p'  "$1/.supervisor/state.md" 2>/dev/null; }

echo "-- 38a. STALE seed + no log -> the stranded run reaches a terminal status --"
REPO38A="$(init_repo "feature/case38a")"
seed38_state "$REPO38A" "auto-2026-09-05-050440" "running" "PLAN"
seed38_owner "$REPO38A" "auto-2026-09-05-050440" "cc-owner-38a" "$STALE_TS"
env -u LOOMWRIGHT_STALE_RUN_SECONDS bash "$PROJECTOR" "auto-2026-09-05-050440" "$REPO38A" >/dev/null 2>&1
RC38A=$?
assert_eq "case38a exit 0" "0" "$RC38A"
assert_eq "case38a a run stranded before its first event reads failed" "failed" "$(st38 "$REPO38A")"
assert_eq "case38a phase is the same terminal word a session_end produces" "LOOP" "$(ph38 "$REPO38A")"
assert_eq "case38a non-derived keys are still preserved" "task-38" \
  "$(sed -nE 's/^- task_id:[[:space:]]*//p' "$REPO38A/.supervisor/state.md" 2>/dev/null)"
if [ -e "$REPO38A/.supervisor/logs/auto-2026-09-05-050440.jsonl" ]; then
  no "case38a the projector fabricated a log event — it derives, it never writes the event stream"
else
  ok "case38a no hard-signal event fabricated (the projector only derives)"
fi

echo "-- 38b. control for 38a: a FRESH seed leaves the LIVE run completely alone --"
# Without this control, 38a would also pass under a branch that closed out every
# log-less run on sight. It additionally pins that a live run's PHASE survives:
# writing `running`/`LOOP` here would stamp the terminal phase word onto a run
# that is mid-PLAN, destroying information rather than adding any.
REPO38B="$(init_repo "feature/case38b")"
seed38_state "$REPO38B" "auto-2026-09-05-050441" "running" "PLAN"
seed38_owner "$REPO38B" "auto-2026-09-05-050441" "cc-owner-38b" "$FRESH_TS"
BEFORE38B="$(cksum < "$REPO38B/.supervisor/state.md")"
env -u LOOMWRIGHT_STALE_RUN_SECONDS bash "$PROJECTOR" "auto-2026-09-05-050441" "$REPO38B" >/dev/null 2>&1
assert_eq "case38b a live pre-event run stays running" "running" "$(st38 "$REPO38B")"
assert_eq "case38b the live run's phase is NOT overwritten" "PLAN" "$(ph38 "$REPO38B")"
assert_eq "case38b state.md is byte-unchanged" "$BEFORE38B" "$(cksum < "$REPO38B/.supervisor/state.md")"

echo "-- 38c. control for 38a: NO seed + no log -> unchanged (pre-seed behaviour) --"
REPO38C="$(init_repo "feature/case38c")"
seed38_state "$REPO38C" "auto-2026-09-05-050442" "running" "PLAN"
mkdir -p "$REPO38C/.supervisor/logs"
BEFORE38C="$(cksum < "$REPO38C/.supervisor/state.md")"
env -u LOOMWRIGHT_STALE_RUN_SECONDS bash "$PROJECTOR" "auto-2026-09-05-050442" "$REPO38C" >/dev/null 2>&1
assert_eq "case38c with no seed there is nothing to measure — state.md byte-unchanged" \
  "$BEFORE38C" "$(cksum < "$REPO38C/.supervisor/state.md")"

echo "-- 38d. the seed belongs to a DIFFERENT run than state.md names -> unchanged --"
REPO38D="$(init_repo "feature/case38d")"
seed38_state "$REPO38D" "auto-live-run-38d" "running" "PLAN"
seed38_owner "$REPO38D" "auto-other-run-38d" "cc-owner-38d" "$STALE_TS"
BEFORE38D="$(cksum < "$REPO38D/.supervisor/state.md")"
env -u LOOMWRIGHT_STALE_RUN_SECONDS bash "$PROJECTOR" "auto-other-run-38d" "$REPO38D" >/dev/null 2>&1
assert_eq "case38d another run's verdict is not painted onto this state.md" \
  "$BEFORE38D" "$(cksum < "$REPO38D/.supervisor/state.md")"

echo "-- 38e. an ALREADY-TERMINAL state.md -> unchanged --"
REPO38E="$(init_repo "feature/case38e")"
seed38_state "$REPO38E" "auto-2026-09-05-050443" "completed" "LOOP"
seed38_owner "$REPO38E" "auto-2026-09-05-050443" "cc-owner-38e" "$STALE_TS"
BEFORE38E="$(cksum < "$REPO38E/.supervisor/state.md")"
env -u LOOMWRIGHT_STALE_RUN_SECONDS bash "$PROJECTOR" "auto-2026-09-05-050443" "$REPO38E" >/dev/null 2>&1
assert_eq "case38e a completed run is not re-closed as failed" "completed" "$(st38 "$REPO38E")"
assert_eq "case38e state.md byte-unchanged" "$BEFORE38E" "$(cksum < "$REPO38E/.supervisor/state.md")"

echo "-- 38f. no state.md at all -> none is CREATED (start-fresh preserved) --"
REPO38F="$(init_repo "feature/case38f")"
seed38_owner "$REPO38F" "auto-2026-09-05-050444" "cc-owner-38f" "$STALE_TS"
env -u LOOMWRIGHT_STALE_RUN_SECONDS bash "$PROJECTOR" "auto-2026-09-05-050444" "$REPO38F" >/dev/null 2>&1
if [ -e "$REPO38F/.supervisor/state.md" ]; then
  no "case38f a log-less run created a state.md from nothing"
else
  ok "case38f absent state.md still means start-fresh, never a fabricated one"
fi

echo "-- 38g. a malformed started_at is treated as absent, never as arithmetic input --"
for bad in "not-a-timestamp" "2020-01-01" ""; do
  REPO38G="$(init_repo "feature/case38g-${bad:-empty}")"
  seed38_state "$REPO38G" "auto-38g" "running" "PLAN"
  seed38_owner "$REPO38G" "auto-38g" "cc-owner-38g" "$bad"
  BEFORE38G="$(cksum < "$REPO38G/.supervisor/state.md")"
  OUT38G="$(env -u LOOMWRIGHT_STALE_RUN_SECONDS bash "$PROJECTOR" "auto-38g" "$REPO38G" 2>&1)"
  RC38G=$?
  assert_eq "case38g(${bad:-empty}) exit 0" "0" "$RC38G"
  assert_eq "case38g(${bad:-empty}) state.md byte-unchanged" "$BEFORE38G" "$(cksum < "$REPO38G/.supervisor/state.md")"
done

echo "-- 38h. the SEED owner beats a foreign first log line for the age measurement --"
# The precedence, measured on the projector side. The log's first line is a
# FOREIGN session with a FRESH timestamp — under the old first-line-only rule
# that session was the owner and the run looked alive forever. The seed names
# the true owner, who has emitted nothing, so the run's own start instant is the
# newest owner-originated evidence and the backstop can finally see it is stale.
REPO38H="$(init_repo "feature/case38h")"
seed38_state "$REPO38H" "auto-38h" "running" "EXECUTE"
seed38_owner "$REPO38H" "auto-38h" "cc-true-owner-38h" "$STALE_TS"
printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"auto-38h","cc_session_id":"cc-foreign-38h","ts":"%s"}\n' \
  "$FRESH_TS" > "$REPO38H/.supervisor/logs/auto-38h.jsonl"
env -u LOOMWRIGHT_STALE_RUN_SECONDS bash "$PROJECTOR" "auto-38h" "$REPO38H" >/dev/null 2>&1
assert_eq "case38h a fresh FOREIGN first line no longer keeps a stale run alive" "failed" "$(st38 "$REPO38H")"

echo "-- 38i. control for 38h: a fresh line from the SEEDED owner keeps it running --"
# Without this control, 38h would also pass if the seed had simply made every
# log-bearing run read stale.
REPO38I="$(init_repo "feature/case38i")"
seed38_state "$REPO38I" "auto-38i" "running" "EXECUTE"
seed38_owner "$REPO38I" "auto-38i" "cc-true-owner-38i" "$STALE_TS"
printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"auto-38i","cc_session_id":"cc-true-owner-38i","ts":"%s"}\n' \
  "$FRESH_TS" > "$REPO38I/.supervisor/logs/auto-38i.jsonl"
env -u LOOMWRIGHT_STALE_RUN_SECONDS bash "$PROJECTOR" "auto-38i" "$REPO38I" >/dev/null 2>&1
assert_eq "case38i a fresh OWNER line still keeps the run running" "running" "$(st38 "$REPO38I")"
assert_eq "case38i and the run is in EXECUTE, derived from its own event" "EXECUTE" "$(ph38 "$REPO38I")"

echo "== 39. reproject-state-on-terminal.sh: reaching a run stranded with NO log =="
# Case 33 covers the arm that needs a `session_end` in the log. A run
# stranded before its first event has no log at all, and nothing else can invoke
# the projector there — the emitters need a worker completion, and a KILLED
# terminal never reaches `SessionEnd` so the close-out cannot fire either. This
# arm is the only path by which such a run ever leaves `running`.
echo "-- 39a. no log + a seed older than the threshold -> the projector is invoked --"
REPO39A="$(init_repo "feature/case39a")"
seed38_state "$REPO39A" "auto-39a" "running" "PLAN"
seed38_owner "$REPO39A" "auto-39a" "cc-owner-39a" "$STALE_TS"
# The GUARD reads mtime (cheap, no date parsing); the projector re-decides from
# the seed's `started_at` field. Both must be stale for the flip to happen, so
# both are set stale here — and 39b/39c below isolate which one is doing what.
touch -t 202001010000 "$REPO39A/.supervisor/logs/auto-39a.owner" 2>/dev/null || true
OUT39A="$( cd "$REPO39A" && env -u LOOMWRIGHT_STALE_RUN_SECONDS "$REALBASH" "$REPROJECT_HOOK" 2>&1 )"
RC39A=$?
assert_eq "case39a exit 0" "0" "$RC39A"
assert_eq "case39a a log-less stranded run finally reaches a terminal status" "failed" "$(st38 "$REPO39A")"

echo "-- 39b. control for 39a: a FRESH seed leaves the live run byte-identical --"
# STATED PRECISELY, because the loose reading overclaims: this pins the
# END-TO-END behaviour (guard + projector), not the hook's mtime guard in
# isolation. Measured: deleting that guard entirely leaves this suite 189/189
# green, because build-state.sh refuses the same case independently. That is
# defence in depth working as intended, and it means the mtime guard is a COST
# gate — it decides only whether the projector is invoked, never what it writes.
# The correctness half is 38b, which a mutation DOES turn red.
REPO39B="$(init_repo "feature/case39b")"
seed38_state "$REPO39B" "auto-39b" "running" "PLAN"
seed38_owner "$REPO39B" "auto-39b" "cc-owner-39b" "$FRESH_TS"
BEFORE39B="$(cksum < "$REPO39B/.supervisor/state.md")"
OUT39B="$( cd "$REPO39B" && env -u LOOMWRIGHT_STALE_RUN_SECONDS "$REALBASH" "$REPROJECT_HOOK" 2>&1 )"
assert_eq "case39b exit 0" "0" "$?"
assert_eq "case39b a live pre-event run is left byte-identical" "$BEFORE39B" "$(cksum < "$REPO39B/.supervisor/state.md")"

echo "-- 39c. control for 39a: with NO seed nothing happens at all --"
# Isolates the SEED as the thing that authorised 39a — 39a and 39c differ in
# exactly one input — rather than "any log-less non-terminal state.md now gets
# closed out". Like 39b this is an end-to-end pin: the hook's `[ -f "$OWNER_FILE" ]`
# guard and the projector's own seed guard both refuse here.
REPO39C="$(init_repo "feature/case39c")"
seed38_state "$REPO39C" "auto-39c" "running" "PLAN"
mkdir -p "$REPO39C/.supervisor/logs"
BEFORE39C="$(cksum < "$REPO39C/.supervisor/state.md")"
OUT39C="$( cd "$REPO39C" && env -u LOOMWRIGHT_STALE_RUN_SECONDS "$REALBASH" "$REPROJECT_HOOK" 2>&1 )"
assert_eq "case39c exit 0" "0" "$?"
assert_eq "case39c no seed, no reach — state.md byte-unchanged" "$BEFORE39C" "$(cksum < "$REPO39C/.supervisor/state.md")"

echo "== 40. emitter: agent_scope — WHICH THREAD, from the payload transcript path only =="
# The sibling of case 36. `agent_type` answers WHICH ROLE and is often absent;
# `agent_scope` answers WHICH THREAD and is derivable from a path the payload
# already carries, which is what lets a reader tell the session's own thread
# apart from an agent whose identity is genuinely unknown. Byte-parallel with
# test-token-ledger.sh case 20 — the two emitters must never diverge here.
# One repo PER sub-case, for the same re-projection reason case 36 gives.
REPO40A="$(init_repo "feature/case40a")"
P40A="$PAYLOAD_DIR/p40a.json"
jq -n '{session_id:"sid-case40a", agent_id:"a40a",
        transcript_path:"/nonexistent/projects/proj/sid-case40a.jsonl",
        hook_event_name:"SubagentStop"}' > "$P40A"
OUT40A="$(run_emitter "$REPO40A" "$P40A")"
assert_eq "case40a exit 0" "0" "$(get_rc "$OUT40A")"
LINE40A="$(tail -1 "$REPO40A/.supervisor/logs/sid-case40a.jsonl" 2>/dev/null)"
assert_eq "case40a session-named transcript ⇒ agent_scope main" "main" \
  "$(printf '%s' "$LINE40A" | jq -r '.agent_scope // empty')"
assert_eq "case40a agent_type still ABSENT (scope is not a role)" "false" \
  "$(printf '%s' "$LINE40A" | jq -r 'has("agent_type")')"

REPO40B="$(init_repo "feature/case40b")"
P40B="$PAYLOAD_DIR/p40b.json"
jq -n '{session_id:"sid-case40b", agent_id:"a40b",
        transcript_path:"/nonexistent/projects/proj/sid-case40b.jsonl",
        agent_transcript_path:"/nonexistent/projects/proj/sid-case40b/subagents/agent-a40b.jsonl",
        hook_event_name:"SubagentStop"}' > "$P40B"
OUT40B="$(run_emitter "$REPO40B" "$P40B")"
assert_eq "case40b exit 0" "0" "$(get_rc "$OUT40B")"
assert_eq "case40b agent-<id> transcript ⇒ agent_scope subagent" "subagent" \
  "$(tail -1 "$REPO40B/.supervisor/logs/sid-case40b.jsonl" 2>/dev/null | jq -r '.agent_scope // empty')"

REPO40C="$(init_repo "feature/case40c")"
P40C="$PAYLOAD_DIR/p40c.json"
jq -n '{session_id:"sid-case40c", agent_id:"a40c",
        transcript_path:"/nonexistent/projects/proj/unrelated.jsonl",
        hook_event_name:"SubagentStop"}' > "$P40C"
OUT40C="$(run_emitter "$REPO40C" "$P40C")"
assert_eq "case40c exit 0" "0" "$(get_rc "$OUT40C")"
LINE40C="$(tail -1 "$REPO40C/.supervisor/logs/sid-case40c.jsonl" 2>/dev/null)"
assert_eq "case40c unrecognised transcript ⇒ agent_scope key ABSENT" "false" \
  "$(printf '%s' "$LINE40C" | jq -r 'has("agent_scope")')"
assert_eq "case40c the event line is still written" "subtask_complete" \
  "$(printf '%s' "$LINE40C" | jq -r '.event')"

# 40d — THE ANTI-VACUITY ARM (see case 20d): an agent_transcript_path that does
# not name THIS agent must not fall through to `main` on the strength of the
# session-named transcript_path beside it.
REPO40D="$(init_repo "feature/case40d")"
P40D="$PAYLOAD_DIR/p40d.json"
jq -n '{session_id:"sid-case40d", agent_id:"a40d",
        transcript_path:"/nonexistent/projects/proj/sid-case40d.jsonl",
        agent_transcript_path:"/nonexistent/projects/proj/sid-case40d/subagents/agent-someone-else.jsonl",
        hook_event_name:"SubagentStop"}' > "$P40D"
OUT40D="$(run_emitter "$REPO40D" "$P40D")"
assert_eq "case40d exit 0" "0" "$(get_rc "$OUT40D")"
assert_eq "case40d agent transcript present but unmatched ⇒ ABSENT, never main" "false" \
  "$(tail -1 "$REPO40D/.supervisor/logs/sid-case40d.jsonl" 2>/dev/null | jq -r 'has("agent_scope")')"

# 40e — THE TWO COPIES ARE BYTE-IDENTICAL, asserted rather than claimed. Both
# emitters carry this block verbatim, and TELEMETRY.md says so; a claim about two
# files staying in step is worth exactly as much as the check that compares them
# (the `loom_run_owner_seed` precedent in test-seed-run-owner.sh). The extractor
# is anchored on the block's own first and last lines, so a copy that loses
# either end fails here too rather than silently comparing a shorter region.
scope_block() {
  awk '/^# `agent_scope`: WHICH THREAD/{f=1} f{print} f&&/^    event\["agent_scope"\] = _scope$/{exit}' "$1" 2>/dev/null
}
SB_LEDGER="$(scope_block "$SCRIPT_DIR/emit-token-ledger.sh")"
SB_PROGRESS="$(scope_block "$EMITTER")"
if [ -z "$SB_PROGRESS" ] || [ -z "$SB_LEDGER" ]; then
  no "case40e agent_scope block extracted from BOTH emitters (progress=$(printf '%s' "$SB_PROGRESS" | wc -l | tr -d ' ') lines, ledger=$(printf '%s' "$SB_LEDGER" | wc -l | tr -d ' ') lines)"
else
  ok "case40e the agent_scope block is extractable from both emitters (anti-vacuity: neither side is empty)"
  assert_eq "case40e the two copies are byte-identical" "same" \
    "$( [ "$SB_PROGRESS" = "$SB_LEDGER" ] && echo same || echo differ )"
fi

# 40f — the branch the docs used to describe wrongly, mirrored from
# test-token-ledger.sh case 20f. `agent_id` gates the SUBAGENT arm only: that arm
# claims the transcript belongs to THIS agent and cannot be answered without an
# id, while `main` compares the path against cc_session_id and needs none. So a
# payload with a session-named transcript and no agent_id still records `main` —
# the fact is known and is not discarded, and nothing downstream is misled, since
# build-floor.sh builds lane rows only from lines that carry an agent_id.
REPO40F="$(init_repo "feature/case40f")"
P40F="$PAYLOAD_DIR/p40f.json"
jq -n '{session_id:"sid-case40f",
        transcript_path:"/nonexistent/projects/proj/sid-case40f.jsonl",
        hook_event_name:"SubagentStop"}' > "$P40F"
OUT40F="$(run_emitter "$REPO40F" "$P40F")"
assert_eq "case40f exit 0" "0" "$(get_rc "$OUT40F")"
LINE40F="$(tail -1 "$REPO40F/.supervisor/logs/sid-case40f.jsonl" 2>/dev/null)"
assert_eq "case40f session-named transcript with NO agent_id still ⇒ main (agent_id gates only the subagent arm)" "main" \
  "$(printf '%s' "$LINE40F" | jq -r '.agent_scope // empty')"
assert_eq "case40f and the line carries no agent_id to have gated it" "false" \
  "$(printf '%s' "$LINE40F" | jq -r 'has("agent_id")')"

echo "== 41. result_block_present (v15.79.0) — presence, absence, and OMISSION-when-key-absent =="
# 41a: last_assistant_message present WITH a WORKER_RESULT fence -> true.
REPO41A="$(init_repo "feature/case41a")"
P41A="$PAYLOAD_DIR/p41a.json"
jq -n '{session_id:"sid-case41a", agent_id:"a41a", agent_type:"loomwright:worker",
        last_assistant_message:"## WORKER_RESULT\n- status: completed\n"}' > "$P41A"
OUT41A="$(run_emitter "$REPO41A" "$P41A")"
assert_eq "case41a exit 0" "0" "$(get_rc "$OUT41A")"
LINE41A="$(tail -1 "$REPO41A/.supervisor/logs/sid-case41a.jsonl" 2>/dev/null)"
assert_eq "case41a result_block_present true" "true" "$(printf '%s' "$LINE41A" | jq -r '.result_block_present')"

# 41b: last_assistant_message present WITHOUT a WORKER_RESULT fence -> false.
REPO41B="$(init_repo "feature/case41b")"
P41B="$PAYLOAD_DIR/p41b.json"
jq -n '{session_id:"sid-case41b", agent_id:"a41b", agent_type:"loomwright:worker",
        last_assistant_message:"just some prose, no result block here"}' > "$P41B"
OUT41B="$(run_emitter "$REPO41B" "$P41B")"
assert_eq "case41b exit 0" "0" "$(get_rc "$OUT41B")"
LINE41B="$(tail -1 "$REPO41B/.supervisor/logs/sid-case41b.jsonl" 2>/dev/null)"
assert_eq "case41b result_block_present false (no fence, but key present)" "false" \
  "$(printf '%s' "$LINE41B" | jq -r '.result_block_present')"

# 41c: last_assistant_message key ABSENT entirely -> result_block_present key
# OMITTED (never a guessed false — this is the "unknown" derivation case).
REPO41C="$(init_repo "feature/case41c")"
P41C="$PAYLOAD_DIR/p41c.json"
jq -n '{session_id:"sid-case41c", agent_id:"a41c", agent_type:"loomwright:worker"}' > "$P41C"
OUT41C="$(run_emitter "$REPO41C" "$P41C")"
assert_eq "case41c exit 0" "0" "$(get_rc "$OUT41C")"
LINE41C="$(tail -1 "$REPO41C/.supervisor/logs/sid-case41c.jsonl" 2>/dev/null)"
assert_eq "case41c result_block_present key ABSENT (no last_assistant_message at all)" "false" \
  "$(printf '%s' "$LINE41C" | jq -r 'has("result_block_present")')"

# 41d MUTATION CONTROL: with the fence-detection import short-circuited (module
# unresolvable), a fixture that legitimately has NO WORKER_RESULT fence must
# NOT read as clean/omitted — it must OMIT the key just like 41c (a
# detection-failed case is not a "false" verdict either), proving the
# detection path is actually exercised rather than vacuously true. Simulated
# by running a scripts_copy() whose result_block_parser.py is deleted, so the
# copy's import fails. The tracked module is never touched (asserted below).
RBP="$SCRIPT_DIR/result_block_parser.py"
if [ -f "$RBP" ] && RBP_COPY="$(scripts_copy)"; then
  RBP_SUM_BEFORE="$(cksum < "$RBP")"
  rm -f "$RBP_COPY/result_block_parser.py"
  REPO41D="$(init_repo "feature/case41d")"
  P41D="$PAYLOAD_DIR/p41d.json"
  jq -n '{session_id:"sid-case41d", agent_id:"a41d", agent_type:"loomwright:worker",
          last_assistant_message:"no fence here either"}' > "$P41D"
  OUT41D="$(EMITTER="$RBP_COPY/emit-progress-event.sh" run_emitter "$REPO41D" "$P41D")"
  assert_eq "case41d the TRACKED result_block_parser.py was never touched (only the private copy's was removed)" \
    "$RBP_SUM_BEFORE" "$(cksum < "$RBP" 2>/dev/null)"
  assert_eq "case41d(mutation) exit 0 even with detection module missing" "0" "$(get_rc "$OUT41D")"
  LINE41D="$(tail -1 "$REPO41D/.supervisor/logs/sid-case41d.jsonl" 2>/dev/null)"
  assert_eq "case41d(mutation) result_block_present key OMITTED when detection unavailable (never guessed false)" \
    "false" "$(printf '%s' "$LINE41D" | jq -r 'has("result_block_present")')"
else
  no "case41d(mutation) result_block_parser.py not found at expected path, or the scripts copy failed — cannot mutate"
fi

# 41e/41f: REAL payload shape (captured 2026-09-27) — the worker's report
# reaches the parent via a SubagentHandback tool call; last_assistant_message
# is a recap that only NAMES the block. result_block_present must follow the
# RESOLVED text (the same resolution validate-worker-result.py runs), so a
# worker that did emit its block is not derived `ended_without_result`.
HB_MAT="$SCRIPT_DIR/fixtures/subagentstop-handback-real-shape/materialize.py"
HB_BLOCK="$PAYLOAD_DIR/hb41-block.md"
printf '## WORKER_RESULT\n- status: completed\n' > "$HB_BLOCK"
REPO41E="$(init_repo "feature/case41e")"
P41E="$PAYLOAD_DIR/p41e.json"
python3 "$HB_MAT" "$PAYLOAD_DIR/hb41e" loomwright:loomwright:worker "$HB_BLOCK" \
  "Done. I sent back the WORKER_RESULT block." --cwd "$REPO41E" \
  | jq '.session_id = "sid-case41e"' > "$P41E"
OUT41E="$(run_emitter "$REPO41E" "$P41E")"
assert_eq "case41e exit 0" "0" "$(get_rc "$OUT41E")"
LINE41E="$(tail -1 "$REPO41E/.supervisor/logs/sid-case41e.jsonl" 2>/dev/null)"
assert_eq "case41e result_block_present true (block only in the SubagentHandback message, real payload shape)" \
  "true" "$(printf '%s' "$LINE41E" | jq -r '.result_block_present')"
# 41f: same real shape, NO handback in the transcript -> an actual scan -> false.
REPO41F="$(init_repo "feature/case41f")"
P41F="$PAYLOAD_DIR/p41f.json"
python3 "$HB_MAT" "$PAYLOAD_DIR/hb41f" loomwright:loomwright:worker - \
  "Done. I sent back the WORKER_RESULT block." --cwd "$REPO41F" \
  | jq '.session_id = "sid-case41f"' > "$P41F"
OUT41F="$(run_emitter "$REPO41F" "$P41F")"
LINE41F="$(tail -1 "$REPO41F/.supervisor/logs/sid-case41f.jsonl" 2>/dev/null)"
assert_eq "case41f result_block_present false (recap names the block, no handback carries it)" \
  "false" "$(printf '%s' "$LINE41F" | jq -r '.result_block_present')"

echo "== 42. rejected / stop_hook_active (v15.83.0) — a validator-rejected stop is recorded, never guessed =="
# The emitter re-runs the REAL sibling validator (validate-worker-result.py, next
# to it on disk) on the same payload bytes and records `rejected: true` iff that
# validator printed `{"decision": "block", …}`. Two fixtures: MALFORMED (a fence
# with only `status`, missing every other required field — rule 1) and VALID (a
# schema_version 2 block that satisfies rules 1-9 incl. rule 3's tier-5 summary
# evidence). 42a pins the malformed verdict to WHATEVER THE REAL VALIDATOR
# CURRENTLY PRINTS — `rejected` must equal (its stdout `.decision == "block"`) —
# so this case is true both before and after the validator's own decision-shape
# change (CHANGELOG v15.82.0: `{"ok": …}` → `{}` / `{"decision": "block"}`); the
# legacy shape never blocked the runtime, so `false` is the correct value on it.
# 42e/42f/42g then substitute a STUB validator to prove the value is derived from
# the validator's actual stdout (mutation control), not hard-coded.
VALIDATOR="$SCRIPT_DIR/validate-worker-result.py"
LAM_MALFORMED="## WORKER_RESULT\n- status: completed\n"
LAM_VALID="Wrote .worker-summary.md\n\n## WORKER_RESULT\n- schema_version: 2\n- task_id: T-42\n- status: completed\n- files_modified: [src/a.py]\n- summary: did the thing\n- outputs_verified: []\n- outputs_gap: \"\"\n- self_review: [{part: checklist, result: held, evidence: walked}, {part: repro, result: held, evidence: repro}, {part: sweep, result: n/a, evidence: unchanged}, {part: invariants, result: n/a, evidence: absent}]\n"

# 42a: MALFORMED fixture, real validator, stop_hook_active:false (a FIRST stop).
REPO42A="$(init_repo "feature/case42a")"
P42A="$PAYLOAD_DIR/p42a.json"
jq -n --arg lam "$LAM_MALFORMED" '{session_id:"sid-case42a", agent_id:"a42a", agent_type:"loomwright:worker",
        stop_hook_active:false, last_assistant_message:($lam | gsub("\\\\n"; "\n"))}' > "$P42A"
REAL42A="$(cd "$REPO42A" && python3 "$VALIDATOR" < "$P42A" 2>/dev/null | jq -r 'if .decision == "block" then "true" else "false" end' 2>/dev/null)"
OUT42A="$(run_emitter "$REPO42A" "$P42A")"
assert_eq "case42a exit 0" "0" "$(get_rc "$OUT42A")"
LINE42A="$(tail -1 "$REPO42A/.supervisor/logs/sid-case42a.jsonl" 2>/dev/null)"
assert_eq "case42a rejected key PRESENT (real validator ran and printed a JSON object)" "true" \
  "$(printf '%s' "$LINE42A" | jq -r 'has("rejected")')"
assert_eq "case42a rejected == (real validator stdout .decision == \"block\") on the MALFORMED fixture (currently: $REAL42A)" \
  "$REAL42A" "$(printf '%s' "$LINE42A" | jq -r '.rejected')"
assert_eq "case42a stop_hook_active:false copied verbatim (a rejected FIRST stop carries false — it is not the rejection signal)" \
  "false" "$(printf '%s' "$LINE42A" | jq -r '.stop_hook_active')"
assert_eq "case42a result_block_present still true (a malformed fence is still a fence)" \
  "true" "$(printf '%s' "$LINE42A" | jq -r '.result_block_present')"

# 42b: VALID fixture, real validator, stop_hook_active:true (the accepted RETRY).
REPO42B="$(init_repo "feature/case42b")"
P42B="$PAYLOAD_DIR/p42b.json"
jq -n --arg lam "$LAM_VALID" '{session_id:"sid-case42b", agent_id:"a42b", agent_type:"loomwright:worker",
        stop_hook_active:true, last_assistant_message:($lam | gsub("\\\\n"; "\n"))}' > "$P42B"
OUT42B="$(run_emitter "$REPO42B" "$P42B")"
assert_eq "case42b exit 0" "0" "$(get_rc "$OUT42B")"
LINE42B="$(tail -1 "$REPO42B/.supervisor/logs/sid-case42b.jsonl" 2>/dev/null)"
assert_eq "case42b VALID block -> rejected:false (the accepted retry is the terminal row)" \
  "false" "$(printf '%s' "$LINE42B" | jq -r '.rejected')"
assert_eq "case42b stop_hook_active:true copied verbatim" "true" "$(printf '%s' "$LINE42B" | jq -r '.stop_hook_active')"

# 42c: stop_hook_active ABSENT -> key omitted; NON-BOOLEAN -> key omitted (payload
# only, never coerced).
REPO42C="$(init_repo "feature/case42c")"
P42C1="$PAYLOAD_DIR/p42c1.json"; P42C2="$PAYLOAD_DIR/p42c2.json"
jq -n --arg lam "$LAM_VALID" '{session_id:"sid-case42c", agent_id:"a42c1", agent_type:"loomwright:worker",
        last_assistant_message:($lam | gsub("\\\\n"; "\n"))}' > "$P42C1"
jq -n --arg lam "$LAM_VALID" '{session_id:"sid-case42c", agent_id:"a42c2", agent_type:"loomwright:worker",
        stop_hook_active:"yes", last_assistant_message:($lam | gsub("\\\\n"; "\n"))}' > "$P42C2"
run_emitter "$REPO42C" "$P42C1" >/dev/null
OUT42C="$(run_emitter "$REPO42C" "$P42C2")"
assert_eq "case42c exit 0" "0" "$(get_rc "$OUT42C")"
assert_eq "case42c stop_hook_active ABSENT from payload -> key OMITTED" "false" \
  "$(sed -n 1p "$REPO42C/.supervisor/logs/sid-case42c.jsonl" | jq -r 'has("stop_hook_active")')"
assert_eq "case42c stop_hook_active non-boolean in payload -> key OMITTED (never coerced)" "false" \
  "$(sed -n 2p "$REPO42C/.supervisor/logs/sid-case42c.jsonl" | jq -r 'has("stop_hook_active")')"

# 42d/42e/42f/42g share one scripts_copy(): the validator is deleted / stubbed in
# the COPY and the copy's emitter runs, so the tracked validator is never touched
# (same discipline as 41d; asserted at the end of the block).
if [ -f "$VALIDATOR" ] && VAL_COPY="$(scripts_copy)"; then
  VAL_SUM_BEFORE="$(cksum < "$VALIDATOR")"
  MUT_VALIDATOR="$VAL_COPY/validate-worker-result.py"
  MUT_EMITTER="$VAL_COPY/emit-progress-event.sh"
  rm -f "$MUT_VALIDATOR"

  # 42d: validator ABSENT -> rejected key OMITTED (a missing sibling cannot have
  # blocked anything; the reader derives unknown, consumers treat it as terminal
  # exactly like a pre-v15.83.0 row), still exit 0, row still written.
  REPO42D="$(init_repo "feature/case42d")"
  P42D="$PAYLOAD_DIR/p42d.json"
  jq -n --arg lam "$LAM_MALFORMED" '{session_id:"sid-case42d", agent_id:"a42d", agent_type:"loomwright:worker",
          last_assistant_message:($lam | gsub("\\\\n"; "\n"))}' > "$P42D"
  OUT42D="$(EMITTER="$MUT_EMITTER" run_emitter "$REPO42D" "$P42D")"
  assert_eq "case42d exit 0 with the validator missing" "0" "$(get_rc "$OUT42D")"
  LINE42D="$(tail -1 "$REPO42D/.supervisor/logs/sid-case42d.jsonl" 2>/dev/null)"
  assert_eq "case42d row still written (event)" "subtask_complete" "$(printf '%s' "$LINE42D" | jq -r '.event')"
  assert_eq "case42d rejected key OMITTED when the validator is absent (never a guessed boolean)" "false" \
    "$(printf '%s' "$LINE42D" | jq -r 'has("rejected")')"

  # 42e MUTATION CONTROL: a STUB validator that ALWAYS prints the block decision
  # must make the VALID fixture read rejected:true — proving the value comes from
  # the validator's stdout and not from the emitter's own reading of the block.
  printf '%s\n' '#!/usr/bin/env python3' 'import sys; sys.stdin.read()' \
    'print("{\"decision\": \"block\", \"reason\": \"stub: always block\"}")' > "$MUT_VALIDATOR"
  REPO42E="$(init_repo "feature/case42e")"
  OUT42E="$(EMITTER="$MUT_EMITTER" run_emitter "$REPO42E" "$P42B")"
  assert_eq "case42e(mutation) exit 0" "0" "$(get_rc "$OUT42E")"
  LINE42E="$(tail -1 "$REPO42E/.supervisor/logs/sid-case42b.jsonl" 2>/dev/null)"
  assert_eq "case42e(mutation) stub validator printing decision:block flips the VALID fixture to rejected:true — the field is derived from the validator's stdout" \
    "true" "$(printf '%s' "$LINE42E" | jq -r '.rejected')"

  # 42f: a stub printing the LEGACY prompt-hook response shape ({"ok": false}) is
  # NOT a block decision — the runtime never blocked on it, so the stop IS terminal
  # and rejected must be false (the two-dialect rule, docs/HOOKS.md).
  printf '%s\n' '#!/usr/bin/env python3' 'import sys; sys.stdin.read()' \
    'print("{\"ok\": false, \"reason\": \"stub: legacy shape\"}")' > "$MUT_VALIDATOR"
  REPO42F="$(init_repo "feature/case42f")"
  OUT42F="$(EMITTER="$MUT_EMITTER" run_emitter "$REPO42F" "$P42A")"
  assert_eq "case42f exit 0" "0" "$(get_rc "$OUT42F")"
  LINE42F="$(tail -1 "$REPO42F/.supervisor/logs/sid-case42a.jsonl" 2>/dev/null)"
  assert_eq "case42f legacy {\"ok\": false} is not a block decision -> rejected:false (that shape never blocked the runtime)" \
    "false" "$(printf '%s' "$LINE42F" | jq -r '.rejected')"

  # 42g: a stub printing NOT-JSON -> rejected key OMITTED (unparseable is not a
  # verdict), exit 0, row still written.
  printf '%s\n' '#!/usr/bin/env python3' 'import sys; sys.stdin.read()' 'print("not json at all")' > "$MUT_VALIDATOR"
  REPO42G="$(init_repo "feature/case42g")"
  OUT42G="$(EMITTER="$MUT_EMITTER" run_emitter "$REPO42G" "$P42A")"
  assert_eq "case42g exit 0" "0" "$(get_rc "$OUT42G")"
  LINE42G="$(tail -1 "$REPO42G/.supervisor/logs/sid-case42a.jsonl" 2>/dev/null)"
  assert_eq "case42g row still written" "subtask_complete" "$(printf '%s' "$LINE42G" | jq -r '.event')"
  assert_eq "case42g unparseable validator stdout -> rejected key OMITTED" "false" \
    "$(printf '%s' "$LINE42G" | jq -r 'has("rejected")')"

  assert_eq "case42 the TRACKED validator was never touched (every stub went into the private copy)" \
    "$VAL_SUM_BEFORE" "$(cksum < "$VALIDATOR" 2>/dev/null)"
else
  no "case42d-g validate-worker-result.py not found at expected path, or the scripts copy failed — cannot exercise the validator seam"
fi

# 42h: hooks.json wires the validator and this emitter on the SAME matcher — the
# premise of re-running the validator here. If either moves, the re-derived
# decision no longer mirrors what the runtime saw.
HOOKS_JSON="$SCRIPT_DIR/../hooks/hooks.json"
SAME_MATCHER="$(jq -r '.hooks.SubagentStop[] | select(.matcher == "loomwright:worker") | [.hooks[].command] | join("\n")' "$HOOKS_JSON" 2>/dev/null)"
case "$SAME_MATCHER" in
  *validate-worker-result.py*emit-progress-event.sh*) ok "case42h hooks.json runs validate-worker-result.py and emit-progress-event.sh on the same loomwright:worker SubagentStop matcher" ;;
  *) no "case42h hooks.json no longer wires validate-worker-result.py + emit-progress-event.sh together on loomwright:worker — the re-derived decision would not mirror the runtime's" ;;
esac

echo "== real repo .supervisor/logs untouched =="
assert_eq "real logs snapshot unchanged" "$REAL_BEFORE" "$(snapshot_real)"

echo ""
echo "RESULT  pass=$PASS_COUNT  fail=$FAIL_COUNT"
if [ "$FAIL_COUNT" -eq 0 ]; then
  exit 0
fi
exit 1
