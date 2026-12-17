#!/usr/bin/env bash
# test-setup-adapter.sh — pins `/selvedge:setup`'s Claude Code adapter and the planner's read of the
# app profile:
#   agents/scout.md      tools exactly Bash and Read; integer maxTurns and token_budget, the prompt
#                        (bytes / 4) within token_budget; its `## Workflow` runs `setup scan`, `setup
#                        snapshot`, `setup propose` in that order; `setup answer` and `setup apply`
#                        are named only under `## Never`; it never reads an env file, never asks the
#                        user, never edits anything under .selvedge/ and never applies a fix; it ends
#                        with a SELVEDGE_SETUP_RESULT block.
#   commands/setup.md    spawns the scout by `selvedge:<the agent's name>`; reads the questions from
#                        the session's proposal.json; asks on the main thread and records with `setup
#                        answer`; a can't-ask branch that prints the open questions and stops; `setup
#                        propose` again after the last answer; the only `setup apply` is `selvedge
#                        setup apply <session> --yes`, after an "Ask before writing" step.
#   lib/plan-planner.mjs .selvedge/profile.json present: the default planner's prompt ends with the
#                        `## App profile` block and a command planner gets its path in
#                        SELVEDGE_PROFILE; absent, over 64 KiB, not a JSON object or not a regular
#                        file (a symlink is not followed): the prompt is exactly the one without it
#                        and no SELVEDGE_PROFILE reaches the planner, even when the caller's
#                        environment had one.
#   prompts/planner.md   says the profile block is hints only; its pinned headings are still there.
#   README.md            names /selvedge:setup, the `setup` command, .selvedge/profile.json and
#                        SELVEDGE_PROFILE in both lists of the variables `plan` sets for its planner.
# Every arm turns red under its row of the brief's pin-mutation table.
#
# No browser, no model, no network, no server: `selvedge plan` runs with a PATH-stub `claude`
# (tests/fixtures/stub-claude.sh) and with a recording command planner written below, in temp git
# repos under a fresh temp HOME. Needs node (>= 18) and git; a missing one is a FAIL, never a skip.
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$TESTS_DIR/.." && pwd)"
CLI="$PLUGIN_DIR/bin/selvedge"
AGENT="$PLUGIN_DIR/agents/scout.md"
CMD="$PLUGIN_DIR/commands/setup.md"
PJ="$PLUGIN_DIR/.claude-plugin/plugin.json"
export PLANNER_MD="$PLUGIN_DIR/prompts/planner.md"
export README="$PLUGIN_DIR/README.md"

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "  ok   $1"; }
ko() { fail=$((fail + 1)); echo "  FAIL $1"; }
finish() { echo "test-setup-adapter: $pass passed, $fail failed"; [ "$fail" -eq 0 ]; exit $?; }

for tool in node git; do
  command -v "$tool" >/dev/null 2>&1 || { echo "  FAIL $tool is not on PATH (test-setup-adapter.sh needs it)"; echo "test-setup-adapter: 0 passed, 1 failed"; exit 1; }
done

TMP="$(mktemp -d "${TMPDIR:-/tmp}/selvedge-setup-adapter.XXXXXX")" || exit 1
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
export GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$TMP/o"
# Every variable an arm asserts the unset path of starts unset; arms that set one pass it explicitly.
unset SELVEDGE_PLANNER SELVEDGE_PLANNER_MODEL SELVEDGE_PLANNER_TOKEN_BUDGET SELVEDGE_SNAPSHOT_BUDGET \
  SELVEDGE_PLAYWRIGHT_MODULE SELVEDGE_RUN_DIR SELVEDGE_CRITERIA SELVEDGE_PLAN_OUT SELVEDGE_BIN \
  SELVEDGE_PLANNER_USAGE SELVEDGE_BASE SELVEDGE_PROFILE STUB_PLANNER_MODE STUB_PLANNER_LOG \
  STUB_PLANNER_NO_USAGE STUB_CLAUDE_MODE STUB_CLAUDE_SNAPSHOT_OUT NODE_PATH

