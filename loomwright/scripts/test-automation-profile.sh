#!/usr/bin/env bash
# test-automation-profile.sh — self-test for automation-profile.sh, the per-repo automation profile
# reader/writer (get | set | warn over <store>/automation.json + <store>/automation.log).
#
# Runs against the REAL script and the REAL siblings it calls (resolve-egress-config.sh,
# resolve-base-branch.sh, drain-gh-read.sh and its libraries), in mktemp -d fixtures only. HOME is
# relocated to the fixture for the whole run, so the developer's real per-user profile store is never
# read or written; most cases use the LOOMWRIGHT_AUTOMATION_PROFILE_DIR seam, the HOME cases unset
# it and HERMETIC_TEST_ENV explicitly. The fixture repo's origin is https://github.com/owner/repo.git
# and is never contacted: `warn` reads protection through a scripted `gh` stub (LOOMWRIGHT_GH_BIN).
#
# Cases (each a function over a script path, so the mutation controls re-run the same check):
#   c_set_home        AC1: set every key with --by setup, HOME store ⇒ .schema_version 1 and the
#                     entry is exactly the given values (array / number / bool types kept)
#   c_set_refuses_run_keys  AC1: coordinator_model= / cheap= refused, nothing written
#   c_get_lines       AC2: full get = 10 lines in the fixed order with sources and the not-yet-read
#                     note; get <key> = that line only; get <key> --value = the bare value
#   c_get_unset       no file / no entry for the repo ⇒ every key default, no advisory, exit 0
#   c_malformed       AC3: not JSON / empty / schema_version 2 / .repos an array / entry a string ⇒
#                     defaults + exactly one `automation_profile_malformed —` line, exit 0
#   c_invalid_value   AC3: merge "yes", required_reviews -1 / 1.5 / "2", trust_unprotected "true",
#                     ignore_checks [""], an unknown key ⇒ defaults + exactly one
#                     `automation_profile_invalid_value <key> —` line; --value keeps stdout bare
#   c_no_slug         AC3: no origin (a `local:` slug), a non-git dir, a missing dir ⇒ defaults + one
#                     `automation_profile_no_slug —` line, exit 0
#   c_set_refusals    AC4: unknown key, invalid values, a key twice, --by bogus / missing, no slug ⇒
#                     exit 1, ONE stderr `automation_profile_refused <tok> —` line, json + log
#                     byte-identical (cksum)
#   c_atomic_merge    AC5: other repos and other keys kept, one log line per CHANGED key in the
#                     documented form, a no-op set logs nothing, no temp or lock file left behind
#   c_malformed_refused  AC5: a pre-existing malformed file (and a symlinked one) is refused by set,
#                     byte-identical
#   c_concurrent      eight parallel sets of eight keys ⇒ all eight stored, eight log lines
#   c_hermetic        AC21: HERMETIC_TEST_ENV=1 with no shim dir never reads (get) or writes (set) a
#                     planted HOME profile
#   c_repo_relative   AC20: `.supervisor/config.json` (flat keys AND a profile-shaped document) and
#                     `.supervisor/automation.json` planted, no user-scope entry ⇒ every key default
#   c_warn            AC16 reader: merge not auto ⇒ none with no read; config required_checks ⇒ none
#                     with no read; unprotected 404 / paid-plan 403 ⇒ unprotected_auto_merge; a
#                     readable list / "not enabled" 404 ⇒ none; 500 / Not Found ⇒ unknown;
#                     --offline ⇒ unknown with no read
#                     a failed ruleset read / no gh / an unresolved base / a non-github.com origin ⇒
#                     unknown (the last with no read)
#   c_warn_profile_checks  AC16: the profile's own required_checks never clears the warning
#   c_ci_gate         ci-gate: auto + required `ci` ⇒ github naming it; every doubt (no protection, not enabled,
#                     5xx, 404, ruleset fail, paid plan, no gh, non-github, no origin) ⇒ local naming why, never
#                     github; local/affected from the profile win with no read; --base; usage; ci_gate=github refused
#   c_store_not_dir   a store path that is a file ⇒ get defaults + `automation_profile_store_unavailable`,
#                     set refused; `--by=<who>` is accepted
#   c_usage           missing / unknown subcommand, unknown key on get ⇒ exit 2
#   c_set_invalid_entry  a stored invalid value (merge "yes") or unknown key: a set that does not repair it is
#                     refused `automation_profile_refused <key> — entry still invalid:`, json + log
#                     byte-identical (a no-op set too); a set that repairs it succeeds and get reads profile
#   c_slug_case       GitHub slugs are case-insensitive: origin Owner/Repo reads an owner/repo entry and
#                     origin owner/repo an Owner/Repo one; set updates the stored key in place (no second
#                     entry) and writes a new entry lowercase; two entries differing only in case ⇒ malformed
#   c_risk_paths_owner_only  risk_paths (the owner's risk policy, R5 amended 2026-12-22): a set inside a run or lane
#                     (LOOMWRIGHT_RUN_ID / LOOMWRIGHT_LANE_RUN_KIND / LOOMWRIGHT_UNATTENDED) is refused and writes
#                     nothing, while merge= in the same env still sets; a bad pattern (leading /, a .. segment, //,
#                     a space, an empty string, 101 entries, not an array) is refused; [] round-trips
#   c_append_files_owner_only  append_files (files many items append to; read only by a per-PR run's fill planner and
#                     scope re-gate): owner-only like risk_paths, exact file paths only, round-trips
#   c_no_append_writer  no plugin file outside the writer and the tests names an append_files set
#   c_parallel_owner_only  parallel (the owner's "lanes at once"): 0 and 2..10 set and round-trip as a number, 0 is
#                     the default; 1, 11, -1, 02, 2.5, abc are refused; a set inside a run or lane is refused and writes
#                     nothing, while merge= in the same env still sets
#   c_no_parallel_writer  no plugin file outside this script's own writer, the tests and the owner docs names a
#                     parallel set (`parallel=`, `--key parallel`): no run, lane, Manager or hook code sets it
#   c_no_risk_writer  no plugin file outside this script's own writer and the tests names a risk_paths set
#                     (`risk_paths=`, `--key risk_paths`): no run, lane, Manager or hook code sets the owner's policy
# Mutation controls (gated: non-empty + differs + bash -n, on a scratch copy beside copies of the
# siblings it loads from its own directory) — each must turn its case red.
# Exit 0 = all pass, 1 = any failure, 2 = fixture setup broken.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/automation-profile.sh"
SIBLINGS="resolve-egress-config.sh resolve-base-branch.sh drain-gh-read.sh required-checks-rulesets.sh required-checks-named.sh protection-paid-plan.sh"

