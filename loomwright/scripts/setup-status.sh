#!/usr/bin/env bash
# setup-status.sh — ONE machine-readable `/setup` status: a row per module in the Pattern 2 registry.
#
# A host app (Loomwright Studio) reads this instead of calling each `setup-*.sh` on its own. The
# module list is NOT restated here: it is read, in order, from the Pattern 2 registry table in
# skills/setup/SKILL.md (the one authority `test-setup-module-registry.sh` checks). A registry module
# this script has no check for still gets its row, as `unknown` — never a guessed state.
#
# USAGE
#   setup-status.sh [--json] [--root <dir>] [--network]
#   setup-status.sh -h|--help   prints this header as plain text, exit 0 — the ONE non-JSON output
#     --json      the only output form (accepted for symmetry with janitor-report.sh --json)
#     --root      the project to report on (default: the git top-level of $PWD, else $PWD); a
#                 directory inside a git work tree is reported as that work tree's top-level, so
#                 every row (the reused helpers resolve the top-level themselves) reads one project;
#                 a directory at or inside a work tree's `.git` reports as the work tree owning that
#                 `.git`, and a git dir no work tree owns (bare, a linked worktree's admin dir) is
#                 refused with the error object
#     --network   allow the two checks that can reach the network: `gh` (the base-branch resolver's
#                 last step, its required-checks advisory, and setup-memory.sh's allowlist request
#                 grants) and git's remote transports (the resolver's `git remote set-head origin -a`).
#                 OFF by default: `gh` resolves to a stub that fails and every git transport is
#                 refused, so a check that would have needed the network reads `unknown` (it says so).
#
# OUTPUT (stdout, one JSON object, exit 0 always — a usage error and a missing jq included; -h/--help
# alone prints plain text):
#   {schema_version: 1, generated_at: "<UTC ISO-8601>", network: true|false,
#    modules: [{module, state, detail, fix, fix_kind, inputs}]}
#   state     done | missing | partial | unknown. `missing` means the optional module is not set up
#             (not that something is broken); `unknown` means the check could not decide.
#   detail    a short reason (<= 160 chars — capped after the secret scrub, never before it).
#   fix       the command that moves the module on (e.g. `/setup base-branch set <branch>`); null
#             when state is done.
#   fix_kind  manual_input (the owner must supply something: a webhook URL, DB_* env, a branch name,
#             a destination repo, a decision to replace) | runnable; null when fix is null.
#   inputs    the NAMES of what the owner must supply — never a value. [] when nothing.
#   Without jq: {"schema_version":1,"error":"jq not found — setup-status.sh --json needs jq"}.
#
# SECRETS NEVER LEAVE. A webhook URL, the telemetry destination repo, any DB_* value, and the OTLP
# endpoint/headers are reported as set/unset only. Each check builds its own detail from fixed text
# (never echoes a reused script's value line), and as a second fence every known CREDENTIAL value in
# the environment (webhook URL, telemetry destination, DB_PASS) / user-scope egress file / settings env
# block is scrubbed out of every row's detail. DB_HOST / DB_USER / DB_NAME are identifiers, not
# credentials: the first fence keeps them out, and scrubbing them would redact ordinary text
# (DB_NAME=main redacting the base branch `main`)
# (the only free-text field; module, state, fix, fix_kind and inputs are fixed text, never scrubbed).
# Longest secret first, so a secret that prefixes a longer one cannot leave the longer one's suffix;
# the 160-char cap runs on the scrubbed text, so a secret straddling the cap cannot leak its prefix.
#
# READ-ONLY. Reuses each module's own read-only status path — setup-memory.sh check, seed-rules.sh
# check, setup-statusline.sh check, setup-base-branch.sh status, setup-routing.sh status,
# resolve-egress-config.sh — and ports the prose-only checks (observability, telemetry, notifications,
# webhook, beads, mysql-mcp) from docs/command-parts/setup/dashboard.md. Offline (the default) it
# writes nothing in the project or under ~/.claude. The one exception is `--network`: the reused
# base-branch resolver's `git remote set-head origin -a` may then record the remote's default branch
# as `refs/remotes/origin/HEAD` (plus its reflog entry) in the project's .git — nothing else. One temp
# dir under $TMPDIR (the gh stub + captured output) is removed on exit. The observability check runs `docker compose ps` / `docker inspect` against the local daemon
# only when the copied local stack exists, each call bounded to a few seconds.
#
# bash 3.2 / BSD userland and Linux; no `timeout`, no `stat`, no `sed -i`.

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JQ="${LOOMWRIGHT_JQ_BIN:-jq}"
REGISTRY="${LOOMWRIGHT_SETUP_REGISTRY:-$HERE/../skills/setup/SKILL.md}"
MCP_JSON="$HERE/../../mysql-mcp/.mcp.json"
NETWORK=0
ROOT=""
DOCKER_BOUND="${LOOMWRIGHT_SETUP_STATUS_DOCKER_TIMEOUT:-5}"
DOCKER="${LOOMWRIGHT_DOCKER_BIN:-docker}"   # test seams, like LOOMWRIGHT_JQ_BIN
BD="${LOOMWRIGHT_BD_BIN:-bd}"

