declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# ---- SJ: lane-status JSON for the Orca panel (lane-status-json-run-status-list-inbox) ---------------------------
# run_status / active / park_reason / hold / fill on `--json` (SJ1–SJ3), `--list [--json] [--root <dir>] [--all]` (SJ4–SJ6),
# `--inbox --json` (SJ7) and `--resources --json` (SJ8), each compared with a committed golden under
# fixtures/lane-status-json/ after ONE normaliser (sj_norm). SJ9 is the brief's mandatory mutation control: a
# bundle copy with run_status hard-coded to "running" turns the paused and done goldens red. Every fixture lives
# under $T/sj; no other part's fixture is read or written. Goldens are (re)written only with WRITE_GOLDENS=1, a
# local seam that CI never sets: the leg then still compares, against the file it just wrote.
SJR="$T/sj"; SJA="$SJR/primary/.supervisor/automate"; SJL="$SJR/lanes"; SJG="$HERE/fixtures/lane-status-json"
: "${MUT:=$T/mut}"; mkdir -p "$SJA" "$SJL" "$MUT"   # $MUT: part 01's mutant dir
SJ_HDR="$(printf '#lane\tpath\titem\trun_id\tpid\tpid_start\tsession_id\tstate\tlast_launch_utc\tblocked_reason')"
# sj_norm — the ONE normaliser: the suite's absolute dir becomes <T>, a generated_at stamp <TS>
sj_norm() { sed -e "s|$T|<T>|g" -e 's/"generated_at":"[^"]*"/"generated_at":"<TS>"/g'; }
# sj_gold <leg> <golden stem> <actual> — <actual>, normalised, equals fixtures/lane-status-json/<stem>.golden
sj_gold() {
  local g="$SJG/$2.golden" a; a="$(printf '%s\n' "$3" | sj_norm)"
  if [ "${WRITE_GOLDENS:-0}" = 1 ]; then mkdir -p "$SJG"; printf '%s\n' "$a" > "$g"; fi
  check "$1" "$a" "$(cat "$g" 2>/dev/null)"
}
# sjs <args> — lane-status through the entry point ($SJ_S: a mutant), stderr dropped
sjs() { bash "${SJ_S:-$S}" lane-status "$@" 2>/dev/null; }
sj_proj() { jq -c '{parent_run_id, run_status, active, park_reason}' 2>&1; }
# sj_parent <dir> <id> <## Status> <pause_reason> [<## Progress body>] — a coordinator run file <dir>/<id>.md
sj_parent() {
  printf '# Automate Run: %s\n\n## Status: %s\n\n## Run Config\n- mode: safe | limit: 5 | trust_unprotected: false\n- parallel: 2\n\n## Queue\n- [ ] reqs/a.md\n\n## Current\n- item: null | status: null | pr: null | branch: null\n- pause_reason: %s\n\n## Progress\n%s\n' \
    "$2" "$3" "$4" "${5:-- 2026-11-02T10:00:00Z run created}" > "$1/$2.md"
}
# sj_table <id> <lane>... — a lane table for parent <id> in $SJA, one `created` row per lane (path $SJL/<id>/<lane>)
sj_table() {
  local id="$1" l; shift
  { printf '%s\n' "$SJ_HDR"
    for l in "$@"; do printf '%s\t%s\treqs/a.md\t%s-%s\t-\t-\t-\tcreated\t-\t-\n' "$l" "$SJL/$id/$l" "$id" "$l"; done; } > "$SJA/$id.lanes"
}

