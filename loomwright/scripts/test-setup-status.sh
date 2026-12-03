#!/usr/bin/env bash
# test-setup-status.sh — self-test for setup-status.sh (the one machine-readable `/setup` status).
#
# Runs the REAL script and the REAL helpers it reuses, in mktemp -d fixtures only: HOME relocated,
# `env -i` so the caller's DB_* / LOOMWRIGHT_WEBHOOK_URL never leak in, a failing `gh` stub first on
# PATH, and the docker / bd seams (LOOMWRIGHT_DOCKER_BIN / LOOMWRIGHT_BD_BIN) pointed at stubs.
#
#   leg_shape          one object, schema_version 1, every row carrying the six keys, fix/fix_kind null
#                      exactly when state is done, fix_kind in {runnable, manual_input}
#   leg_registry       REGISTRY DRIFT: the rows are the Pattern 2 registry's modules, in order, each
#                      exactly once, and none is the "no check for this module" fallback; a registry
#                      gaining a module still gets one `unknown` row for it
#   leg_<module>       each state the module's check can reach (done / missing / partial / unknown)
#   leg_unknown_helpers a reused helper that prints nothing or fails ⇒ that row is `unknown`, never done
#   leg_mysql_pin      the mysql-mcp .mcp.json version pin enriches the detail; an unsafe pin and an
#                      absent .mcp.json add nothing
#   leg_secrets        planted webhook URLs (env, user scope, repo-relative), a telemetry destination,
#                      DB_* values and OTLP endpoint/headers appear NOWHERE in the output; secret
#                      values that are substrings of fixed text (DB_PASS=mysql) scrub detail only; the
#                      160-char cap runs after the scrub (no straddling-prefix leak, no overlong detail)
#                      and secrets scrub longest-first (DB_USER=admin + DB_PASS=admin123 leave no `123`)
#   leg_readonly       the project tree, its .git refs and HOME are byte-identical before and after;
#                      offline, origin/HEAD is not written (the resolver's set-head is sealed)
#   leg_network        --network lets the resolver's set-head reach a file:// origin
#   leg_providers_resolved  the providers row follows the resolver's resolved seats in every case:
#                      the `.voter_provider` alias routed is done; a routing the resolver refuses for
#                      every seat is partial with its reason (never "Claude everywhere")
#   leg_root_gitdir    --root at / inside .git reports the owning work tree; a bare git dir is refused
#   leg_no_jq / leg_bad_arg  a one-line JSON error object, exit 0 — valid JSON even when the message
#                      carries a tab or newline (from an unknown argument or --root)
# bash 3.2 / BSD and Linux.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SS="$HERE/setup-status.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-setup-status.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FAILS=0; PASSES=0
ok() { PASSES=$((PASSES + 1)); }
no() { FAILS=$((FAILS + 1)); echo "  FAIL: $*"; }

JQ_REAL="$(command -v jq)"; GIT_REAL="$(command -v git)"
[ -n "$JQ_REAL" ] || { echo "test-setup-status: jq is required"; exit 1; }

STUB="$TMP/stub"; mkdir -p "$STUB"
printf '#!/bin/sh\nexit 1\n' > "$STUB/gh"; chmod +x "$STUB/gh"
printf '#!/bin/sh\nexit 0\n' > "$STUB/bd"; chmod +x "$STUB/bd"
# docker stub: `compose ... ps -q` prints $DOCKER_IDS lines; `inspect` prints one line per id, the
# health word taken from $DOCKER_HEALTH (comma list, cycled).
cat > "$STUB/docker" <<'EOF'
#!/bin/sh
case "$1" in
  compose) for i in $(echo "$DOCKER_IDS" | tr ',' ' '); do echo "$i"; done ;;
  inspect) shift 2; set -- $(echo "$DOCKER_HEALTH" | tr ',' ' '); for h in "$@"; do echo "$h"; done ;;
esac
exit 0
EOF
chmod +x "$STUB/docker"
BASEPATH="$STUB:$(dirname "$JQ_REAL"):$(dirname "$GIT_REAL"):/usr/bin:/bin:/usr/sbin:/sbin"

H="$TMP/home"
CCD="$H/.claude"   # the fixture user-scope config dir
newhome() { rm -rf "$H"; mkdir -p "$CCD/loomwright"; }

# fixture repo: one commit, origin = https://github.com/acme/widget.git (never fetched), origin/main +
# origin/HEAD planted locally so the base branch resolves from origin-head.
R="$TMP/repo"
newrepo() {
  rm -rf "$R"; mkdir -p "$R"
  ( cd "$R" && git init -q -b main 2>/dev/null || git init -q; git checkout -q -B main
    git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
    git remote add origin https://github.com/acme/widget.git
    git update-ref refs/remotes/origin/main HEAD
    git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main )
}

