#!/usr/bin/env bash
# test-build-capabilities.sh — self-tests for build-capabilities.sh, the generator of
# loomwright/capabilities.json (the published capability contract, docs/CAPABILITIES_CONTRACT.md).
#
# Static only: reads the real plugin tree, writes into a mktemp dir, no network, no gh.
#   (D)   determinism: two runs are byte-identical; a fixture copy (different --root) gives the same bytes
#   (C)   the committed capabilities.json is current (--check exits 0 on the real tree)
#   (S)   top-level schema: types + plugin_version == plugin.json .version + host_switch an object
#         {env, state_dir_env, effect} + every hooks[] entry has a string host_mode
#   (N)   one entry per source (agents/*.md, commands/*.md, skills/*/SKILL.md, hooks.json leaves), no
#         duplicate names — expected counts derived from the source dirs NOW, never hard-coded
#   (A)   agents: runtime_agent_type derived + matches the probe fixture; tools = tools - disallowedTools;
#         model verbatim; result_block / result_blocks pins (template AND emission-verb rule; audited
#         consumption mentions are not emissions)
#   (R)   result_schemas: version pins, a decorated heading's normalised name, exclusions, null versions
#   (H)   hooks: blocking only on the guard leaves; StopFailure writes pinned; no /dev/null or &N target;
#         the four audited scripts non-empty; unknown only where audited unknown
#   (HM)  host mode: host_switch env names exact AND read by scripts/host-mode.sh (grep, with a rename
#         control); effect names the redirects and skips classes; the real contract has no unknown
#         host_mode; spot pins; a HOOKS.md class edit
#         reaches the output and trips --check (mutation control); fail-CLOSED source controls
#   (U)   a hook script with no audit entry => writes ["unknown"] and host_mode "unknown"
#   (P)   fail-CLOSED hook parser: every script-path spelling, write construct (&>, >|, >&word, tee, cp,
#         sed -i, bash -c, rm, exec N>, dd, install, ln) and unmodelled construct (backticks, >(...), >>&,
#         heredoc) => ["unknown"] or the literal target, never a silent []; real fd dups stay non-writes;
#         blocking is decided by a TRAILING `|| true` only
#   (F)   fail-CLOSED agent / schema parsing: absent tools => null (inherits all), an unparseable tools
#         key, an unindexed *_RESULT emission (template or EMIT verb), a stale NOT_EMITTED audit entry, or a
#         schema_version in an unparsed form => exit 1; emission-vs-consumption control on a fixture
#   (X)   fail-CLOSED: the index naming a different current schema_version than the split file => exit 1
#   (CD)  command detail pins: the exclusive set, /automate outward, /backlog per-mode effect_by, sorted
#         subcommands, no effect_by above effect, empty flags/effect_by published as []/{}; host_limits
#         (only /automate's --auto-merge/--merge-parked pinned; a newly declared pinned flag reaches it);
#         host_limit, the whole command as an entry point (the full map: /automate never_from_host,
#         every other command null — /autonomous and /supervisor never merge)
#   (CF)  command frontmatter fails CLOSED — one mutant of the real tree per path (missing/off-enum key,
#         non-list needs, bad needs entry, undocumented flag/subcommand, undeclared or too-high effect_by);
#         a flag documented only in a split part is accepted
#   (RG)  registry pins: merge never_from_host, --force-unlock and guard restore manual_only, the
#         follow-up signal, report versions, reports[] == the registry; machine-load really records no version
#   (RF)  registry fails CLOSED — one mutant of docs/host-surfaces.json per path (missing script, unknown
#         arg, version mismatch both ways, absent field path, unknown command/action, undeclared arg, a
#         kernel-limit marker dropped, duplicate id, no refusal, a slow report not background, no registry;
#         a prefix-only arg, --merge-parked / outward not gated, a misplaced {answer} or value-taking flag,
#         an out-of-order or value-as-parent field path, a signal type the sample or its op contradicts,
#         an answer value the script never accepts, a referenced report with no sample)
#   (RS)  shapes + the ONE pin rule: a placeholder or option in args[0], a free-text answer outside a
#         value-taking flag's slot, a token holding a space/comma/`=`, a non-flag requires entry, a `..`
#         script path, any run of automate-next-step.sh or guard-arm.sh, a signal resolving to a script
#         (merge, restore, force-unlock, any), to a never_from_host or manual_only action, or passing
#         --auto-merge / --merge-parked, a report carrying a pin or --confirm; run-lock.sh pinned as an
#         entry point (a host-pressable `release --owner {answer}` with no --force-unlock and a report
#         running `release` refused; a `status` action stays accepted — positive control); a signal to
#         /automate --resume refused by its host_limit even with automate.md mutated to exclusive: false
#   (M)   mutation control: delete an agent in a fixture copy => mutant VALID (non-empty, differs) and
#         --check exits 1 with exactly ONE line telling the developer what to run
#   (O)   --check composes with --out FILE: compares against FILE (match => 0; differ => 1, ONE line),
#         and writes nothing
#   (Z)   usage: an unknown argument => exit 2
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
SUT="$HERE/build-capabilities.sh"
COMMITTED="$PLUGIN/capabilities.json"
[ -f "$SUT" ] || { echo "test-build-capabilities: $SUT not found" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "test-build-capabilities: jq required" >&2; exit 1; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/test-build-capabilities.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
no() { fail=$((fail + 1)); echo "FAIL $1"; }
# q JQ [jq-options...] — evaluate a jq expression against the freshly generated contract.
q() { local e="$1"; shift; jq -r "$@" "$e" "$tmp/a.json"; }

# fixture_copy DIR — the sources the generator reads, copied out of the real plugin tree.
fixture_copy() {
  mkdir -p "$1/docs" "$1/scripts"
  cp -R "$PLUGIN/.claude-plugin" "$PLUGIN/agents" "$PLUGIN/commands" "$PLUGIN/skills" "$PLUGIN/hooks" "$1/"
  cp "$PLUGIN/docs/RESULT_SCHEMAS.md" "$PLUGIN/docs/HOOKS.md" "$1/docs/"
  cp -R "$PLUGIN/docs/result-schemas" "$PLUGIN/docs/command-parts" "$1/docs/"
  cp "$PLUGIN/docs/host-surfaces.json" "$1/docs/"; cp -R "$PLUGIN/docs/host-surfaces-samples" "$1/docs/"
  # the registry's scripts, their <stem>.d/ dirs and emitters (the generator greps them)
  local p
  for p in $(jq -r '[(.reports[] | .script, .emitter), (.actions[] | .script)] | unique | .[]' \
             "$PLUGIN/docs/host-surfaces.json"); do
    mkdir -p "$1/$(dirname "$p")"; cp "$PLUGIN/$p" "$1/$p"
    [ ! -d "$PLUGIN/${p%.*}.d" ] || { rm -rf "$1/${p%.*}.d"; cp -R "$PLUGIN/${p%.*}.d" "$1/${p%.*}.d"; }
  done
  cp "$COMMITTED" "$1/capabilities.json"
}
# fx_fails NAME DIR PATTERN — the generator on fixture DIR exits 1 with ONE stderr line matching PATTERN.
fx_fails() {
  local rc lines
  bash "$SUT" --root "$2" --out "$2.out.json" 2>"$2.err" >/dev/null; rc=$?
  lines="$(wc -l < "$2.err" | tr -d ' ')"
  if [ "$rc" -eq 1 ] && [ "$lines" = 1 ] && grep -qE -- "$3" "$2.err"; then ok "$1"
  else no "$1 (rc=$rc lines=$lines err=$(head -c 300 "$2.err"))"; fi
}
# fm_mutant DIR FILE SED — copy the fixture, apply SED to commands/FILE; fails the test if nothing changed.
fm_mutant() {
  fixture_copy "$1"
  sed -E "$3" "$PLUGIN/commands/$2" > "$1/commands/$2"
  cmp -s "$PLUGIN/commands/$2" "$1/commands/$2" && { no "mutant $1 invalid: the sed changed nothing"; return 1; }
  return 0
}
# reg_mutant DIR JQ — copy the fixture, rewrite its registry with JQ; fails the test if nothing changed.
reg_mutant() {
  fixture_copy "$1"
  jq "$2" "$PLUGIN/docs/host-surfaces.json" > "$1/docs/host-surfaces.json"
  cmp -s <(jq -S . "$PLUGIN/docs/host-surfaces.json") <(jq -S . "$1/docs/host-surfaces.json") \
    && { no "mutant $1 invalid: the jq changed nothing"; return 1; }
  return 0
}

# (D)
bash "$SUT" --out "$tmp/a.json"; rc1=$?
bash "$SUT" --out "$tmp/b.json"; rc2=$?
if [ "$rc1" -eq 0 ] && [ "$rc2" -eq 0 ] && [ -s "$tmp/a.json" ] && cmp -s "$tmp/a.json" "$tmp/b.json"; then
  ok "(D) two runs on an unchanged tree are byte-identical"
else no "(D) rc=$rc1/$rc2 or outputs differ"; fi
fixture_copy "$tmp/fx"
bash "$SUT" --root "$tmp/fx" --out "$tmp/fx.json"
if cmp -s "$tmp/a.json" "$tmp/fx.json"; then ok "(D) a fixture copy at another --root yields the same bytes (no root-dependent value)"
else no "(D) output depends on --root"; fi
if grep -qF "$PLUGIN" "$tmp/a.json" || grep -qF "$tmp" "$tmp/fx.json"; then no "(D) an absolute path leaked into the output"
else ok "(D) no absolute path in the output"; fi

# (C)
if bash "$SUT" --check 2>"$tmp/c.err"; then ok "(C) committed capabilities.json is current (--check exits 0)"
else no "(C) committed capabilities.json is stale: $(cat "$tmp/c.err")"; fi

# (S)
want_version="$(jq -r .version "$PLUGIN/.claude-plugin/plugin.json")"
# The per-agent (S) predicate, shared with the tools-less (F) fixture below: tools is string[] | null
# (null = no tools key, the agent inherits every tool), so a tools-less agent is valid.
S_AGENT='(.name|type=="string") and (.runtime_agent_type|type=="string")
         and (.model == null or (.model|type=="string")) and (.tools == null or (.tools|type=="array"))
         and (.result_block == null or (.result_block|type=="string")) and (.result_blocks|type=="array")'
if jq -e --arg v "$want_version" '
    (.contract_schema_version | type == "number" and . == floor)
    and .plugin_version == $v and (.plugin_version | type == "string")
    and (.host_switch | type == "object" and (keys == ["effect", "env", "state_dir_env"])
         and all(.[]; type == "string" and length > 0))
    and ([.agents, .commands, .skills, .result_schemas, .hooks] | all(type == "array"))
    and (.agents | all('"$S_AGENT"'))
    and (.commands | all((.name|type=="string") and (.description == null or (.description|type=="string"))
         and (.effect | IN("read", "local-write", "outward")) and (.exclusive|type=="boolean")
         and ([.needs, .subcommands, .flags] | all(type == "array" and all(.[]; type == "string")))
         and (.effect_by|type=="object")))
    and ([.reports, .actions, .signals] | all(type == "array" and length > 0))
    and (.skills | all(.name|type=="string"))
    and (.result_schemas | all((.name|type=="string") and (.schema_version == null or (.schema_version|type=="number"))))
    and (.hooks | all((.event|type=="string") and (.matcher == null or (.matcher|type=="string"))
         and (.script == null or (.script|type=="string")) and (.scripts|type=="array")
         and (.blocking|type=="boolean") and (.writes|type=="array") and (.host_mode|type=="string")))' "$tmp/a.json" >/dev/null; then
  ok "(S) top-level fields and per-entry field types match the documented schema; plugin_version == plugin.json"
else no "(S) schema/type check failed"; fi

# (N) — expected counts derived from the source tree at test time.
n_agents="$(ls "$PLUGIN"/agents/*.md | wc -l | tr -d ' ')"
n_commands="$(ls "$PLUGIN"/commands/*.md | wc -l | tr -d ' ')"
n_skills="$(ls "$PLUGIN"/skills/*/SKILL.md | wc -l | tr -d ' ')"
n_leaves="$(jq '[.hooks[][] | .hooks[]] | length' "$PLUGIN/hooks/hooks.json")"
for pair in "agents:$n_agents" "commands:$n_commands" "skills:$n_skills" "hooks:$n_leaves"; do
  k="${pair%%:*}"; want="${pair#*:}"
  got="$(q ".$k | length")"
  if [ "$want" -gt 0 ] && [ "$got" = "$want" ]; then ok "(N) $k[]: one entry per source ($got)"
  else no "(N) $k[]: got $got entries, sources say $want"; fi
done
for k in agents commands skills result_schemas; do
  d="$(q "[.$k[].name] | (length - (unique | length))")"
  if [ "$d" = 0 ]; then ok "(N) $k[]: no duplicate names"; else no "(N) $k[]: $d duplicate name(s)"; fi
done
want_stems="$(cd "$PLUGIN/commands" && ls *.md | sed 's/\.md$//' | env LC_ALL=C sort)"
if [ "$(q '.commands[].name' | env LC_ALL=C sort)" = "$want_stems" ]; then ok "(N) commands[] names are exactly the command file stems"
else no "(N) commands[] names differ from the command file stems"; fi

# (A)
plugin_name="$(jq -r .name "$PLUGIN/.claude-plugin/plugin.json")"
if [ "$(q '[.agents[] | select(.runtime_agent_type != ($p + ":" + .name))] | length' --arg p "$plugin_name")" = 0 ]; then
  ok "(A) every runtime_agent_type is <plugin.json name>:<frontmatter name>"
else no "(A) runtime_agent_type is not derived as <plugin name>:<frontmatter name>"; fi
observed="$(jq -r .agent_type_observed "$PLUGIN/scripts/fixtures/subagentstop-decision-shape-probe.json")"
if [ -n "$observed" ] && [ "$(q '.agents[] | select(.name == "loomwright:worker") | .runtime_agent_type')" = "$observed" ]; then
  ok "(A) worker runtime_agent_type equals the probe fixture's agent_type_observed ($observed)"
else no "(A) worker runtime_agent_type != probe fixture '$observed'"; fi
# plan-reviewer's disallowedTools names NotebookEdit, which its tools list does not carry.
if [ "$(q '.agents[] | select(.name == "loomwright:plan-reviewer") | .tools | join(",")')" = "Glob,Grep,Read" ]; then
  ok "(A) tools = tools - disallowedTools (a disallowed name absent from tools is ignored)"
else no "(A) plan-reviewer tools = $(q '.agents[] | select(.name == "loomwright:plan-reviewer") | .tools | join(",")')"; fi
if [ "$(q '.agents[] | select(.name == "loomwright:context-keeper") | .model')" = haiku ] \
   && [ "$(q '.agents[] | select(.name == "loomwright:worker") | .model')" = inherit ]; then
  ok "(A) model is the frontmatter value verbatim"
else no "(A) model not verbatim"; fi
for pin in worker:WORKER_RESULT code-reviewer:CODE_REVIEW_RESULT plan-reviewer:PLAN_REVIEW_RESULT \
           launch-pad-runner:LAUNCH_PAD_RESULT supervisor-runner:SUPERVISOR_RESULT \
           execute-manager:EXECUTE_RESULT; do
  a="loomwright:${pin%%:*}"; want="${pin#*:}"
  got="$(q '.agents[] | select(.name == $a) | .result_block' --arg a "$a")"
  if [ "$got" = "$want" ]; then ok "(A) $a result_block = $want"; else no "(A) $a result_block = $got, want $want"; fi
done
if [ "$(q '.agents[] | select(.name == "loomwright:execute-manager") | .result_blocks | join(",")')" = "EXECUTE_CHECKPOINT,EXECUTE_RESULT" ]; then
  ok "(A) a multi-block agent lists every emitted block in result_blocks[] (execute-manager: EXECUTE_CHECKPOINT + EXECUTE_RESULT)"
else no "(A) execute-manager result_blocks = $(q '.agents[] | select(.name == "loomwright:execute-manager") | .result_blocks' -c), want [EXECUTE_CHECKPOINT,EXECUTE_RESULT]"; fi
# Consumption is not emission: launch-pad's child spawn prompt says "Output a PLAN_REVIEW_RESULT block",
# supervisor's completion tail "emit[s] a session_end event" into the log — neither is listed.
if [ "$(q '.agents[] | select(.name == "loomwright:launch-pad-runner") | .result_blocks | join(",")')" = LAUNCH_PAD_RESULT ] \
   && [ "$(q '.agents[] | select(.name == "loomwright:supervisor-runner") | .result_blocks | join(",")')" = SUPERVISOR_RESULT ]; then
  ok "(A) an audited consumption mention (child spawn prompt / log event) is not listed as an emission"
else no "(A) launch-pad-runner / supervisor-runner result_blocks include a consumed block"; fi
if [ "$(q '[.agents[] | select((.result_blocks | length) == 0 and .result_block != null)] | length')" = 0 ]; then
  ok "(A) no result_block without a result_blocks[] entry"
else no "(A) result_block set with empty result_blocks[]"; fi

# (R)
for pin in WORKER_RESULT:2 CODE_REVIEW_RESULT:3 REVIEW_HEAL_RESULT:2 LAUNCH_PAD_RESULT:1 session_end:null EVAL_RESULT:1 PRODUCT_CONTEXT:null; do
  n="${pin%%:*}"; want="${pin#*:}"
  got="$(jq -r --arg n "$n" '[.result_schemas[] | select(.name == $n)] | if length == 1 then (.[0].schema_version | tostring) else "absent" end' "$tmp/a.json")"
  if [ "$got" = "$want" ]; then ok "(R) $n schema_version = $want"; else no "(R) $n schema_version = $got, want $want"; fi
done
bad="$(jq -r '[.result_schemas[].name | select(test("^(Schema|Validation|Cited)( |_)?") or test(" "))] | join(",")' "$tmp/a.json")"
if [ -z "$bad" ]; then ok "(R) Schema Versioning / Validation Location / Cited sub-section anchors are not schemas"
else no "(R) non-schema heading(s) listed: $bad"; fi

# (H)
blk="$(q '[.hooks[] | select(.blocking) | .script] | unique | join(",")')"
nblk="$(q '[.hooks[] | select(.blocking)] | length')"
want_nblk="$(jq '[.hooks[][] | .hooks[] | select(.type == "command" and (.command | test("\\|\\|[ \\t]*true[ \\t]*$") | not))] | length' "$PLUGIN/hooks/hooks.json")"
if [ "$blk" = "scripts/guard-backstop.sh,scripts/guard-finalize-publish.sh,scripts/guard-test-integrity.sh" ] && [ "$nblk" = "$want_nblk" ] && [ "$nblk" -gt 0 ]; then
  ok "(H) blocking only on command leaves without || true (the guard-test-integrity + guard-finalize-publish + guard-backstop leaves, $nblk)"
else no "(H) blocking=[$blk] n=$nblk want=$want_nblk"; fi
el_writes="$(q '[.hooks[] | select(.scripts == ["scripts/emit-lifecycle.sh"] and .event == "PostToolUse")][0].writes')"
sf_want="$(jq -c --argjson el "$el_writes" -n '($el + [".supervisor/logs/failures.log"]) | unique')"
sf_got="$(q '[.hooks[] | select(.event == "StopFailure")] | if length == 1 then .[0].writes else "count" end' | jq -c .)"
if [ "$sf_got" = "$sf_want" ] && [ "$(jq 'length' <<<"$el_writes")" -gt 0 ]; then
  ok "(H) StopFailure writes = .supervisor/logs/failures.log ∪ emit-lifecycle.sh's audited writes"
else no "(H) StopFailure writes=$sf_got want=$sf_want"; fi
if [ "$(q '[.hooks[].writes[] | select(test("/dev/null") or startswith("&"))] | length')" = 0 ]; then
  ok "(H) no hooks[] entry lists /dev/null or an &N target"
else no "(H) a /dev/null or fd target leaked into writes[]"; fi
for s in set-otel-resource-attrs.sh emit-lifecycle.sh emit-token-ledger.sh stamp-requirement-status.sh; do
  r="$(jq -r --arg s "scripts/$s" '[.hooks[] | select(.scripts | index($s))] | if length == 0 then "absent" else (map(.writes | (length > 0 and (index("unknown") | not))) | all | tostring) end' "$tmp/a.json")"
  if [ "$r" = true ]; then ok "(H) every leaf running $s has a non-empty, audited writes[]"
  else no "(H) $s: $r"; fi
done
unk="$(q '[.hooks[] | select(.writes == ["unknown"]) | .scripts[]] | unique | join(",")')"
if [ "$unk" = "scripts/hook-dispatch-on-pr-create.sh" ]; then
  ok "(H) every hook script has an audit entry (the only unknown is the audited-unknown detached dispatcher)"
else no "(H) unknown writes on: $unk"; fi
if [ "$(q '[.hooks[] | select(.type == "prompt") | select(.script != null or .scripts != [] or .writes != [])] | length')" = 0 ]; then
  ok "(H) a prompt leaf has script null, scripts [], writes []"
else no "(H) prompt leaf shape wrong"; fi

# (HM) — host mode. host_switch names the switch + state-dir variables; hooks[].host_mode is derived from
# docs/HOOKS.md §"Host mode". Leaves are selected by event / type / script name only.
hm_src="$PLUGIN/scripts/host-mode.sh"
reads_var() { # reads_var FILE NAME — FILE reads $NAME as a `${NAME:-` default or a quoted "$NAME"
  [ -n "$2" ] && grep -qF -e "\${$2:-" -e "\"\$$2\"" "$1"
}
if [ "$(q '.host_switch.env')" = LOOMWRIGHT_HOST_MODE ] && [ "$(q '.host_switch.state_dir_env')" = LOOMWRIGHT_HOST_STATE_DIR ] \
   && [ -n "$(q '.host_switch.effect')" ]; then
  ok "(HM) host_switch = {env: LOOMWRIGHT_HOST_MODE, state_dir_env: LOOMWRIGHT_HOST_STATE_DIR, effect: <non-empty>}"
else no "(HM) host_switch = $(q '.host_switch' -c)"; fi
# effect summarises docs/HOOKS.md §"Host mode"'s classes, so it names both writing class words (whole words:
# `skipped` is not `skips`) — a redirects-only sentence would say a skips-class hook writes to the state dir.
if [ "$(q '.host_switch.effect | test("\\bredirects\\b") and test("\\bskips\\b")')" = true ]; then
  ok "(HM) host_switch.effect names both HOOKS.md host-mode class words: redirects and skips"
else no "(HM) host_switch.effect does not name both class words redirects and skips: $(q '.host_switch.effect')"; fi
for k in env state_dir_env; do
  n="$(q ".host_switch.$k")"
  if [ -f "$hm_src" ] && reads_var "$hm_src" "$n"; then ok "(HM) host_switch.$k ($n) is actually read by scripts/host-mode.sh"
  else no "(HM) host_switch.$k '$n' is not read by scripts/host-mode.sh (renamed there?)"; fi
done
# Control: the grep is not vacuous — the same check on a copy with the variable renamed fails.
n="$(q '.host_switch.state_dir_env')"
sed "s/$n/LOOMWRIGHT_RENAMED_DIR/g" "$hm_src" > "$tmp/host-mode-renamed.sh"
if [ -s "$tmp/host-mode-renamed.sh" ] && ! cmp -s "$hm_src" "$tmp/host-mode-renamed.sh" && bash -n "$tmp/host-mode-renamed.sh" \
   && ! reads_var "$tmp/host-mode-renamed.sh" "$n"; then
  ok "(HM) control: a host-mode.sh with the state-dir variable renamed fails the read check"
else no "(HM) control: the rename mutant is invalid or still passes the read check"; fi
NO_UNKNOWN='[.hooks[] | select(.host_mode as $m | ["redirects", "skips", "unaffected"] | index([$m]) | not)] | length'
if [ "$(q "$NO_UNKNOWN")" = 0 ] && [ "$(q '.hooks | length')" -gt 0 ]; then
  ok "(HM) every hooks[] entry of the real contract has host_mode redirects|skips|unaffected (no unknown — a new hook script needs a docs/HOOKS.md row)"
else no "(HM) unclassified leaves: $(q '[.hooks[] | select(.host_mode == "unknown" or (.host_mode | type) != "string") | .source] | join(",")')"; fi
# hm_pin <label> <jq selector over .hooks[]> <want> — every selected leaf (>= 1) has host_mode <want>
hm_pin() {
  local got; got="$(q "[.hooks[] | select($2) | .host_mode] | if length == 0 then \"none\" else unique | join(\",\") end")"
  if [ "$got" = "$3" ]; then ok "(HM) $1 => $3"; else no "(HM) $1: got $got want $3"; fi
}
hm_pin "the set-otel-resource-attrs.sh leaf" '.scripts == ["scripts/set-otel-resource-attrs.sh"]' skips
hm_pin "an emit-lifecycle.sh-only PostToolUse leaf" '.event == "PostToolUse" and .scripts == ["scripts/emit-lifecycle.sh"]' redirects
hm_pin "the TaskCompleted prompt leaf" '.event == "TaskCompleted" and .type == "prompt"' unaffected
hm_pin "the StopFailure inline leaf" '.event == "StopFailure"' redirects
hm_pin "a validator leaf (matched by the validate-*-result.py glob row)" '.scripts == ["scripts/validate-worker-result.py"]' unaffected
hm_pin "a send-webhook.sh leaf" '.scripts == ["scripts/send-webhook.sh"]' unaffected

