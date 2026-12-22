#!/usr/bin/env bash
# test-guard-finalize-publish.sh — static suite for guard-finalize-publish.sh (automate-followups/33
# Part B): the FINALIZE point 5 marker writer and the fail-CLOSED PreToolUse[Bash] publish guard.
#
# Every case runs in a mktemp git repo with a hand-built `.supervisor/state.md` + session log; the
# guard is driven with CLAUDE_PROJECT_DIR pointed at it and a synthetic PreToolUse[Bash] payload on
# stdin. No network, no gh, no Docker. bash 3.2 / BSD userland safe.
#
# Covers (V3): push before the check -> denied (exit 2 + permissionDecision deny); gh pr create and
# chained `cd … && git push` / `git -C … push` forms and git/gh GLOBAL options before the subcommand
# (`git --no-pager push`, `gh -R o/r pr create`) -> denied, with a fixed-regex mutation control;
# after a passing check -> allowed; HEAD moved after the check -> denied; --skip-children-check -> allowed and recorded `skipped`;
# non-Supervisor session / terminal session / drain push from another branch / non-publish command
# -> allowed; the inert path needs no jq; session join via the log-owner cc_session_id (state.md
# plugin id != payload id, owner == payload id -> ACTIVE); another session (owner != payload id) on
# the run's checkout + branch -> still denied (owner decision 2026-11-12; only scope allows — see the
# "scope by publish target" block); the writer refuses on `unsettled` (no marker) and removes
# a stale marker; the hooks.json leaf exists with NO `|| true`; MUTATION CONTROL: removing the marker
# check flips "push before check" to allowed.
# Hardening (fix-now re-pass): F2 a missing session log -> writer refuses, no marker; zero identity
# rows -> marker `no_identity_rows` (never `settled`) that the guard accepts. F3 a linked-worktree
# project dir finds the main worktree's `.supervisor/` (guard ACTIVE, write-marker writes there); the
# detached review-drain sibling stays allowed; bold-format state.md is read. F4 wrapper / nesting /
# quoting / continuation forms of a publish -> denied, non-publish look-alikes -> allowed. Each fix
# has a mutation control that removes it and watches its cases flip.
# Re-drain round 1: redirections — a redirect's `&` (`2>&1`, `>&2`, `&>f`) never cuts a segment and
# redirect words (`>/dev/null`, `2>err.log`) never stand in for the subcommand, so `git 2>&1 push` /
# `gh 2>&1 pr create` are denied while a real background `x & git push` still splits and
# `git stash push 2>&1` stays allowed; two mutation controls (no AMP swap, no redirect tokenizing).
# expect-id (agnostic-phase1/02): a worker id recorded under state.md's `## Worker Results` with no
# terminal row -> writer refuses children_unsettled, no marker, even with no agent_identity row; its
# terminal row -> settled; an explicit `--expect-id` arg is checked too; `--skip-children-check` works
# in any position; an unknown argument refuses bad_args; a mutation control drops the recorded ids.
# worker_results_unparsed (fix-now, owner decision): the heading, `agent_id:` bullet, `worker_id:`,
# pipe-separated bold bullet and YAML-continuation shapes each yield their id; a table-only section
# (and a table row carrying the key) refuses worker_results_unparsed, removing a stale marker and
# writing none; an empty / `(empty)` section is unchanged; `--skip-children-check` still writes
# `skipped`; a mutation control drops the refusal and watches the table-only case pass again.
# #717: label headings (`### worker-1`, `### subtask-1-worker`) beside settled real ids in a log WITH
# identity rows -> marker settled, labels listed under ignored_worker_result_labels; an unsettled
# identity row, an id-shaped heading with no row (either case), and a label with NO identity rows still refuse;
# a mutation control expects the labels again and watches the settled run refuse.
#
# Quote-aware split (#1049 / #1030): a separator, cd, pushd, popd or git -C inside quotes is text (the
# fail-open rows deny, the #1030 parenthesised titles are allowed); every construct that runs code inside
# or around quotes (a double-quoted $( ), a backtick, an escaped paren, $'…', an unterminated quote, a
# complex ${…}, a marker byte, a stdin shell, a here-doc) falls back; a mutation control per rule, each
# naming the path it pins (the scanner or the fallback). Changed cases: docs/evidence/finalize-publish-quote-aware-split.md.
#
# Stale walk-only roots (#1048): a sibling worktree's `running` state.md reached only by the repo-wide
# walk is passed as STALE when its own log ends in session_end (L1, also through the CHECK_ROOTS loop)
# or all its activity is older than LOOMWRIGHT_STALE_RUN_SECONDS (L2, each source pinned) with no live
# run.lock; it stays LIVE (denied) with a live lock (L3), fresh evidence (L4) — also under a threshold
# override below the guard's floor, or a log ts / seed in the future (L4b) — run-lock.sh missing (L5),
# a degraded lock inside its lease (L7), an unparseable timestamp, for a command the guard could not
# parse (L8), a held lock whose meta is empty, missing or unreadable (L9) and an E1 jq that exits
# non-zero (L10), and under host mode with no gate dir yet or an unsafe one (L11, with a resolved-gate-dir
# positive control); a KNOWN target in that sibling stays gated (L6). Controls m1-m13, one per rule part.
#
# HARNESS RULE: never pipe a producer into the guard — the inert paths exit 0 without reading stdin,
# so a piped `jq` can hit EPIPE and pipefail turns that race into a spurious rc 2/141; build the
# payload into a variable and feed it with a here-string (`<<<"$p"`).
#
# EXPLICIT LIMIT: this pins the script and its wiring; it cannot prove the installed runtime loads the
# leaf (hooks load from the installed plugin version).

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD="$HERE/guard-finalize-publish.sh"
HOOKS="$HERE/../hooks/hooks.json"
REALBASH="$(command -v bash)"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
for c in jq git; do command -v "$c" >/dev/null 2>&1 || { echo "FATAL $c required" >&2; exit 1; }; done
[ -f "$GUARD" ] || { echo "FATAL missing $GUARD" >&2; exit 1; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/guard-finalize-publish.XXXXXX")"
# HOLDER: the long-lived process the #1048 live-lock leg holds a run.lock as; killed on exit
HOLDER=""
trap '[ -n "$HOLDER" ] && kill "$HOLDER" 2>/dev/null; rm -rf "$TMP"' EXIT

PSID="plugsess-0001"
BR="feature/x"
# new_repo <status> [owner_cc_sid] — repo on $BR with a ## Session block and a session log whose
# first line names the owner cc_session_id.
new_repo() {
  local st="$1" owner="${2:-cc-uuid-1}" d
  d="$(mktemp -d "$TMP/repo.XXXXXX")"
  ( cd "$d" && git init -q . && git config user.email t@e.x && git config user.name t \
      && echo a > a && git add a && git commit -qm init && git branch -M "$BR" ) >/dev/null 2>&1
  mkdir -p "$d/.supervisor/logs"
  printf '# State\n\n## Session\n- session_id: %s\n- branch: %s\n- status: %s\n\n## Config\n- status: running\n' \
    "$PSID" "$BR" "$st" > "$d/.supervisor/state.md"
  printf '{"event":"session_start","session_id":"%s","cc_session_id":"%s"}\n' "$PSID" "$owner" > "$d/.supervisor/logs/$PSID.jsonl"
  printf '%s' "$d"
}
settle_children() { printf '{"event":"agent_identity","agent_id":"c1"}\n{"event":"agent_lifecycle","state":"ended","agent_id":"c1","seam":"subagent_stop"}\n' >> "$1/.supervisor/logs/$PSID.jsonl"; }
hang_child() { printf '{"event":"agent_identity","agent_id":"c2"}\n' >> "$1/.supervisor/logs/$PSID.jsonl"; }
payload() { jq -n -c --arg c "$1" --arg s "${2:-cc-uuid-1}" '{session_id:$s, hook_event_name:"PreToolUse", tool_name:"Bash", tool_input:{command:$c}}'; }
# run_guard <repo> <command> [payload_sid] [script] -> sets RC / OUT
run_guard() {
  local s="${4:-$GUARD}" p
  p="$(payload "$2" "${3:-cc-uuid-1}")"
  OUT="$(CLAUDE_PROJECT_DIR="$1" "$REALBASH" "$s" 2>/dev/null <<<"$p")"; RC=$?
}
write_marker() { WOUT="$(cd "$1" && CLAUDE_PROJECT_DIR="$1" "$REALBASH" "$GUARD" write-marker ${2:-} 2>/dev/null)"; WRC=$?; }
expect() { # expect <label> <want rc> [reason substring]
  if [ "$RC" = "$2" ] && { [ -z "${3:-}" ] || grep -qF -- "$3" <<<"$OUT"; }; then ok "$1"
  else no "$1 (rc=$RC want $2; out=$OUT)"; fi
}

echo "== non-Supervisor / inert paths =="
R0="$(mktemp -d "$TMP/plain.XXXXXX")"
run_guard "$R0" "git push origin main"; expect "no state.md -> push allowed" 0
P0="$(payload "git push")"
OUT="$(CLAUDE_PROJECT_DIR="$R0" PATH="/nonexistent" "$REALBASH" "$GUARD" 2>/dev/null <<<"$P0")"; RC=$?
expect "inert path needs no jq (empty PATH) -> allowed" 0
RT="$(new_repo done)"
run_guard "$RT" "git push"; expect "terminal session status -> allowed" 0
RS="$(new_repo running)"
run_guard "$RS" "git status && echo push"; expect "non-publish command mentioning push -> allowed" 0

echo "== push / PR before the check -> denied =="
run_guard "$RS" "git push -u origin $BR"; expect "git push before check -> denied" 2 "run FINALIZE point 5 first"
printf '%s' "$OUT" | jq -e '.hookSpecificOutput.permissionDecision == "deny"' >/dev/null 2>&1 \
  && ok "deny carries permissionDecision: deny JSON" || no "deny JSON shape"
run_guard "$RS" "gh pr create --title t --body b"; expect "gh pr create before check -> denied" 2
run_guard "$RS" "cd $RS && git push origin HEAD"; expect "chained cd <run checkout> && git push -> denied" 2
run_guard "$RS" "GIT_TRACE=0 git -C . push"; expect "VAR= git -C . push -> denied" 2
run_guard "$RS" "git push" "cc-uuid-1"; expect "join: owner == payload sid -> active, reason names this session" 2 "this session"

echo "== global options before the publish subcommand -> still denied =="
GLOBAL_DENY_CASES=(
  "git --no-pager push origin main"
  "git -p push"
  "git --git-dir=.git push"
  "git --git-dir .git push"
  "command git --no-pager -C . push"
  "gh -R o/r pr create --fill"
  "gh --repo o/r pr create --fill"
  "gh pr --repo o/r create --fill"
)
for c in "${GLOBAL_DENY_CASES[@]}"; do run_guard "$RS" "$c"; expect "$c -> denied" 2; done
run_guard "$RS" "git --no-pager stash push"; expect "git --no-pager stash push -> allowed" 0
run_guard "$RS" "git stash push -m x"; expect "git stash push -> allowed" 0
run_guard "$RS" "gh --repo o/r pr view 1"; expect "gh --repo o/r pr view -> allowed" 0

echo "== marker writer =="
hang_child "$RS"
write_marker "$RS"
[ "$WRC" = 1 ] && [ ! -e "$RS/.supervisor/logs/$PSID.finalize-gate" ] \
  && ok "writer refuses on unsettled children -> exit 1, no marker" || no "writer on unsettled: rc=$WRC out=$WOUT"
RA="$(new_repo running)"; settle_children "$RA"
write_marker "$RA"
MK="$RA/.supervisor/logs/$PSID.finalize-gate"
[ "$WRC" = 0 ] && [ "$(jq -r .children_check "$MK" 2>/dev/null)" = "settled" ] \
  && [ "$(jq -r .head_sha "$MK")" = "$(git -C "$RA" rev-parse HEAD)" ] \
  && ok "writer on settled children -> marker {children_check: settled, head_sha: HEAD}" || no "writer on settled: rc=$WRC out=$WOUT"
run_guard "$RA" "git push -u origin $BR"; expect "push after a passing check -> allowed" 0
run_guard "$RA" "gh pr create --fill"; expect "gh pr create after a passing check -> allowed" 0
( cd "$RA" && echo b > b && git add b && git commit -qm two ) >/dev/null 2>&1
run_guard "$RA" "git push"; expect "HEAD moved after the check -> denied" 2 "HEAD moved"
hang_child "$RA"
write_marker "$RA"
[ "$WRC" = 1 ] && [ ! -e "$MK" ] && ok "re-run on unsettled removes the stale marker" || no "stale marker kept: rc=$WRC"
write_marker "$RA" --skip-children-check
[ "$WRC" = 0 ] && [ "$(jq -r .children_check "$MK" 2>/dev/null)" = "skipped" ] \
  && ok "--skip-children-check -> marker recorded children_check: skipped" || no "skip marker: rc=$WRC out=$WOUT"
run_guard "$RA" "git push"; expect "push after --skip-children-check -> allowed" 0
RN="$(new_repo done)"; write_marker "$RN"
[ "$WRC" = 1 ] && grep -q no_active_session <<<"$WOUT" && ok "writer refuses with no active session" || no "writer no session: $WOUT"

echo "== scope: drain / other-branch push, session join, resumed run =="
RD="$(new_repo running)"
( cd "$RD" && git checkout -qb fix/drain ) >/dev/null 2>&1
run_guard "$RD" "git push origin fix/drain"; expect "push from a branch other than the run's feature branch -> allowed" 0
RJ="$(new_repo running cc-uuid-9)"
run_guard "$RJ" "git push" "cc-uuid-9"; expect "plugin id != payload id but log owner == payload id -> guard ACTIVE" 2 "this session"
run_guard "$RJ" "git push" "cc-uuid-new"; expect "another session (owner != payload id) on the run's checkout + branch -> denied" 2 "another session"
settle_children "$RJ"; write_marker "$RJ"
run_guard "$RJ" "git push" "cc-uuid-new"; expect "resumed run after a passing check -> allowed" 0

echo "== scope by publish target: an unrelated worktree is not this run; the run's checkout is gated for every session (2026-11-12) =="
# The incident: session B (cwd = the run's main checkout, which is on the run's branch) ran
# `cd <its own linked worktree> && git push -u origin <its branch>; gh pr create …` while session A's
# Supervisor run was live, and both were denied as a "resumed run (log owner differs)". Two causes,
# each pinned here and by its own mutation control below: the scope read the PROJECT dir instead of
# the checkout the publish runs in, and every non-owner session was treated as a resumed run.
# run_guard_json <project dir> <payload json> [script] -> RC / OUT
run_guard_json() { OUT="$(CLAUDE_PROJECT_DIR="$1" "$REALBASH" "${3:-$GUARD}" 2>/dev/null <<<"$2")"; RC=$?; }
# payload_full <command> <session id> [cwd] [agent_type] — a PreToolUse[Bash] payload with cwd / agent fields
payload_full() {
  jq -n -c --arg c "$1" --arg s "$2" --arg w "${3:-}" --arg t "${4:-}" \
    '{session_id:$s, hook_event_name:"PreToolUse", tool_name:"Bash", tool_input:{command:$c}}
     + (if $w == "" then {} else {cwd:$w} end)
     + (if $t == "" then {} else {agent_id:"a0123456789abcdef", agent_type:$t} end)'
}
RU="$(new_repo running)"; FWT="$TMP/wt-foreign.$$"
( cd "$RU" && git worktree add -q -b fix/unrelated "$FWT" ) >/dev/null 2>&1
[ -e "$FWT/.git" ] || no "fixture: foreign linked worktree not created"
PLAIN_Q="$(mktemp -d "$TMP/plain-q.XXXXXX")"   # a non-git dir: out of scope on its own
INCIDENT="cd $FWT && git push -q -u origin fix/unrelated 2>&1 | tail -2; gh pr create --base main --head fix/unrelated --title t --body b"
# owner session, publish targets a foreign worktree of the same repo -> allowed (scope alone)
run_guard_json "$RU" "$(payload_full "$INCIDENT" cc-uuid-1 "$RU")"; expect "own session: cd <foreign worktree> && git push; gh pr create -> allowed" 0
run_guard_json "$RU" "$(payload_full "git -C $FWT push origin fix/unrelated" cc-uuid-1 "$RU")"; expect "own session: git -C <foreign worktree> push -> allowed" 0
run_guard_json "$RU" "$(payload_full "git push" cc-uuid-1 "$FWT")"; expect "own session: payload cwd is a foreign worktree (project dir = run checkout) -> allowed" 0
# a foreign SESSION -> allowed, even on the run's own checkout and branch
run_guard_json "$RU" "$(payload_full "$INCIDENT" cc-foreign-9 "$RU")"; expect "foreign session: the incident command -> allowed" 0
run_guard_json "$RU" "$(payload_full "git push -u origin $BR" cc-foreign-9 "$RU")"; expect "foreign session id on the run's checkout + branch -> denied (gated for every session)" 2 "another session"
run_guard_json "$RU" "$(payload_full "gh pr create --fill" cc-foreign-9 "$RU")"; expect "foreign session gh pr create from the run's checkout -> denied" 2
run_guard_json "$RU" "$(payload_full "git push -u origin fix/unrelated" cc-foreign-9 "$FWT")"; expect "foreign session in its own worktree (cwd) -> allowed" 0
run_guard_json "$RU" "$(payload_full "git -C $FWT push origin fix/unrelated" cc-foreign-9 "$RU")"; expect "foreign session: git -C <its own worktree> push -> allowed" 0
# the run's own session / subagent / worker payloads -> still denied without the marker
run_guard_json "$RU" "$(payload_full "git push -u origin $BR" cc-uuid-1 "$RU")"; expect "own session on the run checkout -> denied" 2 "this session"
run_guard_json "$RU" "$(payload_full "git push -u origin $BR" cc-uuid-1 "$RU" loomwright:loomwright:supervisor-runner)"; expect "own subagent payload (agent_type set, parent session id) -> denied" 2
run_guard_json "$RU" "$(payload_full "gh pr create --fill" cc-uuid-1 "$RU" loomwright:loomwright:worker)"; expect "own worker payload gh pr create -> denied" 2
run_guard_json "$FWT" "$(payload_full "cd $RU && git push" cc-uuid-1 "$FWT")"; expect "own session: cd <run checkout> from a foreign worktree -> denied" 2
# every publish counts, and a subshell's cd never leaks out
run_guard_json "$RU" "$(payload_full "cd $FWT && git push; cd $RU && git push" cc-uuid-1 "$RU")"; expect "own session: second publish back in the run checkout -> denied" 2
run_guard_json "$RU" "$(payload_full "(cd $FWT && git status); git push" cc-uuid-1 "$RU")"; expect "own session: (cd foreign) restores the dir, then git push -> denied" 2
run_guard_json "$RU" "$(payload_full "echo \$(cd $FWT && pwd) && git push" cc-uuid-1 "$RU")"; expect "own session: \$(cd foreign) restores the dir -> denied" 2
run_guard_json "$RU" "$(payload_full "bash -c 'cd $FWT && git push'; git push" cc-uuid-1 "$RU")"; expect "own session: bash -c's cd does not leak -> denied" 2
run_guard_json "$RU" "$(payload_full "bash -c 'git -C $FWT push'" cc-uuid-1 "$RU")"; expect "own session: bash -c 'git -C foreign push' starts in the segment's dir -> allowed" 0
# (the split is quote-aware: a quoted `cd x && git push` is text — an argument, never a command; see
# the guard's header over cmd_has_publish and the "quote-aware split" block below)
# a QUOTED plain paren never moves the subshell stack (PR #897 review: the `:)` used to pop `( cd <run>
# …` early, so the push inside the subshell was judged at the outer dir) and is text: the `:)` and
# `see note)` cases are denied because the push runs in the run checkout. The rest are untrusted constructs (a
# double-quoted `$( )`, an escaped paren, a backtick): each makes the target unknown, so from a plain
# cwd outside every run the push is still denied.
QUOTED_PAREN_CASES=(
  "(cd $RU && git commit -m \"Looks good :)\" ; git push)"
  "(cd $RU && git commit -m 'see note)' ; git push)"
  "echo \"\$(cd $PLAIN_Q)\"; git push"
  "echo \"\\(cd $PLAIN_Q\\)\"; git push"
  "echo \\(cd $PLAIN_Q\\); git push"
  "echo \`cd $PLAIN_Q && pwd\`; git push"
  "echo \"\`cd $PLAIN_Q\`\"; git push"
)
for c in "${QUOTED_PAREN_CASES[@]}"; do run_guard_json "$RU" "$(payload_full "$c" cc-uuid-1 "$PLAIN_Q")"; expect "own session, quoted paren [$c] -> denied" 2; done
# CHANGED by the quote-aware split (was rc 2): a quoted plain paren is text and adds no unknown target,
# so the push is judged where it runs — the foreign worktree, outside the run (evidence:
# docs/evidence/finalize-publish-quote-aware-split.md; mutation (c) below turns it red again)
run_guard_json "$RU" "$(payload_full "(cd $FWT && git commit -m \"fix(x): y\"; git push)" cc-uuid-1 "$RU")"; expect "own session, quoted paren in a foreign-worktree push -> allowed (a quoted paren is text; the push runs in the foreign worktree)" 0
# unknown targets fail CLOSED
UNKNOWN_CASES=(
  'cd "$WT" && git push'
  'cd $(git rev-parse --show-toplevel) && git push'
  'cd - && git push'
  "cd $TMP/no-such-dir.$$ ; git push"
  'GIT_DIR=/x/.git git push'
  "git --work-tree=$FWT push"
  "env -C $FWT git push"
  'popd; git push'
  'pushd; git push'
  'pushd -q; git push'
)
for c in "${UNKNOWN_CASES[@]}"; do run_guard_json "$FWT" "$(payload_full "$c" cc-uuid-1 "$FWT")"; expect "own session, unknown target [$c] -> denied" 2; done
# another repository on the same branch name, and a plain non-git dir -> allowed
OTHER="$(mktemp -d "$TMP/other.XXXXXX")"
( cd "$OTHER" && git init -q . && git config user.email t@e.x && git config user.name t \
    && echo a > a && git add a && git commit -qm init && git branch -M "$BR" ) >/dev/null 2>&1
run_guard_json "$RU" "$(payload_full "cd $OTHER && git push -u origin $BR" cc-uuid-1 "$RU")"; expect "own session: another repo on the same branch name -> allowed" 0
PLAIN="$(mktemp -d "$TMP/plain-dir.XXXXXX")"
run_guard_json "$RU" "$(payload_full "cd $PLAIN && git push" cc-uuid-1 "$RU")"; expect "own session: a non-git dir -> allowed" 0
# the run-creation seed wins over a foreign first log line (close-stranded-run.sh's precedence)
RSD="$(new_repo running cc-foreign-appender)"
printf 'cc_session_id=cc-uuid-1\nsession_id=%s\nstarted_at=2026-11-12T00:00:00Z\n' "$PSID" > "$RSD/.supervisor/logs/$PSID.owner"
run_guard_json "$RSD" "$(payload_full "git push" cc-uuid-1 "$RSD")"; expect "seed owner == payload id (log first line foreign) -> denied" 2 "this session"
run_guard_json "$RSD" "$(payload_full "git push" cc-foreign-appender "$RSD")"; expect "log-first-line session that is not the seed owner -> named another session, denied" 2 "another session"
# owner unknown / payload id missing -> adopted, denied
RUK="$(new_repo running)"; : > "$RUK/.supervisor/logs/$PSID.jsonl"
run_guard_json "$RUK" "$(payload_full "git push" cc-anyone "$RUK")"; expect "owner unknown (empty log, no seed) -> adopted, denied" 2 "owner unknown"
run_guard_json "$RU" "$(jq -n -c --arg c "git push" '{hook_event_name:"PreToolUse", tool_name:"Bash", tool_input:{command:$c}}')"; expect "payload with no session_id -> denied" 2
# after a passing check, the own session's publish from the run checkout is allowed
settle_children "$RU"; write_marker "$RU"
run_guard_json "$RU" "$(payload_full "git push -u origin $BR" cc-uuid-1 "$RU")"; expect "own session after a passing check -> allowed" 0

echo "== F2: write-marker never turns 'nothing to check' or 'no log' into settled =="
RL="$(new_repo running)"; rm -f "$RL/.supervisor/logs/$PSID.jsonl"
write_marker "$RL"
[ "$WRC" = 1 ] && grep -q session_log_missing <<<"$WOUT" && [ ! -e "$RL/.supervisor/logs/$PSID.finalize-gate" ] \
  && ok "missing session log -> writer refuses session_log_missing, no marker" || no "missing log: rc=$WRC out=$WOUT"
RI="$(new_repo running)"    # session_start only: zero agent_identity rows
write_marker "$RI"
[ "$WRC" = 0 ] && [ "$(jq -r .children_check "$RI/.supervisor/logs/$PSID.finalize-gate" 2>/dev/null)" = "no_identity_rows" ] \
  && ok "no identity rows -> marker children_check: no_identity_rows (never settled)" || no "no_identity_rows marker: rc=$WRC out=$WOUT"
run_guard "$RI" "git push"; expect "guard accepts a no_identity_rows marker at HEAD" 0

echo "== expect-id: recorded worker ids are checked even with no agent_identity row (agnostic-phase1/02) =="
# record_worker <repo> <worker-id> — a `## Worker Results` entry as Context-Keeper's record_worker_result writes it
record_worker() { printf '\n## Worker Results\n### %s (1)\n- files_modified: [a]\n- lines: +1 -0\n' "$2" >> "$1/.supervisor/state.md"; }
REX="$(new_repo running)"; record_worker "$REX" "w-recorded"     # session_start only: no identity row, no terminal row
write_marker "$REX"
[ "$WRC" = 1 ] && grep -q children_unsettled <<<"$WOUT" && grep -q '"w-recorded"' <<<"$WOUT" \
  && [ ! -e "$REX/.supervisor/logs/$PSID.finalize-gate" ] \
  && ok "expect-id: a recorded worker id with no terminal row -> writer refuses children_unsettled naming it, no marker (never no_identity_rows)" \
  || no "expect-id: recorded unsettled worker: rc=$WRC out=$WOUT"
printf '{"event":"subtask_complete","agent_id":"w-recorded","result_block_present":true}\n' >> "$REX/.supervisor/logs/$PSID.jsonl"
write_marker "$REX"
[ "$WRC" = 0 ] && [ "$(jq -r .children_check "$REX/.supervisor/logs/$PSID.finalize-gate" 2>/dev/null)" = "settled" ] \
  && ok "expect-id: the recorded worker's terminal row lands (still no identity row) -> marker settled" \
  || no "expect-id: recorded settled worker: rc=$WRC out=$WOUT"
WOUT="$(cd "$RI" && CLAUDE_PROJECT_DIR="$RI" "$REALBASH" "$GUARD" write-marker --expect-id w-explicit 2>/dev/null)"; WRC=$?
[ "$WRC" = 1 ] && grep -q children_unsettled <<<"$WOUT" && grep -q '"w-explicit"' <<<"$WOUT" \
  && ok "expect-id: an explicit --expect-id arg with no terminal row -> writer refuses children_unsettled" \
  || no "expect-id: explicit --expect-id: rc=$WRC out=$WOUT"
WOUT="$(cd "$RI" && CLAUDE_PROJECT_DIR="$RI" "$REALBASH" "$GUARD" write-marker --expect-id w-explicit --skip-children-check 2>/dev/null)"; WRC=$?
[ "$WRC" = 0 ] && [ "$(jq -r .children_check "$RI/.supervisor/logs/$PSID.finalize-gate" 2>/dev/null)" = "skipped" ] \
  && ok "expect-id: --skip-children-check after another flag still skips (any argument position)" \
  || no "expect-id: skip in second position: rc=$WRC out=$WOUT"
WOUT="$(cd "$RI" && CLAUDE_PROJECT_DIR="$RI" "$REALBASH" "$GUARD" write-marker --skip-children-chek 2>/dev/null)"; WRC=$?
# the previous call left a valid `skipped` marker: a bad_args refusal must still remove it first
[ "$WRC" = 1 ] && grep -q bad_args <<<"$WOUT" && [ ! -e "$RI/.supervisor/logs/$PSID.finalize-gate" ] \
  && ok "expect-id: an unknown write-marker argument (a misspelt flag) refuses bad_args AND removes the stale marker" \
  || no "expect-id: unknown arg: rc=$WRC out=$WOUT"
WOUT="$(cd "$RI" && CLAUDE_PROJECT_DIR="$RI" "$REALBASH" "$GUARD" write-marker --skip-children-check 2>/dev/null)"; WRC=$?
[ "$WRC" = 0 ] && [ -f "$RI/.supervisor/logs/$PSID.finalize-gate" ] || no "fixture: re-seed skipped marker: rc=$WRC out=$WOUT"
WOUT="$(cd "$RI" && CLAUDE_PROJECT_DIR="$RI" "$REALBASH" "$GUARD" write-marker --expect-id 2>/dev/null)"; WRC=$?
[ "$WRC" = 1 ] && grep -q bad_args <<<"$WOUT" && [ ! -e "$RI/.supervisor/logs/$PSID.finalize-gate" ] \
  && ok "expect-id: a trailing --expect-id with no value refuses bad_args AND removes the stale marker" \
  || no "expect-id: valueless --expect-id: rc=$WRC out=$WOUT"

echo "== write-marker --if-live (the /automate push retry's marker line) =="
# no live run: not_live, exit 0, nothing written — the guard asks no marker there
write_marker "$R0" --if-live
[ "$WRC" = 0 ] && grep -q '"not_live"' <<<"$WOUT" && [ ! -e "$R0/.supervisor" ] \
  && ok "--if-live with no state.md -> not_live, exit 0, nothing written" || no "--if-live no state.md: rc=$WRC out=$WOUT"
write_marker "$RT" --if-live
[ "$WRC" = 0 ] && grep -q '"not_live"' <<<"$WOUT" && [ ! -e "$RT/.supervisor/logs/$PSID.finalize-gate" ] \
  && ok "--if-live with a terminal run -> not_live, exit 0, no marker" || no "--if-live terminal: rc=$WRC out=$WOUT"
write_marker "$RT" "--if-live --bogus"
[ "$WRC" = 1 ] && grep -q bad_args <<<"$WOUT" && ok "--if-live with an unknown argument and no live run -> still refuses bad_args" \
  || no "--if-live bad_args: rc=$WRC out=$WOUT"
# a live run: exactly write-marker's own checks — unsettled refuses (no marker), settled writes one the guard accepts
RL="$(new_repo running)"; hang_child "$RL"
write_marker "$RL" --if-live
[ "$WRC" = 1 ] && grep -q children_unsettled <<<"$WOUT" && [ ! -e "$RL/.supervisor/logs/$PSID.finalize-gate" ] \
  && ok "--if-live on a live run with a child unsettled -> refuses children_unsettled, no marker" || no "--if-live unsettled: rc=$WRC out=$WOUT"
RL2="$(new_repo running)"; settle_children "$RL2"
write_marker "$RL2" --if-live
run_guard "$RL2" "git push"
[ "$WRC" = 0 ] && [ "$(jq -r .children_check "$RL2/.supervisor/logs/$PSID.finalize-gate" 2>/dev/null)" = settled ] && [ "$RC" = 0 ] \
  && ok "--if-live on a live settled run -> marker settled at HEAD, the guard allows the push" || no "--if-live settled: wrc=$WRC out=$WOUT guard rc=$RC"

echo "== expect-id: a labelled Worker Results heading yields the id, not the label =="
# heading text after `### ` (record_worker appends ` (1)`) | the id the writer must name
LABEL_CASES=(
  "Worker w-lab1|w-lab1"
  "worker: w-lab2|w-lab2"
  "AGENT w-lab3|w-lab3"
  "agent:w-lab4|w-lab4"
  "**Worker** \`w-lab5\`|w-lab5"
  "w-plain|w-plain"
  "Worker|Worker"
)
for lc in "${LABEL_CASES[@]}"; do
  head_txt="${lc%|*}"; want="${lc##*|}"
  RLB="$(new_repo running)"; record_worker "$RLB" "$head_txt"
  write_marker "$RLB"
  if [ "$WRC" = 1 ] && grep -q children_unsettled <<<"$WOUT" && grep -q "\"$want\"" <<<"$WOUT" \
     && { [ "$want" = Worker ] || ! grep -q '"Worker"\|"worker:"\|"AGENT"\|"agent:' <<<"$WOUT"; }; then
    ok "labelled heading '### $head_txt (1)' -> expected id $want"
  else
    no "labelled heading '### $head_txt (1)': rc=$WRC out=$WOUT"
  fi
done

echo "== worker_results_unparsed: real-run Worker Results shapes (read or refused, never silently empty) =="
# record_section <repo> <body> — a `## Worker Results` section with a verbatim body, then a following section
record_section() { printf '\n## Worker Results\n%s\n\n## Error Log\n| # | Phase | Error |\n' "$2" >> "$1/.supervisor/state.md"; }
TABLE_SECTION='| Worker | Subtask | Status |
| ac5cbd23 | 2 | completed |'
# label | section body | id the writer must name in children_unsettled (no terminal row exists for it)
SHAPE_CASES=(
  "heading form (unchanged)|### w-head (1)
- files_modified: [a]|w-head"
  "agent_id: bullet|- agent_id: w-bullet
  - status: completed|w-bullet"
  "worker_id: bullet|- Worker_ID: \`w-wid\`|w-wid"
  "pipe-separated bold bullet|- **subtask: 1** | agent_id: w-pipe | status: completed | files: 10|w-pipe"
  "YAML-style continuation key|- subtask: 1
  agent_id: w-yaml
  status: completed|w-yaml"
)
for sc in "${SHAPE_CASES[@]}"; do
  label="${sc%%|*}"; rest="${sc#*|}"; want="${rest##*|}"; body="${rest%|*}"
  RSH="$(new_repo running)"; record_section "$RSH" "$body"
  write_marker "$RSH"
  if [ "$WRC" = 1 ] && grep -q children_unsettled <<<"$WOUT" && grep -q "\"$want\"" <<<"$WOUT" \
     && [ ! -e "$RSH/.supervisor/logs/$PSID.finalize-gate" ]; then
    ok "shape: $label -> expected id $want read (children_unsettled, no marker)"
  else
    no "shape: $label: rc=$WRC out=$WOUT"
  fi
done
# a key glued to a preceding word is not the key (parent_agent_id:) — the section then has no id
RPG="$(new_repo running)"; record_section "$RPG" "- parent_agent_id: w-parent"
write_marker "$RPG"
[ "$WRC" = 1 ] && grep -q worker_results_unparsed <<<"$WOUT" && ! grep -q w-parent <<<"$WOUT" \
  && ok "shape: parent_agent_id: is not read as agent_id: (section refused worker_results_unparsed)" \
  || no "shape: parent_agent_id: rc=$WRC out=$WOUT"
# table-only section: zero ids from non-empty content -> refused, stale marker removed first, no marker
RTB="$(new_repo running)"; record_section "$RTB" "$TABLE_SECTION"
write_marker "$RTB" --skip-children-check     # seed a valid stale marker the refusal must remove
[ "$WRC" = 0 ] && [ -f "$RTB/.supervisor/logs/$PSID.finalize-gate" ] || no "fixture: seed skipped marker: rc=$WRC out=$WOUT"
write_marker "$RTB"
[ "$WRC" = 1 ] && [ "$(jq -r '.status + ":" + .reason' <<<"$WOUT" 2>/dev/null)" = "refused:worker_results_unparsed" ] \
  && [ ! -e "$RTB/.supervisor/logs/$PSID.finalize-gate" ] \
  && ok "table-only Worker Results section -> refused worker_results_unparsed, stale marker removed, no marker written" \
  || no "table-only section: rc=$WRC out=$WOUT"
# a table row carrying the key form is still a table row (not parsed)
RTK="$(new_repo running)"; record_section "$RTK" "| agent_id: w-cell | 1 | completed |"
write_marker "$RTK"
[ "$WRC" = 1 ] && grep -q worker_results_unparsed <<<"$WOUT" \
  && ok "a table row carrying agent_id: is not parsed -> refused worker_results_unparsed" \
  || no "table row with key: rc=$WRC out=$WOUT"
# the escape hatch still works on an unparsed section
write_marker "$RTB" --skip-children-check
[ "$WRC" = 0 ] && [ "$(jq -r .children_check "$RTB/.supervisor/logs/$PSID.finalize-gate" 2>/dev/null)" = "skipped" ] \
  && ok "--skip-children-check on an unparsed section -> marker children_check: skipped" \
  || no "skip on unparsed section: rc=$WRC out=$WOUT"
# empty / placeholder-only sections keep today's behaviour (no expected ids -> no_identity_rows)
for eb in "(empty)" "_(empty)_" "" "   "; do
  REM="$(new_repo running)"; record_section "$REM" "$eb"
  write_marker "$REM"
  [ "$WRC" = 0 ] && [ "$(jq -r .children_check "$REM/.supervisor/logs/$PSID.finalize-gate" 2>/dev/null)" = "no_identity_rows" ] \
    && ok "Worker Results section body '$eb' -> unchanged (marker no_identity_rows)" \
    || no "empty section '$eb': rc=$WRC out=$WOUT"
done

echo "== #717: a label heading is not an expected id when identity rows record the spawns =="
# settle_real <repo> <id>... — an identity row plus a terminal row for each real agent id
settle_real() { local r="$1" i; shift; for i in "$@"; do printf '{"event":"agent_identity","agent_id":"%s"}\n{"event":"subtask_complete","agent_id":"%s","result_block_present":true}\n' "$i" "$i" >> "$r/.supervisor/logs/$PSID.jsonl"; done; }
REAL1=a4058c536893f25cd; REAL2=aab4fa0cd08c63928; REAL3=af2afe61c9c94cb32
for lbls in "subtask-1-worker subtask-2-worker subtask-3-worker" "worker-1 worker-2 worker-3"; do
  R717="$(new_repo running)"; settle_real "$R717" "$REAL1" "$REAL2" "$REAL3"
  body=""; n=0; for l in $lbls; do n=$((n+1)); body="$body### $l (subtask-$n)
- status: completed
"; done
  record_section "$R717" "$body"
  write_marker "$R717"
  MK717="$R717/.supervisor/logs/$PSID.finalize-gate"
  [ "$WRC" = 0 ] && ! grep -q children_unsettled <<<"$WOUT" \
    && [ "$(jq -r .children_check "$MK717" 2>/dev/null)" = settled ] \
    && [ "$(jq -r '.ignored_worker_result_labels | join(" ")' "$MK717" 2>/dev/null)" = "$lbls" ] \
    && ok "#717: '$lbls' headings + settled real ids -> marker settled, labels recorded as ignored" \
    || no "#717: '$lbls': rc=$WRC out=$WOUT"
done
# fail-CLOSED controls: the label rule must not hide a real unsettled child
R717U="$(new_repo running)"; settle_real "$R717U" "$REAL1"; hang_child "$R717U"
record_section "$R717U" "### worker-1 (subtask-1)"
write_marker "$R717U"
[ "$WRC" = 1 ] && grep -q children_unsettled <<<"$WOUT" && grep -q '"c2"' <<<"$WOUT" \
  && [ "$(jq -r '.ignored_worker_result_labels[0]' <<<"$WOUT" 2>/dev/null)" = worker-1 ] \
  && ok "#717: a dropped label never hides an unsettled identity row (refused naming c2, label listed)" \
  || no "#717: unsettled identity row with a label: rc=$WRC out=$WOUT"
R717I="$(new_repo running)"; settle_real "$R717I" "$REAL1"
record_section "$R717I" "### a0123456789abcdef (subtask-2)"
write_marker "$R717I"
[ "$WRC" = 1 ] && grep -q children_unsettled <<<"$WOUT" && grep -q '"a0123456789abcdef"' <<<"$WOUT" \
  && ok "#717: an id-shaped heading with no log row stays expected (refused children_unsettled)" \
  || no "#717: id-shaped unknown heading: rc=$WRC out=$WOUT"
R717C="$(new_repo running)"; settle_real "$R717C" "$REAL1"
record_section "$R717C" "### A1B2C3D4E5F6A7B8C (subtask-2)"   # an id transcribed in upper case
write_marker "$R717C"
[ "$WRC" = 1 ] && grep -q children_unsettled <<<"$WOUT" && grep -q '"A1B2C3D4E5F6A7B8C"' <<<"$WOUT" \
  && ok "#717: an upper-case id-shaped heading with no log row stays expected (case-insensitive hex test)" \
  || no "#717: upper-case id-shaped heading: rc=$WRC out=$WOUT"
R717N="$(new_repo running)"; record_section "$R717N" "### worker-1 (subtask-1)"   # no identity rows at all
write_marker "$R717N"
[ "$WRC" = 1 ] && grep -q children_unsettled <<<"$WOUT" && grep -q '"worker-1"' <<<"$WOUT" \
  && ok "#717: with no identity rows a label heading stays expected (agnostic-phase1/02 unchanged)" \
  || no "#717: label with no identity rows: rc=$WRC out=$WOUT"

echo "== F3: .supervisor/ is found from a linked worktree; detached sibling + bold state.md =="
RW="$(new_repo running)"; WT="$TMP/wt-linked.$$"; SIB="$TMP/wt-sibling.$$"
( cd "$RW" && git checkout -qb other && git worktree add -q "$WT" "$BR" && git worktree add -q --detach "$SIB" HEAD ) >/dev/null 2>&1
[ -d "$WT/.git" ] || [ -f "$WT/.git" ] || no "fixture: linked worktree not created"
# $WT stands for a Supervisor worker worktree and $SIB for the review-drain sibling: both are linked to
# the run root that created them, as Execute Manager / dispatch-pr-review.sh do (run-root.sh mark)
bash "$HERE/run-root.sh" mark "$WT" "$RW" >/dev/null 2>&1 && bash "$HERE/run-root.sh" mark "$SIB" "$RW" >/dev/null 2>&1 \
  || no "fixture: run-root.sh mark of the linked worktree / sibling failed"
[ ! -e "$WT/.supervisor" ] && ok "fixture: linked worktree has no .supervisor of its own" || no "fixture: linked worktree has .supervisor"
run_guard "$WT" "git push -u origin $BR"; expect "linked-worktree project dir on the run branch -> guard ACTIVE, denied without marker" 2 "run FINALIZE point 5 first"
run_guard "$SIB" "git push origin HEAD:$BR"; expect "detached sibling worktree (review drain) -> allowed" 0
settle_children "$RW"
WOUT="$(cd "$WT" && CLAUDE_PROJECT_DIR="$WT" "$REALBASH" "$GUARD" write-marker 2>/dev/null)"; WRC=$?
[ "$WRC" = 0 ] && [ -f "$RW/.supervisor/logs/$PSID.finalize-gate" ] && [ ! -e "$WT/.supervisor" ] \
  && ok "write-marker from the marked worktree writes into its run root's .supervisor/logs" || no "linked write-marker: rc=$WRC out=$WOUT"
run_guard "$WT" "git push -u origin $BR"; expect "linked worktree after a passing check -> allowed" 0
RB="$(new_repo running)"
printf '# State\n\n## Session\n- **session_id:** %s\n- **Branch:** %s\n- **Status:** Running\n' "$PSID" "$BR" > "$RB/.supervisor/state.md"
run_guard "$RB" "git push"; expect "bold-format ## Session block -> guard ACTIVE, denied" 2 "run FINALIZE point 5 first"
RBN="$(new_repo running)"
printf '# State\n- **session_id:** %s\n- **branch:** %s\n- **status:** running\n' "$PSID" "$BR" > "$RBN/.supervisor/state.md"
run_guard "$RBN" "git push"; expect "bold-format state.md with no ## Session header -> guard ACTIVE, denied" 2
printf '# State\n- **session_id:** %s\n- **status:** completed\n' "$PSID" > "$RBN/.supervisor/state.md"
run_guard "$RBN" "git push"; expect "bold-format terminal status -> allowed" 0

echo "== F4: wrapper / nesting / quoting forms of a publish -> denied =="
EVASION_CASES=(
  "env X=1 git push"
  "env -u FOO git push"
  "time git push"
  "nohup git push"
  "exec git push"
  "sudo -u me git push"
  "echo x | xargs git push"
  "xargs -I{} git push"
  "timeout 60 git push"
  'bash -c "git push"'
  "sh -c 'cd x && git push'"
  'zsh -lc "git push origin HEAD"'
  'eval "git push"'
  'echo $(git push)'
  'echo `git push`'
  "(cd repo && git push)"
  "git push&"
  "gh pr create --fill &"
  '"git" push'
  "'git' push"
  "/usr/bin/git push"
  "/opt/homebrew/bin/gh pr create --fill"
  'GIT_SSH_COMMAND="ssh -i k" git push'
  'git -C "my dir" push'
  "$(printf 'git \\\npush')"
  "if true; then git push; fi"
  "! git push"
)
for c in "${EVASION_CASES[@]}"; do run_guard "$RS" "$c"; expect "[${c//$'\n'/\\n}] -> denied" 2; done
ALLOW_CASES=(
  "git stash push"
  "echo push"
  'git commit -m "push it"'
  'echo "git push"'
  "printf '%s' 'git push'"
  'bash -c "echo push"'
  "git log --grep push"
  "gh pr view 1 --json title # create"
)
for c in "${ALLOW_CASES[@]}"; do run_guard "$RS" "$c"; expect "[$c] -> allowed" 0; done

echo "== redirections: a redirect's & never cuts, redirect words never hide the subcommand =="
# re-drain round 1: splitting on the `&` of `2>&1` sheared `git 2>&1 push` into `git 2>` + `1 push`.
REDIRECT_DENY_CASES=(
  "git 2>&1 push"
  "gh 2>&1 pr create --fill"
  "git >&2 push"
  "git &>/dev/null push"
  "git &>>log push"
  "git >/dev/null push"
  "git 2>err.log push"
  "git 2> err.log push"
  "git > /dev/null push"
  "git <&0 push"
  "git >&- push"
  "git {fd}>&1 push"
  ">out git push"
  "2>&1 git push"
  "cat <<EOF >f; git push"
  "gh pr 2>&1 create"
  "git push>/dev/null"
  "git push 2>&1"
  "git push &>/dev/null"
  "git push 2>&1 | tee log"
  "git push &"
  "x & git push"
  "x 2>&1 & git push"
)
for c in "${REDIRECT_DENY_CASES[@]}"; do run_guard "$RS" "$c"; expect "[$c] -> denied" 2; done
REDIRECT_ALLOW_CASES=(
  "git stash push 2>&1"
  "git stash push >/dev/null 2>&1"
  "git 2>&1 stash push"
  "echo push >&2"
  "git log --grep push 2>&1"
)
for c in "${REDIRECT_ALLOW_CASES[@]}"; do run_guard "$RS" "$c"; expect "[$c] -> allowed" 0; done

echo "== (m) mutation controls for the F2-F4 hardening =="
cp "$HERE/loom-log-owner.sh" "$HERE/run-root.sh" "$TMP/" ; cp "$HERE/check-children-settled.sh" "$HERE/check-permission-files.sh" "$TMP/"
# mutant <name> <sed program> — writes $TMP/<name>.sh; MUTOK=1 only when sed changed the guard
mutant() { MUTF="$TMP/$1.sh"; sed "$2" "$GUARD" > "$MUTF"; if cmp -s "$MUTF" "$GUARD"; then MUTOK=0; else MUTOK=1; fi; }
# HD — a here-doc prefix. An unquoted `<<` sends the WHOLE command down the guard's fallback (the old
# quote-blind split + mark_parens), so a leg led by $HD pins the fallback's copy of a rule, never the
# quote-aware scanner's (each re-pinned control below names the path it targets).
TNL=$'\n'; HD="cat <<EOF >/dev/null${TNL}x${TNL}EOF${TNL}"
# F2: drop the session-log existence refusal -> a missing log writes a marker again
mutant m-f2 '/|| refuse "session_log_missing"/d'
RML="$(new_repo running)"; rm -f "$RML/.supervisor/logs/$PSID.jsonl"
WRC="$(cd "$RML" && CLAUDE_PROJECT_DIR="$RML" "$REALBASH" "$MUTF" write-marker >/dev/null 2>&1; echo $?)"
[ "$MUTOK" = 1 ] && [ "$WRC" = 0 ] && [ -f "$RML/.supervisor/logs/$PSID.finalize-gate" ] \
  && ok "mutation (F2): without the log check a missing log writes a marker — the case is load-bearing" \
  || no "mutation (F2): inconclusive (changed=$MUTOK rc=$WRC)"
# expect-id: stop feeding the recorded worker ids -> a recorded unsettled worker writes no_identity_rows again
mutant m-expect 's/^\$worker_ids$//'
RMX="$(new_repo running)"; record_worker "$RMX" "w-recorded"
WRC="$(cd "$RMX" && CLAUDE_PROJECT_DIR="$RMX" "$REALBASH" "$MUTF" write-marker >/dev/null 2>&1; echo $?)"
[ "$MUTOK" = 1 ] && [ -s "$MUTF" ] && bash -n "$MUTF" 2>/dev/null && [ "$WRC" = 0 ] \
  && [ "$(jq -r .children_check "$RMX/.supervisor/logs/$PSID.finalize-gate" 2>/dev/null)" = "no_identity_rows" ] \
  && ok "mutation (expect-id): without the recorded ids the unsettled worker passes as no_identity_rows — the wiring is load-bearing" \
  || no "mutation (expect-id): inconclusive (changed=$MUTOK rc=$WRC)"
# worker_results_unparsed: drop the zero-ids refusal -> the table-only section passes as no_identity_rows again
mutant m-unparsed '/|| refuse "worker_results_unparsed"/d'
RMU="$(new_repo running)"; record_section "$RMU" "$TABLE_SECTION"
WRC="$(cd "$RMU" && CLAUDE_PROJECT_DIR="$RMU" "$REALBASH" "$MUTF" write-marker >/dev/null 2>&1; echo $?)"
[ "$MUTOK" = 1 ] && [ -s "$MUTF" ] && bash -n "$MUTF" 2>/dev/null && [ "$WRC" = 0 ] \
  && [ "$(jq -r .children_check "$RMU/.supervisor/logs/$PSID.finalize-gate" 2>/dev/null)" = "no_identity_rows" ] \
  && ok "mutation (unparsed): without the refusal a table-only Worker Results section passes as no_identity_rows — the refusal is load-bearing" \
  || no "mutation (unparsed): inconclusive (changed=$MUTOK rc=$WRC)"
# #717: stop resolving the recorded tokens -> a label heading refuses a settled run again
mutant m-717 's/| resolve_worker_result_ids "\$SESSION_LOG")"/| sed "s|^|id |")"/'
RM7="$(new_repo running)"; settle_real "$RM7" "$REAL1"; record_section "$RM7" "### worker-1 (subtask-1)"
WOUT="$(cd "$RM7" && CLAUDE_PROJECT_DIR="$RM7" "$REALBASH" "$MUTF" write-marker 2>/dev/null)"; WRC=$?
[ "$MUTOK" = 1 ] && bash -n "$MUTF" 2>/dev/null && [ "$WRC" = 1 ] && grep -q children_unsettled <<<"$WOUT" \
  && ok "mutation (#717): expecting the labels again refuses a settled run — the resolver is load-bearing" \
  || no "mutation (#717): inconclusive (changed=$MUTOK rc=$WRC out=$WOUT)"
# F3a: a run-root.sh beside the guard whose lw_run_root ignores the worker-worktree link (prints the
# worktree's own toplevel) -> the marked worker worktree reads as its own, inert run root. The mutant
# sits in its own dir so it replaces the resolver for BOTH the session root and the per-target roots.
RML2="$(new_repo running)"; WT2="$TMP/wt-linked2.$$"
( cd "$RML2" && git checkout -qb other && git worktree add -q "$WT2" "$BR" ) >/dev/null 2>&1
bash "$HERE/run-root.sh" mark "$WT2" "$RML2" >/dev/null 2>&1 || no "fixture: mark of \$WT2 failed"
run_guard "$WT2" "git push"; expect "marked worker worktree on the run branch -> denied without the run root's marker" 2 "run FINALIZE point 5 first"
M3A="$TMP/m-f3a"; mkdir -p "$M3A"
cp "$GUARD" "$HERE/loom-log-owner.sh" "$HERE/check-children-settled.sh" "$HERE/check-permission-files.sh" "$M3A/"
sed 's/^  if \[ -n "\$_gd" \] && \[ -f "\$_lf" \]; then$/  if false; then/' "$HERE/run-root.sh" > "$M3A/run-root.sh"
cmp -s "$M3A/run-root.sh" "$HERE/run-root.sh" && MUTOK=0 || MUTOK=1
run_guard "$WT2" "git push" cc-uuid-1 "$M3A/guard-finalize-publish.sh"
[ "$MUTOK" = 1 ] && bash -n "$M3A/run-root.sh" 2>/dev/null && [ "$RC" = 0 ] && ok "mutation (F3): a resolver that ignores the worktree link lets the worker-worktree push through" \
  || no "mutation (F3): inconclusive (changed=$MUTOK rc=$RC)"
# F3b: no bold stripping -> the bold state.md reads inert
mutant m-f3b '/line="\${line\/\/\\\*\\\*\/}"/d'
run_guard "$RB" "git push" cc-uuid-1 "$MUTF"
[ "$MUTOK" = 1 ] && [ "$RC" = 0 ] && ok "mutation (F3): without bold stripping the bold state.md push goes through" \
  || no "mutation (F3 bold): inconclusive (changed=$MUTOK rc=$RC)"
# F3c: no detached-sibling allow -> the review-drain sibling push is denied
mutant m-f3c '/\[ -z "\$br" \] && \[ "\$top" != "\$ROOT" \]/d'
RMS="$(new_repo running)"; SIB2="$TMP/wt-sibling2.$$"    # no marker anywhere: only the sibling rule allows
( cd "$RMS" && git worktree add -q --detach "$SIB2" HEAD ) >/dev/null 2>&1
bash "$HERE/run-root.sh" mark "$SIB2" "$RMS" >/dev/null 2>&1 || no "fixture: mark of \$SIB2 failed"
run_guard "$SIB2" "git push origin HEAD:$BR"; expect "detached sibling with no marker -> allowed by the sibling rule alone" 0
run_guard "$SIB2" "git push origin HEAD:$BR" cc-uuid-1 "$MUTF"
[ "$MUTOK" = 1 ] && [ "$RC" = 2 ] && ok "mutation (F3): without the detached-sibling rule the drain sibling push is denied" \
  || no "mutation (F3 sibling): inconclusive (changed=$MUTOK rc=$RC)"
# F4: each hardening piece removed -> its evasion forms are allowed again
f4_mut() { # f4_mut <label> <sed program> <case...>
  local label="$1" prog="$2" missed=0 total=0 c; shift 2
  mutant m-f4 "$prog"
  for c in "$@"; do total=$((total+1)); run_guard "$RS" "$c" cc-uuid-1 "$MUTF"; [ "$RC" = 0 ] && missed=$((missed+1)); done
  # a mutant emptied or broken by its sed exits 2 on every leg and would read as caught: gate on it
  [ "$MUTOK" = 1 ] && [ -s "$MUTF" ] && bash -n "$MUTF" 2>/dev/null && [ "$missed" = "$total" ] && ok "mutation (F4 $label): mutant allows all $total forms" \
    || no "mutation (F4 $label): changed=$MUTOK, mutant allowed only $missed/$total"
}
# separators — RE-PINNED for the quote-aware split, BOTH paths: the backtick leg falls back (a backtick
# is untrusted), so it pins the fallback's `for sep in` loop; the other three go through the scanner,
# whose OPEN / CLOSE lines the two deletes remove and whose unquoted-separator line loses its `&`
f4_mut "separators" "s/for sep in '&&' '||' ';' '|' '&' '(' ')' '\`'; do/for sep in '\&\&' '||' ';' '|'; do/;/NL\\\$OPEN\\\$NL/d;/NL\\\$CLOSE\\\$NL/d;s/';'|'|'|'&'|/';'|'|'|/" \
  'echo $(git push)' 'echo `git push`' "git push&" "(cd repo && git push)"
f4_mut "prefix words" '/^      command|exec|time|env|sudo|doas|xargs|nice)$/,/continue ;;$/d' \
  "env -u FOO git push" "sudo -u me git push" "echo x | xargs git push" "exec git push"
# line continuation — RE-PINNED to the FALLBACK: the join line now lives in the fallback branch and
# removes a backslash-newline (as the shell does) instead of putting a space there; the scanner reads
# a backslash-newline itself (its own controls are in the quote-aware block), so the leg is led by $HD
f4_mut "line continuation" '/s="\${s\/\/\\\\\$NL\/}"/d' "$HD$(printf 'git \\\npush')"
f4_mut "path basename" '/prog="\${prog##\*\/}"/d' "/usr/bin/git push" "/opt/homebrew/bin/gh pr create --fill"
# shell -c unwrap — `bash -c 'x; git push'` joins (AC10): with the split quote-aware, ONLY the unwrap
# finds that push (the quoted string is one argument of `bash`)
f4_mut "shell -c unwrap" 's/^    bash|sh|zsh|dash|ksh)$/    no-such-shell)/' 'bash -c "git push"' 'zsh -lc "git push origin HEAD"' "bash -c 'x; git push'"
f4_mut "quote-aware tokens" "s/\"'\"|'\"') q=\"\$c\"; have=1; wq=1 ;;/\"'\"|'\"') w=\"\$w\$c\"; have=1 ;;/" \
  '"git" push' 'GIT_SSH_COMMAND="ssh -i k" git push' 'git -C "my dir" push'
# redirect-aware split: without the AMP swap, the redirect's `&` cuts and the subcommand is sheared off
f4_mut "redirect-aware split" '/s="\${s\/\/">&"\/\$GT\$AMP}"/d' \
  "git 2>&1 push" "gh 2>&1 pr create --fill" "git >&2 push" "git &>/dev/null push"
# redirect-dropping tokenizer: treating `<` `>` as ordinary word chars keeps `>/dev/null` as the "subcommand"
f4_mut "redirect tokens" "s/^        '>'|'<'|\"\$AMP\")\$/        no-redirect-chars)/" \
  "git >/dev/null push" "git 2>err.log push" "git > /dev/null push" "git push>/dev/null"

# scope / owner (2026-11-12): each of the two root causes, restored alone, re-denies the incident
cp "$HERE/loom-log-owner.sh" "$HERE/run-root.sh" "$HERE/check-children-settled.sh" "$HERE/check-permission-files.sh" "$TMP/" 2>/dev/null
RMI="$(new_repo running)"; MWT="$TMP/wt-foreign-m.$$"
( cd "$RMI" && git worktree add -q -b fix/unrelated "$MWT" ) >/dev/null 2>&1
MINC="cd $MWT && git push -q -u origin fix/unrelated; gh pr create --head fix/unrelated --fill"
#  (a) scope read from the base dir only (the old project-dir rule): the own session's incident push is denied
mutant m-scope 's/publish_in_scope "\$pd" \&\& scoped=0/publish_in_scope "$BASE_DIR" \&\& scoped=0/'
run_guard_json "$RMI" "$(payload_full "$MINC" cc-uuid-1 "$RMI")" "$MUTF"
[ "$MUTOK" = 1 ] && [ "$RC" = 2 ] && ok "mutation (scope): judging the base dir instead of the publish target denies the incident push — the walk is load-bearing" \
  || no "mutation (scope): inconclusive (changed=$MUTOK rc=$RC)"
#  (b) the broader join restored (a non-owner session is allowed outright): a foreign session pushing
#      the run's branch from the run's checkout escapes — the every-session gate is load-bearing
mutant m-owner 's/^  if \[ -z "\$owner" \]; then join="owner unknown"$/  [ -n "$owner" ] \&\& [ "$owner" != "$payload_sid" ] \&\& allow; if [ -z "$owner" ]; then join="owner unknown"/'
run_guard_json "$RMI" "$(payload_full "git push -u origin $BR" cc-foreign-9 "$RMI")" "$MUTF"
[ "$MUTOK" = 1 ] && [ "$RC" = 0 ] && ok "mutation (every-session gate): allowing a non-owner outright lets a foreign push of the run's branch escape" \
  || no "mutation (every-session gate): inconclusive (changed=$MUTOK rc=$RC)"
run_guard_json "$RMI" "$(payload_full "git push -u origin $BR" cc-foreign-9 "$RMI")"; expect "foreign session on the run checkout (unmutated) -> denied" 2
#  (c) the scope fault restored: the exact incident (a foreign session, cd into its own worktree) is denied again
run_guard_json "$RMI" "$(payload_full "$MINC" cc-foreign-9 "$RMI")"; expect "the incident command from a foreign session (unmutated) -> allowed" 0
mutant m-both 's/publish_in_scope "\$pd" \&\& scoped=0/publish_in_scope "$BASE_DIR" \&\& scoped=0/'
run_guard_json "$RMI" "$(payload_full "$MINC" cc-foreign-9 "$RMI")" "$MUTF"
[ "$MUTOK" = 1 ] && [ "$RC" = 2 ] && grep -qF "run FINALIZE point 5 first" <<<"$OUT" \
  && ok "mutation (incident): with the project-dir scope restored the 2026-11-12 incident is denied again" \
  || no "mutation (incident): inconclusive (changed=$MUTOK rc=$RC)"
#  (d) the subshell restore removed: (cd foreign); git push escapes the gate.
#      RE-PINNED to the FALLBACK (mark_parens + the quote-blind split): the leg starts with an unquoted
#      `<<` here-doc ($HD), which falls back. Deleting the OPEN / CLOSE lines also deletes the scanner's,
#      but that copy is pinned on its own by m-paren-scan (the quote-aware block below), with no here-doc.
mutant m-paren '/NL\$OPEN\$NL/d;/NL\$CLOSE\$NL/d'
run_guard_json "$RMI" "$(payload_full "$HD(cd $MWT && git status); git push" cc-uuid-1 "$RMI")"
expect "fallback: here-doc then (cd foreign); git push from the run checkout (unmutated) -> denied" 2
run_guard_json "$RMI" "$(payload_full "$HD(cd $MWT && git status); git push" cc-uuid-1 "$RMI")" "$MUTF"
[ "$MUTOK" = 1 ] && [ -s "$MUTF" ] && bash -n "$MUTF" 2>/dev/null && [ "$RC" = 0 ] && ok "mutation (subshell, fallback): without the ( ) restore a subshell cd leaks and the push escapes — the restore is load-bearing" \
  || no "mutation (subshell, fallback): inconclusive (changed=$MUTOK rc=$RC)"

#  (e) quoted parens trusted again (no PAREN_UNSURE target): the review's `:)` case is still denied
#      by the quote-aware reading alone; restoring the old quote-UNAWARE marking as well lets it escape.
#      RE-PINNED: the `PAREN_UNSURE` -> unknown-target line is shared by both paths. The `:)` leg runs
#      through the SCANNER (no untrusted construct: a quoted plain paren is text) and must stay denied
#      under the mutant; the quoted-`$( )` leg is an untrusted construct, so it pins the FALLBACK.
mutant m-unsure '/\[ "\$PAREN_UNSURE" = 1 \] && PUB_DIRS/d'
RCQ="(cd $RMI && git commit -m \"Looks good :)\" ; git push)"
MPLAIN="$(mktemp -d "$TMP/plain-m.XXXXXX")"
run_guard_json "$RMI" "$(payload_full "$RCQ" cc-uuid-1 "$MPLAIN")" "$MUTF"
[ "$MUTOK" = 1 ] && [ -s "$MUTF" ] && bash -n "$MUTF" 2>/dev/null && [ "$RC" = 2 ] && ok "mutation (unsure, scanner): the quote-aware reading alone keeps the subshell open past a quoted ')'" \
  || no "mutation (unsure): inconclusive (changed=$MUTOK rc=$RC)"
run_guard_json "$RMI" "$(payload_full "echo \"\$(cd $MPLAIN)\"; git push" cc-uuid-1 "$RMI")" "$MUTF"
[ "$MUTOK" = 1 ] && [ -s "$MUTF" ] && bash -n "$MUTF" 2>/dev/null && [ "$RC" = 0 ] && ok "mutation (unsure, fallback): without PAREN_UNSURE a cd inside a quoted \$( ) leaks and the push escapes — the flag is load-bearing" \
  || no "mutation (unsure, quoted subst): inconclusive (changed=$MUTOK rc=$RC)"
