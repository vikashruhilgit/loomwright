#!/usr/bin/env bash
# test-setup-status.sh — self-test for setup-status.sh (the one machine-readable `/setup` status).
#
# Runs the REAL script and the REAL helpers it reuses, in mktemp -d fixtures only: HOME relocated,
# `env -i` so the caller's DB_* / webhook / OTel env never leaks in, a failing `gh` stub first on PATH,
# and the docker / bd seams (LOOMWRIGHT_DOCKER_BIN / LOOMWRIGHT_BD_BIN) pointed at stubs. A case about
# one module runs against a one-row copy of the Pattern 2 registry (the LOOMWRIGHT_SETUP_REGISTRY
# seam), so only that module's check runs; the cases about the whole object use the real registry.
#
# One case per acceptance criterion (case_ac*), then per-module coverage (leg_*), then MUTANTS: each
# case_ac* is re-run against a mutated copy of setup-status.sh and must FAIL there — the evidence that
# the case pins the behaviour, not just observes it. A mutation that no longer matches exactly one
# line of the script is itself a failure (the pin drifted).
#
#   case_ac1_registry    rows = the registry's modules, in order, once each; a planted row gets a row
#   case_ac2_shape       the row contract: six keys, closed state/fix_kind sets, fix null iff done
#   case_ac3_providers   the `voter_provider` alias (no `.routing` at all) resolves done
#   case_ac4_providers   a seat that falls back to Claude WITH a reason is partial with that token
#   case_ac5_endpoint    every malformed OTLP endpoint is partial, never done
#   case_ac6_loopback    every loopback / any-address spelling is LOCAL (stack checked), others external
#   case_ac6_stack       local-stack outcomes: healthy / booting / copy missing / down / docker
#                        absent, failing, past its bound
#   case_ac7_robust      exit 0 + valid strict-UTF-8 JSON for any argument / env; -h plain text
#   case_ac8_home        HOME unset or empty: every row unknown with inputs ["HOME"]
#   case_ac9_root        --root at a subdirectory / .git / .git/refs = the work tree; bare refused
#   case_ac10_secrets    no planted credential in any field; scrub before the cap, longest first
#   case_ac11_offline    offline: nothing written (git status --porcelain --ignored unchanged, AC14),
#                        origin/HEAD not written, base-branch unknown with the --network fix;
#                        --network: the only write is refs/remotes/origin/HEAD
#   case_ac11_memory     offline, allowlist request entries unverifiable without gh: memory unknown
#   leg_automate         the per-repo /automate profile row: unset missing, set done, merge: auto
#                        offline unknown (--network fix), merge: auto + unprotected base partial —
#                        even with the profile's own required_checks set — config.json required_checks
#                        clears it, a repo-relative merge key is never read, malformed / no slug
# bash 3.2 / BSD and Linux: run it under /bin/bash on macOS to exercise 3.2 (the script runs under
# the same interpreter as this test).

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SS="$HERE/setup-status.sh"
REG="$HERE/../skills/setup/SKILL.md"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-setup-status.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FAILS=0; PASSES=0
ok() { PASSES=$((PASSES + 1)); }
no() { FAILS=$((FAILS + 1)); echo "  FAIL: $*"; }

JQ_REAL="$(command -v jq)"; GIT_REAL="$(command -v git)"
[ -n "$JQ_REAL" ] || { echo "test-setup-status: jq is required"; exit 1; }
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null

STUB="$TMP/stub"; mkdir -p "$STUB"
printf '#!/bin/sh\nexit 1\n' > "$STUB/gh"; chmod +x "$STUB/gh"
printf '#!/bin/sh\nexit 0\n' > "$STUB/bd"; chmod +x "$STUB/bd"
# docker stub: DOCKER_HANG ⇒ never answers; DOCKER_FAIL ⇒ exits 1; `compose … ps` prints $DOCKER_IDS
# (comma list); `inspect` prints $DOCKER_HEALTH (comma list, `_` for the space: running_healthy).
cat > "$STUB/docker" <<'EOF'
#!/bin/sh
[ -z "${DOCKER_HANG:-}" ] || exec sleep 30
[ -z "${DOCKER_FAIL:-}" ] || exit 1
case "$1" in
  compose) echo "${DOCKER_IDS:-}" | tr ',' '\n' ;;
  inspect) [ -z "${DOCKER_INSPECT_FAIL:-}" ] || exit 1; [ -z "${DOCKER_HEALTH:-}" ] || echo "$DOCKER_HEALTH" | tr ',_' '\n ' ;;
esac
exit 0
EOF
chmod +x "$STUB/docker"
BASEPATH="$STUB:$(dirname "$JQ_REAL"):$(dirname "$GIT_REAL"):/usr/bin:/bin:/usr/sbin:/sbin"

H="$TMP/home"
CCD="$H/.claude"   # the fixture user-scope config dir
newhome() { rm -rf "$H"; mkdir -p "$CCD/loomwright"; }
settings() { printf '%s\n' "$1" > "$CCD/settings.json"; }
egress() { printf '%s\n' "$1" > "$CCD/loomwright/egress.json"; }
gitc() { git -c user.email=t@t -c user.name=t -c core.hooksPath=/dev/null "$@"; }

# fixture repo: one commit, origin = https://github.com/acme/widget.git (never fetched), origin/main +
# origin/HEAD planted locally so the base branch resolves from origin-head.
R="$TMP/repo"
newrepo() {
  rm -rf "$R"; mkdir -p "$R"
  ( cd "$R" && { git init -q -b main 2>/dev/null || git init -q; } && git checkout -q -B main
    gitc commit -q --allow-empty -m init
    git remote add origin https://github.com/acme/widget.git
    git update-ref refs/remotes/origin/main HEAD
    git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main )
}

