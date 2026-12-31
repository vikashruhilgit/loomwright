#!/usr/bin/env bash
# automation-profile.sh — the ONE reader/writer of the per-repo automation profile: how `/automate`
# behaves on a repo (merge by itself? continue after a merge? clean up without asking?), set by the
# owner through `/setup automate` (or Studio) and read by the driver, the merge gate and setup-status.
#
# WHERE IT LIVES — user scope only, keyed by repo slug:
#   <store>/automation.json   {"schema_version": 1, "repos": {"<owner>/<repo>": {<key>: <value>, …}}}
#   <store>/automation.log    one line per CHANGED key per `set`:
#                             `<utc ISO-8601 Z> <owner/repo> <key>: <old|unset> → <new> by <by>`
#   <store> resolves per call, first match wins:
#     1. $LOOMWRIGHT_AUTOMATION_PROFILE_DIR when non-empty (the test seam)
#     2. under HERMETIC_TEST_ENV=1: $HERMETIC_SHIM_DIR/automation; a HERMETIC_SHIM_DIR that is not a
#        directory makes the store UNAVAILABLE (never a fall-through to $HOME)
#     3. the harness's per-user loomwright config dir under $HOME (see ap_store_dir; an empty HOME
#        makes the store unavailable)
#   A repo-relative file (`.supervisor/config.json` or any other) is NEVER read for a profile key: a
#   cloned repo must not be able to grant itself auto-merge. The slug is the one resolve-egress-config.sh
#   prints (`REPO_SLUG=`), LOWERCASED (GitHub slugs are case-insensitive: Acme/Widgets and acme/widgets are
#   one repo); a `local:<name>` or empty slug is unresolvable here. An entry is found case-insensitively
#   (`set` writes a new entry under the lowercase slug and updates an existing one under its stored key);
#   two entries for one repo that differ only in case make the file malformed (fail toward safe).
#
# KEYS (fixed order; every key optional; absent ⇒ the default in brackets)
#   merge              never | ask | auto                      [ask]
#   after_merge        stop | continue                         [stop]
#   cleanup            ask | auto                              [ask]
#   required_reviews   integer 0..999                          [0]
#   trust_unprotected  true | false                            [false]
#   ignore_checks      JSON array of check names               [[]]   (stored, not yet read)
#   required_checks    JSON array of check names               [[]]   (stored, not yet read)
#   auto_gates         true | false                            [true] (stored, not yet read)
#   wave               on | off                                [on]
#   ci_gate            auto | local | affected                 [auto]
#   check_wait_max     integer seconds 0..86400                [3600]
#   risk_paths         JSON array of path patterns             [[]]   (the owner's risk policy — see below)
#   append_files       JSON array of repo-relative file paths  [[]]   (files many items append to — see below)
#   parallel           integer 0 or 2..10                      [0]    (lanes at once — see below)
#   `check_wait_max` is how long the `/automate` drain keeps waiting for a head's checks WHILE any check there is
#   still queued or running (review-heal-next-step.sh `--check-wait-max`; wait-for-checks.sh `--running-bound`). The
#   drain's own bound (`--check-wait-timeout`, 1800 s) still ends a wait where nothing runs (a required check that
#   never starts). 0, or any value not above that bound, turns the extension off. The 3600 s default is a proposal
#   the owner can change: run automate-2026-12-17-202218 (loomwright) needed 32-36 min after a push before its
#   aggregate `ci` check started, longer under load, and three finished lanes parked check_pending at 30 min.
#   `risk_paths` is the owner's per-repo RISK POLICY (owner decision R5, amended 2026-12-22): which changed paths
#   make a PR high-risk for the trusted merge gate (automate-helpers.sh gate-eval condition 6, which runs
#   `classify-risk.sh --owner-policy`; classify-risk.sh's header is the authority for how a pattern matches). `[]`
#   (the default) is NO policy: the built-in heuristic, byte-for-byte today's. A non-empty list replaces the
#   built-in path / keyword / size classes; trusted-root, protected-file, gate-config and `.agent/risk.json`
#   surfaces park whatever the list says. A pattern is 1-200 bytes of [A-Za-z0-9._/@+*?-], no leading `/`, no
#   `//`, no `.` or `..` segment; at most 100 patterns. OWNER-ONLY: set through `/setup automate` or Studio's Run
#   settings; `set` refuses it inside a run or lane process (LOOMWRIGHT_RUN_ID / LOOMWRIGHT_LANE_RUN_KIND /
#   LOOMWRIGHT_UNATTENDED non-empty), and no run, lane, Manager or hook code calls `set` for it
#   (test-automation-profile.sh pins both).
#   `append_files` names the files on this repo that many items APPEND to — a docs/contract index, a generated
#   manifest such as `capabilities.json` — so a per-PR `/automate --parallel N` run (`- wave_mode: off`) may start
#   two items that both declare one of them. The fill planner (automate-helpers.sh plan-waves, when its run file
#   records `wave_mode: off`), the lane scope re-gate (automate-lanes.sh lane-scope-check) and the lane's Supervisor
#   PRE-FLIGHT SYNC (supervisor-next-step.sh preflight-route, through automate-lanes.sh lane-append-files) leave a
#   listed file out of the overlap they compute; every other shared file still waits (`same_files`) or asks (AUT-OVERLAP). A
#   real conflict in a listed file surfaces when the second PR merges: the lane catch-up and lane-base-check re-pass
#   merge the new base into it, and a conflict there escalates to the owner; nothing force-resolves. Wave runs
#   never read it. An entry is an exact file path, 1-200 bytes of [A-Za-z0-9._/@+-], no leading or trailing `/`,
#   no `//`, no `.` or `..` segment; at most 100. OWNER-ONLY, like risk_paths.
#   `parallel` is the owner's per-project "lanes at once": how many lanes a NEW `/automate` run with no
#   `--parallel` flag runs, read through `automate-lanes.sh parallel-resolve` (the driver's one reader). It is
#   used only while `wave` is `off` (a per-PR run); under `wave: on` a run without `--parallel` stays
#   sequential, as before. `0` (the default) is no default: such a run is sequential, byte-for-byte today's. An
#   explicit `--parallel N` wins for that run only. 1 is refused: `--parallel 1` is single-lane mode, a different
#   mode, chosen per run. A LIVE run's count is changed with `automate-lanes.sh lane-parallel`, never here (a run
#   records its N once, in `## Run Config`). OWNER-ONLY, the same way as `risk_paths`.
#   A check name is a string with a non-space character and no control character. The three
#   "not yet read" keys are stored and reported; the drain, the gate and gate-auto.sh still read
#   .supervisor/config.json for them. `coordinator_model` and `cheap` are per-run choices, not keys.
#   `wave` is read once per `/automate --parallel N` run (N > 1), by its FIRST lane-create: `on` builds one
#   wave PR per wave (wave-build) and writes nothing; `off` is recorded on the parent's `## Run Config` as
#   `- wave_mode: off (source: profile)` and parks each lane on its own PR (skills/automate-loop/lanes.md
#   "Per-PR mode"). A run already started keeps its mode: no `wave_mode` line means wave mode.
#   `merge` is the ONE per-project merge setting ("merge automatically when everything is green"): `auto` sends
#   a sequential item's READY PR, and a single-lane or per-PR lane's (lane-create records `auto_merge: true` per
#   lane), through the trusted gate (automate-helpers.sh gate-eval, conditions 1-10); a wave PR stays the owner's.
#   `--auto-merge` overrides `ask` for one run; `never` beats the flag everywhere.
#   `ci_gate` is which check is the ONE source of truth for a head a wave-build made (rolling-pool plan item 5,
#   "check once": a wave's merged tree was tested by the full local `scripts/ci-local.sh` — 35–93 min a try on
#   run automate-2026-12-09-005520 — and then again by GitHub CI on the wave PR). Read per wave-build through
#   `ci-gate` below: `auto` ⇒ GitHub's required checks when the base has any, else the full local run;
#   `local` ⇒ always the full local run; `affected` ⇒ always `scripts/ci-local.sh --affected`.
#
# SUBCOMMANDS
#   get <repo_root> [<key> [--value]]
#       No key: one `<key>: <value> (source: profile|default)` line per key, in the order above.
#       <key>: that key's line only. <key> --value: the bare value (the form scripts read).
#       The three not-yet-read keys' lines end ` (not yet read: …)`. Exit 0 (2 on a usage error).
#       FAIL TOWARD SAFE: when the store file is malformed (not one JSON object, schema_version not 1,
#       .repos or this repo's entry not an object, unreadable), when this repo's entry holds an
#       invalid value or an unknown key, when the slug does not resolve to owner/repo, or when the
#       store is unavailable, EVERY key reads its default (source: default) and ONE advisory line is
#       printed — `automation_profile_malformed — …`, `automation_profile_invalid_value <key> — …`,
#       `automation_profile_no_slug — …` or `automation_profile_store_unavailable — …`. It goes first
#       on stdout, or to stderr in the --value form (so stdout stays the bare value). A missing file
#       or no entry for the repo is not an advisory: an unset repo just reads its defaults.
#   get --json [<repo_root>]
#       The same resolve as `get` (default <repo_root>: the cwd), as ONE JSON object on stdout — the
#       form a host reads (the cockpit report `automation-profile.get`, docs/cockpit.json):
#       {"schema_version": 1, "repo": "<owner/repo>"|null, "advisory": "<the one advisory line>"|null,
#        "keys": {"<key>": {"value": <typed>, "source": "profile"|"default", "not_yet_read": true|false}, …}}
#       one entry per key in the order above, each value typed (number, boolean, array or string).
#       Same fail-toward-safe defaults and advisory text; never writes; exit 0 (2 on a usage error). A
#       built-in default that fails its own rule (a plugin bug, never a stored value) ⇒ ONE
#       {"schema_version":1,"error":"the default for <key> is invalid"} on stdout, a line naming the key on
#       stderr, exit 1.
#       jq unavailable ⇒ the constant object {"schema_version":1,"error":"jq unavailable"}, exit 0.
#   set <repo_root> <key>=<value>… --by setup|studio|owner
#   set --key <key> --value <value> [--key <key> --value <value>]… --by setup|studio|owner
#       A first argument that begins with `-` makes the repo root the cwd (`.`). A `--key <key>
#       --value <value>` pair is one <key>=<value> (validated and refused the same way, so a bad
#       key or value is exit 1, never 2); a --value with no --key before it, a --key not followed by
#       its --value, or a --key with nothing after it is a usage error. The two forms may be mixed.
#       Values: the enum words, a decimal integer, true|false, or a JSON array for the two check lists.
#       Every argument is validated before anything is read or written. A refusal prints ONE stderr
#       line `automation_profile_refused <key|--by|slug|store> — <why>`, exits 1 and writes nothing
#       (automation.json and automation.log stay byte-identical): an unknown key, an invalid value, a
#       key given twice, a missing or unknown --by, an unresolvable slug, an unavailable store, a
#       store file that is malformed / a symlink / not a regular file (never overwritten or
#       repaired), a held writer lock, and a result that would leave this repo's entry invalid (an
#       invalid value or unknown key already stored and not repaired by this set:
#       `automation_profile_refused <key> — entry still invalid: …`). A valid set keeps every other
#       repo's entry and every other key of this repo, writes a temp file in the store directory and `mv`s it over the target,
#       then appends one log line per CHANGED key and prints one stdout line per changed key
#       (`automation_profile_set: <slug> <key>: <old|unset> → <new>`). A set that changes nothing
#       writes nothing, logs nothing and prints `automation_profile_set: no-op — …`. Writers
#       serialise on an O_EXCL lock file in the store directory. Usage errors exit 2.
#   warn <repo_root> [--offline]
#       Advisory for `/setup` status: ONE stdout line `automation_profile_warn <state> — <detail>`,
#       exit 0 (2 on a usage error). <state>:
#         unprotected_auto_merge  merge reads `auto`, no required checks take effect (neither a valid
#                                 `.supervisor/config.json` `required_checks` — the key the drain and
#                                 the gate read — nor a required list from the base branch's
#                                 protection), and the base has no enforceable protection (classic
#                                 404 "Branch not protected", or GitHub's paid-plan refusal)
#         none                    merge is not `auto`, or a required list / protection exists
#         unknown                 the protection could not be read (--offline, no gh, a non-github.com
#                                 origin, an unresolved base, any other failed read)
#       The profile's own `required_checks` NEVER counts (stored, not yet read). The protection read
#       is drain-gh-read.sh `required-checks` (classic ∪ rulesets), with LOOMWRIGHT_GH_BIN as the gh
#       binary seam; the base is resolve-base-branch.sh's answer. --offline makes no network read.
#   ci-gate <repo_root> [--base <branch>]
#       Which check is the ONE source of truth for a head wave-build made (the `ci_gate` key). ONE stdout
#       line, exit 0 (2 on a usage error):
#         ci_gate github — <why>     the base requires status checks: GitHub CI on the wave PR is the gate,
#                                    and only the cheap local checks run (`scripts/ci-local.sh --early`)
#         ci_gate local — <why>      the full local CI runs (`scripts/ci-local.sh`)
#         ci_gate affected — <why>   the owner chose `scripts/ci-local.sh --affected`
#       `local` / `affected` from the profile ⇒ that line, no network read. `auto` (the default, and what a
#       profile advisory reads as) ⇒ drain-gh-read.sh `required-checks` (classic ∪ rulesets) for <base>
#       (default: resolve-base-branch.sh): one or more required contexts ⇒ github, the line naming them;
#       an empty list, no protection, a non-github.com origin, no gh, an unresolved base or ANY failed read ⇒
#       local, the line naming why. FAIL TOWARD THE FULL GATE: doubt never reads github, and a caller reads
#       an empty or unparseable answer as local. Honest limit: it reads what the base REQUIRES, not whether
#       the PR's CI will run every gate the local suite has (on this repo the required `ci` job is the full
#       suite plus the static gates, .github/workflows/ci.yml).
#
# Portability: bash 3.2 / BSD userland. jq is probed functionally (absent or broken ⇒ get/warn read
# defaults with an advisory, set refuses). Siblings are loaded from this script's own directory.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ME="automation-profile"
AP_KEYS="merge after_merge cleanup required_reviews trust_unprotected ignore_checks required_checks auto_gates wave ci_gate check_wait_max risk_paths append_files parallel"
# AP_OWNER_ONLY — keys `set` refuses inside a run or lane process (see risk_paths and parallel above)
AP_OWNER_ONLY="risk_paths append_files parallel"
AP_NOTE='(not yet read: the drain, gate and gate-auto read .supervisor/config.json for this key)'
AP_LOCK=""
TAB="$(printf '\t')"