# run_ss [VAR=value ...] -- [script args] — prints the JSON
run_ss() {
  local envs=""
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do envs="$envs $1"; shift; done
  [ $# -gt 0 ] && shift
  # shellcheck disable=SC2086
  ( cd "$R" 2>/dev/null || cd "$TMP"; env -i HOME="$H" PATH="$BASEPATH" TMPDIR="$TMP" \
      LOOMWRIGHT_DOCKER_BIN="$TMP/no-docker" LOOMWRIGHT_BD_BIN="$TMP/no-bd" $envs \
      bash "${SS_UNDER_TEST:-$SS}" --json --root "${ROOT_UNDER_TEST:-$R}" "$@" )
}
st() { printf '%s' "$1" | jq -r --arg m "$2" '.modules[] | select(.module == $m) | .state'; }
fld() { printf '%s' "$1" | jq -r --arg m "$2" --arg f "$3" '.modules[] | select(.module == $m) | .[$f] | if type == "array" then join(",") else tostring end'; }
expect() { # <json> <module> <state> <label>
  local got; got="$(st "$1" "$2")"
  if [ "$got" = "$3" ]; then ok; else no "$4: $2 state=$got, want $3 (detail: $(fld "$1" "$2" detail))"; fi
}

settings() { printf '%s\n' "$1" > "$CCD/settings.json"; }
egress() { printf '%s\n' "$1" > "$CCD/loomwright/egress.json"; }

# ---- shape + registry ---------------------------------------------------------------------------
leg_shape() {
  newhome; newrepo
  local out; out="$(run_ss --)"; echo "$out" > "$TMP/shape.json"
  printf '%s' "$out" | jq -e '.schema_version == 1 and (.generated_at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T")) and .network == false and (.modules | type == "array")' >/dev/null \
    && ok || no "shape: header keys"
  printf '%s' "$out" | jq -e 'all(.modules[]; (keys | sort) == ["detail","fix","fix_kind","inputs","module","state"]
      and (.state | IN("done","missing","partial","unknown"))
      and ((.state == "done") == (.fix == null)) and ((.fix == null) == (.fix_kind == null))
      and (.fix_kind == null or (.fix_kind | IN("runnable","manual_input")))
      and (.inputs | type == "array") and (.detail | length <= 160))' >/dev/null \
    && ok || no "shape: a row breaks the row contract: $out"
  [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1 ] && ok || no "shape: output is not one line"
}

registry_modules() {
  awk '/^### Pattern 2/ {s = 1; next} s && /^### / {exit} s && /^\| `[^`]+` \|/ {print}' "$1" \
    | awk -F '|' '{m = $2; gsub(/[ `]/, "", m); print m}'
}
leg_registry() {
  local reg="$HERE/../skills/setup/SKILL.md" want got
  want="$(registry_modules "$reg")"
  [ -n "$want" ] && ok || no "registry: no Pattern 2 modules parsed"
  got="$(jq -r '.modules[].module' "$TMP/shape.json")"
  [ "$got" = "$want" ] && ok || no "registry drift: rows [$(echo $got)] != registry [$(echo $want)]"
  [ -z "$(jq -r '.modules[].module' "$TMP/shape.json" | sort | uniq -d)" ] && ok || no "registry: a module has more than one row"
  jq -e 'all(.modules[]; .detail != "no setup-status check for this module yet")' "$TMP/shape.json" >/dev/null \
    && ok || no "registry: a registry module has no real check (fallback row present)"
  # a registry that gains a module still yields exactly one row for it, unknown
  awk '{print} /^\| `providers` \|/ {print "| `newthing` | `status` | x | y | z |"}' "$reg" > "$TMP/reg.md"
  local out; out="$(run_ss LOOMWRIGHT_SETUP_REGISTRY="$TMP/reg.md" --)"
  expect "$out" newthing unknown "registry: an unknown module"
  [ "$(printf '%s' "$out" | jq '[.modules[] | select(.module == "newthing")] | length')" = 1 ] && ok || no "registry: newthing rows != 1"
}

# ---- per module ---------------------------------------------------------------------------------
leg_observability() {
  newhome; newrepo
  local D="LOOMWRIGHT_DOCKER_BIN=$STUB/docker" obs="$CCD/loomwright/observability"
  expect "$(run_ss --)" observability missing "obs no settings"
  settings '{not json'; expect "$(run_ss --)" observability unknown "obs unparseable settings"
  settings '{"env":{}}'; expect "$(run_ss --)" observability missing "obs no env block"
  settings '{"env":{"CLAUDE_CODE_ENABLE_TELEMETRY":"1","OTEL_TRACES_EXPORTER":"console"}}'
  expect "$(run_ss --)" observability done "obs console"
  settings '{"env":{"CLAUDE_CODE_ENABLE_TELEMETRY":"1","OTEL_TRACES_EXPORTER":"otlp","OTEL_EXPORTER_OTLP_ENDPOINT":"https://otel.example.invalid:4318"}}'
  expect "$(run_ss --)" observability done "obs external"
  settings '{"env":{"CLAUDE_CODE_ENABLE_TELEMETRY":"1","OTEL_TRACES_EXPORTER":"otlp","OTEL_EXPORTER_OTLP_ENDPOINT":"http://localhost:9999"}}'
  expect "$(run_ss --)" observability partial "obs local endpoint, stack copy missing"
  mkdir -p "$obs"; : > "$obs/docker-compose.yml"; : > "$obs/.env"
  expect "$(run_ss --)" observability unknown "obs docker absent"
  expect "$(run_ss "$D" DOCKER_IDS=a1,b2,c3,d4,e5,f6,a7 DOCKER_HEALTH=healthy,healthy,healthy,healthy,healthy,healthy,healthy --)" observability done "obs 7/7 healthy"
  expect "$(run_ss "$D" DOCKER_IDS=a1,b2 DOCKER_HEALTH=healthy,starting --)" observability unknown "obs booting"
  expect "$(run_ss "$D" DOCKER_IDS=a1,b2 DOCKER_HEALTH=healthy,unhealthy --)" observability partial "obs unhealthy"
  expect "$(run_ss "$D" DOCKER_IDS= --)" observability partial "obs stack down"
}