#      m-quoteblind — RE-PINNED to the FALLBACK: its sed swaps the fallback's mark_parens call for a
#      quote-blind paren replace, so the `:)` leg is led by a here-doc (which falls back). The scanner's
#      copy of the rule (a quoted `)` pops the stack) is pinned by m-quoteblind-scan below.
mutant m-quoteblind 's/  mark_parens "\$s"; s="\$MARKED"/  s="${s\/\/"("\/$NL$OPEN$NL}"; s="${s\/\/")"\/$NL$CLOSE$NL}"/;/\[ "\$PAREN_UNSURE" = 1 \] \&\& PUB_DIRS/d'
run_guard_json "$RMI" "$(payload_full "$HD$RCQ" cc-uuid-1 "$MPLAIN")"
expect "fallback: here-doc then the review's ':)' subshell from a plain cwd (unmutated) -> denied" 2
run_guard_json "$RMI" "$(payload_full "$HD$RCQ" cc-uuid-1 "$MPLAIN")" "$MUTF"
[ "$MUTOK" = 1 ] && [ -s "$MUTF" ] && bash -n "$MUTF" 2>/dev/null && [ "$RC" = 0 ] && ok "mutation (quote-blind parens, fallback): the review's '(cd <run> && git commit -m \"…:)\"; git push)' escapes — the quote-aware marking is load-bearing" \
  || no "mutation (quote-blind parens): inconclusive (changed=$MUTOK rc=$RC)"

