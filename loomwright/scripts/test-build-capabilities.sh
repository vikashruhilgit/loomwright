#!/usr/bin/env bash
# test-build-capabilities.sh — self-tests for build-capabilities.sh, the generator of
# loomwright/capabilities.json (the published capability contract, docs/CAPABILITIES_CONTRACT.md).
#
# Static only: reads the real plugin tree, writes into a mktemp dir, no network, no gh.
#   (D)   determinism: two runs are byte-identical; a fixture copy (different --root) gives the same bytes
#   (C)   the committed capabilities.json is current (--check exits 0 on the real tree)
#   (S)   top-level schema: types + plugin_version == plugin.json .version + host_switch an object
#         {env, state_dir_env, effect} + every hooks[] entry has a string host_mode + every commands[]
#         entry has the command-detail types (effect enum, exclusive bool, sorted unique string
#         arrays, effect_by an object whose keys are declared and whose classes never exceed effect,
#         host_limit never_from_host | manual_only | null, host_limits an object of declared tokens)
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
#   (M)   mutation control: delete an agent in a fixture copy => mutant VALID (non-empty, differs) and
#         --check exits 1 with exactly ONE line telling the developer what to run
#   (O)   --check composes with --out FILE: compares against FILE (match => 0; differ => 1, ONE line),
#         and writes nothing
#   (CD)  command detail: a probe command publishes effect / needs / exclusive / subcommands / flags /
#         effect_by sorted + de-duplicated, a flag documented ONLY in a split part is accepted, and one
#         frontmatter mutant per fail-CLOSED rule is refused with ONE line carrying THAT rule's reason
#         (and accepted by the pre-change generator read from git at BASE, when the clone has it)
#   (HL)  host limits: the --host-limit probe of the ONE pin rule (HOST_LIMIT_RULE + host_limit_of) limits
#         each pinned entry point in every variant (bare /automate, /automate --resume, run-lock.sh release
#         without --force-unlock, case, path prefix, --flag=value, shell separators), and a scratch generator with that one
#         entry deleted accepts it (null), so each pin is load-bearing; negative controls stay null;
#         commands[].host_limit / host_limits pinned for /automate, /janitor, /autonomous, /supervisor; the
#         pre-change generator (BASE) publishes none; both probes exit 0, write nothing and run no
#         generation, zero tokens => exit 2; every pinned entry point is named in CAPABILITIES_CONTRACT.md
#   (HF)  host-limit rule form, against the REAL tree: every pinned command has commands/<name>.md, every
#         pinned script is a file under scripts/, every subcommand / read-only word is a case label of its
#         script (a read-only flag only in a script whose top level dispatches on its first argument), every
#         pinned flag is declared by some command — one FAIL (HF) line per broken pin, and one scratch-generator
#         mutant per rule reported with THAT rule's reason; and one scratch-generator mutant per fail-CLOSED FORM
#         rule of the generator's own table parser makes the probe exit 1 with THAT rule's HOST_LIMIT_RULE reason
#   (CK)  cockpit: reports / actions / signals published from docs/cockpit.json minus its source-only keys;
#         janitor-act and the janitor command both outward; a source edit trips --check; one source mutant
#         per fail-CLOSED rule refused with ONE `docs/cockpit.json` line carrying THAT rule's reason; ck-c: the
#         host-surface rules (token / script / argv shape, the pin rule on actions / reports / signals), one mutant
#         per adversarial case plus a read-only run-lock.sh status positive control; and the setup-status pins:
#         the setup-base-branch signal's /modules/<N>/state row is base-branch in a live setup-status.sh run (row 8
#         is refused), its resolve words are /setup subcommands, and its wrong-path / wrong-type / undeclared-flag /
#         exclusive / owner-only-action / duplicate-id mutants are each refused with that rule's reason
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
# Test text spells the install-root variable as @R@; (P)'s leaf() and (HL)'s probes substitute this, the one name.
R_VAR='CLAUDE_PLUGIN_ROOT'

# fixture_copy DIR — the sources the generator reads, copied out of the real plugin tree.
fixture_copy() {
  mkdir -p "$1/docs" "$1/scripts"
  cp -R "$PLUGIN/.claude-plugin" "$PLUGIN/agents" "$PLUGIN/commands" "$PLUGIN/skills" "$PLUGIN/hooks" "$1/"
  cp "$PLUGIN/docs/RESULT_SCHEMAS.md" "$PLUGIN/docs/HOOKS.md" "$1/docs/"
  cp -R "$PLUGIN/docs/result-schemas" "$PLUGIN/docs/command-parts" "$1/docs/"
  cp "$COMMITTED" "$1/capabilities.json"
  # The cockpit source and every script: the generator checks that each declared script exists, and which
  # scripts a command's text names is read against scripts/.
  cp "$PLUGIN/docs/cockpit.json" "$1/docs/"
  rm -rf "$1/scripts"; cp -R "$PLUGIN/scripts" "$1/scripts"
  # ...and each doc a command's run entry names as its `via`, which the generator checks names the script.
  local v; while IFS= read -r v; do mkdir -p "$1/$(dirname "$v")"; cp "$PLUGIN/$v" "$1/$v"; done \
    < <(jq -r '[.commands[].runs[].via | select(. != null)] | unique[]' "$PLUGIN/docs/cockpit.json")
}

# POOL GROUPS (2026-12-11): the cockpit mutants each run the whole generator, which put this file at 286-427 s on a
# quiet CI runner. Its legs run as four pool groups (part-groups-lib.sh): main = every leg but the cockpit mutants,
# ck-a / ck-b = the (CK) fixture legs, split in two, ck-c = the host-surface rule mutants (token / argv / script
# shape, the pin rule on actions / reports / signals). Default: group 1; --group <g>; --all.
BC_PARTS="main ck-a ck-b ck-c"
BC_GROUPS="1=main 2=ck-a 3=ck-b 4=ck-c"
. "$HERE/part-groups-lib.sh"   # pg_select; pg_want; pg_tick
pg_select "$HERE/test-build-capabilities.sh" "$BC_PARTS" "$BC_GROUPS" "$@" || exit 1
echo "== test-build-capabilities: $PG_LABEL =="
BC_DONE=""

if pg_want main; then BC_DONE="$BC_DONE main"; pg_tick main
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
# The per-command (S) predicate, shared with the (CD) probe below. crank: the effect classes in order
# (-1 off the enum); an effect_by key is a declared subcommand, flag or `default`, its class <= effect.
S_CMD_DEF='def crank($x): if $x == "read" then 0 elif $x == "local-write" then 1 elif $x == "outward" then 2 else -1 end;'
S_CMD='. as $c | (.name|type=="string") and (.description == null or (.description|type=="string"))
         and (.effect|type=="string") and crank(.effect) >= 0 and (.exclusive|type=="boolean")
         and ([.needs, .subcommands, .flags] | all(.[]; type == "array" and all(.[]; type == "string") and . == unique))
         and (.effect_by|type=="object")
         and (.effect_by | to_entries | all(.[]; .key as $k | crank(.value) >= 0 and crank(.value) <= crank($c.effect)
              and ($k == "default" or ($c.subcommands + $c.flags | any(.[]; . == $k)))))
         and has("host_limit") and (.host_limit == null or .host_limit == "never_from_host" or .host_limit == "manual_only")
         and (.host_limits|type=="object")
         and (.host_limits | to_entries | all(.[]; .key as $k | (.value == "never_from_host" or .value == "manual_only")
              and ($c.subcommands + $c.flags | any(.[]; . == $k))))'
