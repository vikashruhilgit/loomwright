#!/usr/bin/env bash
# test-resolve-routing.sh — direct unit tests for resolve-routing.sh
#
# Covers the resolver's contract (docs/PROVIDER_ROUTING.md): the closed read-seat
# and write-seat lists, the no-routing default for every seat, the string / array
# seat values, the malformed-input reasons, the five-step precedence (each step its
# own leg), the user-scope consent rule, the unavailable-provider fallback / strict
# split, and the write seats' per-seat write grant (write_not_granted) and
# no-inheritance rule.
#
# ISOLATION: the resolver runs from a COPY of the scripts in a scratch plugin tree,
# so the test can add stub provider-table entries without touching the repo; HOME
# is a scratch dir (the real operator's egress.json is never read); the repo under
# test is a scratch git repo with a pinned `origin` so its slug is hermetic; stub
# provider CLIs are PATH-stub files. Nothing touches the network.
#
# EXIT: 0 on full pass, 1 on any failure.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SRC_ROUTING="$SCRIPT_DIR/resolve-routing.sh"
SRC_EGRESS="$SCRIPT_DIR/resolve-egress-config.sh"

for f in "$SRC_ROUTING" "$SRC_EGRESS"; do
  [ -f "$f" ] || { echo "FATAL  missing $f" >&2; exit 1; }
done
command -v jq >/dev/null 2>&1 || { echo "FATAL  jq required" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "FATAL  git required" >&2; exit 1; }

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS  $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL  $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
assert_eq() {
  if [ "$2" = "$3" ]; then pass "$1"; else fail "$1  expected='$2' actual='$3'"; fi
}

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM

# ---- scratch plugin tree: real scripts + real provider table + three stubs ------
TAG="$$"
PLUGIN="$TMP/plugin"
mkdir -p "$PLUGIN/scripts/adapters/providers" "$TMP/bin"
cp "$SRC_ROUTING" "$SRC_EGRESS" "$PLUGIN/scripts/"
cp "$SCRIPT_DIR"/adapters/providers/provider-*.sh "$PLUGIN/scripts/adapters/providers/"
RESOLVER="$PLUGIN/scripts/resolve-routing.sh"

# teststub: granted + installed. teststubgone: granted, CLI never on PATH.
# teststubnog: installed but never granted.
make_provider() { # $1=name $2=cli
  printf 'PROVIDER_CLI_NAME="%s"\n' "$2" > "$PLUGIN/scripts/adapters/providers/provider-$1.sh"
}
make_provider teststub "teststub-cli-$TAG"
make_provider teststubgone "teststubgone-cli-$TAG"
make_provider teststubnog "teststubnog-cli-$TAG"
for c in "teststub-cli-$TAG" "teststubnog-cli-$TAG"; do
  printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/$c"
  chmod +x "$TMP/bin/$c"
done

# ---- scratch HOME with a user-scope grant, scratch repo with a pinned slug ------
SLUG="routing-owner/routing-repo"
H="$TMP/home"
EGRESS_FILE="$H/.claude/loomwright/egress.json"
mkdir -p "$(dirname "$EGRESS_FILE")"
export HOME="$H"
write_grants() { # $1 = JSON array for repos.<SLUG>.providers
  printf '{"schema_version":1,"repos":{"%s":{"providers":%s}}}' "$SLUG" "$1" > "$EGRESS_FILE"
}
write_grants '["teststub","teststubgone"]'
write_egress() { # $1 = JSON array for .providers, $2 = JSON object for .write_grants
  printf '{"schema_version":1,"repos":{"%s":{"providers":%s,"write_grants":%s}}}' "$SLUG" "$1" "$2" > "$EGRESS_FILE"
}

REPO="$TMP/repo"
mkdir -p "$REPO/.supervisor"
git -C "$REPO" init -q
git -C "$REPO" remote add origin "https://github.com/${SLUG}.git"

cfg() { printf '%s' "$1" > "$REPO/.supervisor/config.json"; }
nocfg() { rm -f "$REPO/.supervisor/config.json"; }

rr() { # resolver run inside the scratch repo; stub dir first on PATH
  ( cd "$REPO" && PATH="$TMP/bin:$PATH" bash "$RESOLVER" "$@" )
}
field() { printf '%s\n' "$1" | sed -nE "s/^$2=(.*)\$/\1/p" | head -n 1; }