# A StopFailure failures.log append to a NON-literal path: writes is unknown, so host_mode is unknown
# too (unknown WINS) — the inline-leaf row classifies only a literal append.
fixture_copy "$tmp/fi"
jq '.hooks = {"StopFailure": [{"hooks": [{"type": "command", "command": "mkdir -p $X && echo x >> $X/failures.log || true"}]}]}' \
  "$PLUGIN/hooks/hooks.json" > "$tmp/fi/hooks/hooks.json"
got="$(bash "$SUT" --root "$tmp/fi" --out "$tmp/fi.json" 2>/dev/null && jq -c '.hooks[0] | [.writes, .host_mode]' "$tmp/fi.json")"
if [ "$got" = '[["unknown"],"unknown"]' ]; then
  ok "(HM) a StopFailure failures.log append to a non-literal path => writes [unknown] AND host_mode unknown"
else no "(HM) non-literal StopFailure append: got $got want [[\"unknown\"],\"unknown\"]"; fi

# Fixture controls. mutate_doc <sed-expr | grep -v PATTERN> builds $tmp/fh/docs/HOOKS.md from the real
# doc and refuses an invalid mutant (empty, or identical to the real doc).
fixture_copy "$tmp/fh"
real_doc="$PLUGIN/docs/HOOKS.md"
mutant_ok() { [ -s "$tmp/fh/docs/HOOKS.md" ] && ! cmp -s "$real_doc" "$tmp/fh/docs/HOOKS.md"; }
hm_fail() { # hm_fail <label> <stderr substring> — the $tmp/fh fixture must exit 1 with ONE stderr line
  bash "$SUT" --root "$tmp/fh" --out "$tmp/fh.json" 2>"$tmp/fh.err" >/dev/null; local rc=$?
  local lines; lines="$(wc -l < "$tmp/fh.err" | tr -d ' ')"
  if [ "$rc" -eq 1 ] && [ "$lines" = 1 ] && grep -qF "$2" "$tmp/fh.err"; then ok "(HM) $1"
  else no "(HM) $1: rc=$rc lines=$lines err=$(cat "$tmp/fh.err")"; fi
}
# Mutation control: ONE class edit in docs/HOOKS.md reaches the output and trips the staleness gate.
sed 's/^| `set-otel-resource-attrs.sh` | skips |/| `set-otel-resource-attrs.sh` | unaffected |/' "$real_doc" > "$tmp/fh/docs/HOOKS.md"
bash "$SUT" --root "$tmp/fh" --out "$tmp/fh-mutant.json" 2>/dev/null
if mutant_ok && [ -s "$tmp/fh-mutant.json" ] && ! cmp -s "$tmp/fh-mutant.json" "$COMMITTED" \
   && [ "$(jq -r '[.hooks[] | select(.scripts == ["scripts/set-otel-resource-attrs.sh"]) | .host_mode] | unique | join(",")' "$tmp/fh-mutant.json")" = unaffected ]; then
  ok "(HM) mutant is VALID: a HOOKS.md class edit (set-otel-resource-attrs.sh skips -> unaffected) changes that leaf's host_mode"
  bash "$SUT" --root "$tmp/fh" --check 2>"$tmp/fh.err" >/dev/null; rc=$?
  lines="$(wc -l < "$tmp/fh.err" | tr -d ' ')"
  if [ "$rc" -eq 1 ] && [ "$lines" = 1 ] && grep -qF 'capabilities.json is stale — run: bash loomwright/scripts/build-capabilities.sh and commit' "$tmp/fh.err"; then
    ok "(HM) the class edit makes --check against the committed contract exit 1 with the one staleness line"
  else no "(HM) class-edit --check: rc=$rc lines=$lines err=$(cat "$tmp/fh.err")"; fi