usage_die() {
  printf '%s: usage error: %s\n' "$ME" "$1" >&2
  printf '%s: usage: automation-profile.sh get <repo_root> [<key> [--value]] | get --json [<repo_root>] | set <repo_root> <key>=<value>... --by setup|studio|owner | set --key <key> --value <value>... --by setup|studio|owner | warn <repo_root> [--offline] | ci-gate <repo_root> [--base <branch>]\n' "$ME" >&2
  exit 2
}

# The value rules, once, in jq — `get` validates a stored entry and `set` a new value with them.
AP_JQ_DEFS='
def ap_keys: ["merge","after_merge","cleanup","required_reviews","trust_unprotected","ignore_checks","required_checks","auto_gates","wave","ci_gate","check_wait_max","risk_paths","append_files","parallel"];
def ap_is_key($k): ap_keys | any(. == $k);
def ap_name_ok: type == "string" and test("\\S") and (explode | any(.[]; . < 32 or . == 127) | not);
def ap_pattern_ok: type == "string" and test("^[A-Za-z0-9._/@+*?-]{1,200}$") and (test("^/|//|(^|/)\\.\\.?(/|$)") | not);
def ap_file_ok: type == "string" and test("^[A-Za-z0-9._/@+-]{1,200}$") and (test("^/|/$|//|(^|/)\\.\\.?(/|$)") | not);
def ap_valid($k):
  if $k == "merge" then . == "never" or . == "ask" or . == "auto"
  elif $k == "after_merge" then . == "stop" or . == "continue"
  elif $k == "cleanup" then . == "ask" or . == "auto"
  elif $k == "wave" then . == "on" or . == "off"
  elif $k == "ci_gate" then . == "auto" or . == "local" or . == "affected"
  elif $k == "required_reviews" then type == "number" and . == floor and . >= 0 and . <= 999
  elif $k == "check_wait_max" then type == "number" and . == floor and . >= 0 and . <= 86400
  elif $k == "parallel" then type == "number" and . == floor and (. == 0 or (. >= 2 and . <= 10))
  elif $k == "trust_unprotected" or $k == "auto_gates" then type == "boolean"
  elif $k == "ignore_checks" or $k == "required_checks" then type == "array" and all(.[]; ap_name_ok)
  elif $k == "risk_paths" then type == "array" and length <= 100 and all(.[]; ap_pattern_ok)
  elif $k == "append_files" then type == "array" and length <= 100 and all(.[]; ap_file_ok)
  else false end;