# SJ1 run state on a one-row lane-table document: running · paused (park_reason) · done · unreadable run file
SJ_RUN=automate-2026-11-02-100001; SJ_PAU=automate-2026-11-02-100002; SJ_DON=automate-2026-11-02-100003
SJ_GONE=automate-2026-11-02-100004; SJ_NT=automate-2026-11-02-100005
sj_parent "$SJA" "$SJ_RUN" running null "- 2026-11-02T10:00:01Z run created"; sj_table "$SJ_RUN" L1
sj_parent "$SJA" "$SJ_PAU" paused token_ceiling; sj_table "$SJ_PAU" L1
sj_parent "$SJA" "$SJ_DON" done null; sj_table "$SJ_DON" L1
sj_table "$SJ_GONE" L1   # its parent run file never written: the lane table is there, the run file is not
sj_parent "$SJA" "$SJ_NT" paused limit_reached   # no lane table beside it
sj_gold "SJ1a running run ⇒ run_status running, active true, park_reason null" run-running "$(sjs "$SJA/$SJ_RUN.md" --json | sj_proj)"
sj_gold "SJ1b paused run ⇒ run_status paused, active false, park_reason = pause_reason" run-paused "$(sjs "$SJA/$SJ_PAU.md" --json | sj_proj)"
sj_gold "SJ1c done run ⇒ run_status done, active false, park_reason null" run-done "$(sjs "$SJA/$SJ_DON.md" --json | sj_proj)"
sj_gold "SJ1d lane table present, parent run file gone ⇒ null / false / null" run-unreadable "$(sjs "$SJA/$SJ_GONE.md" --json | sj_proj)"
# SJ2 the added --json key assertion: the five keys (hold and fill too) ride the full document, appended after `lanes`, every
# pre-existing key still in its place
check "SJ2 lane-table --json: the base keys in order, then run_status / active / park_reason / hold / fill" \
  "$(sjs "$SJA/$SJ_RUN.md" --json | jq -c 'keys_unsorted' 2>&1)" \
  '["schema_version","parent_run_id","primary","generated_at","run_started_at","utc_offset_s","waves","wave_mode","next_wave","machine","memory_pressure","keep_awake_suggestion","lanes","run_status","active","park_reason","hold","fill","parallel"]'
# SJ3 no lane table: the keys come from a readable <parent_runfile>; none given ⇒ null / false / null
sj_gold "SJ3 no lane table, readable <parent_runfile> ⇒ its run state" no-table "$(sjs "$SJA/$SJ_NT.md" --json | sj_proj)"
check "SJ3b no lane table, the base keys unchanged and first" "$(sjs "$SJA/$SJ_NT.md" --json | jq -c 'keys_unsorted' 2>&1)" \
  '["schema_version","parent_run_id","machine","lanes","run_status","active","park_reason","hold","fill","parallel"]'
check "SJ3c no lane table, an absent <parent_runfile> ⇒ null / false / null" \
  "$(sjs "$SJA/none.md" --json | sj_proj)" '{"parent_run_id":null,"run_status":null,"active":false,"park_reason":null}'
printf '# Automate Run: x\n\n## Status: stopping\n\n## Progress\n' > "$SJA/odd.md"
check "SJ3d a ## Status outside running | done | paused ⇒ null, never guessed" \
  "$(sjs "$SJA/odd.md" --json | sj_proj)" '{"parent_run_id":null,"run_status":null,"active":false,"park_reason":null}'
rm -f "$SJA/odd.md"

