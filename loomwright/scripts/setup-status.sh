#!/usr/bin/env bash
# setup-status.sh — ONE machine-readable `/setup` status: a row per module of the Pattern 2 registry.
#
# A host app reads this instead of calling each `setup-*.sh` itself. The module list is NOT restated
# here: it is read, in order, from the Pattern 2 registry table in skills/setup/SKILL.md at run time.
# A registry module this script has no check for still gets its row, as `unknown` — never a guess.
#
# USAGE
#   setup-status.sh [--json] [--root <dir>] [--network]
#   setup-status.sh -h|--help   prints this header as plain text, exit 0 — the ONE non-JSON output
#     --json      the only output form (accepted for symmetry with the other `--json` reports)
#     --root      the project to report on (default: the git top-level of $PWD, else $PWD). A
#                 directory inside a work tree reports as that work tree's top level; a directory at
#                 or inside a work tree's `.git` reports as the work tree owning that `.git`; a git
#                 dir no work tree owns (bare, a linked worktree's admin dir) is refused through the
#                 error object
#     --network   allow the checks that can reach the network: `gh` (the base-branch resolver's last
#                 step, its required-checks advisory, setup-memory.sh's allowlist request grants,
#                 automation-profile.sh warn's base-branch protection read) and
#                 git's remote transports (the base-branch resolver's `git remote set-head origin -a`)
#
# OFFLINE (the default). Before any helper runs, a temp-dir `gh` stub that exits non-zero goes first
# on PATH (and into the LOOMWRIGHT_GH_BIN seam), and GIT_ALLOW_PROTOCOL is exported naming no real
# transport, so `git remote set-head origin -a` fails before it connects and `gh` finds nothing. A
# row only those steps could have decided reads `unknown` with the fix `setup-status.sh --json
# --network` (base-branch: no config, no origin/HEAD, a remote present; memory: allowlist request
# entries the memory helper could not check without gh; automate: the profile reads `merge: auto`, so
# only the base branch's protection could decide it — automation-profile.sh warn runs with --offline).
#
# WRITES. Offline, nothing in the project and nothing under the user's config dir. With --network the
# ONLY possible write is the base-branch resolver recording `refs/remotes/origin/HEAD` in the project's
# git dir (git also writes that ref's reflog entry, creating the directories holding the two when they
# do not exist yet). One temp dir under $TMPDIR (the gh stub, captured output) is
# removed on exit. Every reused helper is called, never modified: resolve-routing.sh, setup-memory.sh
# check, seed-rules.sh check, setup-statusline.sh check, setup-base-branch.sh status (which wraps
# resolve-base-branch.sh), resolve-egress-config.sh, automation-profile.sh get / warn. The prose-only checks (observability, telemetry,
# notifications, webhook, beads, mysql-mcp) are ported from docs/command-parts/setup/dashboard.md.
# When the local observability stack copy exists, `docker compose ps` / `docker inspect` run against
# the local daemon, each call bounded (LOOMWRIGHT_SETUP_STATUS_DOCKER_TIMEOUT seconds, default 5).
#
# OUTPUT (stdout, one JSON object on one line, exit 0 always — usage errors and a missing jq too):
#   {schema_version: 1, generated_at: "<UTC ISO-8601>", network: true|false,
#    modules: [{module, state, detail, fix, fix_kind, inputs}]}
#   state     done | missing | partial | unknown. `missing`: the optional module is not set up;
#             `unknown`: the check could not decide (never a guessed done).
#   detail    a short reason, <= 160 characters (capped AFTER the credential scrub).
#   fix       the command that moves the module on; null exactly when state is done.
#   fix_kind  runnable | manual_input (the owner must supply something: a webhook URL, DB_* env, a
#             branch name, a destination repo, a decision to replace); null exactly when state is done.
#   inputs    the NAMES of what the owner must supply — never a value; [] when nothing.
#   Error object (no jq, a usage error, an unusable --root, an internal failure):
#     {"schema_version":1,"error":"<printable ASCII message>"} — control bytes become spaces and
#     bytes >= 0x80 become `?`, so the object is strict UTF-8 whatever the arguments held.
#
# PROVIDERS. Derived only from `resolve-routing.sh seat <id>` for every id that `seats` and
# `write-seats` list: done when a seat resolves to a non-Claude provider (any source, the
# `voter_provider` alias included); else unknown when a seat's answer is unreadable; else partial with
# the first seat's REASON token; else missing (Claude everywhere).
#
# AUTOMATE. From automation-profile.sh (the user-scope per-repo /automate profile; never a repo file):
# `get`'s advisory first — a malformed store or an invalid value is partial, no owner/repo slug or an
# unavailable store unknown; then `warn` — `unprotected_auto_merge` is partial (fix /setup automate),
# `unknown` is unknown (offline: the --network fix); else done when any key reads `(source: profile)`,
# missing when every key is a default. The detail is fixed text, plus the merge / after_merge /
# cleanup words when done; the profile's own `required_checks` never clears the warning (warn's rule).
#
# OBSERVABILITY ENDPOINT. With telemetry on and not console mode, ONE anchored URL-shape check runs
# first (string, trimmed, optional http(s):// scheme, optional userinfo, a bracketed IPv6 or DNS-label
# host, optional numeric port, optional path); a value it rejects is `partial`. The host is then
# PARSED, the way a WHATWG URL parser reads it, never matched by spelling: a bracketed host must be an
# IPv6 address (8 groups of 1-4 hex digits, fewer only with exactly one `::`, an optional trailing
# dotted IPv4), and a host whose last label is numeric (decimal, 0x hex, leading-0 octal) must be an
# IPv4 address (at most 4 parts, each in range) — anything else is `partial`. A loopback or
# any-address host (localhost and *.localhost, IPv4 127/8 or 0.0.0.0 in any spelling, IPv6 ::1, ::,
# ::ffff:127.0.0.0/104, ::127.0.0.0/104) is LOCAL and goes to the local-stack check; any other host is
# `done — external`.
#
# SECRETS NEVER LEAVE. Each row's detail is built from fixed text (a helper's value line is never
# echoed), and as a second fence every known CREDENTIAL value — the webhook URL (env, user scope,
# repo-requested) and its sha256, the telemetry destination repo, DB_PASS, the OTLP endpoint and
# headers (settings env block and process env) — is scrubbed from every detail, longest first, BEFORE
# the 160-char cap. Identifiers (DB_HOST, DB_USER, DB_NAME) are not scrubbed: the first fence keeps
# them out, and scrubbing them would redact ordinary text.
#
# Test seams: LOOMWRIGHT_JQ_BIN, LOOMWRIGHT_SETUP_REGISTRY, LOOMWRIGHT_DOCKER_BIN, LOOMWRIGHT_BD_BIN.
# bash 3.2 / BSD userland and Linux; no `timeout`, `stat`, `sed -i` or `mapfile`.

