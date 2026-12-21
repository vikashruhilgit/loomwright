#!/usr/bin/env bash
# guard-path-containment.sh — PreToolUse[Write|Edit|MultiEdit|NotebookEdit] fail-CLOSED deny gate:
# in an ARMED session, every path a write tool names is resolved to its physical location and denied
# unless it lies in an allowed write root. Its hooks.json leaf carries `"onFailure": "block"` and NO
# `|| true` (CLAUDE.md §"Plugin Hooks"): a crash blocks, and the allow path exits exactly 0 with
# empty stdout.
#
# WHY: an unattended worker's only containment used to be its prompt's "work ONLY in the worktree"
# line. The test-integrity guard judges basenames only, so `/etc/x`, `~/.ssh/x`, `~/.claude/CLAUDE.md`,
# another repository, or a write through `inside-link -> /elsewhere` was allowed.
#
# Arming check: a COPY of guard-test-integrity.sh's (the guard-dir UNION — the project dir's gate dir
# plus run-root.sh's lw_guard_alt_dir for the payload `.cwd` checkout, the alt dir dropped under host
# mode — and host-mode.sh's presence gate, rc 2 = inert). The two must stay in step; the deny
# plumbing below is this guard's own (each guard words its denials differently).
#
# ALLOWED WRITE ROOTS (each resolved with `cd -P` on every call, nothing cached):
#   W1  every worktree `git -C <anchor> worktree list --porcelain` names (main checkout included);
#       <anchor> = payload `cwd`, else CLAUDE_PROJECT_DIR. An entry that does not resolve (prunable)
#       is skipped, never "allow all".
#   W2  physical $TMPDIR (when absolute and existing) and physical /tmp.
#   W3  dirname(transcript_path)/memory/
#   W4  <C>/plans/, <C> = the grandparent of dirname(transcript_path), only when that dir's parent
#       is named `projects` (`~/.claude/projects/<key>/<sid>.jsonl` => `~/.claude/plans/`).
#   CARVE-OUT (denied even inside W2): <temp root>/loomwright-host-<uid>/ — host-mode.sh's per-user
#   gate root, written only by scripts.
# W3, W4 and the carve-out may not exist yet: an existing root is matched with cpl_inside (device +
# inode ancestors); a missing one by the physical path of its nearest existing parent plus its own
# missing names, as a path prefix of the candidate's cpl_phys output (cpl_phys resolves a missing
# tail through the same nearest existing ancestor, so the two spellings agree).
#
# EVALUATION ORDER (cheap-first; no jq, no git on the inert path):
#   1  guard dirs (project dir's + alt dir) hold no `*.json` marker, or the gate dir is absent
#      (rc 2) -> allow
#   2  host mode on and the gate dir unresolvable           -> deny path_guard_unavailable
#   3  jq missing / payload unparseable / tool_input absent / session_id absent -> deny
#      path_guard_unavailable
#   4  no marker for THIS payload's session_id               -> allow
#   5  tool_name not one of the four write tools             -> allow
#   6  no path (file_path; notebook_path for NotebookEdit)   -> deny path_guard_unavailable
#   7  contained-path-lib.sh not loadable                    -> deny path_guard_unavailable
#   8  `~/` expands with $HOME, a relative path joins the anchor (no anchor -> deny
#      path_guard_unavailable); cpl_phys fails               -> deny path_unresolvable
#   9  `git worktree list` fails                             -> deny path_guard_unavailable
#   10 inside the carve-out -> deny path_outside_worktree; inside W1-W4 -> allow; else deny
#      path_outside_worktree
#
# DENY REASONS (the only list that names them, with docs/HOOKS.md's row):
#   path_outside_worktree   the physical path is in no allowed root, or is in the carve-out
#   path_unresolvable       cpl_phys failed (dangling link, over-long chain, `.`/`..` in a missing tail)
#   path_guard_unavailable  the guard cannot judge: `<why>` follows the reason
#
# DENY MECHANICS: exit 2 AND `hookSpecificOutput.permissionDecision: "deny"` JSON, plus ONE stderr
# line `path_containment_guard: denied write — <reason> — <the path as given> — <variant>`, the
# variant keyed on `agent_type` presence (a subagent's payload carries it, the main thread's does
# not — progress-event-fixtures/guard-probe-2026-09-23/README.md, P2). No opt-out and no extra-roots
# knob: LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS does not disable this guard, and no variable moves a
# root. Deny text never names an env variable, the marker path or the arming script.
#
# bash 3.2 COMPATIBLE ON PURPOSE (macOS /bin/bash): no namerefs, no mapfile, no associative arrays;
# BSD + GNU userland (no `readlink -f`, no `realpath`).
set -u