# SJ4–SJ6 --list: coordinator runs only (a `# Automate Run:` title AND `- parallel: <N>` inside ## Run Config)
SJLR="$SJR/list"; SJLA="$SJLR/.supervisor/automate"; mkdir -p "$SJLA"
sj_parent "$SJLA" automate-2026-11-05-090000 running null "- 2026-11-05T09:00:00Z run created"
sj_parent "$SJLA" automate-2026-11-04-090000 paused limit_reached "- 2026-11-04T09:00:00Z run created"
sj_parent "$SJLA" automate-2026-11-04-090001 paused rate_limit "- 2026-11-04T09:00:00Z run created"   # same start: ties by id, descending
sj_parent "$SJLA" automate-2026-11-06-090000 done null "- 2026-11-06T09:00:00Z run created"            # newest, listed only with --all
sj_parent "$SJLA" automate-2026-11-07-090000 stopping null "- run created by hand, no timestamp"        # status + start both null
# not coordinator runs: a sequential run (its `- parallel:` line is outside ## Run Config) and a titled-less report
printf '# Automate Run: seq\n\n## Status: running\n\n## Run Config\n- mode: safe\n\n## Notes\n- parallel: 2\n\n## Progress\n- 2026-11-08T09:00:00Z run created\n' > "$SJLA/automate-2026-11-08-090000.md"
printf '# Merge readiness\n\n## Run Config\n- parallel: 2\n' > "$SJLA/automate-2026-11-05-090000.merge-readiness.md"
sj_gold "SJ4a --list --json: running + paused only, newest first, ties by id descending" list-active "$(sjs --list --json --root "$SJLR")"
sj_gold "SJ4b --list --all --json: every coordinator run, done + out-of-enum (null status / start) last" list-all "$(sjs --list --all --json --root "$SJLR")"
sj_gold "SJ4c --list --all text: one '<id> <status> <start|-> <run_file>' line per run" list-all-text "$(sjs --list --all --root "$SJLR")"
check "SJ4d --root defaults to the current directory" "$(cd "$SJLR" && sjs --list --json)" "$(sjs --list --json --root "$SJLR")"
mkdir -p "$SJR/empty/.supervisor/automate"; cp "$SJLA/automate-2026-11-08-090000.md" "$SJR/empty/.supervisor/automate/"
sj_gold "SJ5a --list --json: only non-coordinator run files ⇒ []" list-empty "$(sjs --list --json --root "$SJR/empty")"
mkdir -p "$SJR/nodir"
sj_gold "SJ5b --list --json: no .supervisor/automate/ ⇒ []" list-nodir "$(sjs --list --json --root "$SJR/nodir")"
out="$(sjs --list --root "$SJR/nodir"; echo "rc=$?")"
check "SJ5c --list text with no runs prints nothing, exit 0" "$out" "rc=0"
check "SJ5d --list --json on an unreadable --root ⇒ [], exit 0" "$(sjs --list --json --root "$SJR/absent"; echo "rc=$?")" "[]
rc=0"
check "SJ5e --list's run_started_at is the value lane-status --json reports (one shared helper)" \
  "$(sjs --list --all --json --root "$SJR/primary" | jq -r --arg id "$SJ_RUN" '.[] | select(.parent_run_id == $id) | .run_started_at' 2>&1)" \
  "$(sjs "$SJA/$SJ_RUN.md" --json | jq -r '.run_started_at' 2>&1)"
out="$(bash "$S" lane-status "$SJA/$SJ_RUN.md" --list 2>&1 >/dev/null; echo "rc=$?")"
check "SJ6a --list with a <parent_runfile> ⇒ a usage: line on stderr, exit 2" "$out" "usage: lane-status --list [--json] [--root <dir>] [--all]
rc=2"
check "SJ6b --root without --list ⇒ exit 2" "$(sjs --root "$SJLR" >/dev/null; echo $?)" 2
check "SJ6c --all without --list ⇒ exit 2" "$(sjs "$SJA/$SJ_RUN.md" --all >/dev/null; echo $?)" 2
check "SJ6d --list --root with no value ⇒ exit 2, nothing on stdout" "$(sjs --list --root; echo "rc=$?")" "rc=2"

# SJ7 --inbox --json: L1 holds a readable call (two questions), an unreadable one and an answered one; L2 is held
# scope_hold — every row from the text view's one row source (_lanes_inbox_rows)
SJ_IB=automate-2026-11-03-100000; sj_parent "$SJA" "$SJ_IB" running null; sj_table "$SJ_IB" L1 L2
SJQ="$SJL/$SJ_IB/L1/.supervisor/inbox"; mkdir -p "$SJQ/questions" "$SJQ/answers"
printf '{"id":"toolu_a","asked_at":"2026-11-03T10:00:00Z","questions":[{"question":"Which path?","header":"Path","options":[{"label":"A","description":"first"},{"label":"B"}]},{"question":"Anything else?","options":[]}]}\n' > "$SJQ/questions/toolu_a.json"
printf '{not json\n' > "$SJQ/questions/toolu_b.json"
printf '{"id":"toolu_c","asked_at":"2026-11-03T08:00:00Z","questions":[{"question":"Answered?","header":"Done","options":[{"label":"Y"}]}]}\n' > "$SJQ/questions/toolu_c.json"
printf '{"answers":{"0":"Y"}}\n' > "$SJQ/answers/toolu_c.json"
mkdir -p "$SJL/$SJ_IB/L2/.supervisor/automate"
printf '# Automate Run: %s-L2\n\n## Status: paused\n\n## Current\n- item: reqs/a.md | status: running | pr: null\n- pause_reason: scope_hold\n\n## Progress\n- 2026-11-03T09:00:00Z picked reqs/a.md\n- 2026-11-03T09:30:00Z scope_hold — brief saved; held before the Supervisor phase\n' "$SJ_IB" \
  > "$SJL/$SJ_IB/L2/.supervisor/automate/$SJ_IB-L2.md"