set -u

SS_DONE=0
TMPD=""
ss_exit() { # EXIT trap: remove the temp dir; a run that printed nothing still prints the error object
  [ -z "$TMPD" ] || rm -rf "$TMPD"
  if [ "$SS_DONE" -eq 0 ]; then
    SS_DONE=1
    printf '{"schema_version":1,"error":"setup-status.sh stopped before printing a status"}\n'
  fi
  exit 0
}
trap ss_exit EXIT

ss_err() { # <message> — print the one-line error object and exit 0. No jq here (jq may be the error).
  local m
  m="$(printf '%s' "$1" | env LC_ALL=C tr '\001-\037\177' ' ')"
  m="$(printf '%s' "$m" | env LC_ALL=C tr '\200-\377' '?')"   # high bytes: the object stays strict UTF-8
  m="$(printf '%s' "$m" | env LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g')"
  printf '{"schema_version":1,"error":"%s"}\n' "$m"
  SS_DONE=1
  exit 0
}

# a relative cd must never resolve through the caller's CDPATH (cd would also print the path)
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)" && [ -n "$HERE" ] || ss_err "could not locate the script dir"
SS_BASH="${BASH:-bash}"
JQ="${LOOMWRIGHT_JQ_BIN:-jq}"
REGISTRY="${LOOMWRIGHT_SETUP_REGISTRY:-$HERE/../skills/setup/SKILL.md}"
MCP_JSON="$HERE/../../mysql-mcp/.mcp.json"
DOCKER="${LOOMWRIGHT_DOCKER_BIN:-docker}"
BD="${LOOMWRIGHT_BD_BIN:-bd}"
DOCKER_BOUND="${LOOMWRIGHT_SETUP_STATUS_DOCKER_TIMEOUT:-5}"
case "$DOCKER_BOUND" in ''|0|*[!0-9]*|?????*) DOCKER_BOUND=5 ;; esac
NETWORK=0
ROOT=""
# --root (else $PWD) names the project: a caller-exported git dir / work tree must not redirect it
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_NAMESPACE

while [ $# -gt 0 ]; do
  case "$1" in
    --json) ;;
    --network) NETWORK=1 ;;
    --root) [ $# -ge 2 ] || ss_err "usage: --root needs a value"; ROOT="$2"; shift ;;
    -h|--help) sed -n '2,/^$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; SS_DONE=1; exit 0 ;;
    *) ss_err "usage: unknown argument $1 - setup-status.sh [--json] [--root <dir>] [--network]" ;;
  esac
  shift
done

printf '{}' | "$JQ" -e . >/dev/null 2>&1 || ss_err "jq not found - setup-status.sh --json needs jq"