if jq -e --arg v "$want_version" "$S_CMD_DEF"'
    (.contract_schema_version | type == "number" and . == floor)
    and .plugin_version == $v and (.plugin_version | type == "string")
    and (.host_switch | type == "object" and (keys == ["effect", "env", "state_dir_env"])
         and all(.[]; type == "string" and length > 0))
    and ([.agents, .commands, .skills, .result_schemas, .hooks] | all(type == "array"))
    and (.agents | all('"$S_AGENT"'))
    and (.commands | all('"$S_CMD"'))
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
# Consumption is not emission: supervisor's completion tail "emit[s] a session_end event" into the log
# (an audited NOT_EMITTED hit) is not listed, and launch-pad lists only its own LAUNCH_PAD_RESULT (its
# child spawn prompt's "Output a PLAN_REVIEW_RESULT block" now lives in a split file the scan does not read).
if [ "$(q '.agents[] | select(.name == "loomwright:launch-pad-runner") | .result_blocks | join(",")')" = LAUNCH_PAD_RESULT ] \
   && [ "$(q '.agents[] | select(.name == "loomwright:supervisor-runner") | .result_blocks | join(",")')" = SUPERVISOR_RESULT ]; then
  ok "(A) an audited consumption mention (log event) and a moved child spawn prompt are not listed as an emission"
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
if [ "$blk" = "scripts/guard-backstop.sh,scripts/guard-finalize-publish.sh,scripts/guard-merge-overlap.sh,scripts/guard-path-containment.sh,scripts/guard-test-integrity.sh" ] && [ "$nblk" = "$want_nblk" ] && [ "$nblk" -gt 0 ]; then
  ok "(H) blocking only on command leaves without || true (the guard-test-integrity + guard-finalize-publish + guard-backstop + guard-merge-overlap + guard-path-containment leaves, $nblk)"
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
# Commands spell the install-root variable as @R@; leaf() substitutes the real name (R_VAR, named once at the top).
leaf() {
  local c="${1//@R@/$R_VAR}"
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
grep -v 'MUST emit a `session_end` event' "$PLUGIN/agents/supervisor.md" > "$tmp/ff/agents/supervisor.md"
if cmp -s "$PLUGIN/agents/supervisor.md" "$tmp/ff/agents/supervisor.md"; then no "(F) mutant invalid: supervisor.md has no 'MUST emit a \`session_end\` event' line"
else fcase "a stale NOT_EMITTED audit exception exits 1" "NOT_EMITTED audit entry 'supervisor session_end'"; fi
cp "$PLUGIN/agents/supervisor.md" "$tmp/ff/agents/supervisor.md"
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

# (CD) — command detail (effect / needs / exclusive / subcommands / flags / effect_by), on a fixture_copy
# of the plugin plus one synthetic probe command whose split part alone documents one of its flags.
# BASE — the commit before the generator validated command detail. Its generator, read from git, must
# ACCEPT every mutant below (so each refusal is the new check's, not an older one's). When BASE is not
# in this clone (a depth-1 CI checkout) one `note:` line is printed and only that half is skipped.
BASE="1166b0773a4db1bdb70d8281cdcdff6598f3be4b"
REPO="$(cd "$PLUGIN/.." && pwd)"
old_gen=""
if git -C "$REPO" cat-file -e "$BASE^{commit}" 2>/dev/null \
   && git -C "$REPO" show "$BASE:loomwright/scripts/build-capabilities.sh" > "$tmp/old-gen.sh" 2>/dev/null && [ -s "$tmp/old-gen.sh" ]; then
  old_gen="$tmp/old-gen.sh"
else echo "note: base ${BASE:0:7} is not in this clone — the pre-change generator halves of (CD) and (HL) are skipped"; fi
fixture_copy "$tmp/fc"
mkdir -p "$tmp/fc/docs/command-parts/zz-probe"
PROBE="$tmp/fc/commands/zz-probe.md"
printf -- '---\ndescription: probe\neffect: local-write\nneeds: [git, GH_TOKEN, git]\nexclusive: false\nsubcommands: [purge, list]\nflags: [--dry-run, --only-in-part]\neffect_by: {list: read, --dry-run: read}\n---\nUsage: /zz-probe list | purge [--dry-run]\n<!-- split:begin ../docs/command-parts/zz-probe/part.md -->\n<!-- split:end ../docs/command-parts/zz-probe/part.md -->\n' > "$tmp/probe.md"
printf 'The --only-in-part flag is documented only in this split part.\n' > "$tmp/fc/docs/command-parts/zz-probe/part.md"
cp "$tmp/probe.md" "$PROBE"
# The probe runs no plugin script; its cockpit entry says so (every command declares one).
jq '.commands["zz-probe"] = {runs: [], mentions: []}' "$tmp/fc/docs/cockpit.json" > "$tmp/fc-cockpit.json" && mv "$tmp/fc-cockpit.json" "$tmp/fc/docs/cockpit.json"
bash "$SUT" --root "$tmp/fc" --out "$tmp/cd.json" 2>"$tmp/cd.err"; rc=$?
want_probe='{"approval_steps":[],"description":"probe","effect":"local-write","effect_by":{"--dry-run":"read","list":"read"},"exclusive":false,"flags":["--dry-run","--only-in-part"],"host_limit":null,"host_limits":{},"name":"zz-probe","needs":["GH_TOKEN","git"],"scripts":[],"scripts_by":{},"subcommands":["list","purge"]}'
got_probe="$(jq -cS '.commands[] | select(.name == "zz-probe")' "$tmp/cd.json" 2>/dev/null)"
if [ "$rc" -eq 0 ] && [ "$got_probe" = "$want_probe" ]; then
  ok "(CD) the probe publishes every field: needs/subcommands/flags sorted (codepoint) + de-duplicated, effect_by keys sorted"
else no "(CD) probe entry: rc=$rc got $got_probe want $want_probe err=$(cat "$tmp/cd.err")"; fi
if [ "$rc" -eq 0 ] && jq -e "$S_CMD_DEF"' .commands | all('"$S_CMD"')' "$tmp/cd.json" >/dev/null; then
  ok "(CD) every commands[] entry of the probe fixture satisfies the (S) command predicate"
else no "(CD) the probe fixture fails the (S) command predicate"; fi
# --only-in-part appears in the router only inside its frontmatter (never the body), so only the split
# part's text can satisfy the mention check.
if ! grep -qF -- '--only-in-part' < <(awk 'NR == 1 && $0 == "---" { fm = 1; next } fm { if ($0 == "---") fm = 0; next } { print }' "$tmp/probe.md") \
   && [ "$rc" -eq 0 ] && jq -e '.commands[] | select(.name == "zz-probe") | .flags | index(["--only-in-part"])' "$tmp/cd.json" >/dev/null; then
  ok "(CD) a flag documented ONLY in a split part (absent from the router body) is accepted"
else no "(CD) split-part-only flag: rc=$rc err=$(cat "$tmp/cd.err")"; fi
# cd_mutant <label> <reason needle> <sed expr> — the probe with <sed expr> applied must be refused by the
# generator (exit 1, ONE `build-capabilities: commands/zz-probe.md: ` line carrying THAT rule's reason, no
# output file) and accepted (exit 0) by the pre-change generator.
cd_mutant() {
  sed "$3" "$tmp/probe.md" > "$PROBE"
  if [ ! -s "$PROBE" ] || cmp -s "$tmp/probe.md" "$PROBE"; then no "(CD) $1: mutant invalid (the edit changed nothing)"; cp "$tmp/probe.md" "$PROBE"; return; fi
  rm -f "$tmp/cd.json"
  bash "$SUT" --root "$tmp/fc" --out "$tmp/cd.json" 2>"$tmp/cd.err" >/dev/null; local rc=$?
  local lines; lines="$(wc -l < "$tmp/cd.err" | tr -d ' ')"
  if [ "$rc" -eq 1 ] && [ "$lines" = 1 ] && grep -q '^build-capabilities: commands/zz-probe\.md: ' "$tmp/cd.err" \
     && grep -qF -- "$2" "$tmp/cd.err" && [ ! -e "$tmp/cd.json" ]; then
    ok "(CD) $1: refused with ONE line carrying its own reason"
  else no "(CD) $1: rc=$rc lines=$lines output=$([ -e "$tmp/cd.json" ] && echo written || echo none) err=$(cat "$tmp/cd.err")"; fi
  if [ -n "$old_gen" ]; then
    bash "$old_gen" --root "$tmp/fc" --out "$tmp/cd-old.json" 2>"$tmp/cd-old.err" >/dev/null; rc=$?
    if [ "$rc" -eq 0 ]; then ok "(CD) $1: the pre-change generator (base ${BASE:0:7}) accepts it — the refusal is new"
    else no "(CD) $1: the pre-change generator exits $rc: $(cat "$tmp/cd-old.err")"; fi
  fi
  cp "$tmp/probe.md" "$PROBE"
}
cd_mutant "a missing required key (exclusive)" 'missing required frontmatter key' '/^exclusive:/d'
cd_mutant "an off-enum effect" 'effect is not one of read|local-write|outward' 's/^effect: local-write$/effect: write/'
cd_mutant "an off-enum exclusive" 'exclusive is not true|false' 's/^exclusive: false$/exclusive: maybe/'
cd_mutant "a malformed list (needs without brackets)" 'is not a one-line [a, b] list' 's/^needs: .*$/needs: git, jq/'
cd_mutant "a malformed effect_by map (no braces)" 'effect_by is not a one-line {key: class} map' 's/^effect_by: .*$/effect_by: list: read/'
cd_mutant "an undocumented flag" 'flag is not mentioned in the doc or its split parts' 's/^flags: \[/flags: [--never-documented, /'
cd_mutant "an undocumented subcommand" 'subcommand is not mentioned in the doc or its split parts' 's/^subcommands: \[/subcommands: [nowhere, /'
cd_mutant "an effect_by key that is not declared" 'effect_by key is not a declared subcommand, flag or default' 's/^effect_by: {list: read/effect_by: {status: read/'
cd_mutant "an off-enum effect_by class" 'effect_by class is not one of the effect classes' 's/^effect_by: {list: read/effect_by: {list: write/'
cd_mutant "an effect_by class above effect" "above the command's effect" 's/^effect_by: {list: read/effect_by: {list: outward/'
cd_mutant "a split part that does not exist" 'split part does not exist' 's#^<!-- split:begin ../docs/command-parts/zz-probe/part.md -->$#<!-- split:begin ../docs/command-parts/zz-probe/gone.md -->#'

# (HL) — host limits: the ONE entry-point pin rule (the generator's HOST_LIMIT_RULE table, evaluated by its one
# jq def host_limit_of) through the read-only --host-limit probe. Every pinned invocation is shown limited by the
# real rule AND accepted (null) by a scratch copy of the generator with that one table line deleted, so no pin is
# decorative; the scratch copies only run the probe, never a generation. Tokens spell the install-root variable
# as @R@ (substituted with R_VAR).
hl_re() { printf '%s' "$1" | sed 's/[.]/\\./g'; }
# hl_line <kind> <token> — a sed -E regex for that one table line (`hl <kind> <token> ...`), the token as group 1
hl_line() { printf '^(hl[[:space:]]+%s[[:space:]]+%s)([[:space:]]|$)' "$1" "$(hl_re "$2")"; }
# hl_gen <id> <sed -E program> — HLG = a scratch copy of the generator with the program applied (fails when it
# changed nothing, so a stale pattern can never pass as a deleted pin)
hl_gen() {
  HLG="$tmp/hl-gen-$1.sh"
  sed -E "$2" "$SUT" > "$HLG"
  if [ ! -s "$HLG" ] || cmp -s "$SUT" "$HLG"; then no "(HL) scratch generator $1: the edit changed nothing"; return 1; fi
}
# hl_drop <id> <kind> <token> — HLG = the generator with that one table line deleted
hl_drop() { HLN="$2 $3"; hl_gen "drop-$1" "\\#$(hl_line "$2" "$3")#d"; }
# hl_pin <want> TOKEN... — the real rule limits the invocation to <want>; HLG (its pin deleted) says null
hl_pin() {
  local w="$1" got gotd; shift
  got="$(bash "$SUT" --host-limit "${@//@R@/$R_VAR}" 2>&1)"; gotd="$(bash "$HLG" --host-limit "${@//@R@/$R_VAR}" 2>&1)"
  if [ "$got" = "$w" ] && [ "$gotd" = null ]; then ok "(HL) [$*] => $w, and null with the '$HLN' pin deleted"
  else no "(HL) [$*]: got '$got' want '$w'; with the '$HLN' pin deleted got '$gotd' want null"; fi
}
# hl_want <want> TOKEN... — the real rule's verdict, exit 0
hl_want() {
  local w="$1" got rc; shift
  got="$(bash "$SUT" --host-limit "${@//@R@/$R_VAR}" 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ] && [ "$got" = "$w" ]; then ok "(HL) [$*] => $w"; else no "(HL) [$*]: rc=$rc got '$got' want '$w'"; fi
}
hl_drop automate command /automate
hl_pin never_from_host /automate
hl_pin never_from_host /automate --resume
hl_pin never_from_host /automate --parallel 3
hl_pin never_from_host /AUTOMATE --Resume
hl_pin never_from_host /loomwright:automate --resume
hl_pin never_from_host '/automate --resume'
hl_pin never_from_host '/automate|cat'
hl_drop janitor command /janitor
hl_pin manual_only /janitor
hl_pin manual_only /Janitor --report
hl_drop run-lock script run-lock.sh
hl_pin manual_only run-lock.sh release
hl_pin manual_only run-lock.sh
hl_pin manual_only RUN-LOCK.SH Release
hl_pin manual_only bash '${@R@}/scripts/run-lock.sh' release
hl_pin manual_only bash '"${@R@}"/scripts/run-lock.sh' acquire
hl_pin manual_only run-lock.sh release --force-unlock
hl_pin manual_only '$(run-lock.sh release)'
hl_pin manual_only 'run-lock.sh status;run-lock.sh release'
# An operator, redirect or separator right after the script is its own word, never the read-only first argument:
# the shell runs `run-lock.sh release --force-unlock` for the first, a bare run-lock.sh for the others.
hl_pin manual_only 'run-lock.sh >status release --force-unlock'
hl_pin manual_only run-lock.sh '>status' release
hl_pin manual_only 'bash scripts/run-lock.sh <probe release'
hl_pin manual_only 'run-lock.sh >>liveness acquire'
hl_pin manual_only 'run-lock.sh; status'
hl_pin manual_only 'run-lock.sh && status'
hl_pin manual_only "$(printf 'run-lock.sh\nstatus')"
# A backslash is shell quoting too: dropped like the quotes.
hl_pin manual_only 'run-lock\.sh release'
hl_pin manual_only '\run-lock.sh release'
# `=` splits only a dashed word: `status=x` is not the read-only `status`.
hl_pin manual_only run-lock.sh status=x
hl_pin manual_only run-lock.sh release=status
hl_drop guard-backstop script guard-backstop.sh
hl_pin manual_only guard-backstop.sh
hl_pin manual_only bash scripts/guard-backstop.sh status
# janitor-report.sh `act` runs `run-lock.sh release --force-unlock` (the janitor-act action is manual_only too);
# only its read-only report (--json / --root first) is exempt.
hl_drop janitor-report script janitor-report.sh
hl_pin manual_only bash scripts/janitor-report.sh act --confirm --force-unlock x
hl_pin manual_only bash '${@R@}/scripts/janitor-report.sh' act --confirm x
hl_pin manual_only janitor-report.sh
hl_pin manual_only 'janitor-report.sh >--json act --confirm x'
# Only an allowlisted flag reads up to `=`: a flag not on the list stays limited in its equals form too.
hl_pin manual_only janitor-report.sh --jsonx=1
hl_pin manual_only janitor-report.sh --force-unlock=1
hl_pin manual_only 'janitor-report.sh >--root=/p act --confirm x'
hl_drop guard-arm script guard-arm.sh
hl_pin manual_only guard-arm.sh
hl_pin manual_only '${@R@}/scripts/GUARD-ARM.SH' status
hl_pin manual_only 'true&&guard-arm.sh'
# config-integrity.sh: only its three reading subcommands are exempt, never an approve in any form.
hl_drop config-integrity script config-integrity.sh
hl_pin manual_only config-integrity.sh
hl_pin manual_only bash '${@R@}/scripts/config-integrity.sh' approve --confirm
hl_pin manual_only bash scripts/config-integrity.sh approve --confirm --owner-host studio --expect x
hl_drop next-step script automate-next-step.sh
hl_pin never_from_host automate-next-step.sh
hl_pin never_from_host bash '${@R@}/scripts/automate-next-step.sh' --json
hl_pin never_from_host 'bash scripts/automate-next-step.sh;echo'
hl_pin never_from_host 'scripts/automate-next\-step.sh'
hl_drop gate-eval subcommand gate-eval
hl_pin never_from_host automate-helpers.sh gate-eval
hl_pin never_from_host bash scripts/automate-helpers.sh GATE-EVAL ctx.json
hl_pin never_from_host 'automate-helpers.sh gate-eval;'
hl_pin never_from_host 'automate-helpers.sh gate\-eval'
hl_drop auto-merge flag --auto-merge
hl_pin never_from_host --auto-merge
hl_pin never_from_host --auto-merge=1
hl_pin never_from_host --Auto-Merge
hl_pin never_from_host '--auto\-merge'
hl_drop merge-parked flag --merge-parked
hl_pin never_from_host --merge-parked
hl_pin never_from_host --MERGE-PARKED=yes
# Negative controls: the read-only allowlist, and the commands that never merge.
hl_want null run-lock.sh status
hl_want null run-lock.sh liveness
hl_want null run-lock.sh probe
hl_want null RUN-LOCK.SH STATUS
hl_want null 'run-lock.sh status;'
hl_want null 'run-lock.sh status>/dev/null'
hl_want null '"run-lock.sh" \status'
hl_want null '${@R@}/scripts/run-lock.sh' probe
hl_want null /autonomous
hl_want null /supervisor
hl_want null /supervisor --auto-review
hl_want null automate-helpers.sh backlog
hl_want null bash scripts/janitor-report.sh --json
hl_want null janitor-report.sh --root . --json
# An allowlisted flag reads the same in its equals form (its limited forms are pinned in the sections above).
hl_want null janitor-report.sh --root=/p
hl_want null bash scripts/janitor-report.sh --ROOT=/p --json
hl_want null 'janitor-report.sh --root=/p'
# The published commands[] fields read the same def.
hl_cmd() {
  local got; got="$(q '.commands[] | select(.name == $n) | {host_limit, host_limits}' --arg n "$1" -cS)"
  if [ "$got" = "$2" ]; then ok "(HL) commands[] $1 publishes $2"; else no "(HL) commands[] $1: got $got want $2"; fi
}
hl_cmd automate '{"host_limit":"never_from_host","host_limits":{"--auto-merge":"never_from_host","--merge-parked":"never_from_host"}}'
hl_cmd janitor '{"host_limit":"manual_only","host_limits":{}}'
hl_cmd autonomous '{"host_limit":null,"host_limits":{}}'
hl_cmd supervisor '{"host_limit":null,"host_limits":{}}'
hl_mis=""
while IFS="$(printf '\t')" read -r n pub; do
  [ "$(bash "$SUT" --host-limit "/$n" 2>&1)" = "$pub" ] || hl_mis="$hl_mis $n"
done < <(q '.commands[] | "\(.name)\t\(.host_limit)"')
if [ -z "$hl_mis" ]; then ok "(HL) every commands[] host_limit equals the --host-limit probe of /<name> (one def)"
else no "(HL) commands[] host_limit differs from the probe for:$hl_mis"; fi
if [ -n "$old_gen" ]; then
  bash "$old_gen" --root "$tmp/fx" --out "$tmp/hl-old.json" 2>"$tmp/hl-old.err" >/dev/null; rc=$?
  bash "$old_gen" --host-limit /automate >/dev/null 2>&1; rc_p=$?
  if [ "$rc" -eq 0 ] && [ "$rc_p" -eq 2 ] \
     && [ "$(jq -c '[.commands[] | select(.name == "automate" or .name == "janitor") | has("host_limit") or has("host_limits")]' "$tmp/hl-old.json")" = '[false,false]' ]; then
    ok "(HL) the pre-change generator (base ${BASE:0:7}) publishes no host_limit on /automate or /janitor and has no --host-limit"
  else no "(HL) pre-change generator: rc=$rc probe rc=$rc_p err=$(cat "$tmp/hl-old.err")"; fi
fi
# Both probes are read-only: given a real fixture root and --out, each prints, exits 0 and creates no file (a
# probe that fell through to generation would write --out), and its working dir and TMPDIR stay empty.
mkdir -p "$tmp/hlw/cwd" "$tmp/hlw/tmp"
hl_ro() {  # hl_ro <label> <jq -R -e test on the output line> PROBE-ARGS...
  local l="$1" t="$2" out rc lines; shift 2
  out="$(cd "$tmp/hlw/cwd" && TMPDIR="$tmp/hlw/tmp" bash "$SUT" --root "$tmp/fx" --out "$tmp/hlw/out.json" "$@" 2>&1)"; rc=$?
  lines="$(printf '%s\n' "$out" | wc -l | tr -d ' ')"
  if [ "$rc" -eq 0 ] && [ "$lines" = 1 ] && printf '%s' "$out" | jq -R -e "$t" >/dev/null 2>&1 \
     && [ ! -e "$tmp/hlw/out.json" ] && [ -z "$(find "$tmp/hlw/cwd" "$tmp/hlw/tmp" -mindepth 1 | head -1)" ]; then
    ok "(HL) $l: ONE line, exit 0, no file written, no generation"
  else no "(HL) $l: rc=$rc lines=$lines out=$out out.json=$([ -e "$tmp/hlw/out.json" ] && echo written || echo none)"; fi
  rm -rf "$tmp/hlw/out.json" "$tmp/hlw/cwd/"* "$tmp/hlw/tmp/"*
}
hl_ro "--host-limit /automate --resume" '. == "never_from_host"' --host-limit /automate --resume
hl_ro "--host-limit-rule" 'fromjson | type == "object" and (.commands | type == "object") and (.flags | type == "object")' --host-limit-rule
bash "$SUT" --host-limit >/dev/null 2>&1; rc=$?
if [ "$rc" -eq 2 ]; then ok "(HL) --host-limit with zero tokens: usage error, exit 2"; else no "(HL) --host-limit with zero tokens: rc=$rc"; fi
# Sync: every pinned entry point in the rule is named (backticked) in CAPABILITIES_CONTRACT.md's list.
hl_entries="$(bash "$SUT" --host-limit-rule | jq -r '(.commands, .scripts, .subcommands, .flags) | keys[]')"
hl_undoc=""
while IFS= read -r e; do
  [ -n "$e" ] || continue
  grep -qF -- "\`$e\`" "$PLUGIN/docs/CAPABILITIES_CONTRACT.md" || hl_undoc="$hl_undoc $e"
done <<< "$hl_entries"
if [ -n "$hl_entries" ] && [ -z "$hl_undoc" ]; then ok "(HL) every pinned entry point in the rule is named in CAPABILITIES_CONTRACT.md"
else no "(HL) pinned entry points missing from CAPABILITIES_CONTRACT.md:${hl_undoc:- (the rule printed none)}"; fi

# (HF) — the rule's FORM, against the real tree (never in generation: scripts/test-bump-version.sh runs the real
# generator on a tree with none of these entry points). hl_form GEN ROOT prints one reason per pin of GEN's table
# (read through `GEN --host-limit-rule`) that names nothing real at ROOT; nothing when every pin is real.
hl_form() {
  local gen="$1" root="$2" rule flags
  rule="$(bash "$gen" --host-limit-rule 2>/dev/null)"
  if ! printf '%s' "$rule" | jq -e 'type == "object"' >/dev/null 2>&1; then echo "--host-limit-rule printed no JSON rule"; return; fi
  # Every flag any command declares (its frontmatter `flags: [...]` line), lower-cased.
  flags="$(awk 'FNR == 1 { fm = ($0 == "---"); next }
    fm && $0 == "---" { fm = 0; next }
    fm && /^flags:/ { sub(/^flags:[ \t]*\[/, ""); sub(/\][ \t]*$/, ""); n = split($0, a, ",")
      for (i = 1; i <= n; i++) { gsub(/[ \t]/, "", a[i]); if (a[i] != "") print tolower(a[i]) } }' "$root"/commands/*.md)"
  printf '%s' "$rule" | jq -r '(.commands | keys[] | "command\t\(.)\t-"),
      (.scripts | to_entries[] | "script\t\(.key)\t-", (.value.read_only[] as $w | "word\t\($w)\t\(.key)")),
      (.subcommands | to_entries[] | "word\t\(.key)\t\(.value.script)"),
      (.flags | keys[] | "flag\t\(.)\t-")' \
    | while IFS="$(printf '\t')" read -r k t s; do
        case "$k" in
          command) [ -f "$root/commands/${t#/}.md" ] || echo "pinned command $t has no commands/${t#/}.md" ;;
          script) [ -f "$root/scripts/$t" ] || echo "pinned script $t is not a file under scripts/" ;;
          word) if ! grep -qE "(^|[[:space:](|])${t}[|)]" "$root/scripts/$s" 2>/dev/null; then echo "$t is not a case label of scripts/$s"
                elif [ "${t#-}" != "$t" ] && ! grep -qE '^case "\$(\{1:-\}|1)" in' "$root/scripts/$s"; then
                  echo "$t is a flag, allowed only for scripts/$s if its top level dispatches on its first argument"; fi ;;
          flag) grep -qxF -- "$t" <<<"$flags" || echo "pinned flag $t is declared by no command's flags" ;;
        esac
      done
}
hf_out="$(hl_form "$SUT" "$PLUGIN")"
if [ -z "$hf_out" ]; then ok "(HF) every pin of the real rule names a real command, script, case label or declared flag"
else while IFS= read -r r; do no "(HF) $r"; done <<< "$hf_out"; fi
# hf_mutant <id> <label> <reason> <kind> <token> <stale token> — a scratch generator whose table line names <stale
# token> instead (still well-formed, so the generator itself accepts it) is reported by hl_form with exactly ONE
# line carrying THAT rule's reason.
hf_mutant() { hf_mutant_sed "$1" "$2" "$3" "s#^(hl[[:space:]]+$4[[:space:]]+)$(hl_re "$5")([[:space:]]|\$)#\\1$6\\2#"; }
# hf_mutant_sed <id> <label> <reason> <sed -E program> — the same, for any edit of the table
hf_mutant_sed() {
  hl_gen "hf-$1" "$4" || return
  local out lines; out="$(hl_form "$HLG" "$PLUGIN")"; lines="$(printf '%s\n' "$out" | grep -c .)"
  if [ "$lines" = 1 ] && grep -qF -- "$3" <<<"$out"; then ok "(HF) $2: reported with its own reason"
  else no "(HF) $2: got '$out'"; fi
}
hf_mutant command "a pinned command with no doc" 'pinned command /janitorx has no commands/janitorx.md' command /janitor /janitorx
hf_mutant script "a pinned script that is not a file" 'pinned script guard-backstopx.sh is not a file under scripts/' script guard-backstop.sh guard-backstopx.sh
hf_mutant label "a subcommand word that is not a case label" 'gate-evalx is not a case label of scripts/automate-helpers.sh' subcommand gate-eval gate-evalx
hf_mutant flag "a pinned flag no command declares" "pinned flag --merge-parkedx is declared by no command's flags" flag --merge-parked --merge-parkedx
# run-lock.sh has a `--root)` label but reads its flags in any order, so a read-only flag there is refused.
hf_mutant_sed flag-word "a read-only flag on a script that reads flags in any order" \
  '--root is a flag, allowed only for scripts/run-lock.sh if its top level dispatches on its first argument' \
  's#^(hl[[:space:]]+script[[:space:]]+run-lock[.]sh[[:space:]]+manual_only[[:space:]]+status)#\1 --root#'