def ap_text: if type == "string" then . else tojson end;
# ap_bad — on an entry object: one `<key>\t<why>` string per invalid value or unknown key (empty when valid).
def ap_bad: . as $e
  | [ap_keys[] as $k | select(($e | has($k)) and ($e[$k] | ap_valid($k) | not))
      | "\($k)\t\($e[$k] | tojson | .[0:80]) is not a valid \($k)"]
    + [$e | keys_unsorted[] | select(ap_is_key(.) | not)
      | "\(tojson | .[0:80])\tnot a profile key"];
# ap_entry_keys($s) — on the store document: the .repos keys naming slug $s (already lowercase), any case.
def ap_entry_keys($s): [.repos | keys_unsorted[] | select(ascii_downcase == $s)];
'

ap_is_key() { case " $AP_KEYS " in *" $1 "*) return 0 ;; esac; return 1; }

ap_default() {
  case "$1" in
    merge|cleanup) printf 'ask' ;;
    after_merge) printf 'stop' ;;
    required_reviews) printf '0' ;;
    trust_unprotected) printf 'false' ;;
    ignore_checks|required_checks|risk_paths|append_files) printf '[]' ;;
    auto_gates) printf 'true' ;;
    wave) printf 'on' ;;
    ci_gate) printf 'auto' ;;
    check_wait_max) printf '3600' ;;
    parallel) printf '0' ;;
  esac
}