sj_gold "SJ7a --inbox --json: one entry per question, the text view's rows and order (scope hold, unreadable)" inbox "$(sjs "$SJA/$SJ_IB.md" --inbox --json)"
check "SJ7b … as many entries as the text view's question lines" \
  "$(sjs "$SJA/$SJ_IB.md" --inbox --json | jq '.questions | length' 2>&1)" "$(sjs "$SJA/$SJ_IB.md" --inbox | grep -c '^[0-9u]' | tr -d ' ')"
check "SJ7c --inbox --json with no lane table ⇒ the empty object, exit 0" "$(sjs "$SJA/none.md" --inbox --json; echo "rc=$?")" \
  '{"schema_version":1,"parent_run_id":null,"questions":[]}
rc=0'
SJ_IB2=automate-2026-11-03-110000; sj_parent "$SJA" "$SJ_IB2" running null; sj_table "$SJ_IB2" L1 L2
mkdir -p "$SJL/$SJ_IB2/L1/.supervisor/inbox/questions" "$SJL/$SJ_IB2/L2/.supervisor/inbox/questions"
printf '{"asked_at":"2026-11-03T11:00:00Z","questions":["not an object"]}\n' > "$SJL/$SJ_IB2/L1/.supervisor/inbox/questions/toolu_s.json"
printf '{"asked_at":"2026-11-03T11:01:00Z","questions":[{"question":"Plain options?","header":"Opts","options":["x",{"label":"Y"},7]}]}\n' > "$SJL/$SJ_IB2/L1/.supervisor/inbox/questions/toolu_o.json"
printf '{"asked_at":"2026-11-03T11:02:00Z","questions":[{"question":"Ship it?","header":"Ship","options":[{"label":"Yes"},{"label":"No"}]}]}\n' > "$SJL/$SJ_IB2/L2/.supervisor/inbox/questions/toolu_r.json"
# SJ7d each question fails on its own: a non-object question is ONE null entry, string options are skipped,
# and L2's readable question beside them survives (never a whole-document `questions: null`)
sj_gold "SJ7d --inbox --json: a shape-malformed question file beside a readable lane ⇒ one null entry, the rest intact" \
  inbox-malformed "$(sjs "$SJA/$SJ_IB2.md" --inbox --json)"
check "SJ7e … exit 0, and L2's readable question is listed" \
  "$(sjs "$SJA/$SJ_IB2.md" --inbox --json | jq -r '.questions[] | select(.lane == "L2") | .question' 2>&1; echo "rc=$?")" "Ship it?
rc=0"
# SJ7f a question or header that is not a string is null (the schema's string | null), never passed through
SJ_IB3=automate-2026-11-03-120000; sj_parent "$SJA" "$SJ_IB3" running null; sj_table "$SJ_IB3" L1
mkdir -p "$SJL/$SJ_IB3/L1/.supervisor/inbox/questions"
printf '{"asked_at":"2026-11-03T12:00:00Z","questions":[{"question":5,"header":["h"],"options":[{"label":"A"}]},{"question":{"x":1},"header":{"a":1}},{"question":"Kept?","header":7}]}\n' \
  > "$SJL/$SJ_IB3/L1/.supervisor/inbox/questions/toolu_n.json"
sj_gold "SJ7f --inbox --json: a non-string question / header ⇒ null, its options and the string fields kept" \
  inbox-nonstring "$(sjs "$SJA/$SJ_IB3.md" --inbox --json)"

# SJ7g card #244 (2026-12-18, lane L3 "Which fixes"): a question file asking multiSelect: true reads multiSelect: true
# in --inbox --json, so a host offers several labels and sends them comma-joined — the reading lane-answer validates
# (_lanes_validate_answers); every other question (absent, false, a non-boolean "true") reads false
SJ_IB4=automate-2026-11-03-130000; sj_parent "$SJA" "$SJ_IB4" running null; sj_table "$SJ_IB4" L3
mkdir -p "$SJL/$SJ_IB4/L3/.supervisor/inbox/questions"
printf '{"asked_at":"2026-11-03T13:00:00Z","questions":[{"question":"Which fixes?","header":"AUT-FIX","multiSelect":true,"options":[{"label":"Fix A"},{"label":"Fix B"},{"label":"Fix C"}]},{"question":"Ship?","header":"Ship","multiSelect":false,"options":[{"label":"Yes"}]},{"question":"Plain?","options":[{"label":"P"}]},{"question":"Stringy?","multiSelect":"true","options":[{"label":"S"}]}]}\n' \
  > "$SJL/$SJ_IB4/L3/.supervisor/inbox/questions/toolu_m.json"