# expect <label> <expected PROVIDER> <expected MODEL> <expected SOURCE> <expected REASON> <args...>
expect() {
  local label="$1" ep="$2" em="$3" es="$4" er="$5" out rc
  shift 5
  out="$(rr "$@")"; rc=$?
  assert_eq "$label rc=0" "0" "$rc"
  assert_eq "$label PROVIDER" "$ep" "$(field "$out" PROVIDER)"
  assert_eq "$label MODEL" "$em" "$(field "$out" MODEL)"
  assert_eq "$label SOURCE" "$es" "$(field "$out" SOURCE)"
  assert_eq "$label REASON" "$er" "$(field "$out" REASON)"
}

echo "==== Group 1: the closed seat list (seats) ===="
SEATS_OUT="$(rr seats)"
assert_eq "seats rc=0" "0" "$?"
BAD_ARITY="$(printf '%s\n' "$SEATS_OUT" | awk 'NF != 4 {print $0}')"
assert_eq "seats every line has 4 fields" "" "$BAD_ARITY"
DUPES="$(printf '%s\n' "$SEATS_OUT" | awk '{print $1}' | sort | uniq -d)"
assert_eq "seats ids are unique" "" "$DUPES"
BAD_HOME=""
BAD_VALIDATOR=""
while read -r sid home marker validator; do
  [ -f "$PLUGIN_ROOT/$home" ] || BAD_HOME="$BAD_HOME $sid($home)"
  if [ "$validator" != "-" ] && [ ! -f "$SCRIPT_DIR/$validator" ]; then BAD_VALIDATOR="$BAD_VALIDATOR $sid($validator)"; fi
done <<EOF
$SEATS_OUT
EOF
assert_eq "seats every home file exists" "" "$BAD_HOME"
assert_eq "seats every validator script exists" "" "$BAD_VALIDATOR"
# AC14: the conductor roles are not seats.
for conductor in worker supervisor supervisor_runner execute_manager context_keeper main_session autonomous automate drain_runner task_completed; do
  if printf '%s\n' "$SEATS_OUT" | awk '{print $1}' | grep -qx "$conductor"; then
    fail "conductor $conductor must not be a seat"
  else
    pass "conductor $conductor is not a seat"
  fi
done
expect "seat worker resolves (a write seat, no routing => default)" claude "" default "" seat worker
rr seats extra >/dev/null 2>&1; assert_eq "seats with extra arg is a usage error" "2" "$?"

echo ""
echo "==== Group 1b: the closed write-seat list (write-seats) ===="
WSEATS_OUT="$(rr write-seats)"
assert_eq "write-seats rc=0" "0" "$?"
WIDS="$(printf '%s\n' "$WSEATS_OUT" | awk '{print $1}' | sort | tr '\n' ' ')"
assert_eq "write-seats are exactly worker, heal_fix, drain_fix" "drain_fix heal_fix worker " "$WIDS"
assert_eq "write-seats every line has 2 fields" "" "$(printf '%s\n' "$WSEATS_OUT" | awk 'NF != 2 {print $0}')"
BAD_WHOME=""
while read -r wid whome; do
  [ -f "$PLUGIN_ROOT/$whome" ] || BAD_WHOME="$BAD_WHOME $wid($whome)"
done <<EOF
$WSEATS_OUT
EOF
assert_eq "write-seats every home file exists" "" "$BAD_WHOME"
# A write seat is never a read seat: `seats` stays the read-only list.
OVERLAP="$( { printf '%s\n' "$SEATS_OUT" | awk '{print $1}'; printf '%s\n' "$WSEATS_OUT" | awk '{print $1}'; } | sort | uniq -d )"
assert_eq "no write-seat id is listed by seats" "" "$OVERLAP"
rr write-seats extra >/dev/null 2>&1; assert_eq "write-seats with extra arg is a usage error" "2" "$?"

echo ""
echo "==== Group 2: no routing block => every seat resolves to Claude (AC1) ===="
nocfg
while read -r sid _rest; do
  out="$(rr seat "$sid")"; rc=$?
  assert_eq "default $sid" "claude|||default|" "$(field "$out" PROVIDER)|$(field "$out" MODEL)||$(field "$out" SOURCE)|$(field "$out" REASON)"
  assert_eq "default $sid rc=0" "0" "$rc"
  assert_eq "default $sid SEAT echoed" "$sid" "$(field "$out" SEAT)"
  assert_eq "default $sid ON_UNAVAILABLE" "fallback_to_default" "$(field "$out" ON_UNAVAILABLE)"
