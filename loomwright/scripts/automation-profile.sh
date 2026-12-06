#!/usr/bin/env bash
# automation-profile.sh — the per-repo automation profile: one reader, one writer, one change log.
#
# WHY: whether a repo's parked PRs may merge is a fact about the OWNER, not the repo, so it lives in
# user scope, keyed by the repo's owner/repo slug — the same rule as the user-scope egress.json
# (red-team-hardening item 02: a repo-relative file let a repo grant itself). A host such as Loomwright
# Studio reads it through the `automation-profile` report and edits it through the
# `automation-profile-set` action declared in capabilities.json; the merge gate (automate-helpers.sh
# gate-eval) reads it itself through `gate-read`. Nothing else writes the file, and every write appends
# one line to the change log, so a change made any other way shows as `log.matches_profile: false`.
#
# FILES (all in the user-scope Loomwright dir, $HOME/$AP_SCOPE_REL — `path` prints it; HOME unset ⇒
# nothing is read or written):
#   automation.json          {"schema_version": 1, "repos": {"<owner>/<repo>": {<keys>}}}
#   automation-log.jsonl     one JSON object per change: ts, repo, key, old, new, by, entry_sha256
#   automation.lock          the writer's lock: an O_EXCL create (set -C), held only for one set
#
# KEYS (schema_version 1; each optional — an absent key reads its default):
#   merge              never | ask | auto   default ask   ask = park awaiting_merge; the owner's (or the
#                                                         host's) `/automate --merge-parked <run_id>` merges
#                                                         through gate-eval. never = the gate parks
#                                                         merge_disabled_by_profile and --merge-parked refuses.
#                                                         auto = a host may run --merge-parked without asking
#                                                         the owner; refused by `set` (and read as ask) until
#                                                         AP_MERGE_AUTO_ALLOWED is 1 — see below.
#   required_reviews   integer 0..10        default 0     gate-eval parks required_reviews_unmet <have>/<N>
#                                                         unless N distinct non-author accounts approved the
#                                                         live head (their latest review state).
#   trust_unprotected  true | false         default false gate-eval condition 4 holds on a base branch with no
#                                                         enforceable protection, as --trust-unprotected does.
#                                                         It covers condition 4 only; a high-risk diff parks.
# A slug is lowercased before it is stored or looked up (GitHub slugs are case-insensitive). A key this
# version does not know is tolerated on read (listed in ignored_keys) and refused by `set`.
#
# FAIL-CLOSED READS. `gate-read` prints `unreadable` for: a file that is not a JSON object
# with an integer schema_version and an object `repos`, a schema_version other than 1, or an entry with
# an invalid value for a known key (HOME unset reads as no profile: there is no user scope). The gate parks profile_unreadable on it, never a default. The report
# prints the defaults for such a row with its state, so a host shows "safe mode", never a guess.
#
# merge: auto IS NOT AVAILABLE YET. "Green" must first mean every check at the head, not only the
# required ones (vikashruhilgit/loomwright#700, requirement 2026-12-05-093301). Until the PR that lands
# it sets AP_MERGE_AUTO_ALLOWED=1 here, `set merge auto` exits 1 (merge_auto_unavailable) and a stored
# `auto` reads as `ask` on every surface — report / get (source profile_capped) and gate-read (so
# gate-eval and --merge-parked see ask too). There is deliberately no env or flag override.
#
# usage:
#   automation-profile.sh report [--json]
#       Every repo in the profile or the log, one JSON object (schema_version 1). Read-only.
#   automation-profile.sh get (--repo <owner/repo> | --root <checkout>) [--key <key>] [--json]
#       One repo, the same row shape inside the same envelope; --key prints only that key's effective
#       value. --root resolves the slug from the checkout's `origin` remote. Read-only.
#   automation-profile.sh set (--repo <owner/repo> | --root <checkout>) --key <key> --value <value> --by <setup|studio|owner>
#       Validate, write atomically (temp file + rename, under the lock), append one log line. Prints one
#       JSON object. Refuses (exit 1, nothing written) an unknown key, an invalid value, an invalid slug,
#       an unknown --by, merge=auto while unavailable, a profile it cannot read, and a held lock.
#   automation-profile.sh gate-read --repo <owner/repo>
#       One line for gate-eval: `<ok|unreadable> <merge> <required_reviews> <trust_unprotected>`.
#   automation-profile.sh path
#       The user-scope directory holding the profile and its log (exit 1 when HOME is unset).
# exit: 0 ok (report / get / gate-read always 0 once the arguments parse) · 1 refused · 2 usage
#
# Bash 3.2 / BSD-safe: no GNU-only flags; sha256 via shasum or sha256sum.
set -uo pipefail