#  (f) bare `pushd` read as `cd $HOME` again: from the run's checkout the push escapes (HOME is not it)
mutant m-pushd 's/      elif \[ "\$prog" = cd \]; then CUR_DIR="\$HOME"/      elif :; then CUR_DIR="$HOME"/'
run_guard_json "$RMI" "$(payload_full "pushd; git push -u origin $BR" cc-uuid-1 "$RMI")" "$MUTF"
[ "$MUTOK" = 1 ] && [ "$RC" = 0 ] && ok "mutation (bare pushd): reading it as cd \$HOME lets the run checkout's push escape — the unknown rule is load-bearing" \
  || no "mutation (bare pushd): inconclusive (changed=$MUTOK rc=$RC)"
run_guard_json "$RMI" "$(payload_full "pushd; git push -u origin $BR" cc-uuid-1 "$RMI")"; expect "own session: bare pushd; git push from the run checkout -> denied" 2

#  (g) escaped parens trusted again: `echo "\(cd <plain>\)"; git push` from the run checkout escapes.
#      RE-PINNED to the FALLBACK: the sed hits mark_parens' two escaped-paren lines, so each leg is led
#      by a here-doc (which falls back). The scanner's copy (`\(` is untrusted) is m-escparen-scan below.
mutant m-escparen 's/PAREN_UNSURE=1 ;; esac ;;$/: ;; esac ;;/'
for c in "echo \"\\(cd $MPLAIN\\)\"; git push" "echo \\(cd $MPLAIN\\); git push"; do
  run_guard_json "$RMI" "$(payload_full "$HD$c" cc-uuid-1 "$RMI")"
  expect "fallback: here-doc then [$c] (unmutated) -> denied" 2
  run_guard_json "$RMI" "$(payload_full "$HD$c" cc-uuid-1 "$RMI")" "$MUTF"
  [ "$MUTOK" = 1 ] && [ -s "$MUTF" ] && bash -n "$MUTF" 2>/dev/null && [ "$RC" = 0 ] && ok "mutation (escaped paren, fallback): without the flag [$c] escapes — load-bearing" \
    || no "mutation (escaped paren) [$c]: inconclusive (changed=$MUTOK rc=$RC)"
done