leg_telemetry_webhook() {
  newhome; newrepo
  local out
  out="$(run_ss --)"
  expect "$out" telemetry missing "telemetry unset"; expect "$out" webhook missing "webhook unset"
  [ "$(fld "$out" webhook fix_kind)" = manual_input ] && [ "$(fld "$out" webhook inputs)" = webhook_url ] && ok || no "webhook missing: fix_kind/inputs"
  [ "$(fld "$out" telemetry inputs)" = telemetry_repo ] && ok || no "telemetry missing: inputs"
  egress '{"schema_version":1,"repos":{"acme/widget":{"telemetry":"always_allow","telemetry_repo":"x/y","webhook_url":"https://h.invalid/a"}}}'
  out="$(run_ss --)"; expect "$out" telemetry done "telemetry enabled"; expect "$out" webhook done "webhook user scope"
  egress '{"schema_version":1,"repos":{"acme/widget":{"telemetry":"always_allow"}}}'
  expect "$(run_ss --)" telemetry partial "telemetry consent without destination"
  egress '{"schema_version":1,"repos":{"acme/widget":{"telemetry":"no"}}}'
  expect "$(run_ss --)" telemetry done "telemetry declined"
  expect "$(run_ss LOOMWRIGHT_WEBHOOK_URL=https://env.invalid/x --)" webhook done "webhook env"
  egress '{broken'
  out="$(run_ss --)"; expect "$out" telemetry unknown "telemetry unreadable egress"; expect "$out" webhook unknown "webhook unreadable egress"
  rm -f "$CCD/loomwright/egress.json"
  mkdir -p "$R/.supervisor"; echo '{"webhook_url":"https://repo.invalid/x"}' > "$R/.supervisor/config.json"
  out="$(run_ss --)"; expect "$out" webhook missing "webhook repo-requested only"
  case "$(fld "$out" webhook detail)" in *"not honoured"*) ok ;; *) no "webhook: repo-requested note missing" ;; esac
  # not a git repo
  mkdir -p "$TMP/plain"
  out="$(ROOT_UNDER_TEST="$TMP/plain" run_ss --)"
  expect "$out" telemetry unknown "telemetry not a repo"; expect "$out" webhook unknown "webhook not a repo"
}

leg_beads() {
  newhome; newrepo
  expect "$(run_ss --)" beads missing "beads no bd"
  expect "$(run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" --)" beads partial "beads not initialised"
  mkdir -p "$R/.beads"; expect "$(run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" --)" beads done "beads ready"
  # --root at a subdirectory reads the work tree's top-level, like the reused helpers do
  mkdir -p "$R/sub/deeper"
  expect "$(ROOT_UNDER_TEST="$R/sub/deeper" run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" --)" beads done "beads --root at a subdirectory"
}

leg_mysql() {
  newhome; newrepo
  local out
  out="$(run_ss --)"; expect "$out" mysql-mcp missing "mysql none"
  [ "$(fld "$out" mysql-mcp inputs)" = "DB_HOST,DB_USER,DB_PASS,DB_NAME" ] && ok || no "mysql: inputs $(fld "$out" mysql-mcp inputs)"
  out="$(run_ss DB_HOST=h DB_USER=u --)"; expect "$out" mysql-mcp partial "mysql some"
  [ "$(fld "$out" mysql-mcp inputs)" = "DB_PASS,DB_NAME" ] && ok || no "mysql partial: inputs"
  expect "$(run_ss DB_HOST=h DB_USER=u DB_PASS=p DB_NAME=n --)" mysql-mcp done "mysql all"
}

leg_mysql_pin() {
  newhome; newrepo
  local p="$TMP/pin/lw" out
  rm -rf "$TMP/pin"; stub_plugin "$p" 'exit 0'; mkdir -p "$TMP/pin/mysql-mcp"
  printf '{"mcpServers":{"mysql":{"args":["--from","vikashruhil-mysql-mcp==9.8.7","mysql-mcp"]}}}\n' > "$TMP/pin/mysql-mcp/.mcp.json"
  out="$(SS_UNDER_TEST="$p/scripts/setup-status.sh" run_ss --)"
  [ "$(fld "$out" mysql-mcp detail)" = "missing: DB_HOST DB_USER DB_PASS DB_NAME (pinned v9.8.7)" ] && ok || no "mysql pin: detail $(fld "$out" mysql-mcp detail)"
  out="$(SS_UNDER_TEST="$p/scripts/setup-status.sh" run_ss DB_HOST=h DB_USER=u DB_PASS=p DB_NAME=n --)"
  [ "$(fld "$out" mysql-mcp detail)" = "configured (pinned v9.8.7)" ] && ok || no "mysql pin done: detail $(fld "$out" mysql-mcp detail)"
  printf '{"mcpServers":{"mysql":{"args":["x==1.0;rm -rf /"]}}}\n' > "$TMP/pin/mysql-mcp/.mcp.json"
  out="$(SS_UNDER_TEST="$p/scripts/setup-status.sh" run_ss --)"
  [ "$(fld "$out" mysql-mcp detail)" = "missing: DB_HOST DB_USER DB_PASS DB_NAME" ] && ok || no "mysql unsafe pin: detail $(fld "$out" mysql-mcp detail)"
  rm -f "$TMP/pin/mysql-mcp/.mcp.json"
  out="$(SS_UNDER_TEST="$p/scripts/setup-status.sh" run_ss --)"
  [ "$(fld "$out" mysql-mcp detail)" = "missing: DB_HOST DB_USER DB_PASS DB_NAME" ] && ok || no "mysql no .mcp.json: detail $(fld "$out" mysql-mcp detail)"
}