pass=0; fail=0
ok() { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
no() { fail=$((fail+1)); printf '  FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; return 0; }
setup_fail() { printf '  SETUP BROKEN: %s\n' "$1" >&2; exit 2; }
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

[ -f "$SCRIPT" ] || setup_fail "automation-profile.sh not found at $SCRIPT"
for s in $SIBLINGS; do [ -f "$HERE/$s" ] || setup_fail "$s not found beside the script"; done
command -v jq >/dev/null 2>&1 || setup_fail "jq not on PATH"
command -v git >/dev/null 2>&1 || setup_fail "git not on PATH"

T="$(mktemp -d "${TMPDIR:-/tmp}/test-automation-profile.XXXXXX")" || setup_fail "mktemp"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME"
export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_ALLOW_PROTOCOL=none
unset LOOMWRIGHT_AUTOMATION_PROFILE_DIR LOOMWRIGHT_GH_BIN
# The store's place under HOME (automation-profile.sh ap_store_dir), named once.
HSTORE=".claude/loomwright"

# Fixture repos: R (origin github owner/repo, base main via config), R2 (origin github other/two),
# NOORIGIN (a git repo with no origin ⇒ `local:` slug), NOTGIT (a plain dir).
mkrepo() { git init -q "$1" && git -C "$1" commit -q --allow-empty -m init && { [ -z "${2:-}" ] || git -C "$1" remote add origin "$2"; }; }
R="$T/r"; R2="$T/r2"; NOORIGIN="$T/noorigin"; NOTGIT="$T/notgit"; RC="$T/rc"
mkrepo "$R" https://github.com/owner/repo.git || setup_fail "repo R"
mkrepo "$RC" https://github.com/Owner/Repo.git || setup_fail "repo RC"
mkrepo "$R2" git@github.com:other/two.git || setup_fail "repo R2"
mkrepo "$NOORIGIN" || setup_fail "repo NOORIGIN"
GL="$T/gl"; mkrepo "$GL" https://gitlab.example.com/grp/proj.git || setup_fail "repo GL"
mkdir -p "$NOTGIT" "$R/.supervisor"
printf '{"base_branch":"main"}\n' > "$R/.supervisor/config.json"

# gh stub: answers the two protection reads drain-gh-read.sh makes, per $T/gh.mode; logs each call.
mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
d="$(cd "$(dirname "$0")/.." && pwd)"
printf '%s\n' "$*" >> "$d/gh.calls"
mode="$(cat "$d/gh.mode" 2>/dev/null)"
case "$*" in
  *"/rules/branches/"*)
    [ "$mode" != rulesfail ] || { echo 'gh: Server Error (HTTP 500)' >&2; exit 1; }
    printf '[]\n'; exit 0 ;;
  *"repo view"*) exit 1 ;;
esac
case "$mode" in
  readable) printf '{"contexts":["ci"],"checks":[]}\n'; exit 0 ;;
  unprotected|rulesfail) printf '{"message":"Branch not protected","status":"404"}'; echo 'gh: Branch not protected (HTTP 404)' >&2; exit 1 ;;
  notenabled) printf '{"message":"Required status checks not enabled","status":"404"}'; echo 'gh: Required status checks not enabled (HTTP 404)' >&2; exit 1 ;;
  notfound) printf '{"message":"Not Found","status":"404"}'; echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
  paid) printf '{"message":"Upgrade to GitHub Pro or make this repository public to enable this feature.","status":"403"}'
        echo 'gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)' >&2; exit 1 ;;
  *) echo 'gh: Server Error (HTTP 500)' >&2; exit 1 ;;
esac
STUB
chmod +x "$T/bin/gh"
GHSTUB="$T/bin/gh"