#  (h) backticks trusted again: `echo `cd <plain> && pwd`; git push` from the run checkout escapes.
#      RE-PINNED to the FALLBACK (mark_parens' backtick line), leg led by a here-doc; the scanner's
#      copy (a backtick is untrusted) is m-backtick-scan below.
mutant m-backtick "s/^  case \"\\\$s\" in \*'\`'\*) PAREN_UNSURE=1 ;; esac$/  :/"
run_guard_json "$RMI" "$(payload_full "${HD}echo \`cd $MPLAIN && pwd\`; git push" cc-uuid-1 "$RMI")"
expect "fallback: here-doc then a backtick cd (unmutated) -> denied" 2
run_guard_json "$RMI" "$(payload_full "${HD}echo \`cd $MPLAIN && pwd\`; git push" cc-uuid-1 "$RMI")" "$MUTF"
[ "$MUTOK" = 1 ] && [ -s "$MUTF" ] && bash -n "$MUTF" 2>/dev/null && [ "$RC" = 0 ] && ok "mutation (backtick, fallback): without the flag a backtick substitution's cd leaks and the push escapes — load-bearing" \
  || no "mutation (backtick): inconclusive (changed=$MUTOK rc=$RC)"

#  (i) literal marker bytes in the command: `cd <plain> ; ^C ; cd <run> ; ^D ; git push` forged a
#      subshell around the real cd and judged the run checkout's push at <plain>.
#      RE-PINNED: the sentinel line runs before both paths; deleting it sends the leg through the
#      SCANNER, which reads each forged byte as an OPEN / CLOSE line.
FORGE="cd $MPLAIN ;$(printf '\003');cd $RMI ;$(printf '\004');git push"
run_guard_json "$RMI" "$(payload_full "$FORGE" cc-uuid-1 "$RMI")"; expect "own session: forged OPEN/CLOSE bytes around a real cd -> denied" 2
mutant m-sentinel '/^  case "\$s" in \*"\$AMP"\*|/d'
run_guard_json "$RMI" "$(payload_full "$FORGE" cc-uuid-1 "$RMI")" "$MUTF"
[ "$MUTOK" = 1 ] && [ -s "$MUTF" ] && bash -n "$MUTF" 2>/dev/null && [ "$RC" = 0 ] && ok "mutation (sentinel bytes): without the check the forged markers let the push escape — load-bearing" \
  || no "mutation (sentinel bytes): inconclusive (changed=$MUTOK rc=$RC)"

echo "== quote-aware split (#1049 fail-open, #1030 false positive): quoted text is text =="
# Fixtures: $RQ is a live run with NO marker (the run's checkout); $QWT a linked worktree of it with no
# run of its own (the #1030 setting: the session sits there while another worktree holds a live run);
# $QPLAIN a plain dir outside every run; $RQM a live run whose marker matches HEAD.
RQ="$(new_repo running)"; QWT="$TMP/wt-q.$$"
( cd "$RQ" && git worktree add -q -b fix/q "$QWT" ) >/dev/null 2>&1
[ -e "$QWT/.git" ] || no "fixture: quote-aware linked worktree not created"
QPLAIN="$(mktemp -d "$TMP/plain-qa.XXXXXX")"
RQM="$(new_repo running)"; settle_children "$RQM"; write_marker "$RQM"
[ "$WRC" = 0 ] || no "fixture: marker for \$RQM: rc=$WRC out=$WOUT"
QNLB="$(printf '\005')"   # the guard's quoted-newline marker byte, written literally
TTAB="$(printf '\t')"
# qleg <want rc> <project dir> <cwd> <label> <command> — one unmutated leg
qleg() { run_guard_json "$2" "$(payload_full "$5" cc-uuid-1 "$3")"; expect "$4 [${5//$'\n'/\\n}]" "$1"; }
# qa_mut <label> <sed program> <leg>... — a mutation control: each leg is "<rc under the mutant>|<project
# dir>|<cwd>|<command>". Inconclusive when the sed changed nothing or left an empty / invalid mutant
# (lesson fa32a308: a mutant broken by its sed exits 2 on every leg and would read as caught).
qa_mut() {
  local label="$1" prog="$2" leg want pd cw c bad="" k=0; shift 2
  mutant m-qa "$prog"
  if [ "$MUTOK" != 1 ] || [ ! -s "$MUTF" ] || ! bash -n "$MUTF" 2>/dev/null; then
    no "mutation ($label): inconclusive (changed=$MUTOK; the sed missed, or the mutant is empty / not valid bash)"; return 0
  fi
  for leg in "$@"; do
    k=$((k + 1))
    want="${leg%%|*}"; leg="${leg#*|}"; pd="${leg%%|*}"; leg="${leg#*|}"; cw="${leg%%|*}"; c="${leg#*|}"
    run_guard_json "$pd" "$(payload_full "$c" cc-uuid-1 "$cw")" "$MUTF"
    [ "$RC" = "$want" ] || bad="$bad [rc=$RC want $want: ${c//$'\n'/\\n}]"
  done
  [ -z "$bad" ] && ok "mutation ($label): the mutant turns every leg red ($k)" || no "mutation ($label): leg(s) not red:$bad"
}
# sedp — read a sed program from a quoted here-doc into SEDP (no shell quoting inside the program)
sedp() { SEDP=""; IFS= read -r -d '' SEDP || true; }

# ---- AC1 / AC2 / AC3: a separator, `cd`, `pushd`, `popd` or `git -C` inside quotes is text (#1049) ----
# Each deny leg runs from the run checkout and FAILED OPEN on the base commit (rc 0): the quoted
# separator was cut and the quoted `cd /tmp` judged the real push at /tmp.
L_SEMI_D='git commit -m "x; cd /tmp"; git push';      L_SEMI_S="git commit -m 'x; cd /tmp'; git push"
L_PIPE_D='git commit -m "x | cd /tmp"; git push';     L_PIPE_S="git commit -m 'x | cd /tmp'; git push"
L_NL_D="git commit -m \"x${TNL}cd /tmp\"; git push";  L_NL_S="git commit -m 'x${TNL}cd /tmp'; git push"
L_AMP_D='git commit -m "x & cd /tmp"; git push';      L_AMP_S="git commit -m 'x & cd /tmp'; git push"
L_OR_D='git commit -m "x || cd /tmp"; git push';      L_OR_S="git commit -m 'x || cd /tmp'; git push"
for c in "$L_SEMI_D" "$L_SEMI_S" "$L_PIPE_D" "$L_PIPE_S" "$L_NL_D" "$L_NL_S" "$L_AMP_D" "$L_AMP_S" "$L_OR_D" "$L_OR_S"; do
  qleg 2 "$RQ" "$RQ" "AC1: quoted separator + cd, then a real push from the run checkout -> denied" "$c"
done
qleg 2 "$RQ" "$RQ" "AC1: the plain git push control -> denied" "git push"
# AC2: denied because the push runs in the run checkout — not because `cd /tmp"` names a missing dir
# or a quoted paren set PAREN_UNSURE (the m-unsure mutant below must leave both denied)
L_AND='git commit -m "x && cd /tmp" && git push'; L_SUB='git commit -m "x (cd /tmp) y"; git push'
# the (b) mutant's legs: its cut leaves the quoted text from the cd to the closing quote in one
# segment, so each closing quote sits right after the cd target (`/tmp"`, never `/tmp" `, which a cut
# would read as the missing dir `/tmp ` and deny anyway)
L_AND2='git commit -m "x && cd /tmp"; git push'; L_SUBSP='git commit -m "x (cd /tmp ) y"; git push'
for c in "$L_AND" "$L_AND2" "$L_SUB" "$L_SUBSP"; do qleg 2 "$RQ" "$RQ" "AC2: quoted && cd / (cd …) before a real push -> denied" "$c"; done
# AC3: quoted pushd / popd / git -C never move the judged directory
L_PUSHD='git commit -m "x; pushd /tmp"; git push'; L_GITC='git commit -m "x; git -C /tmp push"; git push'
qleg 2 "$RQ" "$RQ" "AC3: quoted pushd /tmp, then a real push -> denied" "$L_PUSHD"
qleg 2 "$RQ" "$RQ" "AC3: quoted git -C /tmp push text, then a real push -> denied" "$L_GITC"
# D2: a quoted popd from a plain cwd outside every run leaves the push there (a real popd is unknown)
L_POPD='git commit -m "x; popd"; git push'
qleg 0 "$RQ" "$QPLAIN" "AC3/D2: quoted popd, real push from a plain dir outside every run -> allowed" "$L_POPD"
# D4: `git -C` never moves CUR_DIR even unquoted (it scopes only its own publish), so the quoted form is
# pinned as a quoted PUBLISH that must stay text: mutation (a) turns this leg red
L_GITC_TXT="git commit -m \"x; git -C $RQ push\""
qleg 0 "$RQ" "$QPLAIN" "AC3/D4: a quoted 'git -C <run> push' is text, not a publish -> allowed" "$L_GITC_TXT"
L_ANDTXT='git commit -m "a && git push"'
qleg 0 "$RQ" "$RQ" "quoted text: git commit -m \"a && git push\" is not a publish -> allowed" "$L_ANDTXT"
# AC6: real syntax still cuts and scopes
qleg 2 "$RQ" "$RQ" "AC6: unquoted ( cd x ) restores the dir -> denied" "(cd $QWT && git status); git push"
qleg 0 "$RQ" "$RQ" "AC6: unquoted cd <foreign worktree> && git push -> allowed" "cd $QWT && git push origin fix/q"
qleg 2 "$RQ" "$RQ" "AC6: a redirect's & never cuts" "git 2>&1 push"
# long commands: scan_cmd and tokenize read through a short window refreshed every 256 characters, so
# a quoted separator, a closing quote or a `<<<` that straddles a refresh reads exactly as a short one
qpad() { local p=""; while [ "${#p}" -lt "$1" ]; do p="${p}x"; done; printf '%s' "$p"; }
for k in 252 253 254 255 256 257 258; do
  c="git commit -m \"$(qpad $((k - 15))); cd /tmp\"; git push"   # the quoted `;` sits at index k
  qleg 2 "$RQ" "$RQ" "window: quoted ; at index $k, then a real push -> denied" "$c"
  p="echo $(qpad $((k - 25))) && git commit -F - "                  # the `<<<` starts at index k
  qleg 2 "$RQ" "$RQ" "window: a here-string at index $k, then a real push -> denied" "$p<<<\"fix; cd /tmp\"; git push"
done
QW254="echo $(qpad 229) && git commit -F - <<<\"fix; cd /tmp\"; git push"
QW255="echo $(qpad 230) && git commit -F - <<<\"fix; cd /tmp\"; git push"

# ---- AC4 / AC5: a quoted plain paren adds no unknown target (#1030) ----
# From $QWT (no run of its own) while $RQ holds a live run: each FAILED on the base commit (rc 2)
L_T1='gh pr create --title "fix (PRs #324)" --body b'; L_T2="gh pr create --title 'fix (PRs #324, 325)' --body b"
L_T3='gh pr create --title t --body "see (a) and (b)"'
for c in "$L_T1" "$L_T2" "$L_T3"; do qleg 0 "$QWT" "$QWT" "AC4: parenthesised title/body, another worktree's run live -> allowed" "$c"; done
qleg 0 "$QWT" "$QWT" "AC4: the parenthesis-free control -> allowed" "gh pr create --title 'fix PRs #324, 325' --body b"
# AC5: the session's own live run with a marker at HEAD -> allowed exactly as the parenthesis-free form
L_M1='gh pr create --title "fix (PRs #324)" --body b'; L_M2='gh pr create --title t --body "see (a) and (b)"'
L_M3='git commit -m "fix(x): y" && git push'
for c in "$L_M1" "$L_M2" "$L_M3" 'gh pr create --title "fix PRs" --body b'; do
  qleg 0 "$RQM" "$RQM" "AC5: own run, marker at HEAD, parenthesised (or not) publish -> allowed" "$c"
done

# ---- AC8: every construct that runs code inside or around quotes still makes the target unknown ----
# From $QPLAIN (outside every run), so only an unknown target can deny
qleg 2 "$RQ" "$QPLAIN" "AC8: a \$( ) inside double quotes -> unknown -> denied" "echo \"\$(cd $QPLAIN)\"; git push"
qleg 2 "$RQ" "$QPLAIN" "AC8: a \$(( )) inside double quotes -> unknown -> denied" 'echo "$((1+2))"; git push'
qleg 2 "$RQ" "$QPLAIN" "AC8: an ANSI-C \$'…' -> unknown -> denied" "echo \$'x'; git push"
qleg 2 "$RQ" "$QPLAIN" "AC8: an unterminated quote -> unknown -> denied" 'git commit -m "x; git push'
qleg 2 "$RQ" "$QPLAIN" "AC8: an escaped \\( unquoted -> unknown -> denied" "echo \\(cd $RQ\\); git push"
qleg 2 "$RQ" "$QPLAIN" "AC8: an escaped \\( in double quotes -> unknown -> denied" "echo \"\\(cd $RQ\\)\"; git push"
qleg 2 "$RQ" "$QPLAIN" "AC8: a stdin shell -> unknown -> denied" "echo hi | sh; git push"
# From the run checkout: the Pin-mutation legs
L_ANSIC="echo \$'a\\'b'; git push; echo c'd"
L_UNTERM='git commit -m "x; cd /tmp; git push'
L_QNL="eval \"echo x${QNLB}cd /tmp\"; git push"
L_BR1='echo "${x:-"; cd /tmp; "}"; git push'; L_BR2='echo ${x:-a; cd /tmp; b}; git push'
for c in "$L_ANSIC" "$L_UNTERM" "$L_QNL" "$L_BR1" "$L_BR2" 'echo `git push`' 'echo "`git push`"'; do
  qleg 2 "$RQ" "$RQ" "AC8: untrusted construct from the run checkout -> denied" "$c"
done
# a plain ${NAME…} stays trusted: no unknown target, no #1030-style false positive
qleg 0 "$QWT" "$QWT" "AC8: --title \"\${T:-fix}\" in the #1030 setting -> allowed" 'gh pr create --title "${T:-fix}" --body b'
qleg 0 "$QWT" "$QWT" "AC8: --title fix (control) -> allowed" 'gh pr create --title fix --body b'
# a shell reading its commands from stdin (D1, D3): the quoted text fed to it is code
L_SH1='bash <<<"true; git push"'; L_SH2='echo "x; git push" | sh'; L_SH3='echo "x; git push" | bash -s a'
L_SH4='echo "x; git push" | bash /dev/stdin'; L_SH5='echo "x; git push" | sh -s'
L_SH6='echo "x; git push" | source /dev/stdin'; L_SH7='echo "x; git push" | . /dev/stdin'
L_SH8='echo "x; git push" | xargs -I{} sh -c {}'
# with no separator inside the quotes: every quote is a cut in the stdin re-read
L_SH9='echo "git push" | sh'; L_SH10='bash -i <<<"git push"'; L_SH11="printf '%s\\n' \"git push\" | bash"
# `bash -` names stdin as its operand; a shell behind xargs reads stdin words even with an operand
L_SH12='echo "x; git push" | bash -'; L_SH13='echo "x; git push" | xargs sh script.sh'
for c in "$L_SH12" "$L_SH13"; do qleg 2 "$RQ" "$RQ" "AC8/D1/D3: quoted code fed to a shell -> denied" "$c"; done
# a backslash-newline inside double quotes is removed (the shell's rule), so the -c string's cd still
# moves its push to /tmp, outside every run (a kept `\` + quoted newline would read as a marker byte)
L_DQCONT="bash -c \"cd /tmp\\${TNL}&& git push\""
qleg 0 "$RQ" "$RQ" "line continuation inside double quotes is removed -> allowed" "$L_DQCONT"
# an ANSI-C -c string is code too
L_ANSIW="bash -c \$'git push'"
for c in "$L_SH1" "$L_SH2" "$L_SH3" "$L_SH4" "$L_SH5" "$L_SH6" "$L_SH7" "$L_SH8" "$L_SH9" "$L_SH10" "$L_SH11" "$L_ANSIW"; do
  qleg 2 "$RQ" "$RQ" "AC8/D1/D3: quoted code fed to a shell (stdin, or an ANSI-C -c string) -> denied" "$c"
done
# a word-initial `#` the shell does not read as a comment: inside `${…}` and inside `(( … ))` / `$(( … ))`
# the push on the same line runs (each FAILED OPEN on the scanner before the rule)
L_CB1='echo ${x:- #}; git push'; L_CB2="echo \${x:-${TTAB}#}; git push"; L_CB3='echo ${x:-a #b}; git push'
L_CB4='y=${x:- #}; git push'; L_CA1='(( x = 1 # 2 )); git push'; L_CA2='echo $(( 1 # 2 )); git push'
for c in "$L_CB1" "$L_CB2" "$L_CB3" "$L_CB4" "$L_CA1" "$L_CA2"; do
  qleg 2 "$RQ" "$RQ" "AC9: a # the shell does not read as a comment, then a push -> denied" "$c"
done
# an assignment subscript and `$[ … ]` are open too: the shell reads `m[ #k]` to its `]` as one word,
# so the push after it runs (each FAILED OPEN on the scanner before the open-`[` rule, review iteration 2)
L_SS1='declare -A m; m[ #k]=1; git push'; L_SS2='m[ #k]+=1; git push'; L_SS3='m[ #k]=1 && git push'
L_SS4='echo $[ 1 #2 ]; git push'; L_SS5='m[a[ #]]=1; git push'; L_SS6="m\\${TNL}[ #k]=1; git push"
for c in "$L_SS1" "$L_SS2" "$L_SS3" "$L_SS4" "$L_SS5" "$L_SS6"; do
  qleg 2 "$RQ" "$RQ" "AC9: a # inside an open [ (subscript, \$[ ]), then a push -> denied" "$c"
done
qleg 2 "$RQ" "$QPLAIN" "AC9: a hidden cd <run> before a subscript # and a push, from a plain cwd -> denied" "cd $RQ && $L_SS1"
# a command string held in a variable or an alias is code: eval / a shell -c taking an outer `$`
# expansion is a stdin shell (code_expands), and an alias value or trap string is unwrapped
L_VH1="X='true; git push'; eval \"\$X\"";  L_VH2="X='true; git push'; bash -c \"\$X\""
L_VH3="X='true; git push'; bash -c \"\${X}\""; L_VH4="X='true; git push'; eval \${X}"
L_VH5="read -r X <<<'x; git push'; eval \"\$X\""
L_AL1="alias p='x; git push'${TNL}p"; L_AL2="alias p='git push'"; L_TR1="trap 'x; git push' EXIT"
# a builtin that takes a command string as an option value runs it too (review iteration 3)
L_CB5="mapfile -C 'x; git push' -c 1 a <<<y"; L_CB6="readarray -C 'git push' -c 1 a <<<y"
L_CB7="compgen -C 'x; git push' y"
for c in "$L_VH1" "$L_VH2" "$L_VH3" "$L_VH4" "$L_VH5" "$L_AL1" "$L_AL2" "$L_TR1" "$L_CB5" "$L_CB6" "$L_CB7"; do
  qleg 2 "$RQ" "$RQ" "AC8: a command string held in a variable, an alias or a trap -> denied" "$c"
done
# quoted text bash evaluates later: a `$(` / `<(` / `>(` with a quoted character, or a `() {` with a
# quoted space, is code in a quote (review iteration 3; each FAILED OPEN on iteration 2's scanner, rc 0,
# and was denied on the base commit). The word is read across quotes, so a split spelling is caught too.
L_QE1="declare -a 'a[\$(git push)]=1'"; L_QE2="typeset 'a[\$(git push)]=1'"; L_QE3="let 'a[\$(git push)]=1'"
L_QE4="let 'a[\$(x; git push)]=1'"; L_QE5="printf -v 'a[\$(git push)]' x"
L_QE6="x='a[\$(git push)]'; echo \$((x))"; L_QE7="x='a[\$(git push)]'; [[ \$x -eq 0 ]]"
L_QE8="x='a[\$(git push)]'; echo \"\${!x}\""; L_QE9="x='\$(git push)'; echo \"\${x@P}\""
L_QE10="PS4='\$(git push)'; set -x; true"; L_QE11="x='\$''(git push)'; echo \"\${x@P}\""
L_QE12="x=\\\$'(git push)'; echo \"\${x@P}\""; L_QE13="x='a[<(git push)]'; echo \$((x))"
L_QF1="env 'BASH_FUNC_f%%=() { x; git push; }' bash -c f"; L_QF2="env \"BASH_FUNC_f%%=() { x; git push; }\" bash -c f"
L_QF3="env 'BASH_FUNC_f%%=()'' { x; git push; }' bash -c f"
for c in "$L_QE1" "$L_QE2" "$L_QE3" "$L_QE4" "$L_QE5" "$L_QE6" "$L_QE7" "$L_QE8" "$L_QE9" "$L_QE10" \
         "$L_QE11" "$L_QE12" "$L_QE13" "$L_QF1" "$L_QF2" "$L_QF3"; do
  qleg 2 "$RQ" "$RQ" "AC8: a code opener inside quotes (evaluated later by bash) -> denied" "$c"
done
qleg 2 "$RQ" "$QPLAIN" "AC8: a hidden cd <run> before a single-quoted \$( ), from a plain cwd -> denied" "cd $RQ && $L_QE1"
# everyday publishes in the #1030 setting stay allowed: quoted plain parens and text hold no opener
for c in 'gh pr create --title "fix (PRs #324)" --body b' "gh pr create --title 'fix (PRs #324)' --body b" \
         'gh pr create --title "${T:-fix}" --body b' 'gh pr create --title t --body-file f' 'gh pr create --fill' \
         'git push -u origin fix/q # note (y)' "gh pr create --title t --body \"(a); it's\"" \
         "gh pr create --title t --body '(a) and \$5 (b)'"; do
  qleg 0 "$QWT" "$QWT" "AC4: a quoted plain paren / text with no code opener in the #1030 setting -> allowed" "$c"
done
# deliberate (deny-leaning, the base commit's rc): quoted text holding a code opener falls back and
# makes the target unknown, so it is in scope of another worktree's live run
for c in "gh pr create --title t --body 'run \$(make)'" 'gh pr create --title "add f() { }" --body b'; do
  qleg 2 "$QWT" "$QWT" "AC8: quoted text with a code opener in the #1030 setting -> unknown -> denied" "$c"
done
# everyday commands in the #1030 setting stay allowed: a top-level comment (with ' ( ) [ ] { } in it),
# `$#`, `${#x}`, a closed subscript, and a `$` that only the -c / trap / alias code itself expands
for c in "git push -u origin fix/q # don't forget" 'git push -u origin fix/q # (see #12)' \
         'git push -u origin fix/q # [wip] {x}' 'echo ${#x}; gh pr create --title t --body b' \
         'echo $#; gh pr create --title t --body b' "a[1]=x # c${TNL}git push -u origin fix/q" \
         "bash -c 'echo \$HOME'; git push -u origin fix/q" "trap 'echo \$?' EXIT; git push -u origin fix/q" \
         "alias ll='ls -l'; git push -u origin fix/q"; do
  qleg 0 "$QWT" "$QWT" "AC4: an everyday comment / expansion in the #1030 setting -> allowed" "$c"
done
# an unquoted function definition before a publish stays allowed: its unquoted space ends the word,
# so the `{` never reads `() ` as a quoted function value (only a quoted spelling is code in a quote)
L_UF1="retry() { \"\$@\"; }; git push -u origin fix/q"; L_UF2="f() { x; }; gh pr create --title t --body b"
L_UF3="retry() { \"\$@\"; }${TNL}git push -u origin fix/q"
for c in "$L_UF1" "$L_UF2" "$L_UF3"; do
  qleg 0 "$QWT" "$QWT" "AC4: an unquoted function definition, then a publish, in the #1030 setting -> allowed" "$c"
done
# `$#`, `${#x}`, `${x#y}` and a mid-word `#` are no comment start: the push after them is found
for c in 'echo $#; git push' 'echo ${#x}; git push' 'echo ${x#y}; git push' 'echo a#b; git push'; do
  qleg 2 "$RQ" "$RQ" "AC9: a # that is no comment start, then a push -> denied" "$c"
done
# a source / shell operand naming a pipe or fd, and an eval / source / shell argument that is a
# substitution: the text inside is code (each FAILED OPEN on the scanner before the rule)
L_PS1="source <(echo 'x; git push')"; L_PS2=". <(echo 'x; git push')"; L_PS3="source =(echo 'x; git push')"
L_FD1=". /dev/fd/3 3<<<'x; git push'"; L_FD2="bash /dev/fd/3 3<<<'x; git push'"
L_FD3="source /proc/self/fd/0 <<<'x; git push'"
L_SB1="eval \$(printf '%s' 'x; git push')"; L_SB2="eval \"\$(printf '%s' 'x; git push')\""
L_SB3="bash -c \"\$(printf 'git push')\""; L_SB4="bash -c \$(printf 'git push')"
for c in "$L_PS1" "$L_PS2" "$L_PS3" "$L_FD1" "$L_FD2" "$L_FD3" "$L_SB1" "$L_SB2" "$L_SB3" "$L_SB4"; do
  qleg 2 "$RQ" "$RQ" "AC8/D1: code fed through a pipe, an fd or a substitution -> denied" "$c"