JQ="${LOOMWRIGHT_JQ_BIN:-jq}"
AP_SCHEMA=1
AP_KEYS="merge required_reviews trust_unprotected"
AP_REVIEWS_MAX=10
# Flipped to 1 by the PR that lands vikashruhilgit/loomwright#700 (requirement 2026-12-05-093301).
AP_MERGE_AUTO_ALLOWED=0
AP_MERGE_AUTO_BLOCKED_BY="all_checks_green — merge: auto waits for vikashruhilgit/loomwright#700 (green = every check at the head, requirement 2026-12-05-093301)"
AP_LOG_KEEP=100

ap_usage() { sed -n '/^# usage:/,/^# exit:/p' "$0" >&2; exit 2; }
ap_refuse() { printf 'automation-profile: %s\n' "$1" >&2; exit 1; }

# The one place the user-scope directory is named (beside egress.json; vendor-coupling allowance 1).
AP_SCOPE_REL=".claude/loomwright"
ap_dir() { [ -n "${HOME:-}" ] || return 1; printf '%s/%s' "$HOME" "$AP_SCOPE_REL"; }

ap_sha() {
  if command -v shasum >/dev/null 2>&1; then printf '%s' "$1" | shasum -a 256 | awk '{print $1}'
  else printf '%s' "$1" | sha256sum | awk '{print $1}'; fi
}

# ap_norm_slug <slug> — lowercased slug on stdout, or return 1
ap_norm_slug() {
  local s; s="$(printf '%s' "$1" | tr 'A-Z' 'a-z')"
  local re='^[a-z0-9_.-]+/[a-z0-9_.-]+$'
  [[ "$s" =~ $re ]] || return 1
  case "$s" in .*|*/.*) return 1 ;; esac
  printf '%s' "$s"
}

# ap_slug_from_root <checkout> — the origin remote's owner/repo (lowercased), or return 1
ap_slug_from_root() {
  local url n
  url="$(git -C "$1" remote get-url origin 2>/dev/null)" || return 1
  n="${url%.git}"; n="${n%/}"
  case "$n" in
    git@*:*) n="${n#*@}"; n="${n#*:}" ;;
    ssh://*|https://*|http://*|git://*) n="${n#*://}"; n="${n#*@}"; n="${n#*/}" ;;
    *) return 1 ;;
  esac
  ap_norm_slug "$n"
}

# The validation every reader and the writer share: a JSON object with an integer schema_version and
# an object `repos`, and exactly one JSON value. Sets AP_STATE (absent | unreadable | schema_unknown |
# ok) and, on ok, AP_FILE_JSON. Called directly, never in $( ), so both variables reach the caller.
AP_FILE_JSON='{"schema_version":1,"repos":{}}'
AP_STATE=absent
ap_load() {
  local d f v
  AP_FILE_JSON='{"schema_version":1,"repos":{}}'
  AP_STATE=unreadable
  # HOME unset: there is no user scope, so no profile can exist there (a caller who controls the env
  # could equally point HOME at an empty dir) ⇒ absent, the defaults. `set` refuses it (home_unset).
  d="$(ap_dir)" || { AP_STATE=absent; return 0; }
  f="$d/automation.json"
  [ -e "$f" ] || { AP_STATE=absent; return 0; }
  [ -f "$f" ] && [ -r "$f" ] || return 0
  v="$("$JQ" -c -s 'if length == 1 and (.[0] | type) == "object" and (.[0].schema_version | type) == "number" and (.[0].schema_version | floor) == .[0].schema_version and ((.[0].repos // {}) | type) == "object" then .[0] else empty end' "$f" 2>/dev/null)" || return 0
  [ -n "$v" ] || return 0
  [ "$(printf '%s' "$v" | "$JQ" -r '.schema_version')" = "$AP_SCHEMA" ] || { AP_STATE=schema_unknown; AP_FILE_JSON="$v"; return 0; }
  AP_FILE_JSON="$(printf '%s' "$v" | "$JQ" -c '.repos = (.repos // {})')"
  AP_STATE=ok
}

