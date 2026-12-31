# config-integrity.d/owner.sh — `config-integrity.sh approve` for a host app: who may call it, the lock every writer
# of the approved file holds, and the one JSON answer; and `revoke`, which turns the approval off again. Sourced by config-integrity.sh (listed by name there, never globbed); needs
# review.sh (`ci_review_id`). Defines functions only and runs nothing at source time. The answer's keys:
# docs/result-schemas/config-integrity.md §"Approving from Studio" (CONFIG_INTEGRITY_APPROVE v1) and §"Turning the
# approval off again" (CONFIG_INTEGRITY_REVOKE v1).
#
# THE RULES THIS FILE KEEPS
#   - The owner check and the `--expect` match are two tests, and neither stands in for the other. A matching
#     `review_id` proves only that `review` ran; anybody can run it.
#   - The owner check proves the CALLER, not a press: this process is a direct child of the Studio kernel that
#     launchd itself runs, and nothing above it is a Claude session. That the owner pressed is the host's to keep
#     (`owner_tap_only`, docs/CAPABILITIES_CONTRACT.md §"Cockpit").
#   - Direct child, not descendant: a git hook or a build step the kernel started may run a repo's own code. And a
#     session that detaches a process from itself (its parent becomes pid 1) is no child of the kernel either.
#   - `revoke` switches a protection off, so it asks for the same caller as `approve`. It moves the approved file by one
#     rename(2) under the lock: the approval is in force until that call succeeds, and nothing is deleted.
#   - Anything that cannot be read refuses. There is no environment seam: the tests edit the two paths below in a copy.
#
# Honest limit: a hostile program running as the owner can still get past this (drive the kernel's own process, replace
#   the launchd job, or simply write the approved file). It stops a run, a lane or a session approving its own changes, or turning the check off for them.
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
# fd 9, so a killed holder leaves none behind. `approve` and `revoke` both take it. An approve reads the file, adds its part and replaces it; without
# the lock, two at once would each keep only their own part. 0 held · 1 another holder kept it past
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

# ------------------------------------------------------------------------------------------- revoke
# ci_revoke — turns the setup approval off, for every project at once (there is one approved file): it is moved aside,
# so `check` answers `absent` and an unattended run starts as it did before the first approve. Both owner paths, and
# the look without --confirm, print one CONFIG_INTEGRITY_REVOKE v1 JSON line; words for a person go to stderr.
CI_RV_ST=refused; CI_RV_TO=""; CI_RV_AT=""; CI_RV_META='{"approved_at":null,"projects":null}'
ci_revoke() {
  local confirm=0 host="" rc
  while [ $# -gt 0 ]; do
    case "$1" in
      --confirm) confirm=1; shift ;;
      --owner-host) [ $# -ge 2 ] && [ "$2" = studio ] || { ci_usage; return 2; }; host="$2"; shift 2 ;;
      *) ci_usage; return 2 ;;
    esac
  done
  [ -z "$host" ] || [ "$confirm" = 1 ] || { ci_usage; return 2; }
  _ci_revoke_run "$confirm" "$host"; rc=$?
  if ! command -v jq >/dev/null 2>&1; then
    printf '{"schema_version":1,"status":"refused","why":"%s","moved_to":null,"revoked_at":null,"approved_at":null,"projects":null}\n' "$CI_AP_WHY"
    return "$rc"
  fi
  jq -n -c --arg st "$CI_RV_ST" --arg why "$CI_AP_WHY" --arg to "$CI_RV_TO" --arg at "$CI_RV_AT" --argjson m "$CI_RV_META" '
    def s($v): if $v == "" then null else $v end;
    {schema_version: 1, status: $st, why: (if $st == "refused" then $why else null end), moved_to: s($to), revoked_at: s($at)} + $m'
  return "$rc"
}

# _ci_revoke_run <confirm: 1|0> <host: studio|""> — sets CI_RV_*; 1 = refused, and the approval is as it was.
_ci_revoke_run() {
  local confirm="$1" host="$2" f to base n=0 meta rc
  if [ -n "$host" ]; then
    ci_owner_studio || { _ci_approve_no "$CI_OT_TOKEN" "config_write_needs_owner_host: revoke: $CI_OT_WHY"; return 1; }
  elif [ "$confirm" = 1 ] && ! ci_owner_terminal; then
    rc=not_owner_terminal; [ -z "${!CI_SESSION_ENV:-}" ] || rc=in_session
    _ci_approve_no "$rc" "config_write_needs_owner_terminal: $CI_OT_WHY — run \`bash $CI_SELF revoke --confirm\` in your own terminal"; return 1
  fi
  command -v jq >/dev/null 2>&1 && command -v perl >/dev/null 2>&1 || { _ci_approve_no tool_unavailable 'revoke: jq and perl are required'; return 1; }
  [ -n "${HOME:-}" ] || { _ci_approve_no approved_file_unreadable 'revoke: HOME is unset'; return 1; }
  if [ "$confirm" = 1 ]; then
    ci_approve_lock; rc=$?
    case "$rc" in
      0) ;;
      1) _ci_approve_no busy 'revoke: an approve or another revoke is still running'; return 1 ;;
      *) _ci_approve_no lock_unavailable 'revoke: the lock of the approved file could not be taken'; return 1 ;;
    esac
  fi
  ci_read_approved; f="$CI_APPROVED_FILE"
  if [ -L "$f" ] || { [ -e "$f" ] && [ ! -f "$f" ]; }; then
    _ci_approve_no approved_file_not_regular "revoke: $f is a link or a folder, not the file approve writes — look at it yourself"; return 1
  fi
  case "$CI_APPROVED" in
    absent) CI_RV_ST=nothing_to_revoke; printf 'config-integrity: revoke: there is no approved setup; nothing to do\n' >&2; return 0 ;;
    malformed|unreadable) _ci_approve_no approved_file_unreadable "revoke: $f is $CI_APPROVED, so it may not be an approval — look at it yourself"; return 1 ;;
  esac
  meta="$(jq -c '{approved_at: (.approved_at | if type == "string" then . else null end),
    projects: ((.repos // {}) + (.approvals | if type == "object" then . else {} end) | del(.none) | length)}' "$f" 2>/dev/null)" && [ -n "$meta" ] \
    || { _ci_approve_no failed 'revoke: the approved file could not be read'; return 1; }
  if [ "$confirm" = 0 ]; then
    CI_RV_META="$meta"; CI_RV_ST=would_revoke
    printf 'config-integrity: revoke: this would turn the setup approval off for every project; nothing written — re-run `bash %s revoke --confirm` in your own terminal\n' "$CI_SELF" >&2
    return 0
  fi
  CI_RV_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)"
  base="${f%.json}.revoked-${CI_RV_AT//[-:]/}"; to="$base.json"
  while [ -e "$to" ] || [ -L "$to" ]; do n=$((n + 1)); to="$base-$n.json"; done
  # One rename(2), never `mv`: `mv` would go into a folder of that name, and copies then deletes across file systems.
  if ! perl -e 'my ($f, $t) = @ARGV; exit 3 if -l $f; exit 3 unless -f $f; exit 4 if -l $t || -e $t; rename($f, $t) or exit 1' "$f" "$to" 2>/dev/null; then
    CI_RV_AT=""; _ci_approve_no move_failed "revoke: could not move $f; the approval is still in force"; return 1
  fi
  CI_RV_META="$meta"; CI_RV_ST=revoked; CI_RV_TO="$to"
  printf 'config-integrity: revoke: the setup approval is off for every project; the old file is %s\n' "$to" >&2
}