else no "(HM) class-edit mutant invalid — the staleness assertion would not be trustworthy"; fi
# A deleted script row => its leaves read unknown, and the real-tree no-unknown check would fail on it.
grep -v '^| `send-webhook.sh` |' "$real_doc" > "$tmp/fh/docs/HOOKS.md"
bash "$SUT" --root "$tmp/fh" --out "$tmp/fh.json" 2>/dev/null; rc=$?
if mutant_ok && [ "$rc" -eq 0 ] \
   && [ "$(jq -r '[.hooks[] | select(.scripts == ["scripts/send-webhook.sh"]) | .host_mode] | unique | join(",")' "$tmp/fh.json")" = unknown ] \
   && [ "$(jq -r "$NO_UNKNOWN" "$tmp/fh.json")" -gt 0 ]; then
  ok "(HM) a script with its HOOKS.md row deleted reads host_mode unknown, and the no-unknown check fails on it"
else no "(HM) deleted-row control: rc=$rc mutant_ok=$(mutant_ok && echo y || echo n)"; fi
# A deleted inline-leaf row => the StopFailure leaf (whose failures.log append is unclassified) is unknown.
grep -v '^| StopFailure inline leaf' "$real_doc" > "$tmp/fh/docs/HOOKS.md"
bash "$SUT" --root "$tmp/fh" --out "$tmp/fh.json" 2>/dev/null; rc=$?
if mutant_ok && [ "$rc" -eq 0 ] && [ "$(jq -r '[.hooks[] | select(.event == "StopFailure") | .host_mode] | join(",")' "$tmp/fh.json")" = unknown ]; then
  ok "(HM) with the inline-leaf row deleted, the StopFailure leaf reads unknown (its inline append is classified only by that row)"
else no "(HM) deleted inline-row control: rc=$rc"; fi
sed 's/^| `set-otel-resource-attrs.sh` | skips |/| `set-otel-resource-attrs.sh` | sometimes |/' "$real_doc" > "$tmp/fh/docs/HOOKS.md"
if mutant_ok; then hm_fail "a class word that is not redirects/skips/unaffected exits 1 with one line naming the row" "set-otel-resource-attrs.sh"
else no "(HM) unknown-class mutant invalid"; fi
sed 's/^| Script \/ leaf | Class | Under host mode |$/| Script | Class | Under host mode |/' "$real_doc" > "$tmp/fh/docs/HOOKS.md"
if mutant_ok; then hm_fail "a HOOKS.md whose classification table header is gone exits 1 with one line" "has no §\"Host mode\" table"
else no "(HM) header mutant invalid"; fi
rm -f "$tmp/fh/docs/HOOKS.md"
hm_fail "no docs/HOOKS.md with >= 1 hooks.json leaf exits 1 with one line" "docs/HOOKS.md is missing"
jq '.hooks = {}' "$PLUGIN/hooks/hooks.json" > "$tmp/fh/hooks/hooks.json"
bash "$SUT" --root "$tmp/fh" --out "$tmp/fh.json" 2>"$tmp/fh.err"; rc=$?
if [ "$rc" -eq 0 ] && [ ! -e "$tmp/fh/docs/HOOKS.md" ] && [ "$(jq -c '.hooks' "$tmp/fh.json")" = '[]' ]; then
  ok "(HM) no docs/HOOKS.md with zero hooks.json leaves generates (exit 0) — the table is read only when a leaf needs it"
else no "(HM) zero-leaf, no-doc tree: rc=$rc err=$(cat "$tmp/fh.err")"; fi

# (U) — an unaudited script.
fixture_copy "$tmp/fu"
jq '.hooks.SessionStart += [{"hooks": [{"type": "command", "command": "bash \"${CLAUDE_PLUGIN_ROOT}/scripts/never-audited.sh\" || true"}]}]' \
  "$PLUGIN/hooks/hooks.json" > "$tmp/fu/hooks/hooks.json"
bash "$SUT" --root "$tmp/fu" --out "$tmp/fu.json"
if [ "$(jq -c '[.hooks[] | select(.script == "scripts/never-audited.sh") | .writes]' "$tmp/fu.json")" = '[["unknown"]]' ]; then
  ok "(U) a script with no audit entry gets writes [\"unknown\"], never a silent []"