# st <dir> — a fresh, empty store dir for one case.
st() { rm -rf "$T/st-$1"; mkdir -p "$T/st-$1"; printf '%s' "$T/st-$1"; }
# ap <script> <store> args… — run with the store seam (HERMETIC_TEST_ENV stays as the helper set it).
ap() { local s="$1" d="$2"; shift 2; LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$d" bash "$s" "$@"; }
sum() { if [ -e "$1" ]; then cksum < "$1"; else echo absent; fi; }
plant() { mkdir -p "$1"; printf '%s' "$2" > "$1/automation.json"; }
all_default() {   # all_default <output> — every key line reads its default
  local o="$1" kv
  for kv in "merge: ask" "after_merge: stop" "cleanup: ask" "required_reviews: 0" "trust_unprotected: false" \
            "ignore_checks: []" "required_checks: []" "auto_gates: true" "wave: on" "ci_gate: auto" "check_wait_max: 3600" "risk_paths: []" "append_files: []" "parallel: 0"; do
    grep -qxF -- "$kv (source: default)" <<<"$o" && continue
    grep -q -- "^$(printf '%s' "$kv" | sed 's/[][]/\\&/g') (source: default) (not yet read: " <<<"$o" && continue
    echo "missing default line: $kv"; return 1
  done
  [ "$(printf '%s\n' "$o" | grep -c '(source: profile)')" = 0 ] || { echo "a profile source survived"; return 1; }
}

FULL_SET=(merge=auto after_merge=continue cleanup=auto required_reviews=2 trust_unprotected=true auto_gates=false 'ignore_checks=["deploy-preview"]' 'required_checks=["ci"]' wave=off ci_gate=affected check_wait_max=5400 'risk_paths=["hooks/","scripts/guard-*"]' 'append_files=["docs/CONTRACTS.md"]' parallel=4)
EXPECT='{"after_merge":"continue","append_files":["docs/CONTRACTS.md"],"auto_gates":false,"check_wait_max":5400,"ci_gate":"affected","cleanup":"auto","ignore_checks":["deploy-preview"],"merge":"auto","parallel":4,"required_checks":["ci"],"required_reviews":2,"risk_paths":["hooks/","scripts/guard-*"],"trust_unprotected":true,"wave":"off"}'

c_set_home() {
  local s="$1" h="$T/h-set" out
  rm -rf "$h"; mkdir -p "$h"
  out="$(cd "$T" && env -u HERMETIC_TEST_ENV -u LOOMWRIGHT_AUTOMATION_PROFILE_DIR HOME="$h" bash "$s" set "$R" "${FULL_SET[@]}" --by setup 2>&1)" || { echo "set failed: $out"; return 1; }
  local f="$h/$HSTORE/automation.json"
  [ -f "$f" ] || { echo "no $f"; return 1; }
  [ "$(jq '.schema_version' "$f")" = 1 ] || { echo "schema_version not 1"; return 1; }
  [ "$(jq -cS '.repos["owner/repo"]' "$f")" = "$EXPECT" ] || { echo "entry: $(jq -cS '.repos["owner/repo"]' "$f")"; return 1; }
  [ "$(jq -r '.repos["owner/repo"].required_reviews | type' "$f")" = number ] || { echo "required_reviews not a number"; return 1; }
  [ "$(jq -r '.repos | length' "$f")" = 1 ] || { echo "extra repos"; return 1; }
  [ -f "$h/$HSTORE/automation.log" ] || { echo "no log"; return 1; }
}

c_set_refuses_run_keys() {
  local s="$1" d k err rc
  d="$(st runkeys)"
  for k in coordinator_model=x cheap=true; do
    rc=0; err="$(ap "$s" "$d" set "$R" "$k" --by setup 2>&1 >/dev/null)" || rc=$?
    [ "$rc" = 1 ] || { echo "$k: rc=$rc"; return 1; }
    has "$err" "automation_profile_refused ${k%%=*} — " || { echo "$k: $err"; return 1; }
  done
  [ ! -e "$d/automation.json" ] && [ ! -e "$d/automation.log" ] || { echo "something was written"; return 1; }
}

c_get_lines() {
  local s="$1" d out want
  d="$(st lines)"
  ap "$s" "$d" set "$R" "${FULL_SET[@]}" --by owner >/dev/null 2>&1 || { echo "set failed"; return 1; }
  out="$(ap "$s" "$d" get "$R")" || { echo "get rc"; return 1; }
  want="merge: auto (source: profile)
after_merge: continue (source: profile)
cleanup: auto (source: profile)
required_reviews: 2 (source: profile)
trust_unprotected: true (source: profile)
ignore_checks: [\"deploy-preview\"] (source: profile) (not yet read: the drain, gate and gate-auto read .supervisor/config.json for this key)
required_checks: [\"ci\"] (source: profile) (not yet read: the drain, gate and gate-auto read .supervisor/config.json for this key)
auto_gates: false (source: profile) (not yet read: the drain, gate and gate-auto read .supervisor/config.json for this key)
wave: off (source: profile)
ci_gate: affected (source: profile)
check_wait_max: 5400 (source: profile)
risk_paths: [\"hooks/\",\"scripts/guard-*\"] (source: profile)
append_files: [\"docs/CONTRACTS.md\"] (source: profile)
parallel: 4 (source: profile)"
  [ "$out" = "$want" ] || { echo "full get differs: $out"; return 1; }
  [ "$(ap "$s" "$d" get "$R" cleanup)" = "cleanup: auto (source: profile)" ] || { echo "get <key>"; return 1; }
  [ "$(ap "$s" "$d" get "$R" required_reviews --value)" = 2 ] || { echo "--value number"; return 1; }
  [ "$(ap "$s" "$d" get "$R" required_checks --value)" = '["ci"]' ] || { echo "--value array"; return 1; }
  [ "$(ap "$s" "$d" get "$R" merge --value 2>&1)" = auto ] || { echo "--value merge"; return 1; }
  [ "$(ap "$s" "$d" get "$R" wave --value 2>&1)" = off ] || { echo "--value wave"; return 1; }
  [ "$(ap "$s" "$d" get "$R" check_wait_max --value 2>&1)" = 5400 ] || { echo "--value check_wait_max"; return 1; }
}

c_get_unset() {
  local s="$1" d out
  d="$(st unset)"
  out="$(ap "$s" "$d" get "$R" 2>&1)" || { echo "rc (no file)"; return 1; }
  all_default "$out" || return 1
  [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 14 ] || { echo "extra lines (no file): $out"; return 1; }
  ap "$s" "$d" set "$R2" merge=auto --by owner >/dev/null 2>&1 || { echo "set R2"; return 1; }
  out="$(ap "$s" "$d" get "$R" 2>&1)" || { echo "rc (no entry)"; return 1; }
  all_default "$out" || return 1
  [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 14 ] || { echo "extra lines (no entry): $out"; return 1; }
}

c_malformed() {
  local s="$1" d out body rc
  for body in 'not json' '' '{"schema_version":2,"repos":{}}' '{"schema_version":1,"repos":[]}' \
              '{"schema_version":1}' '{"schema_version":1,"repos":{"owner/repo":"auto"}}' \
              '{"schema_version":1,"repos":{"owner/repo":{"merge":"auto"}}} {}' '[]'; do
    d="$(st malformed)"; plant "$d" "$body"
    rc=0; out="$(ap "$s" "$d" get "$R" 2>&1)" || rc=$?
    [ "$rc" = 0 ] || { echo "rc=$rc for: $body"; return 1; }
    all_default "$out" || { echo "for: $body"; return 1; }
    [ "$(printf '%s\n' "$out" | grep -c '^automation_profile_malformed — ')" = 1 ] || { echo "advisory count for: $body :: $out"; return 1; }
    [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 15 ] || { echo "line count for: $body"; return 1; }
  done
}

c_invalid_value() {
  local s="$1" d out entry k rc err val
  for entry in 'merge:"yes"' 'required_reviews:-1' 'required_reviews:1.5' 'required_reviews:"2"' \
               'trust_unprotected:"true"' 'ignore_checks:[""]' 'required_checks:"ci"' 'after_merge:null' 'coordinator_model:"x"'; do
    k="${entry%%:*}"
    d="$(st invalid)"
    plant "$d" "{\"schema_version\":1,\"repos\":{\"owner/repo\":{\"cleanup\":\"auto\",\"$k\":${entry#*:}}}}"
    rc=0; out="$(ap "$s" "$d" get "$R" 2>&1)" || rc=$?
    [ "$rc" = 0 ] || { echo "rc=$rc for $entry"; return 1; }
    all_default "$out" || { echo "for $entry: $out"; return 1; }
    [ "$(printf '%s\n' "$out" | grep -c '^automation_profile_invalid_value ')" = 1 ] || { echo "advisory count for $entry: $out"; return 1; }
    has "$out" "automation_profile_invalid_value " || return 1
    case "$k" in coordinator_model) has "$out" '"coordinator_model" — ' || { echo "unknown key not named: $out"; return 1; } ;;
      *) has "$out" "automation_profile_invalid_value $k — " || { echo "key not named for $entry: $out"; return 1; } ;; esac
  done
  # --value keeps stdout the bare default; the advisory goes to stderr
  val="$(ap "$s" "$d" get "$R" cleanup --value 2>"$T/err")"
  [ "$val" = ask ] || { echo "--value under invalid: $val"; return 1; }
  grep -q '^automation_profile_invalid_value ' "$T/err" || { echo "--value advisory not on stderr"; return 1; }
}

c_no_slug() {
  local s="$1" d out root rc
  d="$(st noslug)"
  plant "$d" '{"schema_version":1,"repos":{"local:noorigin":{"merge":"auto"}}}'
  for root in "$NOORIGIN" "$NOTGIT" "$T/does-not-exist"; do
    rc=0; out="$(ap "$s" "$d" get "$root" 2>&1)" || rc=$?
    [ "$rc" = 0 ] || { echo "rc=$rc for $root"; return 1; }
    all_default "$out" || { echo "for $root"; return 1; }
    [ "$(printf '%s\n' "$out" | grep -c '^automation_profile_no_slug — ')" = 1 ] || { echo "advisory for $root: $out"; return 1; }
  done
}

c_set_refusals() {
  local s="$1" d a b rc err args tok
  d="$(st refusals)"
  ap "$s" "$d" set "$R" merge=ask --by setup >/dev/null 2>&1 || { echo "seed set"; return 1; }
  a="$(sum "$d/automation.json") $(sum "$d/automation.log")"
  while IFS='|' read -r tok args; do
    [ -n "$tok" ] || continue
    rc=0
    # shellcheck disable=SC2086
    eval "set -- $args"
    err="$(ap "$s" "$d" set "$@" 2>&1 >/dev/null)" || rc=$?
    [ "$rc" = 1 ] || { echo "[$args] rc=$rc"; return 1; }
    [ "$(printf '%s\n' "$err" | wc -l | tr -d ' ')" = 1 ] || { echo "[$args] stderr lines: $err"; return 1; }
    has "$err" "automation_profile_refused $tok — " || { echo "[$args] stderr: $err"; return 1; }
    b="$(sum "$d/automation.json") $(sum "$d/automation.log")"
    [ "$a" = "$b" ] || { echo "[$args] files changed"; return 1; }
  done <<EOF
bogus|"$R" bogus=1 --by setup
merge|"$R" merge=yes --by setup
merge|"$R" merge=auto merge=ask --by setup
after_merge|"$R" after_merge=go --by setup
cleanup|"$R" cleanup=never --by setup
required_reviews|"$R" required_reviews=-1 --by setup
required_reviews|"$R" required_reviews=1.5 --by setup
required_reviews|"$R" required_reviews=abc --by setup
trust_unprotected|"$R" trust_unprotected=yes --by setup
auto_gates|"$R" auto_gates=1 --by setup
wave|"$R" wave=maybe --by setup
wave|"$R" wave=true --by setup
ignore_checks|"$R" 'ignore_checks=[""]' --by setup
ignore_checks|"$R" ignore_checks=ci --by setup
required_checks|"$R" 'required_checks="ci"' --by setup
required_checks|"$R" 'required_checks=[1]' --by setup
--by|"$R" merge=auto --by bogus
--by|"$R" merge=auto
slug|"$NOORIGIN" merge=auto --by setup
slug|"$NOTGIT" merge=auto --by setup
EOF
}

c_atomic_merge() {
  local s="$1" d out f l
  d="$(st atomic)"; f="$d/automation.json"; l="$d/automation.log"
  ap "$s" "$d" set "$R2" merge=never --by studio >/dev/null 2>&1 || { echo "seed other repo"; return 1; }
  ap "$s" "$d" set "$R" merge=ask cleanup=auto --by setup >/dev/null 2>&1 || { echo "seed repo"; return 1; }
  [ "$(wc -l < "$l" | tr -d ' ')" = 3 ] || { echo "log after seeds: $(cat "$l")"; return 1; }
  out="$(ap "$s" "$d" set "$R" merge=auto cleanup=auto --by owner 2>&1)" || { echo "set: $out"; return 1; }
  [ "$(wc -l < "$l" | tr -d ' ')" = 4 ] || { echo "one changed key must add one log line: $(cat "$l")"; return 1; }
  grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z owner/repo merge: ask → auto by owner$' < <(tail -n 1 "$l") \
    || { echo "log form: $(tail -n 1 "$l")"; return 1; }
  grep -Eq 'Z other/two merge: unset → never by studio$' < <(sed -n 1p "$l") || { echo "unset form: $(sed -n 1p "$l")"; return 1; }
  [ "$(jq -cS '.repos["other/two"]' "$f")" = '{"merge":"never"}' ] || { echo "other repo lost"; return 1; }
  [ "$(jq -cS '.repos["owner/repo"]' "$f")" = '{"cleanup":"auto","merge":"auto"}' ] || { echo "other key lost"; return 1; }
  out="$(ap "$s" "$d" set "$R" merge=auto --by owner 2>&1)" || { echo "no-op rc"; return 1; }
  has "$out" "automation_profile_set: no-op — " || { echo "no-op line: $out"; return 1; }
  [ "$(wc -l < "$l" | tr -d ' ')" = 4 ] || { echo "a no-op set logged"; return 1; }
  [ "$(ls -A "$d" | sort | tr '\n' ' ')" = "automation.json automation.log " ] || { echo "leftovers: $(ls -A "$d")"; return 1; }
}

c_malformed_refused() {
  local s="$1" d a rc err
  d="$(st mrefused)"; plant "$d" '{"schema_version":1,"repos":[]}'
  a="$(sum "$d/automation.json")"
  rc=0; err="$(ap "$s" "$d" set "$R" merge=auto --by setup 2>&1)" || rc=$?
  [ "$rc" = 1 ] || { echo "malformed: rc=$rc"; return 1; }
  has "$err" "automation_profile_refused store — " || { echo "malformed: $err"; return 1; }
  [ "$a" = "$(sum "$d/automation.json")" ] && [ ! -e "$d/automation.log" ] || { echo "malformed file touched"; return 1; }
  [ "$(ls -A "$d" | tr '\n' ' ')" = "automation.json " ] || { echo "leftovers: $(ls -A "$d")"; return 1; }
  d="$(st symlink)"; printf '{"schema_version":1,"repos":{}}' > "$T/real.json"; ln -s "$T/real.json" "$d/automation.json"
  a="$(sum "$T/real.json")"
  rc=0; err="$(ap "$s" "$d" set "$R" merge=auto --by setup 2>&1)" || rc=$?
  [ "$rc" = 1 ] && [ -L "$d/automation.json" ] && [ "$a" = "$(sum "$T/real.json")" ] || { echo "symlink: rc=$rc $err"; return 1; }
}

c_concurrent() {
  local s="$1" d kv
  d="$(st concurrent)"
  for kv in "${FULL_SET[@]}"; do
    ( ap "$s" "$d" set "$R" "$kv" --by owner >/dev/null 2>&1 ) &
  done
  wait
  [ "$(jq -cS '.repos["owner/repo"]' "$d/automation.json")" = "$EXPECT" ] || { echo "lost update: $(jq -cS . "$d/automation.json")"; return 1; }
  [ "$(wc -l < "$d/automation.log" | tr -d ' ')" = 14 ] || { echo "log lines: $(wc -l < "$d/automation.log")"; return 1; }
}

c_hermetic() {
  local s="$1" h="$T/h-herm" out a rc
  rm -rf "$h"; plant "$h/$HSTORE" '{"schema_version":1,"repos":{"owner/repo":{"merge":"auto","after_merge":"continue","cleanup":"auto"}}}'
  a="$(sum "$h/$HSTORE/automation.json")"
  out="$(env -u LOOMWRIGHT_AUTOMATION_PROFILE_DIR HERMETIC_TEST_ENV=1 HERMETIC_SHIM_DIR="$T/no-shim-dir" HOME="$h" bash "$s" get "$R" 2>&1)" || { echo "get rc"; return 1; }
  all_default "$out" || { echo "HOME profile read under HERMETIC_TEST_ENV=1: $out"; return 1; }
  rc=0; env -u LOOMWRIGHT_AUTOMATION_PROFILE_DIR HERMETIC_TEST_ENV=1 HERMETIC_SHIM_DIR="" HOME="$h" bash "$s" set "$R" merge=never --by setup >/dev/null 2>&1 || rc=$?
  [ "$rc" = 1 ] || { echo "set under hermetic without a shim dir: rc=$rc"; return 1; }
  [ "$a" = "$(sum "$h/$HSTORE/automation.json")" ] && [ ! -e "$h/$HSTORE/automation.log" ] || { echo "HOME profile written"; return 1; }
  # the control: the same HOME profile IS read outside the hermetic redirect
  out="$(env -u LOOMWRIGHT_AUTOMATION_PROFILE_DIR -u HERMETIC_TEST_ENV HOME="$h" bash "$s" get "$R" merge 2>&1)"
  [ "$out" = "merge: auto (source: profile)" ] || { echo "control: HOME profile not read outside hermetic: $out"; return 1; }
}

c_repo_relative() {
  local s="$1" d rr out
  d="$(st reporel)"; rr="$T/rr"; rm -rf "$rr"
  mkrepo "$rr" https://github.com/owner/repo.git >/dev/null 2>&1 || { echo "fixture"; return 1; }
  mkdir -p "$rr/.supervisor"
  printf '%s' '{"schema_version":1,"repos":{"owner/repo":{"merge":"auto","after_merge":"continue","cleanup":"auto","required_reviews":3,"trust_unprotected":true}},"merge":"auto","after_merge":"continue","cleanup":"auto","required_reviews":3,"trust_unprotected":true}' > "$rr/.supervisor/config.json"
  cp "$rr/.supervisor/config.json" "$rr/.supervisor/automation.json"
  out="$(cd "$rr" && ap "$s" "$d" get "$rr" 2>&1)" || { echo "rc"; return 1; }
  all_default "$out" || { echo "a repo-relative file was read: $out"; return 1; }
  [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 14 ] || { echo "extra lines: $out"; return 1; }
}

warn_case() {   # warn_case <script> <store> <gh mode> <expected state> [extra args] — echoes the gh call count
  local s="$1" d="$2" mode="$3" want="$4" out; shift 4
  printf '%s' "$mode" > "$T/gh.mode"; rm -f "$T/gh.calls"
  out="$(LOOMWRIGHT_GH_BIN="$GHSTUB" ap "$s" "$d" warn "$R" "$@" 2>&1)" || { echo "warn rc ($mode)"; return 1; }
  [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1 ] || { echo "warn lines ($mode): $out"; return 1; }
  has "$out" "automation_profile_warn $want — " || { echo "warn ($mode) want $want: $out"; return 1; }
  WARN_CALLS=0
  [ ! -f "$T/gh.calls" ] || WARN_CALLS="$(wc -l < "$T/gh.calls" | tr -d ' ')"
  return 0
}

c_warn() {
  local s="$1" d out
  d="$(st warn)"
  ap "$s" "$d" set "$R" merge=ask --by setup >/dev/null 2>&1 || return 1
  warn_case "$s" "$d" unprotected none || return 1
  [ "$WARN_CALLS" = 0 ] || { echo "merge ask read protection"; return 1; }
  ap "$s" "$d" set "$R" merge=auto --by setup >/dev/null 2>&1 || return 1
  warn_case "$s" "$d" unprotected unprotected_auto_merge || return 1
  [ "$WARN_CALLS" -ge 1 ] || { echo "no protection read"; return 1; }
  warn_case "$s" "$d" paid unprotected_auto_merge || return 1
  warn_case "$s" "$d" readable none || return 1
  warn_case "$s" "$d" notenabled none || return 1
  warn_case "$s" "$d" server unknown || return 1
  warn_case "$s" "$d" notfound unknown || return 1
  warn_case "$s" "$d" rulesfail unknown || return 1
  warn_case "$s" "$d" unprotected unknown --offline || return 1
  [ "$WARN_CALLS" = 0 ] || { echo "--offline read protection"; return 1; }
  out="$(LOOMWRIGHT_GH_BIN="$T/no-such-gh" ap "$s" "$d" warn "$R" 2>&1)"
  has "$out" "automation_profile_warn unknown — merge: auto; no gh" || { echo "no gh: $out"; return 1; }
  # base unresolved: no config base, no origin/HEAD, and the resolver's own gh step finds the stub (fails)
  mv "$R/.supervisor/config.json" "$T/cfg.away"
  out="$(PATH="$T/bin:$PATH" LOOMWRIGHT_GH_BIN="$GHSTUB" ap "$s" "$d" warn "$R" 2>&1)"
  mv "$T/cfg.away" "$R/.supervisor/config.json"
  has "$out" "automation_profile_warn unknown — merge: auto; the base branch did not resolve" || { echo "no base: $out"; return 1; }
  # a non-github.com origin is never read
  ap "$s" "$d" set "$GL" merge=auto --by setup >/dev/null 2>&1 || { echo "set GL"; return 1; }
  rm -f "$T/gh.calls"
  out="$(LOOMWRIGHT_GH_BIN="$GHSTUB" ap "$s" "$d" warn "$GL" 2>&1)"
  has "$out" "automation_profile_warn unknown — merge: auto; origin is not a github.com repo" && [ ! -e "$T/gh.calls" ] || { echo "non-github: $out"; return 1; }
  printf '{"base_branch":"main","required_checks":["ci"]}\n' > "$R/.supervisor/config.json"
  warn_case "$s" "$d" unprotected none; local r=$?
  printf '{"base_branch":"main"}\n' > "$R/.supervisor/config.json"
  [ "$r" = 0 ] || return 1
  [ "$WARN_CALLS" = 0 ] || { echo "config required_checks still read protection"; return 1; }
}

# c_ci_gate — `ci-gate` (rolling-pool item 5, "check once"): which check is a wave head's one source of truth.
c_ci_gate() {
  local s="$1" d out m
  d="$(st cigate)"
  cig() { rm -f "$T/gh.calls"; printf '%s' "$1" > "$T/gh.mode"; shift; LOOMWRIGHT_GH_BIN="$GHSTUB" ap "$s" "$d" ci-gate "$@" 2>&1; }
  # auto (the default) + a base that requires `ci` ⇒ github, naming it
  out="$(cig readable "$R")"
  [ "$out" = "ci_gate github — ci_gate: auto (source: default); main requires 1 check(s) (ci), so the PR's GitHub CI is the gate; only the cheap local checks run (scripts/ci-local.sh --early)" ] \
    || { echo "readable: $out"; return 1; }
  [ -s "$T/gh.calls" ] || { echo "readable made no read"; return 1; }
  # every doubt reads local, the line naming why — never github
  for m in unprotected notenabled server notfound rulesfail paid; do
    out="$(cig "$m" "$R")"
    case "$out" in "ci_gate local — ci_gate: auto (source: default); "*"; the full local CI is the gate") ;; *) echo "$m: $out"; return 1 ;; esac
  done
  has "$(cig unprotected "$R")" "main requires no status checks" || { echo "unprotected wording"; return 1; }
  has "$(cig server "$R")" "could not be read (gh: Server Error (HTTP 500))" || { echo "server wording: $(cig server "$R")"; return 1; }
  # --base overrides the resolved base
  has "$(cig readable "$R" --base release)" "release requires 1 check(s) (ci)" || { echo "--base"; return 1; }
  # no gh, non-github origin, no slug ⇒ local, and no read
  out="$(LOOMWRIGHT_GH_BIN="$T/no-such-gh" ap "$s" "$d" ci-gate "$R" 2>&1)"
  has "$out" "ci_gate local — ci_gate: auto (source: default); no gh" || { echo "no gh: $out"; return 1; }
  out="$(cig readable "$GL")"
  has "$out" "ci_gate local — ci_gate: auto (source: default); origin is not a github.com repo" && [ ! -e "$T/gh.calls" ] || { echo "non-github: $out"; return 1; }
  out="$(cig readable "$NOORIGIN")"
  has "$out" "ci_gate local — " && [ ! -e "$T/gh.calls" ] || { echo "no origin: $out"; return 1; }
  # the owner's choice wins, with no network read
  ap "$s" "$d" set "$R" ci_gate=local --by setup >/dev/null 2>&1 || { echo "set local"; return 1; }
  out="$(cig readable "$R")"
  [ "$out" = "ci_gate local — ci_gate: local (source: profile); the full local CI is the gate" ] && [ ! -e "$T/gh.calls" ] || { echo "local: $out"; return 1; }
  ap "$s" "$d" set "$R" ci_gate=affected --by setup >/dev/null 2>&1 || { echo "set affected"; return 1; }
  out="$(cig readable "$R")"
  has "$out" "ci_gate affected — ci_gate: affected (source: profile)" && [ ! -e "$T/gh.calls" ] || { echo "affected: $out"; return 1; }
  # an invalid value is refused; a malformed store reads auto (fail toward the full gate on doubt)
  ap "$s" "$d" set "$R" ci_gate=github --by setup >/dev/null 2>&1 && { echo "ci_gate=github accepted"; return 1; }
  plant "$d" '{"schema_version":1,"repos":{"owner/repo":{"ci_gate":"github"}}}'
  out="$(cig server "$R")"
  has "$out" "ci_gate local — ci_gate: auto (source: default), profile advisory (automation_profile_invalid_value ci_gate)" || { echo "invalid stored: $out"; return 1; }
  # usage
  ap "$s" "$d" ci-gate >/dev/null 2>&1; [ "$?" = 2 ] || { echo "no root: not exit 2"; return 1; }
  ap "$s" "$d" ci-gate "$R" --base >/dev/null 2>&1; [ "$?" = 2 ] || { echo "--base no value: not exit 2"; return 1; }
}

c_warn_profile_checks() {
  local s="$1" d
  d="$(st warnpc)"
  ap "$s" "$d" set "$R" merge=auto 'required_checks=["ci"]' --by setup >/dev/null 2>&1 || return 1
  warn_case "$s" "$d" unprotected unprotected_auto_merge
}

c_store_not_dir() {
  local s="$1" out rc
  : > "$T/store-file"
  out="$(LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$T/store-file" bash "$s" get "$R" 2>&1)" || { echo "get rc"; return 1; }
  all_default "$out" && [ "$(printf '%s\n' "$out" | grep -c '^automation_profile_store_unavailable — ')" = 1 ] || { echo "get: $out"; return 1; }
  rc=0; out="$(LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$T/store-file" bash "$s" set "$R" merge=auto --by=owner 2>&1)" || rc=$?
  [ "$rc" = 1 ] && has "$out" "automation_profile_refused store — " && [ ! -s "$T/store-file" ] || { echo "set: rc=$rc $out"; return 1; }
  # the --by=<who> form is accepted
  out="$(ap "$s" "$(st byeq)" set "$R" merge=never --by=studio 2>&1)" && has "$out" "merge: unset → never" || { echo "--by=: $out"; return 1; }
}

