#!/usr/bin/env bash
# test-automation-profile-host.sh — self-test for the host-facing entry points of automation-profile.sh:
# `get --json [<repo_root>]` (the cockpit report `automation-profile.get`) and `set --key <key> --value
# <value>… --by …` with the cwd as the repo root (the cockpit action `automation-profile.set`), plus the
# two registry entries in docs/cockpit.json and their published copies in capabilities.json.
# test-automation-profile.sh stays the suite for the profile's own rules (text get, set, warn).
#
# Runs against the REAL script and the REAL siblings it calls, in mktemp -d fixtures only. HOME is
# relocated to the fixture and every case uses the LOOMWRIGHT_AUTOMATION_PROFILE_DIR store seam, so the
# developer's real per-user profile store is never read or written. The fixture repo's origin is
# https://github.com/owner/repo.git and is never contacted.
#
# Cases (each a function over a script path or a registry path, so the mutation controls re-run them):
#   c_json_shape        AC1: one JSON object; schema_version 1, repo owner/repo, advisory null; keys in
#                       the profile's key order, each {value, source, not_yet_read}, values typed; a check
#                       name holding a quote, a backslash and a non-ASCII character round-trips; a trailing
#                       <repo_root> from another cwd answers the same object
#   c_json_advisory     AC1: a malformed store, an invalid stored value and a checkout with no origin each
#                       give every key its default and carry the text get's advisory line verbatim
#   c_json_no_write     AC1: get --json leaves the store dir and the checkout byte-identical
#   c_json_no_jq        AC1: a broken jq ⇒ the constant {"schema_version":1,"error":"jq unavailable"}, exit 0
#   c_text_unchanged    AC1/AC2: text get, get <key>, get <key> --value and a <root> key=value set print
#                       what they printed before this entry point existed
#   c_set_pair          AC2: --key/--value pairs from the cwd are stored, typed, and logged `… by studio`;
#                       a pair mixes with a key=value
#   c_set_pair_refusals AC2: an unknown key, an invalid value and a key given twice refuse byte-identically
#                       to the key=value form (exit 1, one line, nothing written)
#   c_set_pair_usage    AC2: --value with no --key, a second --key before its --value and a dangling --key
#                       are usage errors (exit 2), nothing written
#   c_registry          AC4/AC5: the cockpit report and action entries, `--by studio`, manual_only true,
#                       host_limit_of null, and capabilities.json publishing both minus check / command
#   c_sample            AC8: on a fixture with an empty store, get --json equals (jq -S) the committed sample
#   c_bad_default       a copy of the script whose `wave` default fails its own rule: get --json exits 1 with
#                       {"schema_version":1,"error":"the default for wave is invalid"} and a stderr line naming
#                       wave — never a key whose value is "" (ap_value used to drop ap_value_json's status)
# Mutation controls (gated: non-empty + differs + parses, on a scratch copy) — each must turn its case red.
# Exit 0 = all pass, 1 = any failure, 2 = fixture setup broken.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
SCRIPT="$HERE/automation-profile.sh"
COCKPIT="$PLUGIN/docs/cockpit.json"
CAPS="$PLUGIN/capabilities.json"
SAMPLE="$PLUGIN/docs/host-surfaces-samples/automation-profile.get.json"
SIBLINGS="resolve-egress-config.sh resolve-base-branch.sh drain-gh-read.sh required-checks-rulesets.sh required-checks-named.sh protection-paid-plan.sh"
KEY_ORDER='["merge","after_merge","cleanup","required_reviews","trust_unprotected","ignore_checks","required_checks","auto_gates","wave","ci_gate","check_wait_max","risk_paths","append_files","parallel"]'

