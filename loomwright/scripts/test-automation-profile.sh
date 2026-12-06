#!/usr/bin/env bash
# test-automation-profile.sh — self-test for automation-profile.sh (the per-repo automation profile:
# report / get / set / gate-read / path). Every leg runs against a scratch HOME; the real one is never read.
#   S  set: round trip, slug normalisation, atomic file (mode 600), one log line per change (who/what/when +
#      entry_sha256), a no-op set logs nothing, every refusal writes nothing (unknown key / value / slug / by,
#      merge=auto while unavailable, an unreadable or unknown-schema file, a held lock), a log that cannot be
#      appended restores the previous profile.
#   R  report / get: the envelope (schema_version, file/log state, defaults, merge_auto), per-repo effective
#      values with their source, every unreadable shape ⇒ defaults + its state, an invalid entry ⇒ invalid,
#      unknown keys tolerated, a stored auto capped to ask, log_matches_profile flags a hand edit and a
#      hand-deleted entry, --root resolves the slug from origin, --key prints one value.
#   P  path: the user-scope directory under HOME; HOME unset ⇒ exit 1.
#   G  gate-read: the four-word line for ok / absent / never / reviews / trust, `unreadable` for every
#      malformed shape; HOME unset ⇒ absent (defaults).
#   M  mutants (gated: non-empty, differs, parses): AP_MERGE_AUTO_ALLOWED=1 ⇒ set auto succeeds (so the
#      refusal leg depends on the constant); the log append removed ⇒ the log leg fails.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/automation-profile.sh"
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass + 1)); }
no() { echo "  FAIL: $1"; fail=$((fail + 1)); }
T="$(mktemp -d)"; T="$(cd "$T" && pwd -P)"; trap 'rm -rf "$T"' EXIT
H="$T/home"; D="$(HOME="$H" bash "$SUT" path)"; F="$D/automation.json"; L="$D/automation-log.jsonl"
case "$D" in "$H"/?*) ok "P1 path prints a directory under HOME" ;; *) echo "FAIL: path printed '$D'"; exit 1 ;; esac
env -u HOME bash "$SUT" path >/dev/null 2>&1; [ "$?" = 1 ] && ok "P2 path with HOME unset ⇒ exit 1" || no "P2 path without HOME"
ap() { HOME="$H" bash "${AP_SUT:-$SUT}" "$@"; }
fresh() { rm -rf "$H"; mkdir -p "$H"; }
raw() { mkdir -p "$D"; printf '%s\n' "$1" > "$F"; }
snap() { { cat "$F" 2>/dev/null; echo ---; cat "$L" 2>/dev/null; } | cksum; }

echo "== S. set =="
fresh
out="$(ap set --repo Acme/Widgets --key merge --value never --by studio)"; rc=$?
if [ "$rc" = 0 ] && [ "$(jq -r '.repos["acme/widgets"].merge' "$F")" = never ] && [ "$(jq -c '{changed,repo,key,old,new,by}' <<<"$out")" = '{"changed":true,"repo":"acme/widgets","key":"merge","old":null,"new":"never","by":"studio"}' ]; then
  ok "S1 set merge never on Acme/Widgets ⇒ stored under acme/widgets, result JSON names old/new/by"
else no "S1 set (rc=$rc out=$out file=$(cat "$F" 2>/dev/null))"; fi
[ "$(jq -r .schema_version "$F")" = 1 ] && ok "S2 the file carries schema_version 1" || no "S2 schema_version"
perm="$(ls -l "$F" | cut -c1-10)"; [ "$perm" = "-rw-------" ] && ok "S3 the profile is mode 600" || no "S3 mode $perm"
[ "$(wc -l < "$L" | tr -d ' ')" = 1 ] && jq -e '.repo == "acme/widgets" and .key == "merge" and .old == null and .new == "never" and .by == "studio" and (.ts | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$")) and (.entry_sha256 | test("^[0-9a-f]{64}$"))' "$L" >/dev/null \
  && ok "S4 one log line: ts, repo, key, old, new, by, entry_sha256" || no "S4 log line: $(cat "$L")"
ap set --repo acme/widgets --key required_reviews --value 2 --by owner >/dev/null && ap set --repo acme/widgets --key trust_unprotected --value true --by setup >/dev/null
[ "$(jq -c '.repos["acme/widgets"]' "$F")" = '{"merge":"never","required_reviews":2,"trust_unprotected":true}' ] && [ "$(wc -l < "$L" | tr -d ' ')" = 3 ] \
  && ok "S5 three keys set, three log lines (numbers and booleans stored as JSON types)" || no "S5 $(cat "$F")"