done <<EOF
$SEATS_OUT
$WSEATS_OUT
EOF
cfg '{"unrelated":true}'
expect "config without routing key" claude "" default "" seat heal_voter
cfg '{"routing":{}}'
expect "empty routing object" claude "" default "" seat heal_voter

echo ""
echo "==== Group 3: seat values — string split and ordered array (AC2) ===="
cfg '{"routing":{"seats":{"red_team":"teststub:gpt-5"}}}'
expect "string splits on first colon" teststub gpt-5 config "" seat red_team
cfg '{"routing":{"seats":{"red_team":"teststub:vendor/model:high"}}}'
expect "only the FIRST colon splits" teststub vendor/model:high config "" seat red_team
cfg '{"routing":{"seats":{"red_team":"teststub"}}}'
expect "no model => empty MODEL" teststub "" config "" seat red_team
cfg '{"routing":{"seats":{"red_team":["teststubnog:a","teststubgone:b","teststub:c","claude"]}}}'
expect "array: first granted AND installed wins (skips ungranted, skips uninstalled)" teststub c config "" seat red_team
cfg '{"routing":{"seats":{"red_team":["teststubgone","claude"]}}}'
expect "array: claude entry after an unavailable one wins" claude "" config "" seat red_team
cfg '{"routing":{"seats":{"red_team":"teststub:x"}}}'
out="$(rr seat red_team)"
assert_eq "on_unavailable absent reads fallback_to_default" "fallback_to_default" "$(field "$out" ON_UNAVAILABLE)"
cfg '{"routing":{"seats":{"red_team":"claude:sonnet"}}}'
expect "explicit claude needs no grant" claude sonnet config "" seat red_team

echo ""
echo "==== Group 4: malformed input => Claude with a named REASON (AC3) ===="
cfg 'not json at all'
expect "unparseable config" claude "" default config_unparseable seat red_team
cfg '[1,2]'
expect "config that is an array" claude "" default config_unparseable seat red_team
cfg '{"a":1}{"b":2}'
expect "config with two JSON documents" claude "" default config_unparseable seat red_team
: > "$REPO/.supervisor/config.json"
expect "empty config file" claude "" default config_unparseable seat red_team
cfg '{"routing":"teststub"}'
expect "routing not an object" claude "" default config_unparseable seat red_team
cfg '{"routing":{"seats":["teststub"]}}'
expect "routing.seats not an object" claude "" default config_unparseable seat red_team
cfg '{"routing":{"on_unavailable":"sometimes"}}'
expect "unknown on_unavailable value" claude "" default config_unparseable seat red_team
cfg '{"routing":{"default":"teststub"}}'
expect "routing.default other than claude" claude "" default routing_default_not_claude seat red_team
cfg '{"routing":{"default":"claude"}}'
expect "routing.default claude is fine" claude "" default "" seat red_team
cfg '{"routing":{"seats":{"not_a_seat":"teststub"}}}'
expect "config seat key not in seats" claude "" default unknown_seat seat red_team
cfg '{"routing":{"seats":{"red_team":"../../etc/x"}}}'
expect "provider name with path chars" claude "" config invalid_provider seat red_team
cfg '{"routing":{"seats":{"red_team":"nosuchprovider"}}}'
expect "provider with no table file" claude "" config invalid_provider seat red_team
cfg '{"routing":{"seats":{"red_team":"teststub:bad model"}}}'
expect "model failing its allowlist" claude "" config invalid_provider seat red_team
cfg '{"routing":{"seats":{"red_team":["teststub","nosuchprovider"]}}}'
expect "one bad entry poisons the whole list" claude "" config invalid_provider seat red_team
cfg '{"routing":{"seats":{"red_team":[]}}}'
expect "empty preference list" claude "" config invalid_provider seat red_team
cfg '{"routing":{"seats":{"red_team":42}}}'
expect "seat value of the wrong type" claude "" config invalid_provider seat red_team
cfg '{"routing":{"seats":{"red_team":"teststub\nclaude"}}}'
expect "newline inside a seat value" claude "" config invalid_provider seat red_team
nocfg
expect "unknown seat argument" claude "" default unknown_seat seat not_a_seat
expect "--route naming an unknown seat" claude "" default unknown_seat seat red_team --route not_a_seat=teststub
expect "--route with an invalid provider" claude "" route_flag invalid_provider seat red_team --route 'red_team=bad!name'
# usage errors exit 2
rr >/dev/null 2>&1; assert_eq "no subcommand is a usage error" "2" "$?"
rr bogus >/dev/null 2>&1; assert_eq "unknown subcommand is a usage error" "2" "$?"
rr seat >/dev/null 2>&1; assert_eq "seat without an id is a usage error" "2" "$?"
rr seat red_team --route nonsense >/dev/null 2>&1; assert_eq "--route without = is a usage error" "2" "$?"
rr seat red_team --route >/dev/null 2>&1; assert_eq "--route without a value is a usage error" "2" "$?"
rr seat red_team --repo "$TMP/does-not-exist" >/dev/null 2>&1; assert_eq "--repo missing dir is a usage error" "2" "$?"
rr seat red_team --bogus >/dev/null 2>&1; assert_eq "unknown flag is a usage error" "2" "$?"
rr seat $'red_team\nPROVIDER=cursor' >/dev/null 2>&1; assert_eq "seat id with a newline is a usage error (no forged KEY line)" "2" "$?"
out="$(rr seat 'not a seat')"
assert_eq "odd seat id => one PROVIDER line, unknown_seat" "1|unknown_seat" "$(printf '%s\n' "$out" | grep -c '^PROVIDER=')|$(field "$out" REASON)"