c_usage() {
  local s="$1" rc a
  for a in "" "bogus" "get" "get $R nokey" "get $R merge --bogus" "set $R --by setup" "warn $R --bogus"; do
    rc=0
    # shellcheck disable=SC2086
    bash "$s" $a >/dev/null 2>&1 || rc=$?
    [ "$rc" = 2 ] || { echo "[$a] rc=$rc"; return 1; }
  done
}

c_set_invalid_entry() {
  local s="$1" d e out rc j0 l0
  for e in '{"merge":"yes","required_reviews":2}' '{"bogus":1,"required_reviews":2}'; do
    d="$(st setinv)"
    plant "$d" "{\"schema_version\":1,\"repos\":{\"owner/repo\":$e}}"
    printf 'seed\n' > "$d/automation.log"
    j0="$(sum "$d/automation.json")"; l0="$(sum "$d/automation.log")"
    for a in required_reviews=3 required_reviews=2; do   # a change, then a no-op
      rc=0; out="$(ap "$s" "$d" set "$R" "$a" --by setup 2>&1)" || rc=$?
      [ "$rc" = 1 ] && [ "$(printf '%s\n' "$out" | grep -c '^automation_profile_refused .* — entry still invalid: ')" = 1 ] \
        && [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1 ] \
        && [ "$(sum "$d/automation.json")" = "$j0" ] && [ "$(sum "$d/automation.log")" = "$l0" ] \
        || { echo "$e / $a not refused: rc=$rc $out"; return 1; }
    done
    [ -z "$(ls -A "$d" | grep -v '^automation\.\(json\|log\)$')" ] || { echo "$e: leftovers $(ls -A "$d")"; return 1; }
  done
  # a set that repairs the bad value succeeds, and get then reads the profile
  d="$(st setinv)"; plant "$d" '{"schema_version":1,"repos":{"owner/repo":{"merge":"yes","required_reviews":2}}}'
  out="$(ap "$s" "$d" set "$R" merge=ask required_reviews=3 --by setup 2>&1)" || { echo "repair refused: $out"; return 1; }
  out="$(ap "$s" "$d" get "$R" required_reviews 2>&1)"
  [ "$out" = "required_reviews: 3 (source: profile)" ] || { echo "after repair: $out"; return 1; }
}

