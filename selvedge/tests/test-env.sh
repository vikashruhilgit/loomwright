#!/usr/bin/env bash
# test-env.sh — pins `selvedge env check|init|approve|hook` and the modules behind them
# (selvedge/lib/env-config.mjs, env-approvals.mjs, env.mjs, schemas/selvedge-config.schema.json):
# the exact-origin allowlist and its reasons, the --base read from git, user-scoped sha256 hook
# approvals, the TTY-only approve (driven through a real pseudo-terminal), env init, and the schema /
# validator key-set equality, and the README reasons table kept in sync with REASONS. Every arm turns
# red under its row of the brief's pin-mutation table.
#
# Hermetic: a fresh temp HOME (the user's ~/.claude/selvedge/approvals.json is never touched), temp
# git repos, no network. Needs node (>= 18), git and python3 (for the pty arms); a missing node is a
# FAIL, never a skip.
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$TESTS_DIR/.." && pwd)"
CLI="$PLUGIN_DIR/bin/selvedge"
export SELVEDGE_LIB="$PLUGIN_DIR/lib"
export SELVEDGE_SCHEMA="$PLUGIN_DIR/schemas/selvedge-config.schema.json"

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "  ok   $1"; }
ko() { fail=$((fail + 1)); echo "  FAIL $1"; }

for tool in node git python3; do
  command -v "$tool" >/dev/null 2>&1 || { echo "  FAIL $tool is not on PATH (test-env.sh needs it)"; echo "test-env: 0 passed, 1 failed"; exit 1; }
done

TMP="$(mktemp -d "${TMPDIR:-/tmp}/selvedge-env.XXXXXX")" || exit 1
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
mkdir -p "$HOME"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_NOSYSTEM=1
APPROVALS="$HOME/.claude/selvedge/approvals.json"

# A pseudo-terminal driver: pty.spawn feeds our stdin to the child's terminal. The master_read raises
# at EOF because Python 3.9's pty._copy otherwise loops forever on macOS once the child exits (Linux
# raises EIO itself). Exit status is the child's.
PTY_PY='import os, pty, sys
def rd(fd):
    d = os.read(fd, 1024)
    if not d:
        raise OSError("eof")
    return d
s = pty.spawn(sys.argv[1:], rd)
sys.exit((s >> 8) & 255)'

# run <dir> <cli args…> — sets $rc, $out (stdout), $err (stderr); stdin is /dev/null (no TTY).
run() {
  local dir="$1"; shift
  out="$(cd "$dir" && bash "$CLI" "$@" 2>"$TMP/stderr" </dev/null)"; rc=$?
  err="$(cat "$TMP/stderr")"
}

# mkrepo <dir> — an empty git repo on branch main.
mkrepo() {
  mkdir -p "$1" && git -C "$1" init -q && git -C "$1" symbolic-ref HEAD refs/heads/main
}

# node_eval <js> — runs an ES module with E (env-config) and A (env-approvals) imported.
node_eval() {
  node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const E = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/env-config.mjs').href);
const A = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/env-approvals.mjs').href);
$1"
}

# sha256 hex of a literal string — independent of env-approvals.mjs's canonicalization.
sha_of() { node -e 'process.stdout.write(require("crypto").createHash("sha256").update(process.argv[1]).digest("hex"))' "$1"; }

# write_approval <identity> <sha> — a hand-written approvals.json (the user's own file).
write_approval() {
  mkdir -p "$(dirname "$APPROVALS")"
  node -e 'const [f,i,s]=process.argv.slice(1); require("fs").writeFileSync(f, JSON.stringify({schema_version:1,approvals:{[i]:{hooks_sha256:s}}}))' "$APPROVALS" "$1" "$2"
}

file_mode() { node -e 'process.stdout.write((require("fs").statSync(process.argv[1]).mode & 0o777).toString(8))' "$1"; }

echo "-- CLI dispatch"
out="$(bash "$CLI" 2>&1)"
grep -qE '^ +env <check\|init\|approve\|hook>' <<<"$out" && ok "help lists the env commands" || ko "help has no env line: '$out'"
nonode="$TMP/nonode-bin"; mkdir -p "$nonode"
for c in dirname basename readlink grep head sed cat; do
  p="$(command -v "$c")" && ln -s "$p" "$nonode/$c"
done
out="$(PATH="$nonode" "$BASH" "$CLI" env check 2>&1)"; rc=$?
{ [ "$rc" -eq 1 ] && grep -qF 'need Node.js >= 18' <<<"$out"; } && ok "env with no node on PATH exits 1 naming the need" || ko "env without node: rc=$rc out='$out'"
out="$(PATH="$nonode" "$BASH" "$CLI" --version 2>&1)"; rc=$?
{ [ "$rc" -eq 0 ] && grep -qE '^selvedge [0-9]' <<<"$out"; } && ok "--version still runs with no node on PATH" || ko "--version without node: rc=$rc out='$out'"
run "$TMP" env no-such; [ "$rc" -eq 2 ] && ok "unknown env command exits 2" || ko "unknown env command: rc=$rc"

echo "-- REASONS (the closed list)"
out="$(node_eval '
const want = ["host_not_allowed","remote_resolves_private","remote_mutation_refused","read_only_mutation_refused","proxy_loopback_disabled","proxy_unavailable","env_hooks_unapproved","env_hooks_remote_origin","env_hooks_read_only","playwright_unavailable","placeholder_unset","step_failed","stuck_screen","budget_exceeded","run_interrupted","needs_auth","target_not_ready","criterion_not_testable","side_effect_not_observable","exploration_budget","no_value_read","material_assumption","criterion_plan_invalid","origins_empty","origin_invalid","remote_origin_without_allow_remote","config_absent","config_invalid_json","config_schema_violation","base_config_unreadable","base_mismatch","approve_requires_tty","read_values_public_repo","comment_requires_yes","verdict_missing","port_required","already_frozen","plan_invalid","criteria_invalid","criteria_not_found","planner_failed","plan_modified","already_run","not_frozen","evidence_missing"];
const keys = Object.keys(E.REASONS).sort();
const okSet = JSON.stringify(keys) === JSON.stringify([...want].sort());
const okVals = keys.every((k) => E.REASONS[k] === k);
console.log(Object.isFrozen(E.REASONS) && okSet && okVals ? "yes " + want.length : "no " + JSON.stringify(keys));' 2>&1)"
case "$out" in
  "yes "*) ok "REASONS is frozen and holds exactly the ${out#yes } named reasons (value == key)" ;;
  *) ko "REASONS: $out" ;;