# The per-entry check (jq): an object whose known keys carry valid values. Unknown keys are tolerated.
AP_ENTRY_OK='
  def entry_ok($max):
    type == "object"
    and ((has("merge") | not) or (.merge == "never" or .merge == "ask" or .merge == "auto"))
    and ((has("required_reviews") | not) or ((.required_reviews | type) == "number" and (.required_reviews | floor) == .required_reviews and .required_reviews >= 0 and .required_reviews <= $max))
    and ((has("trust_unprotected") | not) or ((.trust_unprotected | type) == "boolean"));'

# ap_log_load — sets AP_LOG_JSON (the well-formed log lines, a JSON array) and AP_LOG_STATE
# (absent | ok | unreadable: some non-blank line is not a well-formed change record). Called directly.
AP_LOG_STATE=absent
AP_LOG_JSON='[]'
ap_log_load() {
  local d f nonblank all
  AP_LOG_STATE=unreadable; AP_LOG_JSON='[]'
  d="$(ap_dir)" || { AP_LOG_STATE=absent; return 0; }
  f="$d/automation-log.jsonl"
  [ -e "$f" ] || { AP_LOG_STATE=absent; return 0; }
  [ -f "$f" ] && [ -r "$f" ] || return 0
  all="$("$JQ" -cR 'fromjson? | select(type == "object" and (.repo | type) == "string" and (.repo | test("^[a-z0-9_.-]+/[a-z0-9_.-]+$")))' "$f" 2>/dev/null | "$JQ" -cs '.' 2>/dev/null)" || all=""
  [ -n "$all" ] || return 0
  AP_LOG_JSON="$all"
  nonblank="$(grep -cv '^[[:space:]]*$' "$f" 2>/dev/null || true)"
  [ "${nonblank:-0}" -eq "$(printf '%s' "$all" | "$JQ" 'length')" ] && AP_LOG_STATE=ok
  return 0
}

# ap_entry_canon <slug> — the canonical stored entry (or the word absent) whose sha the log records
ap_entry_canon() { printf '%s' "$AP_FILE_JSON" | "$JQ" -cS --arg r "$1" '.repos[$r] // "absent"'; }