PC_PROJ="${CLAUDE_PROJECT_DIR:-$PWD}"

# ---------------------------------------------------------------------------
# deny/allow plumbing
# ---------------------------------------------------------------------------
PC_AGENT_TYPE=""
PC_SHOWN_PATH="(path not read)"

pc_json_escape() {
  # Used only when jq is missing; our own messages carry no control characters (the shown path
  # has them replaced below), so escaping backslashes and double quotes is enough.
  local out="$1"
  out="${out//\\/\\\\}"
  out="${out//\"/\\\"}"
  printf '%s' "$out"
}

pc_deny() {
  local reason="$1" msg escaped variant
  if [ -n "$PC_AGENT_TYPE" ]; then
    variant="this session is a Loomwright run; record the need in outputs_gap / escalate NEEDS_HUMAN instead"
  else
    variant="a Loomwright run is armed in this session; writes outside this repository's checkouts and temp dirs stay blocked until the session ends"
  fi
  msg="path_containment_guard: denied write — ${reason} — ${PC_SHOWN_PATH} — ${variant}"
  printf '%s\n' "$msg" >&2
  if command -v jq >/dev/null 2>&1; then
    escaped="$(printf '%s' "$msg" | jq -Rs . 2>/dev/null)"
    [ -n "$escaped" ] || escaped="\"$(pc_json_escape "$msg")\""
  else
    escaped="\"$(pc_json_escape "$msg")\""
  fi
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":%s}}\n' "$escaped"
  exit 2
}

pc_allow() {
  exit 0
}

# ---------------------------------------------------------------------------
# 1-2: is this session armed? (the arming check copied from guard-test-integrity.sh — see header)
# ---------------------------------------------------------------------------
PC_HERE="${BASH_SOURCE[0]%/*}"
[ "$PC_HERE" = "${BASH_SOURCE[0]}" ] && PC_HERE="."
# The payload is read ONCE, here; stdin is never read again.
PAYLOAD="$(cat 2>/dev/null || true)"
PC_ALT_DIR=""
# shellcheck source=run-root.sh
if . "$PC_HERE/run-root.sh" 2>/dev/null; then
  PC_ALT_DIR="$(lw_guard_alt_dir "$PAYLOAD" "$PC_PROJ")" || PC_ALT_DIR=""
fi
PC_GUARD_DIR="$PC_PROJ/.supervisor/guard"
PC_HOST_ON=0
PC_UNRESOLVED=0
# shellcheck source=host-mode.sh
if . "$PC_HERE/host-mode.sh" 2>/dev/null; then
  PC_RC=0
  PC_GATE="$(lw_gate_state_dir_existing "$PC_PROJ")" || PC_RC=$?
  if [ "$PC_RC" = 0 ]; then
    PC_GUARD_DIR="$PC_GATE/guard"
  elif [ "$PC_RC" = 2 ]; then
    PC_GUARD_DIR=""
  else
    PC_UNRESOLVED=1
  fi
  lw_host_mode && PC_HOST_ON=1
elif [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then
  PC_HOST_ON=1
  PC_UNRESOLVED=1
fi
# Host mode keeps ONE gate dir per repository, so there is no second checkout's dir.
[ "$PC_HOST_ON" = 1 ] && PC_ALT_DIR=""

PC_MARKERS=0
if [ "$PC_UNRESOLVED" = 1 ]; then
  PC_MARKERS=1
else
  for _gd in "$PC_GUARD_DIR" "$PC_ALT_DIR"; do
    [ -n "$_gd" ] && [ -d "$_gd" ] || continue
    for _f in "$_gd"/*.json; do
      [ -e "$_f" ] || continue
      PC_MARKERS=$((PC_MARKERS + 1))
    done
  done
fi
[ "$PC_MARKERS" -eq 0 ] && pc_allow

[ "$PC_UNRESOLVED" = 1 ] && pc_deny "path_guard_unavailable: gate state dir unresolvable"

# ---------------------------------------------------------------------------
# 3-5: payload, session, tool
# ---------------------------------------------------------------------------
command -v jq >/dev/null 2>&1 || pc_deny "path_guard_unavailable: jq missing"
printf '%s' "$PAYLOAD" | jq -e . >/dev/null 2>&1 || pc_deny "path_guard_unavailable: payload unparseable"
PC_AGENT_TYPE="$(printf '%s' "$PAYLOAD" | jq -r '.agent_type // empty' 2>/dev/null || true)"
[ "$(printf '%s' "$PAYLOAD" | jq -r 'has("tool_input")' 2>/dev/null || true)" = true ] \
  || pc_deny "path_guard_unavailable: tool_input absent"
PC_SID="$(printf '%s' "$PAYLOAD" | jq -r '.session_id // empty' 2>/dev/null || true)"
[ -n "$PC_SID" ] || pc_deny "path_guard_unavailable: session_id absent"

# A session id that cannot name a file is no marker of ours (guard-backstop.sh's bs_valid_sid rule).
case "$PC_SID" in */*|.|..) pc_allow ;; esac
PC_ARMED=0
for _gd in "$PC_GUARD_DIR" "$PC_ALT_DIR"; do
  [ -n "$_gd" ] && [ -e "$_gd/$PC_SID.json" ] && PC_ARMED=1