esac
# README sync: the README's reasons table (rows `| \`<reason>\` | …`) and REASONS hold the same keys,
# so a reason added to the code without a documented row (or a stale row) turns this red.
export SELVEDGE_README="$PLUGIN_DIR/README.md"
out="$(node_eval '
const md = (await import("node:fs")).readFileSync(process.env.SELVEDGE_README, "utf8");
const rows = [...md.matchAll(/^\| `([a-z_]+)` \|/gm)].map((m) => m[1]);
const keys = Object.keys(E.REASONS);
const missing = keys.filter((k) => !rows.includes(k));
const extra = rows.filter((r) => !keys.includes(r));
const dupes = rows.filter((r, i) => rows.indexOf(r) !== i);
console.log(missing.length || extra.length || dupes.length ? JSON.stringify({ missing, extra, dupes }) : "yes");' 2>&1)"
[ "$out" = "yes" ] && ok "README sync: every REASONS key has exactly one row in README's reasons table, and no row is unknown" || ko "README reasons table out of sync: $out"

echo "-- origin parsing and the allowlist match (AC2, AC14)"
out="$(node_eval '
const cfg = { origins: ["http://localhost:4001"] };
const r = [
  E.isOriginAllowed(cfg, "http://localhost:4001"),
  E.isOriginAllowed(cfg, "http://localhost:4001/some/path?q=1"),
  E.isOriginAllowed(cfg, "http://localhost:4002"),
  E.isOriginAllowed(cfg, "https://localhost:4001"),
  E.isOriginAllowed(cfg, "http://127.0.0.1:4001"),
  E.isOriginAllowed({ origins: ["http://localhost:80"] }, "http://localhost"),
  E.isOriginAllowed({ origins: ["http://localhost"] }, "http://localhost:80"),
  E.isOriginAllowed({ origins: ["http://localhost:3000"] }, "https://shop.example.com/?next=localhost"),
  E.isOriginAllowed({ origins: ["http://localhost:3000"] }, "http://localhost:3000.evil.example"),
];
console.log(JSON.stringify(r));')"
[ "$out" = '[true,true,false,false,false,false,true,false,false]' ] \
  && ok "isOriginAllowed matches scheme, host AND port exactly (localhost:4001 listed, localhost:4002 refused)" || ko "isOriginAllowed: $out"
out="$(node_eval '
const p = (s) => { const o = E.parseOrigin(s); return o ? o.origin + "|" + o.port : null; };
console.log(JSON.stringify([p("http://localhost:3000"), p("https://example.com"), p("http://[::1]:8080"),
  p("http://localhost:3000/"), p("http://localhost:3000/app"), p("http://localhost:3000?x=1"), p("http://u:p@localhost:3000"),
  p("ftp://localhost:21"), p("localhost:3000"), p("http://LOCALHOST:3000"), p("http://localhost:80"), p(""), p(42),
  E.isLocalOrigin("http://127.0.0.1:1"), E.isLocalOrigin("http://[::1]:1"), E.isLocalOrigin("http://localhost.example.com:1")]));')"
[ "$out" = '["http://localhost:3000|3000","https://example.com|443","http://[::1]:8080|8080",null,null,null,null,null,null,null,null,null,null,true,true,false]' ] \
  && ok "parseOrigin accepts only exact scheme://host[:port]; isLocalOrigin is localhost/127.0.0.1/[::1]" || ko "parseOrigin/isLocalOrigin: $out"

echo "-- env check: origins (AC1, AC2)"
R="$TMP/r-origins"; mkrepo "$R"
printf '{"schema_version":1,"origins":["http://localhost:3000","https://shop.example.com"]}' > "$R/selvedge.json"
run "$R" env check
{ [ "$rc" -eq 2 ] && grep -qF 'remote_origin_without_allow_remote' <<<"$err" && grep -qF 'https://shop.example.com' <<<"$err"; } \
  && ok "AC1 a non-local origin without allow_remote exits 2 naming the reason and the origin" || ko "AC1: rc=$rc err='$err'"
printf '{"schema_version":1,"origins":["http://localhost:3000","https://shop.example.com"],"allow_remote":true}' > "$R/selvedge.json"
run "$R" env check
[ "$rc" -eq 0 ] && grep -qF 'https://shop.example.com (remote)' <<<"$out" && ok "AC1 the same origin with allow_remote: true passes" || ko "AC1 allow_remote: rc=$rc out='$out' err='$err'"
for cfg in '{"schema_version":1}' '{"schema_version":1,"origins":[]}'; do
  printf '%s' "$cfg" > "$R/selvedge.json"; run "$R" env check
  { [ "$rc" -eq 2 ] && grep -qF 'origins_empty' <<<"$err" && grep -qF 'http://localhost:' <<<"$err"; } \
    && ok "AC2 $cfg exits 2 origins_empty with an example http://localhost:<port> line" || ko "AC2 origins_empty $cfg: rc=$rc err='$err'"
done
for bad in 'http://localhost:3000/' 'http://localhost:3000/app' 'http://localhost:3000?next=x' 'http://u:p@localhost:3000' \
           'ftp://localhost:2121' 'localhost:3000' 'http://LOCALHOST:3000' 'http://localhost:3000#x'; do
  printf '{"schema_version":1,"origins":["%s"]}' "$bad" > "$R/selvedge.json"; run "$R" env check
  { [ "$rc" -eq 2 ] && grep -qF 'origin_invalid' <<<"$err" && grep -qF "$bad" <<<"$err"; } \
    && ok "AC2 '$bad' exits 2 origin_invalid naming it" || ko "AC2 origin_invalid '$bad': rc=$rc err='$err'"
done
for good in 'http://localhost:3000' 'http://127.0.0.1:8080' 'http://[::1]:5173'; do
  printf '{"schema_version":1,"origins":["%s"]}' "$good" > "$R/selvedge.json"; run "$R" env check
  [ "$rc" -eq 0 ] && ok "AC2 '$good' is a valid local origin" || ko "AC2 valid '$good': rc=$rc err='$err'"
done
rm -f "$R/selvedge.json"; run "$R" env check
{ [ "$rc" -eq 2 ] && grep -qF 'config_absent' <<<"$err"; } && ok "no selvedge.json exits 2 config_absent" || ko "config_absent: rc=$rc err='$err'"
printf '{"schema_version":1,' > "$R/selvedge.json"; run "$R" env check
{ [ "$rc" -eq 2 ] && grep -qF 'config_invalid_json' <<<"$err"; } && ok "malformed JSON exits 2 config_invalid_json" || ko "config_invalid_json: rc=$rc err='$err'"

echo "-- env check: schema (AC10)"
for cfg in '{"schema_version":1,"origins":["http://localhost:3000"],"allowed_hosts":["x"]}' \
           '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":{"seed":"true","teardown":"true"}}' \
           '{"schema_version":2,"origins":["http://localhost:3000"]}' \
           '{"origins":["http://localhost:3000"]}' \
           '{"schema_version":1,"origins":["http://localhost:3000"],"allow_remote":"yes"}' \
           '{"schema_version":1,"origins":"http://localhost:3000"}' \
           '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":{"seed":1}}' \
           '[1]'; do
  printf '%s' "$cfg" > "$R/selvedge.json"; run "$R" env check
  { [ "$rc" -eq 2 ] && grep -qF 'config_schema_violation' <<<"$err"; } \
    && ok "AC10 $cfg exits 2 config_schema_violation" || ko "AC10 $cfg: rc=$rc err='$err'"