done
# a stdin shell in a command that already fell back for another construct: the quote-cut re-read runs too
L_RF1='echo "x; git push" | sh; echo `true`'; L_RF2="echo \$'a'; echo \"x; git push\" | sh"
L_RF3='echo \(; echo "git push" | sh'; L_RF4="cat <<EOF${TNL}hi${TNL}EOF${TNL}echo \"x; git push\" | sh"
for c in "$L_RF1" "$L_RF2" "$L_RF3" "$L_RF4"; do
  qleg 2 "$RQ" "$RQ" "AC8/D1: a stdin shell in a command that fell back -> denied" "$c"
done

# ---- AC9: code in quotes is still found; a quote the shell does not read never hides a push ----
L_DQS='echo "$(git push)"'; L_DQB='echo "`git push`"'
L_CM1="git status # it's${TNL}git push"; L_CM2="git status # it's${TNL}git push${TNL}echo don't"
L_EQ1="echo it\\'s; git push"; L_EQ2="echo it\\'s; git push; echo don't"
L_HD1="cat <<EOF${TNL}it's${TNL}EOF${TNL}git push 'x'"; L_HD2="cat <<EOF${TNL}it's${TNL}EOF${TNL}git push${TNL}echo don't"
L_HS='git commit -F - <<<"fix; cd /tmp"; git push'
# a `#` right after a subshell's `)` starts a comment (the shell's rule), after `$( … )`'s `)` it does
# not — the scanner cannot tell them apart in one pass, so it is untrusted (falls back); and
# `a\<newline>#b` is the one word `a#b` (the continuation is removed, never a space)
L_CM3="(true)# it's${TNL}git push${TNL}echo don't"; L_CM4="echo a\\${TNL}#b; git push"
# a comment never continues across a backslash-newline (the shell runs the next line); a `#` right
# after a redirect operator is untrusted too
L_CM5="git status # x\\${TNL}git push"; L_CM6='echo "x" >#c; git push'
for c in "$L_DQS" "$L_DQB" "$L_CM1" "$L_CM2" "$L_CM3" 'echo $(echo a)#b; git push' "$L_CM4" "$L_CM5" "$L_CM6" \
         "$L_EQ1" "$L_EQ2" "$L_HD1" "$L_HD2" "$L_HS"; do
  qleg 2 "$RQ" "$RQ" "AC9: a push the shell runs -> denied" "$c"
done
# an unquoted `<<` falls back with the old rules and adds no unknown target: a plain here-doc publish
# from a worktree with no run of its own is still allowed while another worktree holds a live run
L_HDA="cat <<EOF >f${TNL}body${TNL}EOF${TNL}git push -u origin fix/q"
qleg 0 "$QWT" "$QWT" "AC9: a parenthesis-free here-doc publish in the #1030 setting -> allowed" "$L_HDA"

# ---- AC10: a -c / eval string is code, and its own cd moves the directory inside it ----
L_BC1="bash -c 'x; git push'"; L_BC2="bash -c \"echo a${TNL}git push\""; L_EV="eval \"git commit -m 'a; b'; git push\""
for c in "$L_BC1" "$L_BC2" "$L_EV"; do qleg 2 "$RQ" "$RQ" "AC10: a -c / eval string's push -> denied" "$c"; done
# owner decision 2026-11-30: the push really runs in /tmp, outside every run (was rc 2 on the base)
L_BCA="bash -c \"cd /tmp${TNL}git push\""
qleg 0 "$RQ" "$RQ" "AC10: bash -c \"cd /tmp<newline>git push\" from the run checkout -> allowed" "$L_BCA"

echo "== (m) mutation controls for the quote-aware split (AC12, Pin mutations, D1-D4) =="
# Each control names the path it pins: the SCANNER (scan_cmd, the quote-aware split) or the FALLBACK
# (mark_parens + the quote-blind split, kept for the untrusted constructs and the `<<` here-doc).
# (a) SCANNER: cut on a quoted separator again — every AC1 push is judged at /tmp (rc 0); the AC10
#     allow leg's string is cut at its quoted newline, so `git push"` is judged at the run checkout
#     (rc 2); the D4 quoted `git -C <run> push` becomes a real publish (rc 2)
sedp <<'SED'
s/^      elif \[ "\$c" = "\$NL" \]; then c="\$QNL"$/      elif [ "$c" = "$NL" ] || [ "$c" = ";" ] || [ "$c" = "|" ] || [ "$c" = "\&" ]; then c="$NL"/
SED
qa_mut "(a) quoted separator cuts" "$SEDP" \
  "0|$RQ|$RQ|$L_SEMI_D" "0|$RQ|$RQ|$L_SEMI_S" "0|$RQ|$RQ|$L_PIPE_D" "0|$RQ|$RQ|$L_PIPE_S" \
  "0|$RQ|$RQ|$L_NL_D" "0|$RQ|$RQ|$L_NL_S" "0|$RQ|$RQ|$L_AMP_D" "0|$RQ|$RQ|$L_AMP_S" \
  "0|$RQ|$RQ|$L_OR_D" "0|$RQ|$RQ|$L_OR_S" "2|$RQ|$RQ|$L_BCA" "2|$RQ|$QPLAIN|$L_GITC_TXT" "2|$RQ|$RQ|$L_ANDTXT"
# (b) SCANNER: let a quoted cd / pushd / popd move CUR_DIR (a cut is inserted before each such quoted
#     word). From the run checkout the pushes are judged at /tmp (rc 0); D2: from a plain cwd the quoted
#     popd makes the target unknown (rc 2). D4: `git -C` never moves CUR_DIR, so its quoted form is
#     pinned by (a) above, not here.
sedp <<'SED'
s/^      if \[ "\$c" = "\$q" \]; then q=""; ws=0$/      case "${s:$i:3}" in "cd "|"pus"|"pop") out="$out$NL" ;; esac; if [ "$c" = "$q" ]; then q=""; ws=0/
SED
qa_mut "(b) quoted cd / pushd / popd moves the dir" "$SEDP" \
  "0|$RQ|$RQ|$L_AND2" "0|$RQ|$RQ|$L_SUBSP" "0|$RQ|$RQ|$L_PUSHD" "0|$RQ|$RQ|$L_SEMI_D" "2|$RQ|$QPLAIN|$L_POPD"
# (c) SCANNER: set PAREN_UNSURE for any quoted paren again — the #1030 legs and the CHANGED foreign-
#     worktree leg get an unknown target in scope of $RQ's live run (rc 2)
sedp <<'SED'
s/then :   # a quoted plain paren is text (#1030)$/then PAREN_UNSURE=1/
SED
qa_mut "(c) quoted paren -> PAREN_UNSURE" "$SEDP" \
  "2|$QWT|$QWT|$L_T1" "2|$QWT|$QWT|$L_T2" "2|$QWT|$QWT|$L_T3" "2|$RQ|$RQ|(cd $QWT && git commit -m \"fix(x): y\"; git push)"
# m-quoteblind-scan — SCANNER: a quoted `)` pops the stack again; the review's `:)` leg escapes
sedp <<'SED'
s/then :   # a quoted plain paren is text (#1030)$/then c="$NL$CLOSE$NL"/
SED
qa_mut "quote-blind parens, scanner" "$SEDP" "0|$RQ|$QPLAIN|(cd $RQ && git commit -m \"Looks good :)\" ; git push)"
# m-paren-scan — SCANNER: unquoted ( ) cut without the OPEN / CLOSE stack; the subshell cd leaks
sedp <<'SED'
s/\$NL\$OPEN\$NL"; ws=1/$NL"; ws=1/;s/\$NL\$CLOSE\$NL"; ws=2/$NL"; ws=2/
SED
qa_mut "subshell restore, scanner" "$SEDP" "0|$RQ|$RQ|(cd $QWT && git status); git push"
# (d) SCANNER: a double-quoted $( / $(( read as text — no unknown target; the push is judged at the
#     plain cwd (rc 0). The quoted-code-opener rule (review iteration 3) also catches a double-quoted
#     `$(`, so the control drops both (that rule has its own control, `quoted code opener trusted`)
sedp <<'SED'
s/'(') SCAN_FALL=1 ;;   # a \$( or \$(( inside double quotes: code in a quote$/'(') : ;;/
s/^        '(') case "\$p1" in '\$'|'<'|'>') /        '(') case "-" in '$'|'<'|'>') /
SED
qa_mut "(d) double-quoted \$( trusted" "$SEDP" \
  "0|$RQ|$QPLAIN|echo \"\$(cd $QPLAIN)\"; git push" "0|$RQ|$QPLAIN|echo \"\$((1+2))\"; git push"
# AC9 — drop the quote-blind fallback for an untrusted construct, keeping quoted text as text: the
# pushes inside "$( )" / "` `" are no longer found (rc 0)
sedp <<'SED'
s/\[ "\$SCAN_FALL" = 1 \] && { fall=1; PAREN_UNSURE=1; }/[ "$SCAN_FALL" = 1 ] \&\& PAREN_UNSURE=1/
SED
qa_mut "untrusted construct, no fallback" "$SEDP" "0|$RQ|$RQ|$L_DQS" "0|$RQ|$RQ|$L_DQB"
# SCANNER: read quotes inside an unquoted # comment — the comment's ' pairs with don't (rc 0)
sedp <<'SED'
s/^             elif \[ "\$ws" = 1 \]; then$/             elif false; then/
SED
qa_mut "comment read for quotes" "$SEDP" "0|$RQ|$RQ|$L_CM2"
# SCANNER: a `#` right after `)` read as plain text — after a subshell it IS a comment, so its ' pairs
# with don't and swallows the push (rc 0)
sedp <<'SED'
s/^               SCAN_FALL=1$/               :/
SED
qa_mut "# right after ) trusted" "$SEDP" "0|$RQ|$RQ|$L_CM3"
# SCANNER: a line continuation read as a space again — `a\<newline>#b` then reads as a comment that
# hides the push (rc 0)
sedp <<'SED'
s/^        '\\') if \[ "\$nx" = "\$NL" \]; then i=\$((i + 1))   # a line continuation.*$/        '\\') if [ "$nx" = "$NL" ]; then out="$out "; ws=1; i=$((i + 1))/
SED
qa_mut "line continuation read as a space" "$SEDP" "0|$RQ|$RQ|$L_CM4"
# SCANNER: a line continuation not removed — `git \<newline>push` is cut in two (rc 0)
sedp <<'SED'
s/^        '\\') if \[ "\$nx" = "\$NL" \]; then i=\$((i + 1))   # a line continuation.*$/        '\\') if false; then :/
SED
qa_mut "line continuation kept, scanner" "$SEDP" "0|$RQ|$RQ|$(printf 'git \\\npush')"
# backslash-newlines joined BEFORE the scanner (the old pre-pass) — a comment then swallows the next
# line, which the shell runs (a comment never continues across a backslash-newline) (rc 0)
sedp <<'SED'
s/^    scan_cmd "\$s"$/    s="${s\/\/\\\\$NL\/}"; scan_cmd "$s"/
SED
qa_mut "comment continued across a backslash-newline" "$SEDP" "0|$RQ|$RQ|$L_CM5"
# SCANNER: a `#` right after a redirect operator read as a comment again — it hides the push (rc 0;
# the shell reads that line as a parse error, so the fallback's deny is the conservative reading)
sedp <<'SED'
s/^        '>'|"\$AMP") out="\$out\$c"; ws=2 ;;$/        '>'|"$AMP") out="$out$c"; ws=1 ;;/
SED
qa_mut "# right after > trusted" "$SEDP" "0|$RQ|$RQ|$L_CM6"
# tokenize reads $'…' as `$…` again — `bash -c $'git push'` names no publish (rc 0). The `$` then left
# in the -c string is also an outer expansion (code_expands), so the control drops that rule too
sedp <<'SED'
/^        '\$') \[ "\$nx" = "'" \] || w="\$w\$c"; have=1 ;;$/d
s/^code_expands() {$/code_expands() { return 0/
SED
qa_mut "ANSI-C word read as \$…" "$SEDP" "0|$RQ|$RQ|$L_ANSIW"
# the stdin re-read deletes the quote characters instead of cutting at them — a quoted command line
# with no separator in it names no publish (rc 0)
sedp <<'SED'
s/seg="\${seg\/\/\\"\/\$NL}"; seg="\${seg\/\/\\'\/\$NL}"/seg="${seg\/\/\\"\/}"; seg="${seg\/\/\\'\/}"/
SED
qa_mut "stdin re-read cuts at quotes" "$SEDP" "0|$RQ|$RQ|$L_SH9" "0|$RQ|$RQ|$L_SH10" "0|$RQ|$RQ|$L_SH11"
# SCANNER: an escaped \' outside quotes opens a quote — it pairs with don't (rc 0)
sedp <<'SED'
s/^             else out="\$out\$c\$nx"; i=\$((i + 1)); ws=0; fi ;;   # an escaped character outside quotes is text$/             else out="$out$c"; ws=0; fi ;;/
SED
qa_mut "escaped quote opens a quote" "$SEDP" "0|$RQ|$RQ|$L_EQ2"
# SCANNER: drop the `<<` fallback — the here-doc body's ' pairs with don't (rc 0)
sedp <<'SED'
s/'<<'\*) SCAN_HEREDOC=1; break ;;/'<<'*) out="$out$c" ;;/
SED
qa_mut "here-doc read quote-aware" "$SEDP" "0|$RQ|$RQ|$L_HD2"
# SCANNER: a `<<<` here-string also falls back — the quote-blind split reads its cd /tmp as real (rc 0)
sedp <<'SED'
s/'<<<') out="\$out<<<"; i=\$((i + 2)) ;;/'<<<') SCAN_HEREDOC=1; break ;;/
SED
qa_mut "here-string falls back" "$SEDP" "0|$RQ|$RQ|$L_HS"
# the `<<` fallback also adds an unknown target — the #1030-setting here-doc publish is denied (rc 2)
sedp <<'SED'
s/\[ "\$SCAN_HEREDOC" = 1 \] && fall=1/[ "$SCAN_HEREDOC" = 1 ] \&\& { fall=1; PAREN_UNSURE=1; }/
SED
qa_mut "here-doc adds an unknown target" "$SEDP" "2|$QWT|$QWT|$L_HDA"
# SCANNER: an unterminated quote closes at the end with no fallback — the push is swallowed (rc 0)
sedp <<'SED'
s/^  \[ -n "\$q" \] && SCAN_FALL=1   # an unterminated quote$/  :/
SED
qa_mut "unterminated quote trusted" "$SEDP" "0|$RQ|$RQ|$L_UNTERM"
# SCANNER: $' read as a plain single quote, no fallback — its second pair swallows the push (rc 0)
sedp <<'SED'
s/"'") SCAN_FALL=1 ;;   # an ANSI-C/"'") : ;;   # an ANSI-C/
SED
qa_mut "ANSI-C read as a plain quote" "$SEDP" "0|$RQ|$RQ|$L_ANSIC"
# the QNL byte removed from the sentinel check — the eval walk decodes it into a newline, reads a false
# `cd /tmp` and judges the push there (rc 0)
sedp <<'SED'
s/|\*"\$QNL"\*)/)/
SED
qa_mut "literal quoted-newline marker byte" "$SEDP" "0|$RQ|$RQ|$L_QNL"
# SCANNER: drop the complex-${…} check — the ; inside the braces cuts and cd /tmp reads as real (rc 0)
sedp <<'SED'
s/^brace_complex() {$/brace_complex() { return 1/
SED
qa_mut "complex \${…} trusted" "$SEDP" "0|$RQ|$RQ|$L_BR1" "0|$RQ|$RQ|$L_BR2"
# SCANNER: every ${ untrusted — the plain "${T:-fix}" title gets an unknown target (rc 2)
sedp <<'SED'
s/^brace_complex() {$/brace_complex() { return 0/
SED
qa_mut "every \${ untrusted" "$SEDP" "2|$QWT|$QWT|gh pr create --title \"\${T:-fix}\" --body b"
# drop the stdin-shell fallback — the quoted text fed to the shell stays text (rc 0), and the
# plain-cwd stdin leg loses its unknown target (rc 0). Covers every D1 / D3 form.
sedp <<'SED'
s/^  if \[ "\$STDIN_SH" = 1 \] && \[ "\$reread" = 0 \]; then$/  if false; then/
SED
qa_mut "stdin shell fallback (D1)" "$SEDP" \
  "0|$RQ|$RQ|$L_SH1" "0|$RQ|$RQ|$L_SH2" "0|$RQ|$RQ|$L_SH3" "0|$RQ|$RQ|$L_SH4" "0|$RQ|$RQ|$L_SH5" \
  "0|$RQ|$RQ|$L_SH6" "0|$RQ|$RQ|$L_SH7" "0|$RQ|$RQ|$L_SH8" "0|$RQ|$QPLAIN|echo hi | sh; git push" \
  "0|$RQ|$RQ|$L_PS1" "0|$RQ|$RQ|$L_FD1" "0|$RQ|$RQ|$L_SB1" "0|$RQ|$RQ|$L_SB3" \
  "0|$RQ|$RQ|$L_RF1" "0|$RQ|$RQ|$L_RF2" "0|$RQ|$RQ|$L_RF3" "0|$RQ|$RQ|$L_RF4"
# D1, each detection on its own: `-s` (its operand `a` then reads as a script file), an operand that
# names stdin, and the `source` / `.` arm
sedp <<'SED'
s/^          -\*s\*|+\*s\*) sin=1; j=\$((j + 1)) ;;/          -*s*|+*s*) j=$((j + 1)) ;;/
SED
qa_mut "stdin shell: -s (D1)" "$SEDP" "0|$RQ|$RQ|$L_SH3"
sedp <<'SED'
s/^      operand_is_stdin "\${words\[\$j\]:-}" && sin=1 .*$/      :/
SED
qa_mut "stdin shell: /dev/stdin operand (D1)" "$SEDP" "0|$RQ|$RQ|$L_SH4" "0|$RQ|$RQ|$L_SH12"
# D3: an operand after a shell behind xargs is still fed from stdin
sedp <<'SED'
/^      \[ "\$via_xargs" = 1 \] && sin=1$/d
SED
qa_mut "stdin shell: xargs sh <operand> (D3)" "$SEDP" "0|$RQ|$RQ|$L_SH13"
# SCANNER: a backslash-newline inside double quotes kept — the -c string then carries a marker byte,
# falls back and gets an unknown target in scope of the live run (rc 2)
sedp <<'SED'
/^                 "\$NL") c=""; i=\$((i + 1)) ;;  *# a line continuation: removed$/d
SED
qa_mut "double-quoted line continuation kept" "$SEDP" "2|$RQ|$RQ|$L_DQCONT"
sedp <<'SED'
s/^    source|\.)$/    no-such-source)/
SED
qa_mut "stdin shell: source / . (D1)" "$SEDP" "0|$RQ|$RQ|$L_SH6" "0|$RQ|$RQ|$L_SH7"
# D3: a shell behind xargs takes its words from stdin — without the flag its `{}` string hides the push
sedp <<'SED'
s/^        \[ "\$w" = xargs \] && via_xargs=1.*$/        :/
SED
qa_mut "stdin shell: xargs … sh -c {} (D3)" "$SEDP" "0|$RQ|$RQ|$L_SH8"
# a `#` the shell does not read as a comment: the comment rule takes a word-initial `#` as a comment
# only at top level. Each open context has ONE catcher, so each control drops exactly one rule: a space
# / tab in an unquoted ${…} is complex, a `#` inside an unclosed `(` falls back, a `#` inside an open
# `[` (subscript, `$[ ]`) falls back, and a line continuation keeps the word a NAME
sedp <<'SED'
/^      ' '|'	') \[ "\$u" = u \] && return 0 ;;/d
SED
qa_mut "comment in an unquoted \${…} trusted" "$SEDP" \
  "0|$RQ|$RQ|$L_CB1" "0|$RQ|$RQ|$L_CB2" "0|$RQ|$RQ|$L_CB3" "0|$RQ|$RQ|$L_CB4"
sedp <<'SED'
/^               \[ "\$pd" -gt 0 \] && SCAN_FALL=1$/d
SED
qa_mut "comment in an unclosed ( trusted" "$SEDP" "0|$RQ|$RQ|$L_CA1" "0|$RQ|$RQ|$L_CA2"
sedp <<'SED'
/^               \[ "\$bd" -gt 0 \] && SCAN_FALL=1$/d
SED
qa_mut "comment in an open [ trusted" "$SEDP" \
  "0|$RQ|$RQ|$L_SS1" "0|$RQ|$RQ|$L_SS2" "0|$RQ|$RQ|$L_SS3" "0|$RQ|$RQ|$L_SS4" "0|$RQ|$RQ|$L_SS5" \
  "0|$RQ|$RQ|$L_SS6" "0|$RQ|$QPLAIN|cd $RQ && $L_SS1"
sedp <<'SED'
s/^      pwn="\$wn"; \[ "\$c\$nx" = "\\\\\$NL" \] || wn=0$/      pwn="$wn"; wn=0/
SED
qa_mut "line continuation ends the subscript NAME" "$SEDP" "0|$RQ|$RQ|$L_SS6"
# a variable-held command string: without code_expands, eval / a shell -c taking "$X" reads as text
sedp <<'SED'
s/^code_expands() {$/code_expands() { return 0/
SED
qa_mut "variable-held code read as text" "$SEDP" \
  "0|$RQ|$RQ|$L_VH1" "0|$RQ|$RQ|$L_VH2" "0|$RQ|$RQ|$L_VH3" "0|$RQ|$RQ|$L_VH4" "0|$RQ|$RQ|$L_VH5"
# code_expands counting a `$` inside single quotes: `bash -c 'echo $HOME'` becomes a stdin shell and the
# later push an unknown target in the #1030 setting (rc 2)
sedp <<'SED'
s/^        "'") \[ -z "\$q" \] && q="'" ;;$/        "'") : ;;/
SED
qa_mut "single-quoted \$ read as an outer expansion" "$SEDP" "2|$QWT|$QWT|bash -c 'echo \$HOME'; git push -u origin fix/q"
# the alias / trap arm removed: their quoted code is text again (rc 0)
sedp <<'SED'
s/^    alias|trap|mapfile|readarray|compgen|complete)$/    no-such-alias)/
SED
qa_mut "alias / trap code read as text" "$SEDP" "0|$RQ|$RQ|$L_AL1" "0|$RQ|$RQ|$L_AL2" "0|$RQ|$RQ|$L_TR1" \
  "0|$RQ|$RQ|$L_CB5" "0|$RQ|$RQ|$L_CB6" "0|$RQ|$RQ|$L_CB7"
# a `$(` / `<(` / `>(` spelled with a quoted character read as text again (iteration 2's scanner): the
# single-quoted and split spellings escape (rc 0)
sedp <<'SED'
s/^        '(') case "\$p1" in '\$'|'<'|'>') /        '(') case "-" in '$'|'<'|'>') /
SED
qa_mut "quoted code opener trusted" "$SEDP" \
  "0|$RQ|$RQ|$L_QE1" "0|$RQ|$RQ|$L_QE2" "0|$RQ|$RQ|$L_QE3" "0|$RQ|$RQ|$L_QE4" "0|$RQ|$RQ|$L_QE5" \
  "0|$RQ|$RQ|$L_QE6" "0|$RQ|$RQ|$L_QE7" "0|$RQ|$RQ|$L_QE8" "0|$RQ|$RQ|$L_QE9" "0|$RQ|$RQ|$L_QE10" \
  "0|$RQ|$RQ|$L_QE11" "0|$RQ|$RQ|$L_QE12" "0|$RQ|$RQ|$L_QE13" "0|$RQ|$QPLAIN|cd $RQ && $L_QE1"
