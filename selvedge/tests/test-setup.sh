#!/usr/bin/env bash
# test-setup.sh — pins `selvedge setup scan|snapshot|answer|propose|apply` (selvedge/lib/setup.mjs,
# selvedge/lib/setup-scan.mjs), the config source `setup snapshot` hands runSnapshot
# (selvedge/lib/snapshot.mjs) and the fixture app's switchable health route. Every arm turns red
# under its row of the brief's pin-mutation table.
#
# No model runs: a stub scout ($TMP/stub-scout.sh, written below) runs the scout's command sequence
# — scan, snapshot, write report.json, propose — with a fixed report.
#
# Three parts:
#   1. no-browser arms (always run) against the fixture app (tests/fixtures/app-server.mjs) and the
#      zero-connection recorder U (servers.mjs): first run, apply, the checkup, the questions, the
#      refusals, a remote origin, past runs, and what is never written. `setup snapshot` runs here
#      with a STUB Playwright whose chromium.launch only records the call (then throws). Also: every
#      answer is remembered by the next setup, each form an env value can be quoted in is redacted,
#      an existing ready.url on another origin is never "answered" by the guard, and the scout can
#      open an origin the scan probed.
#   2. one arm through the scan's own module with an injected lookup and dial (programmatic only),
#      so a "remote" origin's requests land on the recorder: none before it is confirmed.
#   3. a real-Chromium arm (Playwright from tests/lib/playwright-cache.sh): under `setup snapshot` a
#      click's POST never reaches the app. Under CI an install failure is a hard FAIL; outside CI
#      it is a SKIP and parts 1 and 2 decide.
#
# Hermetic: a fresh temp HOME and TMPDIR (so every session folder lands under this test's temp dir),
# temp git repos, no network beyond the helper's pinned install. The remote origin used through the
# CLI is a private address the guard proxy refuses before it dials. Needs node (>= 18) and git; a
# missing one is a FAIL, never a skip.
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$TESTS_DIR/.." && pwd)"
export CLI="$PLUGIN_DIR/bin/selvedge"
export SELVEDGE_LIB="$PLUGIN_DIR/lib"
APP="$TESTS_DIR/fixtures/app-server.mjs"

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "  ok   $1"; }
ko() { fail=$((fail + 1)); echo "  FAIL $1"; }
finish() { echo "test-setup: $pass passed, $fail failed"; [ "$fail" -eq 0 ]; exit $?; }

for tool in node git; do
  command -v "$tool" >/dev/null 2>&1 || { echo "  FAIL $tool is not on PATH (test-setup.sh needs it)"; echo "test-setup: 0 passed, 1 failed"; exit 1; }
done

# shellcheck source=lib/playwright-cache.sh
. "$TESTS_DIR/lib/playwright-cache.sh"   # exports PLAYWRIGHT_BROWSERS_PATH while HOME is still real