done
printf '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":{"seed":"a","reset":"b","auth_setup":"c"}}' > "$R/selvedge.json"
run "$R" env check
[ "$rc" -eq 0 ] && ok "AC10 all three hook keys (seed, reset, auth_setup) are accepted" || ko "AC10 hook keys: rc=$rc err='$err'"
out="$(node_eval '
const s = JSON.parse((await import("node:fs")).readFileSync(process.env.SELVEDGE_SCHEMA, "utf8"));
const eq = (a, b) => JSON.stringify([...a].sort()) === JSON.stringify([...b].sort());
const checks = [
  s["$schema"] === "https://json-schema.org/draft/2020-12/schema",
  s.additionalProperties === false,
  eq(Object.keys(s.properties), E.CONFIG_KEYS),
  s.properties.schema_version.const === 1,
  s.properties.origins.type === "array" && s.properties.origins.items.type === "string",
  s.properties.allow_remote.type === "boolean" && s.properties.allow_remote_mutation.type === "boolean",
  s.properties.hooks.additionalProperties === false,
  eq(Object.keys(s.properties.hooks.properties), E.HOOK_KEYS),
  Object.values(s.properties.hooks.properties).every((p) => p.type === "string"),
  s.properties.auth.additionalProperties === false && eq(Object.keys(s.properties.auth.properties), E.AUTH_KEYS),
  s.properties.auth.properties.signed_in_check.additionalProperties === false && eq(Object.keys(s.properties.auth.properties.signed_in_check.properties), E.SIGNED_IN_CHECK_KEYS),
  s.properties.auth.properties.env.items.pattern === E.ENV_NAME_PATTERN,
  s.properties.read_only.type === "boolean",
  s.properties.ready.additionalProperties === false && eq(Object.keys(s.properties.ready.properties), E.READY_KEYS) && eq(s.properties.ready.required, ["url"]),
];
console.log(JSON.stringify(checks));')"
[ "$out" = '[true,true,true,true,true,true,true,true,true,true,true,true,true,true]' ] \
  && ok "AC10 the schema (draft 2020-12) property names equal the validator's key sets, top level, hooks, auth and ready (READY_KEYS)" || ko "AC10 schema/validator equality: $out"

echo "-- env check --base reads the committed config (AC3)"
B="$TMP/r-base"; mkrepo "$B"
printf '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":{"seed":"echo main-seed"}}' > "$B/selvedge.json"
git -C "$B" add selvedge.json && git -C "$B" commit -q -m base
git -C "$B" checkout -q -b pr
printf '{"schema_version":1,"origins":["http://localhost:3000","https://evil.example.com"],"allow_remote":true,"hooks":{"seed":"echo pr-seed"}}' > "$B/selvedge.json"
run "$B" env check --base main
{ [ "$rc" -eq 0 ] && grep -qF 'config source: main (git show main:selvedge.json)' <<<"$out" && grep -qF 'echo main-seed' <<<"$out" \
  && ! grep -qF 'evil.example.com' <<<"$out" && ! grep -qF 'pr-seed' <<<"$out"; } \
  && ok "AC3 --base main reports main's content and ignores the working-tree edit" || ko "AC3 --base: rc=$rc out='$out' err='$err'"
mkdir -p "$B/sub"; run "$B/sub" env check --base main
{ [ "$rc" -eq 0 ] && grep -qF 'echo main-seed' <<<"$out"; } && ok "AC3 --base resolves selvedge.json from the repo root when run in a subdirectory" || ko "AC3 --base from sub: rc=$rc err='$err'"
run "$B" env check
{ [ "$rc" -eq 0 ] && grep -qxF 'config source: working tree (no --base)' <<<"$out" && grep -qF 'evil.example.com' <<<"$out"; } \
  && ok "AC3 without --base it reads the working tree and says 'config source: working tree (no --base)'" || ko "AC3 no --base: rc=$rc out='$out'"
run "$B" env check --base no-such-ref
{ [ "$rc" -eq 2 ] && grep -qF 'base_config_unreadable' <<<"$err"; } && ok "AC3 an unknown ref exits 2 base_config_unreadable" || ko "AC3 unknown ref: rc=$rc out='$out' err='$err'"
git -C "$B" checkout -q main && git -C "$B" checkout -q -b nocfg && git -C "$B" rm -qf selvedge.json && git -C "$B" commit -q -m drop
git -C "$B" checkout -q pr
printf '{"schema_version":1,"origins":["http://localhost:3000"]}' > "$B/selvedge.json"
run "$B" env check --base nocfg
{ [ "$rc" -eq 2 ] && grep -qF 'base_config_unreadable' <<<"$err"; } \
  && ok "AC3 a ref with no selvedge.json exits 2 base_config_unreadable (no working-tree fallback)" || ko "AC3 missing at ref: rc=$rc out='$out' err='$err'"
NOCFG_SHA="$(git -C "$B" rev-parse nocfg)"
run "$B" env hook seed --base "$NOCFG_SHA" --base-name nocfg
{ [ "$rc" -eq 2 ] && grep -qF 'base_config_unreadable' <<<"$err" && grep -qF 'cannot read nocfg:selvedge.json (' <<<"$err" && ! grep -qF "$NOCFG_SHA" <<<"$err"; } \
  && ok "AC3 env hook --base <sha> --base-name nocfg at a commit with no selvedge.json: base_config_unreadable names the ref nocfg, never the sha" || ko "hook base-name unreadable: rc=$rc err='$err'"
run "$B" env check --base --output=x
{ [ "$rc" -eq 2 ] && grep -qF 'base_config_unreadable' <<<"$err" && [ ! -e "$B/x:selvedge.json" ]; } \
  && ok "AC3 a ref that looks like an option is refused" || ko "AC3 option-like ref: rc=$rc err='$err'"

echo "-- env hook: approvals (AC4, AC5, AC6)"
H="$TMP/r-hooks"; mkrepo "$H"
H_REAL="$(cd "$H" && pwd -P)"
hooks_json='{"seed":"touch marker-seed","reset":"true"}'
printf '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":%s}' "$hooks_json" > "$H/selvedge.json"
canon='{"reset":"true","seed":"touch marker-seed"}'   # sorted keys, no whitespace
canon_sha="$(sha_of "$canon")"
out="$(node_eval 'console.log(A.hooksSha256({ seed: "touch marker-seed", reset: "true" }));')"
[ "$out" = "$canon_sha" ] && ok "AC5 hooksSha256 is sha256 of the canonical hooks JSON (sorted keys, no whitespace)" || ko "AC5 hooksSha256: $out want $canon_sha"
run "$H" env hook seed
{ [ "$rc" -eq 2 ] && grep -qxF 'BLOCKED env_hooks_unapproved' <<<"$out" && [ ! -e "$H/marker-seed" ]; } \
  && ok "AC4 no approvals file: hook not run, stdout 'BLOCKED env_hooks_unapproved', exit 2" || ko "AC4 no file: rc=$rc out='$out' err='$err' marker=$( [ -e "$H/marker-seed" ] && echo present || echo absent)"