else no "(U) unaudited script writes = $(jq -c '[.hooks[] | select(.script == "scripts/never-audited.sh") | .writes]' "$tmp/fu.json")"; fi
if [ "$(jq -c '[.hooks[] | select(.script == "scripts/never-audited.sh") | .host_mode]' "$tmp/fu.json")" = '["unknown"]' ]; then
  ok "(U) a script with no docs/HOOKS.md host-mode row gets host_mode \"unknown\", never a guessed class"
else no "(U) unclassified script host_mode = $(jq -c '[.hooks[] | select(.script == "scripts/never-audited.sh") | .host_mode]' "$tmp/fu.json")"; fi

# (P) — the hook parser fails closed. One single-leaf hooks.json per case, built inside $tmp only.
fixture_copy "$tmp/fp"
# leaf CMD -> the generated entry as [script, writes, blocking] (or "rc=N" when the generator failed)
# Commands spell the install-root variable as @R@; leaf() substitutes the real name (named once here).
leaf() {
  local c="${1//@R@/CLAUDE_PLUGIN_ROOT}"
  jq --arg c "$c" '.hooks = {"SessionStart": [{"hooks": [{"type": "command", "command": $c}]}]}' \
    "$PLUGIN/hooks/hooks.json" > "$tmp/fp/hooks/hooks.json"
  bash "$SUT" --root "$tmp/fp" --out "$tmp/fp.json" 2>/dev/null || { echo "rc=$?"; return; }
  jq -c '.hooks[0] | [.script, .writes, .blocking]' "$tmp/fp.json"
}
pcase() { # pcase <label> <command> <expected [script, writes, blocking]>
  local got; got="$(leaf "$2")"
  if [ "$got" = "$3" ]; then ok "(P) $1"; else no "(P) $1: got $got want $3"; fi
}
pcase 'quoted-root spelling "${ROOT}"/scripts/x of an unaudited script => unknown' \
  'bash "${@R@}"/scripts/never-audited.sh || true' '["scripts/never-audited.sh",["unknown"],false]'
pcase 'brace-less $ROOT/scripts/x spelling of an unaudited script => unknown' \
  'bash "$@R@/scripts/never-audited.sh" || true' '["scripts/never-audited.sh",["unknown"],false]'
pcase 'quoted-root spelling of an AUDITED script resolves to its audit entry (not unknown)' \
  'bash "${@R@}"/scripts/stamp-requirement-status.sh || true' '["scripts/stamp-requirement-status.sh",[".supervisor/requirements/<requirement>.md"],false]'
pcase 'a root mention that is not a parsed script path => unknown' \
  'bash "${@R@}/scripts/send-webhook.sh" || true; cd "${@R@}" || true' '["scripts/send-webhook.sh",["unknown"],false]'
pcase '&> <literal> is a write of that path (never [])' \
  'echo x &> .supervisor/logs/x.log || true' '[null,[".supervisor/logs/x.log"],false]'
pcase '>| <literal> is a write of that path (never [])' \
  'echo x >| .supervisor/logs/y.log || true' '[null,[".supervisor/logs/y.log"],false]'
pcase 'tee => unknown' 'echo x | tee -a .supervisor/logs/x.log || true' '[null,["unknown"],false]'
pcase 'cp => unknown' 'cp a .supervisor/b || true' '[null,["unknown"],false]'
pcase 'sed -i => unknown' 'sed -i s/a/b/ f || true' '[null,["unknown"],false]'
pcase 'bash -c <inline code> => unknown' 'bash -c "echo hi > z" || true' '[null,["unknown"],false]'
pcase 'rm after an audited script => unknown (unknown wins)' \
  'bash "${@R@}/scripts/send-webhook.sh" || true; rm -f x || true' '["scripts/send-webhook.sh",["unknown"],false]'
pcase 'a redirect to a non-literal target => unknown' 'echo x > "$F" || true' '[null,["unknown"],false]'
pcase 'a <> read-write open => unknown' 'exec 3<>f || true' '[null,["unknown"],false]'
pcase 'fd duplication and /dev/null stay non-writes (control: the parser is not unknown-on-everything)' \
  'X=1 bash "${@R@}/scripts/send-webhook.sh" >/dev/null 2>&1 || true' '["scripts/send-webhook.sh",[],false]'
pcase 'a backtick command substitution (never split into simple commands) => unknown' \
  'echo `rm -f victim` || true' '[null,["unknown"],false]'
pcase '>&<word> with a non-numeric word is a write of that path (bash opens it as a file)' \
  'echo hi >&out.log || true' '[null,["out.log"],false]'
pcase '>& <word> (space before the word) is a write of that path' \
  'echo hi >& out.log || true' '[null,["out.log"],false]'
pcase '>&<non-literal> => unknown (may name a file at run time)' 'echo hi >&"$F" || true' '[null,["unknown"],false]'
pcase 'real fd duplications >&2, 3>&2-, >&- and >& 2 stay non-writes (control)' \
  'echo hi >&2 3>&2- >&- || true; echo b >& 2 || true' '[null,[],false]'
pcase 'a redirect written right after an fd duplication (2>&1>f) is a write of f (never [])' \
  'echo x 2>&1>out.log || true' '[null,["out.log"],false]'
pcase 'a newline ends a redirect target (no next-line words glued onto the path)' \
  "$(printf 'echo x > a.log\necho y || true')" '[null,["a.log"],false]'
pcase '>>& (a bash syntax error, unmodelled) => unknown' 'echo hi >>& f || true' '[null,["unknown"],false]'
pcase 'a >(...) process substitution => unknown' 'echo x >(cat) || true' '[null,["unknown"],false]'
pcase 'exec N>file => unknown' 'exec 3>f || true' '[null,["unknown"],false]'
pcase 'dd of= => unknown' 'dd if=a of=b || true' '[null,["unknown"],false]'
pcase 'install => unknown' 'install a b || true' '[null,["unknown"],false]'
pcase 'ln => unknown' 'ln -s a b || true' '[null,["unknown"],false]'
pcase 'a here-string redirected to a literal file is a write of that file' \
  'cat <<< hi > f || true' '[null,["f"],false]'
pcase 'a heredoc (its body lines are not understood commands) => unknown' \
  "$(printf 'cat <<EOF > f\nhi\nEOF')" '[null,["unknown"],true]'
pcase 'a non-trailing `|| true` does not make the leaf fail-safe (blocking)' \
  'bash "${@R@}/scripts/send-webhook.sh" || true; bash "${@R@}/scripts/guard-finalize-publish.sh"' '["scripts/send-webhook.sh",[],true]'

# (F) — agent / schema parsing fails closed, or publishes null — never a silent empty answer.
fixture_copy "$tmp/ff"
awk '!/^tools:/' "$PLUGIN/agents/worker.md" > "$tmp/ff/agents/worker.md"
bash "$SUT" --root "$tmp/ff" --out "$tmp/ff.json"
if ! grep -q '^tools:' "$tmp/ff/agents/worker.md" \
   && [ "$(jq -c '.agents[] | select(.name == "loomwright:worker") | .tools' "$tmp/ff.json")" = null ]; then
  ok "(F) an agent with no tools key publishes tools: null (inherits every tool), never []"
else no "(F) tools-absent agent: $(jq -c '.agents[] | select(.name == "loomwright:worker") | .tools' "$tmp/ff.json")"; fi
if jq -e "(.agents | length) > 0 and (.agents | all($S_AGENT))" "$tmp/ff.json" >/dev/null; then
  ok "(F) the (S) agent predicate accepts a tools-less agent (tools: null is in the documented string[] | null type)"
else no "(F) the (S) agent predicate rejects the tools-less fixture: $(jq -c '.agents[] | select(.name == "loomwright:worker") | .tools' "$tmp/ff.json")"; fi
fcase() { # fcase <label> <stderr substring> — the current $tmp/ff fixture must make the generator exit 1
  bash "$SUT" --root "$tmp/ff" --out "$tmp/ff.json" 2>"$tmp/ff.err"; local rc=$?
  if [ "$rc" -eq 1 ] && grep -qF "$2" "$tmp/ff.err"; then ok "(F) $1"; else no "(F) $1: rc=$rc err=$(cat "$tmp/ff.err")"; fi
}
awk '!/^tools:/ { print; next } { print "tools:"; print "  - Read"; print "  - Bash" }' "$PLUGIN/agents/worker.md" > "$tmp/ff/agents/worker.md"
fcase "a tools key in block-list form (unparsed) exits 1 instead of publishing []" "has a 'tools:' key the generator cannot parse"
cp "$PLUGIN/agents/worker.md" "$tmp/ff/agents/worker.md"
printf '\nNEVER_INDEXED_RESULT:\n' >> "$tmp/ff/agents/worker.md"
fcase "an emitted *_RESULT block the index does not know exits 1 instead of being dropped" "NEVER_INDEXED_RESULT"
cp "$PLUGIN/agents/worker.md" "$tmp/ff/agents/worker.md"
printf '\nStep 9: EMIT `NEVER_INDEXED_RESULT` with the outcome.\n' >> "$tmp/ff/agents/worker.md"
fcase "an EMIT instruction naming an unindexed *_RESULT exits 1 instead of being dropped" "NEVER_INDEXED_RESULT"
cp "$PLUGIN/agents/worker.md" "$tmp/ff/agents/worker.md"
# Emission-verb rule on an INDEXED block: an upper-case EMIT instruction with no `NAME:` template line
# in the file still lists the block (the fixture has no RED_TEAM_RESULT template line, so only the
# verb rule can put it in result_blocks[]).
printf '\nStep 4: EMIT RED_TEAM_RESULT\n' >> "$tmp/ff/agents/worker.md"
if grep -q 'RED_TEAM_RESULT:' "$tmp/ff/agents/worker.md"; then no "(F) mutant invalid: the worker.md fixture has a RED_TEAM_RESULT: template line, so the verb rule is not isolated"
else
  bash "$SUT" --root "$tmp/ff" --out "$tmp/ff.json" 2>"$tmp/ff.err"
  if jq -e '.agents[] | select(.name == "loomwright:worker") | .result_blocks | index("RED_TEAM_RESULT")' "$tmp/ff.json" >/dev/null 2>&1; then
    ok "(F) an 'EMIT <BLOCK>' instruction with no template line lists the block in result_blocks[]"
  else no "(F) EMIT-verb fixture: worker result_blocks = $(jq -c '.agents[] | select(.name == "loomwright:worker") | .result_blocks' "$tmp/ff.json" 2>/dev/null) err=$(cat "$tmp/ff.err")"; fi