check "SJ7g --inbox --json carries each question's multiSelect (card #244: true for the multiSelect question, false for the rest)" \
  "$(sjs "$SJA/$SJ_IB4.md" --inbox --json | jq -c '[.questions[] | [.header, .multiSelect]]' 2>&1)" \
  '[["AUT-FIX",true],["Ship",false],[null,false],[null,false]]'
check "SJ7h … the same reading as lane-status --json items[].multiSelect" \
  "$(sjs "$SJA/$SJ_IB4.md" --inbox --json | jq -c '[.questions[].multiSelect]')" \
  "$(sjs "$SJA/$SJ_IB4.md" --json | jq -c '[.lanes[].questions[].items[].multiSelect]')"

# SJ8 --resources --json: the latest fleet.log line split per lane (L1 carries two keys), the per-key peak, numbers as numbers
printf '2026-11-03T10:00:00Z load1=2.5 mem=20%% L1_rss=100M L1_cpu=5 L2.cpu=9 cpus=8\n2026-11-03T10:05:00Z load1=1.5 mem=unknown L1_rss=200M L1_cpu=4 L2.cpu=3 cpus=8\n' > "$SJA/$SJ_IB.fleet.log"
sj_gold "SJ8a --resources --json: latest machine / lanes split, peak, numbers as JSON numbers" resources "$(sjs "$SJA/$SJ_IB.md" --resources --json)"
check "SJ8b the JSON peak is the text peak: line (same keys, same values, same order)" \
  "$(sjs "$SJA/$SJ_IB.md" --resources --json | jq -r '"peak:" + ([.peak | to_entries[] | " \(.key)=\(.value)"] | add // "")' 2>&1)" \
  "$(sjs "$SJA/$SJ_IB.md" --resources | grep '^peak:')"
sj_gold "SJ8c --resources --json with no fleet.log ⇒ latest / peak null + the text's reason" resources-none "$(sjs "$SJA/$SJ_RUN.md" --resources --json)"
check "SJ8d --resources --json with no lane table ⇒ null / null, reason no lane table, exit 0" "$(sjs "$SJA/none.md" --resources --json; echo "rc=$?")" \
  '{"schema_version":1,"parent_run_id":null,"latest":null,"peak":null,"reason":"no lane table"}
rc=0'
# SJ8e the JSON peak is the text peak on values awk reads past a plain decimal (1e3 beats 2.5, 007 holds against
# 5), and a value is a JSON number only when it prints back as the text view's own text
SJ_RS=automate-2026-11-03-130000; sj_parent "$SJA" "$SJ_RS" running null; sj_table "$SJ_RS" L1
printf '2026-11-03T13:00:00Z load1=2.5 x=007 L1_c=1.5\n2026-11-03T13:05:00Z load1=1e3 x=5 L1_c=nan\n' > "$SJA/$SJ_RS.fleet.log"
sj_gold "SJ8e --resources --json: peak 1e3 / 007 as the text peak holds them, latest 1e3 / nan as strings" \
  resources-sci "$(sjs "$SJA/$SJ_RS.md" --resources --json)"
check "SJ8f … the JSON peak is the text peak: line (same keys, same values, same order)" \
  "$(sjs "$SJA/$SJ_RS.md" --resources --json | jq -r '"peak:" + ([.peak | to_entries[] | " \(.key)=\(.value)"] | add // "")' 2>&1)" \
  "$(sjs "$SJA/$SJ_RS.md" --resources | grep '^peak:')"