jq_works() {
  command -v jq >/dev/null 2>&1 || return 1
  printf '{}' | jq -e . >/dev/null 2>&1
}

# one_line <text> — control characters (newlines included) shown as `?`, capped: one safe line.
one_line() { printf '%s' "$1" | tr '\000-\037\177' '?' | cut -c1-160; }

# ap_store_dir — the store directory (see the header); returns 1 when the store is unavailable.
ap_store_dir() {
  if [ -n "${LOOMWRIGHT_AUTOMATION_PROFILE_DIR:-}" ]; then printf '%s' "$LOOMWRIGHT_AUTOMATION_PROFILE_DIR"; return 0; fi
  if [ "${HERMETIC_TEST_ENV:-}" = 1 ]; then
    [ -n "${HERMETIC_SHIM_DIR:-}" ] && [ -d "$HERMETIC_SHIM_DIR" ] || return 1
    printf '%s' "$HERMETIC_SHIM_DIR/automation"; return 0
  fi
  [ -n "${HOME:-}" ] || return 1
  printf '%s' "$HOME/.claude/loomwright"
}

# ap_slug <root> — prints resolve-egress-config.sh's REPO_SLUG for <root>, lowercased (possibly `local:…` or empty).
ap_slug() {
  [ -d "$1" ] || return 0
  ( cd "$1" 2>/dev/null && bash "$HERE/resolve-egress-config.sh" 2>/dev/null </dev/null ) | sed -n 's/^REPO_SLUG=//p' | head -n 1 \
    | tr '[:upper:]' '[:lower:]'
}

ap_slug_ok() { [[ "$1" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; }

# ap_classify <file> <slug> — sets AP_STATE (absent | malformed | invalid | ok), AP_WHY, AP_BADKEY,
# AP_ENTRY (this repo's entry as compact JSON when ok) and AP_EKEY (the stored .repos key that names <slug>,
# any case; <slug> itself when there is none). Never writes.
ap_classify() {
  local f="$1" s="$2" out st a b c
  AP_STATE=absent; AP_WHY=""; AP_BADKEY=""; AP_ENTRY='{}'; AP_EKEY="$2"
  if [ ! -e "$f" ] && [ ! -L "$f" ]; then return 0; fi
  if [ ! -f "$f" ] || [ ! -r "$f" ]; then AP_STATE=malformed; AP_WHY="not a readable regular file"; return 0; fi
  if ! jq_works; then AP_STATE=malformed; AP_WHY="jq is unavailable, so the file cannot be read"; return 0; fi
  out="$(jq -rs --arg s "$s" "$AP_JQ_DEFS"'
    if length != 1 or (.[0] | type) != "object" then "malformed\tnot exactly one JSON object"
    else .[0] as $d
    | if $d.schema_version != 1 then "malformed\tschema_version is not 1"
      elif ($d.repos | type) != "object" then "malformed\t.repos is not an object"
      else ($d | ap_entry_keys($s)) as $ks
      | if ($ks | length) == 0 then "absent\t"
      elif ($ks | length) > 1 then "malformed\t\($ks | length) entries name \($s) (differing only in case)"
      elif ($d.repos[$ks[0]] | type) != "object" then "malformed\tthe entry for \($ks[0]) is not an object"
      else $d.repos[$ks[0]] as $e
      | ($e | ap_bad) as $bad
      | if ($bad | length) > 0 then "invalid\t\($bad[0])\t\($ks[0])" else "ok\t\($e | tojson)\t\($ks[0])" end
      end
      end
    end' "$f" 2>/dev/null)" || { AP_STATE=malformed; AP_WHY="not valid JSON"; return 0; }
  IFS="$TAB" read -r st a b c <<EOF
$out
EOF
  case "$st" in
    absent) AP_STATE=absent ;;
    ok) AP_STATE=ok; AP_ENTRY="$a"; AP_EKEY="$b" ;;
    invalid) AP_STATE=invalid; AP_BADKEY="$a"; AP_WHY="$b"; AP_EKEY="$c" ;;
    malformed) AP_STATE=malformed; AP_WHY="$a" ;;
    *) AP_STATE=malformed; AP_WHY="not valid JSON" ;;
  esac
}

# ap_resolve <root> — the effective profile. Sets AP_SLUG, AP_FILE, AP_STATE (absent | ok | malformed |
# invalid | no_slug | unavailable), AP_ENTRY (only ever non-empty when ok) and AP_ADVISORY (one line,
# empty when there is nothing to say).
ap_resolve() {
  local root="$1" dir
  AP_SLUG="$(ap_slug "$root")"; AP_FILE=""; AP_ENTRY='{}'; AP_ADVISORY=""; AP_WHY=""; AP_BADKEY=""
  if ! dir="$(ap_store_dir)"; then
    AP_STATE=unavailable
    AP_ADVISORY="automation_profile_store_unavailable — no profile store (HOME is empty, or HERMETIC_TEST_ENV=1 without a shim dir); every key reads its default"
    return 0
  fi
  if [ -e "$dir" ] && [ ! -d "$dir" ]; then
    AP_STATE=unavailable
    AP_ADVISORY="automation_profile_store_unavailable — $(one_line "$dir") is not a directory; every key reads its default"
    return 0
  fi
  AP_FILE="$dir/automation.json"
  if ! ap_slug_ok "$AP_SLUG"; then
    AP_STATE=no_slug
    AP_ADVISORY="automation_profile_no_slug — $(one_line "$root") has no origin that resolves to owner/repo (slug: ${AP_SLUG:-none}); every key reads its default"
    return 0
  fi
  ap_classify "$AP_FILE" "$AP_SLUG"
  case "$AP_STATE" in
    malformed)
      AP_ADVISORY="automation_profile_malformed — $AP_FILE: $AP_WHY; every key reads its default" ;;
    invalid)
      AP_ADVISORY="automation_profile_invalid_value $AP_BADKEY — $AP_WHY in $AP_FILE (repo $AP_SLUG); every key reads its default"
      AP_ENTRY='{}' ;;
  esac
}