write_approval "/some/other/repo" "$canon_sha"
run "$H" env hook seed
{ [ "$rc" -eq 2 ] && grep -qxF 'BLOCKED env_hooks_unapproved' <<<"$out" && [ ! -e "$H/marker-seed" ]; } \
  && ok "AC4 an approval for another repo only: hook not run, BLOCKED env_hooks_unapproved" || ko "AC4 other repo: rc=$rc out='$out' err='$err'"
write_approval "$H_REAL" "$canon_sha"
run "$H" env hook seed
{ [ "$rc" -eq 0 ] && [ -e "$H/marker-seed" ]; } && ok "AC5 a matching approval for this repo (its realpath) runs the hook at the repo root" || ko "AC5 approved: rc=$rc out='$out' err='$err'"
rm -f "$H/marker-seed"; mkdir -p "$H/deep/er"
run "$H/deep/er" env hook seed
{ [ "$rc" -eq 0 ] && [ -e "$H/marker-seed" ] && [ ! -e "$H/deep/er/marker-seed" ]; } && ok "AC5 the hook runs at the repo root even from a subdirectory" || ko "AC5 cwd: rc=$rc err='$err'"
rm -f "$H/marker-seed"
printf '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":{"seed":"touch marker-seed ","reset":"true"}}' > "$H/selvedge.json"
run "$H" env hook seed
{ [ "$rc" -eq 2 ] && grep -qxF 'BLOCKED env_hooks_unapproved' <<<"$out" && [ ! -e "$H/marker-seed" ]; } \
  && ok "AC5 one changed byte in a hook re-blocks it and the marker is not rewritten" || ko "AC5 one byte: rc=$rc out='$out' err='$err'"
printf '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":%s}' "$hooks_json" > "$H/selvedge.json"
# The documented limit, pinned: --base pins the hook COMMAND TEXT, not the script it runs. main has
# {"seed":"bash seed.sh"} approved; a pr branch edits only seed.sh; `hook seed --base main` runs the
# pr's seed.sh. If this ever changes, update README "Where approvals live" and the approve prompt.
S="$TMP/r-hook-script"; mkrepo "$S"
printf '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":{"seed":"bash seed.sh"}}' > "$S/selvedge.json"
printf 'touch marker-main\n' > "$S/seed.sh"
git -C "$S" add selvedge.json seed.sh && git -C "$S" commit -q -m base && git -C "$S" checkout -q -b pr
printf 'touch marker-pr\n' > "$S/seed.sh"
git -C "$S" commit -qam 'pr edits only the script'
write_approval "$(cd "$S" && pwd -P)" "$(sha_of '{"seed":"bash seed.sh"}')"
run "$S" env hook seed --base main
{ [ "$rc" -eq 0 ] && [ -e "$S/marker-pr" ] && [ ! -e "$S/marker-main" ]; } \
  && ok "documented limit: with --base main an approved 'bash seed.sh' runs the checkout's (pr's) seed.sh" || ko "hook script limit: rc=$rc out='$out' err='$err'"
# The approve hint names the config the check read: --base <ref> under --base, bare without.
write_approval "$(cd "$S" && pwd -P)" "$(sha_of '{"seed":"something else"}')"
rm -f "$S/marker-pr" "$S/marker-main"
run "$S" env hook seed --base main
{ [ "$rc" -eq 2 ] && grep -qxF 'BLOCKED env_hooks_unapproved' <<<"$out" && grep -qF 'run `selvedge env approve --base main` in a terminal' <<<"$err" && [ ! -e "$S/marker-pr" ]; } \
  && ok "env hook seed --base main on unapproved base hooks: BLOCKED, and the hint is \`selvedge env approve --base main\`" || ko "hook --base hint: rc=$rc out='$out' err='$err'"
run "$S" env check --base main
grep -qF '; run `selvedge env approve --base main`)' <<<"$out" && ok "env check --base main: the unapproved line's hint carries --base main" || ko "check --base hint: out='$out'"
run "$S" env hook seed
{ [ "$rc" -eq 2 ] && grep -qF 'run `selvedge env approve` in a terminal' <<<"$err"; } && ok "without --base the hint is the bare \`selvedge env approve\`" || ko "hook bare hint: rc=$rc err='$err'"
run "$S" env check
grep -qF '; run `selvedge env approve`)' <<<"$out" && ok "env check without --base: the unapproved line's hint is the bare \`selvedge env approve\`" || ko "check bare hint: out='$out'"
# `selvedge run` passes the commit it resolved as --base and the ref as --base-name: the config is
# read at the commit, the hint and the config source line name the ref
MAIN_SHA="$(git -C "$S" rev-parse main)"
run "$S" env hook seed --base "$MAIN_SHA" --base-name main
{ [ "$rc" -eq 2 ] && grep -qF 'run `selvedge env approve --base main` in a terminal' <<<"$err" && grep -qF "config source: main at $MAIN_SHA (git show $MAIN_SHA:selvedge.json)" <<<"$err" && ! grep -qF "approve --base $MAIN_SHA" <<<"$err"; } \
  && ok "env hook seed --base <sha> --base-name main: read at the sha, and the hint is \`selvedge env approve --base main\` (the ref, never the sha)" || ko "hook --base-name hint: rc=$rc err='$err'"
run "$S" env hook seed --base-name main
{ [ "$rc" -eq 2 ] && grep -qF -- '--base-name' <<<"$err" && [ ! -e "$S/marker-pr" ]; } && ok "--base-name without --base is a usage error (exit 2), nothing runs" || ko "base-name alone: rc=$rc err='$err'"
run "$H" env hook auth_setup
{ [ "$rc" -eq 0 ] && grep -qF 'no auth_setup hook' <<<"$out"; } && ok "a hook name not in selvedge.json is a no-op (exit 0)" || ko "undefined hook: rc=$rc out='$out'"
run "$H" env hook teardown
[ "$rc" -eq 2 ] && ok "an unknown hook name is a usage error (exit 2)" || ko "unknown hook name: rc=$rc"
printf '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":{"seed":"exit 7"}}' > "$H/selvedge.json"
write_approval "$H_REAL" "$(sha_of '{"seed":"exit 7"}')"
run "$H" env hook seed
[ "$rc" -eq 1 ] && ok "a failing approved hook exits 1" || ko "failing hook: rc=$rc err='$err'"