registry_modules() { # <registry file> — the Pattern 2 module ids, in order
  awk '/^### Pattern 2/ {s = 1; next} s && /^### / {exit} s && /^\| `[^`]+` \|/ {print}' "$1" \
    | awk -F '|' '{m = $2; gsub(/[ `]/, "", m); print m}'
}
reg_only() { # <module> — path of a registry copy whose Pattern 2 table holds only that module's row
  local f="$TMP/reg-$1.md"
  awk -v m="$1" '/^### Pattern 2/ {s = 1; print; next} s && /^### / {s = 0}
    s && /^\| `[^`]+` \|/ { if (index($0, "| `" m "` |") != 1) next } {print}' "$REG" > "$f"
  printf '%s' "$f"
}

# run_ss [VAR=value ...] -- [script args] — prints the JSON. ROOT_UNDER_TEST / REG_UNDER_TEST /
# SS_UNDER_TEST pick the root, the registry and the script (a mutant) for one call.
run_ss() {
  local envs=""
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do envs="$envs $1"; shift; done
  [ $# -gt 0 ] && shift
  # shellcheck disable=SC2086
  ( cd "$TMP"; env -i HOME="$H" PATH="$BASEPATH" TMPDIR="$TMP" GIT_CEILING_DIRECTORIES="$TMP" \
      GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
      LOOMWRIGHT_DOCKER_BIN="$TMP/no-docker" LOOMWRIGHT_BD_BIN="$TMP/no-bd" \
      LOOMWRIGHT_SETUP_REGISTRY="${REG_UNDER_TEST:-$REG}" $envs \
      "$BASH" "${SS_UNDER_TEST:-$SS}" --json --root "${ROOT_UNDER_TEST:-$R}" "$@" )
}
st() { printf '%s' "$1" | jq -r --arg m "$2" '.modules[] | select(.module == $m) | .state'; }
fld() { printf '%s' "$1" | jq -r --arg m "$2" --arg f "$3" '.modules[] | select(.module == $m) | .[$f] | if type == "array" then join(",") else tostring end'; }
expect() { # <json> <module> <state> <label>
  local got; got="$(st "$1" "$2")"
  if [ "$got" = "$3" ]; then ok; else no "$4: $2 state=$got, want $3 (detail: $(fld "$1" "$2" detail))"; fi
}
detail_has() { # <json> <module> <substring> <label>
  case "$(fld "$1" "$2" detail)" in *"$3"*) ok ;; *) no "$4: $2 detail lacks '$3': $(fld "$1" "$2" detail)" ;; esac
}
strict_utf8() { # <text> — exit 0 when the text is valid UTF-8
  if command -v iconv >/dev/null 2>&1; then printf '%s' "$1" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1
  else ! env LC_ALL=C grep -q "$(printf '[\200-\377]')" <<<"$1"; fi
}

# stub_plugin <dir> [<helper>=<body> ...] — a copy of the plugin's scripts dir as symlinks around the
# script under test (a mutant included), each named helper replaced by a stub with that body
stub_plugin() {
  local d="$1" f a; shift
  rm -rf "$d"; mkdir -p "$d/scripts" "$d/skills/setup"
  for f in "$HERE"/*; do ln -s "$f" "$d/scripts/$(basename "$f")"; done
  rm -f "$d/scripts/setup-status.sh"; cp "${SS_UNDER_TEST:-$SS}" "$d/scripts/setup-status.sh"
  ln -s "$REG" "$d/skills/setup/SKILL.md"
  for a in "$@"; do
    rm -f "$d/scripts/${a%%=*}"; printf '#!/usr/bin/env bash\n%s\n' "${a#*=}" > "$d/scripts/${a%%=*}"
  done
}

# otlp_settings_json JSON — settings with telemetry on and the OTLP endpoint set to the raw JSON value
otlp_settings_json() { settings "{\"env\":{\"CLAUDE_CODE_ENABLE_TELEMETRY\":\"1\",\"OTEL_TRACES_EXPORTER\":\"otlp\",\"OTEL_EXPORTER_OTLP_ENDPOINT\":$1}}"; }
otlp_settings() { otlp_settings_json "$(jq -cn --arg e "$1" '$e')"; }

# ============================== one case per acceptance criterion ==============================

case_ac1_registry() {
  newhome; newrepo
  local want got out planted="$TMP/reg-planted.md"
  out="$(run_ss --)"
  want="$(registry_modules "$REG")"
  [ -n "$want" ] && ok || no "ac1: no Pattern 2 modules parsed from the registry"
  got="$(printf '%s' "$out" | jq -r '.modules[].module')"
  [ "$got" = "$want" ] && ok || no "ac1: rows [$(echo $got)] != registry [$(echo $want)]"
  printf '%s' "$out" | jq -e 'all(.modules[]; .detail != "no setup-status check for this module yet")' >/dev/null \
    && ok || no "ac1: a registry module has no real check (fallback row present)"
  # a registry row the script has never heard of, planted mid-table, gets exactly one unknown row there
  awk '{print} /^\| `beads` \|/ {print "| `newthing` | `status` | x | y | z |"}' "$REG" > "$planted"
  out="$(REG_UNDER_TEST="$planted" run_ss --)"
  [ "$(printf '%s' "$out" | jq -r '.modules[].module')" = "$(registry_modules "$planted")" ] \
    && ok || no "ac1: planted registry: rows $(printf '%s' "$out" | jq -c '[.modules[].module]')"
  expect "$out" newthing unknown "ac1: planted module"
}

case_ac2_shape() {
  newhome; newrepo
  local out; out="$(run_ss --)"
  printf '%s' "$out" | jq -e '.schema_version == 1 and (.generated_at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$"))
      and .network == false and (.modules | type == "array" and length > 0) and (keys == ["generated_at","modules","network","schema_version"])' >/dev/null \
    && ok || no "ac2: header keys: $out"
  printf '%s' "$out" | jq -e 'all(.modules[]; (keys | sort) == ["detail","fix","fix_kind","inputs","module","state"]
      and (.state | IN("done","missing","partial","unknown"))
      and ((.state == "done") == (.fix == null)) and ((.state == "done") == (.fix_kind == null))
      and (.fix == null or (.fix | type == "string" and length > 0))
      and (.fix_kind == null or (.fix_kind | IN("runnable","manual_input")))
      and (.inputs | type == "array" and all(type == "string")) and (.detail | type == "string" and length <= 160))' >/dev/null \
    && ok || no "ac2: a row breaks the row contract: $(printf '%s' "$out" | jq -c '.modules')"
  printf '%s' "$out" | jq -e '[.modules[].state] | index("done") != null and (map(select(. != "done")) | length > 0)' >/dev/null \
    && ok || no "ac2: fixture should hold both done and non-done rows"
  [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1 ] && ok || no "ac2: output is not one line"
}

providers_fixture() { # <grant json array> <cli names...> — egress grants + CLI stubs on $PCLI
  egress "{\"schema_version\":1,\"repos\":{\"acme/widget\":{\"providers\":$1}}}"; shift
  rm -rf "$TMP/pcli"; mkdir -p "$TMP/pcli"
  local c; for c in "$@"; do printf '#!/bin/sh\nexit 0\n' > "$TMP/pcli/$c"; chmod +x "$TMP/pcli/$c"; done
}
PCLI_PATH() { printf 'PATH=%s' "$TMP/pcli:$BASEPATH"; }

case_ac3_providers() {
  newhome; newrepo
  local out; mkdir -p "$R/.supervisor"
  providers_fixture '["grok"]' grok
  # the back-compatible `.voter_provider` alias routes heal_voter with no `.routing` key at all
  echo '{"voter_provider":"grok"}' > "$R/.supervisor/config.json"
  out="$(REG_UNDER_TEST="$(reg_only providers)" run_ss "$(PCLI_PATH)" --)"
  expect "$out" providers done "ac3: voter_provider alias"
  detail_has "$out" providers "routed: 1 seat(s)" "ac3: voter_provider alias"
  case "$out" in *grok*) no "ac3: the provider name leaked into the row: $out" ;; *) ok ;; esac
}

case_ac4_providers() {
  newhome; newrepo
  local out reg; reg="$(reg_only providers)"; mkdir -p "$R/.supervisor"
  out="$(REG_UNDER_TEST="$reg" run_ss --)"; expect "$out" providers missing "ac4: nothing routed, no reason"
  echo '{"routing":{"seats":{"code_reviewer":"codex"}}}' > "$R/.supervisor/config.json"
  # named in config, never granted: resolves to Claude with provider_not_granted
  rm -f "$CCD/loomwright/egress.json"
  out="$(REG_UNDER_TEST="$reg" run_ss --)"; expect "$out" providers partial "ac4: not granted"
  detail_has "$out" providers "(provider_not_granted)" "ac4: not granted"
  [ "$(fld "$out" providers fix)|$(fld "$out" providers fix_kind)|$(fld "$out" providers inputs)" = "/setup providers apply|manual_input|provider_grant" ] \
    && ok || no "ac4: not granted: fix/fix_kind/inputs $(printf '%s' "$out" | jq -c '.modules')"
  case "$out" in *codex*) no "ac4: the provider name leaked into the row" ;; *) ok ;; esac
  # granted, CLI on PATH: routed ⇒ done; granted, CLI absent ⇒ provider_unavailable
  providers_fixture '["codex"]' codex
  expect "$(REG_UNDER_TEST="$reg" run_ss "$(PCLI_PATH)" --)" providers done "ac4: routed"
  out="$(REG_UNDER_TEST="$reg" run_ss --)"; expect "$out" providers partial "ac4: CLI absent"
  detail_has "$out" providers "(provider_unavailable)" "ac4: CLI absent"
  [ "$(fld "$out" providers inputs)" = provider_cli ] && ok || no "ac4: CLI absent: inputs $(fld "$out" providers inputs)"
  # a write seat with the read grant only: write_not_granted
  echo '{"routing":{"seats":{"worker":"codex"}}}' > "$R/.supervisor/config.json"
  out="$(REG_UNDER_TEST="$reg" run_ss "$(PCLI_PATH)" --)"; expect "$out" providers partial "ac4: write seat"
  detail_has "$out" providers "(write_not_granted)" "ac4: write seat"
  # a misspelled seat, a non-Claude default, an unparseable config: the resolver's own reason
  local rv
  for rv in '{"routing":{"seats":{"code-reviewer":"codex"}}}=unknown_seat' \
            '{"routing":{"default":"codex"}}=routing_default_not_claude' '{} {}=config_unparseable'; do
    echo "${rv%=*}" > "$R/.supervisor/config.json"
    out="$(REG_UNDER_TEST="$reg" run_ss "$(PCLI_PATH)" --)"; expect "$out" providers partial "ac4: ${rv%=*}"
    detail_has "$out" providers "(${rv##*=})" "ac4: ${rv%=*}"
  done
  # resolver output unreadable (empty, garbage) ⇒ unknown, never done
  rm -f "$R/.supervisor/config.json"
  stub_plugin "$TMP/p-rr-empty" 'resolve-routing.sh=exit 0'
  expect "$(REG_UNDER_TEST="$reg" SS_UNDER_TEST="$TMP/p-rr-empty/scripts/setup-status.sh" run_ss --)" providers unknown "ac4: resolver silent"
  stub_plugin "$TMP/p-rr-junk" 'resolve-routing.sh=echo "PROVIDER=codex"; echo garbage'
  expect "$(REG_UNDER_TEST="$reg" SS_UNDER_TEST="$TMP/p-rr-junk/scripts/setup-status.sh" run_ss --)" providers unknown "ac4: resolver garbage"
}

case_ac5_endpoint() {
  newhome; newrepo
  local reg ep out; reg="$(reg_only observability)"
  for ep in "" " " "http://" "http:localhost:4318" "https:/localhost:4318" "http://%" "http://:::" \
            "localhost:4318:9" "http://." "http://user@:4318/v1" "http://[:::]" "http://x:99999" "http://a b" \
            "http://[:]:4318" "http://[:1]" "http://[1:2]" "http://[1.2:3]" "http://[1:2:3:4:5:6:7:8::]" \
            "http://[::ffff:1.2.3.04]" "http://999.999.999.999" "http://10.0.0.256" "http://08.0.0.1" "http://4294967296" "http://0x7g.0.0.1"; do
    otlp_settings "$ep"
    out="$(REG_UNDER_TEST="$reg" run_ss --)"
    expect "$out" observability partial "ac5: endpoint '$ep'"
    detail_has "$out" observability "no usable OTLP endpoint" "ac5: endpoint '$ep'"
  done
  for ep in '{}' '4318' '[]' 'true' 'null'; do
    otlp_settings_json "$ep"
    expect "$(REG_UNDER_TEST="$reg" run_ss --)" observability partial "ac5: non-string endpoint $ep"
  done
  settings '{"env":{"CLAUDE_CODE_ENABLE_TELEMETRY":"1"}}'
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" observability partial "ac5: endpoint key absent"
}

case_ac6_loopback() {
  newhome; newrepo
  local reg ep out; reg="$(reg_only observability)"
  # LOCAL ⇒ the stack copy is checked (absent here) ⇒ partial, never "external"
  for ep in "http://localhost:4318" "LOCALHOST:4318" "http://user@localhost:4318/v1" "http://localhost.:4318" \
            "http://127.0.0.1:4318" "http://127.0.0.2" "http://0" "http://0:4318" "http://0.0.0.0:4318" \
            "http://2130706433:4318" "http://0x7f000001" "http://[::1]:4318" "http://[::]" \
            "http://[::ffff:127.0.0.1]:4318" "  http://localhost:4318  " "http://[0::1]" \
            "http://[0:0:0:0:0:ffff:7f00:1]" "http://[::127.0.0.1]" "http://0177.0.0.1" "http://0x7f.0.0.1" \
            "http://017700000001" "http://127.1" "http://foo.localhost:4318"; do
    otlp_settings "$ep"
    out="$(REG_UNDER_TEST="$reg" run_ss --)"
    expect "$out" observability partial "ac6: local endpoint '$ep'"
    detail_has "$out" observability "local stack copy is missing" "ac6: local endpoint '$ep'"
  done
  for ep in "https://otel.example.invalid:4318" "http://[2001:db8::1]:4318" "http://10.0.0.5:4318" \
            "  https://otel.example.invalid  " "http://3232235521" "http://127.example.com" "http://localhost:4318@evil.example" \
            "http://[1:2:3:4:5:6:7:8]" "http://[::ffff:10.0.0.1]" "http://0x7f.example" "http://localhost.example"; do
    otlp_settings "$ep"
    out="$(REG_UNDER_TEST="$reg" run_ss --)"
    expect "$out" observability done "ac6: external endpoint '$ep'"
    detail_has "$out" observability "external endpoint" "ac6: external endpoint '$ep'"
  done
}

case_ac6_stack() {
  newhome; newrepo
  local reg out D="LOOMWRIGHT_DOCKER_BIN=$STUB/docker" obs="$CCD/loomwright/observability" t0 t1
  reg="$(reg_only observability)"
  otlp_settings "http://localhost:4318"
  mkdir -p "$obs"; : > "$obs/docker-compose.yml"; : > "$obs/.env"
  out="$(REG_UNDER_TEST="$reg" run_ss "$D" DOCKER_IDS=a1,b2,c3 DOCKER_HEALTH=running_healthy,running_healthy,running_healthy --)"
  expect "$out" observability done "ac6 stack: every container healthy"
  detail_has "$out" observability "liveness-only" "ac6 stack: healthy keeps the collector caveat"
  out="$(REG_UNDER_TEST="$reg" run_ss "$D" DOCKER_IDS=a1,b2,c3 DOCKER_HEALTH=running_healthy,running_starting,running_healthy --)"
  expect "$out" observability partial "ac6 stack: a container starting (booting)"
  detail_has "$out" observability "booting" "ac6 stack: booting"
  expect "$(REG_UNDER_TEST="$reg" run_ss "$D" DOCKER_IDS=a1,b2 DOCKER_HEALTH=running_healthy,running_unhealthy --)" observability partial "ac6 stack: unhealthy"
  expect "$(REG_UNDER_TEST="$reg" run_ss "$D" DOCKER_IDS=a1,b2 DOCKER_HEALTH=running_healthy,exited_healthy --)" observability partial "ac6 stack: a container down"
  expect "$(REG_UNDER_TEST="$reg" run_ss "$D" DOCKER_IDS= --)" observability partial "ac6 stack: no containers"
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" observability unknown "ac6 stack: docker absent"
  expect "$(REG_UNDER_TEST="$reg" run_ss "$D" DOCKER_FAIL=1 --)" observability unknown "ac6 stack: docker failing"
  expect "$(REG_UNDER_TEST="$reg" run_ss "$D" DOCKER_IDS=a1 DOCKER_INSPECT_FAIL=1 --)" observability unknown "ac6 stack: docker inspect failing"
  expect "$(REG_UNDER_TEST="$reg" run_ss "$D" DOCKER_IDS=a1 DOCKER_HEALTH= --)" observability unknown "ac6 stack: no health lines"
  t0="$(date +%s)"
  out="$(REG_UNDER_TEST="$reg" run_ss "$D" DOCKER_HANG=1 LOOMWRIGHT_SETUP_STATUS_DOCKER_TIMEOUT=1 --)"
  t1="$(date +%s)"
  expect "$out" observability unknown "ac6 stack: docker past its bound"
  [ $((t1 - t0)) -lt 10 ] && ok || no "ac6 stack: a hung docker was not bounded ($((t1 - t0))s)"
  rm -f "$obs/.env"
  expect "$(REG_UNDER_TEST="$reg" run_ss "$D" DOCKER_IDS=a1 DOCKER_HEALTH=running_healthy --)" observability partial "ac6 stack: copy missing .env"
}

case_ac7_robust() {
  newhome; newrepo
  local out rc a tab nl ff
  tab="$(printf '\t')"; nl="
"; ff="$(printf '\377\376')"
  out="$(run_ss -- --help)"; rc=$?
  [ "$rc" -eq 0 ] && case "$out" in "setup-status.sh — "*) true ;; *) false ;; esac && ok || no "ac7: --help: rc=$rc first line $(printf '%s' "$out" | head -n 1)"
  for a in --bogus "bo${tab}gus" "bo${nl}gus" "x${ff}y" --root; do
    out="$(run_ss -- "$a")"; rc=$?
    [ "$rc" -eq 0 ] && printf '%s' "$out" | jq -e '.schema_version == 1 and (.error | startswith("usage:")) and (keys == ["error","schema_version"])' >/dev/null \
      && ok || no "ac7: argument '$a': rc=$rc out=$out"
    [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1 ] && ok || no "ac7: argument '$a': not one line: $out"
    strict_utf8 "$out" && ! env LC_ALL=C grep -q '[^ -~]' <<<"$out" && ok || no "ac7: argument '$a': error object is not printable ASCII"
  done
  # a --root carrying a 0xFF byte (not a directory): the error object stays strict UTF-8
  out="$(ROOT_UNDER_TEST="$TMP/no${ff}such" run_ss --)"; rc=$?
  [ "$rc" -eq 0 ] && printf '%s' "$out" | jq -e '.error | startswith("usage: --root")' >/dev/null && ok || no "ac7: --root 0xFF: rc=$rc out=$out"
  strict_utf8 "$out" && ok || no "ac7: --root 0xFF: the error object is not strict UTF-8"
  out="$(run_ss LOOMWRIGHT_JQ_BIN="$TMP/no-jq" --)"; rc=$?
  [ "$rc" -eq 0 ] && [ "$out" = '{"schema_version":1,"error":"jq not found - setup-status.sh --json needs jq"}' ] && ok || no "ac7: no jq: rc=$rc out=$out"
  out="$(run_ss TMPDIR="$TMP/no/such/dir" --)"; rc=$?
  [ "$rc" -eq 0 ] && printf '%s' "$out" | jq -e '.error | test("temp dir")' >/dev/null && ok || no "ac7: unusable TMPDIR: rc=$rc out=$out"
  # hostile env values (high bytes, quotes, newlines) still give the status object, strict UTF-8
  out="$(REG_UNDER_TEST="$(reg_only mysql-mcp)" run_ss "DB_HOST=${ff}" 'DB_USER="' DB_PASS='\' LOOMWRIGHT_WEBHOOK_URL="x${ff}" --)"; rc=$?
  [ "$rc" -eq 0 ] && printf '%s' "$out" | jq -e '.modules | length == 1' >/dev/null && strict_utf8 "$out" && ok || no "ac7: hostile env: rc=$rc out=$out"
}

case_ac8_home() {
  newhome; newrepo
  local out rc
  for h in unset empty; do
    if [ "$h" = unset ]; then
      out="$( cd "$TMP" && env -i PATH="$BASEPATH" TMPDIR="$TMP" GIT_CEILING_DIRECTORIES="$TMP" LOOMWRIGHT_DOCKER_BIN="$STUB/docker" \
          LOOMWRIGHT_BD_BIN="$STUB/bd" DB_HOST=h DB_USER=u DB_PASS=p DB_NAME=n "$BASH" "${SS_UNDER_TEST:-$SS}" --json --root "$R" 2>/dev/null )"; rc=$?
    else
      out="$( cd "$TMP" && env -i HOME= PATH="$BASEPATH" TMPDIR="$TMP" GIT_CEILING_DIRECTORIES="$TMP" LOOMWRIGHT_DOCKER_BIN="$STUB/docker" \
          LOOMWRIGHT_BD_BIN="$STUB/bd" DB_HOST=h DB_USER=u DB_PASS=p DB_NAME=n "$BASH" "${SS_UNDER_TEST:-$SS}" --json --root "$R" 2>/dev/null )"; rc=$?
    fi
    [ "$rc" -eq 0 ] && printf '%s' "$out" | jq -e '.schema_version == 1 and (.modules | length) > 0' >/dev/null && ok || no "ac8: HOME $h: rc=$rc out=$out"
    printf '%s' "$out" | jq -e 'all(.modules[]; .state == "unknown" and .inputs == ["HOME"])' >/dev/null \
      && ok || no "ac8: HOME $h: a row was decided without HOME: $(printf '%s' "$out" | jq -c '[.modules[]? | {module, state}]')"
  done
}

case_ac9_root() {
  newhome; newrepo
  mkdir -p "$R/.beads" "$R/sub/deeper"
  local want got d reg; reg="$(reg_only beads)"
  want="$(REG_UNDER_TEST="$reg" run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" -- | jq -c '.modules')"
  [ "$want" = '[{"module":"beads","state":"done","detail":"ready","fix":null,"fix_kind":null,"inputs":[]}]' ] && ok || no "ac9: baseline $want"
  for d in "$R/sub/deeper" "$R/.git" "$R/.git/refs"; do
    got="$(REG_UNDER_TEST="$reg" ROOT_UNDER_TEST="$d" run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" -- | jq -c '.modules')"
    [ "$got" = "$want" ] && ok || no "ac9: --root $d: rows differ from --root <repo>: $got"
  done
  rm -rf "$TMP/lone.git"; git init -q --bare "$TMP/lone.git"
  got="$(REG_UNDER_TEST="$reg" ROOT_UNDER_TEST="$TMP/lone.git" run_ss --)"
  printf '%s' "$got" | jq -e '.schema_version == 1 and (.error | startswith("usage: --root"))' >/dev/null \
    && ok || no "ac9: --root at a bare git dir: not refused: $got"
  # a --root directory cd cannot enter: refused, never a status for the caller's cwd
  rm -rf "$TMP/noexec"; mkdir -p "$TMP/noexec/.beads"; chmod 000 "$TMP/noexec"
  got="$(REG_UNDER_TEST="$reg" ROOT_UNDER_TEST="$TMP/noexec" run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" --)"
  chmod 755 "$TMP/noexec"
  printf '%s' "$got" | jq -e '.schema_version == 1 and (.error | startswith("usage: --root"))' >/dev/null \
    && ok || no "ac9: --root unreadable: not refused: $got"
  # a relative --root never resolves through the caller's CDPATH
  rm -rf "$TMP/relroot" "$TMP/cdp"; mkdir -p "$TMP/relroot/.beads" "$TMP/cdp/relroot"
  got="$(REG_UNDER_TEST="$reg" ROOT_UNDER_TEST=relroot run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" CDPATH="$TMP/cdp" -- | jq -c '.modules')"
  [ "$got" = "$want" ] && ok || no "ac9: --root relative with CDPATH: $got"
}

case_ac10_secrets() {
  newhome; newrepo
  egress '{"schema_version":1,"repos":{"acme/widget":{"telemetry":"always_allow","telemetry_repo":"secretowner/SECRET-TELEMETRY-DEST","webhook_url":"https://hooks.userscope-secret.invalid/SECRET-USERSCOPE-TOKEN"}}}'
  settings '{"env":{"CLAUDE_CODE_ENABLE_TELEMETRY":"1","OTEL_TRACES_EXPORTER":"otlp","OTEL_EXPORTER_OTLP_ENDPOINT":"https://otel-secret-host.invalid:4318/SECRET-OTLP-PATH","OTEL_EXPORTER_OTLP_HEADERS":"Authorization=Basic SECRET-OTLP-HEADER"}}'
  mkdir -p "$R/.supervisor"
  echo '{"webhook_url":"https://repo-secret.invalid/SECRET-REPO-REQUESTED"}' > "$R/.supervisor/config.json"
  echo '{"telemetry_repo":"reqowner/SECRET-REQUESTED-DEST"}' > "$R/.supervisor/telemetry-consent.json"
  local out s envset
  for envset in "" "LOOMWRIGHT_WEBHOOK_URL=https://hooks.env-secret.invalid/SECRET-ENV-TOKEN LOOMWRIGHT_TELEMETRY_REPO=envowner/SECRET-ENV-DEST OTEL_EXPORTER_OTLP_HEADERS=x-key=SECRET-ENV-HEADER"; do
    # shellcheck disable=SC2086
    out="$(run_ss $envset DB_HOST=db-secret-host.invalid DB_USER=SECRET-DB-USER DB_PASS=SECRET-DB-PASS DB_NAME=SECRET-DB-NAME --)"
    printf '%s' "$out" | jq -e '.modules | length > 0' >/dev/null && ok || no "ac10: output not the status object"
    for s in SECRET userscope-secret env-secret otel-secret-host repo-secret db-secret-host secretowner envowner reqowner hooks. "https://"; do
      case "$out" in *"$s"*) no "ac10: '$s' leaked: $out" ;; *) ok ;; esac
    done
  done
  detail_has "$out" webhook "set (source: env var)" "ac10: webhook still says set"
  # identifiers are not credentials: DB_NAME=main must not redact the base branch `main`
  out="$(REG_UNDER_TEST="$(reg_only base-branch)" run_ss DB_NAME=main DB_USER=main DB_HOST=main --)"
  [ "$(fld "$out" base-branch detail)" = "main (source: origin-head)" ] && ok || no "ac10: identifiers scrubbed: $(fld "$out" base-branch detail)"
  out="$(REG_UNDER_TEST="$(reg_only base-branch)" run_ss DB_PASS=main --)"
  detail_has "$out" base-branch "[redacted]" "ac10: DB_PASS is a credential"
  # the cap runs AFTER the scrub: a secret straddling char 160 leaks no prefix
  local pad; pad="$(printf '%0150d' 0 | tr 0 x)"
  stub_plugin "$TMP/p-long" "setup-base-branch.sh=echo \"base-branch: ${pad}SuperSecretPassw0rd!\""
  out="$(REG_UNDER_TEST="$(reg_only base-branch)" SS_UNDER_TEST="$TMP/p-long/scripts/setup-status.sh" run_ss DB_PASS='SuperSecretPassw0rd!' --)"
  case "$out" in *SuperSec*) no "ac10: a secret straddling the cap leaked a prefix: $(fld "$out" base-branch detail)" ;; *) ok ;; esac
  [ "$(fld "$out" base-branch detail)" = "${pad}[redacted]" ] && ok || no "ac10: straddle: detail $(fld "$out" base-branch detail)"
  # longest first: a short secret that prefixes a longer one leaves no suffix behind
  stub_plugin "$TMP/p-prefix" 'setup-base-branch.sh=echo "base-branch: user admin pass admin123"'
  out="$(REG_UNDER_TEST="$(reg_only base-branch)" SS_UNDER_TEST="$TMP/p-prefix/scripts/setup-status.sh" run_ss LOOMWRIGHT_TELEMETRY_REPO=admin DB_PASS=admin123 --)"
  [ "$(fld "$out" base-branch detail)" = "user [redacted] pass [redacted]" ] && ok || no "ac10: longest first: $(fld "$out" base-branch detail)"
  # a secret that is a substring of fixed text scrubs detail only (module / fix / inputs untouched)
  out="$(REG_UNDER_TEST="$(reg_only mysql-mcp)" run_ss DB_PASS=mysql --)"
  [ "$(printf '%s' "$out" | jq -c '.modules[0] | [.module, .fix, .inputs]')" = '["mysql-mcp","/setup mysql-mcp",["DB_HOST","DB_USER","DB_NAME"]]' ] \
    && ok || no "ac10: fixed text was scrubbed: $out"
}

# snap — "path checksum" lines for the project tree (incl. .git, not its objects), `git status
# --porcelain --ignored`, and HOME
snap() {
  ( cd "$R" && find . -path ./.git/objects -prune -o -print | env LC_ALL=C sort | while IFS= read -r f; do
      if [ -f "$f" ]; then printf 'P %s %s\n' "$f" "$(cksum < "$f")"; else printf 'P %s\n' "$f"; fi; done
    git --no-optional-locks status --porcelain --ignored | sed 's/^/S /' )
  ( cd "$H" && find . -print | env LC_ALL=C sort | while IFS= read -r f; do
      if [ -f "$f" ]; then printf 'H %s %s\n' "$f" "$(cksum < "$f")"; else printf 'H %s\n' "$f"; fi; done )
}
case_ac11_offline() {
  newhome
  local bare="$TMP/bare.git" out before after
  rm -rf "$bare" "$R" "$TMP/seed"
  git init -q --bare "$bare"; git --git-dir="$bare" symbolic-ref HEAD refs/heads/main
  mkdir -p "$TMP/seed" && ( cd "$TMP/seed" && git init -q && git checkout -q -B main && gitc commit -q --allow-empty -m s && git push -q "$bare" main 2>/dev/null )
  git clone -q "file://$bare" "$R" 2>/dev/null
  ( cd "$R" && git symbolic-ref -d refs/remotes/origin/HEAD 2>/dev/null; true )
  printf 'build/\n' > "$R/.gitignore"; mkdir -p "$R/build"; echo x > "$R/build/out.txt"; echo y > "$R/untracked.txt"
  settings '{"env":{"CLAUDE_CODE_ENABLE_TELEMETRY":"1"}}'
  before="$(snap)"
  out="$(run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" --)"
  after="$(snap)"
  printf '%s' "$out" | jq -e '.network == false and (.modules | length > 0)' >/dev/null && ok || no "ac11: offline run: $out"
  [ "$before" = "$after" ] && ok || no "ac11/ac14: an offline run changed the project, its git status or HOME: $(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | head -n 5)"
  git -C "$R" symbolic-ref -q refs/remotes/origin/HEAD >/dev/null 2>&1 && no "ac11: origin/HEAD was written offline" || ok
  expect "$out" base-branch unknown "ac11: base branch only the network steps could resolve"
  [ "$(fld "$out" base-branch fix)|$(fld "$out" base-branch fix_kind)" = "setup-status.sh --json --network|runnable" ] \
    && ok || no "ac11: base-branch fix: $(fld "$out" base-branch fix)|$(fld "$out" base-branch fix_kind)"
  [ -z "$(ls "$TMP" | grep '^setup-status\.')" ] && ok || no "ac11: the temp dir was left behind"
  # --network: the only write is refs/remotes/origin/HEAD (its reflog, and the two directories git
  # creates to hold them)
  before="$(snap)"
  out="$(REG_UNDER_TEST="$(reg_only base-branch)" run_ss -- --network)"
  after="$(snap)"
  expect "$out" base-branch done "ac11: --network resolves origin/HEAD"
  printf '%s' "$out" | jq -e '.network == true' >/dev/null && ok || no "ac11: --network not reported"
  [ -n "$(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | grep '^> P ./.git/refs/remotes/origin/HEAD ')" ] \
    && ok || no "ac11: --network did not record origin/HEAD"
  [ -z "$(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | grep '^[<>]' \
          | grep -v -E '^> P \./\.git/(logs/)?refs/remotes/origin(/HEAD [0-9]+ [0-9]+)?$')" ] \
    && ok || no "ac11: --network wrote more than origin/HEAD: $(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | grep '^[<>]' | head -n 5)"
}