leg_memory() {
  newhome; newrepo
  printf 'node_modules/\n' > "$R/.gitignore"
  expect "$(run_ss --)" memory partial "memory unintended path committable"
  printf '.claude/\n.supervisor/\n' > "$R/.gitignore"
  expect "$(run_ss --)" memory missing "memory not configured"
  ( cd "$R" && env HOME="$H" bash "$HERE/setup-memory.sh" apply </dev/null >/dev/null 2>&1 )
  expect "$(run_ss --)" memory done "memory applied"
  printf '<<<<<<< HEAD\na\n=======\nb\n>>>>>>> x\n' > "$R/.gitignore"
  expect "$(run_ss --)" memory partial "memory unparseable .gitignore"
  mkdir -p "$TMP/plain2"
  expect "$(ROOT_UNDER_TEST="$TMP/plain2" run_ss --)" memory unknown "memory not a repo"
  # gated: the findings ledger carries a record outside the allowlist (test-setup-memory.d/04's (m)
  # fixture: a clean own-slug record plus one foreign record), so setup-memory.sh check says `gated`
  newrepo
  mkdir -p "$R/.supervisor/postmortem"
  printf '{"repo":"acme/widget","number":1}\n{"repo":"otherhub/otherrepo","number":7}\n' > "$R/.supervisor/postmortem/results.jsonl"
  local out; out="$(run_ss --)"
  expect "$out" memory partial "memory gated, no allowlist request file"
  case "$(fld "$out" memory detail)" in *WITHHELD*) ok ;; *) no "memory gated: detail $(fld "$out" memory detail)" ;; esac
  [ "$(fld "$out" memory fix_kind)" = manual_input ] && ok || no "memory gated: fix_kind $(fld "$out" memory fix_kind)"
  # ... with a non-empty .agent/meta-allowlist.txt, offline: its request entries need gh ⇒ unknown
  mkdir -p "$R/.agent"; echo 'otherhub/otherrepo' > "$R/.agent/meta-allowlist.txt"
  out="$(run_ss --)"
  expect "$out" memory unknown "memory gated, allowlist requests unverifiable offline"
  case "$(fld "$out" memory detail)" in *"--network"*) ok ;; *) no "memory gated offline: detail $(fld "$out" memory detail)" ;; esac
  # an EMPTY request file is not a request: still partial
  : > "$R/.agent/meta-allowlist.txt"
  expect "$(run_ss --)" memory partial "memory gated, empty allowlist request file"
}

leg_rules() {
  newhome; newrepo
  expect "$(run_ss --)" rules missing "rules none"
  ( cd "$R" && env HOME="$H" bash "$HERE/seed-rules.sh" seed --confirm </dev/null >/dev/null 2>&1 )
  expect "$(run_ss --)" rules done "rules seeded"
  local f; f="$(ls "$R/.agent/rules/"*.json | head -n 1)"; rm -f "$f"
  expect "$(run_ss --)" rules partial "rules one category removed"
}

leg_statusline() {
  newhome; newrepo
  expect "$(run_ss --)" statusline missing "statusline absent"
  settings '{"statusLine":{"type":"command","command":"/somewhere/mine.sh"}}'
  local out; out="$(run_ss --)"; expect "$out" statusline partial "statusline foreign"
  [ "$(fld "$out" statusline fix_kind)" = manual_input ] && ok || no "statusline foreign: fix_kind"
  settings '{nope'; expect "$(run_ss --)" statusline unknown "statusline unparseable"
  settings '{}'; ( env HOME="$H" bash "$HERE/setup-statusline.sh" apply </dev/null >/dev/null 2>&1 )
  expect "$(run_ss --)" statusline done "statusline applied"
}

leg_base_branch() {
  newhome; newrepo
  local out
  out="$(run_ss --)"; expect "$out" base-branch done "base origin-head"
  case "$(fld "$out" base-branch detail)" in "main (source: origin-head)") ok ;; *) no "base detail: $(fld "$out" base-branch detail)" ;; esac
  ( cd "$R" && git symbolic-ref -d refs/remotes/origin/HEAD )
  out="$(run_ss --)"; expect "$out" base-branch unknown "base offline unresolved with origin"
  [ "$(fld "$out" base-branch inputs)" = branch ] && ok || no "base: inputs"
  ( cd "$R" && git remote remove origin )
  expect "$(run_ss --)" base-branch missing "base unresolved, no origin"
  mkdir -p "$R/.supervisor"; echo '{"base_branch":"main"}' > "$R/.supervisor/config.json"
  expect "$(run_ss --)" base-branch done "base from config"
  echo '{"base_branch":"bad..name"}' > "$R/.supervisor/config.json"
  expect "$(run_ss --)" base-branch partial "base invalid config"
}