pass=0; fail=0
ok() { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
no() { fail=$((fail+1)); printf '  FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; return 0; }
setup_fail() { printf '  SETUP BROKEN: %s\n' "$1" >&2; exit 2; }
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

for f in "$SCRIPT" "$COCKPIT" "$CAPS" "$SAMPLE" "$HERE/build-capabilities.sh"; do [ -f "$f" ] || setup_fail "$f not found"; done
for s in $SIBLINGS; do [ -f "$HERE/$s" ] || setup_fail "$s not found beside the script"; done
command -v jq >/dev/null 2>&1 || setup_fail "jq not on PATH"
command -v git >/dev/null 2>&1 || setup_fail "git not on PATH"

T="$(mktemp -d "${TMPDIR:-/tmp}/test-automation-profile-host.XXXXXX")" || setup_fail "mktemp"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME"
export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_ALLOW_PROTOCOL=none
unset LOOMWRIGHT_AUTOMATION_PROFILE_DIR

mkrepo() { git init -q "$1" && git -C "$1" commit -q --allow-empty -m init && { [ -z "${2:-}" ] || git -C "$1" remote add origin "$2"; }; }
R="$T/r"; NOORIGIN="$T/noorigin"
mkrepo "$R" https://github.com/owner/repo.git || setup_fail "repo R"
mkrepo "$NOORIGIN" || setup_fail "repo NOORIGIN"

# st <name> — a fresh, empty store dir. ap <script> <store> args… — run from $T. apc — run with $R as cwd.
st() { rm -rf "$T/st-$1"; mkdir -p "$T/st-$1"; printf '%s' "$T/st-$1"; }
ap() { local s="$1" d="$2"; shift 2; ( cd "$T" && LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$d" bash "$s" "$@" ); }
apc() { local s="$1" d="$2"; shift 2; ( cd "$R" && LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$d" bash "$s" "$@" ); }
sum() { if [ -e "$1" ]; then cksum < "$1"; else echo absent; fi; }
plant() { mkdir -p "$1"; printf '%s' "$2" > "$1/automation.json"; }
tree_sum() { ( cd "$1" && find . -path ./.git -prune -o -type f -print | env LC_ALL=C sort | while IFS= read -r f; do cksum "$f"; done ); }

FULL_SET=(merge=auto after_merge=continue cleanup=auto required_reviews=2 trust_unprotected=true auto_gates=false wave=off 'ignore_checks=["q\"b\\s é"]' 'required_checks=["ci"]' ci_gate=local check_wait_max=5400 'risk_paths=["hooks/"]' 'append_files=["docs/CONTRACTS.md"]' parallel=3)

c_json_shape() {
  local s="$1" d out other
  d="$(st shape)"
  ap "$s" "$d" set "$R" "${FULL_SET[@]}" --by owner >/dev/null 2>&1 || { echo "seed set failed"; return 1; }
  out="$(apc "$s" "$d" get --json)" || { echo "get --json rc"; return 1; }
  [ "$(printf '%s' "$out" | jq -s 'length' 2>/dev/null)" = 1 ] || { echo "not ONE JSON value: $out"; return 1; }
  printf '%s' "$out" | jq -e --argjson order "$KEY_ORDER" '
    type == "object" and (keys_unsorted == ["schema_version","repo","advisory","keys"])
    and .schema_version == 1 and .repo == "owner/repo" and .advisory == null
    and (.keys | keys_unsorted) == $order
    and all(.keys[]; (keys_unsorted == ["value","source","not_yet_read"]) and .source == "profile")
    and ([.keys[] | .value | type] == ["string","string","string","number","boolean","array","array","boolean","string","string","number","array","array","number"])
    and ([.keys[] | .not_yet_read] == [false,false,false,false,false,true,true,true,false,false,false,false,false,false])
    and .keys.merge.value == "auto" and .keys.required_reviews.value == 2 and .keys.trust_unprotected.value == true
    and .keys.required_checks.value == ["ci"] and .keys.auto_gates.value == false and .keys.wave.value == "off" and .keys.ci_gate.value == "local" and .keys.check_wait_max.value == 5400 and .keys.parallel.value == 3' >/dev/null \
    || { echo "shape: $out"; return 1; }
  [ "$(printf '%s' "$out" | jq -c '.keys.ignore_checks.value')" = '["q\"b\\s é"]' ] || { echo "check name did not round-trip: $out"; return 1; }
  other="$(ap "$s" "$d" get --json "$R")" || { echo "get --json <root> rc"; return 1; }
  [ "$(printf '%s' "$other" | jq -S .)" = "$(printf '%s' "$out" | jq -S .)" ] || { echo "get --json <root> differs from the cwd form"; return 1; }
}

c_json_advisory() {
  local s="$1" d out txt body root
  for body in 'not json' '{"schema_version":1,"repos":{"owner/repo":{"merge":"yes"}}}'; do
    d="$(st adv)"; plant "$d" "$body"
    out="$(apc "$s" "$d" get --json)" || { echo "rc for: $body"; return 1; }
    txt="$(ap "$s" "$d" get "$R" | head -n 1)"
    [ "$(printf '%s' "$out" | jq -r '.advisory')" = "$txt" ] || { echo "advisory differs from text get for $body: $out / $txt"; return 1; }
    printf '%s' "$out" | jq -e '.advisory | startswith("automation_profile_")' >/dev/null || { echo "no advisory for $body"; return 1; }
    printf '%s' "$out" | jq -e 'all(.keys[]; .source == "default") and .keys.merge.value == "ask" and .keys.auto_gates.value == true and .keys.wave.value == "on"' >/dev/null \
      || { echo "not all defaults for $body: $out"; return 1; }
  done
  d="$(st adv-noslug)"; root="$NOORIGIN"
  out="$(ap "$s" "$d" get --json "$root")" || { echo "rc no slug"; return 1; }
  printf '%s' "$out" | jq -e '.repo == null and (.advisory | startswith("automation_profile_no_slug — "))' >/dev/null || { echo "no slug: $out"; return 1; }
}

c_json_no_write() {
  local s="$1" d a b ca cb
  d="$(st nowrite)"
  a="$(tree_sum "$d")"; ca="$(tree_sum "$R"; git -C "$R" status --porcelain --ignored --untracked-files=all)"
  apc "$s" "$d" get --json >/dev/null || { echo "rc"; return 1; }
  b="$(tree_sum "$d")"; cb="$(tree_sum "$R"; git -C "$R" status --porcelain --ignored --untracked-files=all)"
  [ "$a" = "$b" ] && [ -z "$(ls -A "$d")" ] || { echo "store dir changed"; return 1; }
  [ "$ca" = "$cb" ] || { echo "checkout changed"; return 1; }
}

c_json_no_jq() {
  local s="$1" d out rc=0
  d="$(st nojq)"; mkdir -p "$T/nojq"
  printf '#!/bin/sh\nexit 3\n' > "$T/nojq/jq"; chmod +x "$T/nojq/jq"
  out="$(cd "$R" && PATH="$T/nojq:$PATH" LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$d" bash "$s" get --json)" || rc=$?
  [ "$rc" = 0 ] || { echo "rc=$rc"; return 1; }
  [ "$out" = '{"schema_version":1,"error":"jq unavailable"}' ] || { echo "out: $out"; return 1; }
}

c_text_unchanged() {
  local s="$1" d out want
  d="$(st text)"
  out="$(ap "$s" "$d" set "$R" merge=auto --by setup)" || { echo "key=value set rc"; return 1; }
  [ "$out" = "automation_profile_set: owner/repo merge: unset → auto" ] || { echo "key=value set stdout: $out"; return 1; }
  grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z owner/repo merge: unset → auto by setup$' "$d/automation.log" \
    || { echo "key=value log: $(cat "$d/automation.log")"; return 1; }
  out="$(ap "$s" "$d" get "$R")" || { echo "text get rc"; return 1; }
  want="merge: auto (source: profile)
after_merge: stop (source: default)
cleanup: ask (source: default)
required_reviews: 0 (source: default)
trust_unprotected: false (source: default)
ignore_checks: [] (source: default) (not yet read: the drain, gate and gate-auto read .supervisor/config.json for this key)
required_checks: [] (source: default) (not yet read: the drain, gate and gate-auto read .supervisor/config.json for this key)
auto_gates: true (source: default) (not yet read: the drain, gate and gate-auto read .supervisor/config.json for this key)
wave: on (source: default)
ci_gate: auto (source: default)
check_wait_max: 3600 (source: default)
risk_paths: [] (source: default)
append_files: [] (source: default)
parallel: 0 (source: default)"
  [ "$out" = "$want" ] || { echo "text get: $out"; return 1; }
  [ "$(ap "$s" "$d" get "$R" merge)" = "merge: auto (source: profile)" ] || { echo "get <key>"; return 1; }
  [ "$(ap "$s" "$d" get "$R" merge --value)" = auto ] || { echo "get <key> --value"; return 1; }
  [ "$(ap "$s" "$d" get "$R" ignore_checks --value)" = '[]' ] || { echo "get <key> --value array"; return 1; }
}

c_set_pair() {
  local s="$1" d out
  d="$(st pair)"
  out="$(apc "$s" "$d" set --key merge --value auto --key required_reviews --value 2 'ignore_checks=["ci"]' --by studio)" \
    || { echo "set rc: $out"; return 1; }
  [ "$(jq -cS '.repos["owner/repo"]' "$d/automation.json")" = '{"ignore_checks":["ci"],"merge":"auto","required_reviews":2}' ] \
    || { echo "entry: $(cat "$d/automation.json")"; return 1; }
  [ "$(wc -l < "$d/automation.log" | tr -d ' ')" = 3 ] || { echo "log lines: $(cat "$d/automation.log")"; return 1; }
  [ "$(grep -c ' by studio$' "$d/automation.log")" = 3 ] || { echo "log not by studio: $(cat "$d/automation.log")"; return 1; }
  has "$out" "automation_profile_set: owner/repo merge: unset → auto" || { echo "stdout: $out"; return 1; }
}

c_set_pair_refusals() {
  local s="$1" d a b k v e1 e2 rc1 rc2
  d="$(st pairref)"
  ap "$s" "$d" set "$R" merge=ask --by setup >/dev/null 2>&1 || { echo "seed set"; return 1; }
  a="$(sum "$d/automation.json") $(sum "$d/automation.log")"
  while IFS='|' read -r k v; do
    [ -n "$k" ] || continue
    rc1=0; e1="$(apc "$s" "$d" set --key "$k" --value "$v" --by studio 2>&1 >/dev/null)" || rc1=$?
    rc2=0; e2="$(ap "$s" "$d" set "$R" "$k=$v" --by studio 2>&1 >/dev/null)" || rc2=$?
    [ "$rc1" = 1 ] && [ "$rc2" = 1 ] || { echo "[$k $v] rc pair=$rc1 kv=$rc2"; return 1; }
    [ "$e1" = "$e2" ] || { echo "[$k $v] pair: $e1 / kv: $e2"; return 1; }
    [ "$(printf '%s\n' "$e1" | wc -l | tr -d ' ')" = 1 ] || { echo "[$k $v] lines: $e1"; return 1; }
  done <<EOF
bogus|1
merge|yes
required_reviews|-1
EOF
  e1="$(apc "$s" "$d" set --key bogus --value 1 --by studio 2>&1 >/dev/null)"
  [ "$e1" = "automation_profile_refused bogus — not a profile key (keys: merge after_merge cleanup required_reviews trust_unprotected ignore_checks required_checks auto_gates wave ci_gate check_wait_max risk_paths append_files parallel)" ] \
    || { echo "unknown key line: $e1"; return 1; }
  rc1=0; e1="$(apc "$s" "$d" set --key merge --value auto --key merge --value ask --by studio 2>&1 >/dev/null)" || rc1=$?
  rc2=0; e2="$(ap "$s" "$d" set "$R" merge=auto merge=ask --by studio 2>&1 >/dev/null)" || rc2=$?
  [ "$rc1" = 1 ] && [ "$e1" = "$e2" ] && [ "$e1" = "automation_profile_refused merge — given twice in one set" ] || { echo "twice: $rc1 $e1 / $e2"; return 1; }
  b="$(sum "$d/automation.json") $(sum "$d/automation.log")"
  [ "$a" = "$b" ] || { echo "files changed"; return 1; }
}

c_set_pair_usage() {
  local s="$1" d args rc err
  d="$(st pairusage)"
  while IFS= read -r args; do
    [ -n "$args" ] || continue
    eval "set -- $args"
    rc=0; err="$(apc "$s" "$d" set "$@" 2>&1 >/dev/null)" || rc=$?
    [ "$rc" = 2 ] || { echo "[$args] rc=$rc: $err"; return 1; }
    has "$err" "automation-profile: usage error: " || { echo "[$args] stderr: $err"; return 1; }
  done <<'EOF'
--value auto --by studio
--key merge --key cleanup --value auto --by studio
--by studio --key merge
--key merge --by studio --value auto
EOF
  [ -z "$(ls -A "$d")" ] || { echo "something was written"; return 1; }
}

c_registry() {
  local src="$1" caps="$2" a r lim
  a="$(jq -cS '[.actions[] | select(.name == "automation-profile.set")] | if length == 1 then .[0] else empty end' "$src")"
  [ -n "$a" ] || { echo "no single automation-profile.set action"; return 1; }
  printf '%s' "$a" | jq -e '.command == "setup" and .report == null and .script == "scripts/automation-profile.sh"
    and .args == ["set","--key","<key>","--value","<value>","--by","studio"]
    and .effect == "local-write" and .manual_only == true and .never_from_host == false
    and .needs_input == ["key","value"] and (.refuses | type == "string" and contains("automation_profile_refused"))' >/dev/null \
    || { echo "action: $a"; return 1; }
  r="$(jq -cS '[.reports[] | select(.name == "automation-profile.get")] | if length == 1 then .[0] else empty end' "$src")"
  [ -n "$r" ] || { echo "no single automation-profile.get report"; return 1; }
  printf '%s' "$r" | jq -e '.script == "scripts/automation-profile.sh" and .args == ["get","--json"] and .schema_version == 1
    and .host_mode_safe == true and .scope == "checkout" and .check.format == "json"
    and (.check.fields | ."/schema_version" == "number" and ."/repo" == "string|null" and ."/advisory" == "string|null"
         and ."/keys/merge/value" == "string" and ."/keys/merge/source" == "string" and ."/keys/required_reviews/value" == "number"
         and ."/keys/trust_unprotected/value" == "boolean" and ."/keys/ignore_checks/value" == "array")' >/dev/null \
    || { echo "report: $r"; return 1; }
  # AC5: no HOST LIMITS line pins the script, so manual_only true is the action's own (stricter) choice
  lim="$(bash "$HERE/build-capabilities.sh" --host-limit scripts/automation-profile.sh set --key '<key>' --value '<value>' --by studio 2>&1)"
  [ "$lim" = null ] || { echo "host_limit_of: $lim"; return 1; }
  [ "$(jq -cS '.actions[] | select(.name == "automation-profile.set")' "$caps")" = "$(printf '%s' "$a" | jq -cS 'del(.command)')" ] \
    || { echo "capabilities.json action differs from the cockpit's minus command"; return 1; }
  [ "$(jq -cS '.reports[] | select(.name == "automation-profile.get")' "$caps")" = "$(printf '%s' "$r" | jq -cS 'del(.check)')" ] \
    || { echo "capabilities.json report differs from the cockpit's minus check"; return 1; }
  [ "$(jq '.contract_schema_version' "$caps")" = 1 ] || { echo "contract_schema_version"; return 1; }
}

c_sample() {
  local s="$1" d out
  d="$(st sample)"
  out="$(apc "$s" "$d" get --json)" || { echo "rc"; return 1; }
  [ "$(printf '%s' "$out" | jq -S .)" = "$(jq -S . "$SAMPLE")" ] || { echo "live output differs from $SAMPLE: $out"; return 1; }
}

echo "== automation-profile.sh host entry points =="
# c_bad_default <script> — break <script>'s wave default in a scratch copy, then read get --json from it.
c_bad_default() {
  local s="$1" d c out err rc=0
  c="$T/bad-default-$$-$RANDOM"; mkdir -p "$c"
  for d in $SIBLINGS; do cp "$HERE/$d" "$c/$d"; done
  awk '{ if (index($0, "wave) printf '\''on'\'' ;;")) sub(/printf '\''on'\''/, "printf '\''maybe'\''"); print }' "$s" > "$c/automation-profile.sh"
  cmp -s "$c/automation-profile.sh" "$s" && { echo "the wave default was not broken in the copy"; return 1; }
  bash -n "$c/automation-profile.sh" || { echo "broken copy does not parse"; return 1; }
  d="$(st bad-default)"
  out="$(apc "$c/automation-profile.sh" "$d" get --json 2>"$T/bad-default.err")" || rc=$?
  err="$(cat "$T/bad-default.err")"
  [ "$rc" = 1 ] || { echo "rc=$rc out=$out"; return 1; }
  [ "$out" = '{"schema_version":1,"error":"the default for wave is invalid"}' ] || { echo "out: $out"; return 1; }
  [ "$err" = "automation-profile: internal error: the default for wave fails its own rule (on|off)" ] || { echo "stderr: $err"; return 1; }
}

for c in c_json_shape c_json_advisory c_json_no_write c_json_no_jq c_text_unchanged c_set_pair c_set_pair_refusals c_set_pair_usage c_sample c_bad_default; do
  if msg="$($c "$SCRIPT" 2>&1)"; then ok "$c"; else no "$c" "$msg"; fi
done
if msg="$(c_registry "$COCKPIT" "$CAPS" 2>&1)"; then ok "c_registry"; else no "c_registry" "$msg"; fi

echo "== mutation controls (each must turn its case red) =="
# mutant <name> <awk program> <case> — a scratch copy of the script beside copies of its siblings; gated.
mutant() {
  local name="$1" prog="$2" case_fn="$3" d="$T/mut-$1" s
  mkdir -p "$d"
  for s in $SIBLINGS; do cp "$HERE/$s" "$d/$s"; done
  awk "$prog" "$SCRIPT" > "$d/automation-profile.sh"
  if [ ! -s "$d/automation-profile.sh" ] || cmp -s "$d/automation-profile.sh" "$SCRIPT" || ! bash -n "$d/automation-profile.sh" 2>/dev/null; then
    no "MUTATION CONTROL $name: mutant is empty, identical or does not parse — control inconclusive"; return 0
  fi
  if ( "$case_fn" "$d/automation-profile.sh" ) >/dev/null 2>&1; then no "MUTATION CONTROL $name: $case_fn still PASSES against the mutant"
  else ok "MUTATION CONTROL $name: $case_fn is red against the mutant"; fi
}
# mutant_cockpit <name> <jq filter> — a scratch copy of docs/cockpit.json; gated the same way.
mutant_cockpit() {
  local name="$1" f="$T/mut-cockpit-$1.json"
  jq "$2" "$COCKPIT" > "$f" 2>/dev/null
  if [ ! -s "$f" ] || [ "$(jq -S . "$f")" = "$(jq -S . "$COCKPIT")" ]; then
    no "MUTATION CONTROL $name: mutant is empty or identical — control inconclusive"; return 0
  fi
  if ( c_registry "$f" "$CAPS" ) >/dev/null 2>&1; then no "MUTATION CONTROL $name: c_registry still PASSES against the mutant"
  else ok "MUTATION CONTROL $name: c_registry is red against the mutant"; fi
}
mutant default-merge-never '{ if (index($0, "merge|cleanup) printf '\''ask'\'' ;;")) sub(/printf '\''ask'\''/, "printf '\''never'\''"); print }' c_sample
mutant no-json-dispatch '{ if (index($0, "cmd_get_json \"$@\"; return; }")) next; print }' c_json_shape
mutant swallow-bad-default '{ if (index($0, "v=\"$(ap_value_json \"$k\" \"$v\")\" || {")) $0 = "    v=\"$(ap_value_json \"$k\" \"$v\")\""; print }' c_bad_default
mutant no-key-check '{ if (index($0, "ap_is_key \"$k\" || refuse")) next; print }' c_set_pair_refusals
mutant_cockpit by-owner '(.actions[] | select(.name == "automation-profile.set") | .args) |= map(if . == "studio" then "owner" else . end)'
mutant_cockpit not-manual-only '(.actions[] | select(.name == "automation-profile.set") | .manual_only) = false'

echo
echo "test-automation-profile-host: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