case_ac11_memory() {
  newhome; newrepo
  local reg out; reg="$(reg_only memory)"
  # gated: the findings ledger carries a record outside the allowlist
  mkdir -p "$R/.supervisor/postmortem"
  printf '{"repo":"acme/widget","number":1}\n{"repo":"otherhub/otherrepo","number":7}\n' > "$R/.supervisor/postmortem/results.jsonl"
  out="$(REG_UNDER_TEST="$reg" run_ss --)"
  expect "$out" memory partial "ac11 memory: gated, no request file"
  detail_has "$out" memory "WITHHELD" "ac11 memory: gated"
  # a request-file entry the helper can only check with gh: offline it is unknown, with the --network fix
  mkdir -p "$R/.agent"; echo 'otherhub/otherrepo' > "$R/.agent/meta-allowlist.txt"
  out="$(REG_UNDER_TEST="$reg" run_ss --)"
  expect "$out" memory unknown "ac11 memory: request entries unverifiable offline"
  [ "$(fld "$out" memory fix)|$(fld "$out" memory fix_kind)" = "setup-status.sh --json --network|runnable" ] \
    && ok || no "ac11 memory: fix $(fld "$out" memory fix)|$(fld "$out" memory fix_kind)"
  case "$out" in *otherhub*) no "ac11 memory: a slug leaked into the row" ;; *) ok ;; esac
  # an EMPTY request file is not a request: still partial
  : > "$R/.agent/meta-allowlist.txt"
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" memory partial "ac11 memory: empty request file"
}