leg_providers() {
  newhome; newrepo
  expect "$(run_ss --)" providers missing "providers absent"
  # routed for real: a known seat, the provider granted in the user-scope egress file (the shape
  # `setup-routing.sh apply --grant` writes: repos.<slug>.providers) and its CLI on PATH
  local cli="$TMP/cli" out; rm -rf "$cli"; mkdir -p "$cli"
  printf '#!/bin/sh\nexit 0\n' > "$cli/codex"; chmod +x "$cli/codex"
  mkdir -p "$R/.supervisor"; echo '{"routing":{"seats":{"code_reviewer":"codex"}}}' > "$R/.supervisor/config.json"
  egress '{"schema_version":1,"repos":{"acme/widget":{"providers":["codex"]}}}'
  expect "$(run_ss PATH="$cli:$BASEPATH" --)" providers done "providers routed"
  # granted, CLI absent: the resolver falls back to Claude (provider_unavailable) — not done
  out="$(run_ss --)"; expect "$out" providers partial "providers granted, CLI absent"
  case "$(fld "$out" providers detail)" in *provider_unavailable*) ok ;; *) no "providers unavailable: detail $(fld "$out" providers detail)" ;; esac
  # named in config, never granted: resolves to Claude (provider_not_granted) — not done
  rm -f "$CCD/loomwright/egress.json"
  out="$(run_ss PATH="$cli:$BASEPATH" --)"; expect "$out" providers partial "providers named but not granted"
  case "$(fld "$out" providers detail)" in *provider_not_granted*) ok ;; *) no "providers not granted: detail $(fld "$out" providers detail)" ;; esac
  case "$(fld "$out" providers detail)" in *codex*) no "providers not granted: detail echoes the provider" ;; *) ok ;; esac
  [ "$(fld "$out" providers fix)" = "/setup providers apply" ] && [ "$(fld "$out" providers fix_kind)" = manual_input ] \
    && [ "$(fld "$out" providers inputs)" = provider_grant ] && ok || no "providers not granted: fix/fix_kind/inputs"
  # a misspelled seat id: the resolver refuses every seat (unknown_seat) — not done
  echo '{"routing":{"seats":{"code-reviewer":"codex"}}}' > "$R/.supervisor/config.json"
  egress '{"schema_version":1,"repos":{"acme/widget":{"providers":["codex"]}}}'
  out="$(run_ss PATH="$cli:$BASEPATH" --)"; expect "$out" providers partial "providers misspelled seat"
  case "$(fld "$out" providers detail)" in *unknown_seat*) ok ;; *) no "providers misspelled seat: detail $(fld "$out" providers detail)" ;; esac
  rm -f "$CCD/loomwright/egress.json"
  # only a routed seat is done: an empty or ill-shaped .routing is never guessed done (the resolver's rule)
  local rv
  for rv in '{}' '{"seats":{}}' '{"on_unavailable":"strict"}'; do
    echo "{\"routing\":$rv}" > "$R/.supervisor/config.json"
    expect "$(run_ss --)" providers missing "providers routing $rv (no seat routed)"
  done
  for rv in 'false' 'true' '"x"' '[]' '0' '{"seats":[]}' '{"seats":"openai"}'; do
    echo "{\"routing\":$rv}" > "$R/.supervisor/config.json"
    expect "$(run_ss --)" providers partial "providers routing $rv (resolver: config_unparseable)"
  done
  echo '{} {}' > "$R/.supervisor/config.json"
  expect "$(run_ss --)" providers partial "providers unparseable config"
  # a config.json WITHOUT a routing key: setup-routing.sh prints jq -c's quoted `"absent"`
  echo '{"base_branch":"main"}' > "$R/.supervisor/config.json"
  expect "$(run_ss --)" providers missing "providers config without routing key"
  echo '{"routing":null}' > "$R/.supervisor/config.json"
  expect "$(run_ss --)" providers missing "providers routing null"
}

# the row is the resolver's resolved seats in EVERY case — not the shape of `.routing`
leg_providers_resolved() {
  newhome; newrepo
  local cli="$TMP/cli-grok" out rv
  rm -rf "$cli"; mkdir -p "$cli" "$R/.supervisor"
  printf '#!/bin/sh\nexit 0\n' > "$cli/grok"; chmod +x "$cli/grok"
  egress '{"schema_version":1,"repos":{"acme/widget":{"providers":["grok"]}}}'
  # the back-compatible `.voter_provider` alias routes heal_voter with no `.routing` key at all
  echo '{"voter_provider":"grok"}' > "$R/.supervisor/config.json"
  out="$(run_ss PATH="$cli:$BASEPATH" --)"; expect "$out" providers done "providers voter_provider alias"
  case "$(fld "$out" providers detail)" in "routed: 1 seat(s)"*) ok ;; *) no "providers alias: detail $(fld "$out" providers detail)" ;; esac
  # a routing the resolver refuses for every seat is partial with ITS reason, never "Claude everywhere"
  for rv in '{"routing":{"default":"grok"}}=routing_default_not_claude' \
            '{"routing":{"on_unavailable":"x"}}=config_unparseable' '{"routing":"absent"}=config_unparseable'; do
    echo "${rv%=*}" > "$R/.supervisor/config.json"
    out="$(run_ss PATH="$cli:$BASEPATH" --)"; expect "$out" providers partial "providers ${rv%=*}"
    case "$(fld "$out" providers detail)" in *"(${rv##*=})") ok ;; *) no "providers ${rv%=*}: detail $(fld "$out" providers detail)" ;; esac
    [ "$(fld "$out" providers fix_kind)" = manual_input ] && [ "$(fld "$out" providers inputs)" = seat_routing ] \
      && ok || no "providers ${rv%=*}: fix_kind/inputs"
  done
}

# --root at or inside the repo's .git reports on the work tree that owns it, row for row
leg_root_gitdir() {
  newhome; newrepo
  mkdir -p "$R/.beads"
  local want got d
  want="$(run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" -- | jq -c '.modules')"
  for d in "$R/.git" "$R/.git/refs"; do
    got="$(ROOT_UNDER_TEST="$d" run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" -- | jq -c '.modules')"
    [ -n "$want" ] && [ "$got" = "$want" ] && ok || no "--root $d: rows differ from --root \$R: $got"
  done
  # a git dir no work tree owns (bare) is refused through the error object
  rm -rf "$TMP/lone.git"; git init -q --bare "$TMP/lone.git"
  got="$(ROOT_UNDER_TEST="$TMP/lone.git" run_ss --)"
  printf '%s' "$got" | jq -e '.schema_version == 1 and (.error | startswith("usage: --root"))' >/dev/null \
    && ok || no "--root at a bare git dir: not refused: $got"
}