# ap_value <key> [--json] — prints `<value>\t<source>` from the resolved entry (defaults unless AP_STATE is
# ok). The value is its text form (a string bare, anything else as JSON); --json: compact typed JSON.
# A built-in default that fails its own rule (a plugin bug) is never printed as "": --json says so on
# stderr, naming the key, and returns 1.
ap_value() {
  local k="$1" f=ap_text v
  [ "${2:-}" != --json ] || f=tojson
  if [ "$AP_STATE" = ok ]; then
    v="$(printf '%s' "$AP_ENTRY" | jq -r --arg k "$k" "$AP_JQ_DEFS"'if has($k) then .[$k] | '"$f"' else empty end' 2>/dev/null)"
    if [ -n "$v" ]; then printf '%s\tprofile' "$v"; return 0; fi
  fi
  v="$(ap_default "$k")"
  if [ "$f" != ap_text ]; then
    v="$(ap_value_json "$k" "$v")" || { printf '%s: internal error: the default for %s fails its own rule (%s)\n' "$ME" "$k" "$(ap_value_rule "$k")" >&2; return 1; }
  fi
  printf '%s\tdefault' "$v"
}

# ap_not_yet_read <key> — 0 for the keys that are stored and reported but not yet read (see KEYS).
ap_not_yet_read() { case "$1" in ignore_checks|required_checks|auto_gates) return 0 ;; esac; return 1; }

ap_line() {
  local k="$1" vs v src
  vs="$(ap_value "$k")"; v="${vs%"$TAB"*}"; src="${vs##*"$TAB"}"
  if ap_not_yet_read "$k"; then printf '%s: %s (source: %s) %s\n' "$k" "$v" "$src" "$AP_NOTE"
  else printf '%s: %s (source: %s)\n' "$k" "$v" "$src"; fi
}

# cmd_get_json [<repo_root>] — `get --json`: the resolved profile as ONE JSON object (see SUBCOMMANDS).
# Every value enters the document through --arg / --argjson, never a shell-built JSON string.
cmd_get_json() {
  local root="." keys='{}' k vs nyr repo adv
  [ $# -le 1 ] || usage_die "get --json takes at most one <repo_root>"
  [ $# -eq 0 ] || root="$1"
  if ! jq_works; then printf '{"schema_version":1,"error":"jq unavailable"}\n'; return 0; fi
  ap_resolve "$root"
  for k in $AP_KEYS; do
    vs="$(ap_value "$k" --json)" || { printf '{"schema_version":1,"error":"the default for %s is invalid"}\n' "$k"; return 1; }
    nyr=false; ! ap_not_yet_read "$k" || nyr=true
    keys="$(printf '%s' "$keys" | jq -c --arg k "$k" --argjson v "${vs%"$TAB"*}" --arg s "${vs##*"$TAB"}" --argjson n "$nyr" \
      '. + {($k): {value: $v, source: $s, not_yet_read: $n}}')" \
      || { printf '{"schema_version":1,"error":"the profile could not be encoded"}\n'; return 0; }
  done
  repo=""; ! ap_slug_ok "$AP_SLUG" || repo="$AP_SLUG"
  adv="$AP_ADVISORY"
  jq -n --arg repo "$repo" --arg adv "$adv" --argjson keys "$keys" \
    '{schema_version: 1, repo: (if $repo == "" then null else $repo end), advisory: (if $adv == "" then null else $adv end), keys: $keys}'
}

cmd_get() {
  local root="" key="" bare=0 k vs
  [ $# -ge 1 ] || usage_die "get needs <repo_root>"
  [ "$1" != --json ] || { shift; cmd_get_json "$@"; return; }
  root="$1"; shift
  if [ $# -ge 1 ]; then key="$1"; shift; ap_is_key "$key" || usage_die "unknown key: $(one_line "$key") (keys: $AP_KEYS)"; fi
  if [ $# -ge 1 ]; then [ "$1" = --value ] || usage_die "unknown argument: $(one_line "$1")"; bare=1; shift; fi
  [ $# -eq 0 ] || usage_die "too many arguments"
  ap_resolve "$root"
  if [ "$bare" -eq 1 ]; then
    [ -z "$AP_ADVISORY" ] || printf '%s\n' "$AP_ADVISORY" >&2
    vs="$(ap_value "$key")"; printf '%s\n' "${vs%"$TAB"*}"
    return 0
  fi
  [ -z "$AP_ADVISORY" ] || printf '%s\n' "$AP_ADVISORY"
  if [ -n "$key" ]; then ap_line "$key"; return 0; fi
  for k in $AP_KEYS; do ap_line "$k"; done
  return 0
}

# ap_in_run — 0 when this process runs inside an /automate run or lane (the env a lane, phase or auto-resumed
# coordinator is launched with); sets AP_RUN_WHY to the variable that says so.
ap_in_run() {
  local v
  for v in LOOMWRIGHT_RUN_ID LOOMWRIGHT_LANE_RUN_KIND LOOMWRIGHT_UNATTENDED; do
    if [ -n "${!v:-}" ]; then AP_RUN_WHY="$v is set"; return 0; fi
  done
  return 1
}

refuse() { printf 'automation_profile_refused %s — %s\n' "$1" "$2" >&2; exit 1; }

ap_unlock() { [ -z "$AP_LOCK" ] || rm -f "$AP_LOCK" 2>/dev/null; AP_LOCK=""; }

# ap_value_json <key> <raw> — the JSON for a `set` value, or nothing (return 1) when it is not valid.
ap_value_json() {
  local k="$1" raw="$2" j
  case "$k" in
    merge|after_merge|cleanup|wave|ci_gate) j="$(jq -cn --arg v "$raw" '$v')" || return 1 ;;
    required_reviews) [[ "$raw" =~ ^(0|[1-9][0-9]{0,2})$ ]] || return 1; j="$raw" ;;
    check_wait_max) [[ "$raw" =~ ^(0|[1-9][0-9]{0,4})$ ]] || return 1; j="$raw" ;;
    parallel) [[ "$raw" =~ ^(0|[2-9]|10)$ ]] || return 1; j="$raw" ;;
    trust_unprotected|auto_gates) case "$raw" in true|false) j="$raw" ;; *) return 1 ;; esac ;;
    ignore_checks|required_checks|risk_paths|append_files)
      j="$(printf '%s' "$raw" | jq -cs 'if length == 1 then .[0] else error("not one JSON value") end' 2>/dev/null)" || return 1 ;;
    *) return 1 ;;
  esac
  printf '%s' "$j" | jq -e --arg k "$k" "$AP_JQ_DEFS"'ap_valid($k)' >/dev/null 2>&1 || return 1
  printf '%s' "$j"
}