before="$(snap)"; out="$(ap set --repo acme/widgets --key merge --value never --by owner)"
[ "$(snap)" = "$before" ] && jq -e '.changed == false' <<<"$out" >/dev/null && ok "S6 setting the same value ⇒ changed:false, nothing written or logged" || no "S6 no-op wrote"
ap set --repo acme/widgets --key trust_unprotected --value false --by owner >/dev/null
jq -e '.repos["acme/widgets"].trust_unprotected == false' "$F" >/dev/null && [ "$(tail -n1 "$L" | jq -c '[.old,.new]')" = '[true,false]' ] \
  && ok "S7 true → false logs old true, new false (false is a value, not absent)" || no "S7 $(tail -n1 "$L")"
before="$(snap)"
for bad in "--repo acme/widgets --key colour --value red --by owner" "--repo acme/widgets --key merge --value yes --by owner" \
           "--repo acme/widgets --key required_reviews --value 11 --by owner" "--repo acme/widgets --key required_reviews --value 02 --by owner" \
           "--repo acme/widgets --key required_reviews --value -1 --by owner" "--repo acme/widgets --key trust_unprotected --value yes --by owner" \
           "--repo acme --key merge --value ask --by owner" "--repo acme/../x --key merge --value ask --by owner" "--repo acme/.x --key merge --value ask --by owner" \
           "--repo acme/widgets --key merge --value ask --by robot" "--repo acme/widgets --key merge --value ask"; do
  # shellcheck disable=SC2086
  ap set $bad >/dev/null 2>&1; rc=$?
  [ "$rc" = 1 ] && [ "$(snap)" = "$before" ] && ok "S8 refused, nothing written: set $bad" || no "S8 set $bad (rc=$rc)"
done
err="$(ap set --repo acme/widgets --key merge --value auto --by owner 2>&1 >/dev/null)"; rc=$?
[ "$rc" = 1 ] && [ "$(snap)" = "$before" ] && grep -q 'merge_auto_unavailable' <<<"$err" && grep -q '#700' <<<"$err" \
  && ok "S9 merge=auto ⇒ merge_auto_unavailable naming #700, nothing written" || no "S9 auto (rc=$rc err=$err)"
for b in 'not json' '{"schema_version":2,"repos":{}}' '{"repos":{}}'; do
  raw "$b"; before="$(snap)"; ap set --repo acme/widgets --key merge --value ask --by owner >/dev/null 2>&1; rc=$?
  [ "$rc" = 1 ] && [ "$(snap)" = "$before" ] && ok "S10 an unreadable/unknown-schema file ($b) is never overwritten" || no "S10 overwrote $b (rc=$rc)"
done
fresh; mkdir -p "$D"; : > "$D/automation.lock"
out="$(ap set --repo acme/widgets --key merge --value ask --by owner 2>&1)"; rc=$?
[ "$rc" = 1 ] && [ ! -e "$F" ] && grep -q profile_locked <<<"$out" && [ -f "$D/automation.lock" ] && ok "S11 a held lock ⇒ profile_locked, nothing written, the other writer's lock left alone" || no "S11 lock (rc=$rc)"
rm -f "$D/automation.lock"
ap set --repo acme/widgets --key merge --value ask --by owner >/dev/null; [ ! -e "$D/automation.lock" ] && ok "S12 the writer removes its own lock" || no "S12 lock left behind"
# a log that cannot be appended: the profile goes back to what it was
before_f="$(cat "$F")"; chmod 400 "$L"
ap set --repo acme/widgets --key merge --value never --by owner >/dev/null 2>&1; rc=$?
[ "$rc" = 1 ] && [ "$(cat "$F")" = "$before_f" ] && ok "S13 log append fails ⇒ exit 1 and the previous profile restored (every change is logged or does not happen)" || no "S13 (rc=$rc file=$(cat "$F"))"
chmod 600 "$L"
fresh; mkdir -p "$D"; : > "$L"; chmod 400 "$L"
ap set --repo acme/widgets --key merge --value never --by owner >/dev/null 2>&1; rc=$?
[ "$rc" = 1 ] && [ ! -e "$F" ] && ok "S14 log append fails on a first write ⇒ no profile file left" || no "S14 (rc=$rc)"
chmod 600 "$L"
ls "$D"/.automation.json.* >/dev/null 2>&1 && no "S15 a temp or backup file was left in $D" || ok "S15 no temp or backup file left behind"

echo "== R. report / get =="
fresh
out="$(ap report --json)"
jq -e '.schema_version == 1 and .file.state == "absent" and .log.state == "absent" and .repos == [] and .defaults == {merge:"ask",required_reviews:0,trust_unprotected:false} and .merge_auto.allowed == false and (.merge_auto.blocked_by | contains("#700"))' <<<"$out" >/dev/null \
  && ok "R1 no files ⇒ the envelope with absent states, defaults, merge_auto blocked by #700" || no "R1 $out"