leg_home_unset() {
  newhome; newrepo
  local out rc
  out="$( cd "$R" && env -i PATH="$BASEPATH" TMPDIR="$TMP" LOOMWRIGHT_DOCKER_BIN="$TMP/no-docker" LOOMWRIGHT_BD_BIN="$TMP/no-bd" \
      bash "$SS" --json --root "$R" 2>"$TMP/nohome.err" )"; rc=$?
  [ "$rc" -eq 0 ] && ok || no "HOME unset: exit $rc (stderr: $(head -c 200 "$TMP/nohome.err"))"
  printf '%s' "$out" | jq -e '.schema_version == 1 and (.modules | length) > 0' >/dev/null && ok || no "HOME unset: not the status JSON: $out"
  printf '%s' "$out" | jq -e 'all(.modules[]; .state == "unknown" and (.inputs == ["HOME"]))' >/dev/null \
    && ok || no "HOME unset: a row was decided without HOME: $(printf '%s' "$out" | jq -c '[.modules[] | {module, state}]')"
  out="$( cd "$R" && env -i HOME= PATH="$BASEPATH" TMPDIR="$TMP" LOOMWRIGHT_DOCKER_BIN="$TMP/no-docker" LOOMWRIGHT_BD_BIN="$TMP/no-bd" \
      bash "$SS" --json --root "$R" 2>/dev/null )"; rc=$?
  [ "$rc" -eq 0 ] && printf '%s' "$out" | jq -e 'all(.modules[]; .state == "unknown")' >/dev/null && ok || no "HOME empty: rc=$rc out=$out"
}

# otlp_settings_json JSON — user-scope settings with telemetry on and the OTLP endpoint set to the
# raw JSON value JSON (a string, or a number / object to prove a non-string is no endpoint)
otlp_settings_json() { settings "{\"env\":{\"CLAUDE_CODE_ENABLE_TELEMETRY\":\"1\",\"OTEL_TRACES_EXPORTER\":\"otlp\",\"OTEL_EXPORTER_OTLP_ENDPOINT\":$1}}"; }
# otlp_settings ENDPOINT — the same, with the endpoint as a JSON string
otlp_settings() { otlp_settings_json "\"$1\""; }
leg_obs_local_hosts() {
  newhome; newrepo
  local ep
  # every loopback / any-address spelling is LOCAL (so the stack is checked), never "external"
  for ep in "http://[::1]:4318" "http://[::1]" "http://0.0.0.0:4318" "http://127.0.0.2:4318" "http://LOCALHOST:4318" "http://user@localhost:4318/v1"; do
    otlp_settings "$ep"
    expect "$(run_ss --)" observability partial "obs local endpoint $ep, stack copy missing"
  done
  # telemetry on but no usable endpoint: nothing receives the data — partial, never done. Empty,
  # whitespace-only, a scheme with no host, and a non-string JSON value (object, number) alike
  for ep in "" " " "http://" "  http://  " "http://user@:4318/v1"; do
    otlp_settings "$ep"
    expect "$(run_ss --)" observability partial "obs no usable endpoint '$ep'"
  done
  for ep in '{}' '4318' '[]' 'true'; do
    otlp_settings_json "$ep"
    expect "$(run_ss --)" observability partial "obs non-string endpoint $ep"
  done
  # surrounding whitespace is trimmed; a scheme-less host still parses
  otlp_settings "  https://otel.example.invalid:4318  "
  expect "$(run_ss --)" observability done "obs external endpoint with surrounding whitespace"
  otlp_settings "localhost:4318"
  expect "$(run_ss --)" observability partial "obs scheme-less local endpoint, stack copy missing"
  for ep in "https://otel.example.invalid:4318" "http://[2001:db8::1]:4318" "http://10.0.0.5:4318"; do
    otlp_settings "$ep"
    expect "$(run_ss --)" observability done "obs external endpoint $ep"
  done
}

leg_db_identifiers() {
  newhome; newrepo
  mkdir -p "$R/.supervisor"; echo '{"base_branch":"main"}' > "$R/.supervisor/config.json"
  local out
  # DB_HOST / DB_USER / DB_NAME are identifiers, not credentials: they must not redact ordinary text
  out="$(run_ss DB_NAME=main DB_USER=main DB_HOST=main --)"
  [ "$(fld "$out" base-branch detail)" = "main (source: config)" ] && ok || no "DB identifiers: base-branch detail $(fld "$out" base-branch detail)"
  # DB_PASS is a credential and still is scrubbed
  out="$(run_ss DB_PASS=main --)"
  case "$(fld "$out" base-branch detail)" in *'[redacted]'*) ok ;; *) no "DB_PASS no longer scrubbed: $(fld "$out" base-branch detail)" ;; esac
}