c_slug_case() {
  local s="$1" d out
  d="$(st slugcase)"; plant "$d" '{"schema_version":1,"repos":{"owner/repo":{"merge":"never","required_reviews":2}}}'
  out="$(ap "$s" "$d" get "$RC" required_reviews --value 2>&1)"
  [ "$out" = 2 ] || { echo "origin Owner/Repo did not read owner/repo: $out"; return 1; }
  d="$(st slugcase)"; plant "$d" '{"schema_version":1,"repos":{"Owner/Repo":{"merge":"never"}}}'
  out="$(ap "$s" "$d" get "$R" merge 2>&1)"
  [ "$out" = "merge: never (source: profile)" ] || { echo "origin owner/repo did not read Owner/Repo: $out"; return 1; }
  out="$(ap "$s" "$d" set "$RC" required_reviews=1 --by setup 2>&1)" || { echo "set over Owner/Repo: $out"; return 1; }
  jq -e '.repos == {"Owner/Repo": {"merge":"never","required_reviews":1}}' "$d/automation.json" >/dev/null \
    || { echo "set did not update the stored key in place: $(cat "$d/automation.json")"; return 1; }
  d="$(st slugcase)"
  ap "$s" "$d" set "$RC" merge=auto --by setup >/dev/null 2>&1 || { echo "fresh set"; return 1; }
  jq -e '.repos | keys == ["owner/repo"]' "$d/automation.json" >/dev/null || { echo "new entry not lowercase: $(cat "$d/automation.json")"; return 1; }
  d="$(st slugcase)"; plant "$d" '{"schema_version":1,"repos":{"owner/repo":{"merge":"auto"},"Owner/Repo":{"merge":"never"}}}'
  out="$(ap "$s" "$d" get "$R" 2>&1)"
  all_default "$out" && [ "$(printf '%s\n' "$out" | grep -c '^automation_profile_malformed — .*differing only in case')" = 1 ] \
    || { echo "two case-variant entries: $out"; return 1; }
}