# hp_mutant <id> <reason> <sed -E program> — the generator's own table parser fails CLOSED on FORM: a scratch
# generator with that one malformed table line makes even the probe exit 1, stdout empty, stderr naming THAT rule.
# Probe only (no generation). An upper-case entry matters most: input is lower-cased, so it would never match.
hp_mutant() {
  hl_gen "hp-$1" "$3" || return
  local out err rc; out="$(bash "$HLG" --host-limit /x 2>"$tmp/hp.err")"; rc=$?; err="$(cat "$tmp/hp.err")"
  if [ "$rc" -eq 1 ] && [ -z "$out" ] && grep -qF -- "HOST_LIMIT_RULE: $2" <<<"$err"; then ok "(HF) parser refuses $1: exit 1, '$2'"
  else no "(HF) parser $1: rc=$rc out='$out' err='$err' want 'HOST_LIMIT_RULE: $2'"; fi
}
hp_mutant upper-case 'not lower-case' 's#^(hl[[:space:]]+command[[:space:]]+)/janitor#\1/Janitor#'
hp_mutant unknown-kind 'unknown kind' 's#^hl([[:space:]]+)flag([[:space:]]+--merge-parked)#hl\1flags\2#'
hp_mutant bad-limit 'limit is not never_from_host or manual_only' 's#^(hl[[:space:]]+command[[:space:]]+/janitor[[:space:]]+)manual_only#\1never#'
hp_mutant repeated 'entry repeated' 's#^(hl[[:space:]]+script[[:space:]]+)guard-arm[.]sh#\1guard-backstop.sh#'
hp_mutant command-shape 'a command is /<name> and nothing else' 's#^(hl[[:space:]]+command[[:space:]]+)/janitor#\1janitor#'
hp_mutant command-extra 'a command is /<name> and nothing else' 's#^(hl[[:space:]]+command[[:space:]]+/janitor[[:space:]]+manual_only)#\1 --report#'
hp_mutant script-shape 'a script is <file>.sh|.py then read-only words' 's#^(hl[[:space:]]+script[[:space:]]+guard-arm)[.]sh#\1#'
hp_mutant script-word 'a script is <file>.sh|.py then read-only words' 's#^(hl[[:space:]]+script[[:space:]]+run-lock[.]sh[[:space:]]+manual_only[[:space:]]+)status#\1stat=us#'
hp_mutant subcommand-shape 'a subcommand is <word> then its one script' 's#^(hl[[:space:]]+subcommand[[:space:]]+gate-eval[[:space:]]+never_from_host)[[:space:]]+automate-helpers[.]sh#\1#'
hp_mutant flag-shape 'a flag is --<name> and nothing else' 's#^(hl[[:space:]]+flag[[:space:]]+)--auto-merge#\1auto-merge#'
hp_mutant flag-extra 'a flag is --<name> and nothing else' 's#^(hl[[:space:]]+flag[[:space:]]+--auto-merge[[:space:]]+never_from_host)#\1 x#'
hp_mutant subcommand-word 'a subcommand is <word> then its one script' 's#^(hl[[:space:]]+subcommand[[:space:]]+)gate-eval#\1gate.eval#'
hp_mutant subcommand-script 'a subcommand is <word> then its one script' 's#^(hl[[:space:]]+subcommand[[:space:]]+gate-eval[[:space:]]+never_from_host[[:space:]]+automate-helpers)[.]sh#\1#'
hp_mutant subcommand-extra 'a subcommand is <word> then its one script' 's#^(hl[[:space:]]+subcommand[[:space:]]+gate-eval[[:space:]]+never_from_host[[:space:]]+automate-helpers[.]sh)#\1 run-lock.sh#'