# ---- the project root ---------------------------------------------------------------------------
# gitdir_owner <dir> — when <dir> is at or inside a git dir, print the top level of the work tree
# owning it (exit 0) or fail (exit 1) when no work tree owns it (bare, a linked worktree's admin dir).
# Prints nothing (exit 0) when <dir> is not inside a git dir at all.
gitdir_owner() {
  local gd top
  gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" && [ -n "$gd" ] && [ -d "$gd" ] || return 0
  gd="$(cd "$gd" 2>/dev/null && pwd -P)" && [ -n "$gd" ] || return 1
  case "$(cd "$1" 2>/dev/null && pwd -P)/" in
    "$gd"/*) ;;
    *) return 0 ;;
  esac
  [ "$(basename "$gd")" = .git ] || return 1
  top="$(git -C "$(dirname "$gd")" rev-parse --show-toplevel 2>/dev/null)" && [ -n "$top" ] && [ -d "$top" ] || return 1
  printf '%s\n' "$top"
}

if [ -z "$ROOT" ]; then
  ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || ROOT=""
  [ -n "$ROOT" ] || ROOT="$PWD"
fi
[ -d "$ROOT" ] || ss_err "usage: --root $ROOT is not a directory"
ROOT="$(cd "$ROOT" 2>/dev/null && pwd)" && [ -n "$ROOT" ] || ss_err "usage: --root is not accessible (cd into it failed)"
SS_TOP="$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null)" || SS_TOP=""
[ -n "$SS_TOP" ] || SS_TOP="$(gitdir_owner "$ROOT")" || ss_err "usage: --root $ROOT is inside a git dir no work tree owns"
[ -n "$SS_TOP" ] && [ -d "$SS_TOP" ] && ROOT="$SS_TOP"

TMPD="$(mktemp -d "${TMPDIR:-/tmp}/setup-status.XXXXXX" 2>/dev/null)" || { TMPD=""; ss_err "could not create a temp dir under TMPDIR"; }
ROWS="$TMPD/rows.jsonl"; : > "$ROWS"

# ---- the offline seal (before any helper runs) ---------------------------------------------------
export GIT_TERMINAL_PROMPT=0 GH_PROMPT_DISABLED=1
if [ "$NETWORK" -eq 0 ]; then
  mkdir -p "$TMPD/bin" && printf '#!/bin/sh\nexit 1\n' > "$TMPD/bin/gh" && chmod +x "$TMPD/bin/gh" || ss_err "could not write the offline gh stub"
  PATH="$TMPD/bin:$PATH"; export PATH
  export LOOMWRIGHT_GH_BIN="$TMPD/bin/gh"
  export GIT_ALLOW_PROTOCOL=loomwright-offline-none
fi

ss_run() { # <script> <args...> — stdout of a reused helper, run in $ROOT, stdin and stderr detached
  ( cd "$ROOT" && "$SS_BASH" "$HERE/$1" "${@:2}" </dev/null 2>/dev/null )
}
ss_run_err() { # <errfile> <script> <args...> — ss_run, keeping the helper's stderr in <errfile>
  local e="$1"; shift
  ( cd "$ROOT" && "$SS_BASH" "$HERE/$1" "${@:2}" </dev/null 2>"$e" )
}

# row <module> <state> <detail> <fix> <fix_kind> [input names...]
row() {
  local m="$1" st="$2" d="$3" fx="$4" fk="$5"; shift 5
  "$JQ" -cn --arg m "$m" --arg st "$st" --arg d "$d" --arg fx "$fx" --arg fk "$fk" '{module: $m, state: $st, detail: $d,
      fix: (if $st == "done" then null else $fx end),
      fix_kind: (if $st == "done" then null else $fk end),
      inputs: $ARGS.positional}' --args "$@" >> "$ROWS"
}
cell() { sed -n "s/^$1//p" | head -n 1; }   # <prefix> — the first matching line's rest

# ---- shared reads --------------------------------------------------------------------------------
HOME_SET=1; [ -n "${HOME:-}" ] || HOME_SET=0
CC_DIR="${HOME:-/nonexistent-home}/.claude"   # the user-scope config dir the reused helpers read
EGRESS_FILE="$CC_DIR/loomwright/egress.json"
SETTINGS="$CC_DIR/settings.json"
EGRESS_OUT=""; [ "$HOME_SET" -eq 0 ] || EGRESS_OUT="$(ss_run resolve-egress-config.sh)"
ekey() { printf '%s\n' "$EGRESS_OUT" | sed -n "s/^$1=//p" | head -n 1; }
egress_unreadable() { [ -e "$EGRESS_FILE" ] && ! "$JQ" -e 'type == "object"' "$EGRESS_FILE" >/dev/null 2>&1; }

# ---- observability -------------------------------------------------------------------------------
# otlp_hostport <value> — the authority with scheme, path and userinfo dropped (`host[:port]`).
otlp_hostport() {
  local h="$1"
  case "$h" in [Hh][Tt][Tt][Pp]://*|[Hh][Tt][Tt][Pp][Ss]://*) h="${h#*://}" ;; esac
  h="${h%%[/?#]*}"
  printf '%s' "${h##*@}"
}

# otlp_host <value> — the host, lower-cased: `[v6]` keeps its brackets, a DNS name loses a trailing dot.
otlp_host() {
  local h
  h="$(otlp_hostport "$1")"
  case "$h" in \[*) h="${h%%\]*}]" ;; *) h="${h%%:*}"; h="${h%.}" ;; esac
  printf '%s' "$h" | tr '[:upper:]' '[:lower:]'
}

# ipv4_value <host> — the WHATWG IPv4 parse of a host. Prints the 32-bit value (exit 0) when the host
# is an IPv4 address; exit 1 when its last label is not numeric (a DNS name); exit 2 when it ends in a
# number but is no valid IPv4 address (a part not a number, more than 4 parts, a part out of range).
ipv4_value() {
  local h="$1" rest p d base v n dots i=0 acc=0
  case "${h##*.}" in
    0x*) case "${h##*.}" in 0x*[!0-9a-f]*) return 1 ;; esac ;;
    ''|*[!0-9]*) return 1 ;;
  esac
  dots="${h//[!.]/}"; n=$((${#dots} + 1))
  [ "$n" -le 4 ] || return 2
  rest="$h"
  while :; do
    p="${rest%%.*}"
    case "$p" in
      0x*) d="${p#0x}"; base=16; case "$d" in *[!0-9a-f]*) return 2 ;; esac ;;
      0?*) d="${p#0}"; base=8; case "$d" in *[!0-7]*) return 2 ;; esac ;;
      '') return 2 ;;
      *) d="$p"; base=10; case "$d" in *[!0-9]*) return 2 ;; esac ;;
    esac
    while :; do case "$d" in 0?*) d="${d#0}" ;; *) break ;; esac; done
    [ -n "$d" ] || d=0
    [ "${#d}" -le 11 ] || return 2
    v=$((${base}#$d)); i=$((i + 1))
    if [ "$i" -lt "$n" ]; then
      [ "$v" -le 255 ] || return 2
      acc=$((acc + (v << (8 * (4 - i)))))
      rest="${rest#*.}"
    else
      [ "$v" -lt $((1 << (8 * (5 - n)))) ] || return 2
      printf '%s' "$((acc + v))"; return 0
    fi
  done
}

# ipv6_groups <text> — <text> as `:`-separated groups of 1-4 hex digits, each printed zero-padded to 4
# and followed by a space; exit 1 on an empty or malformed group.
ipv6_groups() {
  local rest="$1" g
  while :; do
    g="${rest%%:*}"
    case "$g" in ''|?????*|*[!0-9a-f]*) return 1 ;; esac
    printf '%04x ' "$((16#$g))"
    case "$rest" in *:*) rest="${rest#*:}" ;; *) return 0 ;; esac
  done
}

# ipv6_expand <[host]> — the WHATWG IPv6 parse of a bracketed host: prints the 8 groups, 4 lower-case
# hex digits each, `:`-joined (exit 0); exit 1 when it is no IPv6 address.
ipv6_expand() {
  local s v4 p o i=0 l="" r="" nl nr z=""
  case "$1" in \[*\]) s="${1#\[}"; s="${s%\]}" ;; *) return 1 ;; esac
  s="$(printf '%s' "$s" | tr '[:upper:]' '[:lower:]')"
  case "$s" in *:*) ;; *) return 1 ;; esac
  case "$s" in *.*)                                  # a trailing dotted IPv4: exactly 4 decimal octets
    v4="${s##*:}"; s="${s%:*}:"; o=""
    case "$v4" in *.*.*.*.*|*..*|.*|*.) return 1 ;; *.*.*.*) ;; *) return 1 ;; esac
    while [ "$i" -lt 4 ]; do
      p="${v4%%.*}"; v4="${v4#*.}"; i=$((i + 1))
      case "$p" in ''|*[!0-9]*|0?*|????*) return 1 ;; esac
      [ "$p" -le 255 ] || return 1
      o="$o$(printf '%02x' "$p")"; [ "$i" -ne 2 ] || o="$o:"
    done
    s="$s$o" ;;
  esac
  case "$s" in *:::*|*::*::*) return 1 ;; esac
  case "$s" in
    *::*)
      [ -z "${s%%::*}" ] || l="$(ipv6_groups "${s%%::*}")" || return 1
      [ -z "${s#*::}" ] || r="$(ipv6_groups "${s#*::}")" || return 1
      nl="${l//[!\ ]/}"; nr="${r//[!\ ]/}"
      [ $((${#nl} + ${#nr})) -le 7 ] || return 1
      i=$((8 - ${#nl} - ${#nr})); while [ "$i" -gt 0 ]; do z="${z}0000 "; i=$((i - 1)); done
      l="$l$z$r" ;;
    *) l="$(ipv6_groups "$s")" || return 1; nl="${l//[!\ ]/}"; [ "${#nl}" -eq 8 ] || return 1 ;;
  esac
  l="${l% }"; printf '%s' "${l// /:}"
}

# otlp_endpoint_ok <value> — the ONE anchored URL-shape check (exit 0 = well-formed): optional
# http(s):// scheme, optional userinfo, a bracketed IPv6 or DNS-label host, optional numeric port
# (<= 65535), optional path / query / fragment; nothing else, no whitespace or control byte anywhere.
# The host is then parsed: a bracketed host must be an IPv6 address, a numeric-ending one an IPv4.
otlp_endpoint_ok() {
  local LC_ALL=C ep="$1" lbl re hp host port rc
  lbl='[A-Za-z0-9_]([A-Za-z0-9_-]*[A-Za-z0-9_])?'
  re="^([Hh][Tt][Tt][Pp]([Ss])?://)?([A-Za-z0-9._~%!\$&'()*+,;=:-]+@)?(\\[[0-9A-Fa-f:.]+\\]|${lbl}(\\.${lbl})*\\.?)(:[0-9]{1,5})?([/?#][^[:space:][:cntrl:]]*)?\$"
  [[ $ep =~ $re ]] || return 1
  hp="$(otlp_hostport "$ep")"; host="$(otlp_host "$ep")"
  case "$hp" in
    \[*) port="${hp#*\]}"; port="${port#:}"
      ipv6_expand "$host" >/dev/null || return 1        # structurally an IPv6 address, or refused
      ;;
    *) case "$hp" in *:*) port="${hp##*:}" ;; *) port="" ;; esac
      ipv4_value "$host" >/dev/null; rc=$?
      [ "$rc" -ne 2 ] || return 1                       # ends in a number, but no IPv4 address
      ;;
  esac
  [ -z "$port" ] || [ "$((10#$port))" -le 65535 ] || return 1
  return 0
}

# is_local_host <host from otlp_host> — loopback or any-address, decided on the PARSED address (exit 0 = LOCAL)
is_local_host() {
  local h="$1" x
  case "$h" in localhost|*.localhost) return 0 ;; esac
  x="$(ipv6_expand "$h")" && case "$x" in 0000:0000:0000:0000:0000:0000:0000:000[01]|0000:0000:0000:0000:0000:ffff:7f??:????|0000:0000:0000:0000:0000:0000:7f??:????) return 0 ;; esac
  x="$(ipv4_value "$h")" && { [ "$x" -eq 0 ] || [ $((x >> 24)) -eq 127 ]; } && return 0
  return 1
}

# docker_bounded <outfile> <cmd...> — one docker call, killed after $DOCKER_BOUND s (exit 124). Its
# stderr is detached so the shell's notice for a killed job never reaches the caller.
docker_bounded() {
  local out="$1" pid i=0 lim=$((DOCKER_BOUND * 10)); shift
  "$@" >"$out" 2>/dev/null </dev/null & pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$i" -ge "$lim" ]; then
      kill -TERM "$pid" 2>/dev/null; sleep 0.2; kill -KILL "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
      return 124
    fi
    sleep 0.1; i=$((i + 1))
  done
  wait "$pid" 2>/dev/null
} 2>/dev/null

check_observability() {
  local fix="/setup observability init" st_fix="/setup observability status" obs="$CC_DIR/loomwright/observability"
  local ep host ids n h s
  if [ ! -f "$SETTINGS" ]; then row observability missing "no user-scope settings file - OTel env block absent" "$fix" runnable; return; fi
  if ! "$JQ" -e 'type == "object"' "$SETTINGS" >/dev/null 2>&1; then
    row observability unknown "user-scope settings file is not valid JSON - not probed" "$st_fix" runnable; return
  fi
  if ! "$JQ" -e '.env.CLAUDE_CODE_ENABLE_TELEMETRY == "1"' "$SETTINGS" >/dev/null 2>&1; then
    row observability missing "OTel env block not set" "$fix" runnable; return
  fi
  if [ "$("$JQ" -r '.env.OTEL_TRACES_EXPORTER // ""' "$SETTINGS" 2>/dev/null)" = console ]; then
    row observability done "configured - console debug" "" ""; return
  fi
  # a JSON string only (any other type is no endpoint), trimmed
  ep="$("$JQ" -r '.env.OTEL_EXPORTER_OTLP_ENDPOINT | if type == "string" then gsub("^[[:space:]]+|[[:space:]]+$"; "") else "" end' "$SETTINGS" 2>/dev/null)"
  otlp_endpoint_ok "$ep" || { row observability partial "OTel on but no usable OTLP endpoint set" "$fix" runnable; return; }
  host="$(otlp_host "$ep")"
  if ! is_local_host "$host"; then row observability done "configured - external endpoint" "" ""; return; fi
  if [ ! -f "$obs/docker-compose.yml" ] || [ ! -f "$obs/.env" ]; then
    row observability partial "env block points at a local endpoint, but the local stack copy is missing" "$fix" runnable; return
  fi
  if ! command -v "$DOCKER" >/dev/null 2>&1; then
    row observability unknown "local stack configured; docker not found, health not probed" "$st_fix" runnable; return
  fi
  if ! docker_bounded "$TMPD/ps" "$DOCKER" compose -p loomwright-observability -f "$obs/docker-compose.yml" --env-file "$obs/.env" ps -a -q; then
    row observability unknown "local stack configured; docker did not answer in time or failed, health not probed" "$st_fix" runnable; return
  fi
  ids="$(grep -E '^[0-9a-f]+$' "$TMPD/ps" | tr '\n' ' ')"
  if [ -z "$ids" ]; then row observability partial "env block present, local stack down" "$fix" runnable; return; fi
  # shellcheck disable=SC2086
  if ! docker_bounded "$TMPD/health" "$DOCKER" inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' $ids; then
    row observability unknown "local stack configured; docker inspect did not answer in time or failed" "$st_fix" runnable; return
  fi
  n="$(grep -c . "$TMPD/health")"; h="$(grep -c '^running healthy$' "$TMPD/health")"; s="$(grep -c '^running starting$' "$TMPD/health")"
  if [ "$n" -eq 0 ]; then
    row observability unknown "local stack configured; container health could not be read" "$st_fix" runnable
  elif [ "$s" -gt 0 ]; then
    row observability partial "local stack booting ($h/$n healthy, $s starting) - re-check shortly" "$st_fix" runnable
  elif [ "$h" -eq "$n" ]; then
    row observability done "configured - local stack $h/$n healthy (collector liveness-only)" "" ""
  else
    row observability partial "env block present, local stack $h/$n healthy (down or unhealthy containers)" "$fix" runnable
  fi
}

# ---- telemetry / notifications / webhook / beads / mysql-mcp -------------------------------------
check_telemetry() {
  local t r
  if egress_unreadable; then row telemetry unknown "user-scope egress file is unreadable or not a JSON object" "/telemetry status" runnable; return; fi
  if [ -z "$(ekey REPO_SLUG)" ]; then row telemetry unknown "not a git repo - consent is keyed by repo slug" "/telemetry status" runnable; return; fi
  t="$(ekey TELEMETRY)"; r="$(ekey TELEMETRY_REPO)"
  case "$t" in
    always_allow)
      if [ -n "$r" ]; then row telemetry done "enabled (destination set)" "" ""
      else row telemetry partial "consent granted but no destination repo set" "/telemetry enable" manual_input telemetry_repo; fi ;;
    no) row telemetry done "disabled (consent declined)" "" "" ;;
    *) row telemetry missing "unset - no consent recorded for this repo" "/telemetry enable" manual_input telemetry_repo ;;
  esac
}

check_notifications() {
  row notifications done "active (built-in hooks)" "" ""
}

# done is decided ONLY by the resolver's WEBHOOK_URL (it sanitises the env override and the user scope);
# the env var only picks the source label
check_webhook() {
  local d src="user-scope config"
  [ -z "${LOOMWRIGHT_WEBHOOK_URL:-}" ] || src="env var"
  if [ -n "$(ekey WEBHOOK_URL)" ]; then row webhook done "set (source: $src)" "" ""; return; fi
  if egress_unreadable; then row webhook unknown "user-scope egress file is unreadable or not a JSON object" "/setup webhook" runnable; return; fi
  if [ -z "$(ekey REPO_SLUG)" ]; then row webhook unknown "not a git repo - the webhook is keyed by repo slug" "/setup webhook" runnable; return; fi
  d="not set"
  [ -z "${LOOMWRIGHT_WEBHOOK_URL:-}" ] || d="not set (LOOMWRIGHT_WEBHOOK_URL is set but the egress resolver refused its value)"
  [ -z "$(ekey REPO_REQUESTED_WEBHOOK_URL)" ] || d="not set (a repo-relative webhook_url is present but not honoured)"
  row webhook missing "$d" "/setup webhook" manual_input webhook_url
}

check_beads() {
  if ! command -v "$BD" >/dev/null 2>&1; then row beads missing "bd not installed (optional - Orchestrator / Product Owner only)" "/setup beads" runnable; return; fi
  if [ -d "$ROOT/.beads" ]; then row beads done "ready" "" ""
  else row beads partial "bd installed, repo not initialised" "bd init" runnable; fi
}

check_mysql_mcp() {
  local v unset="" pin="" d n=0
  for v in DB_HOST DB_USER DB_PASS DB_NAME; do
    eval "[ -n \"\${$v:-}\" ]" || { unset="$unset $v"; n=$((n + 1)); }
  done
  [ ! -f "$MCP_JSON" ] || pin="$("$JQ" -r '.mcpServers.mysql.args[]? | strings | select(contains("=="))' "$MCP_JSON" 2>/dev/null | head -n 1 | sed 's/.*==//')"
  case "$pin" in *[!0-9A-Za-z.+-]*) pin="" ;; esac
  # shellcheck disable=SC2086
  set -- $unset
  if [ "$n" -eq 0 ]; then d="configured"; else d="missing: $*"; fi
  [ -z "$pin" ] || d="$d (pinned v$pin)"
  if [ "$n" -eq 0 ]; then row mysql-mcp done "$d" "" ""
  elif [ "$n" -eq 4 ]; then row mysql-mcp missing "$d" "/setup mysql-mcp" manual_input "$@"
  else row mysql-mcp partial "$d" "/setup mysql-mcp" manual_input "$@"; fi
}

# ---- modules with their own read-only status path ------------------------------------------------
check_memory() {
  local out verdict gi err="$TMPD/memory.err"
  out="$(ss_run_err "$err" setup-memory.sh check)"
  verdict="$(printf '%s\n' "$out" | cell 'Memory readiness: ')"
  gi="$(printf '%s\n' "$out" | cell '  \.gitignore: *')"
  case "$gi" in
    unparseable*) row memory partial ".gitignore unparseable - apply would abort; fix it by hand" "/setup memory status" manual_input; return ;;
  esac
  # offline: allowlist request entries the helper could not check without gh decide nothing
  case "$verdict" in
    gated*|partial*)
      [ "$NETWORK" -eq 1 ] || ! env LC_ALL=C grep -q '^allowlist: ignored [^ ]* [^ ]* gh ' "$err" 2>/dev/null || { row memory unknown "allowlist request entries need gh to check, and gh is off offline - re-run with --network" "setup-status.sh --json --network" runnable; return; }
      ;;
  esac
  case "$verdict" in
    configured) row memory done "stores committable" "" "" ;;
    gated*) row memory partial "memory stores committable, findings ledger WITHHELD (records outside the allowlist)" "/setup memory status" manual_input ;;
    "not configured") row memory missing "stores ignored (not in version control)" "/setup memory apply" runnable ;;
    partial*) row memory partial "${verdict#partial }" "/setup memory status" manual_input ;;
    unknown*) row memory unknown "${verdict#unknown }" "/setup memory status" runnable ;;
    *) row memory unknown "setup-memory.sh check gave no readiness verdict" "/setup memory status" runnable ;;
  esac
}

check_rules() {
  local out sum total present absent
  out="$(ss_run seed-rules.sh check)" || { row rules unknown "seed-rules.sh could not run" "/setup rules status" runnable; return; }
  sum="$(printf '%s\n' "$out" | cell 'seeds: ')"
  total="$(printf '%s' "$sum" | sed -n 's/^\([0-9][0-9]*\) total.*/\1/p')"
  present="$(printf '%s' "$sum" | sed -n 's/.* \([0-9][0-9]*\) already seeded.*/\1/p')"
  absent="$(printf '%s' "$sum" | sed -n 's/.* \([0-9][0-9]*\) absent.*/\1/p')"
  if [ -z "$total" ] || [ -z "$present" ] || [ -z "$absent" ]; then
    row rules unknown "seed-rules.sh check gave no seed summary" "/setup rules status" runnable; return
  fi
  if [ "$absent" -eq 0 ]; then row rules done "seeded ($total/$total portable rules)" "" ""
  elif [ "$present" -gt 0 ]; then row rules partial "partially seeded ($present of $total)" "/setup rules" runnable
  else row rules missing "not seeded ($total portable rules available)" "/setup rules" runnable; fi
}