cmd_set() {
  local root="" by="" by_given=0 patch='{}' arg k raw j seen=" " dir slug f lock tries cur new changes ts line
  [ $# -ge 1 ] || usage_die "set needs <repo_root>"
  # a first argument that is a flag (`set --key … --value … --by …`, the host form) ⇒ the root is the cwd
  case "$1" in -*) root="." ;; *) root="$1"; shift ;; esac
  jq_works || refuse store "jq is unavailable or broken, so nothing can be validated or written"
  local pairs=0 pk="" pk_open=0 width
  while [ $# -gt 0 ]; do
    arg="$1"; width=1
    # a --key pair is only ever completed by the very next --value
    if [ "$pk_open" -eq 1 ] && [ "$arg" != --value ]; then
      usage_die "--key $(one_line "$pk") must be followed by --value <value>"
    fi
    case "$arg" in
      --by) [ $# -ge 2 ] || refuse --by "--by needs a value (setup|studio|owner)"; by="$2"; by_given=1; shift 2; continue ;;
      --by=*) by="${arg#--by=}"; by_given=1; shift; continue ;;
      --key) [ $# -ge 2 ] || usage_die "--key needs a <key> and then --value <value>"; pk="$2"; pk_open=1; shift 2; continue ;;
      --value)
        [ "$pk_open" -eq 1 ] || usage_die "--value needs a --key <key> right before it"
        [ $# -ge 2 ] || usage_die "--value needs a <value>"
        k="$pk"; raw="$2"; pk_open=0; width=2 ;;
      -*) usage_die "unknown flag: $(one_line "$arg")" ;;
      *=*) k="${arg%%=*}"; raw="${arg#*=}" ;;
      *) refuse "$(one_line "$arg")" "not a <key>=<value> pair" ;;
    esac
    case "$k" in
      coordinator_model|cheap) refuse "$k" "not a profile key: it is a per-run choice, never stored (keys: $AP_KEYS)" ;;
    esac
    ap_is_key "$k" || refuse "$(one_line "$k")" "not a profile key (keys: $AP_KEYS)"
    case " $AP_OWNER_ONLY " in
      *" $k "*) ap_in_run && refuse "$k" "owner-only: this process runs inside an /automate run or lane ($AP_RUN_WHY); the owner sets $k through /setup automate or Studio's Run settings" ;;
    esac
    case "$seen" in *" $k "*) refuse "$k" "given twice in one set" ;; esac
    seen="$seen$k "
    j="$(ap_value_json "$k" "$raw")" || refuse "$k" "invalid value $(one_line "$raw") ($(ap_value_rule "$k"))"
    patch="$(printf '%s' "$patch" | jq -c --arg k "$k" --argjson v "$j" '.[$k] = $v')" || refuse "$k" "could not be encoded"
    pairs=$((pairs + 1))
    shift "$width"
  done
  [ "$pk_open" -eq 0 ] || usage_die "--key $(one_line "$pk") has no --value"
  [ "$pairs" -gt 0 ] || usage_die "set needs at least one <key>=<value>"
  [ "$by_given" -eq 1 ] || refuse --by "missing: name who sets this (setup|studio|owner)"
  case "$by" in setup|studio|owner) ;; *) refuse --by "$(one_line "$by") is not one of setup|studio|owner" ;; esac
  dir="$(ap_store_dir)" || refuse store "no profile store (HOME is empty, or HERMETIC_TEST_ENV=1 without a shim dir)"
  slug="$(ap_slug "$root")"
  ap_slug_ok "$slug" || refuse slug "$(one_line "$root") has no origin that resolves to owner/repo (slug: ${slug:-none})"
  f="$dir/automation.json"
  if [ -e "$dir" ] && [ ! -d "$dir" ]; then refuse store "$dir is not a directory"; fi
  ( umask 077; mkdir -p "$dir" ) 2>/dev/null || refuse store "cannot create $dir"
  lock="$dir/.automation.lock"; tries=0
  until ( set -C; : > "$lock" ) 2>/dev/null; do
    tries=$((tries + 1))
    [ "$tries" -lt 50 ] || refuse store "another writer holds $lock (remove it if no set is running)"
    sleep 0.1
  done
  AP_LOCK="$lock"; trap 'ap_unlock' EXIT
  if [ -L "$f" ]; then ap_unlock; refuse store "$f is a symlink; set replaces files, so it is never written through a link"; fi
  ap_classify "$f" "$slug"
  case "$AP_STATE" in
    malformed) ap_unlock; refuse store "$f is malformed ($AP_WHY); set never overwrites or repairs it — fix or move it first" ;;
  esac
  if [ -e "$f" ]; then cur="$(jq -c . "$f")" || { ap_unlock; refuse store "$f could not be read"; }
  else cur='{"schema_version":1,"repos":{}}'; fi
  # the entry is written under the key it is stored with (any case), a new one under the lowercase slug
  local ekey="$AP_EKEY" bad
  new="$(printf '%s' "$cur" | jq -c --arg s "$ekey" --argjson p "$patch" '.repos[$s] = ((.repos[$s] // {}) + $p)')" \
    || { ap_unlock; refuse store "the new profile could not be built"; }
  # the result must be an entry `get` honours: a set over an invalid stored value or unknown key that it does
  # not repair is refused (else it would report success while every key still reads its default)
  bad="$(printf '%s' "$new" | jq -r --arg s "$ekey" "$AP_JQ_DEFS"'.repos[$s] | ap_bad | .[0] // empty' 2>/dev/null)" \
    || { ap_unlock; refuse store "the new profile could not be validated"; }
  if [ -n "$bad" ]; then
    ap_unlock; refuse "$(one_line "${bad%%"$TAB"*}")" "entry still invalid: $(one_line "${bad#*"$TAB"}") in $f (repo $ekey); give that key a valid value in the same set (an unknown key: edit the file)"
  fi
  changes="$(jq -rn --arg s "$ekey" --argjson old "$cur" --argjson p "$patch" "$AP_JQ_DEFS"'
    ($old.repos[$s] // {}) as $e
    | ap_keys[] as $k | select($p | has($k))
    | select(($e | has($k) | not) or $e[$k] != $p[$k])
    | "\($k)\t\(if $e | has($k) then $e[$k] | ap_text else "unset" end)\t\($p[$k] | ap_text)"')" \
    || { ap_unlock; refuse store "the change list could not be computed"; }
  if [ -z "$changes" ]; then
    ap_unlock
    printf 'automation_profile_set: no-op — %s already has %s\n' "$slug" "$(printf '%s' "$patch" | jq -r 'keys_unsorted | join(", ")')"
    return 0
  fi
  local tmp
  tmp="$(mktemp "$dir/.automation.json.XXXXXX" 2>/dev/null)" || { ap_unlock; refuse store "cannot create a temp file in $dir"; }
  if ! printf '%s' "$new" | jq . > "$tmp" 2>/dev/null || ! mv -f "$tmp" "$f" 2>/dev/null; then
    rm -f "$tmp" 2>/dev/null; ap_unlock; refuse store "the write to $f failed"
  fi
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  local log="$dir/automation.log" lk lo ln
  while IFS="$TAB" read -r lk lo ln; do
    [ -n "$lk" ] || continue
    line="$ts $slug $lk: $lo → $ln by $by"
    printf '%s\n' "$line" >> "$log" 2>/dev/null \
      || printf 'automation_profile_log_failed — %s was written but %s could not be appended\n' "$f" "$log" >&2
    printf 'automation_profile_set: %s %s: %s → %s\n' "$slug" "$lk" "$lo" "$ln"
  done <<EOF
$changes
EOF
  ap_unlock
  return 0
}

ap_value_rule() {
  case "$1" in
    merge) printf 'never|ask|auto' ;;
    after_merge) printf 'stop|continue' ;;
    cleanup) printf 'ask|auto' ;;
    wave) printf 'on|off' ;;
    ci_gate) printf 'auto|local|affected' ;;
    required_reviews) printf 'an integer 0..999' ;;
    check_wait_max) printf 'an integer 0..86400 (seconds)' ;;
    parallel) printf '0 (no default: a run without --parallel is sequential) or an integer 2..10 (lanes at once); 1 is single-lane mode, a per-run --parallel 1' ;;
    trust_unprotected|auto_gates) printf 'true|false' ;;
    ignore_checks|required_checks) printf 'a JSON array of check names, e.g. ["ci"]' ;;
    append_files) printf 'a JSON array of at most 100 repo-relative file paths, e.g. ["docs/ARCHITECTURE_CONTRACTS.md","capabilities.json"] (1-200 bytes of [A-Za-z0-9._/@+-] each; no leading or trailing /, no //, no . or .. segment)' ;;
    risk_paths) printf 'a JSON array of at most 100 path patterns, e.g. ["hooks/","scripts/guard-*"] (1-200 bytes of [A-Za-z0-9._/@+*?-] each; no leading /, no //, no . or .. segment)' ;;
  esac
}