echo ""
echo "==== Group 5: precedence — one leg per step (AC4) ===="
# MODEL names the winner: flag=f, route=r, config=c, alias=a.
FULL='{"voter_provider":"teststub:a","routing":{"seats":{"heal_voter":"teststub:c","red_team":"teststub:c"}}}'
cfg "$FULL"
expect "heal_voter: --voter-provider flag beats everything" teststub f flag "" seat heal_voter --voter-provider teststub:f --route heal_voter=teststub:r
expect "heal_voter: --route beats config and alias" teststub r route_flag "" seat heal_voter --route heal_voter=teststub:r
expect "heal_voter: routing.seats beats the alias" teststub c config "" seat heal_voter
cfg '{"voter_provider":"teststub:a"}'
expect "heal_voter: the .voter_provider alias beats the default" teststub a voter_provider_alias "" seat heal_voter
nocfg
expect "heal_voter: nothing set is the default" claude "" default "" seat heal_voter
cfg "$FULL"
expect "other seat: --route beats config" teststub r route_flag "" seat red_team --route red_team=teststub:r
expect "other seat: routing.seats beats the default" teststub c config "" seat red_team
expect "other seat: --voter-provider does not apply" teststub c config "" seat red_team --voter-provider teststub:f
expect "other seat: the alias does not apply" claude "" default "" seat code_reviewer
expect "a --route for ANOTHER seat is ignored here" teststub c config "" seat red_team --route code_reviewer=teststub:r
expect "repeated --route: the last one wins" teststub r2 route_flag "" seat red_team --route red_team=teststub:r1 --route red_team=teststub:r2
expect "empty --voter-provider value falls through" teststub r route_flag "" seat heal_voter --voter-provider "" --route heal_voter=teststub:r

echo ""
echo "==== Group 6: consent is user scope only (AC7) ===="
cfg '{"routing":{"seats":{"red_team":"teststubnog:m"}}}'
expect "installed but no grant => provider_not_granted" claude "" config provider_not_granted seat red_team
cfg '{"routing":{"on_unavailable":"strict","seats":{"red_team":"teststubnog:m"}}}'
expect "provider_not_granted regardless of strict" claude "" config provider_not_granted seat red_team
cfg '{"routing":{"seats":{"red_team":"cursor:gpt-5"}}}'
expect "real cursor entry, no grant for it => provider_not_granted" claude "" config provider_not_granted seat red_team
# The repo asking is not a grant: it appears only under REPO_REQUESTED_PROVIDERS.
REQ_OUT="$( cd "$REPO" && bash "$PLUGIN/scripts/resolve-egress-config.sh" )"
assert_eq "repo request is informational" "cursor" "$(field "$REQ_OUT" REPO_REQUESTED_PROVIDERS)"
assert_eq "repo request grants nothing" "teststub,teststubgone" "$(field "$REQ_OUT" PROVIDER_GRANTS)"
# A planted grant in the REPO's own config is ignored.
cfg '{"providers":["teststubnog"],"repos":{"x":{"providers":["teststubnog"]}},"routing":{"seats":{"red_team":"teststubnog"}}}'
expect "a grant written into the repo config grants nothing" claude "" config provider_not_granted seat red_team
# No user-scope file at all.
mv "$EGRESS_FILE" "$H/egress.json.off"
cfg '{"routing":{"seats":{"red_team":"teststub"}}}'
expect "no egress.json => provider_not_granted" claude "" config provider_not_granted seat red_team
printf 'not json' > "$EGRESS_FILE"
expect "malformed egress.json => provider_not_granted (fail closed)" claude "" config provider_not_granted seat red_team
rm -f "$EGRESS_FILE"
mv "$H/egress.json.off" "$EGRESS_FILE"
# A grant for a DIFFERENT repo slug does not carry over.
printf '{"schema_version":1,"repos":{"other/repo":{"providers":["teststub"]}}}' > "$EGRESS_FILE"
expect "grant keyed to another repo => provider_not_granted" claude "" config provider_not_granted seat red_team
write_grants '["teststub","teststubgone"]'
expect "granted + installed => the provider" teststub "" config "" seat red_team