check_statusline() {
  local verdict
  verdict="$(ss_run setup-statusline.sh check | cell 'Statusline readiness: ')"
  case "$verdict" in
    configured) row statusline done "active (one-line run report)" "" "" ;;
    "not configured") row statusline missing "not wired" "/setup statusline apply" runnable ;;
    foreign*) row statusline partial "another status line is configured - preserved" "/setup statusline apply --replace" manual_input replace_confirmation ;;
    unknown*) row statusline unknown "${verdict#unknown }" "/setup statusline status" runnable ;;
    *) row statusline unknown "setup-statusline.sh check gave no readiness verdict" "/setup statusline status" runnable ;;
  esac
}

check_base_branch() {
  local v tok
  v="$(ss_run setup-base-branch.sh status --repo "$ROOT" | cell 'base-branch: ')"
  case "$v" in
    "") row base-branch unknown "setup-base-branch.sh status gave no headline" "/setup base-branch status" runnable ;;
    unresolved*)
      tok="${v#unresolved (}"; tok="${tok%)}"
      case "$tok" in *[!a-z_:]*) tok=unrecognised_status ;; esac
      case "$tok" in
        base_branch_invalid*) row base-branch partial "configured base branch is refused ($tok)" "/setup base-branch set <branch>" manual_input branch ;;
        base_branch_unresolved)
          if [ "$NETWORK" -eq 0 ] && [ -n "$(git -C "$ROOT" remote 2>/dev/null)" ]; then
            row base-branch unknown "unresolved offline (no config, no origin/HEAD) - re-run with --network, or /setup base-branch set <branch>" "setup-status.sh --json --network" runnable
          else
            row base-branch missing "unresolved - no config, origin/HEAD or gh default branch" "/setup base-branch set <branch>" manual_input branch
          fi ;;
        *) row base-branch unknown "unresolved ($tok)" "/setup base-branch status" runnable ;;
      esac ;;
    *) row base-branch done "$v" "" "" ;;
  esac
}