# ============================== per-module coverage ==============================

leg_observability_basics() {
  newhome; newrepo
  local reg; reg="$(reg_only observability)"
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" observability missing "obs no settings file"
  settings '{not json'; expect "$(REG_UNDER_TEST="$reg" run_ss --)" observability unknown "obs unparseable settings"
  settings '{"env":{}}'; expect "$(REG_UNDER_TEST="$reg" run_ss --)" observability missing "obs no env block"
  settings '{"env":{"CLAUDE_CODE_ENABLE_TELEMETRY":"1","OTEL_TRACES_EXPORTER":"console"}}'
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" observability done "obs console"
}

# --root names the project even when the caller exports another repo's GIT_DIR / GIT_WORK_TREE; a
# linked worktree's admin dir (a git dir no work tree owns as `.git`) is refused
leg_root_env() {
  newhome; newrepo
  mkdir -p "$R/.beads"
  local reg other="$TMP/other" got; reg="$(reg_only beads)"
  rm -rf "$other"; git init -q "$other"
  got="$(REG_UNDER_TEST="$reg" run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" GIT_DIR="$other/.git" GIT_WORK_TREE="$other" --)"
  expect "$got" beads done "root: caller-exported GIT_DIR ignored"
  ( cd "$R" && gitc worktree add -q "$TMP/linked" -b side 2>/dev/null )
  got="$(REG_UNDER_TEST="$reg" ROOT_UNDER_TEST="$R/.git/worktrees/linked" run_ss --)"
  printf '%s' "$got" | jq -e '.error | startswith("usage: --root")' >/dev/null && ok || no "root: a linked worktree's admin dir was not refused: $got"
  rm -rf "$TMP/linked"
}