echo ""
echo "==== Group 7: granted but CLI not on PATH (AC9) ===="
cfg '{"routing":{"seats":{"red_team":"teststubgone:m"}}}'
expect "fallback_to_default (absent) => Claude + provider_unavailable" claude "" config provider_unavailable seat red_team
cfg '{"routing":{"on_unavailable":"fallback_to_default","seats":{"red_team":"teststubgone:m"}}}'
expect "fallback_to_default (explicit)" claude "" config provider_unavailable seat red_team
cfg '{"routing":{"on_unavailable":"strict","seats":{"red_team":"teststubgone:m"}}}'
out="$(rr seat red_team)"
assert_eq "strict => PROVIDER empty" "" "$(field "$out" PROVIDER)"
assert_eq "strict => REASON" "provider_unavailable_strict" "$(field "$out" REASON)"
assert_eq "strict => MODEL empty" "" "$(field "$out" MODEL)"
assert_eq "strict => ON_UNAVAILABLE echoed" "strict" "$(field "$out" ON_UNAVAILABLE)"
assert_eq "strict output still has a PROVIDER= line" "1" "$(printf '%s\n' "$out" | grep -c '^PROVIDER=$')"
cfg '{"routing":{"on_unavailable":"strict","seats":{"red_team":["teststubgone","teststub:ok"]}}}'
expect "strict + array: a later installed entry still wins" teststub ok config "" seat red_team
cfg '{"routing":{"on_unavailable":"strict","seats":{"red_team":["teststubnog","teststubgone"]}}}'
expect "strict + array: ungranted then granted-missing => strict" "" "" config provider_unavailable_strict seat red_team
cfg '{"routing":{"on_unavailable":"strict","seats":{"red_team":["teststubnog"]}}}'
expect "strict + only ungranted entries => provider_not_granted" claude "" config provider_not_granted seat red_team
cfg '{"routing":{"on_unavailable":"strict"}}'
expect "strict with nothing routed stays default" claude "" default "" seat red_team
nocfg
expect "--route + unavailable provider (no config) falls back" claude "" route_flag provider_unavailable seat red_team --route red_team=teststubgone

echo ""
echo "==== Group 8: --repo points the resolver at another checkout ===="
OTHER="$TMP/other"
mkdir -p "$OTHER/.supervisor"
git -C "$OTHER" init -q
git -C "$OTHER" remote add origin "https://github.com/${SLUG}.git"
printf '{"routing":{"seats":{"red_team":"teststub:other"}}}' > "$OTHER/.supervisor/config.json"
nocfg
out="$( cd "$TMP" && PATH="$TMP/bin:$PATH" bash "$RESOLVER" seat red_team --repo "$OTHER" )"
assert_eq "--repo reads that repo's config" "teststub|other|config" "$(field "$out" PROVIDER)|$(field "$out" MODEL)|$(field "$out" SOURCE)"