c_risk_paths_owner_only() {
  local s="$1" d v rc err bad
  d="$(st riskown)"
  for v in LOOMWRIGHT_RUN_ID LOOMWRIGHT_LANE_RUN_KIND LOOMWRIGHT_UNATTENDED; do
    rc=0; err="$(env "$v=x" LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$d" bash "$s" set "$R" 'risk_paths=["hooks/"]' --by owner 2>&1 >/dev/null)" || rc=$?
    [ "$rc" = 1 ] || { echo "$v: rc=$rc"; return 1; }
    has "$err" "automation_profile_refused risk_paths — owner-only: this process runs inside an /automate run or lane ($v is set)" || { echo "$v: $err"; return 1; }
  done
  [ ! -e "$d/automation.json" ] && [ ! -e "$d/automation.log" ] || { echo "an in-run set wrote something"; return 1; }
  env LOOMWRIGHT_RUN_ID=x LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$d" bash "$s" set "$R" merge=ask --by setup >/dev/null 2>&1 || { echo "merge= refused in a run env (only owner-only keys are)"; return 1; }
  for bad in '["/hooks/"]' '["a/../b"]' '["a//b"]' '["a b"]' '[""]' '"hooks/"' '[1]' "$(jq -cn '[range(101) | "p\(.)"]')"; do
    rc=0; err="$(ap "$s" "$d" set "$R" "risk_paths=$bad" --by owner 2>&1 >/dev/null)" || rc=$?
    [ "$rc" = 1 ] && has "$err" "automation_profile_refused risk_paths — invalid value" || { echo "bad $bad: rc=$rc $err"; return 1; }
  done
  ap "$s" "$d" set "$R" 'risk_paths=["hooks/","scripts/guard-*",".github/workflows/"]' --by owner >/dev/null 2>&1 || { echo "valid set refused"; return 1; }
  [ "$(ap "$s" "$d" get "$R" risk_paths --value)" = '["hooks/","scripts/guard-*",".github/workflows/"]' ] || { echo "round-trip"; return 1; }
  ap "$s" "$d" set "$R" 'risk_paths=[]' --by studio >/dev/null 2>&1 && [ "$(ap "$s" "$d" get "$R" risk_paths)" = "risk_paths: [] (source: profile)" ] \
    || { echo "[] did not round-trip"; return 1; }
}