# seat_lines <id> — the resolver's per-seat answer (six KEY=VALUE lines); never a read of config.json
seat_lines() { ss_run resolve-routing.sh seat "$1" --repo "$ROOT"; }

check_providers() {
  local ids id out p r routed=0 unread=0 reason="" inp
  ids="$( { ss_run resolve-routing.sh seats; ss_run resolve-routing.sh write-seats; } | awk '$1 ~ /^[A-Za-z0-9_]+$/ {print $1}')"
  if [ -z "$ids" ]; then row providers unknown "resolve-routing.sh listed no seats - not probed" "/setup providers status" runnable; return; fi
  for id in $ids; do
    out="$(seat_lines "$id")"
    if [ "$(printf '%s\n' "$out" | cell 'SEAT=')" != "$id" ] || ! grep -q '^PROVIDER=' <<<"$out" \
       || ! grep -q '^REASON=' <<<"$out"; then
      unread=$((unread + 1)); continue
    fi
    p="$(printf '%s\n' "$out" | cell 'PROVIDER=')"
    r="$(printf '%s\n' "$out" | cell 'REASON=')"
    if [ -n "$p" ] && [ "$p" != claude ]; then routed=$((routed + 1)); continue; fi
    [ -n "$reason" ] || reason="$r"
  done
  if [ "$routed" -gt 0 ]; then row providers done "routed: $routed seat(s) resolve to a non-Claude provider" "" ""; return; fi
  if [ "$unread" -gt 0 ]; then row providers unknown "resolve-routing.sh seat output unreadable for $unread seat(s)" "/setup providers status" runnable; return; fi
  case "$reason" in *[!a-z_]*) reason=unrecognised_reason ;; esac
  case "$reason" in
    provider_not_granted) inp=provider_grant ;;
    write_not_granted) inp=provider_write_grant ;;
    provider_unavailable*) inp=provider_cli ;;
    *) inp=seat_routing ;;
  esac
  [ -z "$reason" ] || { row providers partial "routing set, but no seat resolves to a non-Claude provider ($reason)" "/setup providers apply" manual_input "$inp"; return; }
  row providers missing "not routed (Claude everywhere)" "/setup providers apply" runnable
}