# origin_is_github <root> — 0 when origin is a github.com remote (ssh or https form).
origin_is_github() {
  local u
  u="$(git -C "$1" remote get-url origin 2>/dev/null)" || return 1
  case "$u" in
    git@github.com:*|ssh://git@github.com/*|https://github.com/*|http://github.com/*|https://*@github.com/*) return 0 ;;
  esac
  return 1
}

cmd_warn() {
  local root offline=0 vs merge msrc cfg rcj gh base rd rc=0 err errf why
  [ $# -ge 1 ] || usage_die "warn needs <repo_root>"
  root="$1"; shift
  while [ $# -gt 0 ]; do
    case "$1" in --offline) offline=1; shift ;; *) usage_die "unknown argument: $(one_line "$1")" ;; esac
  done
  ap_resolve "$root"
  vs="$(ap_value merge)"; merge="${vs%"$TAB"*}"; msrc="${vs##*"$TAB"}"
  if [ "$merge" != auto ]; then
    printf 'automation_profile_warn none — merge: %s (source: %s); nothing merges by itself here\n' "$merge" "$msrc"
    return 0
  fi
  # The required_checks that take effect: the config key the drain and the gate read — never the
  # profile's own required_checks, which is stored but not yet read by either.
  cfg="$root/.supervisor/config.json"; rcj=""
  [ ! -f "$cfg" ] || rcj="$(jq -c '.required_checks' "$cfg" 2>/dev/null)"
  if [ -n "$rcj" ] && . "$HERE/required-checks-named.sh" 2>/dev/null \
     && printf '%s' "$rcj" | named_required_valid jq >/dev/null; then
    printf 'automation_profile_warn none — merge: auto, and required_checks in .supervisor/config.json takes effect\n'
    return 0
  fi
  if [ "$offline" -eq 1 ]; then
    printf 'automation_profile_warn unknown — merge: auto; the base branch protection is not read offline (re-run with --network)\n'
    return 0
  fi
  if ! ap_slug_ok "$AP_SLUG" || ! origin_is_github "$root"; then
    printf 'automation_profile_warn unknown — merge: auto; origin is not a github.com repo, so the protection was not read\n'
    return 0
  fi
  gh="${LOOMWRIGHT_GH_BIN:-gh}"
  if ! command -v "$gh" >/dev/null 2>&1; then
    printf 'automation_profile_warn unknown — merge: auto; no gh to read the base branch protection with\n'
    return 0
  fi
  base="$(bash "$HERE/resolve-base-branch.sh" --repo "$root" 2>/dev/null </dev/null)" || base=""
  if [ -z "$base" ]; then
    printf 'automation_profile_warn unknown — merge: auto; the base branch did not resolve (/setup base-branch)\n'
    return 0
  fi
  errf="$(mktemp 2>/dev/null)" || { printf 'automation_profile_warn unknown — merge: auto; mktemp failed\n'; return 0; }
  rd="$(GH="$gh" bash "$HERE/drain-gh-read.sh" required-checks "$AP_SLUG" "$base" </dev/null 2>"$errf")" || rc=$?
  err="$(cat "$errf" 2>/dev/null)"; rm -f "$errf"
  if [ "$rc" -eq 0 ]; then
    printf 'automation_profile_warn none — merge: auto, and %s has a readable protection\n' "$base"
    return 0
  fi
  case "$err" in
    *"ruleset read failed"*)
      printf 'automation_profile_warn unknown — merge: auto; the ruleset read for %s failed: %s\n' "$base" "$(one_line "$(printf '%s\n' "$err" | head -n 1)")"
      return 0 ;;
  esac
  . "$HERE/protection-paid-plan.sh" 2>/dev/null || protection_paid_plan_refusal() { return 1; }
  if protection_paid_plan_refusal "$rd $err"; then
    why="GitHub's paid-plan refusal (a private repo on GitHub Free cannot protect a branch)"
  else
    case "$rd $err" in
      *"Branch not protected"*) why="not protected (HTTP 404 Branch not protected)" ;;
      *'"message":"Not Found"'*|*"gh: Not Found (HTTP 404)"*)
        # the token cannot see the protection: nothing is known about it
        printf 'automation_profile_warn unknown — merge: auto; the protection of %s is not visible to this token (HTTP 404 Not Found)\n' "$base"
        return 0 ;;
      *"(HTTP 404)"*|*'"status":"404"'*)
        printf 'automation_profile_warn none — merge: auto; %s has a protection without required status checks\n' "$base"
        return 0 ;;
      *)
        printf 'automation_profile_warn unknown — merge: auto; the protection read for %s failed: %s\n' "$base" "$(one_line "$(printf '%s\n' "${err:-$rd}" | head -n 1)")"
        return 0 ;;
    esac
  fi
  printf 'automation_profile_warn unprotected_auto_merge — merge: auto with no required checks in effect, and %s has no enforceable protection: %s\n' "$base" "$why"
  return 0
}