fi
cp "$PLUGIN/agents/worker.md" "$tmp/ff/agents/worker.md"
# A NOT_EMITTED audit exception whose prompt line is gone must fail — it would mask a real emission.
grep -v 'Output a PLAN_REVIEW_RESULT block' "$PLUGIN/agents/launch-pad.md" > "$tmp/ff/agents/launch-pad.md"
if cmp -s "$PLUGIN/agents/launch-pad.md" "$tmp/ff/agents/launch-pad.md"; then no "(F) mutant invalid: launch-pad.md has no 'Output a PLAN_REVIEW_RESULT block' line"
else fcase "a stale NOT_EMITTED audit exception exits 1" "NOT_EMITTED audit entry 'launch-pad PLAN_REVIEW_RESULT'"; fi
cp "$PLUGIN/agents/launch-pad.md" "$tmp/ff/agents/launch-pad.md"
# Positive + negative control on one fixture: an emission verb lists the block, consumption prose does not.
printf '\nALWAYS emit EVAL_RESULT.\nParse the FIX_RESULT block and read RED_TEAM_RESULT.\n' >> "$tmp/ff/agents/worker.md"
bash "$SUT" --root "$tmp/ff" --out "$tmp/ff.json" 2>/dev/null
if [ "$(jq -r '.agents[] | select(.name == "loomwright:worker") | [(.result_block // "null"), (.result_blocks | join(","))] | join("|")' "$tmp/ff.json")" = "null|EVAL_RESULT,WORKER_RESULT" ]; then
  ok "(F) 'ALWAYS emit X' lists X; 'parse the Y block' / 'read Z' do not; a set with no primary rule => result_block null"
else no "(F) emission/consumption control: $(jq -c '.agents[] | select(.name == "loomwright:worker") | [.result_block, .result_blocks]' "$tmp/ff.json")"; fi
cp "$PLUGIN/agents/worker.md" "$tmp/ff/agents/worker.md"
# product-context.md is indexed and records no schema_version (pinned null in (R) above).
sf="product-context.md"
if [ -f "$tmp/ff/docs/result-schemas/$sf" ] && ! grep -q 'schema_version' "$tmp/ff/docs/result-schemas/$sf"; then
  printf '\nschema_version = 4\n' >> "$tmp/ff/docs/result-schemas/$sf"
  fcase "a schema_version in an unparsed form exits 1 instead of publishing null" "does not parse"
else no "(F) $sf missing or already records schema_version — the control would prove nothing"; fi

# (X) — fail-CLOSED index cross-check.
fixture_copy "$tmp/fx2"
sed 's/WORKER_RESULT at `schema_version: 2`/WORKER_RESULT at `schema_version: 3`/' "$PLUGIN/docs/RESULT_SCHEMAS.md" > "$tmp/fx2/docs/RESULT_SCHEMAS.md"
if cmp -s "$PLUGIN/docs/RESULT_SCHEMAS.md" "$tmp/fx2/docs/RESULT_SCHEMAS.md"; then no "(X) mutant invalid: the sed changed nothing"
else
  bash "$SUT" --root "$tmp/fx2" --out "$tmp/fx2.json" 2>"$tmp/x.err"; rc=$?
  if [ "$rc" -eq 1 ] && grep -q WORKER_RESULT "$tmp/x.err"; then ok "(X) index/split-file version disagreement fails closed, naming the schema"
  else no "(X) rc=$rc err=$(cat "$tmp/x.err")"; fi
fi

# (CD) — command detail pins (frontmatter → commands[]).
if [ "$(q '[.commands[] | select(.exclusive) | .name] | join(",")')" = "automate,autonomous,supervisor" ]; then
  ok "(CD) exclusive (one run per checkout) is exactly automate, autonomous, supervisor"
else no "(CD) exclusive set = $(q '[.commands[] | select(.exclusive) | .name] | join(",")')"; fi
if [ "$(q '.commands[] | select(.name == "automate") | "\(.effect) \(.flags | index("--auto-merge") != null)"')" = "outward true" ]; then
  ok "(CD) /automate is outward and declares --auto-merge"