# ---- automate (the per-repo /automate profile, user scope) ---------------------------------------
# ap_word <get output> <key> — that key's value word from a `get` line, or nothing when it is not one
# of the closed words (a value is never echoed unchecked).
ap_word() {
  local v; v="$(printf '%s\n' "$1" | cell "$2: ")"; v="${v%% *}"
  case "$v" in never|ask|auto|stop|continue) printf '%s' "$v" ;; esac
}

check_automate() {
  local out adv w wst offline="" m a c
  out="$(ss_run automation-profile.sh get "$ROOT")"
  if [ -z "$(ap_word "$out" merge)" ]; then
    row automate unknown "automation-profile.sh get gave no profile lines" "/setup automate status" runnable; return
  fi
  adv="$(printf '%s\n' "$out" | sed -n 's/^\(automation_profile_[a-z_]*\) .*/\1/p' | head -n 1)"
  case "$adv" in
    "") ;;
    automation_profile_malformed)
      row automate partial "profile store file is malformed - every key reads its default; fix or move it by hand" "/setup automate status" manual_input; return ;;
    automation_profile_invalid_value)
      row automate partial "this repo's profile entry holds an invalid value - every key reads its default" "/setup automate status" manual_input; return ;;
    automation_profile_no_slug)
      row automate unknown "no origin that resolves to owner/repo - the profile is keyed by repo slug" "/setup automate status" runnable; return ;;
    automation_profile_store_unavailable)
      row automate unknown "the user-scope profile store is unavailable - every key reads its default" "/setup automate status" runnable; return ;;
    *) row automate unknown "automation-profile.sh get gave an unrecognised advisory" "/setup automate status" runnable; return ;;
  esac
  [ "$NETWORK" -eq 1 ] || offline=--offline
  w="$(ss_run automation-profile.sh warn "$ROOT" ${offline:+"$offline"})"
  wst="$(printf '%s\n' "$w" | sed -n 's/^automation_profile_warn \([a-z_]*\) .*/\1/p' | head -n 1)"
  case "$wst" in
    unprotected_auto_merge)
      row automate partial "merge: auto with no required checks in effect, and the base branch has no enforceable protection" "/setup automate" manual_input
      ;;
    unknown)
      if [ "$NETWORK" -eq 0 ]; then
        row automate unknown "merge: auto - the base branch protection is not read offline; re-run with --network" "setup-status.sh --json --network" runnable
      else
        row automate unknown "merge: auto - the base branch protection could not be read" "/setup automate status" runnable
      fi ;;
    none)
      if printf '%s\n' "$out" | grep -q '(source: profile)'; then
        m="$(ap_word "$out" merge)"; a="$(ap_word "$out" after_merge)"; c="$(ap_word "$out" cleanup)"
        row automate done "merge: $m, after_merge: ${a:-?}, cleanup: ${c:-?} (profile set)" "" ""
      else
        row automate missing "unset - /automate reads every key's default (see /setup automate status)" "/setup automate" runnable
      fi ;;
    *) row automate unknown "automation-profile.sh warn gave no verdict" "/setup automate status" runnable ;;
  esac
}