# cmd_ci_gate <repo_root> [--base <branch>] — see `ci-gate` in the header.
cmd_ci_gate() {
  local root="" base="" vs v src gh rd errf err rc=0 list n
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --base) [ "$#" -ge 2 ] && [ -n "$2" ] || usage_die "--base needs a branch name"; base="$2"; shift 2 ;;
      -*) usage_die "unknown argument: $(one_line "$1")" ;;
      *) [ -z "$root" ] || usage_die "ci-gate takes one repo root"; root="$1"; shift ;;
    esac
  done
  [ -n "$root" ] || usage_die "ci-gate needs a repo root"
  ap_resolve "$root"
  vs="$(ap_value ci_gate)"; v="${vs%"$TAB"*}"; src="${vs##*"$TAB"}"
  case "$v" in
    local) printf 'ci_gate local — ci_gate: local (source: %s); the full local CI is the gate\n' "$src"; return 0 ;;
    affected) printf 'ci_gate affected — ci_gate: affected (source: %s); the tests the change touches run locally (scripts/ci-local.sh --affected)\n' "$src"; return 0 ;;
  esac
  local pre="ci_gate local — ci_gate: auto (source: $src)"
  [ -z "$AP_ADVISORY" ] || pre="$pre, profile advisory ($(one_line "${AP_ADVISORY%% —*}"))"
  if ! ap_slug_ok "$AP_SLUG" || ! origin_is_github "$root"; then
    printf '%s; origin is not a github.com repo, so no required check was read; the full local CI is the gate\n' "$pre"; return 0
  fi
  gh="${LOOMWRIGHT_GH_BIN:-gh}"
  command -v "$gh" >/dev/null 2>&1 || { printf '%s; no gh to read the base branch protection with; the full local CI is the gate\n' "$pre"; return 0; }
  [ -n "$base" ] || base="$(bash "$HERE/resolve-base-branch.sh" --repo "$root" 2>/dev/null </dev/null)" || base=""
  [ -n "$base" ] || { printf '%s; the base branch did not resolve (/setup base-branch); the full local CI is the gate\n' "$pre"; return 0; }
  errf="$(mktemp 2>/dev/null)" || { printf '%s; mktemp failed; the full local CI is the gate\n' "$pre"; return 0; }
  rd="$(GH="$gh" bash "$HERE/drain-gh-read.sh" required-checks "$AP_SLUG" "$base" --jq '(.contexts // []) | map(select(type == "string" and test("\\S"))) | unique | join(", ")' </dev/null 2>"$errf")" || rc=$?
  err="$(cat "$errf" 2>/dev/null)"; rm -f "$errf"
  if [ "$rc" -ne 0 ]; then
    case "$rd $err" in
      *"Branch not protected"*|*"Required status checks not enabled"*)
        printf '%s; %s requires no status checks, so GitHub CI does not gate its merges; the full local CI is the gate\n' "$pre" "$base" ;;
      *) printf '%s; the required checks of %s could not be read (%s); the full local CI is the gate\n' "$pre" "$base" "$(one_line "$(printf '%s\n' "${err:-$rd}" | sed '/^$/d' | head -n 1)")" ;;
    esac
    return 0
  fi
  list="$(printf '%s' "$rd" | head -n 1)"
  if [ -z "$list" ]; then
    printf '%s; %s requires no status checks, so GitHub CI does not gate its merges; the full local CI is the gate\n' "$pre" "$base"; return 0
  fi
  n="$(printf '%s' "$list" | awk -F', ' '{ print NF }')"
  printf 'ci_gate github — ci_gate: auto (source: %s); %s requires %s check(s) (%s), so the PR'"'"'s GitHub CI is the gate; only the cheap local checks run (scripts/ci-local.sh --early)\n' "$src" "$base" "$n" "$(one_line "$list")"
}

SUBCMD="${1:-}"
[ $# -gt 0 ] && shift
case "$SUBCMD" in
  get) cmd_get "$@" ;;
  set) cmd_set "$@" ;;
  warn) cmd_warn "$@" ;;
  ci-gate) cmd_ci_gate "$@" ;;
  -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  '') usage_die "missing subcommand" ;;
  *) usage_die "unknown subcommand: $(one_line "$SUBCMD")" ;;
esac