# (CK) — the cockpit (reports / actions / signals), generated from docs/cockpit.json. The real contract publishes
# the source minus its source-only keys; janitor-act and the janitor command agree that a picked run-finalize row
# pushes (outward); and one source mutant per fail-CLOSED rule is refused with ONE `docs/cockpit.json` line
# carrying THAT rule's reason and no output file. test-cockpit-reports.sh runs the declared reports themselves.
want_ck="$(jq -S '{reports: [.reports[] | del(.check)], actions: [.actions[] | del(.command)], signals: [.signals[] | .resolve.args = (.resolve.args // [])]}' "$PLUGIN/docs/cockpit.json")"
got_ck="$(jq -S '{reports: .reports, actions: .actions, signals: .signals}' "$tmp/a.json")"
if [ "$want_ck" = "$got_ck" ]; then ok "(CK) reports / actions / signals == docs/cockpit.json minus check / command"
else no "(CK) the published cockpit differs from docs/cockpit.json minus its source-only keys"; fi
if [ "$(q '[.reports[].name] | index("backlog") != null and index("janitor") != null')" = true ]; then
  ok "(CK) the Backlog and Cleanup reports (backlog, janitor) are declared"
else no "(CK) backlog or janitor report missing"; fi
if [ "$(q '[.actions[] | select(.name == "janitor-act") | .effect][0]')" = outward ] \
   && [ "$(q '[.commands[] | select(.name == "janitor") | .effect][0]')" = outward ]; then
  ok "(CK) janitor-act and the janitor command are both outward (a picked run-finalize row pushes its trail)"