# ---- registry -> rows ----------------------------------------------------------------------------
registry_modules() {
  awk '/^### Pattern 2/ {s = 1; next} s && /^### / {exit} s && /^\| `[^`]+` \|/ {print}' "$REGISTRY" 2>/dev/null \
    | awk -F '|' '{m = $2; gsub(/[ `]/, "", m); if (m ~ /^[a-z0-9-]+$/) print m}'
}
MODULES="$(registry_modules)"
[ -n "$MODULES" ] || ss_err "setup registry unreadable: no Pattern 2 rows in skills/setup/SKILL.md"

for m in $MODULES; do
  [ "$HOME_SET" -eq 1 ] || { row "$m" unknown "HOME is not set - user-scope config not located, not probed" "re-run with HOME set" manual_input HOME; continue; }
  case "$m" in
    observability) check_observability ;;
    telemetry) check_telemetry ;;
    notifications) check_notifications ;;
    webhook) check_webhook ;;
    beads) check_beads ;;
    mysql-mcp) check_mysql_mcp ;;
    memory) check_memory ;;
    rules) check_rules ;;
    statusline) check_statusline ;;
    base-branch) check_base_branch ;;
    providers) check_providers ;;
    automate) check_automate ;;
    *) row "$m" unknown "no setup-status check for this module yet" "/setup $m" runnable ;;
  esac