for f in "$AGENT" "$CMD" "$PJ" "$PLANNER_MD" "$README"; do
  [ -f "$f" ] || { echo "  FAIL missing file: $f"; echo "test-setup-adapter: 0 passed, 1 failed"; exit 1; }
done

# fm <key> <file> — the value of <key> in the file's first `--- … ---` block (empty when absent).
# (The same reader test-adapter.sh has for agents/verifier.md; each test file stands alone.)
fm() {
  awk -v k="$1" '
    NR == 1 && $0 != "---" { exit }
    NR > 1 && $0 == "---" { exit }
    NR > 1 && index($0, k ":") == 1 { v = substr($0, length(k) + 2); sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v); print v; exit }
  ' "$2"
}

# workflow_cmds <file> — for each numbered item of the `## Workflow` section, the first backticked
# `selvedge setup <command>` on its first line (without "selvedge "), one per line.
workflow_cmds() {
  awk '
    /^## / { inwf = ($0 == "## Workflow"); next }
    inwf && /^[0-9]+\. / {
      if (match($0, /`selvedge setup [a-z]+/)) {
        s = substr($0, RSTART + 1, RLENGTH - 1); sub(/^selvedge /, "", s); print s
      } else print "(no selvedge command)"
    }
  ' "$1"
}

# section <heading> <file> — the lines of one `## <heading>` section (the heading line left out).
section() {
  awk -v h="## $1" '/^## / { on = ($0 == h); next } on' "$2"
}

# line_of <fixed text> <file> — the number of the first line holding the text ("" when none).
line_of() { grep -nF -- "$1" "$2" | head -n 1 | cut -d: -f1; }

echo "-- AC1 the scout's frontmatter"
tools="$(fm tools "$AGENT")"
norm="$(printf '%s\n' "$tools" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$' | sort | tr '\n' ' ')"
[ "$norm" = "Bash Read " ] && ok "tools is exactly Bash and Read ('$tools')" || ko "tools is '$tools', not exactly Bash, Read"
[ "$(fm name "$AGENT")" = "scout" ] && ok "name: scout" || ko "name is '$(fm name "$AGENT")', not scout"
[ "$(fm model "$AGENT")" = "inherit" ] && ok "model: inherit" || ko "model is '$(fm model "$AGENT")', not inherit"
mt="$(fm maxTurns "$AGENT")"
case "$mt" in ''|*[!0-9]*|0*) ko "maxTurns is not a positive integer: '$mt'" ;; *) ok "maxTurns is an integer ($mt)" ;; esac
tb="$(fm token_budget "$AGENT")"
bytes="$(wc -c < "$AGENT" | tr -d '[:space:]')"
measured=$((bytes / 4))
case "$tb" in
  ''|*[!0-9]*|0*) ko "token_budget is not a positive integer: '$tb'" ;;
  *) [ "$measured" -le "$tb" ] && ok "the prompt's measured size ($bytes bytes / 4 = $measured) is within token_budget ($tb)" \
       || ko "the prompt measures $measured tokens (bytes / 4), over token_budget $tb" ;;
esac

echo "-- AC1 the scout's workflow: scan, snapshot, propose, through selvedge setup only"
want="setup scan|(no selvedge command)|setup snapshot|(no selvedge command)|setup propose"
got="$(workflow_cmds "$AGENT" | paste -sd '|' -)"
[ "$got" = "$want" ] && ok "scout.md's Workflow runs: $want" || ko "scout.md's Workflow runs '$got', want '$want'"
snap="$(section Workflow "$AGENT" | grep -E '^[0-9]+\. `selvedge setup snapshot ' | head -n 1)"
grep -qF -- '`selvedge setup snapshot <url> --session <session>`' <<<"$snap" \
  && ok "the snapshot step is selvedge setup snapshot <url> --session <session> (the guarded, read-only view)" || ko "the snapshot step: '$snap'"