# AC6: a remote origin blocks hooks even with allow_remote and a matching approval.
remote_hooks='{"seed":"touch marker-seed"}'
printf '{"schema_version":1,"origins":["http://localhost:3000","https://staging.example.com"],"allow_remote":true,"hooks":%s}' "$remote_hooks" > "$H/selvedge.json"
write_approval "$H_REAL" "$(sha_of "$remote_hooks")"
run "$H" env check
grep -qxF 'hook approval: approved' <<<"$out" && ok "AC6 setup: the remote-origin config's hooks are approved" || ko "AC6 setup: out='$out' err='$err'"
run "$H" env hook seed
{ [ "$rc" -eq 2 ] && grep -qxF 'BLOCKED env_hooks_remote_origin' <<<"$out" && [ ! -e "$H/marker-seed" ]; } \
  && ok "AC6 any non-local origin: no hook runs, BLOCKED env_hooks_remote_origin, exit 2" || ko "AC6: rc=$rc out='$out' err='$err'"

# Repo identity: the origin remote URL (userinfo stripped), not the path, once a remote exists.
I="$TMP/r-ident"; mkrepo "$I"
git -C "$I" remote add origin 'https://someone:s3cr3t-token@example.invalid/o/r.git'
printf '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":%s}' "$remote_hooks" > "$I/selvedge.json"
write_approval "$(cd "$I" && pwd -P)" "$(sha_of "$remote_hooks")"
run "$I" env hook seed
{ [ "$rc" -eq 2 ] && [ ! -e "$I/marker-seed" ]; } && ok "identity: with an origin remote, a path-keyed approval does not count" || ko "identity path: rc=$rc out='$out'"
write_approval 'https://example.invalid/o/r.git' "$(sha_of "$remote_hooks")"
run "$I" env hook seed
{ [ "$rc" -eq 0 ] && [ -e "$I/marker-seed" ]; } && ok "identity: the origin remote URL (userinfo stripped) keys the approval" || ko "identity url: rc=$rc out='$out' err='$err'"

# Nothing inside the repo is read as an approval: HOME pointing into the repo is ignored.
J="$TMP/r-inrepo"; mkrepo "$J"
printf '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":%s}' "$remote_hooks" > "$J/selvedge.json"
mkdir -p "$J/.claude/selvedge"
node -e 'const [f,i,s]=process.argv.slice(1); require("fs").writeFileSync(f, JSON.stringify({schema_version:1,approvals:{[i]:{hooks_sha256:s}}}))' \
  "$J/.claude/selvedge/approvals.json" "$(cd "$J" && pwd -P)" "$(sha_of "$remote_hooks")"
out="$(cd "$J" && HOME="$J" bash "$CLI" env hook seed 2>/dev/null </dev/null)"; rc=$?
{ [ "$rc" -eq 2 ] && grep -qxF 'BLOCKED env_hooks_unapproved' <<<"$out" && [ ! -e "$J/marker-seed" ]; } \
  && ok "an approvals file inside the repo is never read as an approval" || ko "in-repo approvals: rc=$rc out='$out'"

echo "-- env approve (AC7)"
P="$TMP/r-approve"; mkrepo "$P"
printf '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":{"seed":"touch marker-seed"}}' > "$P/selvedge.json"
p_sha="$(sha_of '{"seed":"touch marker-seed"}')"
export HOME="$TMP/home-approve"; mkdir -p "$HOME"; APPROVALS="$HOME/.claude/selvedge/approvals.json"
out="$(cd "$P" && printf 'y\n' | bash "$CLI" env approve 2>"$TMP/stderr")"; rc=$?; err="$(cat "$TMP/stderr")"
{ [ "$rc" -eq 2 ] && grep -qF 'approve_requires_tty' <<<"$err" && [ ! -e "$APPROVALS" ]; } \
  && ok "AC7 no TTY (y piped on stdin): exit 2 approve_requires_tty, nothing written" || ko "AC7 no TTY: rc=$rc out='$out' err='$err' file=$( [ -e "$APPROVALS" ] && echo written || echo absent)"
out="$(cd "$P" && printf 'n\n' | python3 -c "$PTY_PY" bash "$CLI" env approve 2>&1)"; rc=$?
{ [ "$rc" -eq 1 ] && [ ! -e "$APPROVALS" ] && grep -qF 'nothing was written' <<<"$out"; } \
  && ok "AC7 on a TTY, answering n writes nothing" || ko "AC7 pty n: rc=$rc out='$out' file=$( [ -e "$APPROVALS" ] && echo written || echo absent)"
out="$(cd "$P" && printf 'y\n' | python3 -c "$PTY_PY" bash "$CLI" env approve 2>&1)"; rc=$?
{ [ "$rc" -eq 0 ] && grep -qF 'seed: "touch marker-seed"' <<<"$out" && grep -qF "$p_sha" <<<"$out" && [ -f "$APPROVALS" ]; } \
  && ok "AC7 on a TTY it prints every hook and the hash, and y writes the approval" || ko "AC7 pty y: rc=$rc out='$out'"
grep -qF 'limit: the approval pins the hook command text, not the files it runs' <<<"$out" \
  && ok "AC7 the approve prompt states the limit: the approval pins the command text, not the files a hook runs" || ko "AC7 approve limit line missing: out='$out'"
out="$(node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); console.log(d.approvals[process.argv[2]] && d.approvals[process.argv[2]].hooks_sha256)' "$APPROVALS" "$(cd "$P" && pwd -P)" 2>&1)"
[ "$out" = "$p_sha" ] && ok "AC7 the recorded approval is this repo's identity -> the canonical hooks sha256" || ko "AC7 recorded: '$out' want $p_sha"
{ [ "$(file_mode "$APPROVALS")" = "600" ] && [ "$(file_mode "$(dirname "$APPROVALS")")" = "700" ]; } \
  && ok "AC7 approvals.json is mode 0600 and its directory 0700" || ko "AC7 modes: file $(file_mode "$APPROVALS") dir $(file_mode "$(dirname "$APPROVALS")")"
leftover="$(find "$(dirname "$APPROVALS")" -name '*.tmp' | wc -l | tr -d ' ')"
[ "$leftover" = "0" ] && ok "AC7 the atomic write leaves no temp file behind" || ko "AC7 temp files left: $leftover"
run "$P" env hook seed
{ [ "$rc" -eq 0 ] && [ -e "$P/marker-seed" ]; } && ok "AC7 a hook approved through the TTY then runs" || ko "AC7 run after approve: rc=$rc out='$out' err='$err'"
chmod 755 "$(dirname "$APPROVALS")"; chmod 644 "$APPROVALS"
printf '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":{"seed":"touch marker-two"}}' > "$P/selvedge.json"
out="$(cd "$P" && printf 'y\n' | python3 -c "$PTY_PY" bash "$CLI" env approve 2>&1)"; rc=$?
{ [ "$rc" -eq 0 ] && [ "$(file_mode "$APPROVALS")" = "600" ] && [ "$(file_mode "$(dirname "$APPROVALS")")" = "700" ]; } \
  && ok "AC7 re-approving rewrites the file 0600 and tightens an existing directory to 0700" || ko "AC7 re-approve modes: rc=$rc file $(file_mode "$APPROVALS") dir $(file_mode "$(dirname "$APPROVALS")")"