else no "(CK) janitor-act / janitor command effect is not outward"; fi
# commands[].scripts / modules: every command carries both; janitor runs janitor-report.sh; setup's modules are its
# declared subcommands plus default, each module's scripts among the command's scripts.
if [ "$(q '.commands | all((.scripts | type) == "array" and (.scripts_by | type) == "object" and (.approval_steps | type) == "array")')" = true ]; then
  ok "(CK) every commands[] entry carries scripts[], scripts_by{} and approval_steps[]"
else no "(CK) a commands[] entry lacks scripts, scripts_by or approval_steps"; fi
if [ "$(q '[.commands[] | select(.name == "janitor") | .scripts[]] | index(["scripts/janitor-report.sh"]) != null')" = true ]; then
  ok "(CK) janitor declares scripts/janitor-report.sh"
else no "(CK) janitor does not declare janitor-report.sh"; fi
if [ "$(q '.commands[] | select(.name == "setup") | (.scripts_by | keys) == (.subcommands | sort) and ((.scripts_by | [.[][]] | unique) as $m | all(.scripts[]; . as $x | $m | index([$x]) == null))')" = true ]; then
  ok "(CK) setup: scripts_by has one key per declared subcommand, and no module script is repeated in scripts"
else no "(CK) setup modules do not match its subcommands or scripts"; fi
# Approvals are per SCRIPT: every command that runs an approval-carrying script publishes the same steps, so
# no command can admit a script whose outward calls go uncarded (e.g. /backlog and automate-helpers.sh gate-eval).
ck_ap_ok="$(jq --slurpfile c "$PLUGIN/capabilities.json" '.approvals as $ap
  | [$c[0].commands[] | .name as $n | (.scripts + [.scripts_by[][]] | unique) as $run
     | ([$run[] | sub("^scripts/"; "") as $x | ($ap[$x] // empty) as $a | $a.why[]
         | {script: ("scripts/" + $x), why: .} + (if $a | has("except") then {except: $a.except} else {} end)] | sort_by(.script, .why))
       == .approval_steps] | all' "$PLUGIN/docs/cockpit.json" 2>/dev/null)"
if [ "$ck_ap_ok" = true ]; then
  ok "(CK) every command publishes the approvals of every script it runs, exactly"
else no "(CK) a command's approval_steps differ from the approvals of the scripts it runs"; fi
if [ "$(q '[.commands[] | select(.name == "backlog" or .name == "orchestrator" or .name == "product-owner") | .approval_steps[] | select(.script == "scripts/automate-helpers.sh")] | length > 0 and all(.except == ["backlog", "item-state"])')" = true ]; then
  ok "(CK) automate-helpers.sh needs approval on every call but backlog / item-state, wherever it is admitted"
else no "(CK) automate-helpers.sh approval is not every-call-but-read-only"; fi
if [ "$(q '[.commands[] | .approval_steps[] | select(.script == "scripts/rules-check.sh") | has("except")] | . != [] and all(. == false)')" = true ]; then
  ok "(CK) rules-check.sh (flags in any order) needs approval on every call"
else no "(CK) rules-check.sh carries an exemption"; fi
if [ "$(q '[.reports[], .actions[], .signals[]] | map(has("check") or has("command")) | any')" = false ]; then
  ok "(CK) no source-only key (check, command) is published"
else no "(CK) a source-only key leaked into the contract"; fi

fi  # main (to the cockpit fixture)

if pg_want ck-a || pg_want ck-b || pg_want ck-c; then
fixture_copy "$tmp/ck"
CKSRC="$tmp/ck/docs/cockpit.json"; cp "$CKSRC" "$tmp/ck-src.json"
fi

# ck_mutant <label> <reason needle> <jq expr over docs/cockpit.json>
ck_mutant() {
  if ! jq "$3" "$tmp/ck-src.json" > "$CKSRC" 2>/dev/null || cmp -s "$tmp/ck-src.json" "$CKSRC"; then
    no "(CK) $1: mutant invalid (jq failed or changed nothing)"; cp "$tmp/ck-src.json" "$CKSRC"; return
  fi
  rm -f "$tmp/ck.json"
  bash "$SUT" --root "$tmp/ck" --out "$tmp/ck.json" 2>"$tmp/ck.err" >/dev/null; local rc=$?
  local lines; lines="$(wc -l < "$tmp/ck.err" | tr -d ' ')"
  if [ "$rc" -eq 1 ] && [ "$lines" = 1 ] && grep -q '^build-capabilities: docs/cockpit\.json: ' "$tmp/ck.err" \
     && grep -qF -- "$2" "$tmp/ck.err" && [ ! -e "$tmp/ck.json" ]; then
    ok "(CK) $1: refused with ONE line carrying its own reason"
  else no "(CK) $1: rc=$rc lines=$lines output=$([ -e "$tmp/ck.json" ] && echo written || echo none) err=$(cat "$tmp/ck.err")"; fi
  cp "$tmp/ck-src.json" "$CKSRC"
}

if pg_want ck-a; then BC_DONE="$BC_DONE ck-a"; pg_tick ck-a
bash "$SUT" --root "$tmp/ck" --check 2>/dev/null; rc=$?
[ "$rc" -eq 0 ] && ok "(CK) the fixture copy regenerates the committed contract" || no "(CK) fixture --check rc=$rc"
jq '.signals[0].explain = "mutated"' "$tmp/ck-src.json" > "$CKSRC"
bash "$SUT" --root "$tmp/ck" --check 2>/dev/null; rc=$?
[ "$rc" -eq 1 ] && ok "(CK) a cockpit source edit trips the staleness gate (--check exit 1)" || no "(CK) cockpit edit not caught by --check (rc=$rc)"
ck_mutant "a section that is not an array" 'reports, actions and signals must each be an array' '.signals = {}'
ck_mutant "an unknown key" 'unknown key' '.reports[0].typo = 1'
ck_mutant "a missing required key" 'missing required key' 'del(.reports[0].scope)'
ck_mutant "a duplicate report name" 'duplicate name' '.reports[1].name = .reports[0].name'
ck_mutant "a script that does not exist" 'script does not exist' '.reports[0].script = "scripts/no-such-report.sh"'
ck_mutant "a script whose name holds .. (not a segment) is refused by the script shape" 'script must be scripts/ plus lowercase plain segments: scripts/no..such.sh' '.reports[0].script = "scripts/no..such.sh"'
ck_mutant "an absolute script" 'script must be plugin-relative' '.reports[0].script = "/bin/sh"'
ck_mutant "a script with a .. segment" 'script must be plugin-relative' '.actions[0].script = "scripts/../scripts/janitor-report.sh"'
ck_mutant "an off-type schema_version" 'schema_version must be a non-negative integer or null' '.reports[0].schema_version = "1"'
ck_mutant "an off-enum host_mode_safe" 'host_mode_safe must be true, false or "unknown"' '.reports[0].host_mode_safe = "yes"'
# An enum or reference value wrapped in an array must not pass as its element (jq `index` would match it).
ck_mutant "an array-wrapped host_mode_safe" 'host_mode_safe must be true, false or "unknown"' '.reports[0].host_mode_safe = [true]'
ck_mutant "an array-wrapped check.format" 'check.format must be json or jsonl' '.reports[1].check.format = ["json"]'
ck_mutant "an array-wrapped action report" 'report is not a declared report' '.actions[0].report = ["janitor"]'
ck_mutant "an array-wrapped signal report" 'report is not a declared report' '.signals[0].report = ["janitor"]'
ck_mutant "an array-wrapped op" 'op must be one of' '.signals[0].op = ["gt"]'
ck_mutant "an array-wrapped severity" 'severity must be info, attention or blocked' '.signals[0].severity = ["attention"]'
ck_mutant "an array-wrapped resolve.action" 'resolve.action is not a declared action' '.signals[0].resolve = {action: ["janitor-act"]}'
ck_mutant "an off-enum scope" 'scope must be checkout, machine or null' '.reports[0].scope = "chekout"'
ck_mutant "a multi-line refuses" 'refuses must be one line of text or null' '.actions[0].refuses = "a\nb"'
ck_mutant "an action with no command" 'command is not a declared command' '.actions[0].command = null'
ck_mutant "a report that is not an object" 'reports[0]: not an object' '.reports[0] = "backlog"'
ck_mutant "an off-enum check.format" 'check.format must be json or jsonl' '.reports[0].check.format = "text"'
ck_mutant "a check field that is not a pointer" 'check.fields key is not a JSON pointer' '.reports[0].check.fields["totals"] = "number"'
ck_mutant "a check field of an unknown type" 'check.fields type must be' '.reports[0].check.fields["/items"] = "list"'
ck_mutant "an action naming an undeclared report" 'report is not a declared report' '.actions[0].report = "nope"'
ck_mutant "an action naming an undeclared command" 'command is not a declared command' '.actions[0].command = "nope"'
ck_mutant "an off-enum action effect" 'effect must be read, local-write or outward' '.actions[0].effect = "write"'
ck_mutant "an action effect above its command's" "effect is above its command's effect" '.actions[0].command = "agent-help"'
ck_mutant "a placeholder missing from needs_input" 'is not in needs_input' '.actions[1].needs_input = ["runfile", "reason"]'
ck_mutant "a needs_input field no arg uses" 'is not used in args' '.actions[0].needs_input = ["spare"]'
# a report that takes input (fill-plan: lane-fill <runfile> --json) holds its placeholders to the action rule
FP='.reports |= map(if .name == "fill-plan" then'
# its position is looked up, so a report added above it does not break the expected message
FP_AT="$(jq -r '[.reports[].name] | index("fill-plan")' "$PLUGIN/docs/cockpit.json")"
ck_mutant "a report placeholder with no needs_input" "reports[$FP_AT]: args: token is not a plain word or placeholder: \"<runfile>\"" "$FP del(.needs_input) else . end)"
ck_mutant "a report needs_input no arg uses" 'needs_input spare is not used in args' "$FP .needs_input += [\"spare\"] else . end)"
ck_mutant "a report placeholder missing from needs_input" 'placeholder <run> is not in needs_input' "$FP .args[1] = \"<run>\" else . end)"
ck_mutant "an empty report needs_input" 'needs_input must be a non-empty array of strings when present' "$FP .needs_input = [] | .args[1] = \"x\" else . end)"
ck_mutant "a report that takes <ids>" 'a report takes no <ids>' "$FP .args[1] = \"<ids>\" | .needs_input = [\"ids\"] else . end)"
ck_mutant "a report placeholder after a non-flag" 'a placeholder must sit at args[1] or follow a value-taking flag' "$FP .args = [\"lane-fill\", \"x\", \"<runfile>\"] else . end)"
ck_mutant "<ids> on an action with no report" '<ids> needs a report' '.actions[0].report = null'
ck_mutant "a signal naming an undeclared report" 'report is not a declared report' '.signals[0].report = "nope"'
ck_mutant "a duplicate signal id" 'duplicate id' '.signals[1].id = .signals[0].id'
ck_mutant "a signal field that is not a pointer" 'field is not a JSON pointer' '.signals[0].field = "summary/actionable"'
ck_mutant "an off-enum op" 'op must be one of' '.signals[0].op = "above"'
ck_mutant "a gt value that is not a number" 'value must be a number' '(.signals[] | select(.id == "backlog-unknown")).value = "0"'
ck_mutant "a non_empty with a value" 'value must be null' '(.signals[] | select(.id == "backlog-stale-runs")).value = 1'
ck_mutant "an off-enum severity" 'severity must be info, attention or blocked' '.signals[0].severity = "high"'
fi  # ck-a

if pg_want ck-b; then BC_DONE="$BC_DONE ck-b"; pg_tick ck-b
ck_mutant "a resolve naming both an action and a command" 'resolve must name exactly one of action or command' '.signals[0].resolve.action = "janitor-act"'
ck_mutant "a resolve naming an undeclared action" 'resolve.action is not a declared action' '.signals[0].resolve = {action: "nope"}'
ck_mutant "a resolve naming an undeclared command" 'resolve.command is not a declared command' '.signals[1].resolve.command = "nope"'
ck_mutant "a resolve flag the command does not declare" 'is not a declared flag of' '.signals[2].resolve.args = ["--never-declared"]'
ck_mutant "an off-type typical_seconds" 'typical_seconds must be a non-negative integer or null' '.reports[0].typical_seconds = "30"'
ck_mutant "a fractional typical_seconds" 'typical_seconds must be a non-negative integer or null' '.reports[0].typical_seconds = 1.5'
ck_mutant "a check that is not an object" 'check must be an object' '.reports[0].check = "json"'
ck_mutant "check.fields that is not an object" 'check.fields must be an object' '.reports[0].check.fields = []'
ck_mutant "a resolve that is not an object" 'resolve must be an object' '.signals[0].resolve = "janitor-act"'
ck_mutant "a resolve with an unknown key" 'resolve: unknown key why' '.signals[0].resolve.why = "x"'
ck_mutant "resolve.args that is not an array of strings" 'resolve.args must be an array of strings' '.signals[2].resolve.args = "--unknown"'
# commands: what each command runs (runs / mentions / modules)
ck_mutant "a command with no entry" 'commands.agent-help: missing' 'del(.commands["agent-help"])'
ck_mutant "an entry for a command that does not exist" 'commands.no-such: not a command' '.commands["no-such"] = {runs: [], mentions: []}'
ck_mutant "a named script declared nowhere" 'names scripts/janitor-report.sh but declares it in neither runs nor mentions' '.commands.janitor.runs |= map(select(.script != "janitor-report.sh"))'
ck_mutant "a declared script the text does not name" 'declares janitor-report.sh but its text does not name it' '.commands.telemetry.mentions += ["janitor-report.sh"]'
ck_mutant "a script in both runs and mentions" 'script declared twice: janitor-report.sh' '.commands.janitor.mentions += ["janitor-report.sh"]'
ck_mutant "a run entry with an unknown key (approvals live in the approvals table)" 'runs entry: unknown key approval' '.commands.janitor.runs[0].approval = [{why: "egress"}]'
ck_mutant "runs that is not an array" 'runs must be an array' '.commands.janitor.runs = {}'
ck_mutant "mentions that is not an array" 'mentions must be an array of script names' '.commands.janitor.mentions = "x.sh"'
ck_mutant "modules that is not an object" 'modules must be an object' '.commands.setup.modules = []'
ck_mutant "a via doc that does not exist" 'via is not a doc under commands/, docs/ or skills/ that exists: docs/NO_SUCH.md' '.commands.dreaming.runs |= map(if has("via") then .via = "docs/NO_SUCH.md" else . end)'
ck_mutant "a via that is a script, not a doc" 'via is not a doc under commands/, docs/ or skills/ that exists: scripts/migrate-branch-mode.sh' '.commands.telemetry.runs += [{script: "meta-sync.sh", via: "scripts/migrate-branch-mode.sh"}]'
ck_mutant "a via doc that does not name its script" 'the via doc docs/PROVIDER_ROUTING.md does not name it' '.commands.telemetry.runs += [{script: "janitor-report.sh", via: "docs/PROVIDER_ROUTING.md"}]'
# approvals: {script: {why, except?}} — per script, every call unless its first argument is exempt
ck_mutant "approvals that is not an object" 'approvals: must be an object keyed by script' '.approvals = []'
ck_mutant "an approval for a script no command runs" 'approvals.classify-risk-nope.sh: not a script any command runs' '.approvals["classify-risk-nope.sh"] = {why: ["egress"]}'
ck_mutant "an approval with an unknown key" 'approvals.janitor-report.sh: unknown key when' '.approvals["janitor-report.sh"].when = ["act"]'
ck_mutant "an off-enum approval why" 'why must be a non-empty array of' '.approvals["janitor-report.sh"].why = ["dangerous"]'
ck_mutant "an array-wrapped approval why" 'why must be a non-empty array of' '.approvals["janitor-report.sh"].why = [["egress"]]'
ck_mutant "an empty approval why" 'why must be a non-empty array of' '.approvals["janitor-report.sh"].why = []'
ck_mutant "a reason listed twice" 'why lists a reason twice' '.approvals["janitor-report.sh"].why = ["egress", "egress"]'
ck_mutant "an empty except" 'except must be a non-empty array of words or flags' '.approvals["janitor-report.sh"].except = []'
ck_mutant "an except that is not a word" 'except must be a non-empty array of words or flags' '.approvals["janitor-report.sh"].except = ["a b"]'
ck_mutant "an except value twice" 'except lists a value twice' '.approvals["janitor-report.sh"].except = ["--json", "--json"]'
ck_mutant "an except typo (not a case label of the script)" 'except acct is not a case label of scripts/janitor-report.sh' '.approvals["janitor-report.sh"].except = ["acct"]'
ck_mutant "a flag except on a script that reads flags in any order" 'except --root is a flag, allowed only for a script whose top level dispatches on its first argument' '.approvals["setup-memory.sh"].except = ["check", "--root"]'
ck_mutant "a module that is not a declared subcommand" 'module nowhere is not a declared subcommand' '.commands.setup.modules.nowhere = []'
ck_mutant "a declared module left out" 'module memory is missing' 'del(.commands.setup.modules.memory)'
ck_mutant "a module script that is not in runs" 'is not in runs' '.commands.setup.modules["base-branch"] += [.commands.setup.mentions[0]]'
# A command doc that starts naming a script the declaration does not list fails generation (the CI rule).
cp "$tmp/ck/commands/telemetry.md" "$tmp/ck-telemetry.md"
printf '\nRun `bash scripts/janitor-report.sh --json` here.\n' >> "$tmp/ck/commands/telemetry.md"
bash "$SUT" --root "$tmp/ck" --out "$tmp/ck.json" 2>"$tmp/ck.err" >/dev/null; rc=$?
if [ "$rc" -eq 1 ] && grep -qF 'commands.telemetry: its text names scripts/janitor-report.sh but declares it in neither runs nor mentions' "$tmp/ck.err"; then
  ok "(CK) a command doc naming an undeclared script fails generation"
else no "(CK) undeclared script in a doc: rc=$rc err=$(cat "$tmp/ck.err")"; fi
cp "$tmp/ck-telemetry.md" "$tmp/ck/commands/telemetry.md"
# How a command's text names a script: a bare name resolves through the one file anywhere under scripts/ that has it
# (lens-run.sh => adapters/providers/lens-run.sh); a bare name two files share names nothing; test-*.sh and a
# token with a `..` segment name nothing.
ck_doc() {  # ck_doc <label> <line appended to commands/telemetry.md> <expected error needle, or "" for a clean build>
  printf '\n%s\n' "$2" >> "$tmp/ck/commands/telemetry.md"
  bash "$SUT" --root "$tmp/ck" --out "$tmp/ck.json" 2>"$tmp/ck.err" >/dev/null; local rc=$?
  if [ -z "$3" ]; then
    if [ "$rc" -eq 0 ]; then ok "(CK) $1"; else no "(CK) $1: rc=$rc err=$(cat "$tmp/ck.err")"; fi
  elif [ "$rc" -eq 1 ] && grep -qF -- "$3" "$tmp/ck.err"; then ok "(CK) $1"
  else no "(CK) $1: rc=$rc err=$(cat "$tmp/ck.err")"; fi
  cp "$tmp/ck-telemetry.md" "$tmp/ck/commands/telemetry.md"
}
ck_doc "a bare name resolves through the script index" 'Run `lens-run.sh` here.' 'its text names scripts/adapters/providers/lens-run.sh but declares it in neither'
mkdir -p "$tmp/ck/scripts/zz-a" "$tmp/ck/scripts/zz-b"; : > "$tmp/ck/scripts/zz-a/zz-dup.sh"; : > "$tmp/ck/scripts/zz-b/zz-dup.sh"
ck_doc "a bare name two scripts share names nothing" 'Run `zz-dup.sh` here.' ''
rm -rf "$tmp/ck/scripts/zz-a" "$tmp/ck/scripts/zz-b"
ck_doc "a test script names nothing" 'See `scripts/test-build-capabilities.sh`.' ''
ck_doc "a token with a .. segment names nothing" 'Run `scripts/../scripts/janitor-report.sh` here.' ''
rm -f "$CKSRC"
bash "$SUT" --root "$tmp/ck" --out "$tmp/ck.json" 2>"$tmp/ck.err" >/dev/null; rc=$?
if [ "$rc" -eq 1 ] && grep -qF 'required source missing: docs/cockpit.json' "$tmp/ck.err"; then ok "(CK) a missing docs/cockpit.json fails CLOSED"
else no "(CK) missing cockpit source: rc=$rc err=$(cat "$tmp/ck.err")"; fi
cp "$tmp/ck-src.json" "$CKSRC"

fi  # ck-b

if pg_want ck-c; then BC_DONE="$BC_DONE ck-c"; pg_tick ck-c
# The host-surface rules: what a host may offer as a button. Allowlists (token, script path, argv shape) and the ONE
# pin rule (host_limit_of) applied to every action, report and signal. One mutant per adversarial case; the evidence
# of each mutant under the pre-change generator is docs/evidence/cockpit-host-rules-mutants.md.
# ck_accept <label> <jq expr over docs/cockpit.json> <jq predicate over the published contract>
ck_accept() {
  if ! jq "$2" "$tmp/ck-src.json" > "$CKSRC" 2>/dev/null || cmp -s "$tmp/ck-src.json" "$CKSRC"; then
    no "(CK) $1: mutant invalid (jq failed or changed nothing)"; cp "$tmp/ck-src.json" "$CKSRC"; return
  fi
  rm -f "$tmp/ck.json"
  bash "$SUT" --root "$tmp/ck" --out "$tmp/ck.json" 2>"$tmp/ck.err" >/dev/null; local rc=$?
  if [ "$rc" -eq 0 ] && [ "$(jq -r "$3" "$tmp/ck.json" 2>/dev/null)" = true ]; then ok "(CK) $1"
  else no "(CK) $1: rc=$rc err=$(cat "$tmp/ck.err")"; fi
  cp "$tmp/ck-src.json" "$CKSRC"
}
# A read-only action on a pinned script: run-lock.sh's first argument `status` is on its read-only allowlist.
LOCK_STATUS='{name: "lock-status", command: "backlog", report: null, script: "scripts/run-lock.sh", args: ["status"], effect: "read", manual_only: false, never_from_host: false, needs_input: [], refuses: "reads the lock only; never takes, breaks or releases it"}'
ck_accept "positive control: read-only run-lock.sh status action accepted" ".actions += [$LOCK_STATUS]" \
  '[.actions[] | select(.name == "lock-status")] | length == 1 and .[0].manual_only == false and .[0].args == ["status"]'
# shapes: keys at every level
ck_mutant "an unknown key on a check" 'reports[0]: check: unknown key extra' '.reports[0].check.extra = 1'
ck_mutant "pin only: an unknown key on a report" 'reports[0]: unknown key typo' '.reports[0].typo = 1'
ck_mutant "pin only: an unknown key on an action" 'actions[0]: unknown key typo' '.actions[0].typo = 1'
ck_mutant "pin only: an unknown key on a signal" 'signals[0]: unknown key typo' '.signals[0].typo = 1'
ck_mutant "pin only: an unknown key on a resolve" 'signals[0]: resolve: unknown key typo' '.signals[0].resolve.typo = 1'
ck_mutant "pin only: a manual_only key on a report" 'reports[0]: unknown key manual_only' '.reports[0].manual_only = true'
ck_mutant "pin only: a manual_only key on a signal" 'signals[0]: unknown key manual_only' '.signals[0].manual_only = true'
# the row placeholder iff the row source
ck_mutant "a report declared with no <ids> in args" 'a report is declared but args has no <ids>' '.actions[0].args = ["act", "--confirm"]'
# tokens: a plain word or exactly a placeholder, anchored \A…\z (one mutant per forbidden character)
ck_mutant "a token holding a space" 'reports[0]: args: token is not a plain word or placeholder: "--json x"' '.reports[0].args[1] = "--json x"'
ck_mutant "a token holding a comma" 'actions[1]: args: token is not a plain word or placeholder: "owner,x"' '.actions[1].args[3] = "owner,x"'
ck_mutant "a token holding =" 'signals[2]: resolve.args: token is not a plain word or placeholder: "state=x"' '.signals[2].resolve.args[1] = "state=x"'
ck_mutant "a token ending in a newline" 'reports[1]: args: token is not a plain word or placeholder: "--json\n"' '.reports[1].args[0] = "--json\n"'
ck_mutant "a token holding a quote" "actions[1]: args: token is not a plain word or placeholder: \"own\\\"er\"" '.actions[1].args[3] = "own\"er"'
ck_mutant "a token holding a slash" 'reports[0]: args: token is not a plain word or placeholder: "a/b"' '.reports[0].args[1] = "a/b"'
ck_mutant "a needs_input name that is not a word" 'actions[1]: needs_input: token is not a plain word or placeholder: "re ason"' \
  '.actions[1].needs_input[1] = "re ason" | .actions[1].args[5] = "<re ason>"'
# action argv shape
ck_mutant "a placeholder as args[0]" 'args[0] must be a literal subcommand word' ".actions += [$LOCK_STATUS + {args: [\"<name>\"], needs_input: [\"name\"]}]"
ck_mutant "an option as args[0]" 'actions[0]: args[0] must be a literal subcommand word' '.actions[0].args = ["--confirm", "act", "<ids>"]'
ck_mutant "an action with no args (no subcommand)" 'args[0] must be a literal subcommand word' ".actions += [$LOCK_STATUS + {args: []}]"
ck_mutant "args[0] that is not a case label of the script" 'actions[0]: args[0] is not a case label of the script: acct' '.actions[0].args[0] = "acct"'
ck_mutant "a free-text placeholder outside a value slot" 'actions[1]: free-text placeholder must follow a value-taking flag: <reason>' \
  '.actions[1].args = ["hold", "<runfile>", "--by", "owner", "<reason>", "--owner-command", "<owner_command>"]'
ck_mutant "a free-text placeholder after a flag the script never names" 'actions[1]: flag before a placeholder does not appear in the script: --zz-undeclared' \
  '.actions[1].args[4] = "--zz-undeclared"'
ck_mutant "a flag that is only a prefix of a flag the script names" 'actions[1]: flag before a placeholder does not appear in the script: --own' \
  '.actions[1].args[4] = "--own"'
# script path shape, and existence in exact case
ck_mutant "pin only: a script with a .. segment" 'script must be plugin-relative' '.actions[0].script = "scripts/sub/../janitor-report.sh"'
ck_mutant "a case-variant script path" 'script must be scripts/ plus lowercase plain segments: scripts/Run-Lock.sh' ".actions += [$LOCK_STATUS + {script: \"scripts/Run-Lock.sh\"}]"
ck_mutant "an upper-case script segment" 'script must be scripts/ plus lowercase plain segments: scripts/AUTOMATE-helpers.sh' '.reports[0].script = "scripts/AUTOMATE-helpers.sh"'
ck_mutant "a dotted script segment" 'script must be scripts/ plus lowercase plain segments: scripts/automate.helpers.sh' '.reports[0].script = "scripts/automate.helpers.sh"'
# Existence is exact-case: a lower-case path whose file on disk is mixed-case does not exist (true for [ -f ] on macOS).
: > "$tmp/ck/scripts/Zz-Case.sh"
ck_mutant "a script whose file differs only in case does not exist" 'script does not exist: scripts/zz-case.sh' '.reports[0].script = "scripts/zz-case.sh"'
rm -f "$tmp/ck/scripts/Zz-Case.sh"
# actions carry the ONE pin rule; an owner-only flag set needs manual_only
ck_mutant "run-lock.sh release --owner <owner> offered as manual_only false" 'action is weaker than the host-limit rule (manual_only)' \
  ".actions += [$LOCK_STATUS + {name: \"lock-release\", args: [\"release\", \"--owner\", \"<owner>\"], needs_input: [\"owner\"], effect: \"local-write\"}]"
ck_mutant "never_from_host without manual_only" 'never_from_host requires manual_only' ".actions += [$LOCK_STATUS + {never_from_host: true}]"
# owner_tap_only: a host that does not know the key must still read an action it never runs by itself
ck_mutant "owner_tap_only without never_from_host" 'owner_tap_only must be true and requires never_from_host' ".actions += [$LOCK_STATUS + {manual_only: true, owner_tap_only: true}]"
ck_mutant "owner_tap_only false" 'owner_tap_only must be true and requires never_from_host' ".actions += [$LOCK_STATUS + {manual_only: true, never_from_host: true, owner_tap_only: false}]"
[ "$(jq -c '[.actions[] | select(has("owner_tap_only")) | {name, manual_only, never_from_host, owner_tap_only}]' "$(cd "$(dirname "$0")/.." && pwd)/capabilities.json")" = '[{"name":"config-approve","manual_only":true,"never_from_host":true,"owner_tap_only":true},{"name":"config-revoke","manual_only":true,"never_from_host":true,"owner_tap_only":true}]' ] \
  && ok "(CK) config-approve and config-revoke are published, and are the only owner_tap_only actions" || no "(CK) owner_tap_only actions in capabilities.json are not exactly config-approve and config-revoke"
ck_mutant "effect outward without manual_only" 'effect outward requires manual_only' ".actions += [$LOCK_STATUS + {effect: \"outward\"}]"
ck_mutant "refuses null without manual_only" 'refuses null requires manual_only' ".actions += [$LOCK_STATUS + {refuses: null}]"
# reports only read
ck_mutant "a report running run-lock.sh release" 'reports[0]: report invocation carries a host limit (manual_only)' '.reports[0].script = "scripts/run-lock.sh" | .reports[0].args = ["release"]'
ck_mutant "a report running automate-helpers.sh gate-eval" 'reports[0]: report invocation carries a host limit (never_from_host)' '.reports[0].args = ["gate-eval", "--json"]'
ck_mutant "a report passing --confirm" 'reports[1]: report passes --confirm' '.reports[1].args = ["--json", "--confirm"]'
ck_mutant "a report passing --confirm=<value>" 'reports[1]: report passes --confirm' '.reports[1].args = ["--json", "--confirm=yes"]'
# signals never resolve to an owner-only target
ck_mutant "pin only: a signal resolving to a script" 'signals[0]: resolve must name exactly one of action or command' '.signals[0].resolve = {script: "scripts/janitor-report.sh"}'
ck_mutant "a signal resolving to /automate" 'signals[0]: signal resolves to an exclusive command' '.signals[0].resolve = {command: "automate"}'
ck_mutant "a signal resolving to /automate --resume" 'signals[0]: signal resolves to an exclusive command' '.signals[0].resolve = {command: "automate", args: ["--resume"]}'
ck_mutant "a signal resolving to /janitor" 'signals[0]: signal resolves to a host-limited command' '.signals[0].resolve = {command: "janitor"}'
MERGE_PR='{name: "merge-pr", command: "automate", report: null, script: "scripts/automate-helpers.sh", args: ["gate-eval", "<url>"], effect: "outward", manual_only: true, never_from_host: true, needs_input: ["url"], refuses: "parks unless every trusted-merge condition holds"}'
FORCE_UNLOCK='{name: "run-lock-force-unlock", command: "automate", report: null, script: "scripts/run-lock.sh", args: ["release", "--force-unlock", "--owner", "<owner>"], effect: "local-write", manual_only: true, never_from_host: false, needs_input: ["owner"], refuses: "breaks only the named owner lock"}'
ck_mutant "a signal resolving to a never_from_host action (merge-pr)" 'signals[0]: signal resolves to a manual_only or never_from_host action' \
  ".actions += [$MERGE_PR] | .signals[0].resolve = {action: \"merge-pr\"}"
ck_mutant "a signal resolving to a manual_only action (run-lock-force-unlock)" 'signals[0]: signal resolves to a manual_only or never_from_host action' \
  ".actions += [$FORCE_UNLOCK] | .signals[0].resolve = {action: \"run-lock-force-unlock\"}"
ck_accept "positive control: a signal resolving to a plain action (lock-status) accepted" \
  ".actions += [$LOCK_STATUS] | .signals[0].resolve = {action: \"lock-status\"}" \
  '.signals[0].resolve.action == "lock-status" and ([.actions[] | select(.name == "lock-status")] | length == 1)'
# Fixture-file mutants: each edits a command doc in the fixture tree, then restores it.
cp "$tmp/ck/commands/automate.md" "$tmp/ck-automate.md"
sed 's/^exclusive: true$/exclusive: false/' "$tmp/ck-automate.md" > "$tmp/ck/commands/automate.md"
if cmp -s "$tmp/ck-automate.md" "$tmp/ck/commands/automate.md"; then no "(CK) /automate exclusive flip: fixture edit changed nothing"
else ck_mutant "a signal resolving to /automate with exclusive off (still host-limited)" 'signals[0]: signal resolves to a host-limited command' '.signals[0].resolve = {command: "automate"}'; fi
cp "$tmp/ck-automate.md" "$tmp/ck/commands/automate.md"
# --auto-merge declared on /backlog: the commands check needs the doc body to name a declared flag, so both edits.
cp "$tmp/ck/commands/backlog.md" "$tmp/ck-backlog.md"
{ sed 's/^flags: \[\(.*\)\]$/flags: [\1, --auto-merge]/' "$tmp/ck-backlog.md"; printf '\nNever pass --auto-merge here.\n'; } > "$tmp/ck/commands/backlog.md"
if ! grep -q '^flags: \[.*--auto-merge\]$' "$tmp/ck/commands/backlog.md"; then no "(CK) /backlog --auto-merge: fixture flag edit did not apply"
else ck_mutant "a signal passing a host-limited flag (/backlog --auto-merge)" 'signals[0]: signal passes a host-limited flag' '.signals[0].resolve = {command: "backlog", args: ["--auto-merge"]}'; fi
cp "$tmp/ck-backlog.md" "$tmp/ck/commands/backlog.md"
# setup-base-branch: RFC 6901 addresses setup-status.sh's modules[] by position, so the signal reads row N.
# ss_signal_pin <cockpit-json> — passes only when row N of a live, offline setup-status.sh run (a scratch git
# checkout, stdin closed) is base-branch with a string state, N read from the signal's /modules/<N>/state field;
# prints why on a fail. A reorder of skills/setup/SKILL.md's module table fails here, never silently.
ss_signal_pin() {
  local f n out
  f="$(jq -r '[.signals[] | select(.id == "setup-base-branch")] | if length == 1 then .[0].field else "" end' "$1")"
  case "$f" in /modules/*/state) n="${f#/modules/}"; n="${n%/state}" ;; *) echo "field '$f' is not /modules/<N>/state"; return 1 ;; esac
  case "$n" in ''|*[!0-9]*|0?*) echo "field $f has no row index"; return 1 ;; esac
  if [ ! -d "$tmp/ss-co/.git" ]; then
    mkdir -p "$tmp/ss-co"
    git -C "$tmp/ss-co" init -q -b main 2>/dev/null || git -C "$tmp/ss-co" init -q
  fi
  out="$(bash "$HERE/setup-status.sh" --json --root "$tmp/ss-co" </dev/null)"
  [ "$(jq -r --argjson n "$n" '.modules[$n].module == "base-branch" and (.modules[$n].state | type) == "string"' <<<"$out" 2>/dev/null)" = true ] \
    && return 0
  echo "row $n is $(jq -r --argjson n "$n" '.modules[$n].module // "absent"' <<<"$out" 2>/dev/null), not base-branch"; return 1
}
if why="$(ss_signal_pin "$PLUGIN/docs/cockpit.json")"; then
  ok "(CK) setup-base-branch: its /modules/<N>/state row is base-branch (string state) in a live setup-status.sh run"
else no "(CK) setup-base-branch row pin: $why"; fi
jq '(.signals[] | select(.id == "setup-base-branch")).field = "/modules/8/state"' "$PLUGIN/docs/cockpit.json" > "$tmp/ss-row8.json"
if why="$(ss_signal_pin "$tmp/ss-row8.json")"; then no "(CK) setup-base-branch row pin passed a signal on row 8"
else case "$why" in
  "row 8 is statusline, not base-branch") ok "(CK) setup-base-branch row pin refuses /modules/8/state ($why)" ;;
  *) no "(CK) setup-base-branch on row 8 failed for another reason: $why" ;;
esac; fi
# Its non-dashed resolve words must be /setup subcommands (the generator checks dashed args against flags only).
if [ "$(jq -r --slurpfile c "$COMMITTED" '([$c[0].commands[] | select(.name == "setup") | .subcommands[]]) as $sub
      | [.signals[] | select(.id == "setup-base-branch")] as $s
      | ($s | length) == 1 and $s[0].resolve.command == "setup"
        and ([$s[0].resolve.args[] | select(startswith("-") | not)] | length > 0 and all(. as $a | $sub | any(.[]; . == $a)))' \
      "$PLUGIN/docs/cockpit.json")" = true ]; then
  ok "(CK) setup-base-branch: every resolve word is a subcommand of /setup in the committed contract"
else no "(CK) setup-base-branch: a resolve word is not a /setup subcommand (or the signal is not one /setup signal)"; fi
SSB='(.signals[] | select(.id == "setup-base-branch"))'
ck_mutant "setup-base-branch: a field that is not a pointer" 'field is not a JSON pointer' "$SSB.field = \"modules[9].state\""
ck_mutant "setup-base-branch: gt on a string value" 'value must be a number for gt' "$SSB.op = \"gt\""
ck_mutant "setup-base-branch: a dashed resolve arg /setup does not declare" 'is not a declared flag of setup' "$SSB.resolve.args = [\"--base-branch\"]"
ck_mutant "setup-base-branch: resolving to /automate" 'signal resolves to an exclusive command' "$SSB.resolve = {command: \"automate\"}"
ck_mutant "setup-base-branch: resolving to janitor-act" 'signal resolves to a manual_only or never_from_host action' "$SSB.resolve = {action: \"janitor-act\"}"
ck_mutant "a second setup-status signal with a duplicate id" 'duplicate id' ".signals += [$SSB + {field: \"/modules/10/state\"}]"
bash "$SUT" --root "$tmp/ck" --check 2>/dev/null; rc=$?
[ "$rc" -eq 0 ] && ok "(CK) the fixture is restored after the ck-c mutants" || no "(CK) fixture not restored after ck-c (--check rc=$rc)"
fi  # ck-c

if pg_want main; then
# (Z)
bash "$SUT" --bogus >/dev/null 2>&1; rc=$?
if [ "$rc" -eq 2 ]; then ok "(Z) unknown argument: exit 2"; else no "(Z) rc=$rc"; fi

fi  # main (Z)
pg_tick
[ "$BC_DONE " = "$PG_SEL" ] || no "parts run ($BC_DONE) differ from the parts selected ($PG_SEL)"
echo
echo "test-build-capabilities: $pass passed, $fail failed ($PG_LABEL)"
[ "$fail" -eq 0 ]