# SJ8g an existing but unreadable fleet.log ⇒ latest / peak null + reason `fleet.log unreadable (<path>)`
# (never an empty `latest` with no reason); SJ8h an empty fleet.log ⇒ the no-fleet.log reason
SJ_FU=automate-2026-11-03-140000; sj_parent "$SJA" "$SJ_FU" running null; sj_table "$SJ_FU" L1
if [ "$(id -u)" = 0 ]; then echo "skip - SJ8g unreadable fleet.log (root reads a mode-000 file)"
else
  printf '2026-11-03T14:00:00Z load1=2.5\n' > "$SJA/$SJ_FU.fleet.log"; chmod 000 "$SJA/$SJ_FU.fleet.log"
  check "SJ8g --resources --json on a mode-000 fleet.log ⇒ null / null + reason fleet.log unreadable, exit 0" \
    "$(sjs "$SJA/$SJ_FU.md" --resources --json | sj_norm; echo "rc=$?")" \
    "{\"schema_version\":1,\"parent_run_id\":\"$SJ_FU\",\"latest\":null,\"peak\":null,\"reason\":\"fleet.log unreadable (<T>/sj/primary/.supervisor/automate/$SJ_FU.fleet.log)\"}
rc=0"
  chmod 644 "$SJA/$SJ_FU.fleet.log"
fi
: > "$SJA/$SJ_FU.fleet.log"
check "SJ8h --resources --json on an empty fleet.log ⇒ null / null + reason no fleet.log" \
  "$(sjs "$SJA/$SJ_FU.md" --resources --json | sj_norm)" \
  "{\"schema_version\":1,\"parent_run_id\":\"$SJ_FU\",\"latest\":null,\"peak\":null,\"reason\":\"no fleet.log (<T>/sj/primary/.supervisor/automate/$SJ_FU.fleet.log)\"}"
# SJ8i a value's type is read from its TEXT, the same on every jq: the writers' %.2f / %.1f forms (2.50, 50.0)
# and -3 are numbers (compared by value — jq 1.7 prints 2.50, jq 1.6 prints 2.5), +4 / 1. / 1e3 / 007 stay strings
printf '2026-11-03T14:05:00Z load1=2.50 nonlane_cpu_pct=50.0 d=-3 p=+4 t=1. e=1e3 z=007 L1_c=0.25\n' > "$SJA/$SJ_FU.fleet.log"
check "SJ8i --resources --json: plain decimals are numbers (by value), every other text a string" \
  "$(sjs "$SJA/$SJ_FU.md" --resources --json | jq -c '[(.latest.machine | to_entries[] | "\(.key):\(.value | type)"),
     (.latest.machine.load1 == 2.5), (.latest.machine.nonlane_cpu_pct == 50), (.latest.machine.d == -3),
     (.latest.lanes.L1.L1_c == 0.25), (.peak.load1 == 2.5)]' 2>&1)" \
  '["load1:number","nonlane_cpu_pct:number","d:number","p:string","t:string","e:string","z:string",true,true,true,true,true]'

# SJ1e an unreadable parent run file beside its lane table ⇒ null / false / null (fail-SAFE, never guessed);
# SJ1f a paused run whose pause_reason is null or `-` ⇒ park_reason null
SJ_UR=automate-2026-11-02-100006; sj_parent "$SJA" "$SJ_UR" paused token_ceiling; sj_table "$SJ_UR" L1
if [ "$(id -u)" = 0 ]; then echo "skip - SJ1e unreadable run file (root reads a mode-000 file)"
else
  chmod 000 "$SJA/$SJ_UR.md"
  check "SJ1e lane table present, parent run file mode 000 ⇒ null / false / null, exit 0" \
    "$(sjs "$SJA/$SJ_UR.md" --json | sj_proj; echo "rc=$?")" "{\"parent_run_id\":\"$SJ_UR\",\"run_status\":null,\"active\":false,\"park_reason\":null}
rc=0"
  chmod 644 "$SJA/$SJ_UR.md"
fi
sj_parent "$SJR" sj1f-null paused null; sj_parent "$SJR" sj1f-dash paused -
check "SJ1f paused with pause_reason null / '-' ⇒ run_status paused, park_reason null" \
  "$(sjs "$SJR/sj1f-null.md" --json | sj_proj; sjs "$SJR/sj1f-dash.md" --json | sj_proj)" \
  '{"parent_run_id":null,"run_status":"paused","active":false,"park_reason":null}
{"parent_run_id":null,"run_status":"paused","active":false,"park_reason":null}'
# SJ3e no lane table: --tokens keeps --json the base document even beside --inbox (--tokens ignores --json)
check "SJ3e no lane table, --json --inbox --tokens ⇒ the base document, not the inbox object" \
  "$(sjs "$SJA/$SJ_NT.md" --json --inbox --tokens | jq -c 'keys_unsorted' 2>&1)" \
  '["schema_version","parent_run_id","machine","lanes","run_status","active","park_reason","hold","fill","parallel"]'