# ap_build <file_state> <slugs_json_or_empty> — the report envelope; slugs empty ⇒ every repo known
ap_build() {
  local state="$1" want="${2:-}" log slugs s shas='{}' canon
  ap_log_load; log="$AP_LOG_JSON"
  if [ -n "$want" ]; then slugs="$want"
  else slugs="$( { printf '%s' "$AP_FILE_JSON" | "$JQ" -c '(.repos // {}) | if type == "object" then keys else [] end'; printf '%s' "$log" | "$JQ" -c '[.[].repo]'; } | "$JQ" -cs 'add | unique')"; fi
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    canon="$(ap_entry_canon "$s")"
    shas="$(printf '%s' "$shas" | "$JQ" -c --arg r "$s" --arg h "$(ap_sha "$canon")" '. + {($r): $h}')"
  done <<APSLUGS
$(printf '%s' "$slugs" | "$JQ" -r '.[]')
APSLUGS
  "$JQ" -n -S --argjson file "$AP_FILE_JSON" --arg fstate "$state" --argjson slugs "$slugs" \
    --argjson log "$log" --arg lstate "$AP_LOG_STATE" --argjson shas "$shas" --argjson max "$AP_REVIEWS_MAX" \
    --argjson auto_ok "$([ "$AP_MERGE_AUTO_ALLOWED" = 1 ] && echo true || echo false)" \
    --arg auto_by "$AP_MERGE_AUTO_BLOCKED_BY" --argjson keep "$AP_LOG_KEEP" --arg ver "$AP_SCHEMA" --arg scope "$AP_SCOPE_REL" \
    "$AP_ENTRY_OK"'
    {merge: "ask", required_reviews: 0, trust_unprotected: false} as $def
    | def eff($e; $ok):
        reduce ("merge", "required_reviews", "trust_unprotected") as $k ({};
          . + {($k): (if $ok and ($e | has($k)) then
                        (if $k == "merge" and $e.merge == "auto" and ($auto_ok | not)
                         then {value: "ask", source: "profile_capped"}
                         else {value: $e[$k], source: "profile"} end)
                      else {value: $def[$k], source: "default"} end)});
    {schema_version: ($ver | tonumber),
     file: {state: $fstate, path: ("~/" + $scope + "/automation.json"),
            schema_version: (if $fstate == "ok" or $fstate == "schema_unknown" then ($file.schema_version // null) else null end)},
     defaults: $def,
     merge_auto: {allowed: $auto_ok, blocked_by: (if $auto_ok then null else $auto_by end)},
     log: {state: $lstate, path: ("~/" + $scope + "/automation-log.jsonl")},
     repos: [ $slugs[] as $r
       | ($file.repos[$r]) as $e
       | (if $fstate != "ok" then $fstate elif $e == null then "absent" elif ($e | entry_ok($max)) then "ok" else "invalid" end) as $st
       | ([ $log[] | select(.repo == $r) ]) as $ch
       | {repo: $r, state: $st,
          effective: eff($e // {}; $st == "ok"),
          stored: (if $st == "ok" or $st == "invalid" then ($e | with_entries(select(.key == "merge" or .key == "required_reviews" or .key == "trust_unprotected"))) else null end),
          ignored_keys: (if ($e | type) == "object" then ($e | keys | map(select(. != "merge" and . != "required_reviews" and . != "trust_unprotected"))) else [] end),
          changes: ($ch | .[-$keep:]),
          log_matches_profile: (if $fstate != "ok" then null
                                elif ($ch | length) == 0 then ($e == null)
                                else ($ch[-1].entry_sha256 == $shas[$r]) end)} ]}'
}

ap_parse_target() {  # sets AP_SLUG from --repo / --root; leaves the rest in AP_REST (one arg per line)
  AP_SLUG=""; AP_SLUG_ERR=""; AP_KEY=""; AP_VALUE=""; AP_BY=""; AP_JSON=0
  local have=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [ "$#" -ge 2 ] || ap_usage; have=1; AP_SLUG="$(ap_norm_slug "$2")" || { AP_SLUG=""; AP_SLUG_ERR="invalid_slug"; }; shift 2 ;;
      --root) [ "$#" -ge 2 ] || ap_usage; have=1; AP_SLUG="$(ap_slug_from_root "$2")" || { AP_SLUG=""; AP_SLUG_ERR="slug_unresolved"; }; shift 2 ;;
      --key) [ "$#" -ge 2 ] || ap_usage; AP_KEY="$2"; shift 2 ;;
      --value) [ "$#" -ge 2 ] || ap_usage; AP_VALUE="$2"; shift 2 ;;
      --by) [ "$#" -ge 2 ] || ap_usage; AP_BY="$2"; shift 2 ;;
      --json) AP_JSON=1; shift ;;
      *) echo "automation-profile: unknown argument '$1'" >&2; exit 2 ;;
    esac
  done
  [ "$have" = 1 ] || { echo "automation-profile: --repo <owner/repo> or --root <checkout> is required" >&2; exit 2; }
}

ap_report() {
  while [ "$#" -gt 0 ]; do case "$1" in --json) shift ;; *) echo "automation-profile: unknown argument '$1'" >&2; exit 2 ;; esac; done
  ap_load
  ap_build "$AP_STATE" ""
}

ap_get() {
  ap_parse_target "$@"
  local st out
  if [ -z "$AP_SLUG" ]; then
    "$JQ" -n -S --arg why "$AP_SLUG_ERR" '{schema_version: 1, error: $why, repos: []}'
    return 0
  fi
  ap_load
  out="$(ap_build "$AP_STATE" "$("$JQ" -cn --arg r "$AP_SLUG" '[$r]')")"
  if [ -n "$AP_KEY" ]; then
    case " $AP_KEYS " in *" $AP_KEY "*) ;; *) echo "automation-profile: unknown key '$AP_KEY' (known: $AP_KEYS)" >&2; exit 2 ;; esac
    printf '%s' "$out" | "$JQ" -r --arg k "$AP_KEY" '.repos[0].effective[$k].value'
  else
    printf '%s\n' "$out"
  fi
}