c_append_files_owner_only() {
  local s="$1" d v rc err bad
  d="$(st appendown)"
  for v in LOOMWRIGHT_RUN_ID LOOMWRIGHT_LANE_RUN_KIND LOOMWRIGHT_UNATTENDED; do
    rc=0; err="$(env "$v=x" LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$d" bash "$s" set "$R" 'append_files=["docs/CONTRACTS.md"]' --by owner 2>&1 >/dev/null)" || rc=$?
    [ "$rc" = 1 ] || { echo "$v: rc=$rc"; return 1; }
    has "$err" "automation_profile_refused append_files — owner-only: this process runs inside an /automate run or lane ($v is set)" || { echo "$v: $err"; return 1; }
  done
  [ ! -e "$d/automation.json" ] && [ ! -e "$d/automation.log" ] || { echo "an in-run set wrote something"; return 1; }
  # exact file paths only: no directory, glob, absolute, dot segment, double slash or blank; at most 100
  for bad in '["docs/"]' '["docs/*.md"]' '["/docs/a.md"]' '["a/../b.md"]' '["./a.md"]' '["a//b.md"]' '["a b.md"]' '[""]' '"docs/a.md"' '[1]' "$(jq -cn '[range(101) | "p\(.).md"]')"; do
    rc=0; err="$(ap "$s" "$d" set "$R" "append_files=$bad" --by owner 2>&1 >/dev/null)" || rc=$?
    [ "$rc" = 1 ] && has "$err" "automation_profile_refused append_files — invalid value" || { echo "bad $bad: rc=$rc $err"; return 1; }
  done
  ap "$s" "$d" set "$R" 'append_files=["loomwright/docs/ARCHITECTURE_CONTRACTS.md","loomwright/capabilities.json"]' --by owner >/dev/null 2>&1 || { echo "valid set refused"; return 1; }
  [ "$(ap "$s" "$d" get "$R" append_files --value)" = '["loomwright/docs/ARCHITECTURE_CONTRACTS.md","loomwright/capabilities.json"]' ] || { echo "round-trip"; return 1; }
  ap "$s" "$d" set "$R" 'append_files=[]' --by studio >/dev/null 2>&1 && [ "$(ap "$s" "$d" get "$R" append_files)" = "append_files: [] (source: profile)" ] \
    || { echo "[] did not round-trip"; return 1; }
}

c_no_append_writer() {
  local hits
  hits="$(grep -rlE 'append_files=|--key append_files|key[\"]?[[:space:]]*[:=][[:space:]]*[\"]append_files' "$HERE/.." 2>/dev/null \
    | sed "s#^$HERE/\.\./##" | grep -vE '^scripts/(automation-profile\.sh|test-automation-profile(-host)?\.sh|test-automate-helpers\.d/13-plan-waves\.sh|test-automate-lanes\.d/08-scope-regate\.sh|test-supervisor-next-step\.sh)$' || true)"
  [ -z "$hits" ] || { echo "a plugin file names an append_files set: $hits"; return 1; }
}

c_parallel_owner_only() {
  local s="$1" d v rc err bad
  d="$(st parown)"
  [ "$(ap "$s" "$d" get "$R" parallel)" = "parallel: 0 (source: default)" ] || { echo "default is not 0"; return 1; }
  for v in LOOMWRIGHT_RUN_ID LOOMWRIGHT_LANE_RUN_KIND LOOMWRIGHT_UNATTENDED; do
    rc=0; err="$(env "$v=x" LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$d" bash "$s" set "$R" parallel=4 --by owner 2>&1 >/dev/null)" || rc=$?
    [ "$rc" = 1 ] || { echo "$v: rc=$rc"; return 1; }
    has "$err" "automation_profile_refused parallel — owner-only: this process runs inside an /automate run or lane ($v is set)" || { echo "$v: $err"; return 1; }
  done
  [ ! -e "$d/automation.json" ] && [ ! -e "$d/automation.log" ] || { echo "an in-run set wrote something"; return 1; }
  rc=0; err="$(env LOOMWRIGHT_RUN_ID=x LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$d" bash "$s" set --key parallel --value 4 --by studio 2>&1 >/dev/null)" || rc=$?
  [ "$rc" = 1 ] && [ ! -e "$d/automation.json" ] || { echo "the --key form set parallel in a run env: rc=$rc"; return 1; }
  env LOOMWRIGHT_RUN_ID=x LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$d" bash "$s" set "$R" merge=ask --by setup >/dev/null 2>&1 || { echo "merge= refused in a run env (only owner-only keys are)"; return 1; }
  for bad in 1 11 -1 02 2.5 abc '""' 100; do
    rc=0; err="$(ap "$s" "$d" set "$R" "parallel=$bad" --by owner 2>&1 >/dev/null)" || rc=$?
    [ "$rc" = 1 ] && has "$err" "automation_profile_refused parallel — invalid value" || { echo "bad $bad: rc=$rc $err"; return 1; }
  done
  for v in 2 10 0 5; do
    ap "$s" "$d" set "$R" "parallel=$v" --by studio >/dev/null 2>&1 || { echo "valid $v refused"; return 1; }
    [ "$(ap "$s" "$d" get "$R" parallel --value)" = "$v" ] || { echo "round-trip $v"; return 1; }
  done
  [ "$(ap "$s" "$d" get --json "$R" | jq -c '.keys.parallel')" = '{"value":5,"source":"profile","not_yet_read":false}' ] || { echo "json shape"; return 1; }
  # a stored value outside the rule reads its default with the advisory (fail toward safe: sequential)
  plant "$d" '{"schema_version":1,"repos":{"owner/repo":{"parallel":1}}}'
  [ "$(ap "$s" "$d" get "$R" parallel --value 2>/dev/null)" = 0 ] || { echo "a stored 1 did not read the default"; return 1; }
}