ap set --repo acme/widgets --key merge --value never --by studio >/dev/null; ap set --repo acme/other --key required_reviews --value 1 --by owner >/dev/null
out="$(ap report)"
jq -e '[.repos[].repo] == ["acme/other","acme/widgets"] and (.repos[] | select(.repo == "acme/widgets") | .state == "ok" and .effective.merge == {value:"never",source:"profile"} and .effective.required_reviews == {value:0,source:"default"} and .log_matches_profile == true and (.changes | length) == 1 and .changes[0].by == "studio")' <<<"$out" >/dev/null \
  && ok "R2 two repos: effective values with their source, the change log per repo, log_matches_profile true" || no "R2 $out"
out="$(ap get --repo ACME/Widgets)"
jq -e '(.repos | length) == 1 and .repos[0].repo == "acme/widgets" and .repos[0].effective.merge.value == "never"' <<<"$out" >/dev/null && ok "R3 get --repo (mixed case) ⇒ one row" || no "R3 $out"
[ "$(ap get --repo acme/widgets --key merge)" = never ] && [ "$(ap get --repo acme/nobody --key required_reviews)" = 0 ] && ok "R4 get --key prints the effective value (default for an absent repo)" || no "R4"
jq -e '.repos[0].state == "absent" and .repos[0].effective.merge.source == "default" and .repos[0].log_matches_profile == true' <<<"$(ap get --repo acme/nobody)" >/dev/null && ok "R5 an absent repo ⇒ state absent, defaults" || no "R5"
# a hand edit the writer never logged
jq -c '.repos["acme/widgets"].merge = "ask"' "$F" > "$T/x" && mv "$T/x" "$F"
jq -e '.repos[0].log_matches_profile == false' <<<"$(ap get --repo acme/widgets)" >/dev/null && ok "R6 a hand edit ⇒ log_matches_profile false" || no "R6"
jq -c 'del(.repos["acme/widgets"])' "$F" > "$T/x" && mv "$T/x" "$F"
jq -e '.repos[] | select(.repo == "acme/widgets") | .state == "absent" and .log_matches_profile == false' <<<"$(ap report)" >/dev/null && ok "R7 a hand-deleted entry still listed (from the log) with log_matches_profile false" || no "R7"
for b in 'not json' '[]' '{"schema_version":"1","repos":{}}' '{"schema_version":1,"repos":[]}' '{"schema_version":1,"repos":{}} {}'; do
  raw "$b"; jq -e '.file.state == "unreadable" and all(.repos[]; .state == "unreadable" and .effective.merge.source == "default" and .log_matches_profile == null)' <<<"$(ap report)" >/dev/null \
    && ok "R8 unreadable file ($b) ⇒ file.state unreadable, every row defaults" || no "R8 $b"
done
raw '{"schema_version":3,"repos":{"acme/widgets":{"merge":"auto"}}}'
jq -e '.file.state == "schema_unknown" and .file.schema_version == 3 and (.repos[] | select(.repo == "acme/widgets") | .state == "schema_unknown" and .effective.merge.value == "ask")' <<<"$(ap report)" >/dev/null && ok "R9 schema_version 3 ⇒ schema_unknown, defaults" || no "R9"
raw '{"schema_version":1,"repos":{"acme/widgets":{"merge":"yes","after_merge":"continue"}}}'
jq -e '.repos[] | select(.repo == "acme/widgets") | .state == "invalid" and .effective.merge.source == "default" and .stored == {merge:"yes"} and .ignored_keys == ["after_merge"]' <<<"$(ap report)" >/dev/null && ok "R10 an invalid entry ⇒ invalid, defaults, stored + ignored_keys shown" || no "R10 $(ap report)"
raw '{"schema_version":1,"repos":{"acme/widgets":{"merge":"auto","after_merge":"continue"}}}'
jq -e '.repos[] | select(.repo == "acme/widgets") | .state == "ok" and .effective.merge == {value:"ask",source:"profile_capped"} and .ignored_keys == ["after_merge"]' <<<"$(ap report)" >/dev/null && ok "R11 stored auto while unavailable ⇒ ask (profile_capped); an unknown key is tolerated" || no "R11"
fresh; ap set --repo acme/widgets --key merge --value ask --by owner >/dev/null; printf 'garbage\n' >> "$L"
jq -e '.log.state == "unreadable" and (.repos[0].changes | length) == 1' <<<"$(ap report)" >/dev/null && ok "R12 a garbage log line ⇒ log.state unreadable, the good lines still shown" || no "R12"
# --root resolves the slug from origin (https and ssh forms); an unresolvable root ⇒ error, no rows
for u in https://github.com/Acme/Widgets.git git@github.com:acme/widgets.git; do
  rm -rf "$T/co"; git init -q "$T/co" && git -C "$T/co" remote add origin "$u"
  [ "$(jq -r '.repos[0].repo' <<<"$(ap get --root "$T/co")")" = acme/widgets ] && ok "R13 --root with origin $u ⇒ acme/widgets" || no "R13 $u"