leg_telemetry_webhook() {
  newhome; newrepo
  local out reg nl="
"; reg="$TMP/reg-tw.md"
  awk '/^### Pattern 2/ {s = 1; print; next} s && /^### / {s = 0}
    s && /^\| `[^`]+` \|/ { if (index($0, "| `telemetry` |") != 1 && index($0, "| `webhook` |") != 1 && index($0, "| `notifications` |") != 1) next } {print}' "$REG" > "$reg"
  out="$(REG_UNDER_TEST="$reg" run_ss --)"
  expect "$out" telemetry missing "telemetry unset"; expect "$out" webhook missing "webhook unset"
  expect "$out" notifications done "notifications always on"
  [ "$(fld "$out" webhook fix_kind)|$(fld "$out" webhook inputs)" = "manual_input|webhook_url" ] && ok || no "webhook missing: fix_kind/inputs"
  [ "$(fld "$out" telemetry inputs)" = telemetry_repo ] && ok || no "telemetry missing: inputs"
  egress '{"schema_version":1,"repos":{"acme/widget":{"telemetry":"always_allow","telemetry_repo":"x/yyy","webhook_url":"https://h.invalid/a"}}}'
  out="$(REG_UNDER_TEST="$reg" run_ss --)"; expect "$out" telemetry done "telemetry enabled"; expect "$out" webhook done "webhook user scope"
  egress '{"schema_version":1,"repos":{"acme/widget":{"telemetry":"always_allow"}}}'
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" telemetry partial "telemetry consent without destination"
  egress '{"schema_version":1,"repos":{"acme/widget":{"telemetry":"no"}}}'
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" telemetry done "telemetry declined"
  expect "$(REG_UNDER_TEST="$reg" run_ss LOOMWRIGHT_WEBHOOK_URL=https://env.invalid/x --)" webhook done "webhook env"
  # an env value the egress resolver refuses (embedded newline) is not a webhook: done comes only from it
  out="$( cd "$TMP" && env -i HOME="$H" PATH="$BASEPATH" TMPDIR="$TMP" GIT_CEILING_DIRECTORIES="$TMP" GIT_CONFIG_NOSYSTEM=1 \
      GIT_CONFIG_GLOBAL=/dev/null LOOMWRIGHT_SETUP_REGISTRY="$reg" LOOMWRIGHT_WEBHOOK_URL="https://h.invalid/a${nl}b" \
      "$BASH" "${SS_UNDER_TEST:-$SS}" --json --root "$R" )"
  expect "$out" webhook missing "webhook env value the resolver refuses"
  detail_has "$out" webhook "resolver refused" "webhook env value the resolver refuses"
  egress '{broken'
  out="$(REG_UNDER_TEST="$reg" run_ss --)"
  expect "$out" telemetry unknown "telemetry unreadable egress"; expect "$out" webhook unknown "webhook unreadable egress"
  rm -f "$CCD/loomwright/egress.json"
  mkdir -p "$R/.supervisor"; echo '{"webhook_url":"https://repo.invalid/x"}' > "$R/.supervisor/config.json"
  out="$(REG_UNDER_TEST="$reg" run_ss --)"; expect "$out" webhook missing "webhook repo-requested only"
  detail_has "$out" webhook "not honoured" "webhook repo-requested only"
  mkdir -p "$TMP/plain"
  out="$(REG_UNDER_TEST="$reg" ROOT_UNDER_TEST="$TMP/plain" run_ss --)"
  expect "$out" telemetry unknown "telemetry not a repo"; expect "$out" webhook unknown "webhook not a repo"
}

leg_beads_mysql() {
  newhome; newrepo
  local reg out; reg="$(reg_only beads)"
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" beads missing "beads no bd"
  expect "$(REG_UNDER_TEST="$reg" run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" --)" beads partial "beads not initialised"
  mkdir -p "$R/.beads"; expect "$(REG_UNDER_TEST="$reg" run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" --)" beads done "beads ready"
  reg="$(reg_only mysql-mcp)"
  out="$(REG_UNDER_TEST="$reg" run_ss --)"; expect "$out" mysql-mcp missing "mysql none"
  [ "$(fld "$out" mysql-mcp inputs)" = "DB_HOST,DB_USER,DB_PASS,DB_NAME" ] && ok || no "mysql: inputs $(fld "$out" mysql-mcp inputs)"
  out="$(REG_UNDER_TEST="$reg" run_ss DB_HOST=h DB_USER=u --)"; expect "$out" mysql-mcp partial "mysql some"
  [ "$(fld "$out" mysql-mcp inputs)" = "DB_PASS,DB_NAME" ] && ok || no "mysql partial: inputs"
  expect "$(REG_UNDER_TEST="$reg" run_ss DB_HOST=h DB_USER=u DB_PASS=p DB_NAME=n --)" mysql-mcp done "mysql all"
  # the .mcp.json version pin (dev-checkout layout: <plugin>/../mysql-mcp/.mcp.json)
  stub_plugin "$TMP/pin/lw"; mkdir -p "$TMP/pin/mysql-mcp"
  printf '{"mcpServers":{"mysql":{"args":["--from","vikashruhil-mysql-mcp==9.8.7","mysql-mcp"]}}}\n' > "$TMP/pin/mysql-mcp/.mcp.json"
  out="$(REG_UNDER_TEST="$reg" SS_UNDER_TEST="$TMP/pin/lw/scripts/setup-status.sh" run_ss --)"
  [ "$(fld "$out" mysql-mcp detail)" = "missing: DB_HOST DB_USER DB_PASS DB_NAME (pinned v9.8.7)" ] && ok || no "mysql pin: $(fld "$out" mysql-mcp detail)"
  printf '{"mcpServers":{"mysql":{"args":["x==1.0;rm -rf /"]}}}\n' > "$TMP/pin/mysql-mcp/.mcp.json"
  out="$(REG_UNDER_TEST="$reg" SS_UNDER_TEST="$TMP/pin/lw/scripts/setup-status.sh" run_ss --)"
  [ "$(fld "$out" mysql-mcp detail)" = "missing: DB_HOST DB_USER DB_PASS DB_NAME" ] && ok || no "mysql unsafe pin: $(fld "$out" mysql-mcp detail)"
}

leg_memory_rules_statusline() {
  newhome; newrepo
  local reg out; reg="$(reg_only memory)"
  printf 'node_modules/\n' > "$R/.gitignore"
  out="$(REG_UNDER_TEST="$reg" run_ss --)"; expect "$out" memory partial "memory unintended path committable"
  [ "$(fld "$out" memory fix_kind)" = manual_input ] && ok || no "memory partial: fix_kind $(fld "$out" memory fix_kind)"
  printf '.claude/\n.supervisor/\n' > "$R/.gitignore"
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" memory missing "memory not configured"
  ( cd "$R" && env HOME="$H" "$BASH" "$HERE/setup-memory.sh" apply </dev/null >/dev/null 2>&1 )
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" memory done "memory applied"
  printf '<<<<<<< HEAD\na\n=======\nb\n>>>>>>> x\n' > "$R/.gitignore"
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" memory partial "memory unparseable .gitignore"
  mkdir -p "$TMP/plain2"
  expect "$(REG_UNDER_TEST="$reg" ROOT_UNDER_TEST="$TMP/plain2" run_ss --)" memory unknown "memory not a repo"
  reg="$(reg_only rules)"; newrepo
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" rules missing "rules none"
  ( cd "$R" && env HOME="$H" "$BASH" "$HERE/seed-rules.sh" seed --confirm </dev/null >/dev/null 2>&1 )
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" rules done "rules seeded"
  rm -f "$(ls "$R/.agent/rules/"*.json | head -n 1)"
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" rules partial "rules one category removed"
  reg="$(reg_only statusline)"
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" statusline missing "statusline absent"
  settings '{"statusLine":{"type":"command","command":"/somewhere/mine.sh"}}'
  out="$(REG_UNDER_TEST="$reg" run_ss --)"; expect "$out" statusline partial "statusline foreign"
  [ "$(fld "$out" statusline fix_kind)" = manual_input ] && ok || no "statusline foreign: fix_kind"
  settings '{nope'; expect "$(REG_UNDER_TEST="$reg" run_ss --)" statusline unknown "statusline unparseable"
  settings '{}'; ( env HOME="$H" "$BASH" "$HERE/setup-statusline.sh" apply </dev/null >/dev/null 2>&1 )
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" statusline done "statusline applied"
}

leg_base_branch() {
  newhome; newrepo
  local reg out; reg="$(reg_only base-branch)"
  out="$(REG_UNDER_TEST="$reg" run_ss --)"; expect "$out" base-branch done "base origin-head"
  [ "$(fld "$out" base-branch detail)" = "main (source: origin-head)" ] && ok || no "base detail: $(fld "$out" base-branch detail)"
  ( cd "$R" && git symbolic-ref -d refs/remotes/origin/HEAD && git remote remove origin )
  out="$(REG_UNDER_TEST="$reg" run_ss --)"; expect "$out" base-branch missing "base unresolved, no remote"
  [ "$(fld "$out" base-branch inputs)" = branch ] && ok || no "base: inputs"
  mkdir -p "$R/.supervisor"; echo '{"base_branch":"main"}' > "$R/.supervisor/config.json"
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" base-branch done "base from config"
  echo '{"base_branch":"bad..name"}' > "$R/.supervisor/config.json"
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" base-branch partial "base invalid config"
  # an unresolved status token this script does not know: unknown, and the token is sanitised
  stub_plugin "$TMP/p-bb" 'setup-base-branch.sh=echo "base-branch: unresolved (resolver_failed)"'
  out="$(REG_UNDER_TEST="$reg" SS_UNDER_TEST="$TMP/p-bb/scripts/setup-status.sh" run_ss --)"
  expect "$out" base-branch unknown "base unrecognised status"
  stub_plugin "$TMP/p-bb" 'setup-base-branch.sh=echo "base-branch: unresolved (rm -rf /)"'
  out="$(REG_UNDER_TEST="$reg" SS_UNDER_TEST="$TMP/p-bb/scripts/setup-status.sh" run_ss --)"
  [ "$(fld "$out" base-branch detail)" = "unresolved (unrecognised_status)" ] && ok || no "base: unsafe status token echoed: $(fld "$out" base-branch detail)"
}

# profile <json entry for acme/widget> — the fixture user-scope automation profile (HOME is the fixture)
profile() { printf '{"schema_version":1,"repos":{"acme/widget":%s}}\n' "$1" > "$CCD/loomwright/automation.json"; }
# a gh that answers the base branch's protection read: no rulesets, classic protection 404 (unprotected)
GHNET="$TMP/ghnet"
mkdir -p "$GHNET"
cat > "$GHNET/gh" <<'GHEOF'
#!/bin/sh
case "$*" in
  *"/rules/branches/"*) printf '[]\n'; exit 0 ;;
  *"repo view"*) exit 1 ;;
esac
printf '{"message":"Branch not protected","status":"404"}'; echo 'gh: Branch not protected (HTTP 404)' >&2; exit 1
GHEOF
chmod +x "$GHNET/gh"

leg_automate() {
  newhome; newrepo
  local reg out; reg="$(reg_only automate)"
  out="$(REG_UNDER_TEST="$reg" run_ss --)"; expect "$out" automate missing "automate unset"
  [ "$(fld "$out" automate fix)|$(fld "$out" automate fix_kind)" = "/setup automate|runnable" ] && ok || no "automate unset: fix $(fld "$out" automate fix)"
  # a repo-relative file never sets a profile key
  mkdir -p "$R/.supervisor"; echo '{"merge":"auto","after_merge":"continue","cleanup":"auto"}' > "$R/.supervisor/config.json"
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" automate missing "automate: config.json merge key ignored"
  rm -f "$R/.supervisor/config.json"
  profile '{"merge":"ask","after_merge":"continue"}'
  out="$(REG_UNDER_TEST="$reg" run_ss --)"; expect "$out" automate done "automate set, merge ask"
  [ "$(fld "$out" automate detail)" = "merge: ask, after_merge: continue, cleanup: ask (profile set)" ] && ok || no "automate done detail: $(fld "$out" automate detail)"
  # merge: auto offline — only the protection read could decide it
  profile '{"merge":"auto"}'
  out="$(REG_UNDER_TEST="$reg" run_ss --)"; expect "$out" automate unknown "automate merge auto offline"
  [ "$(fld "$out" automate fix)|$(fld "$out" automate fix_kind)" = "setup-status.sh --json --network|runnable" ] && ok || no "automate offline fix: $(fld "$out" automate fix)"
  # --network, unprotected base, no required checks in effect: partial with the /setup automate fix
  out="$(REG_UNDER_TEST="$reg" run_ss LOOMWRIGHT_GH_BIN="$GHNET/gh" -- --network)"
  expect "$out" automate partial "automate merge auto, unprotected base"
  [ "$(fld "$out" automate fix)" = "/setup automate" ] && ok || no "automate partial fix: $(fld "$out" automate fix)"
  detail_has "$out" automate "no enforceable protection" "automate partial names the condition"
  # the profile's own required_checks is stored, not read: it never clears the warning
  profile '{"merge":"auto","required_checks":["ci"]}'
  expect "$(REG_UNDER_TEST="$reg" run_ss LOOMWRIGHT_GH_BIN="$GHNET/gh" -- --network)" automate partial "automate: profile required_checks does not clear"
  # config.json required_checks takes effect: no warning, the row is done
  mkdir -p "$R/.supervisor"; echo '{"required_checks":["ci"]}' > "$R/.supervisor/config.json"
  expect "$(REG_UNDER_TEST="$reg" run_ss LOOMWRIGHT_GH_BIN="$GHNET/gh" -- --network)" automate done "automate: config.json required_checks clears"
  rm -f "$R/.supervisor/config.json"
  echo '{nope' > "$CCD/loomwright/automation.json"
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" automate partial "automate malformed store"
  profile '{"merge":"yes"}'
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" automate partial "automate invalid value"
  profile '{"merge":"auto"}'; ( cd "$R" && git remote remove origin )
  expect "$(REG_UNDER_TEST="$reg" run_ss --)" automate unknown "automate no slug"
}

leg_unknown_helpers() {
  newhome; newrepo
  local out m p
  for p in 'exit 0' 'echo garbage; exit 2'; do
    stub_plugin "$TMP/p-stub" "setup-memory.sh=$p" "seed-rules.sh=$p" "setup-statusline.sh=$p" \
      "setup-base-branch.sh=$p" "resolve-routing.sh=$p" "automation-profile.sh=$p"
    out="$(SS_UNDER_TEST="$TMP/p-stub/scripts/setup-status.sh" run_ss --)"
    for m in memory rules statusline base-branch providers automate; do expect "$out" "$m" unknown "helper '$p'"; done
  done
}

# ============================== mutants (AC13) ==============================
# Each mutation is applied by FIXED-STRING match (awk index(), never a regex): `delete` removes the
# ONE line containing the literal, `flip` replaces it in that ONE line. It must match exactly one line.
MUT="$TMP/mutant"
mut_reset() { stub_plugin "$MUT"; }
mut_apply() { # delete <literal> | flip <literal> <replacement>
  local f="$MUT/scripts/setup-status.sh"
  if MUT_LIT="$2" MUT_REP="${3:-}" awk -v mode="$1" 'BEGIN { lit = ENVIRON["MUT_LIT"]; rep = ENVIRON["MUT_REP"]; n = 0 }
      { i = index($0, lit)
        if (i > 0) { n++; if (mode == "delete") next; $0 = substr($0, 1, i - 1) rep substr($0, i + length(lit)) }
        print }
      END { if (n != 1) exit 3 }' "$f" > "$f.new"; then
    mv "$f.new" "$f"
  else
    rm -f "$f.new"; no "mutant: '$2' does not match exactly one line of setup-status.sh"; return 1
  fi
  "$BASH" -n "$f" 2>/dev/null || { no "mutant: '$2' leaves a script that does not parse"; return 1; }
}
killed_by() { # <label> <case> — the case must FAIL against the current mutant
  local f0="$FAILS" p0="$PASSES" k
  SS_UNDER_TEST="$MUT/scripts/setup-status.sh" "$2" >/dev/null 2>&1
  k=$((FAILS - f0)); FAILS="$f0"; PASSES="$p0"
  [ "$k" -gt 0 ] && ok || no "mutant '$1' SURVIVED $2"
  mut_reset
}

run_mutants() {
  local hard
  mut_reset
  hard="$(registry_modules "$REG" | sed '$d' | tr '\n' ' ')"
  mut_apply flip 'MODULES="$(registry_modules)"' "MODULES=\"$hard\"" && killed_by "AC1 hard-coded module list" case_ac1_registry
  mut_apply flip 'fix: (if $st == "done" then null else $fx end),' 'fix: $fx,' && killed_by "AC2 done row with a fix" case_ac2_shape
  mut_apply flip 'seat_lines() { ss_run resolve-routing.sh seat "$1" --repo "$ROOT"; }' \
    'seat_lines() { printf '"'"'SEAT=%s\nPROVIDER=%s\nREASON=\n'"'"' "$1" "$("$JQ" -r --arg s "$1" '"'"'.routing.seats[$s] // "claude" | strings'"'"' "$ROOT/.supervisor/config.json" 2>/dev/null)"; }' \
    && killed_by "AC3 providers read from config.json .routing" case_ac3_providers
  mut_apply delete '[ -z "$reason" ] || { row providers partial' && killed_by "AC4 reason check dropped" case_ac4_providers
  mut_apply delete 'otlp_endpoint_ok "$ep" || { row observability partial' && killed_by "AC5 endpoint validation removed" case_ac5_endpoint
  mut_apply delete 'ipv6_expand "$host" >/dev/null || return 1' && mut_apply delete '[ "$rc" -ne 2 ] || return 1' \
    && killed_by "AC5 bracket / numeric host parse dropped from the shape check" case_ac5_endpoint
  mut_apply delete 'x="$(ipv6_expand "$h")" && case' && mut_apply delete 'x="$(ipv4_value "$h")" && {' \
    && killed_by "AC6 parsed IPv6 / IPv4 loopback arms removed" case_ac6_loopback
  mut_apply flip 'row observability partial "local stack booting' 'row observability done "local stack booting' \
    && killed_by "AC6 starting container mapped to done" case_ac6_stack
  mut_apply delete "tr '\\200-\\377' '?'" && killed_by "AC7 high-byte mapping dropped from the error object" case_ac7_robust
  mut_apply delete '[ "$HOME_SET" -eq 1 ] || { row "$m" unknown' && killed_by "AC8 HOME guard deleted" case_ac8_home
  mut_apply delete '[ -n "$SS_TOP" ] || SS_TOP="$(gitdir_owner "$ROOT")"' && killed_by "AC9 .git -> work tree resolution skipped" case_ac9_root
  mut_apply flip 'ROOT="$(cd "$ROOT" 2>/dev/null && pwd)" && [ -n "$ROOT" ] || ss_err' 'ROOT="$(cd "$ROOT" && pwd)"; true || ss_err' \
    && killed_by "AC9 unchecked cd into --root" case_ac9_root
  mut_apply delete 'unset CDPATH' && killed_by "AC9 CDPATH left set" case_ac9_root
  mut_apply flip 'if [ -n "$(ekey WEBHOOK_URL)" ]; then' 'if [ -n "$(ekey WEBHOOK_URL)${LOOMWRIGHT_WEBHOOK_URL:-}" ]; then' \
    && killed_by "AC3 webhook done from the raw env var" leg_telemetry_webhook
  mut_apply flip 'map(.detail |= (scrub | .[0:160]))' 'map(.detail |= (.[0:160] | scrub))' && killed_by "AC10 cap before scrub" case_ac10_secrets
  mut_apply delete 'export GIT_ALLOW_PROTOCOL=' && killed_by "AC11 GIT_ALLOW_PROTOCOL export deleted" case_ac11_offline
  mut_apply delete '[ "$NETWORK" -eq 1 ] || ! env LC_ALL=C grep -q' && killed_by "AC11 memory offline verdict passed through" case_ac11_memory
  mut_apply delete 'row automate partial "merge: auto with no required checks' && killed_by "automate unprotected auto-merge row deleted" leg_automate
  mut_apply flip "grep -q '(source: profile)' <<<\"\$out\"; then" 'true; then' && killed_by "automate unset read as set" leg_automate
}

for c in case_ac1_registry case_ac2_shape case_ac3_providers case_ac4_providers case_ac5_endpoint case_ac6_loopback \
         case_ac6_stack case_ac7_robust case_ac8_home case_ac9_root case_ac10_secrets case_ac11_offline case_ac11_memory \
         leg_observability_basics leg_root_env leg_telemetry_webhook leg_beads_mysql leg_memory_rules_statusline \
         leg_base_branch leg_automate leg_unknown_helpers run_mutants; do
  echo "-- $c"; "$c"
done

echo "test-setup-status: $PASSES passed, $FAILS failed"
[ "$FAILS" -eq 0 ]