prop="$(section Workflow "$AGENT" | grep -E '^[0-9]+\. `selvedge setup propose ' | head -n 1)"
grep -qF -- '`selvedge setup propose <session>`' <<<"$prop" \
  && ok "the propose step is selvedge setup propose <session>" || ko "the propose step: '$prop'"
stray="$(awk '/^## / { never = ($0 == "## Never") } !never && /setup (apply|answer)/' "$AGENT")"
[ -z "$stray" ] && ok "setup answer and setup apply are named nowhere outside the Never section" || ko "outside ## Never the scout names: $stray"
grep -qF 'report.json' < <(section Workflow "$AGENT") && grep -qF 'needs_owner' < <(section Workflow "$AGENT") \
  && ok "the Workflow writes the session's report.json and ends on the needs_owner line" || ko "the Workflow names no report.json or no needs_owner line"

echo "-- AC1 / AC4 / AC14 the scout's prohibitions"
NEVER="$(section Never "$AGENT" | grep -E '^- Never ')"
grep -qF 'Never read, cat or print an env file' <<<"$NEVER" \
  && ok "a Never line forbids reading, cat-ing or printing an env file" || ko "no Never line forbids reading an env file"
grep -qE '^- Never ask the user' <<<"$NEVER" \
  && ok "a Never line forbids asking the user" || ko "no Never line forbids asking the user"
grep -qF 'Never run selvedge setup answer or selvedge setup apply' <<<"$NEVER" \
  && ok "a Never line names setup answer and setup apply" || ko "no Never line forbids selvedge setup answer and selvedge setup apply"
grep -qE 'never apply a suggestion or a fix yourself' < <(grep -F '.selvedge/' <<<"$NEVER") \
  && ok "a Never line forbids editing anything under .selvedge/ and applying a fix itself" || ko "no Never line covers .selvedge/ and applying a fix"
grep -qE '`curl`' <<<"$NEVER" \
  && ok "a Never line forbids looking at the app any other way than the setup snapshot" || ko "no Never line forbids curl / another browser"

echo "-- AC4 the scout returns the questions in a SELVEDGE_SETUP_RESULT block"
rep="$(section 'Your report' "$AGENT")"
{ grep -qx 'SELVEDGE_SETUP_RESULT' <<<"$rep" && grep -qE '^session: ' <<<"$rep" && grep -qE '^status: ' <<<"$rep" && grep -qF '[<id>]' <<<"$rep"; } \
  && ok "the report block is SELVEDGE_SETUP_RESULT with session:, status: and one line per open question" || ko "the report block: '$rep'"