# SJ5f–SJ5h --list fail-SAFE edges: an empty --root, an unreadable automate dir, an unreadable run file (skipped);
# a coordinator run file whose title line starts with a UTF-8 BOM is still listed
check "SJ5f --list --json --root '' ⇒ [], exit 0" "$(sjs --list --json --root ''; echo "rc=$?")" "[]
rc=0"
SJLU="$SJR/listu"; mkdir -p "$SJLU/.supervisor/automate"
sj_parent "$SJLU/.supervisor/automate" automate-2026-11-09-090000 running null "- 2026-11-09T09:00:00Z run created"
sj_parent "$SJLU/.supervisor/automate" automate-2026-11-09-090001 running null "- 2026-11-09T09:00:01Z run created"
{ printf '\357\273\277'; cat "$SJLU/.supervisor/automate/automate-2026-11-09-090000.md"; } > "$SJLU/bom.tmp" \
  && mv "$SJLU/bom.tmp" "$SJLU/.supervisor/automate/automate-2026-11-09-090000.md"
if [ "$(id -u)" = 0 ]; then echo "skip - SJ5g/SJ5h unreadable run file / dir (root reads mode-000 files)"
else
  chmod 000 "$SJLU/.supervisor/automate/automate-2026-11-09-090001.md"
  check "SJ5g --list --json: a mode-000 run file is skipped, a BOM-titled coordinator run is listed" \
    "$(sjs --list --json --root "$SJLU" | jq -c '[.[].parent_run_id]' 2>&1)" '["automate-2026-11-09-090000"]'
  chmod 644 "$SJLU/.supervisor/automate/automate-2026-11-09-090001.md"
  chmod 000 "$SJLU/.supervisor/automate"
  check "SJ5h --list --json on a mode-000 .supervisor/automate/ ⇒ [], exit 0" "$(sjs --list --json --root "$SJLU"; echo "rc=$?")" "[]
rc=0"
  chmod 755 "$SJLU/.supervisor/automate"
fi

# SJ9 mutation control (the brief's Pin mutations row 1): run_status hard-coded to "running" ⇒ SJ1b / SJ1c red
sed 's/run_status: \$rsj,/run_status: "running",/' "$SB" > "$MUT/lanes-sj9.sh"
if [ "$(grep -c 'run_status: \$rsj,' "$SB" | tr -d ' ')" = 1 ] && ! cmp -s "$SB" "$MUT/lanes-sj9.sh" && bash -n "$MUT/lanes-sj9.sh"; then
  sj9p="$(SJ_S="$MUT/lanes-sj9.sh" sjs "$SJA/$SJ_PAU.md" --json | sj_proj | sj_norm)"
  sj9d="$(SJ_S="$MUT/lanes-sj9.sh" sjs "$SJA/$SJ_DON.md" --json | sj_proj | sj_norm)"
  if [ "$sj9p" != "$(cat "$SJG/run-paused.golden")" ] && [ "$sj9d" != "$(cat "$SJG/run-done.golden")" ] \
    && [ "$(jq -r .run_status <<<"$sj9p")" = running ]; then
    ok "SJ9 mutation (run_status hard-coded to running) turns the paused and done goldens red"
  else bad "SJ9 mutation control did not trip" "paused=[$sj9p] done=[$sj9d]"; fi
else bad "SJ9 mutant not built (anchor not exactly once, unchanged, or bash -n failed)"; fi

