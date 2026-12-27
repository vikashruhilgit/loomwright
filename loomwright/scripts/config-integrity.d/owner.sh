# config-integrity.d/owner.sh — `config-integrity.sh approve` for a host app: who may call it, the lock both approve
# paths hold, and the one JSON answer. Sourced by config-integrity.sh (listed by name there, never globbed); needs
# review.sh (`ci_review_id`). Defines functions only and runs nothing at source time. The answer's keys:
# docs/result-schemas/config-integrity.md §"Approving from Studio" (CONFIG_INTEGRITY_APPROVE v1).
#
# THE RULES THIS FILE KEEPS
#   - The owner check and the `--expect` match are two tests, and neither stands in for the other. A matching
#     `review_id` proves only that `review` ran; anybody can run it.
#   - The owner check proves the CALLER, not a press: this process is a direct child of the Studio kernel that
#     launchd itself runs, and nothing above it is a Claude session. That the owner pressed is the host's to keep
#     (`owner_tap_only`, docs/CAPABILITIES_CONTRACT.md §"Cockpit").
#   - Direct child, not descendant: a git hook or a build step the kernel started may run a repo's own code. And a
#     session that detaches a process from itself (its parent becomes pid 1) is no child of the kernel either.
#   - Anything that cannot be read refuses. There is no environment seam: the tests edit the two paths below in a copy.
#
# Honest limit: a hostile program running as the owner can still get past this (drive the kernel's own process, replace
#   the launchd job, or simply write the approved file). It stops a run, a lane or a session approving its own changes.
#
# Bash 3.2 / BSD-safe: no namerefs, mapfile, associative arrays or GNU-only flags.

CI_OWNER_PS=/bin/ps                  # absolute, so no PATH entry answers for them
CI_OWNER_LAUNCHCTL=/bin/launchctl
CI_STUDIO_LABEL=com.loomwright.studio.kernel   # the Studio service's launchd label (its kernel/src/service/launchd.ts)
CI_LOCK_WAIT_S=60

# ci_owner_studio — 0 only when the running Studio service called this process directly and no process above it is a
# Claude session. Sets CI_OT_WHY (words) and CI_OT_TOKEN on refusal.
CI_OT_TOKEN=""
ci_owner_studio() {
  local snap p parent up name args kernel depth=0
  if [ -n "${!CI_SESSION_ENV:-}" ]; then
    CI_OT_TOKEN=in_session; CI_OT_WHY="$CI_SESSION_ENV is set (a Claude Code session)"; return 1
  fi
  CI_OT_TOKEN=caller_unreadable; CI_OT_WHY="the processes above this one cannot be read"
  snap="$("$CI_OWNER_PS" -A -o pid= -o ppid= -o comm= 2>/dev/null)" && [ -n "$snap" ] || return 1
  parent="$(_ci_owner_row "$$" "$snap")" && parent="${parent%% *}" || return 1
  p="$parent"
  while :; do
    depth=$((depth + 1)); [ "$depth" -le 64 ] || return 1
    up="$(_ci_owner_row "$p" "$snap")" || return 1
    name="${up#* }"; up="${up%% *}"
    [ "$p" = 1 ] && break
    args="$("$CI_OWNER_PS" -ww -o args= -p "$p" 2>/dev/null)" && [ -n "$args" ] || return 1
    if _ci_owner_is_claude "$name" "$args"; then
      CI_OT_TOKEN=claude_ancestor; CI_OT_WHY="a Claude session started this call"; return 1
    fi
    [ "$up" != 0 ] || break
    p="$up"
  done
  kernel="$("$CI_OWNER_LAUNCHCTL" list "$CI_STUDIO_LABEL" 2>/dev/null | sed -n 's/^[[:space:]]*"PID" = \([0-9][0-9]*\);$/\1/p')"
  case "$kernel" in ''|*[!0-9]*) CI_OT_WHY="no running Studio service was found"; return 1 ;; esac
  if [ "$parent" != "$kernel" ]; then
    CI_OT_TOKEN=not_studio; CI_OT_WHY="the Studio service did not make this call itself"; return 1
  fi
  CI_OT_TOKEN=""; CI_OT_WHY=""
}

# _ci_owner_row <pid> <snapshot> — `<ppid> <command>` of exactly one process row, else nothing + 1.
_ci_owner_row() {
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  awk -v p="$1" '$1 == p && $2 ~ /^[0-9]+$/ { n++; u = $2; sub(/^[ ]*[0-9]+[ ]+[0-9]+[ ]*/, ""); c = $0 }
    END { if (n != 1) exit 1; print u " " c }' <<<"$2"
}