done
[ "$PC_ARMED" = 1 ] || pc_allow

PC_TOOL="$(printf '%s' "$PAYLOAD" | jq -r '.tool_name // empty' 2>/dev/null || true)"
case "$PC_TOOL" in
  Write|Edit|MultiEdit) PC_KEY=file_path ;;
  NotebookEdit) PC_KEY=notebook_path ;;
  *) pc_allow ;;
esac

# ---------------------------------------------------------------------------
# 6-8: the path, resolved physically
# ---------------------------------------------------------------------------
# A string value only; `-j` plus a sentinel keeps a trailing newline in the path intact.
PC_RAW="$(printf '%s' "$PAYLOAD" | jq -j --arg k "$PC_KEY" '(.tool_input[$k] | if type == "string" then . else "" end) + "|"' 2>/dev/null || true)"
PC_RAW="${PC_RAW%|}"
[ -n "$PC_RAW" ] || pc_deny "path_guard_unavailable: no path in tool_input"
PC_SHOWN_PATH="$PC_RAW"
PC_SHOWN_PATH="${PC_SHOWN_PATH//$'\n'/ }"
PC_SHOWN_PATH="${PC_SHOWN_PATH//$'\r'/ }"
PC_SHOWN_PATH="${PC_SHOWN_PATH//$'\t'/ }"

# shellcheck source=contained-path-lib.sh
. "$PC_HERE/contained-path-lib.sh" 2>/dev/null && declare -F cpl_phys >/dev/null && declare -F cpl_inside >/dev/null \
  || pc_deny "path_guard_unavailable: resolver missing"

PC_CWD="$(printf '%s' "$PAYLOAD" | jq -r '.cwd | if type == "string" then . else "" end' 2>/dev/null || true)"
case "$PC_CWD" in /*) PC_ANCHOR="$PC_CWD" ;; *) PC_ANCHOR="" ;; esac
if [ -z "$PC_ANCHOR" ]; then
  case "${CLAUDE_PROJECT_DIR:-}" in /*) PC_ANCHOR="$CLAUDE_PROJECT_DIR" ;; esac
fi

PC_PATH="$PC_RAW"
# shellcheck disable=SC2088  # a literal `~` from the payload is matched on purpose
case "$PC_PATH" in
  "~"|"~/"*)
    case "${HOME:-}" in /*) ;; *) pc_deny "path_guard_unavailable: no home dir" ;; esac
    PC_PATH="${HOME%/}${PC_PATH#\~}"
    ;;
esac
case "$PC_PATH" in
  /*) ;;
  *)
    [ -n "$PC_ANCHOR" ] || pc_deny "path_guard_unavailable: no cwd"
    PC_PATH="${PC_ANCHOR%/}/$PC_PATH"
    ;;
esac
PC_PHYS="$(cpl_phys "$PC_PATH")" || pc_deny "path_unresolvable"
[ -n "$PC_PHYS" ] || pc_deny "path_unresolvable"

# ---------------------------------------------------------------------------
# 9-10: the roots
# ---------------------------------------------------------------------------
# pc_dir_phys <dir> — the physical path of an existing directory, else nothing (rc 1).
pc_dir_phys() {
  [ -n "$1" ] && [ -d "$1" ] || return 1
  (CDPATH='' cd -P -- "$1" 2>/dev/null && pwd -P)
}

# pc_missing_prefix <root> — for a root that does not exist: the physical path of its nearest
# existing parent plus the root's own missing names. rc 1 when no parent resolves.
pc_missing_prefix() {
  local cur="${1%/}" tail="" comp parent p
  while [ -n "$cur" ] && [ ! -d "$cur" ]; do
    # a non-directory entry (a file, a dangling link) on the way: the root cannot be written into
    { [ -L "$cur" ] || [ -e "$cur" ]; } && return 1
    comp="${cur##*/}"
    case "$comp" in ""|.|..) return 1 ;; esac
    tail="/$comp$tail"
    parent="${cur%/*}"
    [ "$parent" != "$cur" ] || return 1
    cur="$parent"
  done
  [ -n "$cur" ] || cur="/"
  p="$(pc_dir_phys "$cur")" || return 1
  [ "$p" = "/" ] && p=""
  printf '%s%s' "$p" "$tail"
}