# SJ10 (automate-followups/41, run automate-2026-12-17-202218 lane L6): each lane's `escalation` and `network_retry`,
# read from its run file by _lanes_escalation_json (the helper _lanes_lane_json embeds). A network park reads
# waiting / exhausted against LOOMWRIGHT_NETWORK_RETRY_MAX; a lane running its re-drain reads retrying; any other
# cause carries its escalation and no network_retry; no line ⇒ both null.
sj10() { bash -c 'HERE="$1"; . "$1/automate-lanes.d/handmerge.sh" 2>/dev/null; _lanes_escalation_json "$2" "$3"' _ "$HERE" "$@"; }
SJ10="$SJR/sj10.md"
sj10_rf() { # <escalation line or ""> <retry lines>
  { printf '# Automate Run: r-L6\n## Status: paused\n## Current\n- item: a.md | status: escalated | pr: https://github.com/o/r/pull/1253 | branch: b\n- pause_reason: escalated\n'
    [ -n "$1" ] && printf '%s\n' "$1"
    printf '## Progress\n'; i=0; while [ "$i" -lt "$2" ]; do i=$((i + 1))
      printf -- '- 2026-12-19T1%s:00:00Z network retry %s: https://github.com/o/r/pull/1253 parked escalated network (pr-claim.sh renew-if-due) — GitHub answers again\n' "$i" "$i"; done; } > "$SJ10"
}
SJ10_NET='- escalation_cause: network | check: pr-claim.sh renew-if-due | run_id: null | attempt: null | sha: null | error: claim_lost — unreadable reason=error connecting to api.github.com'
sj10_rf "$SJ10_NET" 0
check "SJ10a a network park, no retry yet ⇒ escalation {network, step, error}, network_retry waiting 0 of 3" "$(sj10 "$SJ10" escalated)" \
  '{"escalation":{"cause":"network","check":"pr-claim.sh renew-if-due","sha":null,"error":"claim_lost — unreadable reason=error connecting to api.github.com"},"network_retry":{"used":0,"max":3,"state":"waiting"}}'
sj10_rf "$SJ10_NET" 3
check "SJ10b three retries used ⇒ exhausted" "$(sj10 "$SJ10" escalated | jq -c .network_retry)" '{"used":3,"max":3,"state":"exhausted"}'
check "SJ10c LOOMWRIGHT_NETWORK_RETRY_MAX=5 ⇒ waiting 3 of 5" "$(LOOMWRIGHT_NETWORK_RETRY_MAX=5 sj10 "$SJ10" escalated | jq -c .network_retry)" '{"used":3,"max":5,"state":"waiting"}'
sj10_rf "" 1
check "SJ10d running with a network retry as the last Progress line ⇒ retrying, no escalation" "$(sj10 "$SJ10" running)" '{"escalation":null,"network_retry":{"used":1,"max":3,"state":"retrying"}}'
sj10_rf '- escalation_cause: check_pending | check: ci | run_id: 1 | attempt: 1 | sha: abc1234' 0
check "SJ10e another cause ⇒ its escalation, error null, no network_retry" "$(sj10 "$SJ10" escalated)" \
  '{"escalation":{"cause":"check_pending","check":"ci","sha":"abc1234","error":null},"network_retry":null}'
sj10_rf "" 0
check "SJ10f no escalation line ⇒ both null" "$(sj10 "$SJ10" escalated)" '{"escalation":null,"network_retry":null}'
check "SJ10g _lanes_lane_json carries both fields" "$(grep -c 'escalation: \$escj.escalation, network_retry: \$escj.network_retry' "$HERE/automate-lanes.d/status-read.sh" | tr -d ' ')" 1
# SJ10h–j: the plain view names the network state in words on the lane's own line; a lane without one is unchanged
sj10_doc() { jq -nc --argjson nr "$1" '{parent_run_id:"r", generated_at:"t", run_started_at:null, lanes:[{lane:"L6", state:"escalated", outcome:null, scope_wait:null, reason:"", item:"a.md", pr:"https://github.com/o/r/pull/1253", ended_at:null, path:"/p", network_retry:$nr}]}'; }
sj10_line() { bash -c '. "$1/automate-lanes.d/status-read.sh" 2>/dev/null; _lanes_render_terse "$2" | sed -n 2p' _ "$HERE" "$(sj10_doc "$1")"; }
check "SJ10h waiting ⇒ the lane line says it re-drains when GitHub answers" "$(sj10_line '{"used":1,"max":3,"state":"waiting"}' | grep -o 'network: .*retries used)')" 'network: stopped, GitHub unreachable — re-drains when it answers (1 of 3 retries used)'
check "SJ10i exhausted ⇒ re-drain it by hand" "$(sj10_line '{"used":3,"max":3,"state":"exhausted"}' | grep -c 're-drain it by hand' | tr -d ' ')" 1
check "SJ10j no network_retry ⇒ no network words (the line every golden pins)" "$(sj10_line null | grep -c 'network:' | tr -d ' ')" 0