else no "(CD) /automate effect/flags wrong"; fi
if [ "$(q '.commands[] | select(.name == "backlog") | "\(.effect) \(.effect_by.default) \(.effect_by["--json"]) \(.effect_by["--verify"] // "unset")"')" = "outward read read unset" ]; then
  ok "(CD) /backlog: outward overall (--verify pushes stamps), the board and --json read-only"
else no "(CD) /backlog effect_by = $(q '.commands[] | select(.name == "backlog") | .effect_by' -c)"; fi
if [ "$(q '.commands[] | select(.name == "rules") | .subcommands | join(",")')" = "add,audit,check,list,retract,suggest" ]; then
  ok "(CD) /rules subcommands parsed and sorted"
else no "(CD) /rules subcommands = $(q '.commands[] | select(.name == "rules") | .subcommands | join(",")')"; fi
if [ "$(q '[.commands[] | . as $c | .effect_by | to_entries[]
           | select(({"read":0,"local-write":1,"outward":2}[.value]) > ({"read":0,"local-write":1,"outward":2}[$c.effect]))] | length')" = 0 ]; then
  ok "(CD) no effect_by class is above its command's effect"
else no "(CD) an effect_by class exceeds its command's effect"; fi
if [ "$(q '.commands[] | select(.name == "agent-help") | "\(.effect) \(.needs | length) \(.flags | length)"')" = "read 0 0" ]; then
  ok "(CD) a command with no flags publishes flags [] and effect_by {} (agent-help)"
else no "(CD) agent-help detail wrong"; fi
if [ "$(q '.commands[] | select(.name == "setup") | "\(.effect) \(.effect_by.memory) \(.effect_by["--help"]) \(.effect_by.observability) \(.effect_by.telemetry) \(.effect_by.default // "unset")"')" = "outward outward read local-write local-write unset" ]; then
  ok "(CD) /setup is outward (memory migrate pushes a branch and opens a PR); --help reads, local modules local-write (telemetry too: it may run the /telemetry enable write to egress.json), the bare dashboard stays outward"
else no "(CD) /setup effect/effect_by = $(q '.commands[] | select(.name == "setup") | [.effect, .effect_by]' -c)"; fi
if [ "$(q '.commands[] | select(.name == "code-reviewer") | .effect')" = outward ]; then
  ok "(CD) /code-reviewer is outward (its Beads step runs bd sync to the remote)"
else no "(CD) /code-reviewer effect = $(q '.commands[] | select(.name == "code-reviewer") | .effect')"; fi

# host_limits: the one kernel-limit rule over each declared flag/subcommand. Only /automate's two merge
# flags are pinned in the real tree; every other command publishes {}.
if [ "$(q '.commands[] | select(.name == "automate") | .host_limits' -c)" = '{"--auto-merge":"never_from_host","--merge-parked":"never_from_host"}' ] \
   && [ "$(q '[.commands[] | select(.name != "automate") | select(.host_limits != {}) | .name] | length')" = 0 ] \
   && [ "$(q '[.commands[] | select(has("host_limits") | not)] | length')" = 0 ]; then
  ok "(CD) host_limits: /automate --auto-merge and --merge-parked are never_from_host; every other command publishes {}"
else no "(CD) host_limits = $(q '[.commands[] | select(.host_limits != {}) | {name, host_limits}]' -c)"; fi
# host_limit: the same rule over each COMMAND as an entry point. /automate executes the merge gate (a
# bare or --resume run reloads --auto-merge from its sidecar), so it is never_from_host as a whole;
# /autonomous and /supervisor never merge, so every other command is null. The whole map is pinned.
want_hl="$(jq -c -n --argjson names "$(q '[.commands[].name]' -c)" \
  '[$names[] | {(.): (if . == "automate" then "never_from_host" else null end)}] | add')"
if [ "$(q '[.commands[] | select(has("host_limit")) | {(.name): .host_limit}] | add' -c)" = "$want_hl" ] \
   && [ "$(q '.commands | length')" -gt 1 ]; then
  ok "(CD) host_limit: /automate is never_from_host as a whole; every other command (autonomous, supervisor included) is null"
else no "(CD) host_limit = $(q '[.commands[] | {(.name): .host_limit}] | add' -c)"; fi
# A pinned flag a command newly declares reaches its host_limits (mutant: janitor declares the
# --force-unlock its doc already documents).
if fm_mutant "$tmp/cd1" janitor.md 's/^flags: \[--report, /flags: [--force-unlock, --report, /'; then
  if bash "$SUT" --root "$tmp/cd1" --out "$tmp/cd1.out.json" 2>"$tmp/cd1.err" >/dev/null \
     && [ "$(jq -c '.commands[] | select(.name == "janitor") | .host_limits' "$tmp/cd1.out.json")" = '{"--force-unlock":"manual_only"}' ]; then
    ok "(CD) a pinned flag a command declares (janitor --force-unlock) is published in its host_limits as manual_only"
  else no "(CD) janitor --force-unlock host_limits = $(jq -c '.commands[] | select(.name == "janitor") | .host_limits' "$tmp/cd1.out.json" 2>/dev/null) err=$(head -c 300 "$tmp/cd1.err")"; fi
fi

# (CF) — command frontmatter fails closed; each case is a mutant of the real tree (mutation control).
fm_mutant "$tmp/cf1" janitor.md '/^effect: /d' && fx_fails "(CF) a missing effect key fails closed, naming the file" "$tmp/cf1" "commands/janitor.md: missing required frontmatter key 'effect'"
fm_mutant "$tmp/cf2" janitor.md 's/^effect: local-write$/effect: writes/' && fx_fails "(CF) an off-enum effect fails closed" "$tmp/cf2" "effect 'writes' is not one of"
fm_mutant "$tmp/cf3" janitor.md 's/^exclusive: false$/exclusive: no/' && fx_fails "(CF) a non-boolean exclusive fails closed" "$tmp/cf3" "exclusive 'no' is not true\|false"
fm_mutant "$tmp/cf4" janitor.md 's/^needs: \[git, jq\]$/needs: git, jq/' && fx_fails "(CF) a needs value that is not a [..] list fails closed" "$tmp/cf4" "needs is not a one-line"
fm_mutant "$tmp/cf5" janitor.md 's/^needs: \[git, jq\]$/needs: [git, "j q"]/' && fx_fails "(CF) a needs entry that is neither a tool nor an ENV name fails closed" "$tmp/cf5" "needs entry"
fm_mutant "$tmp/cf6" janitor.md 's/^flags: \[--report, /flags: [--no-such-flag, --report, /' && fx_fails "(CF) a declared flag the doc never mentions fails closed" "$tmp/cf6" "declared flag '--no-such-flag' never appears"
fm_mutant "$tmp/cf7" rules.md 's/^subcommands: \[list, /subcommands: [vanish, list, /' && fx_fails "(CF) a declared subcommand the doc never mentions fails closed" "$tmp/cf7" "declared subcommand 'vanish' never appears"
fm_mutant "$tmp/cf8" janitor.md 's/^effect_by: \{--report: read/effect_by: {--undeclared: read/' && fx_fails "(CF) an effect_by key that is not declared fails closed" "$tmp/cf8" "effect_by key '--undeclared' is not a declared"
fm_mutant "$tmp/cf9" janitor.md 's/^effect_by: \{--report: read/effect_by: {--report: outward/' && fx_fails "(CF) an effect_by class above the command's effect fails closed" "$tmp/cf9" "above the command's effect"
# a split-part flag is found: dreaming's --agent lives only in docs/command-parts/dreaming/overview.md
dreaming_body="$(awk 'NR == 1 && $0 == "---" { fm = 1; next } fm { if ($0 == "---") fm = 0; next } { print }' "$PLUGIN/commands/dreaming.md")"
if grep -qE -- '(^|[^a-z0-9-])--agent([^a-z0-9-]|$)' <<<"$dreaming_body"; then no "(CF) premise: --agent is in dreaming.md itself, so the split-part pin proves nothing"
elif [ "$(q '.commands[] | select(.name == "dreaming") | .flags | index("--agent") != null')" = true ]; then
  ok "(CF) a flag documented only in a split part (dreaming --agent) is accepted"
else no "(CF) dreaming --agent missing"; fi

# (RG) — registry pins: the kernel limits a host must honour.
if [ "$(q '.actions[] | select(.id == "merge-pr") | "\(.never_from_host) \(.manual_only)"')" = "true true" ]; then
  ok "(RG) the merge (gate-eval) is never_from_host"
else no "(RG) merge-pr markers wrong"; fi
if [ "$(q '[.actions[] | select(.args | index("--force-unlock")) | .manual_only] | unique | join(",")')" = "true" ]; then
  ok "(RG) every --force-unlock action is manual_only"
else no "(RG) a --force-unlock action is not manual_only"; fi
if [ "$(q '.actions[] | select(.id == "guard-restore") | .manual_only')" = true ]; then ok "(RG) the protected-file restore is manual_only"
else no "(RG) guard-restore not manual_only"; fi
if [ "$(q '.actions[] | select(.id == "run-lock-force-unlock") | "\(.refuses | length) \(.manual_only) \(.args | join(" "))"')" = "0 true release --owner {answer} --force-unlock" ]; then
  ok "(RG) run-lock-force-unlock refuses nothing (it breaks unconditionally), stays manual_only, and passes release its required --owner"
else no "(RG) run-lock-force-unlock = $(q '.actions[] | select(.id == "run-lock-force-unlock") | [.args, .refuses, .manual_only]' -c)"; fi
if [ "$(q '[.actions[] | select(.id == "followup-bundle" or .id == "backlog-stamp") | .args | join(" ")] | join(" | ")')" = "backlog-stamp {row} {answer} --confirm | followup-bundle {row} --into {answer} --confirm" ] \
   && [ "$(q '.actions[] | select(.id == "backlog-stamp") | .answer.values | join(",")')" = "done,done_with_escalation,abandoned,kept-open" ]; then
  ok "(RG) followup-bundle's row is the draft and --into takes the answer; backlog-stamp's answer is its required status"
else no "(RG) action placement = $(q '[.actions[] | select(.id == "followup-bundle" or .id == "backlog-stamp") | [.args, .answer]]' -c)"; fi
if [ "$(q '[.signals[] | select(.condition.op == ">" or .condition.op == ">=") | .type] | unique | join(",")')" = number ] \
   && [ "$(q '.signals[] | select(.id == "postmortems-pending") | .type')" = number ]; then
  ok "(RG) every numeric signal declares type number (postmortems-pending included)"
else no "(RG) signal types = $(q '[.signals[] | {id, type}]' -c)"; fi
if [ "$(q '.signals[] | select(.id == "follow-up-drafts-waiting") | "\(.report) \(.field) \(.condition.op) \(.condition.value) \(.resolved_by.ref)"')" = "backlog totals.follow_up > 0 followup-bundle" ]; then
  ok "(RG) backlog totals.follow_up > 0 resolves to followup-bundle"
else no "(RG) follow-up signal wrong"; fi
if [ "$(q '.reports[] | select(.id == "janitor") | "\(.schema_version) \(.background)"')" = "1 true" ] \
   && [ "$(q '.reports[] | select(.id == "machine-load") | .schema_version')" = null ]; then
  ok "(RG) report schema versions: janitor 1 (background), machine-load null (records none)"
else no "(RG) report schema pins wrong"; fi
if [ "$(q 'has("_comment") | not')" = true ] && [ "$(jq -S '.reports | sort_by(.id)' "$PLUGIN/docs/host-surfaces.json")" = "$(q '.reports' -S)" ]; then
  ok "(RG) reports[] is the registry's, sorted by id; _comment is not copied"
else no "(RG) reports[] differs from the registry"; fi
# A real run agrees with the registry where it is cheap to run (machine-load: ~0 s, no state needed).
ml="$(bash "$PLUGIN/scripts/machine-load.sh" --json 2>/dev/null)"
if [ -n "$ml" ] && jq -e 'type == "object" and (has("schema_version") | not)' <<<"$ml" >/dev/null; then
  ok "(RG) machine-load --json really records no schema_version (registry says null)"
else no "(RG) machine-load --json output: $ml"; fi

# (RF) — the registry fails closed; each case is a mutant of the real registry.
reg_mutant "$tmp/rf1" '.reports[0].script = "scripts/no-such-report.sh"' && fx_fails "(RF) a report script that does not exist fails closed" "$tmp/rf1" "script 'scripts/no-such-report.sh' does not exist"
reg_mutant "$tmp/rf2" '(.reports[] | select(.id == "janitor") | .args) = ["--no-such-arg"]' && fx_fails "(RF) a report arg the script never mentions fails closed" "$tmp/rf2" "argument '--no-such-arg' does not appear"
reg_mutant "$tmp/rf3" '(.reports[] | select(.id == "janitor") | .schema_version) = 2' && fx_fails "(RF) a declared schema_version the emitter does not write fails closed" "$tmp/rf3" "report janitor: declares schema_version 2 but .* emits '1'"
reg_mutant "$tmp/rf4" '(.reports[] | select(.id == "machine-load") | .schema_version) = 1' && fx_fails "(RF) a version declared for an output that records none fails closed" "$tmp/rf4" "report machine-load: declares schema_version 1 .* emits 'none'"
reg_mutant "$tmp/rf5" '(.signals[] | select(.id == "follow-up-drafts-waiting") | .field) = "totals.no_such_state"' && fx_fails "(RF) a signal field path absent from the report's documented output fails closed" "$tmp/rf5" "field 'totals.no_such_state' is not a path of report backlog's sample output"
reg_mutant "$tmp/rf6" '(.signals[] | select(.id == "dreaming-ready") | .resolved_by.ref) = "no-such-command"' && fx_fails "(RF) an unknown resolving command fails closed" "$tmp/rf6" "resolving command '/no-such-command' does not exist"
reg_mutant "$tmp/rf7" '(.signals[] | select(.id == "merged-but-unstamped") | .resolved_by.args) = ["--no-such-flag"]' && fx_fails "(RF) a resolving arg the command does not declare fails closed" "$tmp/rf7" "'--no-such-flag' is not a declared flag or subcommand of /backlog"
reg_mutant "$tmp/rf8" '(.actions[] | select(.id == "janitor-force-unlock") | .manual_only) = false' && fx_fails "(RF) a --force-unlock action that is not manual_only fails closed" "$tmp/rf8" "passes --force-unlock, so it must be manual_only"
reg_mutant "$tmp/rf9" '(.actions[] | select(.id == "merge-pr")) |= (.never_from_host = false)' && fx_fails "(RF) a merge (gate-eval) action a host may press fails closed" "$tmp/rf9" "invokes the merge \(gate-eval\), so it must be never_from_host"
reg_mutant "$tmp/rf10" '(.actions[] | select(.id == "guard-restore") | .manual_only) = false' && fx_fails "(RF) a protected-file restore that is not manual_only fails closed" "$tmp/rf10" "restores protected files"
reg_mutant "$tmp/rf11" '.actions += [.actions[0]]' && fx_fails "(RF) a duplicate id fails closed" "$tmp/rf11" "duplicate action id"
reg_mutant "$tmp/rf12" '(.signals[] | select(.id == "janitor-actionable") | .resolved_by.ref) = "no-such-action"' && fx_fails "(RF) an unknown resolving action fails closed" "$tmp/rf12" "resolving action 'no-such-action' does not exist"
reg_mutant "$tmp/rf13" '(.actions[] | select(.id == "janitor-act") | .refuses) = []' && fx_fails "(RF) an action that names no refusal fails closed" "$tmp/rf13" "action janitor-act names no refusal, so it must be manual_only"
reg_mutant "$tmp/rf15" '(.reports[] | select(.id == "janitor") | .background) = false' && fx_fails "(RF) a report of 5 s or more that is not background fails closed" "$tmp/rf15" "report janitor runs ~[0-9]+ s, so it must be background"
reg_mutant "$tmp/rf16" '(.reports[] | select(.id == "janitor") | .args) = ["--js"]' && fx_fails "(RF) a report arg that is only a prefix of a real one (--js in --json) fails closed" "$tmp/rf16" "argument '--js' does not appear"
reg_mutant "$tmp/rf17" '(.actions[] | select(.id == "merge-pr")) |= (.args = ["backlog", "--merge-parked"] | .never_from_host = false)' \
  && fx_fails "(RF) an action running --merge-parked (the merge) that a host may press fails closed" "$tmp/rf17" "invokes the merge \(--merge-parked\), so it must be never_from_host"
reg_mutant "$tmp/rf18" '(.actions[] | select(.id == "janitor-act") | .effect) = "outward"' && fx_fails "(RF) an outward action that is not manual_only fails closed" "$tmp/rf18" "action janitor-act has effect outward, so it must be manual_only"
reg_mutant "$tmp/rf19" '(.actions[] | select(.id == "followup-bundle") | .args) = ["followup-bundle", "{row}", "--into", "{answer}", "--confirm", "--into"]' && fx_fails "(RF) args ending in a value-taking flag fail closed" "$tmp/rf19" "args end with '--into', which takes a value"
reg_mutant "$tmp/rf20" '(.actions[] | select(.id == "followup-bundle") | .args) = ["followup-bundle", "{row}", "--into", "--confirm"]' && fx_fails "(RF) an answer the args never place fails closed" "$tmp/rf20" "must hold \{answer\} exactly once"
reg_mutant "$tmp/rf21" '(.actions[] | select(.id == "followup-bundle") | .args) = ["followup-bundle", "{row}", "--into", "--confirm", "{answer}"]' && fx_fails "(RF) a value-taking flag followed by another option fails closed" "$tmp/rf21" "'--into' takes a value, but '--confirm' follows it"
reg_mutant "$tmp/rf22" '(.signals[] | select(.id == "janitor-actionable") | .field) = "rows.summary"' && fx_fails "(RF) a path whose words exist but out of order (rows.summary) fails closed" "$tmp/rf22" "field 'rows.summary' is not a path of report janitor's sample output"
reg_mutant "$tmp/rf23" '(.signals[] | select(.id == "unknown-items") | .field) = "unknown.totals"' && fx_fails "(RF) a path naming a value as a parent (unknown.totals) fails closed" "$tmp/rf23" "field 'unknown.totals' is not a path of report backlog's sample output"
reg_mutant "$tmp/rf24" '(.signals[] | select(.id == "postmortems-pending") | .field) = "commands.pr_postmortem.threshold"' && fx_fails "(RF) a declared type the sample does not hold fails closed" "$tmp/rf24" "declares type number but report curation-status's sample holds 'string'"
reg_mutant "$tmp/rf25" '(.signals[] | select(.id == "postmortems-pending") | .type) = "string"' && fx_fails "(RF) a > condition on a non-number type fails closed" "$tmp/rf25" "condition > 0 does not fit its type string"
reg_mutant "$tmp/rf26" '(.signals[] | select(.id == "postmortems-pending")) |= del(.type)' && fx_fails "(RF) a signal with no declared type fails closed" "$tmp/rf26" "signal postmortems-pending has a missing or ill-typed field"
reg_mutant "$tmp/rf27" '(.actions[] | select(.id == "backlog-stamp") | .answer.values) += ["bogus-state"]' && fx_fails "(RF) an answer value the script never accepts fails closed" "$tmp/rf27" "answer value 'bogus-state' does not appear"
reg_mutant "$tmp/rf28" '(.actions[] | select(.id == "guard-restore")) |= (.script = "scripts/janitor-report.sh" | .args = ["act"] | .refuses = [] | .manual_only = false)' && fx_fails "(RF) an action that refuses nothing and is not manual_only fails closed" "$tmp/rf28" "action guard-restore names no refusal, so it must be manual_only"
# The kernel pins read the answer too: a pinned token carried by answer.values (substituted into
# {answer}) or by an answer.requires flag (host-appended) fails closed exactly as one in args would.
reg_mutant "$tmp/rf30" '(.actions[] | select(.id == "merge-pr")) |= (.args = ["backlog", "{answer}"] | .answer = {values: ["gate-eval"]} | .effect = "local-write" | .never_from_host = false | .manual_only = false)' \
  && fx_fails "(RF) gate-eval carried by an answer value on a host-pressable action fails closed" "$tmp/rf30" "action merge-pr: invokes the merge \(gate-eval\), so it must be never_from_host"
reg_mutant "$tmp/rf31" '(.actions[] | select(.id == "janitor-act")) |= (.args = ["act", "--confirm", "{answer}", "{row}"] | .answer = {values: ["--force-unlock"]})' \
  && fx_fails "(RF) --force-unlock carried by an answer value on a non-manual_only action fails closed" "$tmp/rf31" "action janitor-act: passes --force-unlock, so it must be manual_only"
reg_mutant "$tmp/rf32" '(.actions[] | select(.id == "janitor-act")) |= (.args = ["act", "--confirm", "{answer}", "{row}"] | .answer = {values: ["x"], requires: {x: ["--force-unlock"]}})' \
  && fx_fails "(RF) --force-unlock carried by an answer.requires flag on a non-manual_only action fails closed" "$tmp/rf32" "action janitor-act: passes --force-unlock, so it must be manual_only"
reg_mutant "$tmp/rf33" '(.actions[] | select(.id == "merge-pr")) |= (.args = ["backlog", "{answer}"] | .answer = {values: ["--merge-parked"]} | .effect = "local-write" | .never_from_host = false | .manual_only = false)' \
  && fx_fails "(RF) --merge-parked carried by an answer value on a host-pressable action fails closed" "$tmp/rf33" "action merge-pr: invokes the merge \(--merge-parked\), so it must be never_from_host"
# Shapes are allowlisted, and ONE pin rule covers every surface (reports, actions, signals). Each route a
# review round found past the older token scan is a mutant here: a placeholder choosing the subcommand,
# a free-text answer outside a flag's value slot, a signal naming a script, a token hiding a second word.
reg_mutant "$tmp/rs1" '(.actions[] | select(.id == "merge-pr")) |= (.args = ["{answer}"] | .answer = {text: "x"} | .effect = "local-write" | .never_from_host = false | .manual_only = false)' \
  && fx_fails "(RS) a free-text {answer} standing where the subcommand goes fails closed (owner types gate-eval)" "$tmp/rs1" "action merge-pr: args\[0\] must be a literal word"
reg_mutant "$tmp/rs2" '(.actions[] | select(.id == "janitor-act") | .args) = ["{row}", "--confirm"]' \
  && fx_fails "(RS) a {row} standing where the subcommand goes fails closed (report data picks what runs)" "$tmp/rs2" "action janitor-act: args\[0\] must be a literal word"
reg_mutant "$tmp/rs3" '(.actions[] | select(.id == "janitor-act") | .args) = ["--confirm", "act", "{row}"]' \
  && fx_fails "(RS) an option as args[0] fails closed (the subcommand slot is not fixed)" "$tmp/rs3" "action janitor-act: args\[0\] must be a literal word"
reg_mutant "$tmp/rs4" '(.actions[] | select(.id == "followup-bundle") | .args) = ["followup-bundle", "{answer}", "--into", "{row}", "--confirm"]' \
  && fx_fails "(RS) a free-text {answer} as a bare positional fails closed" "$tmp/rs4" "free-text \{answer\} must directly follow a value-taking flag .* \(it follows 'followup-bundle'\)"
reg_mutant "$tmp/rs5" '(.actions[] | select(.id == "followup-bundle") | .args) = ["followup-bundle", "{row}", "--confirm", "{answer}"]' \
  && fx_fails "(RS) a free-text {answer} after a boolean flag fails closed" "$tmp/rs5" "free-text \{answer\} must directly follow a value-taking flag .* \(it follows '--confirm'\)"
reg_mutant "$tmp/rs6" '(.actions[] | select(.id == "janitor-act") | .args) = ["act", "--confirm --force-unlock", "{row}"]' \
  && fx_fails "(RS) an args token holding a space fails closed" "$tmp/rs6" "action janitor-act: args token \"--confirm --force-unlock\" is not one plain word"
reg_mutant "$tmp/rs7" '(.actions[] | select(.id == "janitor-act") | .args) = ["act", "--confirm", "--force-unlock=1", "{row}"]' \
  && fx_fails "(RS) a --flag=value token fails closed (it would hide --force-unlock from the pin)" "$tmp/rs7" "action janitor-act: args token \"--force-unlock=1\" is not one plain word"
reg_mutant "$tmp/rs8" '(.actions[] | select(.id == "janitor-act") | .args) = ["act", "--confirm,--force-unlock", "{row}"]' \
  && fx_fails "(RS) an args token holding a comma fails closed" "$tmp/rs8" "args token \"--confirm,--force-unlock\" is not one plain word"
reg_mutant "$tmp/rs9" '(.actions[] | select(.id == "backlog-stamp") | .answer.values) += [" gate-eval"]' \
  && fx_fails "(RS) an answer value holding a space fails closed" "$tmp/rs9" "action backlog-stamp: answer value \" gate-eval\" is not one plain word"
reg_mutant "$tmp/rs10" '(.actions[] | select(.id == "backlog-stamp") | .answer.requires.done) = ["--pr x"]' \
  && fx_fails "(RS) an answer.requires entry that is not one flag fails closed" "$tmp/rs10" "answer.requires entry \"--pr x\" is not a flag"
reg_mutant "$tmp/rs11" '(.actions[] | select(.id == "janitor-act") | .script) = "scripts/../scripts/janitor-report.sh"' \
  && fx_fails "(RS) a script path with a .. segment fails closed" "$tmp/rs11" "action janitor-act: script .* is not a plain path under scripts/"
reg_mutant "$tmp/rs12" '(.actions[] | select(.id == "janitor-act")) |= (.script = "scripts/automate-next-step.sh" | .args = ["status", "{row}"])' \
  && fx_fails "(RS) any host-pressable run of automate-next-step.sh (the step driver that reaches the merge gate) fails closed" "$tmp/rs12" "action janitor-act: drives the merge gate \(automate-next-step.sh\), so it must be never_from_host"
# signals: no script resolver, and the pin rule reads their args too
reg_mutant "$tmp/rs13" '(.signals[] | select(.id == "janitor-actionable") | .resolved_by) = {kind: "script", ref: "scripts/automate-helpers.sh", args: ["gate-eval"]}' \
  && fx_fails "(RS) a signal resolving to the merge script fails closed" "$tmp/rs13" "signal janitor-actionable: its resolution invokes the merge \(gate-eval\)"
reg_mutant "$tmp/rs14" '(.signals[] | select(.id == "janitor-actionable") | .resolved_by) = {kind: "script", ref: "scripts/guard-backstop.sh", args: ["restore"]}' \
  && fx_fails "(RS) a signal resolving to the protected-file restore fails closed" "$tmp/rs14" "signal janitor-actionable: its resolution restores protected files"
reg_mutant "$tmp/rs15" '(.signals[] | select(.id == "janitor-actionable") | .resolved_by) = {kind: "script", ref: "scripts/run-lock.sh", args: ["release", "--force-unlock"]}' \
  && fx_fails "(RS) a signal resolving to a lock force-unlock fails closed" "$tmp/rs15" "signal janitor-actionable: its resolution passes --force-unlock"
reg_mutant "$tmp/rs16" '(.signals[] | select(.id == "janitor-actionable") | .resolved_by) = {kind: "script", ref: "scripts/janitor-report.sh", args: ["--json"]}' \
  && fx_fails "(RS) a signal resolving to ANY script fails closed (script work goes through actions[])" "$tmp/rs16" "signal janitor-actionable: resolves to a script"
reg_mutant "$tmp/rs17" '(.signals[] | select(.id == "dreaming-ready") | .resolved_by) = {kind: "command", ref: "automate", args: ["--auto-merge"]}' \
  && fx_fails "(RS) a signal starting /automate --auto-merge fails closed (the one pin rule)" "$tmp/rs17" "signal dreaming-ready: its resolution starts the trusted merge \(--auto-merge\)"
reg_mutant "$tmp/rs18" '(.signals[] | select(.id == "dreaming-ready") | .resolved_by) = {kind: "command", ref: "automate", args: ["--merge-parked"]}' \
  && fx_fails "(RS) a signal starting /automate --merge-parked fails closed" "$tmp/rs18" "signal dreaming-ready: its resolution invokes the merge \(--merge-parked\)"
# a signal never resolves to an owner-only action: it would put that action one press away
reg_mutant "$tmp/rs32" '(.signals[] | select(.id == "janitor-actionable") | .resolved_by.ref) = "merge-pr"' \
  && fx_fails "(RS) a signal resolving to the merge action (never_from_host) fails closed" "$tmp/rs32" "signal janitor-actionable: resolves to action merge-pr, which is never_from_host; only the owner runs it"
reg_mutant "$tmp/rs33" '(.signals[] | select(.id == "janitor-actionable") | .resolved_by.ref) = "run-lock-force-unlock"' \
  && fx_fails "(RS) a signal resolving to the lock force-unlock action (manual_only) fails closed" "$tmp/rs33" "signal janitor-actionable: resolves to action run-lock-force-unlock, which is manual_only; only the owner runs it"
# guard-arm.sh disarms the test-integrity guard: the pin fires in the shape check, before any file check
reg_mutant "$tmp/rs34" '(.actions[] | select(.id == "guard-restore")) |= (.script = "scripts/guard-arm.sh" | .args = ["disarm-session"] | .manual_only = false)' \
  && fx_fails "(RS) a host-pressable run of guard-arm.sh (disarms the test-integrity guard) fails closed" "$tmp/rs34" "action guard-restore: disarms the test-integrity guard \(guard-arm.sh\), so it must be manual_only"
# run-lock.sh is pinned as an ENTRY POINT: anything but its read-only status/liveness/probe changes the
# lock, so a release with no --force-unlock token (it breaks a live lock by its public owner label) is
# refused for a host-pressable action and for a report (its owner value `label` is a word run-lock.sh
# holds, so nothing but the pin refuses it); a read-only status action stays accepted.
reg_mutant "$tmp/rs35" '.actions += [{id: "lock-release", script: "scripts/run-lock.sh", args: ["release", "--owner", "{answer}"],
    answer: {text: "owner label"}, refuses: ["x"], effect: "local-write", owner_answer_required: true,
    manual_only: false, never_from_host: false, takes: null}]' \
  && fx_fails "(RS) a host-pressable run-lock.sh release (no --force-unlock token) fails closed" "$tmp/rs35" "action lock-release: changes the run lock \(run-lock.sh release\), so it must be manual_only"
reg_mutant "$tmp/rs36" '(.reports[] | select(.id == "backlog")) |= (.script = "scripts/run-lock.sh" | .args = ["release", "--owner", "label"])' \
  && fx_fails "(RS) a report running run-lock.sh release fails closed" "$tmp/rs36" "report backlog: changes the run lock \(run-lock.sh release\); a report has no manual_only flag"
if reg_mutant "$tmp/rs37" '.actions += [{id: "lock-status", script: "scripts/run-lock.sh", args: ["status"], answer: null,
    refuses: ["x"], effect: "read", owner_answer_required: false, manual_only: false, never_from_host: false, takes: null}]'; then
  if bash "$SUT" --root "$tmp/rs37" --out "$tmp/rs37.out.json" 2>"$tmp/rs37.err" >/dev/null \
     && [ "$(jq -r '.actions[] | select(.id == "lock-status") | .manual_only' "$tmp/rs37.out.json")" = false ]; then
    ok "(RS) positive control: a host-pressable run-lock.sh status action (read-only allowlist) is accepted"
  else no "(RS) run-lock.sh status action refused: $(head -c 300 "$tmp/rs37.err")"; fi