# _ci_owner_is_claude <command> <arguments> — the CLI by its program name (its own binary, or a script node runs),
# the desktop app it runs in, or the SDK's bundled copy.
_ci_owner_is_claude() {
  local c a
  c="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"; a="$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')"
  case "${c##*/}" in claude|claude.exe|claude-code) return 0 ;; esac
  case "$c" in */claude.app/*) return 0 ;; esac
  case "$a " in claude\ *|*/claude\ *|*/claude-code/*|*/claude-agent-sdk*) return 0 ;; esac
  return 1
}

# ci_approve_lock — holds the one writer lock of the approved file until this process ends: a kernel `flock(2)` on
# fd 9, so a killed approve leaves none behind. An approve reads the file, adds its part and replaces it; without
# the lock, two at once would each keep only their own part. 0 held · 1 another approve kept it past
# CI_LOCK_WAIT_S · 2 it could not be taken. Both refuse.
ci_approve_lock() {
  local dir="$HOME/$CI_USER_REL" rc=0
  command -v perl >/dev/null 2>&1 || return 2
  ( umask 077; mkdir -p "$dir" && : >> "$dir/.approved-config.lock" ) 2>/dev/null || return 2
  exec 9>>"$dir/.approved-config.lock" || return 2
  perl -e 'use Fcntl ":flock"; open(my $f, ">>&=", 9) or exit 2; my $end = time + $ARGV[0];
    until (flock($f, LOCK_EX | LOCK_NB)) { exit 2 unless $!{EWOULDBLOCK}; exit 1 if time >= $end; select(undef, undef, undef, 0.1) }
    exit 0' "$CI_LOCK_WAIT_S" 2>/dev/null || rc=$?
  case "$rc" in 0|1) return "$rc" ;; *) return 2 ;; esac
}

# ci_expect_ok <review_id> <root> <repo key> — 0 when the fingerprint of the state collected in THIS process (the
# one approve is about to write) is the one the owner was shown.
ci_expect_ok() {
  local now
  now="$(ci_review_id "$2" "$3")" && [ -n "$now" ] && [ "$now" = "$1" ]
}

# ci_instr_drop_unreviewed — takes this project's auto memory out of the collected rows: `review` neither lists nor
# fingerprints it, so an approval by `review_id` leaves its recorded part as it was.
ci_instr_drop_unreviewed() {
  local T="$CI_INSTR_T"
  awk -F'\t' '$1 == "R" && $7 == "r" { gone[$2]; next } ($1 == "H" || $1 == "V") && ($2 in gone) { next } { print }' \
    "$T/rows" > "$T/rows.reviewed" && mv -f "$T/rows.reviewed" "$T/rows" || return 1
  CI_INSTR_MEM=""   # _ci_instr_baseline then carries every recorded auto-memory entry over
}

# ci_approve_answer <exit status> <review_id> — the ONE JSON line a host reads, from what ci_approve left in CI_AP_*.
ci_approve_answer() {
  local st=refused
  if [ "$1" = 0 ]; then st=approved; [ "$CI_AP_WROTE" = 1 ] || st=unchanged; fi
  if ! command -v jq >/dev/null 2>&1; then
    printf '{"schema_version":1,"status":"refused","why":"tool_unavailable","review_id":"%s","repo_key":null,"approved_at":null,"counts":null,"cannot_approve":[]}\n' "$2"
    return 0
  fi
  printf '%s\n' "$CI_AP_PLAN" | jq -R -s -c --arg st "$st" --arg why "$CI_AP_WHY" --arg id "$2" --arg key "$CI_AP_KEY" --arg at "$CI_AP_AT" '
    [split("\n")[] | select(. != "" and (test("^[a-z]+ cli:version ") | not)) | split(" ")] as $p
    | def n($v): [$p[] | select(.[0] == $v)] | length;
    {schema_version: 1, status: $st, why: (if $st == "refused" then $why else null end), review_id: $id,
     repo_key: (if $key == "" then null else $key end), approved_at: (if $st == "approved" then $at else null end),
     counts: (if $st == "refused" then null else {new: n("new"), changed: n("changed"), removed: n("removed")} end),
     cannot_approve: (if $st == "refused" then [] else [$p[] | select(.[0] == "refused") | {name: .[1], why: .[2]}] end)}'
}