# a copy of the plugin's scripts dir as symlinks, with the named helpers replaced by $2's body
stub_plugin() { # <dir> <stub body>
  local d="$1" f; mkdir -p "$d/scripts" "$d/skills/setup"
  for f in "$HERE"/*; do ln -s "$f" "$d/scripts/$(basename "$f")"; done
  rm -f "$d/scripts/setup-status.sh"; cp "$SS" "$d/scripts/setup-status.sh"
  ln -s "$HERE/../skills/setup/SKILL.md" "$d/skills/setup/SKILL.md"
  for f in setup-memory.sh seed-rules.sh setup-statusline.sh setup-base-branch.sh setup-routing.sh; do
    rm -f "$d/scripts/$f"; printf '#!/usr/bin/env bash\n%s\n' "$2" > "$d/scripts/$f"
  done
}
leg_unknown_helpers() {
  newhome; newrepo
  local out m
  stub_plugin "$TMP/p-empty" 'exit 0'
  stub_plugin "$TMP/p-fail" 'echo "garbage"; exit 2'
  for p in p-empty p-fail; do
    out="$(SS_UNDER_TEST="$TMP/$p/scripts/setup-status.sh" run_ss --)"
    for m in memory rules statusline base-branch providers; do expect "$out" "$m" unknown "helper $p"; done
  done
  # a routing cell that names seats, but no resolved-seats lines to read: never guessed done
  stub_plugin "$TMP/p-noseats" "echo 'config .routing: {\"seats\":{\"code_reviewer\":\"codex\"}}'"
  expect "$(SS_UNDER_TEST="$TMP/p-noseats/scripts/setup-status.sh" run_ss --)" providers unknown "providers resolved seats unreadable"
}

# ---- secrets ------------------------------------------------------------------------------------
leg_secrets() {
  newhome; newrepo
  egress '{"schema_version":1,"repos":{"acme/widget":{"telemetry":"always_allow","telemetry_repo":"secretowner/SECRET-TELEMETRY-DEST","webhook_url":"https://hooks.userscope-secret.invalid/SECRET-USERSCOPE-TOKEN"}}}'
  settings '{"env":{"CLAUDE_CODE_ENABLE_TELEMETRY":"1","OTEL_TRACES_EXPORTER":"otlp","OTEL_EXPORTER_OTLP_ENDPOINT":"https://otel-secret-host.invalid:4318/SECRET-OTLP-PATH","OTEL_EXPORTER_OTLP_HEADERS":"Authorization=Basic SECRET-OTLP-HEADER"}}'
  mkdir -p "$R/.supervisor"
  echo '{"webhook_url":"https://repo-secret.invalid/SECRET-REPO-REQUESTED"}' > "$R/.supervisor/config.json"
  echo '{"telemetry_repo":"reqowner/SECRET-REQUESTED-DEST"}' > "$R/.supervisor/telemetry-consent.json"
  local out s
  for envset in "" "LOOMWRIGHT_WEBHOOK_URL=https://hooks.env-secret.invalid/SECRET-ENV-TOKEN LOOMWRIGHT_TELEMETRY_REPO=envowner/SECRET-ENV-DEST"; do
    # shellcheck disable=SC2086
    out="$(run_ss $envset DB_HOST=db-secret-host.invalid DB_USER=SECRET-DB-USER DB_PASS=SECRET-DB-PASS DB_NAME=SECRET-DB-NAME --)"
    printf '%s' "$out" | jq -e . >/dev/null && ok || no "secrets: output not JSON"
    for s in SECRET userscope-secret env-secret otel-secret-host repo-secret db-secret-host secretowner envowner reqowner hooks. "https://" "http://"; do
      case "$out" in *"$s"*) no "secrets: '$s' leaked: $out" ;; *) ok ;; esac
    done
  done
  # the detail still says set/unset
  case "$(fld "$out" webhook detail)" in "set (source: env var)") ok ;; *) no "secrets: webhook detail $(fld "$out" webhook detail)" ;; esac
  # secret values that are substrings of FIXED text (module names, fix commands) scrub detail only:
  # DB_PASS=mysql must not turn `mysql-mcp` into `[redacted]-mcp` (the scrub touches detail only)
  local base; base="$(run_ss --)"
  out="$(run_ss DB_PASS=mysql --)"
  printf '%s' "$out" | jq -e . >/dev/null && ok || no "secrets substring: output not JSON"
  [ "$(printf '%s' "$out" | jq -c '[.modules[].module]')" = "$(printf '%s' "$base" | jq -c '[.modules[].module]')" ] \
    && ok || no "secrets substring: module list changed: $(printf '%s' "$out" | jq -c '[.modules[].module]')"
  [ "$(printf '%s' "$out" | jq -c '[.modules[] | {module, fix, fix_kind, inputs}]')" = "$(printf '%s' "$base" | jq -c '[.modules[] | {module, fix, fix_kind, inputs}] | map(if .module == "mysql-mcp" then .inputs |= map(select(. != "DB_PASS")) else . end)')" ] \
    && ok || no "secrets substring: a fix/fix_kind/inputs string changed: $(printf '%s' "$out" | jq -c '[.modules[] | {module, fix}]')"
  case "$out" in *'[redacted]-mcp'*|*'[redacted]ly'*) no "secrets substring: fixed text was scrubbed: $out" ;; *) ok ;; esac
  # the 160-char cap runs AFTER the scrub: a secret straddling char 160 of a long detail (a stub
  # base-branch headline) leaks no prefix, and a short secret's `[redacted]` cannot push a detail past 160
  local pad; pad="$(printf '%0150d' 0 | tr 0 x)"
  stub_plugin "$TMP/p-long" "echo \"base-branch: ${pad}SuperSecretPassw0rd!\""
  out="$(SS_UNDER_TEST="$TMP/p-long/scripts/setup-status.sh" run_ss DB_PASS='SuperSecretPassw0rd!' --)"
  printf '%s' "$out" | jq -e . >/dev/null && ok || no "secrets cap: output not JSON"
  case "$out" in *SuperSec*) no "secrets cap: a straddling secret leaked a prefix: $(fld "$out" base-branch detail)" ;; *) ok ;; esac
  stub_plugin "$TMP/p-short" "echo \"base-branch: $(printf '%0100d' 0 | tr 0 x) xxx xxx xxx xxx xxx xxx xxx xxx xxx xxx xxx xxx xxx\""
  out="$(SS_UNDER_TEST="$TMP/p-short/scripts/setup-status.sh" run_ss DB_PASS=xxx --)"
  printf '%s' "$out" | jq -e '[.modules[].detail | length] | max <= 160' >/dev/null \
    && ok || no "secrets cap: a detail exceeds 160 chars after scrubbing: $(printf '%s' "$out" | jq -c '[.modules[].detail | length]')"
  case "$(fld "$out" base-branch detail)" in *'[redacted]'*) ok ;; *) no "secrets cap: short secret not scrubbed: $(fld "$out" base-branch detail)" ;; esac
  # longest secret first: a short secret that prefixes a longer one leaves no suffix behind
  stub_plugin "$TMP/p-prefix" 'echo "base-branch: user admin pass admin123"'
  out="$(SS_UNDER_TEST="$TMP/p-prefix/scripts/setup-status.sh" run_ss LOOMWRIGHT_TELEMETRY_REPO=admin DB_PASS=admin123 --)"
  case "$(fld "$out" base-branch detail)" in
    *'[redacted]123'*|*admin*) no "secrets order: a prefix secret left a suffix: $(fld "$out" base-branch detail)" ;;
    "user [redacted] pass [redacted]") ok ;;
    *) no "secrets order: unexpected detail: $(fld "$out" base-branch detail)" ;;
  esac
}

# ---- read-only + network --------------------------------------------------------------------------
snap() { # a checksum of the project tree (incl. .git refs/config), git status, and HOME
  { ( cd "$R" && find . -path ./.git/objects -prune -o -type f -print | env LC_ALL=C sort | while IFS= read -r f; do printf '%s ' "$f"; cksum < "$f"; done
      git status --porcelain --ignored 2>/dev/null )
    ( cd "$H" && find . -print | env LC_ALL=C sort | while IFS= read -r f; do printf '%s ' "$f"; [ -f "$f" ] && cksum < "$f" || echo; done )
  } | cksum
}
leg_readonly() {
  newhome; newrepo
  printf 'node_modules/\n' > "$R/.gitignore"
  mkdir -p "$R/.supervisor"; echo '{"routing":{"seats":{}}}' > "$R/.supervisor/config.json"
  settings '{"env":{"CLAUDE_CODE_ENABLE_TELEMETRY":"1"}}'
  egress '{"schema_version":1,"repos":{"acme/widget":{"telemetry":"no"}}}'
  ( cd "$R" && git symbolic-ref -d refs/remotes/origin/HEAD )
  local before after out; before="$(snap)"
  out="$(run_ss LOOMWRIGHT_BD_BIN="$STUB/bd" --)"
  after="$(snap)"
  [ "$before" = "$after" ] && ok || no "readonly: the project tree or HOME changed"
  # the settings above turn telemetry on with no endpoint key at all: partial, never done
  expect "$out" observability partial "obs telemetry on, endpoint absent"
  ( cd "$R" && git symbolic-ref -q refs/remotes/origin/HEAD >/dev/null ) && no "readonly: origin/HEAD was written offline" || ok
  [ -z "$(ls "$TMP" | grep '^setup-status\.')" ] && ok || no "readonly: temp dir left behind"
}
leg_network() {
  newhome
  local bare="$TMP/bare.git"; rm -rf "$bare" "$R"
  git init -q --bare "$bare"; ( cd "$bare" && git symbolic-ref HEAD refs/heads/main )
  mkdir -p "$TMP/seed" && ( cd "$TMP/seed" && git init -q && git checkout -q -B main && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m s && git push -q "$bare" main 2>/dev/null )
  git clone -q "file://$bare" "$R" 2>/dev/null
  ( cd "$R" && git symbolic-ref -d refs/remotes/origin/HEAD 2>/dev/null; true )
  expect "$(run_ss --)" base-branch unknown "network off: file:// origin refused"
  local out; out="$(run_ss -- --network)"
  expect "$out" base-branch done "network on: set-head resolves"
  printf '%s' "$out" | jq -e '.network == true' >/dev/null && ok || no "network: flag not reported"
}

leg_no_jq_bad_arg() {
  newhome; newrepo
  local out
  out="$(run_ss LOOMWRIGHT_JQ_BIN="$TMP/no-jq" --)"; rc=$?
  [ "$rc" = 0 ] && [ "$out" = '{"schema_version":1,"error":"jq not found — setup-status.sh --json needs jq"}' ] && ok || no "no jq: rc=$rc out=$out"
  out="$(run_ss -- --bogus)"; rc=$?
  [ "$rc" = 0 ] && printf '%s' "$out" | jq -e '.schema_version == 1 and (.error | startswith("usage:"))' >/dev/null && ok || no "bad arg: rc=$rc out=$out"
  # control characters in the echoed value must not break the JSON (JSON forbids them raw)
  local tab nl a
  tab="$(printf '\t')"; nl="
"
  for a in "bo${tab}gus" "bo${nl}gus"; do
    out="$(run_ss -- "$a")"; rc=$?
    [ "$rc" = 0 ] && printf '%s' "$out" | jq -e '.schema_version == 1 and (.error | startswith("usage:"))' >/dev/null \
      && ok || no "bad arg with a control char: rc=$rc out=$out"
    [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1 ] && ok || no "bad arg with a control char: output is not one line: $out"
  done
  out="$(ROOT_UNDER_TEST="$TMP/no${tab}such" run_ss --)"; rc=$?
  [ "$rc" = 0 ] && printf '%s' "$out" | jq -e '.schema_version == 1 and (.error | startswith("usage: --root"))' >/dev/null \
    && ok || no "--root with a tab: rc=$rc out=$out"
}

for leg in leg_shape leg_registry leg_observability leg_telemetry_webhook leg_beads leg_mysql leg_mysql_pin leg_memory \
           leg_rules leg_statusline leg_base_branch leg_providers leg_unknown_helpers leg_secrets \
           leg_readonly leg_network leg_no_jq_bad_arg leg_home_unset leg_obs_local_hosts leg_db_identifiers \
           leg_providers_resolved leg_root_gitdir; do
  echo "-- $leg"; "$leg"
done

echo "test-setup-status: $PASSES passed, $FAILS failed"
[ "$FAILS" -eq 0 ]