# pc_in_root <physical candidate> <root> [nocase] — the candidate is inside <root>: cpl_inside when
# the root exists, else the missing-root prefix match (case-insensitive with `nocase`, which only
# the carve-out — a deny — uses: on a case-insensitive volume a case-variant spelling names it too).
pc_in_root() {
  local cand="$1" root="$2" pre rc=1
  [ -n "$root" ] || return 1
  if [ -d "$root" ]; then
    cpl_inside "$cand" "$root"
    return
  fi
  pre="$(pc_missing_prefix "$root")" || return 1
  [ -n "$pre" ] || return 1
  if [ "${3:-}" = nocase ]; then
    shopt -s nocasematch
    case "$cand" in "$pre"|"$pre"/*) rc=0 ;; esac
    shopt -u nocasematch
  else
    case "$cand" in "$pre"/*) rc=0 ;; esac
  fi
  return "$rc"
}

# W2 temp roots (physical) — the carve-out sits inside them.
PC_TMP_ROOTS=""
case "${TMPDIR:-}" in
  /*) _p="$(pc_dir_phys "$TMPDIR")" && PC_TMP_ROOTS="$_p" ;;
esac
_p="$(pc_dir_phys /tmp)" && PC_TMP_ROOTS="$PC_TMP_ROOTS
$_p"

PC_UID="$(id -u 2>/dev/null || true)"
case "$PC_UID" in ''|*[!0-9]*) PC_UID=unknown ;; esac

# W1: every worktree of the session's repository.
PC_WT_WHY="path_guard_unavailable: worktree roots unreadable (the list of this repository's checkouts could not be read)"
[ -n "$PC_ANCHOR" ] || pc_deny "$PC_WT_WHY"
PC_WT_LIST="$(git -C "$PC_ANCHOR" worktree list --porcelain 2>/dev/null)" || pc_deny "$PC_WT_WHY"
PC_W1=""
PC_WT_KEY='worktree '
while IFS= read -r _line; do
  case "$_line" in "$PC_WT_KEY"*) ;; *) continue ;; esac
  _p="$(pc_dir_phys "${_line#"$PC_WT_KEY"}")" || continue
  [ -n "$_p" ] && PC_W1="$PC_W1
$_p"
done <<EOF
$PC_WT_LIST
EOF

# 10a: the carve-out, before any root can allow.
while IFS= read -r _t; do
  [ -n "$_t" ] || continue
  pc_in_root "$PC_PHYS" "$_t/loomwright-host-$PC_UID" nocase && pc_deny "path_outside_worktree"
done <<EOF
$PC_TMP_ROOTS
EOF

# 10b: W1 and W2.
while IFS= read -r _r; do
  [ -n "$_r" ] || continue
  cpl_inside "$PC_PHYS" "$_r" && pc_allow
done <<EOF
$PC_W1
$PC_TMP_ROOTS
EOF

# 10c: W3 and W4, from the payload's transcript path.
PC_TP="$(printf '%s' "$PAYLOAD" | jq -r '.transcript_path | if type == "string" then . else "" end' 2>/dev/null || true)"
case "$PC_TP" in
  /*/*)
    PC_TDIR="${PC_TP%/*}"
    pc_in_root "$PC_PHYS" "$PC_TDIR/memory" && pc_allow
    PC_TPARENT="${PC_TDIR%/*}"
    if [ "${PC_TPARENT##*/}" = projects ] && [ -n "${PC_TPARENT%/*}" ]; then
      pc_in_root "$PC_PHYS" "${PC_TPARENT%/*}/plans" && pc_allow
    fi
    ;;
esac

pc_deny "path_outside_worktree"