ap_gate_read() {
  ap_parse_target "$@"
  [ -n "$AP_SLUG" ] || { echo "unreadable ask 0 false"; return 0; }
  local row
  ap_load
  case "$AP_STATE" in absent|ok) ;; *) echo "unreadable ask 0 false"; return 0 ;; esac
  # A stored auto is capped to ask here exactly as in the report (profile_capped), so every reader —
  # the report, get, gate-eval and --merge-parked — sees the same merge value.
  row="$(printf '%s' "$AP_FILE_JSON" | "$JQ" -r --arg r "$AP_SLUG" --argjson max "$AP_REVIEWS_MAX" \
    --argjson auto_ok "$([ "$AP_MERGE_AUTO_ALLOWED" = 1 ] && echo true || echo false)" "$AP_ENTRY_OK"'
    .repos[$r] as $e
    | if $e == null then "ok ask 0 false"
      elif ($e | entry_ok($max)) then
        "ok \(if ($e.merge // "ask") == "auto" and ($auto_ok | not) then "ask" else ($e.merge // "ask") end) \($e.required_reviews // 0) \(if $e.trust_unprotected == true then "true" else "false" end)"
      else "unreadable ask 0 false" end' 2>/dev/null)"
  [ -n "$row" ] || row="unreadable ask 0 false"
  printf '%s\n' "$row"
}