fi
# /automate is limited as a whole (host_limit), so a signal may not start it even when its exclusive
# flag is (wrongly) false: the refusal does not hang on that hand-set key.
if fm_mutant "$tmp/rs38" automate.md 's/^exclusive: true$/exclusive: false/'; then
  jq '(.signals[] | select(.id == "merged-but-unstamped") | .resolved_by) = {kind: "command", ref: "automate", args: ["--resume"]}' \
    "$PLUGIN/docs/host-surfaces.json" > "$tmp/rs38/docs/host-surfaces.json"
  fx_fails "(RS) a signal resuming a non-exclusive /automate fails closed by its host_limit" "$tmp/rs38" "signal merged-but-unstamped: resolves to /automate, which is never_from_host; only the owner starts it"
fi
reg_mutant "$tmp/rs23" '(.signals[] | select(.id == "merged-but-unstamped") | .resolved_by) = {kind: "command", ref: "automate", args: ["--resume"]}' \
  && fx_fails "(RS) a signal resuming /automate fails closed (a resumed --auto-merge run re-enters the merge gate)" "$tmp/rs23" "signal merged-but-unstamped: resolves to /automate, an exclusive run"
reg_mutant "$tmp/rs24" '(.signals[] | select(.id == "merged-but-unstamped") | .resolved_by) = {kind: "command", ref: "automate", args: []}' \
  && fx_fails "(RS) a signal starting bare /automate fails closed" "$tmp/rs24" "signal merged-but-unstamped: resolves to /automate, an exclusive run"