echo "-- AC1 /selvedge:setup spawns the scout"
plugin="$(node -e 'process.stdout.write(String(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).name))' "$PJ" 2>/dev/null)"
named="$(grep -oE 'subagent_type: "[^"]*"' "$CMD" | sed 's/^subagent_type: "//; s/"$//' | sort -u)"
[ "$named" = "selvedge:scout" ] && [ "$named" = "$plugin:$(fm name "$AGENT")" ] \
  && ok "commands/setup.md spawns exactly subagent_type \"$named\" (the plugin's name and the agent's name)" \
  || ko "commands/setup.md names '$named'; the plugin and agent give '$plugin:$(fm name "$AGENT")'"

echo "-- AC4 the command reads the questions itself, asks on the main thread and records each answer"
grep -q 'yourself' < <(grep -F '<session>/proposal.json' "$CMD") && grep -qF "never the scout's" "$CMD" \
  && ok "the questions come from <session>/proposal.json, read by the command, never from the scout's prose" || ko "the command does not read the questions from proposal.json itself"
grep -qF 'The scout never asks' "$CMD" && grep -qF 'your question tool' "$CMD" \
  && ok "the command asks each setting question itself; the scout never asks" || ko "the command does not say it asks and the scout never does"
ans_ln="$(line_of '`selvedge setup answer <session> <id> ' "$CMD")"
[ -n "$ans_ln" ] && ok "each answer is recorded with selvedge setup answer <session> <id> <value> (line $ans_ln)" || ko "no selvedge setup answer <session> <id> line"

echo "-- AC13 the command's can't-ask branch"
cant="$(grep -F 'no way to ask (a non-interactive session, or no question tool)' "$CMD")"
cant_ln="$(line_of 'no way to ask (a non-interactive session, or no question tool)' "$CMD")"
if [ -n "$cant" ] && grep -qF 'write nothing' <<<"$cant" && grep -qF 'open questions' <<<"$cant" \
  && grep -qF '`setup: needs_owner (<n> questions)`' <<<"$cant" && grep -qE 'stop' <<<"$cant"; then
  ok "with no way to ask the command writes nothing, prints the open questions and the setup: needs_owner line, and stops"
else
  ko "the can't-ask branch: '$cant'"
fi

echo "-- AC5 / AC13 the command writes only through selvedge setup apply --yes, after asking"
ask_ln="$(line_of 'Ask before writing' "$CMD")"
apply_lines="$(grep -nF 'selvedge setup apply' "$CMD")"
apply_n="$(printf '%s' "$apply_lines" | grep -c .)"
apply_ln="$(printf '%s\n' "$apply_lines" | head -n 1 | cut -d: -f1)"
{ [ "$apply_n" = 1 ] && grep -qF '`selvedge setup apply <session> --yes`' <<<"$apply_lines"; } \
  && ok "the only selvedge setup apply the command runs is 'selvedge setup apply <session> --yes'" || ko "selvedge setup apply lines ($apply_n): $apply_lines"
if [ -n "$ask_ln" ] && [ -n "$apply_ln" ] && [ "$ask_ln" -lt "$apply_ln" ]; then
  ok "an 'Ask before writing' step (line $ask_ln) comes before selvedge setup apply (line $apply_ln)"
else
  ko "no 'Ask before writing' step before selvedge setup apply (ask line '${ask_ln}', apply line '${apply_ln}')"
fi
{ [ -n "$cant_ln" ] && [ -n "$apply_ln" ] && [ "$cant_ln" -lt "$apply_ln" ]; } \
  && ok "the can't-ask branch (line $cant_ln) stops before the apply step" || ko "the can't-ask branch is not before the apply step (lines '${cant_ln}', '${apply_ln}')"
prop_ln="$(grep -nF '`selvedge setup propose <session>`' "$CMD" | tail -n 1 | cut -d: -f1)"
{ [ -n "$prop_ln" ] && [ -n "$ans_ln" ] && [ -n "$apply_ln" ] && [ "$ans_ln" -lt "$prop_ln" ] && [ "$prop_ln" -lt "$apply_ln" ]; } \
  && ok "selvedge setup propose <session> runs again after the last answer and before apply (line $prop_ln)" \
  || ko "no selvedge setup propose between the answers and apply (answer '${ans_ln}', propose '${prop_ln}', apply '${apply_ln}')"
grep -qi 'never by default' "$CMD" && grep -q 'writes nothing' "$CMD" \
  && ok "writing is never on by default; any other answer writes nothing" || ko "the command does not say writing is off by default and that a no writes nothing"

# ---- the planner's read of .selvedge/profile.json -------------------------------------------------
# No app runs: `selvedge plan` with a stub planner never opens a page.
export AURL="http://localhost:4173"
newrepo() { mkdir -p "$1" && git -C "$1" init -q && printf '{"schema_version":1,"origins":["%s"]}\n' "$AURL" > "$1/selvedge.json"; }
R="$TMP/repo"; newrepo "$R"
printf -- '- The home page heading reads "Plain page"\n' | (cd "$R" && bash "$CLI" criteria from-text) > "$TMP/criteria.json" 2>/dev/null
[ -s "$TMP/criteria.json" ] && ok "setup: criteria from-text gives one criterion" || { ko "setup: no criteria.json"; finish; }
CRITERIA="$TMP/criteria.json"

# The default planner: a PATH stub that records its argv.
STUBBIN="$TMP/stubbin"; mkdir -p "$STUBBIN"
printf '#!/bin/sh\nexec bash "%s" "$@"\n' "$TESTS_DIR/fixtures/stub-claude.sh" > "$STUBBIN/claude"
chmod +x "$STUBBIN/claude"
export STUB_CLAUDE_ARGV="$TMP/claude-argv.json"

# The command planner: records whether SELVEDGE_PROFILE is set, its value and the file it names,
# then writes a plan the way the shared stub does (which is left as it is).
export REC="$TMP/rec"; mkdir -p "$REC"
cat > "$TMP/planner.sh" <<EOF
#!/usr/bin/env bash
rm -f "\$REC/profile-env" "\$REC/profile-copy"
if [ "\${SELVEDGE_PROFILE+set}" = set ]; then
  printf '%s' "\$SELVEDGE_PROFILE" > "\$REC/profile-env"
  cp "\$SELVEDGE_PROFILE" "\$REC/profile-copy" 2>/dev/null
  echo set > "\$REC/profile-state"
else
  echo unset > "\$REC/profile-state"
fi
exec bash "$TESTS_DIR/fixtures/stub-planner.sh"
EOF
PLANNER="SELVEDGE_PLANNER=bash $TMP/planner.sh"
CLAUDE_PATH="PATH=$STUBBIN:$PATH"

# run <label> <cwd> [<env args>…] -- <plan args>…  runs `selvedge plan` with `env <env args>` (BSD
# env: every `-u NAME` before any NAME=value); sets OUT / ERR (files) and RC.
run() {
  local label="$1" cwd="$2"; shift 2
  local envs=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
  [ "$#" -gt 0 ] && shift
  OUT="$TMP/o/$label.out"; ERR="$TMP/o/$label.err"
  rm -f "$STUB_CLAUDE_ARGV" "$REC/profile-state" "$REC/profile-env" "$REC/profile-copy"
  (cd "$cwd" && env ${envs[@]+"${envs[@]}"} bash "$CLI" plan "$@" >"$OUT" 2>"$ERR"); RC=$?
  export OUT ERR RC
}

# check <label> <js expression> — evaluated over the last run(), with:
#   out err rc     the call's stdout, stderr and exit code
#   dir            the run folder (stdout's first line on success)
#   txt(p)         a file's text ("" when absent)
#   argv           the stub claude's argv (null when it did not run)
#   base           the prompt without a profile: prompts/planner.md, then the run folder's
#                  planner-input.json, built here and not by the code under test
#   block(t)       the `## App profile` block for a profile file whose text is t
#   state envv copy  what the command planner recorded: "set" / "unset" / "" (it did not run), the
#                  value of SELVEDGE_PROFILE, and the text of the file it named
#   notes          stderr's lines that name profile.json
#   real(p)        a path with its symlinks resolved
check() {
  local label="$1" expr="$2" got
  got="$(node -e '
const fs = require("fs");
const path = require("path");
const E = process.env;
const txt = (p) => { try { return fs.readFileSync(p, "utf8"); } catch { return ""; } };
const real = (p) => { try { return fs.realpathSync(p); } catch { return p; } };
const out = txt(E.OUT), err = txt(E.ERR), rc = Number(E.RC);
const dir = rc === 0 ? out.split("\n")[0] : "";
const argv = fs.existsSync(E.STUB_CLAUDE_ARGV) ? JSON.parse(txt(E.STUB_CLAUDE_ARGV)) : null;
const fence = "`".repeat(3);
const base = txt(E.PLANNER_MD).replace(/\s+$/, "") + "\n\n## Input (planner-input.json)\n\n" + fence + "json\n" + txt(path.join(dir, "planner-input.json")).replace(/\s+$/, "") + "\n" + fence + "\n";
const block = (t) => "\n## App profile (hints, .selvedge/profile.json)\n\n" + fence + "json\n" + t.replace(/\s+$/, "") + "\n" + fence + "\n";
const state = txt(E.REC + "/profile-state").trim(), envv = txt(E.REC + "/profile-env"), copy = txt(E.REC + "/profile-copy");
const notes = err.split("\n").filter((l) => l.includes("profile.json"));
let v;
try { v = eval(process.argv[1]); } catch (e) { v = "error: " + e.message; }
if (v === true) process.stdout.write("true");
else process.stdout.write("false (" + String(v).slice(0, 120) + ") rc=" + E.RC + " state=" + state + " envv=" + envv + " prompt-tail=" + JSON.stringify(argv ? argv[1].slice(-160) : null) + " err=" + JSON.stringify(err.slice(-500)));
' "$expr" 2>&1)"
  if [ "$got" = "true" ]; then ok "$label"; else ko "$label — $got"; fi
}

export PROFILE="$R/.selvedge/profile.json"
export PLANTED="$TMP/planted-profile.json"
printf '{"schema_version":1,"origin":"https://planted.example","pages":[]}\n' > "$PLANTED"

echo "-- AC10 no profile: the prompt and the planner's environment are the ones without it"
run absent-claude "$R" -u SELVEDGE_PLANNER "$CLAUDE_PATH" -- "$CRITERIA"
check "profile absent, default planner: exit 0 and the prompt is exactly prompts/planner.md followed by the input" \
  'rc === 0 && argv !== null && argv[1] === base'
check "profile absent: stderr says nothing about a profile" 'notes.length === 0'
run absent-cmd "$R" "$PLANNER" -- "$CRITERIA"
check "profile absent, command planner: exit 0 and no SELVEDGE_PROFILE in its environment" 'rc === 0 && state === "unset"'
run absent-planted "$R" "$PLANNER" "SELVEDGE_PROFILE=$PLANTED" -- "$CRITERIA"
check "profile absent and SELVEDGE_PROFILE set by the caller: the planner still gets no SELVEDGE_PROFILE" 'rc === 0 && state === "unset"'

echo "-- AC10 a profile: the default planner's prompt ends with the block, a command planner gets the path"
mkdir -p "$R/.selvedge"
cat > "$PROFILE" <<EOF
{
  "schema_version": 1,
  "generated_at": "2026-12-17T00:00:00.000Z",
  "origin": "$AURL",
  "pages": [{"path": "/cart", "shows": "form", "evidence": "snapshot of /cart"}],
  "api_calls": [{"method": "POST", "path": "/api/login", "after": "click Submit"}],
  "sign_in": {"page": "/login", "marker": null}
}
EOF
run present-claude "$R" -u SELVEDGE_PLANNER "$CLAUDE_PATH" -- "$CRITERIA"
check "profile present, default planner: the prompt is the one without it, then the ## App profile block holding the file's JSON, last" \
  'const t = txt(E.PROFILE); rc === 0 && argv !== null && argv[1] === base + block(t) && argv[1].endsWith(block(t)) && JSON.stringify(JSON.parse(/\n```json\n([\s\S]*)\n```\n$/.exec(argv[1].slice(base.length))[1])) === JSON.stringify(JSON.parse(t))'
check "profile present, default planner: --allowedTools is still the last flag with its two values (the profile adds no tool)" \
  'const k = argv.indexOf("--allowedTools"); k === argv.length - 3 && argv.filter((x) => /^--allowed-?tools$/i.test(x)).length === 1'
check "profile present: stderr says nothing about a profile" 'notes.length === 0'
run present-cmd "$R" "$PLANNER" -- "$CRITERIA"
check "profile present, command planner: SELVEDGE_PROFILE is the path of .selvedge/profile.json at the repo root, and the file is readable there" \
  'rc === 0 && state === "set" && real(envv) === real(E.PROFILE) && copy === txt(E.PROFILE)'
run present-planted "$R" "$PLANNER" "SELVEDGE_PROFILE=$PLANTED" -- "$CRITERIA"
check "profile present and SELVEDGE_PROFILE set by the caller: the planner gets the repo's file, never the caller's path" \
  'rc === 0 && state === "set" && real(envv) === real(E.PROFILE) && real(envv) !== real(E.PLANTED)'

echo "-- AC10 a profile over 64 KiB, or one that is not a JSON object, is treated as absent"
node -e 'require("fs").writeFileSync(process.argv[1], JSON.stringify({ schema_version: 1, pages: [], pad: "x".repeat(70 * 1024) }) + "\n")' "$PROFILE"
run big-claude "$R" -u SELVEDGE_PLANNER "$CLAUDE_PATH" -- "$CRITERIA"
check "a 70 KiB profile (a valid JSON object), default planner: exit 0, the prompt is exactly the one without it" \
  'rc === 0 && argv !== null && argv[1] === base'
check "a 70 KiB profile: one stderr line says it is over 65536 bytes; never planner_failed" \
  'notes.length === 1 && notes[0].includes("is over 65536 bytes") && !err.includes("planner_failed")'
run big-cmd "$R" "$PLANNER" "SELVEDGE_PROFILE=$PLANTED" -- "$CRITERIA"
check "a 70 KiB profile, command planner: no SELVEDGE_PROFILE (not the file, not the caller's path)" 'rc === 0 && state === "unset"'
node -e 'require("fs").writeFileSync(process.argv[1], JSON.stringify({ schema_version: 1, pages: [], pad: "x".repeat(60 * 1024) }) + "\n")' "$PROFILE"
run under-cmd "$R" "$PLANNER" -- "$CRITERIA"
check "control: a 60 KiB profile is handed over (the limit is 64 KiB, not smaller)" 'rc === 0 && state === "set" && notes.length === 0'
printf '[{"path":"/cart"}]\n' > "$PROFILE"
run array-claude "$R" -u SELVEDGE_PLANNER "$CLAUDE_PATH" -- "$CRITERIA"
check "a profile that is a JSON array: exit 0, the prompt is the one without it, one stderr line says it is not a JSON object" \
  'rc === 0 && argv !== null && argv[1] === base && notes.length === 1 && notes[0].includes("is not a JSON object")'
printf '{"pages": [broken SECRET-LOOKING-TEXT\n' > "$PROFILE"
run broken-cmd "$R" "$PLANNER" -- "$CRITERIA"
check "a profile that is not JSON: exit 0, no SELVEDGE_PROFILE, one stderr line that quotes nothing of the file" \
  'rc === 0 && state === "unset" && notes.length === 1 && notes[0].includes("is not a JSON object") && !err.includes("SECRET-LOOKING-TEXT")'
rm -f "$PROFILE"; mkdir "$PROFILE"
run dir-cmd "$R" "$PLANNER" -- "$CRITERIA"
check "a profile.json that is a folder: exit 0, no SELVEDGE_PROFILE, one stderr line" 'rc === 0 && state === "unset" && notes.length === 1 && notes[0].includes("is not a regular file")'
rmdir "$PROFILE"
ln -s "$PLANTED" "$PROFILE"
run link-cmd "$R" "$PLANNER" -- "$CRITERIA"
check "a profile.json that is a symlink to a file outside the repo is not followed: exit 0, no SELVEDGE_PROFILE, one stderr line" \
  'rc === 0 && state === "unset" && notes.length === 1 && notes[0].includes("is not a regular file")'
run link-claude "$R" -u SELVEDGE_PLANNER "$CLAUDE_PATH" -- "$CRITERIA"
check "a symlinked profile.json, default planner: the prompt is exactly the one without it (the link's target is not in it)" \
  'rc === 0 && argv !== null && argv[1] === base && !argv[1].includes("planted.example")'
rm -f "$PROFILE"
: > "$PROFILE"
run empty-cmd "$R" "$PLANNER" -- "$CRITERIA"
check "an empty profile.json: exit 0, no SELVEDGE_PROFILE, one stderr line" 'rc === 0 && state === "unset" && notes.length === 1 && notes[0].includes("is not a JSON object")'
rm -f "$PROFILE"

echo "-- AC10 prompts/planner.md says the profile is hints only"
check "planner.md keeps ## Your input, ## Steps and ## The rules the lint enforces, and has one section on the profile block: hints only, never an origin, a locator from a snapshot" \
  'const md = txt(E.PLANNER_MD); const m = /^## The app profile[^\n]*\n([\s\S]*?)(?=^## )/m.exec(md); ["## Your input\n", "## Steps\n", "## The rules the lint enforces\n"].every((h) => md.includes("\n" + h)) && m !== null && m[1].includes("## App profile (hints, .selvedge/profile.json)") && /hints only/.test(m[1]) && /never\s+adds an origin/.test(m[1]) && /locator still comes from a snapshot/.test(m[1])'

echo "-- AC16 the README documents /selvedge:setup, the setup commands, the profile and SELVEDGE_PROFILE"
check "the ## CLI block lists selvedge setup, and the Node sentence names the setup command" \
  'const md = txt(E.README); const m = /^## CLI\n([\s\S]*?)(?=^## )/m.exec(md); m !== null && /^selvedge setup <scan\|snapshot\|answer\|propose\|apply>/m.test(m[1]) && /\*\*The `env`,[^*]*`setup`[^*]*commands need Node\.js >= 18/.test(m[1])'
check "the README has a /selvedge:setup section and a setup commands section naming every setup command, .selvedge/profile.json and needs_owner" \
  'const md = txt(E.README); /^## `\/selvedge:setup`/m.test(md) && /^## `setup` commands$/m.test(md) && ["selvedge setup scan", "selvedge setup snapshot", "selvedge setup answer", "selvedge setup propose", "selvedge setup apply <session> --yes", ".selvedge/profile.json", "setup: needs_owner (<n> questions)"].every((s) => md.includes(s))'
check "SELVEDGE_PROFILE is in both lists of the variables plan sets for its planner (the plan section and Environment variables)" \
  'const md = txt(E.README); const sec = (h) => { const m = new RegExp("^## " + h + "[^\\n]*\\n([\\s\\S]*?)(?=^## |(?![\\s\\S]))", "m").exec(md); return m ? m[1] : ""; }; const plan = sec("`plan`"); const envs = sec("Environment variables"); /^- `SELVEDGE_PLANNER`, when set,(?:(?!\n- )[\s\S])*?\$SELVEDGE_PROFILE/m.test(plan) && /^- \*\*The app profile\*\*(?:(?!\n- )[\s\S])*?## App profile \(hints,\s+\.selvedge\/profile\.json\)/m.test(plan) && /^- `SELVEDGE_CRITERIA`,[^\n]*`SELVEDGE_PROFILE`[\s\S]*?set by\s+`plan`/m.test(envs)'
check "the README states the honest limit: the scout has a shell, so the two rules are instructions and tests, not a sandbox" \
  'const md = txt(E.README); const m = /^## `\/selvedge:setup`[^\n]*\n([\s\S]*?)(?=^## )/m.exec(md); m !== null && /Honest limit/.test(m[1]) && /not\s+a\s+sandbox/.test(m[1]) && /could\s+run\s+`setup answer`\s+itself/.test(m[1]) && /can\s+read\s+any\s+file\s+you\s+can/.test(m[1])'

finish