TMP="$(mktemp -d "${TMPDIR:-/tmp}/selvedge-setup-test.XXXXXX")" || exit 1
TMP="$(cd "$TMP" && pwd -P)"
SRV_PID=""
cleanup() {
  if [ -n "$SRV_PID" ]; then
    kill "$SRV_PID" 2>/dev/null
    wait "$SRV_PID" 2>/dev/null
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT
REAL_HOME="$HOME"
export HOME="$TMP/home"
export TMPDIR="$TMP/tmp"   # os.tmpdir(): where `setup scan` starts its session folders
export GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$TMPDIR" "$TMP/o" "$TMP/logs" "$TMP/fx"
unset PLAYWRIGHT_DISABLE_FORCED_CHROMIUM_PROXIED_LOOPBACK SELVEDGE_RUN_DIR SELVEDGE_SNAPSHOT_BUDGET \
  SELVEDGE_PLAYWRIGHT_MODULE SELVEDGE_BASE NODE_PATH

# The fixture app + the recorder U, in one background process.
node "$APP" serve "$TMP/servers.json" "$TMP/logs" >"$TMP/servers.log" 2>&1 &
SRV_PID=$!
i=0
while [ ! -s "$TMP/servers.json" ] && [ "$i" -lt 100 ]; do i=$((i + 1)); sleep 0.1; done
info() { node -e 'const d = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); console.log(process.argv[2].split(".").reduce((o, k) => o[k], d))' "$TMP/servers.json" "$1"; }
A="$(info app.port 2>/dev/null)"; U="$(info U.port 2>/dev/null)"; ULOG="$(info U.logFile 2>/dev/null)"
[ -n "$A" ] && [ -n "$U" ] && [ -f "$ULOG" ] && ok "setup: fixture app on localhost:$A, recorder U on localhost:$U" \
  || { ko "setup: app-server.mjs did not start: $(cat "$TMP/servers.log")"; finish; }
export A U ULOG
export AURL="http://localhost:$A" UURL="http://localhost:$U"
# A remote origin for the CLI arms: a private address, which the guard proxy refuses before it dials.
export REMOTE="http://10.255.255.1:8080"
# The fixture secret: in the env files, never in any output or written file.
export SECRET="S3cr3t-fixture-VALUE-91a7"

# get <path> — "<status> <body>" from the fixture app (127.0.0.1: the app binds only that).
get() { node -e 'fetch(process.argv[1]).then(async (r) => console.log(r.status + " " + (await r.text()).trim())).catch((e) => console.log("error " + e.message))' "http://127.0.0.1:$A$1"; }

# A stub Playwright: chromium.launch records the call in $STUB_LOG, then throws (nothing runs).
STUB="$TMP/stub-pw"
mkdir -p "$STUB"
printf '{"name":"playwright","version":"0.0.0-stub"}\n' > "$STUB/package.json"
cat > "$STUB/index.mjs" <<'EOF'
import { appendFileSync } from 'node:fs';
export const chromium = {
  launch: async () => {
    appendFileSync(process.env.STUB_LOG, 'launch\n');
    throw new Error('stub chromium: launch recorded, nothing runs');
  },
};
EOF
export STUB_LOG="$TMP/stub-launches.log"
: > "$STUB_LOG"
launches() { grep -c launch "$STUB_LOG" 2>/dev/null || true; }

# The stub scout: the scout's command sequence, no model. Run in the repo; $1 is the folder its
# outputs go to, the rest are `setup scan` arguments.
#   STUB_SNAPSHOT_URL   when set, `setup snapshot <url> --session <session>` runs after the scan
#   STUB_REPORT         when set, that file becomes <session>/report.json before `propose`
cat > "$TMP/stub-scout.sh" <<'EOF'
#!/usr/bin/env bash
set -uo pipefail
o="$1"; shift
mkdir -p "$o"
bash "$CLI" setup scan "$@" >"$o/scan.out" 2>"$o/scan.err"; echo $? >"$o/scan.rc"
session="$(node -e 'try { process.stdout.write(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).session); } catch {}' "$o/scan.out")"
printf '%s' "$session" >"$o/session"
[ -n "$session" ] || exit 1
if [ -n "${STUB_SNAPSHOT_URL:-}" ]; then
  bash "$CLI" setup snapshot "$STUB_SNAPSHOT_URL" --session "$session" >"$o/snapshot.out" 2>"$o/snapshot.err"; echo $? >"$o/snapshot.rc"
fi
if [ -n "${STUB_REPORT:-}" ]; then cp "$STUB_REPORT" "$session/report.json"; fi
bash "$CLI" setup propose "$session" >"$o/propose.out" 2>"$o/propose.err"; echo $? >"$o/propose.rc"
EOF

# scout <name> [<env args>…] -- [<scan args>…]  runs the stub scout in $REPO; its outputs are in
# $TMP/o/<name>/, which becomes $O (what check reads), and $S is the session folder.
scout() {
  local name="$1"; shift
  local envs=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
  [ "$#" -gt 0 ] && shift
  export O="$TMP/o/$name"
  (cd "$REPO" && env ${envs[@]+"${envs[@]}"} bash "$TMP/stub-scout.sh" "$O" "$@")
  S="$(cat "$O/session" 2>/dev/null)"; export S
}

# sv <name> <setup args…>  runs `selvedge setup …` in $REPO; stdout, stderr and the exit code go to
# $O/<name>.out, .err and .rc.
sv() {
  local name="$1"; shift
  (cd "$REPO" && bash "$CLI" setup "$@" >"$O/$name.out" 2>"$O/$name.err"); echo $? >"$O/$name.rc"
}

# check <label> <js expression> — evaluated with:
#   o(name)   the text of $O/<name> ("" when absent)        rc(name)  the exit code in $O/<name>.rc
#   J(file)   a JSON file parsed (null when absent/bad)     has(file) whether a file exists
#   T(file)   a file's text ("" when absent)
#   F() P()   the session's findings.json / proposal.json   ids()     the open question ids of P()
#   cfg() prof()  $REPO/selvedge.json / $REPO/.selvedge/profile.json
#   note()        $REPO/.selvedge/setup-answers.json (setup's own note of the declined questions)
#   E         the environment
check() {
  local label="$1" expr="$2" got
  got="$(node -e '
const fs = require("fs");
const E = process.env;
const txt = (f) => { try { return fs.readFileSync(f, "utf8"); } catch { return ""; } };
const has = (f) => fs.existsSync(f);
const T = txt;
const J = (f) => { try { return JSON.parse(fs.readFileSync(f, "utf8")); } catch { return null; } };
const o = (name) => txt(E.O + "/" + name);
const rc = (name) => Number(txt(E.O + "/" + name + ".rc").trim() || "NaN");
const F = () => J(E.S + "/findings.json");
const P = () => J(E.S + "/proposal.json");
const ids = () => P().questions.map((q) => q.id).join();
const cfg = () => J(E.REPO + "/selvedge.json");
const prof = () => J(E.REPO + "/.selvedge/profile.json");
const note = () => J(E.REPO + "/.selvedge/setup-answers.json");
let v;
try { v = eval(process.argv[1]); } catch (e) { v = "error: " + e.message; }
if (v === true) process.stdout.write("true");
else process.stdout.write("false (" + String(v).slice(0, 300) + ") scan.err=" + JSON.stringify(o("scan.err").slice(-300)) + " propose.err=" + JSON.stringify(o("propose.err").slice(-300)));
' "$expr" 2>&1)"
  if [ "$got" = "true" ]; then ok "$label"; else ko "$label — $got"; fi
}

# fp <dir> — a fingerprint of every path under <dir> (never .git): names, and each file's bytes.
fp() {
  (cd "$1" 2>/dev/null && find . -path ./.git -prune -o -print | env LC_ALL=C sort | while IFS= read -r f; do
    if [ -f "$f" ]; then printf '%s %s\n' "$f" "$(cksum < "$f")"; else printf '%s -\n' "$f"; fi
  done)
}

# newrepo <name> [<port>] — a temp git repo; with a port, a package.json whose dev script names it.
newrepo() {
  REPO="$TMP/$1"; export REPO
  mkdir -p "$REPO" && git -C "$REPO" init -q
  if [ -n "${2:-}" ]; then printf '{"name":"fixture","scripts":{"dev":"vite --port %s"}}\n' "$2" > "$REPO/package.json"; fi
}

STUBENV="SELVEDGE_PLAYWRIGHT_MODULE=$STUB/index.mjs"

echo "-- the CLI lists setup and reaches lib/setup.mjs"
grep -qE '^ +setup ' < <(bash "$CLI" help 2>/dev/null) && ok "selvedge help lists the setup command" || ko "selvedge help does not list setup"
out="$(bash "$CLI" setup help 2>&1)"; rc=$?
{ [ "$rc" -eq 0 ] && grep -qF 'Usage: selvedge setup <command>' <<<"$out" && grep -qF 'needs_owner' <<<"$out"; } \
  && ok "selvedge setup help: exit 0, the setup usage" || ko "selvedge setup help: rc=$rc out='${out:0:200}'"
bash "$CLI" setup >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && ok "selvedge setup with no command: exit 2" || ko "selvedge setup with no command: rc=$rc"
out="$(bash "$CLI" setup nope 2>&1)"; rc=$?
{ [ "$rc" -eq 2 ] && grep -qF 'unknown setup command: nope' <<<"$out"; } && ok "an unknown setup command: exit 2, named" || ko "unknown setup command: rc=$rc out='$out'"

echo "-- the fixture app's health route answers only after /control/health-path sets it"
h1="$(get /health)"
c1="$(get '/control/health-path?path=/api/health')"; h2="$(get /api/health)"; h3="$(get /health)"
c2="$(get /control/health-path)"; h4="$(get /api/health)"
{ [ "${h1%% *}" = "404" ] && [ "$c1" = "200 ok" ] && [ "$h2" = "200 ok" ] && [ "${h3%% *}" = "404" ] && [ "$c2" = "200 ok" ] && [ "${h4%% *}" = "404" ]; } \
  && ok "no health route by default; /control/health-path?path=/api/health switches it on there only; with no path it is off again" \
  || ko "health route: before='$h1' set='$c1' at='$h2' elsewhere='$h3' reset='$c2' after='$h4'"
get '/control/health-path?path=/health' >/dev/null

# ---- repo A: the sample app, first run -----------------------------------------------------------
echo "-- first run on the sample app (health path on, a non-local DB_HOST, sign-in in the report)"
newrepo repo-a "$A"
REPO_A="$REPO"
cat > "$REPO/.env" <<EOF
# fixture env file
DB_HOST=zqa-rds.example.internal
DATABASE_URL=postgres://app:$SECRET@zqa-rds.example.internal:5432/app
export API_TOKEN="$SECRET"
APP_URL=$AURL
EOF
mkdir -p "$REPO/web/deep" "$REPO/node_modules/pkg" "$REPO/config"
printf 'REDIS_URL=redis://127.0.0.1:6379\nSESSION_KEY=%s\n' "$SECRET" > "$REPO/web/.env.local"
printf 'EVIL_HOST=never.read.example\n' > "$REPO/node_modules/pkg/.env"
printf 'TOO_DEEP_HOST=two.levels.example\n' > "$REPO/web/deep/.env"
printf '{"database":{"host":"zqa-rds.example.internal","password":"%s"},"featureFlag":true}\n' "$SECRET" > "$REPO/config/app.json"
# past runs: needs_auth twice (R1, R2); a plan that passed (R3) then stopped at a step (R4); a
# side effect left unplanned with a status code named, twice (R5, R6); a folder that is missing (R7)
# and one that is unreadable (R8); a run id that is not a run folder's form; a line that is not JSON.
R1=20260101T000001Z-aaaaa1; R2=20260101T000002Z-aaaaa2; R3=20260101T000003Z-aaaaa3; R4=20260101T000004Z-aaaaa4
R5=20260101T000005Z-aaaaa5; R6=20260101T000006Z-aaaaa6; R7=20260101T000007Z-aaaaa7; R8=20260101T000008Z-aaaaa8
export R1 R2 R3 R4 R5 R6 R7 R8
RUNS="$REPO/.selvedge/runs"
for r in "$R1" "$R2" "$R3" "$R4" "$R5" "$R6" "$R8"; do mkdir -p "$RUNS/$r"; printf '{"not_planned":[]}\n' > "$RUNS/$r/plan.json"; done
for r in "$R1" "$R2"; do printf '{"criteria":{"c1":{"verdict":"BLOCKED","reason":"needs_auth"}}}\n' > "$RUNS/$r/verdict.json"; done
printf '{"criteria":{"c1":{"verdict":"PASS","reason":null}}}\n' > "$RUNS/$R3/verdict.json"
printf '{"criteria":{"c1":{"verdict":"BLOCKED","reason":"step_failed"}}}\n' > "$RUNS/$R4/verdict.json"
printf '{"not_planned":[{"id":"c1","reason":"side_effect_not_observable","detail":"the save answered 204 and no page shows it"}]}\n' > "$RUNS/$R5/plan.json"
printf '{"not_planned":[{"id":"c1","reason":"side_effect_not_observable","detail":"POST /api/items answers 201; nothing on the page changes"}]}\n' > "$RUNS/$R6/plan.json"
printf '{broken\n' > "$RUNS/$R8/verdict.json"
{
  printf '{"event":"freeze","run_id":"%s"}\n' "$R1"
  printf '{"event":"run","run_id":"%s","verdict":"BLOCKED","plan_sha256":"p1"}\n' "$R1"
  printf '{"event":"run","run_id":"%s","verdict":"BLOCKED","plan_sha256":"p2"}\n' "$R2"
  printf '{"event":"run","run_id":"%s","verdict":"PASS","plan_sha256":"planplanplanplan"}\n' "$R3"
  printf '{"event":"run","run_id":"%s","verdict":"BLOCKED","plan_sha256":"planplanplanplan","replay_of":"%s"}\n' "$R4" "$R3"
  printf '{"event":"freeze","run_id":"%s"}\n{"event":"freeze","run_id":"%s"}\n' "$R5" "$R6"
  printf '{"event":"run","run_id":"%s","verdict":"PASS","plan_sha256":"p7"}\n' "$R7"
  printf '{"event":"run","run_id":"%s","verdict":"PASS","plan_sha256":"p8"}\n' "$R8"
  printf '{"event":"run","run_id":"../../outside","verdict":"PASS","plan_sha256":"px"}\nnot json\n'
} > "$REPO/.selvedge/runs.jsonl"
# a hints file from an older setup: apply rebuilds it whole
printf '{"stale":true,"pages":[{"path":"/old","shows":"other","evidence":"old"}]}\n' > "$REPO/.selvedge/profile.json"

# the stub scout's fixed report; one evidence string deliberately holds the fixture secret
REPORT="$TMP/fx/report.json"
cat > "$REPORT" <<EOF
{
  "pages": [
    {"path": "/cart", "shows": "form", "evidence": "snapshot of /cart: heading Shop and an Open cart button"},
    {"path": "/controls?tab=1", "shows": "count", "evidence": "data-testid count reads 0; the page printed $SECRET"},
    {"path": "/echo", "shows": "nonsense", "evidence": "a User field"}
  ],
  "sign_in": {"page": "/login", "marker": {"url": "$AURL/account", "locator": {"testid": "signed-in-as"}}, "evidence": "/login posts to /account, which shows Signed in as"},
  "api_calls": [{"method": "post", "path": "/api/login?next=1", "after": "click Submit on /sign-in-api"}],
  "hooks_proposed": {"seed": "npm run seed", "bogus": "rm -rf /"}
}
EOF
export REPORT

before="$(fp "$REPO")"
: > "$STUB_LOG"
scout first "$STUBENV" STUB_SNAPSHOT_URL="$AURL/cart" STUB_REPORT="$REPORT" --
after="$(fp "$REPO")"
check "scan, propose: exit 0; the session folder is outside the repo and holds findings.json and proposal.json" \
  'rc("scan") === 0 && rc("propose") === 0 && !E.S.startsWith(E.REPO) && E.S.startsWith(E.TMPDIR) && F() !== null && P() !== null'
[ "$before" = "$after" ] && ok "scan, snapshot and propose leave the repo byte-identical (no selvedge.json, no .gitignore, no new path)" \
  || ko "the repo changed before any yes: $(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | head -5)"
{ [ ! -e "$REPO/selvedge.json" ] && [ ! -e "$REPO/.gitignore" ]; } && ok "no selvedge.json and no .gitignore exist before apply" || ko "selvedge.json or .gitignore was written before apply"
check "the findings name the port and origin from package.json, each with evidence" \
  'const f = F(); f.port.value === Number(E.A) && f.origin.value === E.AURL && f.origin.local === true && f.port.evidence.includes("package.json scripts.dev") && f.config.state === "absent" && f.config.sha256 === null'
check "the findings say the app answers and name the health path that answered as the ready URL" \
  'const f = F(); f.app.answers === true && f.ready.url === E.AURL + "/health" && f.ready.status === 200 && f.ready.evidence.includes("/health answered 200") && f.not_checked.length === 0'
check "env and config files: key names only, from the root and one directory below, never node_modules or two levels down" \
  'const f = F().env; f.files.map((x) => x.file).join() === ".env,config/app.json,web/.env.local" && f.files[0].keys.join() === "DB_HOST,DATABASE_URL,API_TOKEN,APP_URL" && f.files[1].keys.join() === "database.host,database.password,featureFlag" && !JSON.stringify(f).includes("EVIL") && !JSON.stringify(f).includes("TOO_DEEP")'
check "a host is emitted only for a host-named key, and for a URL value only its hostname" \
  'const h = F().env.hosts.map((x) => x.key + "=" + x.host).join(); h === "DB_HOST=zqa-rds.example.internal,DATABASE_URL=zqa-rds.example.internal,APP_URL=localhost,database.host=zqa-rds.example.internal,REDIS_URL=127.0.0.1"'
check "a non-local host under a data-store key is listed as a remote data host (a local one is not)" \
  'F().env.remote_data_hosts.map((x) => x.key).join() === "DB_HOST,DATABASE_URL,database.host"'
check "the proposal holds origins, ready and read_only: the port from package.json, the health path that answered, read_only true" \
  'const c = P().config; P().mode === "new" && c.schema_version === 1 && c.origins.join() === E.AURL && c.allow_remote === false && c.allow_remote_mutation === false && c.read_only === true && c.ready.url === E.AURL + "/health" && c.ready.status === 200'
check "read_only: true states the non-local DB_HOST as its reason, in the proposal and in the summary" \
  'const e = P().edits.find((x) => x.key === "read_only"); e.to === true && e.reason.includes("DB_HOST names zqa-rds.example.internal") && o("propose.out").includes("read_only: true — DB_HOST names zqa-rds.example.internal")'
check "the report's pages, sign-in page and marker, and API calls (method and path only) are in the proposal, each with evidence" \
  'const p = P(); const w = (s) => p.found.filter((x) => x.what === s); w("page").length === 3 && w("page")[0].value === "/cart (form)" && w("page")[0].evidence.includes("Open cart") && w("sign-in page")[0].value === "/login" && w("signed-in marker")[0].evidence.includes("Signed in as") && w("API call")[0].value === "POST /api/login" && w("API call")[0].evidence.includes("click Submit") && w("origin")[0].evidence.includes("package.json") && w("ready URL")[0].evidence.includes("answered 200")'
check "the signed-in marker becomes auth.signed_in_check; a page's unknown \"shows\" is other; a path loses its query" \
  'const p = P(); p.config.auth.signed_in_check.url === E.AURL + "/account" && p.config.auth.signed_in_check.locator.testid === "signed-in-as" && p.profile.pages.map((x) => x.path + ":" + x.shows).join() === "/cart:form,/controls:count,/echo:other" && JSON.stringify(p.profile.api_calls) === JSON.stringify([{ method: "POST", path: "/api/login", after: "click Submit on /sign-in-api" }])'
check "the first run's only open question is write, and stdout ends with setup: needs_owner (1 questions)" \
  'ids() === "write" && o("propose.out").trimEnd().split("\n").pop() === "setup: needs_owner (1 questions)"'
check "proposed hooks are text only, under Proposed hooks, with the line that approving stays with selvedge env approve" \
  'const t = o("propose.out"); JSON.stringify(P().hooks_proposed) === JSON.stringify({ seed: "npm run seed" }) && /Proposed hooks \(text only[^\n]*approving stays with `selvedge env approve`\)\n  seed: "npm run seed"/.test(t) && !("hooks" in P().config) && !t.includes("rm -rf")'
check "a report string holding the fixture secret is written as [redacted]" \
  'const e = P().profile.pages[1].evidence; e === "data-testid count reads 0; the page printed [redacted]" && o("propose.out").includes("the page printed [redacted]")'
check "setup snapshot went through runSnapshot with the session as its run folder: one snapshots.jsonl line, the launch reached" \
  'const l = T(E.S + "/snapshots.jsonl").trim().split("\n"); l.length === 1 && JSON.parse(l[0]).origin === E.AURL && rc("snapshot") === 1'
[ "$(launches)" = "1" ] && ok "the stub chromium recorded exactly one launch for the scout's snapshot" || ko "stub launches: $(launches)"
check "past runs: needs_auth in two runs gives the sign-in suggestion with both run ids" \
  'const s = F().past_runs.suggestions.find((x) => x.kind === "stale_sign_in"); s.run_ids.join() === [E.R1, E.R2].join() && s.text.includes("the sign-in check is probably stale")'
check "past runs: PASS then step_failed on the same plan_sha256 gives the fresh-plan suggestion with both run ids" \
  'const s = F().past_runs.suggestions.find((x) => x.kind === "fresh_plan"); s.run_ids.join() === [E.R3, E.R4].join() && s.text.includes("the app probably changed; make a fresh plan")'
check "past runs: side_effect_not_observable naming a status code twice gives the response-read suggestion with both run ids" \
  'const s = F().past_runs.suggestions.find((x) => x.kind === "response_read"); s.run_ids.join() === [E.R5, E.R6].join() && s.text.includes("use a response read (`wait_response`)")'
check "past runs: a missing and an unreadable run folder are skipped and counted; a run id that is not a folder name is never a path; suggestions are in the summary" \
  'const r = F().past_runs; r.skipped === 2 && r.runs_read === 6 && r.unparsable === 1 && r.suggestions.length === 3 && o("propose.out").includes("(runs: " + E.R1 + ", " + E.R2 + ")")'

echo "-- apply: only with --yes"
RUNS_BEFORE="$(fp "$REPO/.selvedge/runs"; cksum < "$REPO/.selvedge/runs.jsonl")"
before="$(fp "$REPO")"
sv apply-noyes apply "$S"
after="$(fp "$REPO")"
check "setup apply without --yes: exit 2, says so" 'rc("apply-noyes") === 2 && o("apply-noyes.err").includes("--yes") && o("apply-noyes.err").includes("nothing was written")'
[ "$before" = "$after" ] && ok "setup apply without --yes writes nothing" || ko "apply without --yes changed the repo"
sv apply apply "$S" --yes
check "setup apply --yes: exit 0" 'rc("apply") === 0'
check "selvedge.json holds origins, read_only, ready and auth.signed_in_check, and no hooks" \
  'const c = cfg(); Object.keys(c).join() === "schema_version,origins,allow_remote,allow_remote_mutation,read_only,ready,auth" && c.schema_version === 1 && c.origins.join() === E.AURL && c.read_only === true && c.ready.url === E.AURL + "/health" && c.auth.signed_in_check.locator.testid === "signed-in-as" && !("hooks" in c)'
out="$(cd "$REPO" && bash "$CLI" env check 2>&1)"; rc=$?
{ [ "$rc" -eq 0 ] && grep -qF 'env check: ok' <<<"$out"; } && ok "selvedge env check passes on the written file" || ko "env check after apply: rc=$rc out='${out:0:300}'"
grep -qxF '.selvedge/' "$REPO/.gitignore" 2>/dev/null && ok "after apply, .gitignore ignores .selvedge/" || ko ".gitignore has no .selvedge/ line"
check "profile.json holds the planner hints (pages, what each shows, API calls, the sign-in page and marker)" \
  'const p = prof(); Object.keys(p).join() === "schema_version,generated_at,origin,pages,api_calls,sign_in" && p.schema_version === 1 && p.origin === E.AURL && p.pages.length === 3 && p.pages[1].shows === "count" && p.api_calls[0].method === "POST" && p.sign_in.page === "/login" && p.sign_in.marker.locator.testid === "signed-in-as"'
check "profile.json is rebuilt whole: a stale key and a stale page of the old file are gone" \
  'const p = prof(); !("stale" in p) && !JSON.stringify(p).includes("/old") && o("apply.out").includes("not kept from the old file: stale")'
check "the declined questions are setup's own note beside the profile (none here), never a key of profile.json" \
  'JSON.stringify(note()) === JSON.stringify({ schema_version: 1, declined: [] }) && !("declined" in prof()) && !("declined" in P().profile)'
[ "$RUNS_BEFORE" = "$(fp "$REPO/.selvedge/runs"; cksum < "$REPO/.selvedge/runs.jsonl")" ] \
  && ok "every file under .selvedge/runs/ and runs.jsonl is byte-identical after scan, propose and apply" || ko ".selvedge/runs or runs.jsonl changed"

# ---- repo A again: the checkup -------------------------------------------------------------------
echo "-- second run after the health path moved"
# keys setup does not manage, added by hand: they must come through an edit as they are
node -e 'const fs = require("fs"); const f = process.argv[1]; const c = JSON.parse(fs.readFileSync(f, "utf8")); c.hooks = { seed: "echo seed" }; c.comment = { read_values: false }; c.ready.timeout_s = 30; fs.writeFileSync(f, JSON.stringify(c, null, 2) + "\n");' "$REPO/selvedge.json"
get '/control/health-path?path=/api/health' >/dev/null
before="$(fp "$REPO")"
scout second STUB_REPORT="$REPORT" --
[ "$before" = "$(fp "$REPO")" ] && ok "the checkup's scan and propose leave the repo byte-identical" || ko "the checkup changed the repo before a yes"
check "the existing file is read as valid, with its sha256" 'const f = F(); f.config.state === "valid" && /^[0-9a-f]{64}$/.test(f.config.sha256) && f.origin.evidence.includes("selvedge.json")'
check "exactly one edit is proposed: ready.url, from the old health path to the one that answers, with a reason" \
  'const p = P(); p.mode === "edit" && p.edits.length === 1 && p.edits[0].key === "ready.url" && p.edits[0].from === E.AURL + "/health" && p.edits[0].to === E.AURL + "/api/health" && p.edits[0].reason.includes("/api/health answered 200") && o("propose.out").includes("  ready.url: " + E.AURL + "/health → " + E.AURL + "/api/health (")'
check "a setting that still matches is neither an edit nor a question: the only open question is write" \
  'ids() === "write" && o("propose.out").trimEnd().endsWith("setup: needs_owner (1 questions)")'
sv apply apply "$S" --yes
check "apply writes the one edit and keeps every other key as it was (hooks equal the old ones, never the proposed ones)" \
  'const c = cfg(); rc("apply") === 0 && c.ready.url === E.AURL + "/api/health" && c.ready.status === 200 && c.ready.timeout_s === 30 && JSON.stringify(c.hooks) === JSON.stringify({ seed: "echo seed" }) && JSON.stringify(c.comment) === JSON.stringify({ read_values: false }) && c.read_only === true && c.auth.signed_in_check.url === E.AURL + "/account"'
[ "$(grep -cxF '.selvedge/' "$REPO/.gitignore")" = "1" ] && ok "the ignore line is not added twice" || ko ".gitignore: $(cat "$REPO/.gitignore")"
[ "$RUNS_BEFORE" = "$(fp "$REPO/.selvedge/runs"; cksum < "$REPO/.selvedge/runs.jsonl")" ] \
  && ok "run folders and runs.jsonl are still byte-identical after the checkup's apply" || ko ".selvedge/runs or runs.jsonl changed in the checkup"

echo "-- apply refuses when selvedge.json changed since the scan"
get '/control/health-path?path=/health' >/dev/null
scout changed --
check "control: an edit is pending (the health path moved back)" 'P().edits.length === 1 && P().edits[0].key === "ready.url"'
printf '\n' >> "$REPO/selvedge.json"
before="$(fp "$REPO")"
sv apply apply "$S" --yes
check "setup apply --yes after selvedge.json changed: exit 2, says so" 'rc("apply") === 2 && o("apply.err").includes("changed since the scan") && o("apply.err").includes("nothing was written")'
[ "$before" = "$(fp "$REPO")" ] && ok "nothing was written: selvedge.json and profile.json are as they were" || ko "apply wrote although selvedge.json had changed"

echo "-- a session belongs to the repo it was scanned in, and lives outside it"
mkdir -p "$REPO/inside"
sv inside scan --session "$REPO/inside"
check "scan --session naming a folder inside the repo: exit 2, nothing written there" 'rc("inside") === 2 && o("inside.err").includes("inside the repo") && !has(E.REPO + "/inside/findings.json")'
sv again scan --session "$S"
check "scan --session continues the session it is given" 'rc("again") === 0 && JSON.parse(o("again.out")).session === E.S'
REPO_KEEP="$REPO"; REPO="$TMP"; export REPO
sv elsewhere propose "$S"
REPO="$REPO_KEEP"; export REPO
check "propose run in another folder than the scanned repo: exit 2" 'rc("elsewhere") === 2 && o("elsewhere.err").includes("this session was scanned in")'

# ---- repo B: a question the scan could not decide -------------------------------------------------
echo "-- no data-store host found: one setting question, and nothing is written while it is open"
newrepo repo-b "$A"
scout open --
check "no env file and no existing read_only: data_disposable is asked, then write; stdout ends with setup: needs_owner (2 questions)" \
  'ids() === "data_disposable,write" && o("propose.out").trimEnd().split("\n").pop() === "setup: needs_owner (2 questions)" && P().config.read_only === true'
check "every question is one sentence ending in ?, names what was found and why, and lists its suggested answer first" \
  'P().questions.every((q) => Object.keys(q).join() === "id,sentence,found,why,options,suggested" && q.sentence.endsWith("?") && q.sentence.split("?").length === 2 && !/[.!] /.test(q.sentence) && q.found !== "" && q.why !== "" && q.options[0] === q.suggested && q.options.length >= 1) && P().questions[0].options.join() === "no,yes" && o("propose.out").includes("options: no (suggested), yes")'
before="$(fp "$REPO")"
sv apply-open apply "$S" --yes
check "setup apply --yes with a setting question open: exit 2, names it" 'rc("apply-open") === 2 && o("apply-open.err").includes("data_disposable") && o("apply-open.err").includes("nothing was written")'
[ "$before" = "$(fp "$REPO")" ] && ok "nothing was written while a setting question was open" || ko "apply wrote with an open setting question"
sv bad-id answer "$S" favourite_colour blue
check "setup answer with an id outside the closed list: exit 2, nothing recorded" 'rc("bad-id") === 2 && o("bad-id.err").includes("unknown question id") && !has(E.S + "/answers.json")'
sv bad-value answer "$S" data_disposable maybe
sv write-answer answer "$S" write yes
check "a value the question cannot take, and the write question, are not recorded either" 'rc("bad-value") === 2 && rc("write-answer") === 2 && o("write-answer.err").includes("apply <session> --yes") && !has(E.S + "/answers.json")'
sv answer answer "$S" data_disposable yes
check "setup answer records the one answer in answers.json" 'rc("answer") === 0 && JSON.stringify(J(E.S + "/answers.json")) === JSON.stringify({ data_disposable: "yes" })'
sv apply-unshown apply "$S" --yes
check "apply before the summary was shown for the new answer: exit 2, nothing written" 'rc("apply-unshown") === 2 && o("apply-unshown.err").includes("run `selvedge setup propose") && !has(E.REPO + "/selvedge.json")'
sv propose propose "$S"
check "after the answer the only open question is write, and the summary shows the answer given" 'ids() === "write" && /Answers given\n  data_disposable: yes\n/.test(o("propose.out")) && P().config.read_only === false'
sv apply apply "$S" --yes
out="$(cd "$REPO" && bash "$CLI" env check 2>&1)"; rc=$?
check "the data is disposable: the new selvedge.json says read_only false, so the answer is remembered" 'rc("apply") === 0 && cfg().read_only === false && cfg().ready.url === E.AURL + "/health"'
{ [ "$rc" -eq 0 ] && grep -qF 'env check: ok' <<<"$out"; } && ok "env check passes on that file too" || ko "env check (disposable): rc=$rc out='${out:0:300}'"
scout disposable-again --
check "the next setup with nothing changed proposes no edit and asks only write (data_disposable is not asked again)" \
  'P().mode === "edit" && P().edits.length === 0 && ids() === "write" && o("propose.out").trimEnd().endsWith("setup: needs_owner (1 questions)")'

# ---- repo C: an existing setting the scan does not contradict --------------------------------------
echo "-- a setting the existing selvedge.json already sets is not asked about"
newrepo repo-c
REPO_C="$REPO"
printf '{"schema_version":1,"origins":["%s"],"read_only":true}\n' "$AURL" > "$REPO/selvedge.json"
scout matches --
check "existing read_only and no data-store host: no data_disposable question, read_only is not an edit" \
  'ids() === "write" && P().edits.map((e) => e.key).join() === "ready.url,ready.status" && P().config.read_only === true'

# ---- repo D: the app is not running --------------------------------------------------------------
echo "-- the app is not running"
newrepo repo-d 1
printf 'DB_HOST=zqa-rds.example.internal\n' > "$REPO/.env"
scout down --
check "the repo-only findings are still there: port, origin, env facts, the config state" \
  'const f = F(); rc("scan") === 0 && f.port.value === 1 && f.origin.value === "http://localhost:1" && f.env.hosts[0].host === "zqa-rds.example.internal" && f.config.state === "absent" && f.app.answers === false && f.ready.url === null'
check "the findings list the ready URL, pages, sign-in marker and API calls as not checked" 'F().not_checked.join() === "ready URL,pages,sign-in marker,API calls"'
check "the summary says the app does not answer, and Could not check lists the four" \
  'const t = o("propose.out"); t.includes("app: does not answer") && /Could not check\n  - ready URL\n  - pages\n  - sign-in marker\n  - API calls\n/.test(t) && ids() === "write" && P().config.read_only === true && !("ready" in P().config)'

# ---- repo E: a remote origin ----------------------------------------------------------------------
echo "-- a remote origin, not confirmed"
newrepo repo-e
: > "$STUB_LOG"
scout remote "$STUBENV" STUB_SNAPSHOT_URL="$REMOTE/" -- --origin "$REMOTE"
check "setup scan sends an unconfirmed remote origin nothing and says so" \
  'const f = F(); rc("scan") === 0 && f.origin.value === E.REMOTE && f.origin.local === false && f.app.answers === null && f.app.evidence.includes("no request was sent") && f.not_checked.includes("ready URL")'
check "setup snapshot refuses an unconfirmed remote origin: exit 2, no snapshots.jsonl line" \
  'rc("snapshot") === 2 && o("snapshot.err").includes("remote and not confirmed") && !has(E.S + "/snapshots.jsonl")'
[ "$(launches)" = "0" ] && ok "nothing was launched for the unconfirmed remote origin" || ko "stub launches for an unconfirmed remote origin: $(launches)"
check "the proposal's first question is confirm_remote_origin, its suggested answer the exact origin" \
  'const q = P().questions; q[0].id === "confirm_remote_origin" && q[0].suggested === E.REMOTE && q[0].options.join() === E.REMOTE + ",no" && q[q.length - 1].id === "write"'
sv answer-other answer "$S" confirm_remote_origin "http://10.255.255.2:8080"
sv propose propose "$S"
check "a confirmation of another origin confirms nothing: the question is still first" 'rc("answer-other") === 0 && P().questions[0].id === "confirm_remote_origin"'
sv answer-local answer "$S" confirm_remote_origin "$AURL"
check "confirm_remote_origin takes only a remote origin or no" 'rc("answer-local") === 2'
sv answer answer "$S" confirm_remote_origin "$REMOTE"
sv propose propose "$S"
check "once confirmed, the proposal sets allow_remote true, allow_remote_mutation false and read_only true, and asks only write" \
  'const c = P().config; rc("answer") === 0 && ids() === "write" && c.origins.join() === E.REMOTE && c.allow_remote === true && c.allow_remote_mutation === false && c.read_only === true'
: > "$STUB_LOG"
(cd "$REPO" && env "$STUBENV" bash "$CLI" setup snapshot "$REMOTE/" --session "$S" >"$O/snapshot.out" 2>"$O/snapshot.err"); echo $? >"$O/snapshot.rc"
{ [ "$(launches)" = "1" ] && grep -q '"outcome"' "$S/snapshots.jsonl" 2>/dev/null; } && ok "once confirmed, setup snapshot goes ahead (the launch is reached, the call is counted in the session)" \
  || ko "confirmed remote snapshot: launches=$(launches) err=$(tail -c 300 "$O/snapshot.err")"

echo "-- a remote origin the existing selvedge.json lists with allow_remote: true"
newrepo repo-f
printf '{"schema_version":1,"origins":["%s"],"allow_remote":true,"allow_remote_mutation":true,"read_only":true}\n' "$REMOTE" > "$REPO/selvedge.json"
scout listed --
check "it counts as confirmed: no confirm_remote_origin question, the scan went through the guard, nothing is edited" \
  'const f = F(); ids() === "write" && f.app.answers === null && f.app.evidence.includes("the guard refused") && P().edits.length === 0 && P().config.allow_remote_mutation === true'
check "a guard refusal is not the app's answer: the summary says the app was not checked, never that it does not answer" \
  'const t = o("propose.out"); t.includes("app: not checked") && !t.includes("does not answer") && F().not_checked.includes("ready URL")'

echo "-- a remote origin the user refuses is no origin; a report that cannot be read is left out, and said"
newrepo repo-j
scout refused -- --origin "$REMOTE"
sv answer answer "$S" confirm_remote_origin no
printf '{broken' > "$S/report.json"
sv propose propose "$S"
check "answered no: the confirmation is not asked again, the origin question is, and nothing is proposed" \
  'const p = P(); rc("answer") === 0 && rc("propose") === 0 && p.mode === "none" && p.config === null && p.origin === null && p.questions[0].id === "origin" && !ids().includes("confirm_remote_origin")'
check "a report.json that is not JSON is left out and listed under Could not check" \
  'P().not_checked.some((n) => n.includes("report.json is not a JSON object")) && o("propose.out").includes("report.json is not a JSON object")'
sv apply apply "$S" --yes
check "apply with the origin question open: exit 2, no selvedge.json" 'rc("apply") === 2 && !has(E.REPO + "/selvedge.json")'

echo "-- an existing selvedge.json that is not valid is never written over"
newrepo repo-i "$A"
printf '{"schema_version":1,"origins":[]}\n' > "$REPO/selvedge.json"
scout invalid --
before="$(fp "$REPO")"
sv apply apply "$S" --yes
check "the findings give the reason, the proposal is blocked, and apply --yes exits 2" \
  'F().config.state === "invalid" && F().config.reason.startsWith("origins_empty") && P().mode === "blocked" && P().config === null && o("propose.out").includes("is not valid (origins_empty") && rc("apply") === 2'
[ "$before" = "$(fp "$REPO")" ] && ok "the invalid file is left byte-identical" || ko "apply changed an invalid selvedge.json"

echo "-- nothing found: the origin, the ready URL and the sign-in marker are asked, and the answers are used"
get /control/health-path >/dev/null   # no health route answers now
newrepo repo-h
printf '{"sign_in":{"page":"/login","evidence":"a Sign in form at /login"}}\n' > "$TMP/fx/report-no-marker.json"
scout ask STUB_REPORT="$TMP/fx/report-no-marker.json" --
check "no port and no selvedge.json: the origin is asked first, nothing is proposed yet, and no request was sent" \
  'const f = F(); f.origin.value === null && f.app.answers === null && P().mode === "none" && ids() === "origin,data_disposable,sign_in_check,write" && o("propose.out").includes("none yet (no origin")'
sv answer-origin answer "$S" origin "$AURL"
sv rescan scan --session "$S"
sv propose propose "$S"
check "after the origin is answered and the session scanned again: the app answers, no health path does, a sign-in page has no marker" \
  'const f = F(); rc("rescan") === 0 && f.origin.value === E.AURL && f.origin.evidence.includes("your answer") && f.app.answers === true && f.ready.url === null && ids() === "data_disposable,ready,sign_in_check,write"'
check "the ready question names the health paths tried; the sign-in question names the page found" \
  'const q = Object.fromEntries(P().questions.map((x) => [x.id, x])); q.ready.why.includes("/health, /healthz, /ready, /health/ready, /api/health") && q.ready.suggested === "none" && q.sign_in_check.found.includes("/login") && q.sign_in_check.suggested === "skip"'
sv a1 answer "$S" ready "$AURL/api/ok"
sv a2 answer "$S" sign_in_check "Signed in as"
sv a3 answer "$S" data_disposable no
sv propose propose "$S"
check "the answers close the questions and become the settings: ready.url, a text marker on the origin, read_only true" \
  'const c = P().config; ids() === "write" && c.ready.url === E.AURL + "/api/ok" && c.ready.status === 200 && JSON.stringify(c.auth.signed_in_check) === JSON.stringify({ url: E.AURL + "/", locator: { text: "Signed in as" } }) && c.read_only === true && P().profile.sign_in.page === "/login" && P().profile.sign_in.marker === null'
sv apply apply "$S" --yes
out="$(cd "$REPO" && bash "$CLI" env check 2>&1)"; rc=$?
{ [ "$rc" -eq 0 ] && grep -qF 'env check: ok' <<<"$out" && [ "$(cat "$O/apply.rc")" = "0" ]; } && ok "apply writes it and env check passes" || ko "answered settings: apply rc=$(cat "$O/apply.rc") env check rc=$rc out='${out:0:300}'"

echo "-- a remote origin's requests, seen by a recording server (injected lookup and dial)"
out="$(node --input-type=module -e "
import net from 'node:net';
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
const S = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/setup-scan.mjs').href);
const U = Number(process.env.U);
const origin = 'http://remote.selvedge.test:' + U;
const proxyOptions = { lookup: async () => [{ address: '93.184.216.34', family: 4 }], dial: () => net.connect({ host: '127.0.0.1', port: U }) };
const log = () => JSON.parse(readFileSync(process.env.ULOG, 'utf8'));
const no = await S.appFacts({ origin, session: {}, confirmedRemote: () => false, proxyOptions });
const seenBefore = log().length;
const yes = await S.appFacts({ origin, session: {}, confirmedRemote: () => true, proxyOptions });
const requests = log().filter((e) => e.method);
console.log(JSON.stringify({ no: [no.app.answers, no.notChecked.length], seenBefore, yes: [yes.app.answers, yes.ready.url === origin + '/health', yes.notChecked.length], methods: [...new Set(requests.map((e) => e.method))].join(), paths: requests.map((e) => e.path).join() }));
" 2>&1)"
export REMOTE_OUT="$out"
check "not confirmed: the recording server sees no connection at all" 'const r = JSON.parse(E.REMOTE_OUT); r.seenBefore === 0 && r.no[0] === null && r.no[1] === 4'
check "confirmed: only GET requests reach it (the root, then the health paths in order until one answers)" \
  'const r = JSON.parse(E.REMOTE_OUT); r.yes[0] === true && r.yes[1] === true && r.yes[2] === 0 && r.methods === "GET" && r.paths === "/,/health"'

echo "-- the answers that set nothing (ready none, sign-in skip) are remembered too"
newrepo repo-k "$A"
scout decline STUB_REPORT="$TMP/fx/report-no-marker.json" --
check "control: the data, the ready URL and the sign-in text are asked" 'ids() === "data_disposable,ready,sign_in_check,write"'
sv d1 answer "$S" ready none
sv d2 answer "$S" sign_in_check skip
sv d3 answer "$S" data_disposable yes
sv propose propose "$S"
sv apply apply "$S" --yes
check "apply writes no ready and no auth, and setup-answers.json's declined list names the two questions (profile.json has no such key)" \
  'const c = cfg(); rc("apply") === 0 && !("ready" in c) && !("auth" in c) && c.read_only === false && note().declined.join() === "ready,sign_in_check" && Object.keys(prof()).join() === "schema_version,generated_at,origin,pages,api_calls,sign_in"'
scout decline-again STUB_REPORT="$TMP/fx/report-no-marker.json" --
check "the next setup with nothing changed: no edit, the only open question is write, no answer of this session" \
  'const p = P(); p.mode === "edit" && p.edits.length === 0 && ids() === "write" && Object.keys(p.answers).length === 0 && JSON.stringify(p.remembered) === JSON.stringify({ ready: "none", sign_in_check: "skip" })'
check "the summary says which answers were kept from the last setup" \
  'const t = o("propose.out"); t.includes("  ready: none (kept from the last setup") && t.includes("  sign_in_check: skip (kept from the last setup")'
sv apply apply "$S" --yes
check "the rewritten setup-answers.json still carries the declined list" 'rc("apply") === 0 && note().declined.join() === "ready,sign_in_check" && !("declined" in prof())'
sv re-answer answer "$S" ready "$AURL/cart"
sv propose propose "$S"
check "a new answer replaces a remembered one: the ready URL is an edit, and ready leaves the declined list" \
  'const p = P(); p.edits.map((e) => e.key).join() === "ready.url,ready.status" && p.declined.join() === "sign_in_check" && !("ready" in p.remembered)'

echo "-- setup-answers.json that cannot be used is no answer: the questions are asked again"
NOTE="$REPO/.selvedge/setup-answers.json"
printf '{broken' > "$NOTE"
scout note-broken STUB_REPORT="$TMP/fx/report-no-marker.json" --
check "a setup-answers.json that is not JSON: propose exits 0 and asks ready and sign_in_check again" 'rc("propose") === 0 && ids() === "ready,sign_in_check,write" && Object.keys(P().remembered).length === 0'
printf '{"schema_version":1,"declined":["ready","sign_in_check"]}\n' > "$TMP/fx/note-outside.json"
rm -f "$NOTE" && ln -s "$TMP/fx/note-outside.json" "$NOTE"
scout note-linked STUB_REPORT="$TMP/fx/report-no-marker.json" --
check "a setup-answers.json that is a symlink is not followed: both questions are asked again" 'ids() === "ready,sign_in_check,write" && Object.keys(P().remembered).length === 0'
rm -f "$NOTE"
scout note-absent STUB_REPORT="$TMP/fx/report-no-marker.json" --
check "no setup-answers.json: both questions are asked again" 'ids() === "ready,sign_in_check,write"'
cp "$TMP/fx/note-outside.json" "$NOTE"

echo "-- a remembered decline never answers for a setting the existing selvedge.json sets"
scout decline-control STUB_REPORT="$TMP/fx/report-no-marker.json" --
check "control: with the note back and the file unchanged, only write is open" 'ids() === "write" && P().edits.length === 0'
# ready.url and a sign-in check added by hand; no health path answers, so the scan contradicts ready.url
node -e 'const fs = require("fs"); const f = process.argv[1]; const c = JSON.parse(fs.readFileSync(f, "utf8")); c.ready = { url: process.argv[2] + "/health", status: 200 }; c.auth = { signed_in_check: { url: process.argv[2] + "/", locator: { text: "Hello" } } }; fs.writeFileSync(f, JSON.stringify(c, null, 2) + "\n");' "$REPO/selvedge.json" "$AURL"
scout decline-contradicted STUB_REPORT="$TMP/fx/report-no-marker.json" --
check "a hand-set ready.url the scan contradicts is asked about, although ready was declined before" \
  'const p = P(); F().ready.url === null && F().ready.evidence.includes("the existing ready.url") && ids() === "ready,write" && !("ready" in p.remembered) && !("ready" in p.answers)'
check "the hand-set sign-in check stays as it is: no edit for it, and the old skip is not counted either" \
  'const p = P(); !p.edits.some((e) => e.key === "auth.signed_in_check") && p.config.auth.signed_in_check.locator.text === "Hello" && Object.keys(p.remembered).length === 0 && p.declined.length === 0'
before="$(fp "$REPO")"
sv apply apply "$S" --yes
check "apply --yes is refused while that question is open (exit 2, names ready)" 'rc("apply") === 2 && o("apply.err").includes("ready") && o("apply.err").includes("nothing was written")'
{ [ "$before" = "$(fp "$REPO")" ] && grep -qF '/health' "$REPO/selvedge.json"; } && ok "the hand-set ready.url is still in selvedge.json: nothing removed it without an answer" || ko "the contradicted ready.url was removed without a question"
sv re-decline answer "$S" ready none
sv propose propose "$S"
check "answered none in this session: removing ready.url is a shown edit, and ready is declined again" \
  'const p = P(); ids() === "write" && p.edits.map((e) => e.key).join() === "ready.url,ready.status" && p.edits[0].to === null && p.answers.ready === "none" && p.declined.join() === "ready"'

echo "-- every form an env value can be quoted in is redacted from the report"
newrepo repo-m "$A"
Q1="sk-live-QUOTED-abcdef123456"; Q2="sq-single-QUOTED-9988776655"; ML="mlineSECRETrow2BBBB"
AR1="arrSECRET-in-array-1122"; AR2="arrSECRET-nested-3344"; UPW="urlPASSword-4455"; BPW="barePASSword-7788"; BUSER="redisuser"
OPAQUE="sk-opaque-SERVER-token-5566"; LINKED="linkedSECRET-outside-6677"
export Q1 Q2 ML AR1 AR2 UPW BPW BUSER OPAQUE LINKED
cat > "$REPO/.env" <<EOF
API_TOKEN="$Q1" # prod key
SINGLE_TOKEN='$Q2' # a note
PRIVATE_KEY="-----BEGIN FIXTURE KEY-----
mlineSECRETrow1AAAA
$ML
-----END FIXTURE KEY-----"
AFTER_KEY=plain
DATABASE_URL=postgres://dbuser:$UPW@zqb.example.internal:5432/app
REDIS_ADDR=$BUSER:$BPW@zqc.example.internal:6379
AUTH_SERVER=$OPAQUE
EOF
mkdir -p "$REPO/config" "$REPO/web"
printf '{"tokens":["%s",{"deep":["%s"]}],"name":"fixture","allowed":["%s"]}\n' "$AR1" "$AR2" "$AURL" > "$REPO/config/keys.json"
printf 'LINKED_TOKEN=%s\n' "$LINKED" > "$TMP/fx/outside.env"
ln -s "$TMP/fx/outside.env" "$REPO/web/.env"
cat > "$TMP/fx/report-forms.json" <<EOF
{
  "pages": [
    {"path": "/a", "shows": "other", "evidence": "double-quoted with a comment: $Q1 end"},
    {"path": "/b", "shows": "other", "evidence": "single-quoted with a comment: $Q2 end"},
    {"path": "/c", "shows": "other", "evidence": "one line of a multi-line value: $ML end"},
    {"path": "/d", "shows": "other", "evidence": "array values: $AR1 and $AR2 end"},
    {"path": "/e", "shows": "other", "evidence": "the URL password: $UPW end"},
    {"path": "/f", "shows": "other", "evidence": "bare userinfo: $BUSER and $BPW end"},
    {"path": "/g", "shows": "other", "evidence": "the host zqb.example.internal is shown"}
  ],
  "sign_in": {"page": "/login", "marker": {"url": "$AURL/account", "locator": {"testid": "signed-in-as"}}, "evidence": "/login posts to /account"}
}
EOF
scout forms STUB_REPORT="$TMP/fx/report-forms.json" --
# gone <label> <value> — the value is in no output of this arm and not in the session's proposal
gone() {
  export GONE="$2"
  check "$1" '!T(E.S + "/proposal.json").includes(E.GONE) && !o("propose.out").includes(E.GONE) && !o("scan.out").includes(E.GONE) && !T(E.S + "/findings.json").includes(E.GONE)'
}
check "control: the report was read (seven pages, each evidence still ends with end or shown)" 'P().profile.pages.length === 7 && P().profile.pages[0].evidence === "double-quoted with a comment: [redacted] end"'
gone "a double-quoted value followed by a comment is redacted" "$Q1"
gone "a single-quoted value followed by a comment is redacted" "$Q2"
gone "a line of a multi-line quoted value is redacted" "$ML"
gone "a string inside an array of config/*.json is redacted" "$AR1"
gone "a string nested deeper inside that array is redacted" "$AR2"
gone "the password inside a URL value is redacted on its own" "$UPW"
gone "the password of a bare user:pass@host value is redacted" "$BPW"
check "the user name of a bare user:pass@host value is redacted, and is never the host" \
  '!T(E.S + "/proposal.json").includes(E.BUSER) && !F().env.hosts.some((h) => h.host === E.BUSER)'
gone "an opaque value under a key ending in SERVER is not emitted as a host" "$OPAQUE"
check "the hosts are the host parts only: after the last @, and nothing for the opaque value" \
  'F().env.hosts.map((x) => x.key + "=" + x.host).join() === "DATABASE_URL=zqb.example.internal,REDIS_ADDR=zqc.example.internal" && F().env.remote_data_hosts.map((x) => x.key).join() === "DATABASE_URL,REDIS_ADDR"'
check "the lines of a multi-line value are not read as keys, and the key after it is" \
  'F().env.files[0].keys.join() === "API_TOKEN,SINGLE_TOKEN,PRIVATE_KEY,AFTER_KEY,DATABASE_URL,REDIS_ADDR,AUTH_SERVER" && F().env.files[1].keys.join() === "tokens,name,allowed"'
check "a symlinked env file is not read: it is counted as skipped and the evidence names it and says its values are not redacted" \
  'const e = F().env; e.skipped === 1 && !e.files.some((f) => f.file === "web/.env") && e.evidence.includes("web/.env") && e.evidence.includes("not redacted") && !JSON.stringify(e).includes("LINKED_TOKEN")'
check "an emitted host and the scout's own URLs are not cut by the redaction (the app's origin is a string of a config array)" \
  'const p = P(); p.profile.pages[6].evidence === "the host zqb.example.internal is shown" && p.config.auth.signed_in_check.url === E.AURL + "/account"'
sv r1 answer "$S" ready none
sv propose propose "$S"
sv apply apply "$S" --yes
export FORMS="$Q1 $Q2 $ML $AR1 $AR2 $UPW $BPW $OPAQUE"
check "after apply, selvedge.json and profile.json hold none of them" \
  'rc("apply") === 0 && E.FORMS.split(" ").every((x) => !T(E.REPO + "/selvedge.json").includes(x) && !T(E.REPO + "/.selvedge/profile.json").includes(x)) && T(E.REPO + "/.selvedge/profile.json").includes("[redacted]")'
out="$(node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const S = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/setup-scan.mjs').href);
console.log(JSON.stringify(S.secretForms('amqp://us%40er:p%2Fw@h/x').sort()));" 2>&1)"
[ "$out" = '["amqp://us%40er:p%2Fw@h/x","p%2Fw","p/w","us%40er","us%40er:p%2Fw","us@er","us@er:p/w"]' ] \
  && ok "secretForms gives a URL's userinfo as written and percent-decoded" || ko "secretForms: $out"

echo "-- more forms: a query pair, a jdbc: URL, a connection string, an unquoted # and KEY: value"
newrepo repo-r "$A"
QP="QueryParamSecret1"; JP="JdbcInlineSecret2"; LP="LibpqDsnSecret333"; HT="HashTruncSecret44"; CF="ColonFormSecret55"
LL="LocalDsnSecret6666"; CJ="CfgJdbcSecret7777"; CD="CfgDsnSecret88888"
export QP JP LP HT CF LL CJ CD
cat > "$REPO/.env" <<EOF
QUERY_URL=postgres://db2.example.internal/app?user=admin&password=$QP
JDBC_URL=jdbc:postgresql://jdbcuser1:$JP@db3.example.internal/app
LIBPQ_DSN=host=db4.example.internal user=app password=$LP
HASHED=$HT#prod
COLON_FORM: $CF
LOCAL_DSN=host=localhost user=app password=$LL
EOF
mkdir -p "$REPO/config"
printf '{"jdbcUrl":"jdbc:mysql://cfguser99:%s@db5.example.internal:3306/app","conn":{"dsn":"host=db6.example.internal password=%s"}}\n' "$CJ" "$CD" > "$REPO/config/db.json"
cat > "$TMP/fx/report-more-forms.json" <<EOF
{
  "pages": [
    {"path": "/a", "shows": "other", "evidence": "a query pair: $QP end"},
    {"path": "/b", "shows": "other", "evidence": "a jdbc password: $JP end"},
    {"path": "/c", "shows": "other", "evidence": "a connection string pair: $LP end"},
    {"path": "/d", "shows": "other", "evidence": "up to an unquoted hash: $HT end"},
    {"path": "/e", "shows": "other", "evidence": "a colon line: $CF end"},
    {"path": "/f", "shows": "other", "evidence": "config values: $CJ and $CD and $LL end"},
    {"path": "/g", "shows": "other", "evidence": "the hosts db4.example.internal and localhost are shown"}
  ],
  "sign_in": {"page": "/login", "marker": {"url": "$AURL/account", "locator": {"testid": "signed-in-as"}}, "evidence": "/login posts to /account"}
}
EOF
scout more-forms STUB_REPORT="$TMP/fx/report-more-forms.json" --
check "control: the report was read (seven pages; the first evidence is redacted, not dropped)" 'P().profile.pages.length === 7 && P().profile.pages[0].evidence === "a query pair: [redacted] end"'
gone "the value of a pair in a URL's query is redacted" "$QP"
gone "the password inside a jdbc: URL is redacted on its own" "$JP"
gone "the value of a pair in a host=… user=… password=… connection string is redacted" "$LP"
gone "an unquoted value is redacted up to its first # (where dotenv ends it)" "$HT"
gone "the value of a KEY: value line is redacted" "$CF"
gone "a jdbc: password in config/*.json is redacted" "$CJ"
gone "a connection-string pair in config/*.json is redacted" "$CD"
gone "a pair beside a local host is redacted too" "$LL"
check "a KEY: value line is listed as a key, like KEY=value" 'F().env.files[0].keys.join() === "QUERY_URL,JDBC_URL,LIBPQ_DSN,HASHED,COLON_FORM,LOCAL_DSN" && F().env.skipped === 0'
check "the host of a jdbc: URL and of a connection string's host pair is emitted, in env files and in config/*.json" \
  'F().env.hosts.map((x) => x.key + "=" + x.host).join() === "QUERY_URL=db2.example.internal,JDBC_URL=db3.example.internal,LIBPQ_DSN=db4.example.internal,LOCAL_DSN=localhost,jdbcUrl=db5.example.internal,conn.dsn=db6.example.internal"'
check "a non-local host in a jdbc: URL or a connection string is a remote data host under a host-suffix key that names no data store (a local one is not)" \
  'F().env.remote_data_hosts.map((x) => x.key).join() === "JDBC_URL,LIBPQ_DSN,jdbcUrl,conn.dsn"'
check "so read_only: true is proposed with that host as its reason, and data_disposable is not asked" \
  'const e = P().edits.find((x) => x.key === "read_only"); e.to === true && e.reason.includes("JDBC_URL names db3.example.internal") && !ids().includes("data_disposable")'
check "the hosts and the scout's own URLs are not cut by the new forms (a host pair's value, localhost included, is no secret)" \
  'const p = P(); p.profile.pages[6].evidence === "the hosts db4.example.internal and localhost are shown" && p.config.auth.signed_in_check.url === E.AURL + "/account" && p.config.origins.join() === E.AURL'
out="$(node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const S = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/setup-scan.mjs').href);
console.log(JSON.stringify(S.secretForms('jdbc:pg://u1:p%2F1@h/x?a=b%20c&host=h2;k=v#f=g').sort()));" 2>&1)"
[ "$out" = '["b c","b%20c","g","jdbc:pg://u1:p%2F1@h/x?a=b%20c&host=h2;k=v#f=g","p%2F1","p/1","u1","u1:p%2F1","u1:p/1","v"]' ] \
  && ok "secretForms: a jdbc: URL's userinfo and each pair's value (as written and percent-decoded), never a host pair's, and nothing else" || ko "secretForms (pairs): $out"

echo "-- a URL value's host is emitted only when it is an address or shaped like a host"
newrepo repo-s "$A"
SQ1="SqlPairSecret1111"; SQ2="SqlNameSecret2222"; SQ3="SqlLocalSecret333"; SQ4="OpaqueUrlSecret44"; SQ5="SqlPortSecret5555"; SQ6="AtSignSecret6666"; SQ7="PlainUrlSecret777"
export SQ1 SQ2 SQ3 SQ4 SQ5 SQ6 SQ7
cat > "$REPO/.env" <<EOF
JDBC_URL=jdbc:sqlserver://zsq.example.internal;databaseName=a;user=sa;password=$SQ1
SERVERNAME_URL=jdbc:sqlserver://;serverName=zsn.example.internal;password=$SQ2
LOCALSQL_URL=jdbc:sqlserver://localhost;databaseName=a;user=sa;password=$SQ3
TOKEN_URL=custom://token=$SQ4
PORTSQL_URL=jdbc:sqlserver://zsp.example.internal:1433;password=$SQ5
ATSIGN_URL=sqlserver://zsa.example.internal;user=sa;password=$SQ6@tailpart
DB_HOST=zqa-rds.example.internal
DATABASE_URL=postgres://dbuser:$SQ7@zqt.example.internal:5432/app
V4_URL=redis://10.1.2.3:6379/0
V6_URL=http://[::1]:8080/x
EOF
cat > "$TMP/fx/report-sql.json" <<EOF
{
  "pages": [
    {"path": "/a", "shows": "other", "evidence": "pair tail: $SQ1 end"},
    {"path": "/b", "shows": "other", "evidence": "serverName form: $SQ2 end"},
    {"path": "/c", "shows": "other", "evidence": "local: $SQ3 and opaque: $SQ4 and port: $SQ5 and at: $SQ6@tailpart and plain: $SQ7 end"},
    {"path": "/d", "shows": "other", "evidence": "the host zsq.example.internal is shown"}
  ],
  "sign_in": {"page": "/login", "marker": {"url": "$AURL/account", "locator": {"testid": "signed-in-as"}}, "evidence": "/login posts to /account"}
}
EOF
scout sql STUB_REPORT="$TMP/fx/report-sql.json" --
check "control: the report was read (four pages; the first evidence is redacted, not dropped)" 'P().profile.pages.length === 4 && P().profile.pages[0].evidence === "pair tail: [redacted] end"'
gone "the password in the ;name=value tail of a jdbc:sqlserver:// URL is in no output" "$SQ1"
gone "the password of the jdbc:sqlserver://;serverName=… form is in no output" "$SQ2"
gone "the password beside a local host in that form is in no output" "$SQ3"
gone "a scheme://token=… value under a key ending in URL is in no output" "$SQ4"
gone "the password after host:port; is in no output" "$SQ5"
gone "a password with an @ in a ;name=value tail is in no output" "$SQ6"
check "the emitted hosts are exactly the hosts: what precedes the first ; and nothing for the serverName, opaque and ;…@ values" \
  'F().env.hosts.map((x) => x.key + "=" + x.host).join() === "JDBC_URL=zsq.example.internal,LOCALSQL_URL=localhost,PORTSQL_URL=zsp.example.internal,DB_HOST=zqa-rds.example.internal,DATABASE_URL=zqt.example.internal,V4_URL=10.1.2.3,V6_URL=[::1]"'
check "no emitted host holds a ; = @ or white space" 'F().env.hosts.concat(F().env.remote_data_hosts).every((h) => !/[;=@\s]/.test(h.host))'
check "localhost followed by pairs is not a remote data host; the non-local data-store hosts are" \
  'F().env.remote_data_hosts.map((x) => x.key + "=" + x.host).join() === "JDBC_URL=zsq.example.internal,PORTSQL_URL=zsp.example.internal,DB_HOST=zqa-rds.example.internal,DATABASE_URL=zqt.example.internal"'
check "read_only: true is proposed with the host alone as its reason" \
  'const e = P().edits.find((x) => x.key === "read_only"); e.to === true && e.reason.includes("JDBC_URL names zsq.example.internal") && !e.reason.includes(";") && !ids().includes("data_disposable")'
check "the emitted host and the scout's own URLs are not cut by the redaction" \
  'const p = P(); p.profile.pages[3].evidence === "the host zsq.example.internal is shown" && p.config.auth.signed_in_check.url === E.AURL + "/account" && p.config.origins.join() === E.AURL'
sv r1 answer "$S" ready none
sv propose propose "$S"
sv apply apply "$S" --yes
export SQLS="$SQ1 $SQ2 $SQ3 $SQ4 $SQ5 $SQ6 $SQ7"
check "after apply, selvedge.json and profile.json hold none of them, although the report quoted each" \
  'rc("apply") === 0 && E.SQLS.split(" ").every((x) => !T(E.REPO + "/selvedge.json").includes(x) && !T(E.REPO + "/.selvedge/profile.json").includes(x) && !o("propose.out").includes(x) && !T(E.S + "/proposal.json").includes(x)) && T(E.REPO + "/.selvedge/profile.json").includes("[redacted]")'
newrepo repo-t "$A"
printf 'DB_HOST=zqa-rds.example.internal\n' > "$REPO/.env"
scout plain-host --
check "a plain DB_HOST alone still gives its host, and read_only: true with that host as the reason" \
  'const e = P().edits.find((x) => x.key === "read_only"); F().env.hosts.map((x) => x.key + "=" + x.host).join() === "DB_HOST=zqa-rds.example.internal" && e.to === true && e.reason.includes("DB_HOST names zqa-rds.example.internal")'

echo "-- an existing ready.url on another origin than the scanned one is never answered by the guard"
newrepo repo-n
printf '{"schema_version":1,"origins":["%s"],"read_only":true,"ready":{"url":"%s/cart"}}\n' "$AURL" "$AURL" > "$REPO/selvedge.json"
scout two-origins -- --origin "$UURL"
# No guard refusal (403) is read as an answer: pinned on the exact fields one would land in (the root
# GET's evidence, the ready status and evidence, not_checked), never by searching the whole findings
# for "403" -- that text also occurs in the random ports, the config's sha256, scanned_at's ms and the temp paths.
check "scan --origin B with a working ready.url on A: the GET reaches A, the URL is kept with its real answer" \
  'const f = F(); f.origin.value === E.UURL && f.app.answers === true && f.app.evidence === "GET " + E.UURL + "/ answered 200" && f.ready.url === E.AURL + "/cart" && f.ready.status === 200 && f.ready.evidence === "the existing ready.url answered 200" && f.not_checked.length === 0'
check "the only edit adds origin B; ready.url is not moved and nothing is asked but write" \
  'P().edits.map((e) => e.key).join() === "origins" && P().config.ready.url === E.AURL + "/cart" && ids() === "write"'
newrepo repo-o
printf '{"schema_version":1,"origins":["%s","%s"],"allow_remote":true,"read_only":true,"ready":{"url":"%s/health"}}\n' "$AURL" "$REMOTE" "$REMOTE" > "$REPO/selvedge.json"
scout ready-refused --
check "a ready.url the guard refuses is not checked: no status is reported for it, and it is listed under not_checked" \
  'const f = F(); f.app.answers === true && f.ready.kept === true && f.ready.url === null && f.ready.status === null && f.ready.evidence.includes("the guard refused") && !f.ready.evidence.includes("answered") && f.not_checked.some((n) => n.startsWith("the existing ready.url (the guard refused"))'
check "the refused ready.url stays as it is: no edit, no ready question, and the summary lists it under Could not check" \
  'P().edits.length === 0 && ids() === "write" && P().config.ready.url === E.REMOTE + "/health" && /Could not check\n  - the existing ready\.url \(the guard refused/.test(o("propose.out"))'
newrepo repo-p
printf '{"schema_version":1,"origins":["%s","http://localhost:1"],"read_only":true,"ready":{"url":"http://localhost:1/health"}}\n' "$AURL" > "$REPO/selvedge.json"
scout ready-elsewhere --
check "a ready.url on another origin that gives no answer is not checked either (that app was not shown to run), and stays" \
  'const f = F(); f.ready.kept === true && f.ready.evidence.includes("another origin") && P().edits.length === 0 && ids() === "write"'

echo "-- the scout can open a confirmed remote origin the scan was given, beside the file's own"
newrepo repo-q
printf '{"schema_version":1,"origins":["%s"],"read_only":true}\n' "$AURL" > "$REPO/selvedge.json"
: > "$STUB_LOG"
scout add-remote "$STUBENV" STUB_SNAPSHOT_URL="$REMOTE/" -- --origin "$REMOTE"
check "not confirmed: setup snapshot refuses it and launches nothing" 'rc("snapshot") === 2 && o("snapshot.err").includes("remote and not confirmed")'
n0="$(launches)"
sv answer answer "$S" confirm_remote_origin "$REMOTE"
(cd "$REPO" && env "$STUBENV" bash "$CLI" setup snapshot "$REMOTE/" --session "$S" >"$O/snapshot.out" 2>"$O/snapshot.err"); echo $? >"$O/snapshot.rc"
export N0="$n0" N1="$(launches)"
check "confirmed: setup snapshot reaches the launch for the new origin (never BLOCKED host_not_allowed), and for the file's own origin as before" \
  'E.N0 === "0" && E.N1 === "1" && !o("snapshot.out").includes("host_not_allowed") && JSON.parse(T(E.S + "/snapshots.jsonl").trim().split("\n").pop()).origin === E.REMOTE'
out="$(node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const S = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/setup.mjs').href);
const session = { dir: process.env.S, findings: { root: process.env.REPO, origin: { value: process.env.REMOTE } }, current: { origins: [process.env.AURL] } };
const yes = S.scoutConfig(session).config;
const no = S.scoutConfig({ ...session, findings: { ...session.findings, origin: { value: 'http://10.255.255.2:8080' } } }).config;
console.log(JSON.stringify([yes.origins.join(), yes.allow_remote, yes.allow_remote_mutation, yes.read_only, no.origins.join(), no.allow_remote, no.read_only]));" 2>&1)"
[ "$out" = "[\"$AURL,$REMOTE\",true,false,true,\"$AURL\",false,true]" ] \
  && ok "the scout's config: the file's origins plus the confirmed one (allow_remote true, never mutated, read_only true); an unconfirmed one is left out" \
  || ko "scoutConfig with a new remote origin: $out"

echo "-- past runs: a pattern seen once is not a suggestion"
ONCE="$TMP/once"; mkdir -p "$ONCE/.selvedge/runs/$R1"
printf '{"criteria":{"c1":{"verdict":"BLOCKED","reason":"needs_auth"}}}\n' > "$ONCE/.selvedge/runs/$R1/verdict.json"
printf '{"event":"run","run_id":"%s","verdict":"BLOCKED","plan_sha256":"p1"}\n' "$R1" > "$ONCE/.selvedge/runs.jsonl"
out="$(node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const S = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/setup-scan.mjs').href);
const r = S.pastRunFacts(process.argv[1]);
console.log(r.runs_read + ' ' + r.suggestions.length + ' ' + S.REPEAT_MIN);" "$ONCE" 2>&1)"
[ "$out" = "1 0 2" ] && ok "needs_auth in one run gives no suggestion (repeated means 2 or more runs)" || ko "one needs_auth run: $out"

echo "-- setup snapshot's config is read_only whatever the working tree says; plain snapshot is unchanged"
export REPO_C
out="$(node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const S = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/setup.mjs').href);
const none = S.scoutConfig({ findings: { root: process.env.REPO_C, origin: { value: process.env.AURL } }, current: {} });
const loose = S.scoutConfig({ findings: { root: process.env.REPO_C, origin: { value: null } }, current: { origins: [process.env.AURL], read_only: false } });
console.log(JSON.stringify([none.config.read_only, none.config.origins.join(), Object.keys(none.config.hooks).length, loose.config.read_only, loose.config.allow_remote, loose.root === process.env.REPO_C]));" 2>&1)"
[ "$out" = "[true,\"$AURL\",0,true,false,true]" ] && ok "the config setup snapshot hands runSnapshot: read_only true and no hooks, with and without an existing file that says otherwise" \
  || ko "scoutConfig: $out"
REPO="$REPO_C"; export REPO; export O="$TMP/o/plain"; mkdir -p "$O"
: > "$STUB_LOG"
(cd "$REPO" && env "$STUBENV" bash "$CLI" snapshot "$UURL/" --run-dir "$TMP/plain-run" >"$O/unlisted.out" 2>"$O/unlisted.err"); echo $? >"$O/unlisted.rc"
n1="$(launches)"
(cd "$REPO" && env "$STUBENV" bash "$CLI" snapshot "$AURL/" --run-dir "$TMP/plain-run" >"$O/listed.out" 2>"$O/listed.err"); echo $? >"$O/listed.rc"
export N1="$n1" N2="$(launches)"
check "plain selvedge snapshot still reads the working-tree selvedge.json: an unlisted origin is BLOCKED host_not_allowed, a listed one reaches the launch" \
  'rc("unlisted") === 2 && o("unlisted.out").split("\n").includes("BLOCKED host_not_allowed") && E.N1 === "0" && rc("listed") === 1 && E.N2 === "1" && o("unlisted.err").includes("working tree")'

echo "-- the fixture secret is in no output and no written file"
leaks="$( { grep -rlF -- "$SECRET" "$TMP/o" "$TMPDIR" "$TMP"/repo-*/selvedge.json "$TMP"/repo-*/.selvedge/profile.json 2>/dev/null || true; } | grep -v '/report\.json$' || true)"
[ -z "$leaks" ] && ok "the secret is in no command output, findings.json, proposal.json, selvedge.json or profile.json" || ko "the secret leaked into: $leaks"
n="$(grep -lF -- "$SECRET" "$TMPDIR"/selvedge-setup.*/report.json 2>/dev/null | wc -l | tr -d ' ')"
[ "$n" -ge 1 ] && ok "control: the stub scout's report.json does hold the secret (so the redaction above was needed)" || ko "control: no report.json holds the secret"
grep -qF '[redacted]' "$REPO_A/.selvedge/profile.json" && ok "profile.json carries [redacted] where the report held the secret" || ko "profile.json has no [redacted] marker"

echo "-- real Chromium"
HOME="$REAL_HOME" pw_require_or_skip; pwrc=$?
if [ "$pwrc" -eq 1 ]; then
  ko "playwright_install_failed under CI: no browser arm can run"
  finish
fi
if [ "$pwrc" -eq 2 ]; then
  echo "  (browser arm skipped outside CI; the no-browser arms above decide)"
  finish
fi
PWENV="SELVEDGE_PLAYWRIGHT_MODULE=$PW_MODULE"
# a working tree whose selvedge.json lets checks change the app (no read_only)
newrepo repo-g
printf '{"schema_version":1,"origins":["%s"]}\n' "$AURL" > "$REPO/selvedge.json"
STEPS="$TMP/fx/sign-in.json"
printf '[{"type":"fill","locator":{"label":"Email"},"value":"ada@example.com"},{"type":"fill","locator":{"label":"Password"},"value":"pw-fixture"},{"type":"click","locator":{"role":"button","name":"Submit"}},{"type":"wait_for","locator":{"testid":"result"},"state":"visible"}]\n' > "$STEPS"
scout browser --
hits0="$(get '/control/hits?path=/api/login')"
(cd "$REPO" && env "$PWENV" bash "$CLI" setup snapshot "$AURL/sign-in-api" --session "$S" --steps "$STEPS" >"$O/guarded.out" 2>"$O/guarded.err"); echo $? >"$O/guarded.rc"
hits1="$(get '/control/hits?path=/api/login')"
(cd "$REPO" && env "$PWENV" bash "$CLI" snapshot "$AURL/sign-in-api" --run-dir "$TMP/browser-run" --steps "$STEPS" >"$O/plain.out" 2>"$O/plain.err"); echo $? >"$O/plain.rc"
hits2="$(get '/control/hits?path=/api/login')"
export HITS0="${hits0#200 }" HITS1="${hits1#200 }" HITS2="${hits2#200 }"
check "setup snapshot: the page's tree is printed and the click's POST is listed with method and path" \
  'const j = JSON.parse(o("guarded.out")); j.aria_snapshot.includes("Sign in") && j.requests.some((r) => r.method === "POST" && r.path === "/api/login")'
check "setup snapshot runs under read_only: the POST never reached the app (the guard refused it)" \
  'E.HITS1 === E.HITS0 && o("guarded.err").includes("read_only_mutation_refused")'
check "control: plain selvedge snapshot in the same working tree lets the same POST through" 'Number(E.HITS2) === Number(E.HITS1) + 1'

finish