echo ""
echo "==== Group 8b: write seats — precedence, no inheritance, per-seat write grant ===="
# teststub is read-granted throughout; the write grant is what varies.
write_egress '["teststub","teststubgone"]' '{"worker":["teststub","teststubgone"]}'
nocfg
expect "write seat: nothing set is the default" claude "" default "" seat worker
cfg '{"routing":{"seats":{"worker":"teststub:c"}}}'
expect "write seat: routing.seats.worker routes (read + write grant)" teststub c config "" seat worker
expect "write seat: --route beats config" teststub r route_flag "" seat worker --route worker=teststub:r
expect "write seat: --voter-provider does not apply" teststub c config "" seat worker --voter-provider teststub:f
expect "a routing.seats.worker key is not unknown_seat for a read seat" claude "" default "" seat red_team
nocfg
expect "write seat: --route alone routes" teststub r route_flag "" seat worker --route worker=teststub:r
# D2: an unset fix seat never inherits the worker's provider — even with its own write grant.
write_egress '["teststub","teststubgone"]' '{"worker":["teststub"],"heal_fix":["teststub"],"drain_fix":["teststub"]}'
cfg '{"routing":{"seats":{"worker":"teststub:c"}}}'
expect "D2: unset heal_fix resolves claude/default while worker is routed" claude "" default "" seat heal_fix
expect "D2: unset drain_fix resolves claude/default while worker is routed" claude "" default "" seat drain_fix
expect "D2: worker itself still routes" teststub c config "" seat worker
cfg '{"routing":{"seats":{"worker":"teststub:c","heal_fix":"teststub:h"}}}'
expect "a fix seat with its own key routes on its own entry" teststub h config "" seat heal_fix
# AC3: the write grant is per seat and separate from the read grant.
write_egress '["teststub","teststubgone"]' '{}'
cfg '{"routing":{"seats":{"worker":"teststub:c"}}}'
expect "read grant without write grant => write_not_granted" claude "" config write_not_granted seat worker
cfg '{"routing":{"on_unavailable":"strict","seats":{"worker":"teststub:c"}}}'
expect "write_not_granted regardless of strict" claude "" config write_not_granted seat worker
cfg '{"routing":{"on_unavailable":"fallback_to_default","seats":{"worker":"teststub:c"}}}'
expect "write_not_granted under explicit fallback_to_default" claude "" config write_not_granted seat worker
write_egress '["teststub","teststubgone"]' '{"heal_fix":["teststub"]}'
expect "a write grant for ANOTHER seat does not carry over" claude "" config write_not_granted seat worker
write_egress '["teststubgone"]' '{"worker":["teststub"]}'
expect "write grant without read grant => provider_not_granted" claude "" config provider_not_granted seat worker
write_egress '["teststub"]' '{"worker":"teststub"}'
expect "a write_grants value that is not an array grants nothing" claude "" config write_not_granted seat worker
mv "$EGRESS_FILE" "$H/egress.json.off"
expect "no egress.json => provider_not_granted for a write seat" claude "" config provider_not_granted seat worker
mv "$H/egress.json.off" "$EGRESS_FILE"
# A write grant planted in the repo's own config grants nothing.
write_egress '["teststub"]' '{}'
cfg '{"write_grants":{"worker":["teststub"]},"repos":{"x":{"write_grants":{"worker":["teststub"]}}},"routing":{"seats":{"worker":"teststub"}}}'
expect "a write grant written into the repo config grants nothing" claude "" config write_not_granted seat worker
# Arrays: an ungranted entry and a read-only-granted entry => write_not_granted (the more specific).
cfg '{"routing":{"seats":{"worker":["teststubnog","teststub"]}}}'
expect "array: ungranted + write-ungranted => write_not_granted" claude "" config write_not_granted seat worker
write_egress '["teststub","teststubgone"]' '{"worker":["teststub"]}'
cfg '{"routing":{"seats":{"worker":["teststubgone","teststub:w"]}}}'
expect "array: a write-ungranted entry is skipped, the next fully granted one wins" teststub w config "" seat worker
# Fully granted but the CLI is missing => on_unavailable, as for a read seat.
write_egress '["teststub","teststubgone"]' '{"worker":["teststubgone"]}'
cfg '{"routing":{"seats":{"worker":"teststubgone"}}}'
expect "write seat granted, CLI missing => provider_unavailable" claude "" config provider_unavailable seat worker
cfg '{"routing":{"on_unavailable":"strict","seats":{"worker":"teststubgone"}}}'
expect "write seat granted, CLI missing, strict => empty PROVIDER" "" "" config provider_unavailable_strict seat worker
# claude needs no grant on a write seat either.
write_egress '[]' '{}'
cfg '{"routing":{"seats":{"worker":"claude:sonnet"}}}'
expect "write seat: explicit claude needs no grant" claude sonnet config "" seat worker
# A read seat never needs a write grant.
write_egress '["teststub"]' '{}'
cfg '{"routing":{"seats":{"red_team":"teststub"}}}'
expect "read seat: routes with the read grant alone" teststub "" config "" seat red_team
write_grants '["teststub","teststubgone"]'
nocfg