ap_set() {
  ap_parse_target "$@"
  [ -n "$AP_SLUG" ] || ap_refuse "${AP_SLUG_ERR:-invalid_slug} — name the repo as owner/repo — nothing written"
  case " $AP_KEYS " in *" $AP_KEY "*) ;; *) ap_refuse "unknown_key '${AP_KEY}' (known: $AP_KEYS) — nothing written" ;; esac
  case "$AP_BY" in setup|studio|owner) ;; *) ap_refuse "unknown_by '${AP_BY}' (setup|studio|owner) — nothing written" ;; esac
  local newv
  case "$AP_KEY" in
    merge)
      case "$AP_VALUE" in never|ask) newv="\"$AP_VALUE\"" ;;
        auto) [ "$AP_MERGE_AUTO_ALLOWED" = 1 ] || ap_refuse "merge_auto_unavailable — $AP_MERGE_AUTO_BLOCKED_BY — nothing written"; newv='"auto"' ;;
        *) ap_refuse "invalid_value merge='$AP_VALUE' (never|ask|auto) — nothing written" ;; esac ;;
    required_reviews)
      case "$AP_VALUE" in 0|[1-9]|[1-9][0-9]) [ "$AP_VALUE" -le "$AP_REVIEWS_MAX" ] ;; *) false ;; esac \
        || ap_refuse "invalid_value required_reviews='$AP_VALUE' (an integer 0..$AP_REVIEWS_MAX) — nothing written"
      newv="$AP_VALUE" ;;
    trust_unprotected)
      case "$AP_VALUE" in true|false) newv="$AP_VALUE" ;; *) ap_refuse "invalid_value trust_unprotected='$AP_VALUE' (true|false) — nothing written" ;; esac ;;
  esac

  local d f lock log i old new tmp had=0 backup="" canon sha ts line
  d="$(ap_dir)" || ap_refuse "home_unset — HOME is not set, so there is no user-scope profile — nothing written"
  f="$d/automation.json"; lock="$d/automation.lock"; log="$d/automation-log.jsonl"
  [ -d "$d" ] || { mkdir -p "$d" 2>/dev/null && chmod 700 "$d" 2>/dev/null; }
  [ -d "$d" ] || ap_refuse "profile_dir_unwritable — cannot create $d — nothing written"
  i=0
  until ( set -C; : > "$lock" ) 2>/dev/null; do
    i=$((i + 1)); [ "$i" -lt 50 ] || ap_refuse "profile_locked — another writer holds $lock (remove it only if no writer is running) — nothing written"
    sleep 0.1
  done
  AP_LOCK="$lock"
  trap 'rm -f "$AP_LOCK" 2>/dev/null' EXIT

  ap_load
  case "$AP_STATE" in
    absent) AP_FILE_JSON='{"schema_version":1,"repos":{}}' ;;
    ok) had=1 ;;
    *) ap_refuse "profile_$AP_STATE —$f is not a schema_version $AP_SCHEMA profile; fix or move it aside, then retry — nothing written" ;;
  esac
  old="$(printf '%s' "$AP_FILE_JSON" | "$JQ" -c --arg r "$AP_SLUG" --arg k "$AP_KEY" 'if (.repos[$r] | type) == "object" and (.repos[$r] | has($k)) then .repos[$r][$k] else null end')"
  if [ "$old" = "$newv" ]; then
    "$JQ" -n -c --arg r "$AP_SLUG" --arg k "$AP_KEY" --argjson v "$newv" --arg by "$AP_BY" '{ok: true, changed: false, repo: $r, key: $k, old: $v, new: $v, by: $by}'
    return 0
  fi
  new="$(printf '%s' "$AP_FILE_JSON" | "$JQ" -S --arg r "$AP_SLUG" --arg k "$AP_KEY" --argjson v "$newv" '.repos[$r] = ((.repos[$r] // {}) + {($k): $v})')" \
    || ap_refuse "write_failed — could not build the new profile — nothing written"
  if [ "$had" = 1 ]; then backup="$(mktemp "$d/.automation.json.bak.XXXXXX")" && cp -p "$f" "$backup" || ap_refuse "write_failed — could not back up $f — nothing written"; fi
  tmp="$(mktemp "$d/.automation.json.XXXXXX")" || ap_refuse "write_failed — no temp file in $d — nothing written"
  printf '%s\n' "$new" > "$tmp" && chmod 600 "$tmp" && mv -f "$tmp" "$f" \
    || { rm -f "$tmp" "$backup"; ap_refuse "write_failed — could not replace $f — nothing written"; }
  AP_FILE_JSON="$(printf '%s' "$new" | "$JQ" -c .)"
  canon="$(ap_entry_canon "$AP_SLUG")"; sha="$(ap_sha "$canon")"
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  line="$("$JQ" -n -c -S --arg ts "$ts" --arg r "$AP_SLUG" --arg k "$AP_KEY" --argjson o "$old" --argjson n "$newv" --arg by "$AP_BY" --arg h "$sha" \
    '{ts: $ts, repo: $r, key: $k, old: $o, new: $n, by: $by, entry_sha256: $h}')"
  if ! { [ -n "$line" ] && printf '%s\n' "$line" >> "$log"; }; then
    # every change is logged, or it does not happen: put the previous profile back
    if [ "$had" = 1 ]; then mv -f "$backup" "$f"; else rm -f "$f"; fi
    ap_refuse "log_write_failed — could not append to $log; the profile was restored — nothing written"
  fi
  [ -z "$backup" ] || rm -f "$backup"
  chmod 600 "$log" 2>/dev/null
  "$JQ" -n -c --arg r "$AP_SLUG" --arg k "$AP_KEY" --argjson o "$old" --argjson n "$newv" --arg by "$AP_BY" --arg ts "$ts" \
    '{ok: true, changed: true, repo: $r, key: $k, old: $o, new: $n, by: $by, ts: $ts}'
}

command -v "$JQ" >/dev/null 2>&1 || { echo "automation-profile: jq is required" >&2; [ "${1:-}" = gate-read ] && { echo "unreadable ask 0 false"; exit 0; }; exit 2; }
sub="${1:-}"; [ "$#" -gt 0 ] && shift
case "$sub" in
  report) ap_report "$@" ;;
  get) ap_get "$@" ;;
  set) ap_set "$@" ;;
  gate-read) ap_gate_read "$@" ;;
  # ap_dir prints the directory with no newline (it is also used inside $( )); the trailing echo ends the line
  path) [ "$#" = 0 ] || ap_usage; ap_dir || { echo "automation-profile: HOME is not set" >&2; exit 1; }; echo ;;
  -h|--help|"") ap_usage ;;
  *) echo "automation-profile: unknown subcommand '$sub' (report|get|set|gate-read|path)" >&2; exit 2 ;;
esac