printf 'not json' > "$APPROVALS"
printf '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":{"seed":"touch marker-three"}}' > "$P/selvedge.json"
out="$(cd "$P" && printf 'y\n' | python3 -c "$PTY_PY" bash "$CLI" env approve 2>&1)"; rc=$?
{ [ "$rc" -eq 1 ] && [ "$(cat "$APPROVALS")" = "not json" ]; } && ok "AC7 a malformed approvals file is never overwritten" || ko "AC7 malformed: rc=$rc out='$out'"
run "$P" env hook seed
{ [ "$rc" -eq 2 ] && grep -qxF 'BLOCKED env_hooks_unapproved' <<<"$out"; } && ok "a malformed approvals file reads as unapproved (fail closed)" || ko "malformed read: rc=$rc out='$out'"
export HOME="$TMP/home"; APPROVALS="$HOME/.claude/selvedge/approvals.json"

echo "-- env init (AC8)"
N="$TMP/r-init"; mkrepo "$N"
run "$N" env init
{ [ "$rc" -eq 2 ] && grep -qF 'port_required' <<<"$err" && [ ! -e "$N/selvedge.json" ]; } \
  && ok "AC8 no --port, nothing detectable, no TTY: exit 2 port_required, nothing written" || ko "AC8 port_required: rc=$rc out='$out' err='$err'"
for bad in 0 65536 abc; do
  run "$N" env init --port "$bad"
  { [ "$rc" -eq 2 ] && [ ! -e "$N/selvedge.json" ]; } && ok "AC8 --port $bad is refused (exit 2, nothing written)" || ko "AC8 --port $bad: rc=$rc"
done
run "$N" env init --port 4321
want='{"schema_version":1,"origins":["http://localhost:4321"],"allow_remote":false,"allow_remote_mutation":false,"read_only":true}'
got="$(node -e 'console.log(JSON.stringify(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"))))' "$N/selvedge.json" 2>&1)"
{ [ "$rc" -eq 0 ] && [ "$got" = "$want" ]; } && ok "AC8 --port 4321 writes exactly schema_version 1, one local origin, both allow_* false, no hooks, and (no TTY, no flag) read_only: true" || ko "AC8 init: rc=$rc got='$got'"
run "$N" env check; [ "$rc" -eq 0 ] && ok "AC8 the written file passes env check" || ko "AC8 check after init: rc=$rc err='$err'"
cp "$N/selvedge.json" "$TMP/init.orig"
run "$N" env init --port 9999
{ [ "$rc" -ne 0 ] && grep -qF 'refusing to overwrite' <<<"$err" && cmp -s "$N/selvedge.json" "$TMP/init.orig"; } \
  && ok "AC8 init refuses to overwrite an existing selvedge.json" || ko "AC8 overwrite: rc=$rc err='$err'"
for spec in 'vite --port 5173|5173' 'next dev -p 3001|3001' 'PORT=8080 node server.js|8080' 'astro dev --port=4322|4322'; do
  script="${spec%|*}"; port="${spec##*|}"
  D="$TMP/r-detect-$port"; mkrepo "$D"
  node -e 'require("fs").writeFileSync(process.argv[1], JSON.stringify({scripts:{dev:process.argv[2]}}))' "$D/package.json" "$script"
  run "$D" env init
  { [ "$rc" -eq 0 ] && grep -qF "\"http://localhost:$port\"" "$D/selvedge.json"; } \
    && ok "AC8 detects port $port from scripts.dev '$script'" || ko "AC8 detect '$script': rc=$rc err='$err'"
done
D="$TMP/r-detect-start"; mkrepo "$D"
printf '{"scripts":{"dev":"vite","start":"serve -p 7001"}}' > "$D/package.json"
run "$D" env init
{ [ "$rc" -eq 0 ] && grep -qF '"http://localhost:7001"' "$D/selvedge.json"; } && ok "AC8 falls back to scripts.start" || ko "AC8 scripts.start: rc=$rc err='$err'"

echo "-- env init adds .selvedge/ to .gitignore (item 04 AC26)"
# ignore_count <dir> — the number of .gitignore lines that are exactly .selvedge/ (0 when absent).
ignore_count() { if [ -f "$1/.gitignore" ]; then grep -cxF '.selvedge/' "$1/.gitignore"; else echo 0; fi; }
G="$TMP/r-ignore"; mkrepo "$G"
run "$G" env init --port 4100
{ [ "$rc" -eq 0 ] && [ -f "$G/.gitignore" ] && [ "$(cat "$G/.gitignore")" = ".selvedge/" ]; } \
  && ok "AC26 no .gitignore: env init creates it holding the line .selvedge/ (exit 0)" || ko "AC26 create: rc=$rc gitignore='$(cat "$G/.gitignore" 2>/dev/null)'"
run "$G" env init --port 4100
{ [ "$rc" -eq 1 ] && grep -qF 'refusing to overwrite' <<<"$err" && [ "$(ignore_count "$G")" = "1" ]; } \
  && ok "AC26 a re-run never duplicates the line; init's exit code is unchanged (1, selvedge.json exists)" || ko "AC26 re-run: rc=$rc count=$(ignore_count "$G")"
G2="$TMP/r-ignore-existing"; mkrepo "$G2"
printf 'node_modules/\ndist' > "$G2/.gitignore"
printf '{"schema_version":1,"origins":["http://localhost:3000"]}\n' > "$G2/selvedge.json"
run "$G2" env init --port 4100
{ [ "$rc" -eq 1 ] && [ "$(cat "$G2/.gitignore")" = "$(printf 'node_modules/\ndist\n.selvedge/')" ]; } \
  && ok "AC26 selvedge.json already exists: the line is still appended (after the last line, which had no newline); exit 1 as before" \
  || ko "AC26 existing selvedge.json: rc=$rc gitignore='$(cat "$G2/.gitignore")'"
G3="$TMP/r-ignore-noport"; mkrepo "$G3"
run "$G3" env init
{ [ "$rc" -eq 2 ] && grep -qF 'port_required' <<<"$err" && [ ! -e "$G3/selvedge.json" ] && [ "$(ignore_count "$G3")" = "1" ]; } \
  && ok "AC26 init fails port_required: the line is still added; exit 2 port_required as before" || ko "AC26 port_required: rc=$rc count=$(ignore_count "$G3") err='$err'"