c_no_parallel_writer() {
  local hits
  hits="$(grep -rlE '[^_a-z-]parallel=[0-9]|--key parallel' "$HERE/.." 2>/dev/null \
    | sed "s#^$HERE/\.\./##" | grep -vE '^scripts/(automation-profile\.sh|test-automation-profile(-host)?\.sh|test-lane-parallel\.sh)$' || true)"
  [ -z "$hits" ] || { echo "a plugin file names a parallel set: $hits"; return 1; }
}

c_no_risk_writer() {
  local hits
  hits="$(grep -rlE 'risk_paths=|--key risk_paths|key[\"]?[[:space:]]*[:=][[:space:]]*[\"]risk_paths' "$HERE/.." 2>/dev/null \
    | sed "s#^$HERE/\.\./##" | grep -vE '^scripts/(automation-profile\.sh|test-automation-profile(-host)?\.sh|test-classify-risk\.sh)$' || true)"
  [ -z "$hits" ] || { echo "a plugin file names a risk_paths set: $hits"; return 1; }
}

CASES="c_set_home c_set_refuses_run_keys c_get_lines c_get_unset c_malformed c_invalid_value c_no_slug c_set_refusals c_atomic_merge c_malformed_refused c_concurrent c_hermetic c_repo_relative c_warn c_warn_profile_checks c_store_not_dir c_usage c_set_invalid_entry c_slug_case c_ci_gate c_risk_paths_owner_only c_append_files_owner_only c_no_append_writer c_no_risk_writer c_parallel_owner_only c_no_parallel_writer"

echo "== automation-profile.sh =="
for c in $CASES; do
  if msg="$($c "$SCRIPT" 2>&1)"; then ok "$c"; else no "$c" "$msg"; fi
done

echo "== mutation controls (each must turn its case red) =="
# mutant <name> <awk program> <case> — scratch copy beside copies of the siblings; gated.
mutant() {
  local name="$1" prog="$2" case_fn="$3" d="$T/mut-$1" s
  mkdir -p "$d"
  for s in $SIBLINGS; do cp "$HERE/$s" "$d/$s"; done
  awk "$prog" "$SCRIPT" > "$d/automation-profile.sh"
  if [ ! -s "$d/automation-profile.sh" ] || cmp -s "$d/automation-profile.sh" "$SCRIPT" || ! bash -n "$d/automation-profile.sh" 2>/dev/null; then
    no "MUTATION CONTROL $name: mutant is empty, identical or does not parse — control inconclusive"; return 0
  fi
  if ( "$case_fn" "$d/automation-profile.sh" ) >/dev/null 2>&1; then
    no "MUTATION CONTROL $name: $case_fn still PASSES against the mutant"
  else
    ok "MUTATION CONTROL $name: $case_fn is red against the mutant"
  fi
}
mutant no-refused-token '{ if (index($0, "printf '\''automation_profile_refused %s")) sub(/automation_profile_refused /, ""); print }' c_set_refusals
# (both validation layers off: the per-value check and the whole-entry check after the merge, which alone still refuses)
mutant no-value-validation '{ if (index($0, "ap_valid($k)'\'' >/dev/null 2>&1 || return 1")) next; if (index($0, "if [ -n \"$bad\" ]; then")) sub(/if \[ -n "\$bad" \]; then/, "if false; then"); print }' c_set_refusals
mutant malformed-to-ok '{ gsub(/automation_profile_malformed/, "automation_profile_ok"); print }' c_malformed
mutant no-log-append '{ if (index($0, "printf '\''%s\\n'\'' \"$line\" >> \"$log\"")) sub(/>> "\$log"/, "> /dev/null"); print }' c_atomic_merge
mutant hermetic-falls-to-home '{ if (index($0, "[ -n \"${HERMETIC_SHIM_DIR:-}\" ] && [ -d \"$HERMETIC_SHIM_DIR\" ] || return 1")) sub(/\|\| return 1/, "|| { printf '\''%s'\'' \"$HOME/'"$HSTORE"'\"; return 0; }"); print }' c_hermetic
mutant no-no-slug-token '{ gsub(/automation_profile_no_slug/, "automation_profile_x"); print }' c_no_slug
mutant no-invalid-value-token '{ gsub(/automation_profile_invalid_value/, "automation_profile_x"); print }' c_invalid_value
mutant store-is-repo-config '{ if (index($0, "AP_FILE=\"$dir/automation.json\"")) sub(/\$dir\/automation\.json/, "$root/.supervisor/config.json"); print }' c_repo_relative
mutant profile-checks-count '{ if (index($0, "[ ! -f \"$cfg\" ] || rcj=")) $0 = "  rcj=\"$(ap_value required_checks | cut -f1)\""; print }' c_warn_profile_checks
mutant no-change-filter '{ if (index($0, "select(($e | has($k) | not) or $e[$k] != $p[$k])")) next; print }' c_atomic_merge
mutant set-skips-entry-check '{ if (index($0, "if [ -n \"$bad\" ]; then")) sub(/if \[ -n "\$bad" \]; then/, "if false; then"); print }' c_set_invalid_entry
mutant slug-case-kept '{ if (index($0, "| tr '\''[:upper:]'\'' '\''[:lower:]'\''")) $0 = "    | cat"; print }' c_slug_case
# a failed protection read that reads github would skip the full local run on doubt
mutant ci-gate-doubt-reads-github '{ if (index($0, "the full local CI is the gate\\n'\'' \"$pre\" \"$base\" \"$(one_line")) sub(/ci_gate local — /, ""); if (index($0, "local pre=\"ci_gate local")) sub(/ci_gate local/, "ci_gate github"); print }' c_ci_gate
mutant risk-not-owner-only '{ if (index($0, "AP_OWNER_ONLY=\"risk_paths append_files parallel\"")) $0 = "AP_OWNER_ONLY=\"append_files parallel\""; print }' c_risk_paths_owner_only
mutant append-not-owner-only '{ if (index($0, "AP_OWNER_ONLY=\"risk_paths append_files parallel\"")) $0 = "AP_OWNER_ONLY=\"risk_paths parallel\""; print }' c_append_files_owner_only
mutant no-file-rule '{ if (index($0, "elif $k == \"append_files\" then")) $0 = "  elif $k == \"append_files\" then type == \"array\""; print }' c_append_files_owner_only
mutant parallel-not-owner-only '{ if (index($0, "AP_OWNER_ONLY=\"risk_paths append_files parallel\"")) $0 = "AP_OWNER_ONLY=\"risk_paths append_files\""; print }' c_parallel_owner_only
mutant parallel-takes-1 '{ if (index($0, "elif $k == \"parallel\" then")) $0 = "  elif $k == \"parallel\" then type == \"number\""; if (index($0, "parallel) [[ \"$raw\" =~")) $0 = "    parallel) j=\"$raw\" ;;"; print }' c_parallel_owner_only
mutant no-pattern-rule '{ if (index($0, "elif $k == \"risk_paths\" then")) $0 = "  elif $k == \"risk_paths\" then type == \"array\""; print }' c_risk_paths_owner_only
mutant no-writer-lock '{ if (index($0, "until ( set -C; : > \"$lock\" ) 2>/dev/null; do")) sub(/until \( set -C; : > "\$lock" \) 2>\/dev\/null; do/, "until true; do"); print }' c_concurrent

echo
echo "test-automation-profile: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