done
rm -rf "$T/co"; mkdir -p "$T/co"
jq -e '.error == "slug_unresolved" and .repos == []' <<<"$(ap get --root "$T/co")" >/dev/null && ok "R14 --root with no origin ⇒ error slug_unresolved, no rows, exit 0" || no "R14"
ap report --bogus >/dev/null 2>&1; [ "$?" = 2 ] && ok "R15 an unknown argument ⇒ exit 2" || no "R15"

echo "== G. gate-read =="
fresh
[ "$(ap gate-read --repo acme/widgets)" = "ok ask 0 false" ] && ok "G1 no file ⇒ ok ask 0 false" || no "G1"
ap set --repo acme/widgets --key merge --value never --by owner >/dev/null; ap set --repo acme/widgets --key required_reviews --value 3 --by owner >/dev/null; ap set --repo acme/widgets --key trust_unprotected --value true --by owner >/dev/null
[ "$(ap gate-read --repo Acme/Widgets)" = "ok never 3 true" ] && [ "$(ap gate-read --repo acme/other)" = "ok ask 0 false" ] && ok "G2 a full entry ⇒ ok never 3 true; another repo ⇒ defaults" || no "G2"
for b in 'not json' '{"schema_version":2,"repos":{}}' '{"schema_version":1,"repos":{"acme/widgets":{"merge":"yes"}}}' '{"schema_version":1,"repos":{"acme/widgets":{"trust_unprotected":1}}}'; do
  raw "$b"; [ "$(ap gate-read --repo acme/widgets)" = "unreadable ask 0 false" ] && ok "G3 $b ⇒ unreadable" || no "G3 $b"
done
[ "$(env -u HOME bash "$SUT" gate-read --repo acme/widgets)" = "ok ask 0 false" ] && jq -e ".file.state == \"absent\" and .log.state == \"absent\"" <<<"$(env -u HOME bash "$SUT" report)" >/dev/null && ok "G4 HOME unset ⇒ no user scope ⇒ absent, defaults (ok ask 0 false)" || no "G4"
[ "$(ap gate-read --repo not-a-slug)" = "unreadable ask 0 false" ] && ok "G5 an invalid slug ⇒ unreadable" || no "G5"
raw '{"schema_version":1,"repos":{"acme/widgets":{"merge":"auto","required_reviews":1}}}'
[ "$(ap gate-read --repo acme/widgets)" = "ok ask 1 false" ] && [ "$(ap get --repo acme/widgets --key merge)" = ask ] \
  && ok "G6 a stored auto while unavailable ⇒ gate-read prints ask, the same as report/get (one cap, every surface)" || no "G6 $(ap gate-read --repo acme/widgets)"

echo "== M. mutants =="
M="$T/mut"; mkdir -p "$M"
sed 's/^AP_MERGE_AUTO_ALLOWED=0$/AP_MERGE_AUTO_ALLOWED=1/' "$SUT" > "$M/a.sh"
if [ -s "$M/a.sh" ] && ! cmp -s "$SUT" "$M/a.sh" && bash -n "$M/a.sh"; then
  fresh; AP_SUT="$M/a.sh" ap set --repo acme/widgets --key merge --value auto --by owner >/dev/null 2>&1; rc=$?
  [ "$rc" = 0 ] && [ "$(jq -r '.repos["acme/widgets"].merge' "$F")" = auto ] && [ "$(AP_SUT="$M/a.sh" ap get --repo acme/widgets --key merge)" = auto ] \
    && [ "$(AP_SUT="$M/a.sh" ap gate-read --repo acme/widgets)" = "ok auto 0 false" ] \
    && ok "M1 AP_MERGE_AUTO_ALLOWED=1 ⇒ set auto succeeds and reads auto in get and gate-read: S9, R11 and G6 depend on the constant" || no "M1 (rc=$rc)"
else no "M1 mutant not gated"; fi
sed '/printf .%s\\n. "\$line" >> "\$log"/s/printf .%s\\n. "\$line" >> "\$log"/true/' "$SUT" > "$M/b.sh"
if [ -s "$M/b.sh" ] && ! cmp -s "$SUT" "$M/b.sh" && bash -n "$M/b.sh"; then
  fresh; AP_SUT="$M/b.sh" ap set --repo acme/widgets --key merge --value never --by owner >/dev/null 2>&1
  [ ! -s "$L" ] && jq -e '.repos[0].log_matches_profile == false' <<<"$(ap get --repo acme/widgets)" >/dev/null \
    && ok "M2 the log append removed ⇒ no log line and the reader flags the change: S4 depends on it" || no "M2"
else no "M2 mutant not gated"; fi

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