G4="$TMP/r-ignore-bare"; mkrepo "$G4"
printf '# build\n/.selvedge\n' > "$G4/.gitignore"
run "$G4" env init --port 4100
{ [ "$rc" -eq 0 ] && [ "$(cat "$G4/.gitignore")" = "$(printf '# build\n/.selvedge')" ]; } \
  && ok "AC26 a .gitignore that already ignores /.selvedge is left unchanged" || ko "AC26 bare form: gitignore='$(cat "$G4/.gitignore")'"

echo "-- read_only and ready (selvedge.json keys)"
# json_of <file> — the file's JSON, compact.
json_of() { node -e 'console.log(JSON.stringify(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"))))' "$1" 2>&1; }
RO="$TMP/r-ro-flag"; mkrepo "$RO"
run "$RO" env init --port 4322 --data-disposable
{ [ "$rc" -eq 0 ] && [ "$(json_of "$RO/selvedge.json")" = '{"schema_version":1,"origins":["http://localhost:4322"],"allow_remote":false,"allow_remote_mutation":false}' ]; } \
  && ok "--data-disposable omits the read_only key (today's file shape)" || ko "--data-disposable: rc=$rc got='$(json_of "$RO/selvedge.json")' err='$err'"
RO2="$TMP/r-ro-flagval"; mkrepo "$RO2"
run "$RO2" env init --port 4322 --data-disposable=yes
{ [ "$rc" -eq 2 ] && [ ! -e "$RO2/selvedge.json" ]; } && ok "--data-disposable takes no value (usage, exit 2, nothing written)" || ko "--data-disposable=yes: rc=$rc"
for spec in 'y|absent' 'yes|absent' 'n|true' '|true' 'sure|true'; do
  ans="${spec%|*}"; want_ro="${spec##*|}"
  D="$TMP/r-ro-tty-${ans:-empty}"; mkrepo "$D"
  pout="$(cd "$D" && printf '%s\n' "$ans" | python3 -c "$PTY_PY" bash "$CLI" env init --port 4323 2>&1)"; prc=$?
  got_ro="$(node -e 'const c=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); console.log("read_only" in c ? String(c.read_only) : "absent")' "$D/selvedge.json" 2>&1)"
  { [ "$prc" -eq 0 ] && grep -qF "Is this app's data disposable (safe for checks to change)? [y/N]" <<<"$pout" && [ "$got_ro" = "$want_ro" ]; } \
    && ok "TTY prompt answered '${ans}': read_only $want_ro (only y/yes counts as disposable)" || ko "TTY '${ans}': rc=$prc read_only=$got_ro out='$pout'"
done

# A health server: answers 200 on the paths in $1 (comma-separated), 404 elsewhere; its port in $HS_PORT.
start_health() {
  rm -f "$TMP/hs.port"
  node -e '
const ok = process.argv[1].split(",");
const s = require("http").createServer((q, r) => { r.writeHead(ok.includes(q.url) ? 200 : 404); r.end(ok.includes(q.url) ? "up" : "no"); });
s.listen(0, "127.0.0.1", () => require("fs").writeFileSync(process.argv[2], String(s.address().port)));' "$1" "$TMP/hs.port" &
  HS_PID=$!
  for _ in $(seq 1 100); do [ -s "$TMP/hs.port" ] && break; sleep 0.05; done
  HS_PORT="$(cat "$TMP/hs.port" 2>/dev/null)"
}
start_health "/health/ready,/api/health"
RD="$TMP/r-ready-notty"; mkrepo "$RD"
run "$RD" env init --port "$HS_PORT" --data-disposable
{ [ "$rc" -eq 0 ] && grep -qxF "note: http://localhost:$HS_PORT/health/ready answered 200; add it as \"ready\" in selvedge.json to check it before each run" <<<"$out" \
  && ! grep -qF '"ready"' "$RD/selvedge.json"; } \
  && ok "init without a TTY writes no ready and prints the found URL (the first 2xx of the health paths, in order) as a note" || ko "init ready no TTY: rc=$rc out='$out' file='$(json_of "$RD/selvedge.json")'"
RY="$TMP/r-ready-tty-yes"; mkrepo "$RY"
pout="$(cd "$RY" && { printf 'y\n'; sleep 1.5; printf '\n'; } | python3 -c "$PTY_PY" bash "$CLI" env init --port "$HS_PORT" 2>&1)"; prc=$?
{ [ "$prc" -eq 0 ] && grep -qF "Use http://localhost:$HS_PORT/health/ready as the ready check? [Y/n]" <<<"$pout" \
  && [ "$(json_of "$RY/selvedge.json")" = "{\"schema_version\":1,\"origins\":[\"http://localhost:$HS_PORT\"],\"allow_remote\":false,\"allow_remote_mutation\":false,\"ready\":{\"url\":\"http://localhost:$HS_PORT/health/ready\",\"status\":200,\"timeout_s\":60}}" ]; } \
  && ok "init on a TTY offers the found health URL; Enter (Y) writes ready {url, status, timeout_s: 60}" || ko "init ready TTY yes: rc=$prc out='$pout' file='$(json_of "$RY/selvedge.json")'"
RN="$TMP/r-ready-tty-no"; mkrepo "$RN"
pout="$(cd "$RN" && { printf 'n\n'; sleep 1.5; printf 'n\n'; } | python3 -c "$PTY_PY" bash "$CLI" env init --port "$HS_PORT" 2>&1)"; prc=$?
{ [ "$prc" -eq 0 ] && grep -qF 'as the ready check? [Y/n]' <<<"$pout" && [ "$(json_of "$RN/selvedge.json")" = "{\"schema_version\":1,\"origins\":[\"http://localhost:$HS_PORT\"],\"allow_remote\":false,\"allow_remote_mutation\":false,\"read_only\":true}" ]; } \
  && ok "init on a TTY: skipping the offer writes no ready" || ko "init ready TTY no: rc=$prc out='$pout' file='$(json_of "$RN/selvedge.json")'"
kill "$HS_PID" 2>/dev/null; wait "$HS_PID" 2>/dev/null
start_health "/nothing-here"
RZ="$TMP/r-ready-none"; mkrepo "$RZ"
run "$RZ" env init --port "$HS_PORT"
{ [ "$rc" -eq 0 ] && ! grep -qF 'note:' <<<"$out" && ! grep -qF '"ready"' "$RZ/selvedge.json"; } \
  && ok "init: no health path answering 2xx writes nothing about ready (no note)" || ko "init ready none: rc=$rc out='$out'"
kill "$HS_PID" 2>/dev/null; wait "$HS_PID" 2>/dev/null