echo ""
echo "==== Group 8c: a worktree marked to its run root reads the run root's config ===="
# The drain worktree shape: dispatch-pr-review.sh runs from the run root (Supervisor
# step 5.5 and the gh-pr-create hook both), adds a linked worktree and runs
# `run-root.sh mark` on it. `.supervisor/` is gitignored, so the worktree has no config.
# A second scratch tree carries run-root.sh beside the resolver; PLUGIN (above) does
# not, so its legs keep proving the fallback when run-root.sh is absent.
PLUGIN_RR="$TMP/plugin-rr"
mkdir -p "$PLUGIN_RR/scripts"
cp -R "$PLUGIN/scripts/." "$PLUGIN_RR/scripts/"
cp "$SCRIPT_DIR/run-root.sh" "$PLUGIN_RR/scripts/"
RESOLVER_RR="$PLUGIN_RR/scripts/resolve-routing.sh"
RR_MAIN="$TMP/rr-main"
mkdir -p "$RR_MAIN"
git -C "$RR_MAIN" init -q
git -C "$RR_MAIN" remote add origin "https://github.com/${SLUG}.git"
printf '.supervisor/\n' > "$RR_MAIN/.gitignore"
git -C "$RR_MAIN" add .gitignore
git -C "$RR_MAIN" -c user.email=t@t.t -c user.name=t -c commit.gpgsign=false commit -qm base
mkdir -p "$RR_MAIN/.supervisor"
printf '{"routing":{"on_unavailable":"strict","seats":{"drain_fix":"teststub:m1"}}}' > "$RR_MAIN/.supervisor/config.json"
write_egress '["teststub","teststubgone"]' '{"drain_fix":["teststub"]}'
RR_WT="$TMP/rr-main-review-x"
git -C "$RR_MAIN" worktree add -q --detach "$RR_WT" HEAD 2>/dev/null
RR_UNLINKED="$TMP/rr-main-unlinked"
git -C "$RR_MAIN" worktree add -q --detach "$RR_UNLINKED" HEAD 2>/dev/null
bash "$SCRIPT_DIR/run-root.sh" mark "$RR_WT" "$RR_MAIN" >/dev/null 2>&1
assert_eq "fixture: the drain worktree holds no config of its own" "absent" "$( [ -e "$RR_WT/.supervisor/config.json" ] && echo present || echo absent )"
# rr8c's stderr is kept, not dropped: the run-root block's guards (a readable
# run-root.sh, a sourced lw_run_root) fail only on stderr when broken — stdout is the
# same fallback either way — so every clean leg below must leave RR8C_ERR empty.
RR8C_ERR="$TMP/rr8c.err"
: > "$RR8C_ERR"
rr8c() { # <dir> <resolver> <args...> — run <resolver> from <dir>
  local d="$1" r="$2"; shift 2
  ( cd "$d" && PATH="$TMP/bin:$PATH" bash "$r" "$@" 2>>"$RR8C_ERR" )
}
triple() { printf '%s|%s|%s|%s' "$(field "$1" PROVIDER)" "$(field "$1" MODEL)" "$(field "$1" SOURCE)" "$(field "$1" ON_UNAVAILABLE)"; }
OUT_MAIN="$(rr8c "$RR_MAIN" "$RESOLVER_RR" seat drain_fix)"
assert_eq "primary checkout: drain_fix routes from its config" "teststub|m1|config|strict" "$(triple "$OUT_MAIN")"
OUT_WT="$(rr8c "$RR_WT" "$RESOLVER_RR" seat drain_fix)"
assert_eq "marked drain worktree: the SAME provider/model/source as the primary" "$(triple "$OUT_MAIN")" "$(triple "$OUT_WT")"
mkdir -p "$RR_WT/sub"
assert_eq "a subdir of the marked worktree resolves the run root too" "$(triple "$OUT_MAIN")" "$(triple "$(rr8c "$RR_WT/sub" "$RESOLVER_RR" seat drain_fix)")"
assert_eq "--repo naming the marked worktree resolves the run root" "$(triple "$OUT_MAIN")" "$(triple "$(rr8c "$TMP" "$RESOLVER_RR" seat drain_fix --repo "$RR_WT")")"
assert_eq "a marked worktree's output is still exactly six lines" "6" "$(printf '%s\n' "$OUT_WT" | grep -c .)"
assert_eq "unlinked worktree keeps the given dir (no config there => default)" "claude||default|fallback_to_default" "$(triple "$(rr8c "$RR_UNLINKED" "$RESOLVER_RR" seat drain_fix)")"
mkdir -p "$TMP/rr-notrepo"
assert_eq "non-repo dir keeps the given dir" "claude||default|fallback_to_default" "$(triple "$(rr8c "$TMP/rr-notrepo" "$RESOLVER_RR" seat drain_fix)")"
mkdir -p "$RR_MAIN/sub/.supervisor"
assert_eq "a subdir of an unlinked primary keeps the given dir (today's behaviour)" "claude||default|fallback_to_default" "$(triple "$(rr8c "$RR_MAIN/sub" "$RESOLVER_RR" seat drain_fix)")"
assert_eq "no run-root.sh beside the resolver: the marked worktree keeps the given dir" "claude||default|fallback_to_default" "$(triple "$(rr8c "$RR_WT" "$RESOLVER" seat drain_fix)")"
assert_eq "every clean run-root leg above wrote nothing to stderr (a guard's failure shows only there)" "" "$(cat "$RR8C_ERR")"
RR_LINK="$(git -C "$RR_WT" rev-parse --absolute-git-dir)/loomwright-run-root"
cp "$RR_LINK" "$TMP/rr-link.bak"
printf '%s\n' "$TMP/rr-gone" > "$RR_LINK"
RR_DANGLE_ERR="$( cd "$RR_WT" && PATH="$TMP/bin:$PATH" bash "$RESOLVER_RR" seat drain_fix 2>&1 >/dev/null )"
assert_eq "dangling link keeps the given dir" "claude||default|fallback_to_default" "$(triple "$(rr8c "$RR_WT" "$RESOLVER_RR" seat drain_fix)")"
assert_eq "dangling link is named on stderr" "1" "$(printf '%s\n' "$RR_DANGLE_ERR" | grep -c "^run_root_link_dangling: $TMP/rr-gone\$")"
cp "$TMP/rr-link.bak" "$RR_LINK"
printf 'not json' > "$RR_MAIN/.supervisor/config.json"
assert_eq "marked worktree + malformed run-root config => config_unparseable (fail CLOSED)" "claude|config_unparseable" "$(o="$(rr8c "$RR_WT" "$RESOLVER_RR" seat drain_fix)"; printf '%s|%s' "$(field "$o" PROVIDER)" "$(field "$o" REASON)")"
git -C "$RR_MAIN" worktree remove --force "$RR_WT" >/dev/null 2>&1
git -C "$RR_MAIN" worktree remove --force "$RR_UNLINKED" >/dev/null 2>&1
write_grants '["teststub","teststubgone"]'