ss_err() { # <message> — the one-line error object; always exit 0. No jq here (it may be the error):
  # every control byte (tab, newline, CR, ...) becomes a space — JSON forbids them raw in a string —
  # then \ and " are escaped. LC_ALL=C keeps tr byte-wise, so UTF-8 text passes through untouched.
  printf '{"schema_version":1,"error":"%s"}\n' \
    "$(printf '%s' "$1" | env LC_ALL=C tr '\001-\037\177' ' ' | sed 's/\\/\\\\/g; s/"/\\"/g')"
  exit 0
}

while [ $# -gt 0 ]; do
  case "$1" in
    --json) ;;
    --network) NETWORK=1 ;;
    --root) [ $# -ge 2 ] || ss_err "usage: --root needs a value"; ROOT="$2"; shift ;;
    -h|--help) sed -n '2,/^$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) ss_err "usage: unknown argument $1 — setup-status.sh [--json] [--root <dir>] [--network]" ;;
  esac
  shift
done

printf '{}' | "$JQ" -e . >/dev/null 2>&1 || ss_err "jq not found — setup-status.sh --json needs jq"

if [ -z "$ROOT" ]; then
  ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || ROOT="$PWD"
  [ -n "$ROOT" ] || ROOT="$PWD"
fi
[ -d "$ROOT" ] || ss_err "usage: --root $ROOT is not a directory"
ROOT="$(cd "$ROOT" && pwd)"
# a subdirectory of a work tree reports as its top-level: the reused helpers resolve the top-level
# themselves, so a row that read $ROOT as given (beads' .beads) would disagree with them
SS_TOP="$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null)" && [ -n "$SS_TOP" ] && [ -d "$SS_TOP" ] && ROOT="$SS_TOP"
# at or inside a repo's git dir (`.git`, `.git/refs`) there is no top-level to ask for: report on the
# work tree that owns that `.git` (its parent); a git dir no work tree owns (bare, or a linked
# worktree's admin dir) is refused through the error object, never reported as if it were a project
if [ -z "${SS_TOP:-}" ] && SS_GD="$(git -C "$ROOT" rev-parse --absolute-git-dir 2>/dev/null)" && [ -n "$SS_GD" ] && [ -d "$SS_GD" ]; then
  SS_GD="$(cd "$SS_GD" && pwd -P)"
  case "$(cd "$ROOT" && pwd -P)/" in
    "$SS_GD"/*)
      SS_TOP=""
      [ "$(basename "$SS_GD")" = .git ] && SS_TOP="$(git -C "$(dirname "$SS_GD")" rev-parse --show-toplevel 2>/dev/null)"
      [ -n "$SS_TOP" ] && [ -d "$SS_TOP" ] || ss_err "usage: --root $ROOT is inside a git dir no work tree owns"
      ROOT="$SS_TOP" ;;
  esac
fi

TMPD="$(mktemp -d "${TMPDIR:-/tmp}/setup-status.XXXXXX" 2>/dev/null)" || ss_err "could not create a temp dir under \$TMPDIR"
trap 'rm -rf "$TMPD"' EXIT
ROWS="$TMPD/rows.jsonl"; : > "$ROWS"

# ---- the offline seal ---------------------------------------------------------------------------
# Every reused script runs through ss_run. Offline, `gh` is a stub that fails (PATH-first, and the
# LOOMWRIGHT_GH_BIN seam setup-base-branch.sh reads), and GIT_ALLOW_PROTOCOL names no real transport,
# so `git remote set-head origin -a` / any fetch is refused before it connects.
mkdir -p "$TMPD/bin"
printf '#!/bin/sh\nexit 1\n' > "$TMPD/bin/gh"; chmod +x "$TMPD/bin/gh"
ss_run() { # <script> <args...> — stdout of a reused helper, run in $ROOT, stdin detached
  if [ "$NETWORK" -eq 1 ]; then
    ( cd "$ROOT" && GIT_TERMINAL_PROMPT=0 GH_PROMPT_DISABLED=1 bash "$HERE/$1" "${@:2}" </dev/null 2>/dev/null )
  else
    ( cd "$ROOT" && PATH="$TMPD/bin:$PATH" LOOMWRIGHT_GH_BIN="$TMPD/bin/gh" GIT_ALLOW_PROTOCOL=loomwright-offline \
        GIT_TERMINAL_PROMPT=0 GH_PROMPT_DISABLED=1 bash "$HERE/$1" "${@:2}" </dev/null 2>/dev/null )
  fi
}

# row <module> <state> <detail> <fix|""> <fix_kind|""> [input names...]
row() {
  local m="$1" st="$2" d="$3" fx="$4" fk="$5"; shift 5
  [ "$st" = done ] && { fx=""; fk=""; }
  "$JQ" -cn --arg m "$m" --arg st "$st" --arg d "$d" --arg fx "$fx" --arg fk "$fk" \
    '{module: $m, state: $st, detail: $d, fix: (if $fx == "" then null else $fx end),
      fix_kind: (if $fx == "" then null elif $fk == "" then "runnable" else $fk end),
      inputs: $ARGS.positional}' --args "$@" >> "$ROWS"
}
cell() { sed -n "s/^$1//p" | head -n 1; }   # <prefix> — the first matching line's rest

# ---- shared reads --------------------------------------------------------------------------------
# No HOME: the user-scope config cannot be located, and the reused helpers read it — every row is
# `unknown` (never guessed), and the run still exits 0 with JSON.
HOME_SET=1; [ -n "${HOME:-}" ] || HOME_SET=0
CC_DIR="${HOME:-/nonexistent-home}/.claude"   # the user-scope config dir the reused helpers read
EGRESS_FILE="$CC_DIR/loomwright/egress.json"
EGRESS_OUT=""; [ "$HOME_SET" -eq 0 ] || EGRESS_OUT="$(ss_run resolve-egress-config.sh)"
ekey() { printf '%s\n' "$EGRESS_OUT" | sed -n "s/^$1=//p" | head -n 1; }
egress_unreadable() { [ -e "$EGRESS_FILE" ] && ! "$JQ" -e 'type == "object"' "$EGRESS_FILE" >/dev/null 2>&1; }
SETTINGS="$CC_DIR/settings.json"

# ---- per-module checks ---------------------------------------------------------------------------

docker_bounded() { # <outfile> <cmd...> — run one docker call, killed after $DOCKER_BOUND s
  local out="$1" pid w rc; shift
  "$@" >"$out" 2>/dev/null </dev/null & pid=$!
  ( sleep "$DOCKER_BOUND"; kill -TERM "$pid" 2>/dev/null ) >/dev/null 2>&1 & w=$!
  wait "$pid"; rc=$?
  kill "$w" 2>/dev/null; wait "$w" 2>/dev/null
  return "$rc"
}

check_observability() {
  local fix="/setup observability init" obs="$CC_DIR/loomwright/observability" ep host ids n h s
  if [ ! -f "$SETTINGS" ]; then row observability missing "no user-scope settings file — OTel env block absent" "$fix" runnable; return; fi
  if ! "$JQ" -e 'type == "object"' "$SETTINGS" >/dev/null 2>&1; then
    row observability unknown "user-scope settings file is not valid JSON — not probed" "/setup observability status" runnable; return
  fi
  if ! "$JQ" -e '.env.CLAUDE_CODE_ENABLE_TELEMETRY == "1"' "$SETTINGS" >/dev/null 2>&1; then
    row observability missing "OTel env block not set" "$fix" runnable; return
  fi
  if [ "$("$JQ" -r '.env.OTEL_TRACES_EXPORTER // ""' "$SETTINGS" 2>/dev/null)" = console ]; then
    row observability done "configured — console debug" "" ""; return
  fi
  # The endpoint counts only as a JSON string (a number, object, array or bool is no endpoint),
  # trimmed; then its HOST is parsed — scheme optional, `user@` / path / query / port dropped, a
  # bracketed v6 read inside its [...]. An empty value or an empty / malformed host means nothing
  # receives the data: partial, never done. Only a non-empty host is local (stack checked) or external.
  ep="$("$JQ" -r '.env.OTEL_EXPORTER_OTLP_ENDPOINT | if type == "string" then gsub("^[[:space:]]+|[[:space:]]+$"; "") else "" end' "$SETTINGS" 2>/dev/null)"
  case "$ep" in *://*) host="${ep#*://}" ;; *) host="$ep" ;; esac
  host="${host%%[/?#]*}"; host="${host##*@}"
  case "$host" in
    \[*\]*) host="${host#\[}"; host="${host%%\]*}" ;;   # [v6]:port
    *:*:*) ;;                                           # a bare v6 (no port can be split off)
    *) host="${host%:*}" ;;
  esac
  host="$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]')"
  case "$host" in
    ""|*[!a-z0-9._:%-]*) row observability partial "OTel on but no usable OTLP endpoint set" "$fix" runnable; return ;;
  esac
  case "$host" in
    localhost|127.*|::1|0.0.0.0|::) ;;
    *) row observability done "configured — external endpoint" "" ""; return ;;
  esac
  if [ ! -f "$obs/docker-compose.yml" ] || [ ! -f "$obs/.env" ]; then
    row observability partial "env block points at a local endpoint, but the local stack copy is missing" "$fix" runnable; return
  fi
  if ! command -v "$DOCKER" >/dev/null 2>&1; then
    row observability unknown "local stack configured; docker not found, health not probed" "/setup observability status" runnable; return
  fi
  if ! docker_bounded "$TMPD/ps" "$DOCKER" compose -p loomwright-observability -f "$obs/docker-compose.yml" --env-file "$obs/.env" ps -q; then
    row observability unknown "local stack configured; docker did not answer, health not probed" "/setup observability status" runnable; return
  fi
  ids="$(grep -E '^[0-9a-f]+$' "$TMPD/ps" | tr '\n' ' ')"
  if [ -z "$ids" ]; then row observability partial "env block present, local stack down" "$fix" runnable; return; fi
  # shellcheck disable=SC2086
  docker_bounded "$TMPD/health" "$DOCKER" inspect -f '{{.State.Health.Status}}' $ids || true
  n="$(grep -c . "$TMPD/health" 2>/dev/null)"; h="$(grep -c '^healthy$' "$TMPD/health" 2>/dev/null)"; s="$(grep -c '^starting$' "$TMPD/health" 2>/dev/null)"
  if [ "${s:-0}" -gt 0 ]; then
    row observability unknown "local stack booting (${h:-0}/7 healthy, $s starting) — re-check shortly" "/setup observability status" runnable
  elif [ "${h:-0}" -ge 7 ]; then
    row observability done "configured — local stack ${h}/7 healthy (collector liveness-only)" "" ""
  elif [ "${n:-0}" -eq 0 ]; then
    row observability unknown "local stack configured; container health could not be read" "/setup observability status" runnable
  else
    row observability partial "env block present, local stack ${h:-0}/7 healthy" "$fix" runnable
  fi
}

check_telemetry() {
  local t r
  if egress_unreadable; then row telemetry unknown "user-scope egress file is unreadable or not a JSON object" "/telemetry status" runnable; return; fi
  if [ -z "$(ekey REPO_SLUG)" ]; then row telemetry unknown "not a git repo — consent is keyed by repo slug" "/telemetry status" runnable; return; fi
  t="$(ekey TELEMETRY)"; r="$(ekey TELEMETRY_REPO)"
  case "$t" in
    always_allow)
      if [ -n "$r" ]; then row telemetry done "enabled (destination set)" "" ""
      else row telemetry partial "consent granted but no destination repo set" "/telemetry enable" manual_input telemetry_repo; fi ;;
    no) row telemetry done "disabled (consent declined)" "" "" ;;
    *) row telemetry missing "unset — no consent recorded for this repo" "/telemetry enable" manual_input telemetry_repo ;;
  esac
}

check_notifications() {
  row notifications done "active (built-in hooks)" "" ""
}

check_webhook() {
  local d
  if [ -n "${LOOMWRIGHT_WEBHOOK_URL:-}" ]; then row webhook done "set (source: env var)" "" ""; return; fi
  if egress_unreadable; then row webhook unknown "user-scope egress file is unreadable or not a JSON object" "/setup webhook" runnable; return; fi
  if [ -z "$(ekey REPO_SLUG)" ]; then row webhook unknown "not a git repo — the webhook is keyed by repo slug" "/setup webhook" runnable; return; fi
  if [ -n "$(ekey WEBHOOK_URL)" ]; then row webhook done "set (source: user-scope config)" "" ""; return; fi
  d="not set"
  [ -z "$(ekey REPO_REQUESTED_WEBHOOK_URL)" ] || d="not set (a repo-relative webhook_url is present but not honoured)"
  row webhook missing "$d" "/setup webhook" manual_input webhook_url
}

check_beads() {
  if ! command -v "$BD" >/dev/null 2>&1; then row beads missing "bd not installed (optional — Orchestrator / Product Owner only)" "/setup beads" runnable; return; fi
  if [ -d "$ROOT/.beads" ]; then row beads done "ready" "" ""
  else row beads partial "bd installed, repo not initialised" "bd init" runnable; fi
}

check_mysql_mcp() {
  local v unset="" pin="" d n=0
  for v in DB_HOST DB_USER DB_PASS DB_NAME; do
    eval "[ -n \"\${$v:-}\" ]" || { unset="$unset $v"; n=$((n + 1)); }
  done
  [ ! -f "$MCP_JSON" ] || pin="$("$JQ" -r '.mcpServers.mysql.args[]? | select(contains("=="))' "$MCP_JSON" 2>/dev/null | head -n 1 | sed 's/.*==//')"
  case "$pin" in *[!0-9A-Za-z.+-]*) pin="" ;; esac
  # shellcheck disable=SC2086
  set -- $unset
  if [ "$n" -eq 0 ]; then d="configured"
  else d="missing: $*"; fi
  [ -z "$pin" ] || d="$d (pinned v$pin)"
  if [ "$n" -eq 0 ]; then row mysql-mcp done "$d" "" ""
  elif [ "$n" -eq 4 ]; then row mysql-mcp missing "$d" "/setup mysql-mcp" manual_input "$@"
  else row mysql-mcp partial "$d" "/setup mysql-mcp" manual_input "$@"; fi
}

check_memory() {
  local out verdict gi
  out="$(ss_run setup-memory.sh check)"
  verdict="$(printf '%s\n' "$out" | cell 'Memory readiness: ')"
  gi="$(printf '%s\n' "$out" | cell '  \.gitignore: *')"
  case "$gi" in
    unparseable*) row memory partial ".gitignore unparseable — apply would abort; fix it by hand" "/setup memory status" manual_input; return ;;
  esac
  case "$verdict" in
    configured) row memory done "stores committable" "" "" ;;
    gated*)
      if [ "$NETWORK" -eq 0 ] && [ -s "$ROOT/.agent/meta-allowlist.txt" ]; then
        row memory unknown "ledger gated, but allowlist request entries need gh to verify — re-run with --network" "/setup memory status" runnable
      else
        row memory partial "memory stores committable, findings ledger WITHHELD (records outside the allowlist)" "/setup memory status" manual_input
      fi ;;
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
    foreign*) row statusline partial "another status line is configured — preserved" "/setup statusline apply --replace" manual_input replace_confirmation ;;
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
      case "$tok" in
        base_branch_invalid*) row base-branch partial "configured base branch is refused ($tok)" "/setup base-branch set <branch>" manual_input branch ;;
        base_branch_unresolved)
          if [ "$NETWORK" -eq 0 ] && git -C "$ROOT" remote get-url origin >/dev/null 2>&1; then
            row base-branch unknown "unresolved offline (no config, no origin/HEAD) — re-run with --network" "/setup base-branch set <branch>" manual_input branch
          else
            row base-branch missing "unresolved — no config, origin/HEAD or gh default branch" "/setup base-branch set <branch>" manual_input branch
          fi ;;
        *) row base-branch unknown "unresolved ($tok)" "/setup base-branch status" runnable ;;
      esac ;;
    *) row base-branch done "$v" "" "" ;;
  esac
}

check_providers() {
  local out r g seats routed reason inp
  out="$(ss_run setup-routing.sh status)"
  r="$(printf '%s\n' "$out" | cell 'config \.routing: ')"
  g="$(printf '%s\n' "$out" | cell 'grants (user scope, this repo): ')"
  # The row is the RESOLVER's answer, never a reading of `.routing`'s shape: setup-routing.sh status
  # prints one `  <id>: provider=<p> model=<m> source=<s> reason=<r>` line per seat (resolve-routing.sh
  # seat <id>) in every case — no config.json, no routing key, `.voter_provider` alias, any `.routing`.
  case "$r" in
    UNPARSEABLE*) row providers partial "config.json is not one JSON object — apply would abort" "/setup providers status" manual_input; return ;;
  esac
  seats="$(printf '%s\n' "$out" | awk '/^resolved seats \(resolve-routing\.sh\):$/ {s = 1; next}
    s && /^  [A-Za-z0-9_]+: provider=/ {print}')"
  if [ -z "$seats" ]; then
    row providers unknown "setup-routing.sh status gave no resolved seats — not probed" "/setup providers status" runnable; return
  fi
  # routed: a seat that resolves to a provider other than claude, from any source (config,
  # voter_provider_alias, ...); an EMPTY provider (strict + unavailable) is not routed
  routed="$(printf '%s\n' "$seats" | awk '{p = ""
    for (i = 2; i <= NF; i++) if ($i ~ /^provider=/) p = substr($i, 10)
    if (p != "" && p != "claude") c++ } END {print c + 0}')"
  if [ "$routed" -gt 0 ]; then
    row providers done "routed: $routed seat(s) (grants: ${g:-(none)})" "" ""; return
  fi
  # nothing routed: the first seat's named reason (a token only, never a provider/model value)
  reason="$(awk '{r = ""
    for (i = 2; i <= NF; i++) if ($i ~ /^reason=/) r = substr($i, 8)
    if (r != "") {print r; exit}}' <<<"$seats")"
  if [ -z "$reason" ]; then
    row providers missing "not routed (Claude everywhere)" "/setup providers apply" runnable; return
  fi
  case "$reason" in *[!a-z_]*) reason=unrecognised_reason ;; esac
  case "$reason" in
    provider_not_granted) inp=provider_grant ;;
    write_not_granted) inp=provider_write_grant ;;
    provider_unavailable*) inp=provider_cli ;;
    *) inp=seat_routing ;;
  esac
  row providers partial "routing set, but no seat resolves to a non-Claude provider ($reason)" "/setup providers apply" manual_input "$inp"
}

# ---- registry → rows -----------------------------------------------------------------------------
registry_modules() {
  awk '/^### Pattern 2/ {s = 1; next} s && /^### / {exit} s && /^\| `[^`]+` \|/ {print}' "$REGISTRY" 2>/dev/null \
    | awk -F '|' '{m = $2; gsub(/[ `]/, "", m); print m}'
}
MODULES="$(registry_modules)"
[ -n "$MODULES" ] || ss_err "setup registry unreadable: no Pattern 2 rows in skills/setup/SKILL.md"

for m in $MODULES; do
  if [ "$HOME_SET" -eq 0 ]; then
    row "$m" unknown "HOME is not set — user-scope config not located, not probed" "re-run with HOME set" manual_input HOME
    continue
  fi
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
    *) row "$m" unknown "no setup-status check for this module yet" "/setup $m" runnable ;;
  esac
done

# ---- second fence: scrub every known secret value ------------------------------------------------
SECRETS="$TMPD/secrets"
{
  for v in LOOMWRIGHT_WEBHOOK_URL LOOMWRIGHT_TELEMETRY_REPO DB_PASS; do
    eval "printf '%s\n' \"\${$v:-}\""
  done
  for k in WEBHOOK_URL WEBHOOK_URL_SHA256 TELEMETRY_REPO REPO_REQUESTED_WEBHOOK_URL REPO_REQUESTED_TELEMETRY_REPO; do ekey "$k"; done
  "$JQ" -r '.repos[]? | (.webhook_url?, .webhook_url_sha256?, .telemetry_repo?) | strings' "$EGRESS_FILE" 2>/dev/null
  "$JQ" -r '.env | (.OTEL_EXPORTER_OTLP_ENDPOINT?, .OTEL_EXPORTER_OTLP_HEADERS?) | strings' "$SETTINGS" 2>/dev/null
} | awk 'length($0) >= 3' > "$SECRETS"

GEN="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)"
"$JQ" -cs --arg gen "$GEN" --argjson net "$([ "$NETWORK" -eq 1 ] && echo true || echo false)" \
  --rawfile sec "$SECRETS" '
  ($sec | split("\n") | map(select(length >= 3)) | unique | sort_by(-length)) as $s
  | def scrub: reduce $s[] as $x (.; split($x) | join("[redacted]"));
  {schema_version: 1, generated_at: $gen, network: $net, modules: map(.detail |= (scrub | .[0:160]))}' "$ROWS" 2>/dev/null \
  || ss_err "could not assemble the status object"
exit 0