reg_mutant "$tmp/rs25" '(.signals[] | select(.id == "merged-but-unstamped") | .resolved_by) = {kind: "command", ref: "supervisor", args: []}' \
  && fx_fails "(RS) a signal starting any exclusive run (/supervisor) fails closed" "$tmp/rs25" "signal merged-but-unstamped: resolves to /supervisor, an exclusive run"
reg_mutant "$tmp/rs26" '(.signals[] | select(.id == "janitor-actionable") | .resolved_by.args) = ["--report", "--confirm"]' \
  && fx_fails "(RS) a signal resolving to an action with args of its own fails closed" "$tmp/rs26" "signal janitor-actionable: resolves to an action, so it carries no args"
reg_mutant "$tmp/rs27" '(.actions[] | select(.id == "guard-restore")) |= (.script = "scripts/Guard-Backstop.sh" | .manual_only = false)' \
  && fx_fails "(RS) a case-variant script path fails closed (case-insensitive disks would run the real guard-backstop.sh)" "$tmp/rs27" "action guard-restore: script .* is not a plain path under scripts/"
reg_mutant "$tmp/rs28" '(.reports[] | select(.id == "backlog") | .args) = ["GATE-EVAL"]' \
  && fx_fails "(RS) the pins compare tokens case-insensitively" "$tmp/rs28" "report backlog: invokes the merge \(gate-eval\)"
reg_mutant "$tmp/rs29" '(.actions[] | select(.id == "janitor-act") | .args) = ["act", "--confirm\n", "{row}"]' \
  && fx_fails "(RS) a token with a trailing newline fails closed in the shape check (not by a later line split)" "$tmp/rs29" "action janitor-act: args token \"--confirm\\\\n\" is not one plain word"
reg_mutant "$tmp/rs30" '(.actions[] | select(.id == "janitor-act")) += {argv: ["gate-eval"]}' \
  && fx_fails "(RS) an undocumented key fails closed (it would be copied into the contract unchecked)" "$tmp/rs30" "action janitor-act: unknown key \"argv\""
reg_mutant "$tmp/rs31" '(.signals[] | select(.id == "janitor-actionable") | .resolved_by) += {script: "scripts/automate-helpers.sh"}' \
  && fx_fails "(RS) an undocumented resolved_by key fails closed" "$tmp/rs31" "signal janitor-actionable: unknown resolved_by key \"script\""
# reports: a host runs them freely, so any pin — or a confirmed write — refuses the report outright
reg_mutant "$tmp/rs19" '(.reports[] | select(.id == "backlog") | .args) = ["gate-eval"]' \
  && fx_fails "(RS) a report running gate-eval fails closed" "$tmp/rs19" "report backlog: invokes the merge \(gate-eval\); a report has no never_from_host flag"
reg_mutant "$tmp/rs20" '(.reports[] | select(.id == "janitor") | .args) = ["act", "--force-unlock", "x"]' \
  && fx_fails "(RS) a report passing --force-unlock fails closed" "$tmp/rs20" "report janitor: passes --force-unlock; a report has no manual_only flag"
reg_mutant "$tmp/rs21" '(.reports[] | select(.id == "janitor") | .args) = ["act", "--confirm", "x"]' \
  && fx_fails "(RS) a report passing --confirm (a write) fails closed" "$tmp/rs21" "report janitor: passes --confirm"
reg_mutant "$tmp/rs22" '(.reports[] | select(.id == "janitor") | .args) = ["--json --confirm"]' \
  && fx_fails "(RS) a report token holding a space fails closed" "$tmp/rs22" "report janitor: args token \"--json --confirm\" is not one plain word"

# A flag is value-taking only by the script's usage text: janitor-report.sh's header prose quotes
# `--force-unlock <id>`, yet its usage lists `[--force-unlock]` (boolean), so an option may follow it.
reg_mutant "$tmp/rf34" '(.actions[] | select(.id == "janitor-force-unlock") | .args) = ["act", "--force-unlock", "--confirm", "{row}"]'
if bash "$SUT" --root "$tmp/rf34" --out "$tmp/rf34.out.json" 2>"$tmp/rf34.err" >/dev/null; then
  ok "(RF) a boolean flag only prose quotes as '--flag <id>' may be followed by an option (act --force-unlock --confirm {row} is accepted)"
else no "(RF) act --force-unlock --confirm {row} was refused: $(head -c 300 "$tmp/rf34.err")"; fi
fixture_copy "$tmp/rf29"; rm -f "$tmp/rf29/docs/host-surfaces-samples/janitor.json"
fx_fails "(RF) a referenced report with no sample output fails closed" "$tmp/rf29" "report janitor has no sample output"
fixture_copy "$tmp/rf14"; rm -f "$tmp/rf14/docs/host-surfaces.json"
fx_fails "(RF) a missing registry fails closed" "$tmp/rf14" "host-surfaces.json: required source missing"

# (M) — mutation control for the staleness gate.
fixture_copy "$tmp/fm"
if bash "$SUT" --root "$tmp/fm" --check 2>/dev/null; then ok "(M) baseline: an unmutated fixture copy passes --check"
else no "(M) baseline fixture already fails --check — the control would prove nothing"; fi
rm -f "$tmp/fm/agents/worker.md"
bash "$SUT" --root "$tmp/fm" --out "$tmp/mutant.json"
if [ -s "$tmp/mutant.json" ] && ! cmp -s "$tmp/mutant.json" "$COMMITTED" \
   && [ "$(jq '.agents | length' "$tmp/mutant.json")" = "$((n_agents - 1))" ]; then
  ok "(M) mutant is VALID: non-empty, differs from the committed contract, one agent fewer"
  bash "$SUT" --root "$tmp/fm" --check 2>"$tmp/m.err" >/dev/null; rc=$?
  lines="$(wc -l < "$tmp/m.err" | tr -d ' ')"
  if [ "$rc" -ne 0 ] && [ "$lines" = 1 ] && grep -qF 'run: bash loomwright/scripts/build-capabilities.sh and commit' "$tmp/m.err"; then
    ok "(M) deleting an agent makes --check exit non-zero with ONE line naming the fix"
  else no "(M) rc=$rc lines=$lines err=$(cat "$tmp/m.err")"; fi
else no "(M) mutant invalid — the staleness assertion would not be trustworthy"; fi

# (O) — --check --out FILE compares against FILE and never writes it.
cp "$tmp/a.json" "$tmp/o-match.json"
if bash "$SUT" --out "$tmp/o-match.json" --check 2>"$tmp/o.err"; then ok "(O) --check --out FILE: a matching FILE exits 0"
else no "(O) matching --out FILE failed --check: $(cat "$tmp/o.err")"; fi
printf '{}\n' > "$tmp/o-differ.json"
bash "$SUT" --check --out "$tmp/o-differ.json" 2>"$tmp/o.err" >/dev/null; rc=$?
lines="$(wc -l < "$tmp/o.err" | tr -d ' ')"
if [ "$rc" -eq 1 ] && [ "$lines" = 1 ] && grep -qF "$tmp/o-differ.json is stale" "$tmp/o.err" \
   && [ "$(cat "$tmp/o-differ.json")" = "{}" ]; then
  ok "(O) --check --out FILE: a differing FILE exits 1 with ONE line and is left untouched"
else no "(O) differing --out FILE: rc=$rc lines=$lines err=$(cat "$tmp/o.err")"; fi
bash "$SUT" --check --out "$tmp/o-absent.json" 2>/dev/null; rc=$?
if [ "$rc" -eq 1 ] && [ ! -e "$tmp/o-absent.json" ]; then ok "(O) --check --out of an absent FILE exits 1 and creates nothing"
else no "(O) absent --out FILE: rc=$rc or the file was created"; fi

# (Z)
bash "$SUT" --bogus >/dev/null 2>&1; rc=$?
if [ "$rc" -eq 2 ]; then ok "(Z) unknown argument: exit 2"; else no "(Z) rc=$rc"; fi

echo
echo "test-build-capabilities: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