done

# ---- second fence: scrub every known credential value from detail --------------------------------
SECRETS="$TMPD/secrets"
{
  for v in LOOMWRIGHT_WEBHOOK_URL LOOMWRIGHT_TELEMETRY_REPO DB_PASS OTEL_EXPORTER_OTLP_ENDPOINT OTEL_EXPORTER_OTLP_HEADERS; do
    eval "printf '%s\n' \"\${$v:-}\""
  done
  for k in WEBHOOK_URL WEBHOOK_URL_SHA256 TELEMETRY_REPO REPO_REQUESTED_WEBHOOK_URL REPO_REQUESTED_TELEMETRY_REPO; do ekey "$k"; done
  "$JQ" -r '.repos[]? | objects | (.webhook_url?, .webhook_url_sha256?, .telemetry_repo?) | strings' "$EGRESS_FILE" 2>/dev/null
  "$JQ" -r '.env | objects | (.OTEL_EXPORTER_OTLP_ENDPOINT?, .OTEL_EXPORTER_OTLP_HEADERS?) | strings' "$SETTINGS" 2>/dev/null
} > "$TMPD/secrets.raw"
{
  printf '%s\n' "${OTEL_EXPORTER_OTLP_HEADERS:-}"
  "$JQ" -r '.env | objects | .OTEL_EXPORTER_OTLP_HEADERS? | strings' "$SETTINGS" 2>/dev/null
} > "$TMPD/headers.raw"
# OTLP headers `k=v,k2=v2`: each value, and a value's last word (`Basic <token>`), is a secret too
{
  cat "$TMPD/secrets.raw"
  tr ',' '\n' < "$TMPD/headers.raw" | sed -n 's/^[^=]*=//p' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
  tr ',' '\n' < "$TMPD/headers.raw" | sed -n 's/^[^=]*=//p' | awk '{print $NF}'
} | awk 'length($0) >= 3' > "$SECRETS"

GEN="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)"
NET_JSON=false; [ "$NETWORK" -eq 0 ] || NET_JSON=true
OUT="$("$JQ" -cs --arg gen "$GEN" --argjson net "$NET_JSON" --rawfile sec "$SECRETS" '
  ($sec | split("\n") | map(select(length >= 3)) | unique | sort_by(-length)) as $s
  | def scrub: reduce $s[] as $x (.; split($x) | join("[redacted]"));
  {schema_version: 1, generated_at: $gen, network: $net,
   modules: map(.detail |= (scrub | .[0:160]))}' "$ROWS" 2>/dev/null)" || OUT=""
[ -n "$OUT" ] || ss_err "could not assemble the status object"
printf '%s\n' "$OUT"
SS_DONE=1
exit 0