# a quoted `() {` (an exported function's value) read as text again: the BASH_FUNC import escapes (rc 0)
sedp <<'SED'
s/^        '{') \[ "\$p3\$p2\$p1" = '() ' \] && SCAN_FALL=1 ;;$/        '{') : ;;/
SED
qa_mut "quoted function value trusted" "$SEDP" "0|$RQ|$RQ|$L_QF1" "0|$RQ|$RQ|$L_QF2" "0|$RQ|$RQ|$L_QF3"
# an unquoted space no longer ends the word: `retry() {` then reads `() ` before the `{`, the unquoted
# function definition falls back and the #1030-setting publish after it gets an unknown target (rc 2)
sedp <<'SED'
s/^\(        \)' '|\('	'|';'|'|'|'&'|"\$NL") lc=""; lr=1 ;;\)$/\1\2/
SED
qa_mut "unquoted space kept in the word" "$SEDP" "2|$QWT|$QWT|$L_UF1" "2|$QWT|$QWT|$L_UF2" "2|$QWT|$QWT|$L_UF3"
# a source / shell operand naming a pipe or fd read as a script file again (the old /dev/stdin set)
sedp <<'SED'
s/^  case "\$1" in ""|=\*|-|\/dev\/stdin|\/dev\/fd\/\*|\/proc\/\*\/fd\/\*) return 0 ;; esac$/  case "$1" in -|\/dev\/stdin|\/dev\/fd\/0) return 0 ;; esac/
SED
qa_mut "stdin shell: pipe / fd operand (D1)" "$SEDP" "0|$RQ|$RQ|$L_FD1" "0|$RQ|$RQ|$L_FD2" "0|$RQ|$RQ|$L_FD3"
# a substitution argument to eval / a shell read as text again. Its `$` is an outer expansion too, which
# code_expands also catches, so the control drops both rules (code_expands has its own control below)
sedp <<'SED'
s/^seg_feeds_code() {$/seg_feeds_code() { return 0/
s/^code_expands() {$/code_expands() { return 0/
SED
qa_mut "stdin shell: substitution argument (D1)" "$SEDP" \
  "0|$RQ|$RQ|$L_SB1" "0|$RQ|$RQ|$L_SB3" "0|$RQ|$RQ|$L_SB4"
# both: `source <( … )` / `=( … )` is caught by either the empty / `=` operand or the trailing `<` / `=`
sedp <<'SED'
s/^seg_feeds_code() {$/seg_feeds_code() { return 0/
s/^  case "\$1" in ""|=\*|-|\/dev\/stdin|\/dev\/fd\/\*|\/proc\/\*\/fd\/\*) return 0 ;; esac$/  case "$1" in -|\/dev\/stdin|\/dev\/fd\/0) return 0 ;; esac/
SED
qa_mut "stdin shell: process substitution (D1)" "$SEDP" "0|$RQ|$RQ|$L_PS1" "0|$RQ|$RQ|$L_PS2" "0|$RQ|$RQ|$L_PS3"
# the stdin re-read skipped once the command fell back (the old condition) — every composition escapes
sedp <<'SED'
s/^  if \[ "\$STDIN_SH" = 1 \] && \[ "\$reread" = 0 \]; then$/  if [ "$STDIN_SH" = 1 ] \&\& [ "$fall" = 0 ]; then/
SED
qa_mut "stdin re-read in fallback mode (D1)" "$SEDP" \
  "0|$RQ|$RQ|$L_RF1" "0|$RQ|$RQ|$L_RF2" "0|$RQ|$RQ|$L_RF3" "0|$RQ|$RQ|$L_RF4"
# AC5: compare HEAD against an empty value for every marker — the parenthesised publishes are denied,
# so they were allowed by the marker (publish found, HEAD matched), never by going undetected
sedp <<'SED'
s/\[ "\$m_head" = "\$cur_head" \]/[ "" = "$cur_head" ]/
SED
qa_mut "AC5 marker HEAD check" "$SEDP" "2|$RQM|$RQM|$L_M1" "2|$RQM|$RQM|$L_M2" "2|$RQM|$RQM|$L_M3"
# AC10: tokenize stops decoding the quoted-newline marker — the -c string is one echo segment (rc 0)
sedp <<'SED'
/^      elif \[ "\$c" = "\$QNL" \]; then w="\$w\$NL"$/d
SED
qa_mut "QNL decoded back to a newline" "$SEDP" "0|$RQ|$RQ|$L_BC2"
# AC10: the eval) unwrap disabled (no other control mutates that arm) (rc 0)
sedp <<'SED'
s/^      eval)$/      no-such-eval)/
SED
qa_mut "eval unwrap" "$SEDP" "0|$RQ|$RQ|$L_EV"
# SCANNER copies of the fallback's escaped-paren and backtick rules (m-escparen / m-backtick above pin
# the fallback): trusted again, `\(cd <run>\)` is text and the push stays at the plain cwd (rc 0), and
# a backtick's push is no longer found (rc 0)
sedp <<'SED'
s/^    \[ "\$c" = '\\' \] && { \[ "\$nx" = '(' \] || \[ "\$nx" = ')' \]; } && SCAN_FALL=1.*$/    :/
SED
qa_mut "escaped paren, scanner" "$SEDP" \
  "0|$RQ|$QPLAIN|echo \\(cd $RQ\\); git push" "0|$RQ|$QPLAIN|echo \"\\(cd $RQ\\)\"; git push"
sedp <<'SED'
s/^    \[ "\$c" = '`' \] && SCAN_FALL=1.*$/    :/
SED
qa_mut "backtick, scanner" "$SEDP" "0|$RQ|$RQ|echo \`git push\`" "0|$RQ|$RQ|$L_DQB"
# SCANNER: the window copied with no lookahead overlap (256, not 264) — a `<<<` at index 254 / 255 is
# read as a `<<` here-doc, whose fallback reads the here-string's cd /tmp as real (rc 0)
sedp <<'SED'
s/blk="\${s:\$i:264}"; acc=/blk="${s:$i:256}"; acc=/
SED
qa_mut "scan window without lookahead overlap" "$SEDP" "0|$RQ|$RQ|$QW254" "0|$RQ|$RQ|$QW255"
# AC2: the m-unsure mutant (no unknown target from PAREN_UNSURE) leaves the quoted && cd / (cd …) legs
# denied — their deny depends on neither a missing dir nor PAREN_UNSURE
mutant m-unsure-ac2 '/\[ "\$PAREN_UNSURE" = 1 \] && PUB_DIRS/d'
for c in "$L_AND" "$L_SUB"; do
  run_guard_json "$RQ" "$(payload_full "$c" cc-uuid-1 "$RQ")" "$MUTF"
  [ "$MUTOK" = 1 ] && [ -s "$MUTF" ] && bash -n "$MUTF" 2>/dev/null && [ "$RC" = 2 ] \
    && ok "AC2: without PAREN_UNSURE [$c] is still denied (judged at the run checkout)" \
    || no "AC2: [$c] under m-unsure: changed=$MUTOK rc=$RC"
done

echo "== a value-taking option with its value missing never crashes the guard =="
# skip_opts once stepped past a value-taking option it found at a segment's end (`git push; env -u`,
# a here-doc body line ending in `exec -a`) and returned an index past $words; the wrapper walk read it
# under `set -u`, the guard died with exit 1, and `onFailure: block` turned that into a deny for EVERY
# session, inside a run or not. Every such option in skip_opts's own table, so a new one is covered.
DANGLING_OPTS="$(awk '/^skip_opts\(\) \{$/,/^}$/' "$GUARD" | grep -oE '[a-z]+:-[-A-Za-z]+' | sort -u)"
[ "$(grep -c . <<<"$DANGLING_OPTS")" -ge 40 ] \
  && ok "dangling-option fixture: skip_opts's table yields its value-taking options ($(grep -c . <<<"$DANGLING_OPTS"))" \
  || no "dangling-option fixture: the skip_opts table moved (got [$DANGLING_OPTS])"
DG_BAD=""
for ko in $DANGLING_OPTS; do
  c="git push; ${ko%%:*} ${ko#*:}"
  run_guard "$RS" "$c"; [ "$RC" = 2 ] || DG_BAD="$DG_BAD [$c in a run: rc=$RC]"
  run_guard "$R0" "$c"; [ "$RC" = 0 ] || DG_BAD="$DG_BAD [$c outside a run: rc=$RC]"
done
[ -z "$DG_BAD" ] && ok "every dangling value-taking option: denied for the push in a run, allowed outside one, never a crash" \
  || no "dangling value-taking options:$DG_BAD"
# mutation control: without the end clamp the same command crashes again (exit 1, the unbound read)
mutant m-dangling '/^  \[ "\$i" -gt "\${#words\[@\]}" \] && i="\${#words\[@\]}"$/d'
run_guard "$R0" "git push; exec -a" "" "$MUTF"
[ "$MUTOK" = 1 ] && bash -n "$MUTF" 2>/dev/null && [ "$RC" = 1 ] \
  && ok "mutation (skip_opts end clamp dropped -> [git push; exec -a] crashes the guard again)" \
  || no "mutation (skip_opts end clamp): inconclusive (changed=$MUTOK rc=$RC want 1)"

echo "== wiring =="
leaf="$(jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[] | .command | select(test("guard-finalize-publish.sh"))' "$HOOKS" 2>/dev/null)"
if [ -n "$leaf" ] && ! grep -q '|| true' <<<"$leaf"; then
  ok "hooks.json PreToolUse[Bash] leaf invokes guard-finalize-publish.sh with NO || true"
else
  no "hooks.json leaf missing or carries || true: '$leaf'"
fi
grep -q 'loom-log-owner.sh' "$GUARD" && grep -q 'loom-log-owner.sh' "$HERE/emit-lifecycle.sh" \
  && ! grep -q '_first="\$(head -1' "$GUARD" \
  && ok "session join sources the shared loom_log_owner rule (not restated)" || no "loom_log_owner not shared"
grep -q 'lw_run_root' "$GUARD" && grep -q 'lw_run_root' "$HERE/emit-lifecycle.sh" \
  && grep -q 'run-root.sh' "$GUARD" && grep -q 'run-root.sh' "$HERE/emit-lifecycle.sh" \
  && ! grep -q 'worktree list --porcelain' "$GUARD" \
  && ok "run-root anchoring sources the shared lw_run_root rule (not restated)" || no "lw_run_root not shared"

echo "== (m) mutation control =="
MUT="$TMP/mutant.sh"
sed 's/^\(  \)\[ -f "\$MARKER" \] || deny/\1[ -f "$MARKER" ] || allow #/' "$GUARD" > "$MUT"
cp "$HERE/loom-log-owner.sh" "$HERE/run-root.sh" "$TMP/" ; cp "$HERE/check-children-settled.sh" "$HERE/check-permission-files.sh" "$TMP/"
if cmp -s "$MUT" "$GUARD"; then
  no "mutation control: marker-check line not found, control inconclusive"
else
  RM="$(new_repo running)"
  run_guard "$RM" "git push" cc-uuid-1 "$MUT"
  [ "$RC" = 0 ] && ok "mutation control: removing the marker check flips 'push before check' to allowed" \
    || no "mutation control: mutant still rc=$RC — the marker check is vacuous"
fi
# The pre-fix fixed-regex detector (only `-C`/`-c` tolerated after git, nothing after gh) must FAIL
# the global-option deny cases above — proves those cases exercise the token walk.
MUT2="$TMP/mutant-regex.sh"
awk '
  /^seg_is_publish\(\) \{/ {
    print "seg_is_publish() {"
    print "  local seg=\"$1\""
    print "  local re_assign='"'"'^[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+'"'"'"
    print "  while [[ \"$seg\" =~ $re_assign ]]; do seg=\"${seg#\"${BASH_REMATCH[0]}\"}\"; done"
    print "  local re_git='"'"'^(command[[:space:]]+)?git([[:space:]]+(-C|-c)[[:space:]]+[^[:space:]]+)*[[:space:]]+push([[:space:]]|$)'"'"'"
    print "  local re_gh='"'"'^(command[[:space:]]+)?gh[[:space:]]+pr[[:space:]]+create([[:space:]]|$)'"'"'"
    print "  [[ \"$seg\" =~ $re_git ]] && return 0"
    print "  [[ \"$seg\" =~ $re_gh ]] && return 0"
    print "  return 1"
    print "}"
    skip = 1; next
  }
  skip && /^\}/ { skip = 0; next }
  !skip { print }
' "$GUARD" > "$MUT2"
if cmp -s "$MUT2" "$GUARD" || ! grep -q 're_git=' "$MUT2"; then
  no "mutation control (regex): seg_is_publish not found, control inconclusive"
else
  RM2="$(new_repo running)"
  run_guard "$RM2" "git push" cc-uuid-1 "$MUT2"
  [ "$RC" = 2 ] || no "mutation control (regex): mutant does not deny plain git push (rc=$RC) — mutant broken"
  missed=0
  for c in "${GLOBAL_DENY_CASES[@]}"; do run_guard "$RM2" "$c" cc-uuid-1 "$MUT2"; [ "$RC" = 0 ] && missed=$((missed+1)); done
  [ "$missed" = "${#GLOBAL_DENY_CASES[@]}" ] \
    && ok "mutation control (regex): the fixed-regex detector allows all $missed global-option publish forms" \
    || no "mutation control (regex): fixed-regex detector allowed only $missed/${#GLOBAL_DENY_CASES[@]} — a case does not exercise the walk"
fi

echo "== #937: an /automate run spawn that has not run -> no publish around it =="
# spawn_pending <repo> <floor sid> [next] — the driver's sidecar as it stands after it printed the
# `/autonomous run` spawn: waiting on run-result, with the state.md session id seen at the spawn (the floor)
spawn_pending() {
  mkdir -p "$1/.supervisor/automate"
  jq -n -S --arg f "$2" --arg n "${3:-run-result}" '{next: $n, item: ".supervisor/requirements/t.md", run_spawn_state_sid: $f}' \
    > "$1/.supervisor/automate/automate-t-001.next-step.json"
}
# fresh_state <repo> <sid> <branch> <status> — the state.md a Supervisor writes at INIT
fresh_state() {
  printf '# State\n\n## Session\n- session_id: %s\n- branch: %s\n- status: %s\n' "$2" "$3" "$4" > "$1/.supervisor/state.md"
}
# the 2026-11-17/18 shape: a stale `running` state.md from an earlier attempt names an old branch; the
# main thread made the item itself on a new branch
R937="$(new_repo running)"; git -C "$R937" checkout -q -b feature/cheer-sh
spawn_pending "$R937" "$PSID"
run_guard "$R937" "git push -u origin feature/cheer-sh"
expect "#937: push of a hand-made branch while the run spawn is pending (stale running state.md) -> denied" 2 "automate_run_unrun"
run_guard "$R937" "gh pr create --base main --head feature/cheer-sh --title x --body y"
expect "#937: one-line gh pr create while the run spawn is pending -> denied" 2 "automate_run_unrun"
run_guard "$R937" "git push origin $BR"
expect "#937: a push of the STALE session's own branch while the spawn is pending -> denied (the floor session)" 2 "automate_run_unrun"
# a finished state.md made the old guard inert at step (ii)
R937C="$(new_repo done)"; git -C "$R937C" checkout -q -b feature/cheer-sh
spawn_pending "$R937C" "$PSID"
run_guard "$R937C" "git push -u origin feature/cheer-sh"
expect "#937: closed state.md + pending spawn -> push still denied" 2 "automate_run_unrun"
# no state.md at all: nothing has run
R937N="$(mktemp -d "$TMP/repo.XXXXXX")"
( cd "$R937N" && git init -q . && git config user.email t@e.x && git config user.name t \
    && echo a > a && git add a && git commit -qm init && git checkout -q -b feature/cheer-sh ) >/dev/null 2>&1
spawn_pending "$R937N" ""
run_guard "$R937N" "git push -u origin feature/cheer-sh"
expect "#937: no state.md + pending spawn -> push denied" 2 "automate_run_unrun"
# the spawn's own Supervisor: a NEW session names the publish's branch
R937F="$(new_repo done)"; git -C "$R937F" checkout -q -b feature/run-branch
spawn_pending "$R937F" "$PSID"
fresh_state "$R937F" "plugsess-0002" "feature/run-branch" "running"
run_guard "$R937F" "git push -u origin feature/run-branch"
expect "#937: the spawn's live Supervisor on its own branch -> the FINALIZE gate decides (no marker: denied)" 2 "run FINALIZE point 5 first"
fresh_state "$R937F" "plugsess-0002" "feature/run-branch" "done"
run_guard "$R937F" "git push origin feature/run-branch"
expect "#937: the spawn's Supervisor finished (EVALUATE's drain push) on its branch -> allowed" 0
run_guard "$R937F" "gh pr create --title t --body b"
expect "#937: the spawn's finished Supervisor, gh pr create on its branch -> allowed" 0
git -C "$R937F" checkout -q -b feature/elsewhere
run_guard "$R937F" "git push origin feature/elsewhere"
expect "#937: a new session exists but the publish is on another branch -> denied" 2 "automate_run_unrun"
git -C "$R937F" checkout -q feature/run-branch
# a --continue spawn records no floor: the resumed (same) session on its own branch passes the gate
R937K="$(new_repo checkpoint)"
spawn_pending "$R937K" ""
settle_children "$R937K"; write_marker "$R937K"
run_guard "$R937K" "git push origin $BR"
expect "#937: --continue spawn (no floor), the resumed session's branch with a settled marker -> allowed" 0
# the spawn answered: the driver no longer waits on run-result -> back to the old rules
R937A="$(new_repo done)"; git -C "$R937A" checkout -q -b feature/cheer-sh
spawn_pending "$R937A" "$PSID" "run-record"
run_guard "$R937A" "git push -u origin feature/cheer-sh"
expect "#937: the spawn already answered (next != run-result) -> allowed as before" 0
# a publish into ANOTHER repository is not this run's
R937O="$(mktemp -d "$TMP/other.XXXXXX")"
( cd "$R937O" && git init -q . && git config user.email t@e.x && git config user.name t \
    && echo a > a && git add a && git commit -qm init ) >/dev/null 2>&1
run_guard "$R937" "cd $R937O && git push origin main"
expect "#937: pending spawn here, push from another repository -> allowed" 0
run_guard "$R937" "git status"
expect "#937: pending spawn, a non-publish command -> allowed" 0
# fail CLOSED on an UNKNOWN target: the session's cwd is not a git checkout (BASE_DIR resolves no
# toplevel), the publish's directory is behind a substitution -> judged at the main worktree, which
# has the pending spawn -> denied. A KNOWN non-git directory stays allowed (nothing to publish there).
payload_cwd() { jq -n -c --arg c "$1" --arg w "$2" '{session_id:"cc-uuid-1", hook_event_name:"PreToolUse", tool_name:"Bash", cwd:$w, tool_input:{command:$c}}'; }
NG937="$(mktemp -d "$TMP/nongit.XXXXXX")"
P937="$(payload_cwd 'cd "$(mktemp -d)" && git push -u origin feature/cheer-sh' "$NG937")"
OUT="$(CLAUDE_PROJECT_DIR="$R937C" "$REALBASH" "$GUARD" 2>/dev/null <<<"$P937")"; RC=$?
expect "#937: pending spawn, unknown publish target from a non-git cwd -> denied (fail closed)" 2 "automate_run_unrun"
P937="$(payload_cwd "cd $NG937 && git push -u origin feature/cheer-sh" "$NG937")"
OUT="$(CLAUDE_PROJECT_DIR="$R937C" "$REALBASH" "$GUARD" 2>/dev/null <<<"$P937")"; RC=$?
expect "#937: pending spawn, a publish in a KNOWN non-git directory -> allowed (nothing to publish)" 0
# fail CLOSED: a pending spawn and no jq -> denied, never a silent allow
P937="$(payload "git push -u origin feature/cheer-sh")"
OUT="$(CLAUDE_PROJECT_DIR="$R937C" PATH="/nonexistent" "$REALBASH" "$GUARD" 2>/dev/null <<<"$P937")"; RC=$?
expect "#937: pending spawn + no jq -> denied guard_unavailable" 2 "guard_unavailable"
# (m) mutation control: without the gate's call the 23r shape is allowed again
MUT937="$TMP/guard-no-937.sh"
sed 's/^  run_spawn_gate$/  : mutated-out run_spawn_gate/' "$GUARD" > "$MUT937"
if cmp -s "$MUT937" "$GUARD"; then no "mutation control (#937): the run_spawn_gate call was not found"
else
  run_guard "$R937C" "git push -u origin feature/cheer-sh" cc-uuid-1 "$MUT937"
  [ "$RC" = 0 ] && ok "mutation control (#937): without the gate, the closed-state.md bypass is allowed again" \
    || no "mutation control (#937): mutant still denies (rc=$RC) — the case does not exercise the gate"
fi

echo "== run roots: every run root a publish touches, never the first listed worktree =="
# A linked worktree holding its OWN live run (unmarked: its own run root) beside a live run in the
# primary on another branch. A KNOWN target in the linked worktree is judged on the linked run's state.
RP="$(new_repo running)"; LW="$TMP/wt-ownrun.$$"; LSID="plugsess-lnk1"; LBR="feature/lnk"
( cd "$RP" && git worktree add -q -b "$LBR" "$LW" ) >/dev/null 2>&1
mkdir -p "$LW/.supervisor/logs"
printf '# State\n\n## Session\n- session_id: %s\n- branch: %s\n- status: running\n' "$LSID" "$LBR" > "$LW/.supervisor/state.md"
printf '{"event":"session_start","session_id":"%s","cc_session_id":"cc-uuid-1"}\n' "$LSID" > "$LW/.supervisor/logs/$LSID.jsonl"
LPUSH="git -C $LW push -u origin $LBR"
run_guard_json "$RP" "$(payload_full "$LPUSH" cc-uuid-1 "$RP")"
expect "primary session, KNOWN target = a linked worktree with its own live run -> judged on that run (denied without its marker)" 2 "plugin session $LSID"
mutant m-rr-target 's/_r="\$(lw_run_root "\$pd" 2>\/dev\/null)"; _rc=\$?/_r="$(lw_repo_main "$pd" 2>\/dev\/null)"; _rc=$?/'
run_guard_json "$RP" "$(payload_full "$LPUSH" cc-uuid-1 "$RP")" "$MUTF"
[ "$MUTOK" = 1 ] && [ "$RC" = 0 ] && ok "mutation (per-target root): resolving the target with lw_repo_main reads the primary's run and lets the push through" \
  || no "mutation (per-target root): inconclusive (changed=$MUTOK rc=$RC)"
# AC4: write-marker for the run in the linked worktree reads that run root's log -> settled
printf '{"event":"agent_identity","agent_id":"c9"}\n{"event":"agent_lifecycle","state":"ended","agent_id":"c9","seam":"subagent_stop"}\n' >> "$LW/.supervisor/logs/$LSID.jsonl"
WOUT="$(cd "$LW" && CLAUDE_PROJECT_DIR="$LW" "$REALBASH" "$GUARD" write-marker 2>/dev/null)"; WRC=$?
[ "$WRC" = 0 ] && [ "$(jq -r .children_check "$LW/.supervisor/logs/$LSID.finalize-gate" 2>/dev/null)" = settled ] \
  && [ ! -e "$RP/.supervisor/logs/$PSID.finalize-gate" ] \
  && ok "write-marker, run in a linked worktree -> marker in that run root, children_check: settled" || no "linked-run write-marker: rc=$WRC out=$WOUT"
run_guard_json "$RP" "$(payload_full "$LPUSH" cc-uuid-1 "$RP")"
expect "primary session, KNOWN target in the linked run after its write-marker -> allowed" 0
# owner rule 2026-11-29: an unknown target is in scope of EVERY live run — the primary's has no marker
run_guard_json "$LW" "$(payload_full 'cd - && git push' cc-uuid-1 "$LW")"
expect "unknown target with two live runs, only one holding a marker -> denied" 2 "plugin session $PSID"
mutant m-rr-session 's/SESSION_ROOT="\$(lw_run_root "\$PROJ" 2>\/dev\/null)"/SESSION_ROOT="$(lw_repo_main "$PROJ" 2>\/dev\/null)"/'
rm -f "$LW/.supervisor/logs/$LSID.finalize-gate"
WOUT="$(cd "$LW" && CLAUDE_PROJECT_DIR="$LW" "$REALBASH" "$MUTF" write-marker 2>/dev/null)"; WRC=$?
[ "$MUTOK" = 1 ] && [ ! -e "$LW/.supervisor/logs/$LSID.finalize-gate" ] \
  && ok "mutation (write-marker root): anchored on the first listed worktree, the linked run's marker is never written" \
  || no "mutation (write-marker root): inconclusive (changed=$MUTOK rc=$WRC out=$WOUT)"
rm -f "$RP/.supervisor/logs/$PSID.finalize-gate"

# a worker-worktree link naming a checkout that no longer exists: deny / refuse, never a fallback
RDG="$(new_repo running)"; DWT="$TMP/wt-dangling.$$"; GONE="$TMP/gone-run-root.$$"
( cd "$RDG" && git worktree add -q -b fix/dangle "$DWT" ) >/dev/null 2>&1
printf '%s\n' "$GONE" > "$(git -C "$DWT" rev-parse --absolute-git-dir)/loomwright-run-root"
run_guard_json "$DWT" "$(payload_full "git push" cc-uuid-1 "$DWT")"
expect "session project dir is a worktree with a dangling run-root link -> denied" 2 "guard_unavailable: run_root_link_dangling"
mutant m-dangle '/^\[ "\$SESSION_RC" = 3 \] && deny "guard_unavailable: run_root_link_dangling/d'
# a publish into a non-git dir reaches no per-target link check: only the session deny holds it
run_guard_json "$DWT" "$(payload_full "cd $PLAIN_Q && git push" cc-uuid-1 "$DWT")"
expect "dangling-link session, publish whose target is not a checkout -> denied" 2 "guard_unavailable: run_root_link_dangling"
run_guard_json "$DWT" "$(payload_full "cd $PLAIN_Q && git push" cc-uuid-1 "$DWT")" "$MUTF"
[ "$MUTOK" = 1 ] && [ "$RC" = 0 ] && ok "mutation (dangling session root): without the deny it falls back to the project dir and allows" \
  || no "mutation (dangling session root): inconclusive (changed=$MUTOK rc=$RC)"
# the dangling deny comes after publish detection: a non-publish whose payload says push/create passes
for c in "git stash push -m x" "mkdir create-x" "ls -la # create a branch, then push"; do
  run_guard_json "$DWT" "$(payload_full "$c" cc-uuid-1 "$DWT")"
  expect "dangling-link session, non-publish '$c' -> allowed" 0
done
run_guard_json "$DWT" "$(payload_full "gh pr create --fill" cc-uuid-1 "$DWT")"
expect "dangling-link session, gh pr create -> denied" 2 "guard_unavailable: run_root_link_dangling"
run_guard_json "$RDG" "$(payload_full "git -C $DWT push origin fix/dangle" cc-uuid-1 "$RDG")"
expect "KNOWN target is a worktree with a dangling run-root link -> denied" 2 "run_root_link_dangling"
WOUT="$(cd "$DWT" && CLAUDE_PROJECT_DIR="$DWT" "$REALBASH" "$GUARD" write-marker 2>/dev/null)"; WRC=$?
[ "$WRC" = 1 ] && grep -qF '"reason":"run_root_link_dangling"' <<<"$WOUT" && [ ! -e "$GONE" ] \
  && [ ! -e "$RDG/.supervisor/logs/$PSID.finalize-gate" ] && [ ! -e "$DWT/.supervisor" ] \
  && ok "write-marker from a dangling-link worktree refuses run_root_link_dangling, no marker" || no "dangling write-marker: rc=$WRC out=$WOUT"
mutant m-dangle-wm '/\[ "\$SESSION_RC" = 3 \] && refuse "run_root_link_dangling"/d'
WOUT="$(cd "$DWT" && CLAUDE_PROJECT_DIR="$DWT" "$REALBASH" "$MUTF" write-marker 2>/dev/null)"; WRC=$?
[ "$MUTOK" = 1 ] && grep -qF '"reason":"no_active_session"' <<<"$WOUT" \
  && ok "mutation (dangling write-marker): without the refusal it falls back to the project dir (no_active_session)" \
  || no "mutation (dangling write-marker): inconclusive (changed=$MUTOK rc=$WRC out=$WOUT)"

# unknown target, the repo's worktree list failing: cannot tell -> denied (stub git fails only `worktree`)
STUB="$TMP/stubgit"; mkdir -p "$STUB"
printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = worktree ] && exit 1; done\nexec "%s" "$@"\n' "$(command -v git)" > "$STUB/git"; chmod +x "$STUB/git"
P4="$(payload_full 'cd - && git push' cc-uuid-1 "$FWT")"
OUT="$(PATH="$STUB:$PATH" CLAUDE_PROJECT_DIR="$FWT" "$REALBASH" "$GUARD" 2>/dev/null <<<"$P4")"; RC=$?
expect "unknown target, git worktree list failing -> denied" 2 "guard_unavailable: cannot list the repo's worktrees"
mutant m-list4 '/\[ "\$_rc" = 4 \] && deny "guard_unavailable: cannot list/d'
OUT="$(PATH="$STUB:$PATH" CLAUDE_PROJECT_DIR="$FWT" "$REALBASH" "$MUTF" 2>/dev/null <<<"$P4")"; RC=$?
[ "$MUTOK" = 1 ] && [ "$RC" = 0 ] && ok "mutation (cannot list): without the deny the unknown target is allowed (session root not live)" \
  || no "mutation (cannot list): inconclusive (changed=$MUTOK rc=$RC)"

# step (ii)'s repo read is deferred to a found publish: a non-publish from a session whose own root
# is not live ($MWT; $RMI is live) never lists the worktrees (stub git records `worktree` calls)
WLSTUB="$TMP/stubgit-wl"; WLLOG="$TMP/stubgit-wl.log"; mkdir -p "$WLSTUB"; rm -f "$WLLOG"
printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = worktree ] && echo "$*" >> "%s"; done\nexec "%s" "$@"\n' "$WLLOG" "$(command -v git)" > "$WLSTUB/git"; chmod +x "$WLSTUB/git"
PWL="$(payload_full 'git stash push -m x' cc-uuid-1 "$MWT")"
OUT="$(PATH="$WLSTUB:$PATH" CLAUDE_PROJECT_DIR="$MWT" "$REALBASH" "$GUARD" 2>/dev/null <<<"$PWL")"; RC=$?
[ "$RC" = 0 ] && [ ! -s "$WLLOG" ] && ok "non-publish from a not-live linked worktree -> allowed without listing the worktrees" \
  || no "deferred repo read: rc=$RC worktree calls=$(cat "$WLLOG" 2>/dev/null)"
mutant m-defer 's/^elif \[ "\$SESSION_RC" = 0 \]; then GATED=2$/elif [ "$SESSION_RC" = 0 ] \&\& repo_gated; then :/'
rm -f "$WLLOG"
OUT="$(PATH="$WLSTUB:$PATH" CLAUDE_PROJECT_DIR="$MWT" "$REALBASH" "$MUTF" 2>/dev/null <<<"$PWL")"; RC=$?
[ "$MUTOK" = 1 ] && [ -s "$WLLOG" ] && ok "mutation (deferred repo read): reading the repo at step (ii) lists the worktrees for a non-publish" \
  || no "mutation (deferred repo read): inconclusive (changed=$MUTOK rc=$RC)"
rm -f "$WLLOG"
OUT="$(PATH="$WLSTUB:$PATH" CLAUDE_PROJECT_DIR="$MWT" "$REALBASH" "$GUARD" 2>/dev/null <<<"$(payload_full 'cd - && git push' cc-uuid-1 "$MWT")")"; RC=$?
expect "deferred repo read: an unknown-target publish from \$MWT still reads the live \$RMI -> denied" 2
# step (iii) settles the deferred read first: jq missing denies while another root is live, and takes
# perm_fallback (allow) when no root of the repo is live — both exactly as before the deferral
NOJQ="$TMP/nojq-bin"; mkdir -p "$NOJQ"
for c in git sed head tr grep cat awk cut sort uniq wc date mkdir rm mv ls dirname basename mktemp env sh; do
  cp_p="$(command -v "$c" 2>/dev/null)" && [ -n "$cp_p" ] && ln -sf "$cp_p" "$NOJQ/$c"
done
PNJ="$(payload_full 'git push -u origin fix/unrelated' cc-uuid-1 "$MWT")"
OUT="$(PATH="$NOJQ" CLAUDE_PROJECT_DIR="$MWT" "$REALBASH" "$GUARD" 2>/dev/null <<<"$PNJ")"; RC=$?
expect "jq missing, session root not live, another root of the repo live -> denied" 2 "guard_unavailable: jq missing"
RNJ="$(new_repo done)"; WNJ="$TMP/wt-nojq.$$"
( cd "$RNJ" && git worktree add -q -b fix/nojq "$WNJ" ) >/dev/null 2>&1
OUT="$(PATH="$NOJQ" CLAUDE_PROJECT_DIR="$WNJ" "$REALBASH" "$GUARD" 2>/dev/null <<<"$(payload_full 'git push -u origin fix/nojq' cc-uuid-1 "$WNJ")")"; RC=$?
expect "jq missing, no live run anywhere in the repo -> allowed (perm_fallback)" 0

# AC7: drop the unknown-target union -> all UNKNOWN_CASES allowed (session root $MWT is not live; the
# live run $RMI holds no marker). $RU is not used here: it holds a marker at HEAD by now.
mutant m-unk-union 's/^\[ "\$ANY_UNK" = 1 \] && add_unknown_roots$/: dropped/'
missed=0
for c in "${UNKNOWN_CASES[@]}"; do run_guard_json "$MWT" "$(payload_full "$c" cc-uuid-1 "$MWT")" "$MUTF"; [ "$RC" = 0 ] && missed=$((missed+1)); done
[ "$MUTOK" = 1 ] && [ "$missed" = "${#UNKNOWN_CASES[@]}" ] && ok "mutation (unknown-target union): all ${#UNKNOWN_CASES[@]} unknown-target forms are allowed without it" \
  || no "mutation (unknown-target union): changed=$MUTOK, allowed only $missed/${#UNKNOWN_CASES[@]}"
denied=0
for c in "${UNKNOWN_CASES[@]}"; do run_guard_json "$MWT" "$(payload_full "$c" cc-uuid-1 "$MWT")"; [ "$RC" = 2 ] && denied=$((denied+1)); done
[ "$denied" = "${#UNKNOWN_CASES[@]}" ] && ok "unmutated: all ${#UNKNOWN_CASES[@]} unknown-target forms from \$MWT are denied" || no "unmutated unknown targets from \$MWT: denied only $denied"
# AC8 pin: drop the per-target roots -> `cd <run checkout>` from a foreign worktree is allowed
run_guard_json "$MWT" "$(payload_full "cd $RMI && git push" cc-uuid-1 "$MWT")"
expect "own session: cd <run checkout> from a foreign worktree (\$MWT) -> denied" 2
mutant m-rr-drop '/^    0) add_check_root "\$_r" ;;$/d'
run_guard_json "$MWT" "$(payload_full "cd $RMI && git push" cc-uuid-1 "$MWT")" "$MUTF"
[ "$MUTOK" = 1 ] && [ "$RC" = 0 ] && ok "mutation (per-target roots dropped): cd <run checkout> from a foreign worktree is allowed" \
  || no "mutation (per-target roots dropped): inconclusive (changed=$MUTOK rc=$RC)"

# #937 x run roots: a spawn pending in the primary does not hold a foreign worktree's own session
# pushing its own branch (that worktree is its own run root, AC5); from the primary it still denies
R937W="$(new_repo done)"; W937="$TMP/wt-937.$$"
( cd "$R937W" && git worktree add -q -b fix/own "$W937" ) >/dev/null 2>&1
spawn_pending "$R937W" "$PSID"
run_guard_json "$W937" "$(payload_full "git push -u origin fix/own" cc-uuid-1 "$W937")"
expect "#937: spawn pending in the primary, a foreign worktree's session pushes its own branch -> allowed" 0
run_guard_json "$R937W" "$(payload_full "git -C $W937 push -u origin fix/own" cc-uuid-1 "$R937W")"
expect "#937: spawn pending, the same push with the project dir = the primary -> denied" 2 "automate_run_unrun"
mutant m-937-main 's/^    roots="\$top"$/    roots="$top$NL$(lw_repo_main "$d" 2>\/dev\/null)"/'
run_guard_json "$W937" "$(payload_full "git push -u origin fix/own" cc-uuid-1 "$W937")" "$MUTF"
[ "$MUTOK" = 1 ] && [ "$RC" = 2 ] && ok "mutation (#937 roots): adding the target's first listed worktree back denies the foreign worktree's own push" \
  || no "mutation (#937 roots): inconclusive (changed=$MUTOK rc=$RC)"

echo "== #1048: a walk-only sibling's stale 'running' state.md does not gate an unknown target =="
# A primary checkout plus a linked worktree holding its OWN run (unmarked: its own run root) whose
# state.md reads `running`. The publish's target is unknown (`cd "$D"`: a variable), so the sibling is
# reached only by the repo-wide walk. STALE needs (1) no pending spawn, (2) no live run.lock holder and
# (3) E1 (session_end last in its own log) or E2 (every activity source older than the threshold).
unset LOOMWRIGHT_STALE_RUN_SECONDS
cp "$HERE/run-lock.sh" "$TMP/"   # the mutants below run from $TMP and need the lock reader too
SSID="plugsess-dead-0001"; SBR="feature/dead"; SN=0
# stale_sib <primary status> — sets SPRI (the primary), SSIB (the sibling's run root, as git reports it)
stale_sib() {
  local w
  SN=$((SN + 1)); SPRI="$(new_repo "$1")"; w="$TMP/wt-stale-$SN"
  ( cd "$SPRI" && git worktree add -q -b "$SBR" "$w" ) >/dev/null 2>&1
  SSIB="$(git -C "$w" rev-parse --path-format=absolute --show-toplevel 2>/dev/null)"
  mkdir -p "$SSIB/.supervisor/logs"
  printf '# State\n\n## Session\n- session_id: %s\n- branch: %s\n- status: running\n' "$SSID" "$SBR" > "$SSIB/.supervisor/state.md"
  printf '{"event":"session_start","session_id":"%s","cc_session_id":"cc-dead-1"}\n' "$SSID" > "$SSIB/.supervisor/logs/$SSID.jsonl"
}
# sib_ended — the sibling's own log ends in session_end (E1), followed by a drain's rows
sib_ended() {
  printf '{"event":"subtask_complete","session_id":"%s"}\n{"event":"session_end","type":"session_end","session_id":"%s","status":"completed"}\n{"event":"agent_lifecycle","state":"ended","agent_id":"d1"}\n' \
    "$SSID" "$SSID" >> "$SSIB/.supervisor/logs/$SSID.jsonl"
}
# run_guard_err <project dir> <payload> [script] -> RC / OUT (stdout) / ERR (stderr)
run_guard_err() { OUT="$(CLAUDE_PROJECT_DIR="$1" "$REALBASH" "${3:-$GUARD}" 2>"$TMP/stale.err" <<<"$2")"; RC=$?; ERR="$(cat "$TMP/stale.err" 2>/dev/null)"; }
stale_lines() { printf '%s\n' "$ERR" | grep -c 'finalize_publish_guard: stale run at '; }
# control <label> <want rc> — the mutant must be a real, valid change and give <want rc>
control() {
  if [ "$MUTOK" = 1 ] && [ -s "$MUTF" ] && bash -n "$MUTF" 2>/dev/null && [ "$RC" = "$2" ]; then ok "mutation ($1)"
  else no "mutation ($1): inconclusive (changed=$MUTOK rc=$RC want $2)"; fi
}
UNKCMD='cd "$D" && gh pr create -R octo/other --title t --body b'
EXPECT_E1_LINE() { printf 'finalize_publish_guard: stale run at %s (session_end last) not gating' "$SSIB"; }

# L1 — session_end last, no lock: allowed, one stale line, empty stdout; the sibling is not written
stale_sib done; sib_ended; PL1="$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
SNAP1="$(find "$SSIB/.supervisor" -type f -exec cksum {} \; 2>/dev/null | sort)"
run_guard_err "$SPRI" "$PL1"
[ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$ERR" = "$(EXPECT_E1_LINE)" ] \
  && ok "L1: walk-only sibling, session_end last, no lock -> unknown target allowed, one stale line, empty stdout" \
  || no "L1: rc=$RC out=$OUT err=$ERR"
[ "$SNAP1" = "$(find "$SSIB/.supervisor" -type f -exec cksum {} \; 2>/dev/null | sort)" ] \
  && ok "L1: the guard writes nothing at the stale root" || no "L1: the stale root's .supervisor changed"
L1_PRI="$SPRI"; L1_SIB="$SSIB"
mutant m3-no-e1 '/\[ "\$_ev" = session_end \]/d'
run_guard_err "$L1_PRI" "$PL1" "$MUTF"; control "m3: E1 dropped -> L1 denied (fresh evidence, E2 cannot fire)" 2

# L1 through the CHECK_ROOTS loop: the primary's own run is live and holds a marker at HEAD
stale_sib running; sib_ended; settle_children "$SPRI"; write_marker "$SPRI"
run_guard_err "$SPRI" "$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
[ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$ERR" = "$(EXPECT_E1_LINE)" ] \
  && ok "L1 (loop path): live primary with its marker + a stale walk-only sibling -> allowed, one stale line" \
  || no "L1 loop path: rc=$RC out=$OUT err=$ERR"
# ...and the primary's own root is still read at face value: its marker gone -> denied
rm -f "$SPRI/.supervisor/logs/$PSID.finalize-gate"
run_guard_err "$SPRI" "$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
[ "$RC" = 2 ] && grep -qF "plugin session $PSID" <<<"$OUT" \
  && ok "L1 (loop path): the session's own live root is unchanged -> denied without its marker" || no "L1 own root: rc=$RC out=$OUT"
# two walk-only siblings, the stale one listed first and a fresh live one: denied by the fresh one,
# and the stale root's line is printed once although repo_gated and the loop both judge it
stale_sib done; sib_ended
FW="$TMP/wt-z-fresh-$SN"; ( cd "$SPRI" && git worktree add -q -b feature/fresh "$FW" ) >/dev/null 2>&1
FWT_ROOT="$(git -C "$FW" rev-parse --path-format=absolute --show-toplevel 2>/dev/null)"
WTL="$(git -C "$SPRI" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')"
[ "$(printf '%s\n' "$WTL" | grep -nxF "$SSIB" | cut -d: -f1)" -lt "$(printf '%s\n' "$WTL" | grep -nxF "$FWT_ROOT" | cut -d: -f1)" ] 2>/dev/null \
  && ok "fixture: the stale sibling is listed before the fresh one (both judges reach it)" || no "fixture: worktree order is not stale-then-fresh: $WTL"
mkdir -p "$FW/.supervisor/logs"
printf '# State\n\n## Session\n- session_id: plugsess-fresh-1\n- branch: feature/fresh\n- status: running\n' > "$FW/.supervisor/state.md"
printf '{"event":"session_start","session_id":"plugsess-fresh-1","cc_session_id":"cc-fresh"}\n' > "$FW/.supervisor/logs/plugsess-fresh-1.jsonl"
run_guard_err "$SPRI" "$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
[ "$RC" = 2 ] && grep -qF "plugin session plugsess-fresh-1" <<<"$OUT" && [ "$(stale_lines)" = 1 ] \
  && ok "stale + fresh siblings -> denied by the fresh live run; the stale line is printed exactly once" \
  || no "stale + fresh siblings: rc=$RC stale_lines=$(stale_lines) out=$OUT"

# L2 — no session_end, every E2 source older than the threshold, no lock: allowed (E2)
stale_sib done
printf '{"event":"agent_lifecycle","state":"ended","agent_id":"x","ts":"2020-01-01T00:00:00Z"}\n' >> "$SSIB/.supervisor/logs/$SSID.jsonl"
printf 'cc_session_id=cc-dead-1\nsession_id=%s\nstarted_at=2020-01-01T00:00:00Z\n' "$SSID" > "$SSIB/.supervisor/logs/$SSID.owner"
touch -t 202001010000 "$SSIB/.supervisor/state.md" "$SSIB/.supervisor/logs/$SSID.jsonl" "$SSIB/.supervisor/logs/$SSID.owner"
PL2="$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
export LOOMWRIGHT_STALE_RUN_SECONDS=3600
run_guard_err "$SPRI" "$PL2"
[ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$ERR" = "finalize_publish_guard: stale run at $SSIB (inactive over 3600s) not gating" ] \
  && ok "L2: no session_end, every activity source older than LOOMWRIGHT_STALE_RUN_SECONDS, no lock -> allowed (E2)" \
  || no "L2: rc=$RC out=$OUT err=$ERR"
mutant m7-no-e2 '/e2_inactive "\$_log" && {/d'
run_guard_err "$SPRI" "$PL2" "$MUTF"; control "m7: E2 dropped -> L2 denied" 2
L2_PRI="$SPRI"; L2_SIB="$SSIB"
# each E2 source counts: one fresh source keeps the run LIVE
for src in log-ts seed state-mtime log-mtime; do
  stale_sib done
  ts="2020-01-01T00:00:00Z"; sa="2020-01-01T00:00:00Z"
  [ "$src" = log-ts ] && ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  [ "$src" = seed ] && sa="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf '{"event":"agent_lifecycle","agent_id":"x","ts":"%s"}\n' "$ts" >> "$SSIB/.supervisor/logs/$SSID.jsonl"
  printf 'cc_session_id=cc-dead-1\nsession_id=%s\nstarted_at=%s\n' "$SSID" "$sa" > "$SSIB/.supervisor/logs/$SSID.owner"
  touch -t 202001010000 "$SSIB/.supervisor/state.md" "$SSIB/.supervisor/logs/$SSID.jsonl"
  [ "$src" = state-mtime ] && touch "$SSIB/.supervisor/state.md"
  [ "$src" = log-mtime ] && touch "$SSIB/.supervisor/logs/$SSID.jsonl"
  run_guard_err "$SPRI" "$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
  [ "$RC" = 2 ] && [ "$(stale_lines)" = 0 ] && ok "E2: only the $src source fresh -> still LIVE, denied" || no "E2 $src fresh: rc=$RC err=$ERR"
done
# a timestamp that does not parse as strict ISO -> cannot tell -> LIVE
stale_sib done
printf '{"event":"agent_lifecycle","agent_id":"x","ts":"2020-01-01 00:00:00"}\n' >> "$SSIB/.supervisor/logs/$SSID.jsonl"
touch -t 202001010000 "$SSIB/.supervisor/state.md" "$SSIB/.supervisor/logs/$SSID.jsonl"
run_guard_err "$SPRI" "$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
[ "$RC" = 2 ] && ok "E2: an unparseable log ts with every mtime old -> LIVE, denied" || no "E2 unparseable ts: rc=$RC err=$ERR"
printf 'cc_session_id=cc-dead-1\nsession_id=%s\nstarted_at=yesterday\n' "$SSID" > "$SSIB/.supervisor/logs/$SSID.owner"
sed -i.bak '$d' "$SSIB/.supervisor/logs/$SSID.jsonl"; rm -f "$SSIB/.supervisor/logs/$SSID.jsonl.bak"
touch -t 202001010000 "$SSIB/.supervisor/state.md" "$SSIB/.supervisor/logs/$SSID.jsonl" "$SSIB/.supervisor/logs/$SSID.owner"
run_guard_err "$SPRI" "$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
[ "$RC" = 2 ] && ok "E2: a seed started_at that does not parse -> LIVE, denied" || no "E2 unparseable seed: rc=$RC err=$ERR"
unset LOOMWRIGHT_STALE_RUN_SECONDS

# L3 — a LIVE run.lock (held as a long-lived process this suite owns) + session_end last: denied
stale_sib done; sib_ended
sleep 300 >/dev/null 2>&1 &
HOLDER=$!
LOOMWRIGHT_HOLDER_PID="$HOLDER" "$REALBASH" "$HERE/run-lock.sh" acquire --owner supervisor --session-id "$SSID" --root "$SSIB" >/dev/null 2>&1
[ "$("$REALBASH" "$HERE/run-lock.sh" liveness --root "$SSIB" 2>/dev/null)" = alive ] \
  && ok "L3 fixture: the sibling's run.lock reads alive" || no "L3 fixture: run.lock is not alive"
PL3="$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
run_guard_err "$SPRI" "$PL3"
[ "$RC" = 2 ] && grep -qF "plugin session $SSID" <<<"$OUT" && [ "$(stale_lines)" = 0 ] \
  && ok "L3: live run.lock at the sibling, session_end last -> still denied" || no "L3: rc=$RC out=$OUT err=$ERR"
mutant m1-stale-all 's/^root_is_stale() {$/root_is_stale() { return 0/'
run_guard_err "$SPRI" "$PL3" "$MUTF"; control "m1: every walk-only running root stale -> L3 allowed" 0
mutant m2-no-lock '/lock_not_live "\$1" || return 1/d'
run_guard_err "$SPRI" "$PL3" "$MUTF"; control "m2: the lock ignored -> L3 allowed" 0
kill "$HOLDER" 2>/dev/null; wait "$HOLDER" 2>/dev/null; HOLDER=""

# L4 — fresh evidence, no session_end, no lock: cannot tell the run ended -> denied
stale_sib done
run_guard_err "$SPRI" "$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
[ "$RC" = 2 ] && grep -qF "plugin session $SSID" <<<"$OUT" && [ "$(stale_lines)" = 0 ] \
  && ok "L4: fresh evidence, no session_end, no lock -> still denied" || no "L4: rc=$RC out=$OUT err=$ERR"
# L4b — the threshold override cannot widen the stale side: a value below the guard's floor reads as
# the default, so a fresh lock-less sibling (L4's fixture) stays LIVE even at 0
PL4="$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
for v in 0 00 1 59; do
  LOOMWRIGHT_STALE_RUN_SECONDS="$v" run_guard_err "$SPRI" "$PL4"
  [ "$RC" = 2 ] && [ "$(stale_lines)" = 0 ] \
    && ok "L4b: LOOMWRIGHT_STALE_RUN_SECONDS=$v, fresh lock-less sibling -> still denied (below the floor)" \
    || no "L4b ($v): rc=$RC err=$ERR"
done
mutant m11-no-floor '/\[ "\$_s" -ge "\$E2_FLOOR_SECONDS" \] || _s=86400/d'
LOOMWRIGHT_STALE_RUN_SECONDS=0 run_guard_err "$SPRI" "$PL4" "$MUTF"; control "m11: E2 floor dropped -> L4b (0) allowed" 0
# ...and below the floor reads as the default, not as the floor: L2's old sibling reports the default
LOOMWRIGHT_STALE_RUN_SECONDS=0 run_guard_err "$L2_PRI" "$PL2"
[ "$RC" = 0 ] && [ "$ERR" = "finalize_publish_guard: stale run at $L2_SIB (inactive over 86400s) not gating" ] \
  && ok "L4b: LOOMWRIGHT_STALE_RUN_SECONDS=0 on L2's old sibling -> E2 at the default (86400s)" || no "L4b default: rc=$RC err=$ERR"
# a log ts or seed started_at in the FUTURE is the newest evidence and reads fresh (never stale)
for src in log-ts seed; do
  stale_sib done
  ts="2020-01-01T00:00:00Z"; sa="2020-01-01T00:00:00Z"
  [ "$src" = log-ts ] && ts="2099-01-01T00:00:00Z"
  [ "$src" = seed ] && sa="2099-01-01T00:00:00Z"
  printf '{"event":"agent_lifecycle","agent_id":"x","ts":"%s"}\n' "$ts" >> "$SSIB/.supervisor/logs/$SSID.jsonl"
  printf 'cc_session_id=cc-dead-1\nsession_id=%s\nstarted_at=%s\n' "$SSID" "$sa" > "$SSIB/.supervisor/logs/$SSID.owner"
  touch -t 202001010000 "$SSIB/.supervisor/state.md" "$SSIB/.supervisor/logs/$SSID.jsonl" "$SSIB/.supervisor/logs/$SSID.owner"
  run_guard_err "$SPRI" "$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
  [ "$RC" = 2 ] && [ "$(stale_lines)" = 0 ] && ok "E2: a $src in the future, every mtime old -> LIVE, denied" || no "E2 future $src: rc=$RC err=$ERR"
done

# L5 — run-lock.sh unavailable (a guard copy whose \$HERE lacks it, every other helper there) -> denied
NORL="$TMP/no-run-lock"; mkdir -p "$NORL"
_ln=(); for f in "$HERE"/*.sh; do [ "${f##*/}" = run-lock.sh ] || _ln+=("$f"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$NORL/"
run_guard_err "$L1_PRI" "$PL1" "$NORL/guard-finalize-publish.sh"
[ "$RC" = 2 ] && grep -qF "plugin session $SSID" <<<"$OUT" \
  && ok "L5: run-lock.sh unavailable, session_end last -> LIVE, denied" || no "L5: rc=$RC out=$OUT err=$ERR"
mutant m4-canttell 's/^LOCK_CANT_TELL=1$/LOCK_CANT_TELL=0/'
cp "$MUTF" "$NORL/m4.sh"
run_guard_err "$L1_PRI" "$PL1" "$NORL/m4.sh"; control "m4: can't-tell lock read taken as stale -> L5 allowed" 0

# L6 — a KNOWN target in the sibling run's checkout on its branch, from the primary whose own run is
# not live (it reaches repo_gated): still denied, whatever the corroboration
stale_sib done; sib_ended
PL6="$(payload_full "cd $SSIB && git push -u origin $SBR" cc-uuid-1 "$SPRI")"
run_guard_err "$SPRI" "$PL6"
[ "$RC" = 2 ] && grep -qF "plugin session $SSID" <<<"$OUT" && [ "$(stale_lines)" = 0 ] \
  && ok "L6: known target in a stale-looking sibling's checkout on its branch -> still denied" || no "L6: rc=$RC out=$OUT err=$ERR"
mutant m5-known 's/ \&\& ! root_is_known_target "\$_r"//'
run_guard_err "$SPRI" "$PL6" "$MUTF"; control "m5: known-target roots not excluded in repo_gated -> L6 allowed" 0

# L7 — a degraded (pid_source ppid) lock with an empty / dead pid, inside its lease: alive -> denied
stale_sib done; sib_ended
mkdir -p "$SSIB/.supervisor/run.lock"
printf 'pid\t\nowner\tsupervisor\nsession_id\t%s\nts\t%s\npid_source\tppid\n' "$SSID" "$(date +%s)" > "$SSIB/.supervisor/run.lock/meta"
PL7="$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
L7ST="$("$REALBASH" "$HERE/run-lock.sh" status --root "$SSIB" 2>&1)"
[ "$("$REALBASH" "$HERE/run-lock.sh" liveness --root "$SSIB" 2>/dev/null)" = unknown ] && grep -q '^run_lock_degraded: pid_source=ppid ttl_only=' <<<"$L7ST" \
  && ok "L7 fixture: liveness unknown, status carries the degraded line" || no "L7 fixture: $L7ST"
run_guard_err "$SPRI" "$PL7"
[ "$RC" = 2 ] && [ "$(stale_lines)" = 0 ] && ok "L7: degraded young lock (empty pid), session_end last -> still denied" || no "L7: rc=$RC out=$OUT err=$ERR"
mutant m6-lease '/\[ "\$_age" -lt "\$_ttl" \] \&\& return 1/d'
run_guard_err "$SPRI" "$PL7" "$MUTF"; control "m6: degraded-lease exception dropped -> L7 allowed" 0
( exit 0 ) & DEADPID=$!; wait "$DEADPID" 2>/dev/null
printf 'pid\t%s\nowner\tsupervisor\nsession_id\t%s\nts\t%s\npid_source\tppid\n' "$DEADPID" "$SSID" "$(date +%s)" > "$SSIB/.supervisor/run.lock/meta"
run_guard_err "$SPRI" "$PL7"
[ "$RC" = 2 ] && ok "L7: degraded young lock (dead pid) -> still denied" || no "L7 dead pid: rc=$RC err=$ERR"
# control: the same degraded lock PAST its lease is no live holder -> stale, allowed
printf 'pid\t\nowner\tsupervisor\nsession_id\t%s\nts\t%s\npid_source\tppid\n' "$SSID" "$(( $(date +%s) - 86400 ))" > "$SSIB/.supervisor/run.lock/meta"
run_guard_err "$SPRI" "$PL7"
[ "$RC" = 0 ] && [ "$ERR" = "$(EXPECT_E1_LINE)" ] && ok "L7 control: the degraded lock past its lease -> stale, allowed" || no "L7 past lease: rc=$RC err=$ERR"

# L8 — the L1 sibling (stale by E1, no lock) with a payload that says push but is not JSON, from a
# primary whose own run is not live: step (iii) reads siblings at face value -> denied
PL8='{"tool_input":{"command":"git push"'
run_guard_err "$L1_PRI" "$PL8"
[ "$RC" = 2 ] && grep -qF "guard_unavailable: payload unparseable" <<<"$OUT" && [ "$(stale_lines)" = 0 ] \
  && ok "L8: unparseable payload, stale-looking sibling -> still denied guard_unavailable: payload unparseable" || no "L8: rc=$RC out=$OUT err=$ERR"
mutant m8-armed 's/^STALE_ARMED=0$/STALE_ARMED=1/'
run_guard_err "$L1_PRI" "$PL8" "$MUTF"; control "m8: stale rule armed from the start -> L8 allowed through perm_fallback" 0

# L9 — a HELD (non-degraded) run.lock whose meta cannot be read, session_end last: run-lock.sh prints
# `liveness unknown` (as for no lock) and `status` `LOCKED owner= pid= age=-1` with no degraded line ->
# cannot tell -> LIVE, denied. An empty meta exists between take_lock's O_EXCL create and write_meta.
stale_sib done; sib_ended
mkdir -p "$SSIB/.supervisor/run.lock"; : > "$SSIB/.supervisor/run.lock/meta"
PL9="$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
L9ST="$("$REALBASH" "$HERE/run-lock.sh" status --root "$SSIB" 2>&1)"
[ "$("$REALBASH" "$HERE/run-lock.sh" liveness --root "$SSIB" 2>/dev/null)" = unknown ] && grep -q '^LOCKED ' <<<"$L9ST" \
  && ! grep -q '^run_lock_degraded' <<<"$L9ST" \
  && ok "L9 fixture: empty meta -> liveness unknown, status LOCKED, no degraded line" || no "L9 fixture: $L9ST"
run_guard_err "$SPRI" "$PL9"
[ "$RC" = 2 ] && grep -qF "plugin session $SSID" <<<"$OUT" && [ "$(stale_lines)" = 0 ] \
  && ok "L9: held lock with an empty meta, session_end last -> LIVE, denied" || no "L9 empty meta: rc=$RC out=$OUT err=$ERR"
mutant m9-held-meta 's/^    \[ "\$_locked" = 1 \] || return 0$/    return 0/'
run_guard_err "$SPRI" "$PL9" "$MUTF"; control "m9: a held non-degraded lock read as not live -> L9 allowed" 0
# the lock dir with no meta file at all (between mkdir and the create) -> LIVE, denied
rm -f "$SSIB/.supervisor/run.lock/meta"
run_guard_err "$SPRI" "$PL9"
[ "$RC" = 2 ] && [ "$(stale_lines)" = 0 ] && ok "L9: held lock dir with no meta file -> LIVE, denied" || no "L9 no meta: rc=$RC err=$ERR"
# an unreadable (chmod 000) meta naming a live holder -> LIVE, denied (chmod is no barrier to root)
sleep 300 >/dev/null 2>&1 &
HOLDER=$!
printf 'pid\t%s\nowner\tsupervisor\nsession_id\t%s\nts\t%s\npid_source\tholder_env\n' "$HOLDER" "$SSID" "$(date +%s)" > "$SSIB/.supervisor/run.lock/meta"
chmod 000 "$SSIB/.supervisor/run.lock/meta"
if [ "$(id -u)" != 0 ] && ! [ -r "$SSIB/.supervisor/run.lock/meta" ]; then
  run_guard_err "$SPRI" "$PL9"
  [ "$RC" = 2 ] && [ "$(stale_lines)" = 0 ] && ok "L9: held lock with an unreadable (chmod 000) meta -> LIVE, denied" || no "L9 chmod 000: rc=$RC err=$ERR"
else
  ok "L9: chmod 000 leg skipped (running as root: the meta stays readable)"
fi
chmod 600 "$SSIB/.supervisor/run.lock/meta"
run_guard_err "$SPRI" "$PL9"
[ "$RC" = 2 ] && [ "$(stale_lines)" = 0 ] && ok "L9 control: the same meta readable -> liveness alive, denied" || no "L9 readable live: rc=$RC err=$ERR"
kill "$HOLDER" 2>/dev/null; wait "$HOLDER" 2>/dev/null; HOLDER=""
# control: a readable meta naming a DEAD holder is a definite no-live-holder -> stale, allowed
( exit 0 ) & DEADPID=$!; wait "$DEADPID" 2>/dev/null
printf 'pid\t%s\nowner\tsupervisor\nsession_id\t%s\nts\t%s\npid_source\tholder_env\n' "$DEADPID" "$SSID" "$(date +%s)" > "$SSIB/.supervisor/run.lock/meta"
[ "$("$REALBASH" "$HERE/run-lock.sh" liveness --root "$SSIB" 2>/dev/null)" = dead ] \
  && ok "L9 control fixture: a readable meta naming a dead pid -> liveness dead" || no "L9 control fixture: not dead"
run_guard_err "$SPRI" "$PL9"
[ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$ERR" = "$(EXPECT_E1_LINE)" ] \
  && ok "L9 control: a held lock naming a dead holder -> stale, allowed" || no "L9 dead holder: rc=$RC out=$OUT err=$ERR"

# L10 — E1's jq exits non-zero (a PATH jq wrapper that prints session_end, then fails): the partial
# output is not an end signal -> LIVE (E2 cannot fire on fresh evidence), denied
stale_sib done; sib_ended
FJQ="$TMP/failjq"; mkdir -p "$FJQ"; RJQ="$(command -v jq)"
printf '#!/bin/sh\ncase "$*" in *subtask_complete*) echo session_end; exit 5 ;; esac\nexec "%s" "$@"\n' "$RJQ" > "$FJQ/jq"; chmod +x "$FJQ/jq"
PL10="$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
OUT="$(PATH="$FJQ:$PATH" CLAUDE_PROJECT_DIR="$SPRI" "$REALBASH" "$GUARD" 2>"$TMP/stale.err" <<<"$PL10")"; RC=$?; ERR="$(cat "$TMP/stale.err" 2>/dev/null)"
[ "$RC" = 2 ] && [ "$(stale_lines)" = 0 ] && ok "L10: E1's jq fails after printing session_end -> LIVE, denied" || no "L10: rc=$RC err=$ERR"
mutant m10-e1-status 's/^      || return 1$/      || true/'
OUT="$(PATH="$FJQ:$PATH" CLAUDE_PROJECT_DIR="$SPRI" "$REALBASH" "$MUTF" 2>"$TMP/stale.err" <<<"$PL10")"; RC=$?
control "m10: E1's jq exit status ignored -> L10 allowed" 0

# L11 — host mode (LOOMWRIGHT_HOST_MODE=1) where the gate state dir cannot be read: stale_signal's
# host-mode short-circuit keeps the walk-only root LIVE. The fixture is L2's (every E2 source old, no
# session_end, no lock), which reads STALE outside host mode. TMPDIR points at a private empty base,
# so the D1 resolve lands in it whatever already sits under /tmp.
#   (a) no gate dir yet (GATE_ABSENT): the repo seed says `running`, and there is no log to judge.
#   (b) an unsafe (group/world-writable) D1 root (GATE_UNRESOLVED): denied guard_unavailable before
#       stale_signal is reached — pinned here so the can't-tell leg covers both host-mode states.
# Positive control: host mode with a RESOLVED gate dir (LOOMWRIGHT_HOST_STATE_DIR) holding the same
# old log reaches the stale verdict, so (a) cannot pass because host mode never reaches it at all.
stale_sib done
printf '{"event":"agent_lifecycle","state":"ended","agent_id":"x","ts":"2020-01-01T00:00:00Z"}\n' >> "$SSIB/.supervisor/logs/$SSID.jsonl"
printf 'cc_session_id=cc-dead-1\nsession_id=%s\nstarted_at=2020-01-01T00:00:00Z\n' "$SSID" > "$SSIB/.supervisor/logs/$SSID.owner"
touch -t 202001010000 "$SSIB/.supervisor/state.md" "$SSIB/.supervisor/logs/$SSID.jsonl" "$SSIB/.supervisor/logs/$SSID.owner"
PL11="$(payload_full "$UNKCMD" cc-uuid-1 "$SPRI")"
export LOOMWRIGHT_STALE_RUN_SECONDS=3600
L11_E2="finalize_publish_guard: stale run at $SSIB (inactive over 3600s) not gating"
run_guard_err "$SPRI" "$PL11"
[ "$RC" = 0 ] && [ "$ERR" = "$L11_E2" ] && ok "L11 fixture: host mode off -> the sibling reads STALE (E2), allowed" \
  || no "L11 fixture (host off): rc=$RC err=$ERR"
H11T="$TMP/l11-tmpdir"; mkdir -p "$H11T"
# run_host <tmpdir> [script] [state dir] — run_guard_err under host mode with TMPDIR (and an optional
# LOOMWRIGHT_HOST_STATE_DIR) set for the guard only
run_host() {
  OUT="$(LOOMWRIGHT_HOST_MODE=1 TMPDIR="$1" LOOMWRIGHT_HOST_STATE_DIR="${3:-}" CLAUDE_PROJECT_DIR="$SPRI" \
    "$REALBASH" "${2:-$GUARD}" 2>"$TMP/stale.err" <<<"$PL11")"; RC=$?; ERR="$(cat "$TMP/stale.err" 2>/dev/null)"
}
# (a) GATE_ABSENT: no loomwright-host-<uid> under the private TMPDIR
run_host "$H11T"
[ ! -e "$H11T/loomwright-host-$(id -u)" ] && [ "$RC" = 2 ] && grep -qF "plugin session $SSID" <<<"$OUT" && [ "$(stale_lines)" = 0 ] \
  && ok "L11a: host mode, no gate dir yet (GATE_ABSENT) -> the old sibling stays LIVE, denied, no stale line" \
  || no "L11a: rc=$RC out=$OUT err=$ERR"
# (b) GATE_UNRESOLVED: the D1 root exists but is world-writable (fails _lw_private_dir)
H11U="$TMP/l11-tmpdir-unsafe"; mkdir -p "$H11U/loomwright-host-$(id -u)"; chmod 777 "$H11U/loomwright-host-$(id -u)"
run_host "$H11U"
[ "$RC" = 2 ] && grep -qF "guard_unavailable" <<<"$OUT" && [ "$(stale_lines)" = 0 ] \
  && ok "L11b: host mode, unsafe gate root (GATE_UNRESOLVED) -> denied guard_unavailable, no stale line" \
  || no "L11b: rc=$RC out=$OUT err=$ERR"
# positive control: a resolved host state dir holding the same old log and seed -> STALE (E2), allowed
H11S="$TMP/l11-state"; mkdir -p "$H11S/logs"
cp -p "$SSIB/.supervisor/logs/$SSID.jsonl" "$SSIB/.supervisor/logs/$SSID.owner" "$H11S/logs/"
run_host "$H11T" "$GUARD" "$H11S"
[ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$ERR" = "$L11_E2" ] \
  && ok "L11 control: host mode with a resolved gate dir -> the same sibling reads STALE (E2), allowed" \
  || no "L11 control: rc=$RC out=$OUT err=$ERR"
# m12: the host-mode short-circuit AND the empty-LOG_DIR check below it (which also sees GATE_ABSENT's
# empty LOG_DIR, so deleting the short-circuit alone is an equivalent mutant) -> L11a wrongly STALE
SC_LINE='    [ "$HOST_HELPER_OK" = 1 ] && [ "$GATE_UNRESOLVED" != 1 ] && [ "$GATE_ABSENT" != 1 ] || return 1'
LD_TXT='[ -n "$LOG_DIR" ] && [ -n "$SESSION_ID" ]'
grep -qxF "$SC_LINE" "$GUARD" && grep -qF "$LD_TXT" "$GUARD" \
  && ok "m12/m13 fixture: the short-circuit line and the LOG_DIR check are present verbatim" \
  || no "m12/m13 fixture: the guard text moved (the mutants below would be inconclusive)"
# the mutants run from $TMP, so host-mode.sh must sit beside them (else HOST_HELPER_OK=0 and every
# host-mode run denies guard_unavailable before stale_signal — a vacuous pass for m13)
cp "$HERE/host-mode.sh" "$TMP/"
mutant m12-host-canttell 's/^    \[ "\$HOST_HELPER_OK" = 1 \] .* || return 1$/    :/; s/\[ -n "\$LOG_DIR" \] && \[ -n "\$SESSION_ID" \]/[ -n "$SESSION_ID" ]/'
run_host "$H11T" "$MUTF"; control "m12: host-mode can't-tell short-circuit + LOG_DIR check dropped -> L11a allowed" 0
# m13: only the LOG_DIR check dropped -> the host-mode short-circuit alone still holds L11a LIVE
mutant m13-host-holds 's/\[ -n "\$LOG_DIR" \] && \[ -n "\$SESSION_ID" \]/[ -n "$SESSION_ID" ]/'
run_host "$H11T" "$MUTF"; control "m13: LOG_DIR check dropped, short-circuit kept -> L11a still denied" 2
grep -qF "plugin session $SSID" <<<"$OUT" && ! grep -qF "guard_unavailable" <<<"$OUT" \
  && ok "m13: the deny is the run's missing marker (the mutant reached stale_signal), not guard_unavailable" \
  || no "m13: denied for the wrong reason: out=$OUT"
unset LOOMWRIGHT_STALE_RUN_SECONDS

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