echo ""
echo "==== Group 9: docs/PROVIDER_ROUTING.md keeps its contract ===="
DOC="$PLUGIN_ROOT/docs/PROVIDER_ROUTING.md"
if [ -f "$DOC" ]; then
  assert_eq "doc has the Routed seat protocol section" "1" "$(grep -c '^## Routed seat protocol' "$DOC")"
  assert_eq "doc points at resolve-routing.sh seats for the seat list" "1" "$( [ "$(grep -c 'resolve-routing.sh seats' "$DOC")" -ge 1 ] && echo 1 || echo 0 )"
  assert_eq "doc states an empty PROVIDER takes the seat's degraded path" "1" "$(grep -qi 'empty `PROVIDER`' "$DOC" && echo 1 || echo 0)"
  # The doc must not restate the whole seat list (it lives only in the `seats` arm).
  RESTATED=0
  MISSING=0
  while read -r sid _rest; do
    if grep -q "\`$sid\`" "$DOC"; then RESTATED=$((RESTATED + 1)); else MISSING=$((MISSING + 1)); fi
  done <<EOF
$SEATS_OUT
EOF
  assert_eq "doc does not restate every seat id" "1" "$( [ "$MISSING" -ge 1 ] && echo 1 || echo 0 )"
else
  fail "docs/PROVIDER_ROUTING.md missing"
fi

echo ""
TOTAL=$((PASS_COUNT + FAIL_COUNT))
echo "=========================================="
echo "RESULT  total=$TOTAL  passed=$PASS_COUNT  failed=$FAIL_COUNT"
echo "=========================================="
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