out="$(node_eval '
const base = { schema_version: 1, origins: ["http://localhost:3001"] };
const v = (extra) => { try { return E.validateConfig({ ...base, ...extra }); } catch (e) { return e.reason + ": " + e.message; } };
const r = {
  absent: v({}),
  defaults: v({ ready: { url: "http://localhost:3001/health/ready" } }),
  custom: v({ ready: { url: "http://localhost:3001/up", status: 204, timeout_s: 2.5 } }),
  s600: v({ ready: { url: "http://localhost:3001/up", status: 600 } }),
  s99: v({ ready: { url: "http://localhost:3001/up", status: 99 } }),
  sfrac: v({ ready: { url: "http://localhost:3001/up", status: 200.5 } }),
  t0: v({ ready: { url: "http://localhost:3001/up", timeout_s: 0 } }),
  tstr: v({ ready: { url: "http://localhost:3001/up", timeout_s: "5" } }),
  off: v({ ready: { url: "http://localhost:3002/up" } }),
  ftp: v({ ready: { url: "ftp://localhost:3001/up" } }),
  unknown: v({ ready: { url: "http://localhost:3001/up", every: 5 } }),
  nourl: v({ ready: { status: 200 } }),
  notobj: v({ ready: "http://localhost:3001/up" }),
  ro: v({ read_only: true }).read_only,
};
const isV = (x) => typeof x === "string" && x.startsWith("config_schema_violation");
console.log(JSON.stringify([
  r.absent.ready === null && r.absent.read_only === false,
  JSON.stringify(r.defaults.ready) === JSON.stringify({ url: "http://localhost:3001/health/ready", status: 200, timeout_s: 60 }) && Object.isFrozen(r.defaults.ready),
  JSON.stringify(r.custom.ready) === JSON.stringify({ url: "http://localhost:3001/up", status: 204, timeout_s: 2.5 }),
  isV(r.s600), isV(r.s99), isV(r.sfrac), isV(r.t0), isV(r.tstr),
  isV(r.off) && r.off.includes("http://localhost:3002/up"), isV(r.ftp) && r.ftp.includes("ftp://localhost:3001/up"),
  isV(r.unknown), isV(r.nourl), isV(r.notobj), r.ro === true,
]));')"
[ "$out" = '[true,true,true,true,true,true,true,true,true,true,true,true,true,true]' ] \
  && ok "validateConfig: read_only/ready absent normalize to false/null; ready defaults status 200, timeout_s 60; status 600/99/200.5, timeout_s 0/\"5\", an off-origin or non-http(s) url (named), an unknown key, no url or a non-object are config_schema_violation" \
  || ko "ready validation: $out"

ROH="$TMP/r-ro-hooks"; mkrepo "$ROH"
printf '{"schema_version":1,"origins":["http://localhost:3000"],"read_only":true,"hooks":{"seed":"touch m-seed","reset":"touch m-reset","auth_setup":"touch m-auth"}}' > "$ROH/selvedge.json"
write_approval "$(cd "$ROH" && pwd -P)" "$(sha_of '{"auth_setup":"touch m-auth","reset":"touch m-reset","seed":"touch m-seed"}')"
for h in seed reset; do
  run "$ROH" env hook "$h"
  { [ "$rc" -eq 2 ] && grep -qxF 'BLOCKED env_hooks_read_only' <<<"$out" && [ ! -e "$ROH/m-$h" ]; } \
    && ok "hook $h under read_only is BLOCKED env_hooks_read_only (exit 2), even approved; the hook does not run" || ko "read_only hook $h: rc=$rc out='$out' err='$err'"
done
run "$ROH" env hook auth_setup
{ [ "$rc" -eq 0 ] && [ -e "$ROH/m-auth" ]; } && ok "auth_setup under read_only is unaffected (approved: it runs)" || ko "read_only auth_setup: rc=$rc out='$out' err='$err'"

# AC12: both keys are read from <base>:selvedge.json, never the working tree.
RB="$TMP/r-ro-base"; mkrepo "$RB"
hooks_ro='{"seed":"touch m-seed"}'
printf '{"schema_version":1,"origins":["http://localhost:3000"],"read_only":true,"ready":{"url":"http://localhost:3000/base-ready"},"hooks":%s}' "$hooks_ro" > "$RB/selvedge.json"
git -C "$RB" add selvedge.json && git -C "$RB" commit -q -m base
git -C "$RB" checkout -q -b pr
printf '{"schema_version":1,"origins":["http://localhost:3000"],"read_only":false,"ready":{"url":"http://localhost:3000/pr-ready"},"hooks":%s}' "$hooks_ro" > "$RB/selvedge.json"
write_approval "$(cd "$RB" && pwd -P)" "$(sha_of "$hooks_ro")"
run "$RB" env hook seed --base main
{ [ "$rc" -eq 2 ] && grep -qxF 'BLOCKED env_hooks_read_only' <<<"$out" && [ ! -e "$RB/m-seed" ]; } \
  && ok "AC12 base says read_only, working tree does not: env hook seed --base main is BLOCKED env_hooks_read_only" || ko "AC12 --base read_only: rc=$rc out='$out' err='$err'"
run "$RB" env hook seed
{ [ "$rc" -eq 0 ] && [ -e "$RB/m-seed" ]; } && ok "AC12 control: without --base the working tree's read_only false lets the approved seed run" || ko "AC12 control: rc=$rc err='$err'"
export RB
out="$(node_eval 'const b = E.loadConfig({ cwd: process.env.RB, base: "main" }).config; const w = E.loadConfig({ cwd: process.env.RB }).config; console.log(b.ready.url + " " + b.read_only + " " + w.ready.url + " " + w.read_only);')"
[ "$out" = "http://localhost:3000/base-ready true http://localhost:3000/pr-ready false" ] \
  && ok "AC12 loadConfig({ base }) returns the base's ready and read_only, never the working tree's" || ko "AC12 loadConfig base: $out"

echo "-- env check output (AC9)"
C="$TMP/r-check"; mkrepo "$C"
printf '{"schema_version":1,"origins":["http://localhost:3000"]}' > "$C/selvedge.json"
run "$C" env check
{ [ "$rc" -eq 0 ] && grep -qF 'the guard covers the browser only' <<<"$out" && grep -qF "the verifier's shell is not behind the proxy" <<<"$out"; } \
  && ok "AC9 a passing check states the guard covers the browser only and the shell is not behind the proxy" || ko "AC9 scope: rc=$rc out='$out'"
grep -qxF 'hook approval: no hooks' <<<"$out" && ok "AC9 approval state 'no hooks'" || ko "AC9 no hooks: out='$out'"
printf '{"schema_version":1,"origins":["http://localhost:3000"],"hooks":{"seed":"true"}}' > "$C/selvedge.json"
run "$C" env check
{ [ "$rc" -eq 0 ] && grep -qE '^hook approval: unapproved' <<<"$out"; } && ok "AC9 approval state 'unapproved'" || ko "AC9 unapproved: out='$out'"
write_approval "$(cd "$C" && pwd -P)" "$(sha_of '{"seed":"true"}')"
run "$C" env check
grep -qxF 'hook approval: approved' <<<"$out" && ok "AC9 approval state 'approved'" || ko "AC9 approved: out='$out'"

echo "test-env: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
